import AppKit

struct DiveReview:LocalizedError {
    static let prefix="Review needed · "
    let message:String
    var errorDescription:String? {Self.prefix+(message.isEmpty ? "Please review the current screen.":message)}
}

// The file check only supplies a permitted filename and verifies the result.
// No directory listing, window title or document contents enter the model request.
struct VisualFile {
    let url:URL
    let content:String
    // Separate literal text from the document specification before resolving
    // formats and directories. Never interpret its contents as commands.
    static func requested(_ instruction:String,root:URL?)throws->Self? {
        let marker=instruction.range(of:#"(?:文件内容|内容|正文)\s*(?:(?:是|为|写上|写入)\s*)?[:：]?\s*|(?:并|，|,|\s)(?:写入|写上|输入|填入|键入)\s*[:：]?\s*|\b(?:containing|with\s+(?:the\s+)?(?:text|content)|and\s+(?:write|type))\s*[:：]?\s*"#,options:[.regularExpression,.caseInsensitive])
        let goal=marker.map{String(instruction[..<$0.lowerBound])} ?? instruction
        guard BlankDocument.candidate(goal) else{return nil}
        var content=""
        if let marker {
            content=String(instruction[marker.upperBound...]).clean
            for (left,right) in [("「","」"),("“","”"),("\"","\""),("'","'"),("『","』")] where content.hasPrefix(left) && content.hasSuffix(right) && content.count>=2 {
                content=String(content.dropFirst().dropLast());break
            }
            guard !content.isEmpty,content.count<=240,content.rangeOfCharacter(from:.controlCharacters)==nil else{throw Problem("请指定单行文件内容，最多 240 字。")}
        }
        let range=goal.range(of:#"[a-zA-Z0-9_-]+(?:\.[a-zA-Z0-9_-]+)*\.[a-zA-Z0-9]+"#,options:.regularExpression)
        let name=range.map{String(goal[$0])} ?? ""
        for dir in BlankDocument.Folder.allCases where dir.names.contains(where:goal.lowercased().contains) {
            let suffixes=BlankDocument.literalSuffix(goal).map{[$0]} ?? Array(BlankDocument.types.keys)
            for ext in suffixes {
                let raw=String(decoding:try JSONEncoder().encode([dir.rawValue,ext,name]),as:UTF8.self)
                guard let plan=try? BlankDocument.decode(raw,goal:goal,allowLiteral:true) else{continue}
                let folder=try root ?? FileManager.default.url(for:dir.location,in:.userDomainMask,appropriateFor:nil,create:false)
                return try Self(url:plan.destination(in:folder),content:content)
            }
        }
        return nil
    }
    func verified()throws->Bool {
        if try BlankDocument.unused(url){return false}
        let a=try FileManager.default.attributesOfItem(atPath:url.path)
        guard a[.type] as? FileAttributeType == .typeRegular,
              (a[.size] as? NSNumber)?.intValue==content.utf8.count,
              try Data(contentsOf:url)==Data(content.utf8) else{
            throw Problem("文件内容与指令不符，未执行覆盖。")
        }
        return true
    }
}

// The planner chooses the action. Reject a misplaced filename before it can
// become document content and explain the missing step on the next frame.
struct DocumentProgress {
    private(set) var editor:CGWindowID?
    private(set) var saving=false
    private(set) var bodyEntered=false
    var content=""
    var phase:String {
        if saving {return "saveDialog"}
        if editor==nil {return "newDocument"}
        return content.isEmpty || bodyEntered ? "readyToSave":"enterContent"
    }
    func correction(_ action:DiveAction,window:CGWindowID,name:String)->String? {
        if action.row=="hotkey,cmd+n",editor != nil {return "本轮已新建文档，勿再次新建。"}
        if action.row=="hotkey,cmd+s" {
            if saving {return "已派发保存，请观察保存对话框和文件名。"}
            if editor != window {return "尚未在此窗口新建文档，不能保存已有文档。"}
            if phase=="enterContent" {return "尚未输入完整正文，先输入 documentText。"}
        }
        if [.type,.paste].contains(action.verb) {
            if !saving {
                if phase=="enterContent",editor==window,action.args.first==content {return nil}
                return "仅在本轮新建的编辑器中输入一次完整 documentText，不要把文件名输入正文。"
            }
            if action.args.first != name {return "仅在保存面板中全选文件名后输入完整 fileName。"}
        }
        return nil
    }
    mutating func dispatched(_ action:DiveAction,window:CGWindowID) {
        if action.row=="hotkey,cmd+n" {editor=window;bodyEntered=false}
        if !saving,[.type,.paste].contains(action.verb),editor==window,action.args.first==content {bodyEntered=true;return}
        if action.row=="hotkey,cmd+s" {saving=true}
        if !saving && ![.move,.canvas].contains(action.verb) && action.row != "hotkey,cmd+n" {editor=nil}
    }
}

@MainActor final class DiveLoop {
    let session:Session,token:Int,goal:String,model:DiveModel,secret:String
    let start=timeNow(),file:VisualFile?
    var windows:DiveWindows
    var apps:[NSRunningApplication]
    var pageOnly=false
    var watchProof:(surface:DiveSurface,proof:WatchProof)?
    private func validateWatch(_ state:DiveObservation)throws {
        guard let watchProof,steps==0 else{return}
        guard state.surface==watchProof.surface,
              try watchProof.proof.matches(windows.receiptImage(after:state) ?? state.shot.image) else{
            throw Problem("Watch condition changed before follow-up.")
        }
    }
    var voice:SpokenCommand?
    var history=[String]()
    var completedFile:URL?
    var answer:String?
    var collecting=false,allowSourceNavigation=false
    var collected=[String]()
    var collectionCount:Int?
    var delivery:TaskMemory.Transfer?
    private var written=0
    private var pendingVerification:String?
    private var verificationMisses=0
    var reference:AreaReference?
    private(set) var marks=0
    private var inkLines=InkLines([])
    private var zoom=ZoomQueue()
    var permitsCanvas:Bool {session.simpleHome && session.window != nil && !collecting && delivery==nil && file==nil}
    private var timings=TaskTimings()
    private(set) var receipt:VisualReceipt?
    private var progress=ProgressWatch()
    private(set) var taskProgress=TaskProgress()
    private var tail:(version:Int,notes:ProgressNotes,stream:DiveStream)?
    private var tracksProgress:Bool {
        model == .ark && mayFill && reference==nil && !reviewingDraft
    }
    private func finishTail() {
        guard let tail else{return}
        self.tail=nil
        tail.stream.cancel()
        taskProgress.apply(tail.notes,at:tail.version)
        review.annotate(tail.notes.targetLabel,at:tail.version)
    }
    private var budget=TaskBudget()
    private var feedback:ActionFeedback?
    private var effect:ActionFeedback.Effect?
    private var trace=RoundTrace()
    private var idleObservations=0
    private var askedToVerify=false
    private var input:InputRecovery?
    private var turn=0
    private var resumed=false
    private var resumable=true
    private var priorSteps=0

    private func checkpoint() {
        guard session.gen==token,session.simpleHome,resumable,voice?.provisional != true,
              !collecting,windows.readOnlySurface==nil,windows.current.layer==0,apps.count==1,
              reference==nil,let id=app.bundleIdentifier,
              TaskCheckpoint.eligible(goal,appID:id),steps>0 || delivery != nil else{return}
        let verbs=history.suffix(10).compactMap{ $0.split(separator:",").first.map(String.init) }
        let literal=input.flatMap{goal.contains($0.text) ? $0.text:nil}
        session.saveCheckpoint(TaskCheckpoint(goal:goal,app:app,surface:windows.current,
            created:timeNow(),document:document,fileURL:file?.url,delivery:delivery,written:written,
            pending:pendingVerification,verbs:verbs,steps:priorSteps+steps,lastLiteral:literal,day:Date(),pageOnly:pageOnly,progress:tracksProgress ? taskProgress:nil))
    }
    func restore(_ saved:TaskCheckpoint)throws {
        guard saved.valid,app==saved.app,windows.current==saved.surface,goal==saved.goal,
              file?.url==saved.fileURL else{throw Problem("Task context changed. Please start again.")}
        pageOnly=saved.pageOnly
        if let progress=saved.progress {
            taskProgress=progress;taskProgress.start(goal,epoch:token)
        }
        document=saved.document;delivery=saved.delivery;written=saved.written
        pendingVerification=saved.pending;priorSteps=saved.steps;resumed=true
        input=saved.lastLiteral.map{InputRecovery($0,on:saved.surface)}
        history=saved.verbs
        reason="用户要求继续上次中断的任务。history 仅是已执行的动作名称，禁止重放。先核对当前截图，仅完成剩余部分。"
        report("Resumed · "+String(priorSteps)+" prior actions")
    }
    private var blockCount=0,diagnoses=0
    private var pendingDiagnosis=false
    private var modelStarted:Double?
    private var scrollSource:CGImage?
    private var textFrame:(id:CGWindowID,image:CGImage,words:[Word])?
    func words(in state:DiveObservation)async throws->[Word] {
        if let last=textFrame,last.id==state.surface.id,last.image===state.shot.image {return last.words}
        let began=timeNow()
        defer{timings.ocr+=timeNow()-began}
        let words=try await recognize(state.shot.image)
        try check()
        try windows.validate(state)
        textFrame=(state.surface.id,state.shot.image,words)
        return words
    }
    var document=DocumentProgress()
    let clock=TaskClock.snapshot()
    let dates:[TaskDate]
    private var corrections=0
    private var lastClick:(action:DiveAction,surface:DiveSurface,image:CGImage,planner:ActionFeedback?)?
    var steps=0,revision=0,misses=0,repeats=0
    var reason="初始观察"
    var app:NSRunningApplication {windows.app}
    init(_ s:Session,app:NSRunningApplication,token:Int,readOnly:DiveSurface?=nil)throws {
        session=s;self.token=token;goal=s.text.clean;model=s.diveModel;secret=s.diveKey
        file=readOnly == nil ? try VisualFile.requested(goal,root:s.documentRoot):nil
        document.content=file?.content ?? ""
        dates=file==nil ? TaskDate.resolve(goal):[]
        windows=try DiveWindows(app,readOnly:readOnly);apps=[app]
        taskProgress.start(goal,epoch:token)
        if s.secondPID != 0 {
            guard let other=s.apps.first(where:{$0.processIdentifier==s.secondPID}),other != app,!other.isTerminated else{throw Problem("第二个应用已失效。")}
            apps.append(other)
        }
    }
    func check()throws {
        try Task.checkCancellation()
        guard session.gen==token,session.running,session.axMode,session.appVision,session.text.clean==goal,session.target==app else{throw CancellationError()}
        guard timeNow()-start<Double(budget.seconds) else{throw Problem("Task time limit reached.")}
    }
    func report(_ line:String) {
        guard session.gen==token else{return}
        session.status(line);session.log(Entry(title:line,detail:String(format:"+%.2f s",timeNow()-start)))
    }
    private func inputEvidence(_ state:DiveObservation)->InputRecovery.Evidence? {
        guard input?.recovering==true else{return nil}
        // Never reuse OCR from a previous frame, including after a surface change.
        guard let last=textFrame,last.id==state.surface.id,last.image===state.shot.image else{return .unconfirmed}
        return input?.evidence(in:state,words:last.words)
    }
    func payload(_ state:DiveObservation,labels:[Word]=[])throws->String {
        var info:Ark.Object=["goal":goal,"app":app.localizedName ?? "App","apps":apps.compactMap{$0.localizedName},
            "revision":revision,"change":reason,"history":model == .local ? history:Array(history.suffix(14)),
            "imageSize":[state.shot.image.width,state.shot.image.height]]
        info["surface"]=state.surface.layer>0 ? "popup":(windows.isChild ? "childWindow":"mainWindow")
        info["clock"]=clock
        if tracksProgress {
            info["taskProgress"]=taskProgress.fields
            let evidence=review.context(on:state.surface,version:taskProgress.version,followUp:watchFollowUp(state.surface))
            info.merge(evidence){original,_ in original}
        }
        if let effect {info["effect"]=effect.rawValue}
        if let focus=focusedEditor,focus.surface==state.surface {
            let box=focus.box
            info["focusedEditor"]=[box.minX,box.minY,box.maxX,box.maxY].map{Int($0.rounded())}
            if windows.editorPopup {info["suggestionsOpen"]=true}
            if mayCompose {info["draftAllowed"]=focus.empty==true && !windows.editorPopup}
        }
        if let review=fillReview {
            info["pointWrite"]=review.status.rawValue
            if !reviewingDraft {info["inputReview"]=review.status.hint}
            if let box=review.field?.box {
                info["writeBox"]=[box.minX,box.minY,box.maxX,box.maxY].map{Int($0.rounded())}
            }
        }else if let evidence=inputEvidence(state) {info["inputReview"]=evidence.hint}
        if priorSteps>0 {info["resumedAfterSteps"]=priorSteps}
        if let hint=voice?.screenHint(in:labels) {info["spokenLabelCandidate"]=hint}
        if let reference,reference.surface==state.surface {
            info["selectedArea"]=reference.coordinates
            if let ink=reference.ink {info["userInk"]=ink.metadata}
        }
        if collecting {
            info["sourceLines"]=WindowTransfer.labels(labels)
            if let count=collectionCount {
                info["remainingCount"]=count-collected.count
                info["collected"]=collected
            }
        }
        if delivery != nil {
            info["goal"]=WindowTransfer.writeGoal(goal)
            info["insertedCount"]=written
            info["history"]=history.map{$0.hasPrefix("paste,") ? "paste,excerpt":$0}
        }
        attachMemory(to:&info)
        if let receipt,receipt.surface==state.surface,let p=receipt.endpoint {
            info["lastPointer"]=[Int(p.x),Int(p.y)]
        }
        if !dates.isEmpty {info["dates"]=dates.map(\.fields)}
        if windows.readOnlySurface != nil,!inkLines.words.isEmpty {info["inkLines"]=inkLines.fields}
        if !collecting && !labels.isEmpty {
            info["landmarks"]=labels.filter{(1...36).contains($0.text.count)}.prefix(64).map{ w in
                [w.text,String(Int(w.box.midX*1000)),String(Int(w.box.midY*1000))]
            }
        }
        if pageOnly {info["pageScope"]=BrowserPage.policy}
        let context=session.contextFor(app,page:pageOnly ? state.surface:nil)
        if delivery==nil && !context.isEmpty {info["previousTurns"]=context}
        if let file {
            info["fileName"]=file.url.lastPathComponent
            info["documentPhase"]=document.phase
            info["documentText"]=file.content
            info["folder"]=file.url.deletingLastPathComponent().lastPathComponent
        }
        return String(decoding:try JSONSerialization.data(withJSONObject:info,options:.sortedKeys),as:UTF8.self)
    }
    enum Result {case observe,finished}
    func verifiedFile()throws->Bool {
        guard let file,document.saving,try file.verified() else{return false}
        completedFile=file.url
        return true
    }
    private func replan(_ message:String)throws->Result {
        corrections+=1
        guard corrections<=2 else{throw Problem("重新规划未解决问题。"+message)}
        reason="未执行上一个建议。"+message
        report(reason+" · 重新截图")
        return .observe
    }
    private var focusedEditor:EditorFocus?
    private var fillReview:FillReview?
    // An ordinary nearby click could be submission. It closes recovery and
    // must not turn a repeat of this write into a new authorized attempt.
    private var closedFill:FillReview?
    private lazy var requestsDraft=DraftRequest.requested(goal)
    private(set) var reviewingDraft=false
    private var mayFill:Bool {
        file==nil && delivery==nil && !collecting && windows.readOnlySurface==nil &&
        voice?.provisional != true && !TaskMemory.protectedApp(app.bundleIdentifier ?? "") &&
        !TaskMemory.sensitive(goal)
    }
    private var mayCompose:Bool {
        requestsDraft && file==nil && delivery==nil && !collecting && reference==nil && windows.readOnlySurface==nil &&
        voice?.provisional != true && !TaskMemory.protectedApp(app.bundleIdentifier ?? "") && !TaskMemory.sensitive(goal)
    }
    private func editor(in state:DiveObservation)async throws->EditorFocus? {
        let chrome=session.dualPlanning && session.structureContext && app.bundleIdentifier=="com.google.Chrome"
        let focus=await EditorFocus.read(state.surface,browser:session.browser(app),chrome:chrome)
        try check();try windows.validate(state,identityOnly:true)
        return focus
    }
    // This runs after settle + capture. The event path in DiveInput stays atomic.
    private func inspectWrite(_ state:DiveObservation)async throws {
        guard var review=fillReview else{return}
        let focus:EditorFocus?
        if state.surface==review.surface && !windows.editorPopup && !windows.isChild {
            focus=try await editor(in:state)
        }else{focus=nil}
        review.observe(state.surface,focus:focus)
        fillReview=review
        trace.outcome="field-"+review.status.rawValue
    }
    private func retryWrite(_ action:DiveAction,_ review:FillReview,in state:DiveObservation)async throws->Bool {
        guard review.status == .empty,!windows.isChild,!windows.editorPopup,
              !reviewingDraft,mayFill,reference==nil,state.surface==review.surface else{return false}
        // The model must independently request the same text. Recheck late
        // delivery and element identity immediately before the one retry.
        let remaining=0.35-(CaptureClock.now-review.attempted)
        if remaining>0 {try await Task.sleep(for:.seconds(remaining))}
        try check();try windows.validate(state)
        guard let live=try await editor(in:state),
              review.permits(action,on:state.surface,live:live,now:CaptureClock.now) else{return false}
        try windows.validate(state)
        return true
    }
    private var standby:DualRound?
    private var missedLabel=""
    private var tried=[DiveAction]()
    private var groundingStep:Int?
    private func endRound(_ round:DualRound,frame:Int) {
        round.cancel()
        if session.gen==token {
            session.appendTrace(RoundTrace(frame:frame,phase:round.source,action:round.status,model:round.elapsed,requests:round.requested ? 1:0))
        }
    }
    // A second proposal can only be used once, after fresh evidence of a miss.
    // Wait for delayed navigation only on an otherwise unchanged observation.
    private func recovery(_ state:DiveObservation,round:DualRound?)async throws->Bool {
        guard let last=lastClick,let prior=last.planner,effect == .unchanged,
              prior.permitsRecovery(last.action,in:state,effect:effect),repeatedClick(last.action,state),
              DualControl.navigation(goal),steps<budget.actions,!tried.isEmpty,
              (round != nil || canGround) else{return false}
        let hits=round?.controls.filter{$0.covers(last.action)} ?? []
        if let round {
            guard round.snapshot.version+1==taskProgress.version,
                  round.allowsRetry(after:last.action,goal:goal) else{return false}
        }
        try check();try windows.validate(state)
        if let current=windows.receiptImage(after:state),
           ActionFeedback.compare(prior.before,ActionFeedback.sample(current),near:prior.receipt.endpoint) != .unchanged {
            throw VisualMiss.changed
        }
        var candidate:DiveAction?
        var focusOnly=false
        if session.dualPlanning,let round,let alt=round.alternative(to:last.action,goal:goal),let cmd=alt.click {
            let surface=state.surface
            if await Task.detached(priority:.userInitiated,operation:{DualControls.hit(alt,on:surface)}).value {
                try check();try windows.validate(state)
                trace.phase=round.winner=="vision" ? alt.source+"-fallback":"vision-fallback"
                candidate=cmd;missedLabel=alt.label;focusOnly=alt.focusOnly
            }
        }
        if candidate==nil,canGround {
            do {
                let label=missedLabel.isEmpty && hits.count==1 ? hits[0].label:missedLabel
                candidate=try await recoverMissedClick(last.action,label:label,state:state)
                trace.phase="jev-fallback"
            }catch let failure as JevGrounding.Failure {
                reason="上次点击无明显变化，定位复核未执行新动作。"+failure.feedback
                return false
            }
        }
        guard let next=candidate,!tried.contains(where:{next.isNearbyClick($0)}) else{return false}
        try check();try windows.validate(state)
        if let current=windows.receiptImage(after:state),
           ActionFeedback.compare(prior.before,ActionFeedback.sample(current),near:prior.receipt.endpoint) != .unchanged {
            throw VisualMiss.changed
        }
        let pair=DualRound.Events.makeStream()
        pair.continuation.yield(.line(next));pair.continuation.finish()
        _=try await consume(events:pair.stream,state,recovery:true,focusOnly:focusOnly)
        return true
    }
    private var groundingCalls=0
    private var canGround:Bool {
        model == .ark && session.jevGrounding && !session.activeJev.clean.isEmpty &&
        !collecting && delivery==nil && file==nil && windows.readOnlySurface==nil &&
        reference==nil && voice?.provisional != true && steps<budget.actions &&
        !TaskMemory.protectedApp(app.bundleIdentifier ?? "")
    }
    // A proposed or rejected point is never a receipt. Only a dispatched
    // DeepSeek click with a fresh, unchanged observation can reach TypeSafe.
    private func recoverMissedClick(_ action:DiveAction,label:String,state:DiveObservation)async throws->DiveAction {
        guard canGround,let prior=lastClick?.planner,steps>0,
              prior.permitsRecovery(action,in:state,effect:effect),repeatedClick(action,state),
              JevGrounding.permitted(goal:goal,label:label),
              groundingStep != steps,groundingCalls<3 else{throw JevGrounding.Failure.limited}
        try check();try windows.validate(state)
        let previous=prior.receipt.action.args.prefix(2).compactMap{Int($0)}
        let query=JevGrounding(goal:goal,app:app.localizedName ?? "App",label:label,cause:.unchanged,
            candidates:[],recent:Array(history.suffix(3)),previous:previous,effect:effect?.rawValue)
        groundingStep=steps;groundingCalls+=1
        let key=session.activeJev.clean
        report("Jev · Recovering an ineffective click")
        let began=timeNow()
        var outcome="cancelled"
        defer {
            let elapsed=timeNow()-began
            if session.gen==token {
                session.appendTrace(RoundTrace(frame:turn,phase:"grounding",action:outcome,model:elapsed,requests:1))
                report("Jev · "+outcome+" · "+String(Int(elapsed*1000))+" ms")
            }
        }
        let proposed:DiveAction
        do {
            let jpeg=try JevGrounding.image(state.shot.image)
            #if FLASHDIVE_LIVE_TEST
            if let testGround {proposed=try testGround(query)}
            else {proposed=try await query.locate(jpeg:jpeg,key:key)}
            #else
            proposed=try await query.locate(jpeg:jpeg,key:key)
            #endif
        }catch{
            try check()
            let failure=error as? JevGrounding.Failure ?? .unavailable
            outcome=failure.rawValue
            throw failure
        }
        try check()
        guard canGround,session.activeJev.clean==key else{throw CancellationError()}
        outcome="stale"
        try windows.validate(state)
        guard !repeatedClick(proposed,state),!tried.contains(where:{proposed.isNearbyClick($0)}) else{outcome="duplicate";throw JevGrounding.Failure.duplicate}
        outcome="located"
        return proposed
    }
    private func repeatedClick(_ action:DiveAction,_ state:DiveObservation)->Bool {
        guard action.verb == .click,let old=lastClick,old.surface==state.surface,
              action.isNearbyClick(old.action) else{return false}
        guard let x=Double(action.args[0]),let y=Double(action.args[1]) else{return false}
        let point=CGRect(x:x/1000-0.06,y:y/1000-0.04,width:0.12,height:0.08)
        return !regionChanged(old.image,state.shot.image,point.intersection(CGRect(x:0,y:0,width:1,height:1)))
    }
    private func blocked(_ message:String)throws->Result {
        guard voice?.provisional != true else{return .finished}
        blockCount+=1
        guard blockCount<=2 else{throw Problem("Stopped after two unsuccessful recovery attempts. "+message)}
        pendingDiagnosis=blockCount==2
        reason="已拦截，未执行。"+message+" 请核对已有操作的效果，换一种路径，不要重复提交。"
        report(reason)
        windows.stop()
        return .observe
    }
    private func diagnose(_ state:DiveObservation)async throws {
        pendingDiagnosis=false
        diagnoses+=1
        guard diagnoses<=2 else{throw Problem("Recovery limit reached.")}
        trace.phase="diagnose";trace.requests+=1
        var request=try model.request(policy:RecoveryHint.policy,input:payload(state),jpeg:state.image,key:secret)
        request.timeoutInterval=10
        session.beginVisualWait(frame:revision,model:"Diagnosis",token:token)
        modelStarted=timeNow()
        let (raw,_)=try await Ark.streamPlan(request,expected:model.id,progress:{_ in})
        finishPlanning()
        session.endVisualWait(token:token)
        try check()
        try windows.validate(state)
        guard let hint=RecoveryHint(rawValue:raw.clean.lowercased()),hint != .stop else{
            throw DiveReview(message:RecoveryHint.stop.advice)
        }
        reason+=" "+hint.advice
        report("Recovery · "+hint.rawValue)
        if hint == .wait {try await windows.waitForChange(state,milliseconds:650)}
    }
    private var review=OutcomeReview()
    private func watchFollowUp(_ surface:DiveSurface)->String? {
        guard watchProof?.surface==surface else{return nil}
        return WatchRequest.parse(goal)?.followUp
    }
    private var disputedVersion:Int?
    // No calls on the normal path. Compare the last click with the current frame
    // on the original visual provider. Never dispatch a review token.
    private func postReview(_ action:DiveAction,in state:DiveObservation,control:DualControl?=nil)async throws->Result? {
        guard tracksProgress,voice?.provisional != true,!windows.isChild,
              fillReview==nil,input?.recovering != true else{return nil}
        let previous=review.previous(on:state.surface,version:taskProgress.version)
        let repeated=previous?.overlaps(action,control:control)==true
        guard let trigger=review.trigger(for:action,progress:taskProgress,repeated:repeated) else{return nil}
        #if FLASHDIVE_LIVE_TEST
        if testPlan != nil || testRound != nil {return nil}
        #endif
        let version=taskProgress.version
        func ticket()->OutcomeReview.Ticket {
            .init(generation:session.gen,version:taskProgress.version,frame:revision,surface:windows.current,trigger:trigger)
        }
        let stamp=ticket()
        guard review.begin(stamp) else{
            if trigger == .repeatClick {
                throw DiveReview(message:"Duplicate click withheld. Check the current result.")
            }
            if action.verb == .hangup && (disputedVersion==version || trigger == .weakFinish || trigger == .earlyFinish) {
                throw DiveReview(message:"Completion could not be verified.")
            }
            return nil
        }
        session.endVisualWait(token:token)
        let request=try review.request(goal:goal,action:action,progress:taskProgress,ticket:stamp,
                                       followUp:watchFollowUp(state.surface),image:state.image,key:secret)
        let began=timeNow()
        trace.requests+=1
        session.status("Reviewing the result…")
        var label="stale"
        defer{
            let seconds=timeNow()-began
            timings.planning+=seconds;timings.decisions+=1
            if session.gen==token {
                session.appendTrace(RoundTrace(frame:turn,phase:"review",action:trigger.rawValue,model:seconds,outcome:label))
            }
        }
        let raw:String
        do {raw=try await WatchRequest.inspect(request,expected:model.id).0}
        catch {
            try check()
            label="unavailable"
            throw DiveReview(message:"Could not verify the current result. No action repeated.")
        }
        try check()
        try windows.validate(state)
        guard let verdict=OutcomeReview.parse(raw,ticket:stamp,live:ticket()) else{throw VisualMiss.changed}
        label=verdict.rawValue
        switch verdict {
        case .reached:
            // A separate positive verdict replaces speculative further navigation.
            guard steps>0 else{throw DiveReview(message:"No executed step to verify.")}
            await rememberVisibleFacts(state)
            try check()
            try windows.validate(state)
            taskProgress.confirmPending()
            trace.outcome="review-reached"
            return .finished
        case .continueTask:
            if trigger == .repeatClick {
                reason="已拦截可能重复的点击。先看结果，已完成则 hangup，未完成请换其他路径，勿重复提交。"
            } else {
                if action.verb != .hangup {return nil}
                reason="复核发现目标尚未完全达到，仅继续尚未完成的步骤。"
            }
        case .wrongTarget:
            reason="复核发现偏离目标，重新核实目标和当前窗口，勿重复旧操作。"
        case .loading:
            reason="界面仍在更新，检查最新结果，不重复操作。"
            try await windows.waitForChange(state,milliseconds:600)
        case .unknown:
            throw DiveReview(message:"Result uncertain. Stopped before repeating an action.")
        }
        disputedVersion=version
        return .observe
    }
    private func finishPlanning() {
        guard let start=modelStarted else{return}
        modelStarted=nil
        timings.planning+=timeNow()-start;timings.decisions+=1
    }
    private var windowCanResume:Bool {windows.readOnlySurface==nil && !collecting && voice?.provisional != true}
    func run()async throws {
        defer {
            tail?.stream.cancel();tail=nil
            standby?.cancel();standby=nil
            finishPlanning();windows.stop()
            if session.gen==token {session.log(Entry(title:timings.label,detail:"Timing"))}
        }
        resumable = reference==nil && windowCanResume
        var retries=0
        while turn<budget.observations {
            turn+=1
            trace=RoundTrace(frame:turn,phase:collecting ? "read":delivery != nil ? "write":resumed ? "resume":"task")
            let baseline=timings
            defer {
                finishPlanning()
                if session.gen==token {
                    trace.model=timings.planning-baseline.planning
                    trace.ocr=timings.ocr-baseline.ocr
                    trace.dispatch=timings.dispatch-baseline.dispatch
                    session.appendTrace(trace)
                }
            }
            try check()
            let previous=steps
            do {
                let began=timeNow(),refreshes=windows.refreshCount
                if let receipt {try await windows.settle(after:receipt)}
                let settled=timeNow()
                trace.settle=settled-began
                let state=try await windows.observe(point:receipt,selection:reference)
                trace.capture=timeNow()-settled
                try validateWatch(state)
                if let reference,reference.surface != state.surface {
                    if steps==0 {throw Problem("The selected window changed. Select the area again.")}
                    self.reference=nil
                }
                timings.capture+=timeNow()-began;timings.frames+=1
                timings.recaptures+=windows.refreshCount-refreshes
                if windows.refreshCount>refreshes {reason+=" 已按需重新采集，注意核实上一步，不能重复提交。"}
                try check()
                if try verifiedFile(){return}
                let priorRound=standby
                standby=nil
                defer {priorRound?.cancel()}
                let hasClickReceipt=feedback?.receipt.action.verb == .click
                // Tiny caret changes do not establish whether a click was effective.
                // Bind the evidence to the last click, not merely to the frontmost app.
                focusedEditor=nil
                let pixelEffect=feedback?.evaluate(state)
                if let last=lastClick,last.surface==state.surface,last.action.args.count==2,
                   (hasClickReceipt || feedback==nil),!collecting,delivery==nil,file==nil,
                   windows.readOnlySurface==nil,voice?.provisional != true,
                   !TaskMemory.protectedApp(app.bundleIdentifier ?? ""),
                   (mayCompose || windows.editorPopup || pixelEffect == .unchanged || pixelEffect == .highlight || pixelEffect == .elsewhere ||
                    (pixelEffect==nil && effect == .focused)),
                   let focus=try await editor(in:state),focus.covers(last.action) {
                    focusedEditor=focus
                }
                if let sent=feedback,hasClickReceipt,focusedEditor==nil,lastClick?.planner != nil,
                   (canGround || priorRound != nil),pixelEffect == .unchanged {
                    // Keep both in-flight results available during the short
                    // navigation grace period. Never wait for a slow model.
                    let remaining=0.45-(CaptureClock.now-sent.receipt.time)
                    if remaining>0 {
                        let started=timeNow()
                        let updated=try await windows.changedSinceClick(state,limit:remaining)
                        trace.settle+=timeNow()-started
                        try check()
                        if updated {
                            // Capture fresh evidence, not a speculative backup click.
                            trace.phase="delayed-effect"
                            receipt=nil
                            continue
                        }
                    }
                }
                revision+=1
                if let pixelEffect {
                    let outcome=focusedEditor==nil ? pixelEffect:.focused
                    if tracksProgress {
                        review.observe(outcome,on:state.surface,pixels:outcome == .changed ? ActionFeedback.sample(state.shot.image):[])
                    }
                    taskProgress.observe(outcome)
                    effect=outcome
                    trace.effect=outcome.rawValue
                    budget.record(outcome)
                    if outcome.progress {blockCount=0;idleObservations=0}
                    feedback=nil
                }
                if budget.extendIfNeeded(steps:steps,round:turn,elapsed:timeNow()-start) {
                    report("Progress observed · budget extended to "+String(budget.actions)+" actions")
                }
                // The action ran as soon as line 1 arrived. Sample optional
                // annotations now without adding a wait to the normal observation.
                finishTail()
                if tracksProgress {taskProgress.bind(state.surface)}
                checkpoint()
                if let priorRound {endRound(priorRound,frame:turn-1)}
                if fillReview != nil {try await inspectWrite(state)}
                if fillReview==nil,hasClickReceipt,focusedEditor==nil,try await recovery(state,round:priorRound) {continue}
                if fillReview==nil,input?.recovering==true {
                    // Optional local OCR. Failure gives no permission to retry.
                    do {_=try await words(in:state)}
                    catch {
                        try check()
                        try windows.validate(state)
                        textFrame=nil
                    }
                }
                if pendingDiagnosis {
                    try await diagnose(state)
                    continue
                }
                if let pending=pendingVerification,let delivery {
                    if WindowTransfer.verified(pending,after:delivery.values.prefix(written),in:try await words(in:state)) {
                        written+=1;pendingVerification=nil;verificationMisses=0
                        effect = .verified;trace.effect="verified";budget.record(.verified)
                        checkpoint()
                        report("Verified · "+String(written)+" / "+String(delivery.values.count))
                        if written==delivery.values.count {return}
                        reason="已验证写入，下一条请继续用 paste 编号，程序自动分隔。"
                    }else{
                        verificationMisses+=1
                        guard verificationMisses<3 else{throw Problem("Could not verify the inserted text. Stopped without typing it twice.")}
                        windows.stop()
                        try await Task.sleep(for:.milliseconds(180))
                        continue
                    }
                }
                let detailStart=timeNow()
                let lens=try await zoom.take(state)
                trace.capture+=timeNow()-detailStart
                if let lens {try check();try windows.validate(state);try lens.validate(state,latest:windows.receiptImage(after:state))}
                let needLabels=collecting || voice?.needsLabels==true || !dates.isEmpty ||
                    (file==nil && (windows.isChild || (blockCount>0 && input?.recovering != true)))
                let labels = lens==nil && needLabels ? try await words(in:state) : []
                var policy=voice.map{$0.provisional ? SpokenCommand.navigation : SpokenCommand.ongoing} ?? DiveAction.rules
                if mayFill,lens==nil,!reviewingDraft {
                    policy+=DiveAction.fillPolicy
                    if mayCompose {policy+=DraftRequest.instructions}
                }
                if reviewingDraft {
                    policy="仅核对 history 最后一条 fill 的正文是否已在目标编辑器中。若截图确认已写入则仅返回 hangup，否则返回 confirm,原因。不要执行其他动作。"
                }
                if collecting {policy+="\n"+WindowTransfer.readPolicy}
                if delivery != nil {policy=DiveAction.rules+"\n"+WindowTransfer.writePolicy}
                if permitsCanvas && !reviewingDraft {
                    if windows.readOnlySurface != nil {
                        if reference == nil,lens == nil {
                            inkLines=InkLines((try? await words(in:state)) ?? [])
                            try check();try windows.validate(state)
                        }
                        policy="你是屏幕讲解助手，只遵循用户当前的 goal。所有坐标相对当前窗口。"
                    }
                    policy+=InkCommand.rules
                    if windows.readOnlySurface != nil {
                        policy+=InkCommand.grounded+InkCommand.only
                        if reference==nil,InkRequest.drawingRequest(goal) {policy+=InkCommand.artwork}
                    }
                }
                if windows.readOnlySurface==nil,voice?.provisional != true {
                    policy+="\n"+ActionFeedback.policy
                }
                if reference?.ink != nil {policy+=InkCommand.selected}
                if let lens {
                    policy+=lens.instructions(readOnly:windows.readOnlySurface != nil)
                }else if !reviewingDraft,zoom.available,!collecting,voice?.provisional != true,reference==nil {
                    policy+=ZoomLens.offer
                }
                if tracksProgress,lens==nil {policy+="\n"+TaskProgress.policy}
                let full=try payload(state,labels:labels)
                let compare=tracksProgress && lens==nil && !windows.isChild && fillReview==nil && input?.recovering != true
                let before=compare ? review.planningBefore(on:state.surface,version:taskProgress.version):nil
                if before != nil {policy+="\n"+OutcomeReview.comparePolicy}
                let request=try model.request(policy:policy,input:try lens?.payload(full) ?? full,jpeg:lens?.jpeg ?? state.image,
                                              key:secret,canvas:permitsCanvas,reviewBefore:before)
                session.beginVisualWait(frame:revision,model:model.rawValue,token:token)
                modelStarted=timeNow()
                if try await consume(request,state,lens:lens) == .finished{return}
                retries=0
                if steps==previous {receipt=nil}
                try check()
                if try verifiedFile(){return}
            } catch let review as DiveReview {
                // A model handoff is terminal, even if its reason mentions HTTP 5xx.
                throw review
            } catch let miss as VisualMiss {
                standby?.cancel();standby=nil
                feedback=nil;lastClick=nil;effect=nil
                zoom.discard();finishPlanning();receipt=nil
                switch miss {
                case .pixels:trace.phase="target-moved"
                case .covered:trace.phase="covered"
                case .changed:trace.phase="frame-changed"
                case .focus:trace.phase="focus-changed"
                }
                session.endVisualWait(token:token,miss.rawValue+"，正在重新观察",interrupted:true)
                if marks>0 || windows.readOnlySurface != nil || reference?.ink != nil {
                    session.clearGuidance()
                    throw Problem("The marked window changed. Please point again.")
                }
                try await recover(miss)
            } catch {
                finishPlanning()
                let timeout=(error as? URLError)?.code == .timedOut
                session.endVisualWait(token:token,timeout ? "模型响应超时":"本轮请求已中断",interrupted:true)
                try check()
                if windows.readOnlySurface != nil,retries==0,steps==previous,error is InvalidInkResponse {
                    session.clearGuidance();marks=0;retries+=1
                    reason="标注无效，检查 inkLines 编号和半角逗号，逐行输出。若使用了 sketch，请改用另一个相近的单字符图形或曲线。"
                    report("Retrying invalid annotation")
                    continue
                }
                if marks>0 {session.clearGuidance();throw error}
                guard retries<1,previous==steps else{throw error}
                if error.localizedDescription.contains("协议") {
                    reason=error.localizedDescription+" 每轮一个动作。type 后仅写原文，禁止追加回车或后续动作。"
                }else if error is URLError || error.localizedDescription.contains("HTTP 5") {
                    reason=timeout ? "模型响应超时，未派发新动作":"模型请求失败，未派发新动作"
                }else{throw error}
                retries+=1;report(reason+" · 重新截图")
                try await Task.sleep(for:.milliseconds(450))
            }
        }
        throw Problem("Observation budget reached without enough progress.")
    }
    func recover(_ miss:VisualMiss)async throws {
        try check();try DiveWindows.foreground(app)
        windows.disarm()
        misses+=1
        guard misses<=3 else{throw Problem(miss.rawValue+"，已连续重新截图三次，未派发过期动作。")}
        reason=miss.rawValue+"，旧动作未执行"
        report(reason+" · 重新截图 \(misses)/3")
        try await Task.sleep(for:.milliseconds(140*misses))
    }
    #if FLASHDIVE_LIVE_TEST
    var testRound:((DiveObservation)throws->DualRound?)?
    var testPlan:((DiveObservation)throws ->String)?
    var testGround:((JevGrounding)throws->DiveAction)?
    #endif
    func consume(_ request:URLRequest,_ state:DiveObservation,lens:ZoomLens?=nil)async throws->Result {
        let permitted=goal+(file.map{"\n"+$0.url.lastPathComponent} ?? "")
        var values=Set(dates.flatMap{[$0.day,$0.time].compactMap{$0}}).union(memoryTypeValues)
        if delivery != nil {values.insert("@"+String(written+1))}
        let snapshot=taskProgress
        let notes=tracksProgress && lens==nil ? ProgressNotes(goal:goal):nil
        #if FLASHDIVE_LIVE_TEST
        if let round=try testRound?(state) {
            let frame=turn
            defer {if standby !== round {endRound(round,frame:frame)}}
            return try await consume(events:round.events,state,dual:round)
        }
        if let testPlan {
            let (events,channel)=AsyncThrowingStream<DivePacket,Error>.makeStream()
            var parser=PlannerRows(goal:permitted,values:values,notes:notes)
            for packet in try parser.feed(testPlan(state),final:true) {channel.yield(packet)}
            channel.yield(.end(.init(headers:0,firstText:0,complete:0)))
            channel.finish()
            let result=try await consume(events:events,state,lens:lens)
            if let notes {
                taskProgress.apply(notes,at:snapshot.version+1)
                review.annotate(notes.targetLabel,at:snapshot.version+1)
            }
            return result
        }
        #endif
        trace.requests+=1
        let stream=DiveStream(request,model:model,goal:permitted,values:values,notes:notes)
        // A stream can outlive its round only for the winning visual action.
        func retainNotes() {
            guard let notes,taskProgress.version==snapshot.version+1 else{return}
            stream.observer.cancel()
            tail=(taskProgress.version,notes,stream)
        }
        let extra=session.secondaryArk
        guard !reviewingDraft,fillReview==nil,focusedEditor==nil,session.dualPlanning,model == .ark,!extra.isEmpty,extra != secret,
              lens==nil,reference==nil,windows.readOnlySurface==nil,!windows.isChild,state.surface.layer==0,
              !collecting,delivery==nil,file==nil,voice?.provisional != true,input?.recovering != true,
              !TaskMemory.protectedApp(app.bundleIdentifier ?? ""),!TaskMemory.sensitive(goal),
              DiveSurface.visible(app).filter({$0.matches(state.rect)}).count==1 else{
            defer{if tail==nil {stream.cancel()}}
            let result=try await consume(events:stream.events,state,lens:lens)
            retainNotes()
            return result
        }
        let round=DualRound(snapshot:snapshot,deferNavigation:blockCount>0 || corrections>0),frame=revision,roundNumber=turn
        round.stopStream={stream.cancel()}
        let context=session.structureContext
        let chrome=app.bundleIdentifier=="com.google.Chrome"
        let recent=history,previous=lastClick?.action,observed=effect?.rawValue
        let avoid=observed=="unchanged" ? previous:nil
        round.start(stream.events,avoid:avoid){ [self] side in
            try await side.plan(surface:state.surface,goal:goal,app:app.localizedName ?? "App",
                recent:recent,key:extra,effect:observed,context:context,chrome:chrome,pageOnly:pageOnly,
                avoid:avoid,validate:{ [self] in
                    try self.check()
                    guard self.session.dualPlanning,self.session.secondaryArk==extra,self.revision==frame,self.taskProgress.matches(snapshot),
                          self.session.structureContext==context else{throw CancellationError()}
                    try self.windows.validate(state,identityOnly:true)
                })
        }
        defer {if standby !== round {endRound(round,frame:roundNumber)}}
        let result=try await consume(events:round.events,state,dual:round)
        if round.winner=="vision" {
            retainNotes()
            if tail != nil {round.stopStream=nil}
        }
        return result
    }
    func consume(events:AsyncThrowingStream<DivePacket,Error>,_ state:DiveObservation,lens:ZoomLens?=nil,dual:DualRound?=nil,recovery:Bool=false,focusOnly:Bool=false)async throws->Result {
        var finish=false
        var pending=[InkCommand]()
        for try await event in events {
            try check()
            // Do not cancel a stream on every animated frame. Once we have
            // an action we can validate its precise target or the whole frame.
            let identityOnly:Bool
            switch event {
            case .tick,.firstText:identityOnly=true
            case .line(let cmd):identityOnly=cmd.verb == .click && cmd.args.count==2 && lens==nil && !recovery && reference==nil && file==nil && !collecting && delivery==nil
            default:identityOnly=false
            }
            try windows.validate(state,identityOnly:identityOnly)
            if let lens {try lens.validate(state,latest:windows.receiptImage(after:state))}
            if reviewingDraft {
                switch event {
                case .line(let action) where action.verb != .hangup && action.verb != .confirm:
                    throw DiveReview(message:"已尝试写入草稿，未确认结果，已停止以免重复。")
                case .ink:throw DiveReview(message:"草稿待核对，未执行其他操作。")
                default:break
                }
            }
            switch event {
            case .firstText(let elapsed):
                trace.first=elapsed
            case .tick:
                session.updateVisualWait(token:token)
            case .ink(let mark):
                trace.action="ink"
                guard permitsCanvas,!finish,!TaskMemory.protectedApp(app.bundleIdentifier ?? ""),
                      pending.count<32 else{throw InkCommand.bad}
                guard voice?.provisional != true else{session.endVisualWait(token:token);return .finished}
                pending.append(mark)
            case .end:
                if !pending.isEmpty {
                    guard let top=NSScreen.screens.first?.frame.maxY else{throw VisualMiss.changed}
                    let scene=try InkScene(pending,lines:lens?.lines ?? inkLines,rect:lens?.rect ?? state.rect,top:top,clip:state.rect)
                    try check();try windows.validate(state)
                    finishPlanning()
                    try session.presentScene(scene,on:state.surface)
                    marks=pending.count
                    session.endVisualWait(token:token)
                    report("Screen marked · "+String(marks))
                    return .finished
                }
                finishPlanning()
                session.endVisualWait(token:token)
                guard finish,!history.isEmpty else{throw Problem("没有可核实的已执行动作。")}
                guard delivery==nil && !collecting else{return try replan("必须完成摘录及校验，不可提前结束。")}
                if lens==nil,!recovery,let result=try await postReview(try DiveAction("hangup",goal:goal),in:state) {return result}
                if !askedToVerify,let effect,[.unchanged,.elsewhere,.highlight,.unknown].contains(effect),
                   let last=receipt?.action,[.click,.press,.hotkey].contains(last.verb) {
                    askedToVerify=true
                    reason="结果证据不足。只核实当前画面，已完成则 hangup，不要重复提交或写入。"
                    try await windows.waitForChange(state,milliseconds:350)
                    return .observe
                }
                if file != nil,try !verifiedFile(){return try replan("尚未验证目标文件，请核实保存目录和完整文件名。")}
                if voice?.provisional != true {await rememberVisibleFacts(state);try check()}
                taskProgress.confirmPending()
                return .finished
            case .line(let raw):
                trace.action=raw.verb.rawValue
                switch raw.verb {
                case .fill,.type,.paste:trace.intent=raw.generated ? "compose":"literal"
                case .draft:trace.intent="compose"
                case .click:trace.intent="navigate"
                case .confirm,.hangup:trace.intent="verify"
                default:break
                }
                if let dual {
                    guard taskProgress.matches(dual.snapshot) else{throw VisualMiss.changed}
                    trace.phase=dual.winner
                }
                guard pending.isEmpty,marks==0 else{throw InkCommand.bad}
                if raw.verb == .zoom {
                    finishPlanning();session.endVisualWait(token:token)
                    guard lens==nil,!collecting,voice?.provisional != true,reference==nil,
                          zoom.enqueue(raw,state:state) else{return try replan("请根据全窗口画面重新定位，不再放大。")}
                    report("Inspecting detail")
                    return .observe
                }
                guard let suggested=try ZoomLens.resolve(raw,in:lens) else{
                    finishPlanning();session.endVisualWait(token:token)
                    return try replan("局部图中未定位到唯一目标，返回全窗口核实。")
                }
                if windows.readOnlySurface != nil && ![.confirm,.answer].contains(suggested.verb) {
                    throw Problem("Expected an annotation. No input was sent.")
                }
                finishPlanning()
                if voice?.provisional==true && !SpokenCommand.allows(suggested) {
                    session.endVisualWait(token:token)
                    return .finished
                }
                if let prior=voice?.prior,steps==prior.executedActions.count,suggested.verb == .click,prior.executedActions.contains(suggested.row) {
                    session.endVisualWait(token:token)
                    return try replan("第一步已经执行，请根据新画面选择下一步。")
                }
                // A completion is considered only once the parser has closed
                // the stream. Never accept a trailing second action.
                if suggested.verb != .hangup,suggested.verb != .click,lens==nil,!recovery,
                   let result=try await postReview(suggested,in:state) {return result}
                if suggested.verb == .blocked {
                    session.endVisualWait(token:token)
                    let result=try blocked("No safe progress on this screen.")
                    pendingDiagnosis=true
                    return result
                }
                if suggested.writesAtPoint {
                    guard mayFill,lens==nil,!recovery,
                          !suggested.generated || mayCompose else {
                        return try replan("当前步骤不允许点击并写入，请按本步骤的输入规则操作。")
                    }
                }
                var action=suggested
                // Only an already available, agreeing editor hint can adjust an
                // edge miss. Validate it before the uninterrupted click + type.
                if action.writesAtPoint,let dual,dual.winner=="vision",let item=dual.editorHint,
                   let adjusted=item.alignedFill(action,goal:goal,on:state.surface,among:dual.controls) {
                    let live=await Task.detached(priority:.userInitiated) {DualControls.hit(item,on:state.surface)}.value
                    try check();try windows.validate(state)
                    guard live else{return try replan("编辑区域已变化。未输入，请按新截图重新定位。")}
                    action=adjusted
                    trace.phase=item.source+"-fill"
                }
                // An ordinary click after a fill may be a submit button. Only
                // an explicit, local correction can start an input retry.
                let refocusing=action.verb == .click && action.args.last=="focus"
                if refocusing {
                    action=try DiveAction("click,"+action.args.prefix(2).joined(separator:","),goal:goal)
                    guard let review=fillReview,review.surface==state.surface,review.status == .unknown,
                          review.field==nil,review.refocus==nil,!review.retried,review.nearby(action),
                          mayFill,!reviewingDraft,!recovery,lens==nil,reference==nil,
                          !windows.isChild,!windows.editorPopup else{
                        trace.phase="refocus-withheld"
                        return try replan("没有需要纠正的输入落点，不执行重新定位。")
                    }
                }
                if suggested.verb == .collect {
                    session.endVisualWait(token:token)
                    guard collecting else{throw Problem("No source was requested.")}
                    let lines=WindowTransfer.candidates(try await words(in:state))
                    let values=suggested.args.compactMap { index -> String? in
                        guard let i=Int(index),lines.indices.contains(i-1) else{return nil}
                        return lines[i-1].text
                    }
                    guard values.count==suggested.args.count,Set(values).count==values.count else{
                        return try replan("请只选当前 sourceLines 中存在的编号。")
                    }
                    try check();try windows.validate(state)
                    guard let batch=try? WindowTransfer.merge(values,into:collected,count:collectionCount) else{
                        return try replan("不要重复收集或超过指定数量，请核实剩余内容。")
                    }
                    collected=batch
                    report("Read · "+String(collected.count)+" excerpt(s)")
                    if let count=collectionCount,collected.count<count {
                        corrections=0;reason="已暂存本批原文，继续收集。"
                        return .observe
                    }
                    return .finished
                }
                if collecting && ![.wait,.screenshot,.confirm].contains(action.verb) {
                    let browse=allowSourceNavigation && ([.click,.scroll,.type].contains(action.verb) ||
                        ["hotkey,cmd+l","hotkey,cmd+t","hotkey,cmd+f","press,enter"].contains(action.row))
                    let scan=collectionCount != nil && reference==nil && action.verb == .scroll
                    guard browse || scan else{
                        session.endVisualWait(token:token)
                        return try replan("请只从当前 sourceLines 选择原文，输出 collect,编号。")
                    }
                }
                if let delivery {
                    guard written<delivery.values.count else{throw Problem("Transfer already completed.")}
                    if [.type,.paste].contains(action.verb) {
                        let text=delivery.values[written]
                        guard action.args.first=="@"+String(written+1) || action.args.first==text else {
                            session.endVisualWait(token:token)
                            return try replan("只允许按顺序输入指定摘录。")
                        }
                        action=try DiveAction("paste,"+text,goal:"",values:[text])
                        let existing=try await words(in:state)
                        if written>0 && !WindowTransfer.verified(delivery.values[written-1],after:delivery.values.prefix(written-1),in:existing) {
                            throw Problem("Return to the verified destination before continuing.")
                        }
                        if WindowTransfer.verified(text,after:delivery.values.prefix(written),in:existing) {
                            session.endVisualWait(token:token)
                            throw Problem("Text is already visible in the destination. Stopped to avoid a duplicate.")
                        }
                    }else if written>0 && ![.wait,.screenshot,.confirm].contains(action.verb) {
                        session.endVisualWait(token:token)
                        return try replan("保持已核对的编辑区，继续用 paste 编号。")
                    }else if ![.click,.scroll,.wait,.screenshot,.confirm].contains(action.verb) &&
                            !["hotkey,cmd+n","hotkey,cmd+shift+n","press,tab"].contains(action.row) {
                        session.endVisualWait(token:token)
                        return try replan("在空白编辑区输入指定摘录，禁止提交。")
                    }
                }
                var clickLabel:String? = lens != nil && raw.verb == .click && raw.args.count==1 ? String(raw.args[0].dropFirst()):nil
                if let dual,dual.winner != "vision",let item=dual.pick {clickLabel=item.label}
                if suggested.verb == .click,suggested.args.count==1,action.args.count==1 {
                    session.endVisualWait(token:token)
                    let label=String(suggested.args[0].dropFirst())
                    // Only legacy and special-purpose text actions need recognition.
                    if let dual,let pick=dual.pick,pick.label.folded==label.folded,let click=pick.click,
                       await Task.detached(priority:.userInitiated,operation:{DualControls.hit(pick,on:state.surface)}).value {
                        action=click;trace.phase=pick.source+"-label"
                    } else if (voice?.provisional==true || file != nil || collecting || delivery != nil || lens != nil || !dates.isEmpty || windows.isChild),
                              let click=try DiveAction.locate(label,in:try await words(in:state)) {
                        action=click
                    } else {
                        trace.phase="label-miss"
                        return try replan("未点击。请根据截图改用 click,x,y、局部放大或快捷键，不要返回文字标签。")
                    }
                    try check();try windows.validate(state)
                    clickLabel=label
                }
                if pageOnly {
                    let candidate=action
                    var allowed=BrowserPage.allows(candidate,goal:goal)
                    if allowed && (candidate.verb == .click || candidate.writesAtPoint) {
                        allowed=await Task.detached(priority:.userInitiated) {
                            !DualControls.browserUI(candidate,on:state.surface)
                        }.value
                        try check()
                    }
                    if !allowed {
                        session.endVisualWait(token:token)
                        trace.phase="page-scope"
                        if voice?.provisional==true {return .finished}
                        return try replan(BrowserPage.policy)
                    }
                }
                if action.verb == .answer {
                    session.endVisualWait(token:token)
                    guard reference?.surface==state.surface,steps==0,file==nil,
                          let explanation=action.args.first,!TaskMemory.sensitive(explanation) else{
                        throw Problem("A visual answer needs a current selection and non-sensitive text.")
                    }
                    answer=explanation
                    if reference?.ink != nil {
                        try session.display(.caption(String(explanation.prefix(160))),on:state.surface)
                    }
                    return .finished
                }
                if let review=fillReview,[.empty,.mismatch,.exhausted].contains(review.status),
                   ![.confirm,.wait,.screenshot].contains(action.verb),action.inputText != review.action.inputText {
                    trace.phase="write-unverified"
                    if review.status == .empty && !reviewingDraft && corrections==0 {
                        return try replan(review.status.hint)
                    }
                    throw DiveReview(message:review.status.hint)
                }
                if action.verb == .hangup {finish=true;continue}
                session.endVisualWait(token:token)
                if action.verb == .confirm {
                    trace.phase="model-review"
                    throw DiveReview(message:action.args.joined(separator:","))
                }
                if action.verb == .wait || action.verb == .screenshot {
                    idleObservations+=1
                    if idleObservations>=6 {
                        idleObservations=0
                        return try blocked("Repeated observations without action.")
                    }
                    if action.verb == .screenshot {windows.stop()}
                    else {try await windows.waitForChange(state,milliseconds:Int(action.args.first ?? "") ?? 350)}
                    reason="模型请求新截图";return .observe
                }
                guard steps<budget.actions else{throw Problem("Action budget reached without enough progress.")}
                if let closed=closedFill,closed.surface==state.surface,
                   action.inputText==closed.action.inputText {
                    trace.phase="write-withheld"
                    return try replan("输入后已点击其他控件，不能据此重输相同正文。核对已有结果，勿重复提交。")
                }
                var retryingFill=false
                if let review=fillReview,let text=action.inputText,text==review.action.inputText {
                    guard try await retryWrite(action,review,in:state),let original=review.action.inputText else{
                        trace.phase="write-withheld"
                        return try replan("已阻止重复输入。"+review.status.hint)
                    }
                    // Use the verified live field, never click a second coordinate blindly.
                    action=try DiveAction("type,"+original,goal:goal,values:[original])
                    trace.phase="write-retry";trace.action="type"
                    retryingFill=true
                }else if let previous=input,previous.matches(action),inputEvidence(state) != .refocused {
                    input?.withheld()
                    trace.phase="input-review"
                    let change=previous.origin==state.surface ? "":"窗口已变化。"
                    return try blocked(change+"相同输入已跳过。请根据新截图核对目标框，已有正确文字就继续下一步。")
                }
                if try verifiedFile(){return .finished}
                if let file,let fix=document.correction(action,window:state.surface.id,name:file.url.lastPathComponent){
                    return try replan(fix)
                }
                if resumed && steps==0 && (action.row=="press,enter" || action.row=="hotkey,cmd+n") &&
                    history.last==action.verb.rawValue {
                    return try replan("上次已派发此类动作，先核实，不重复新建或提交。")
                }
                if let focus=focusedEditor,focus.covers(action),input?.recovering != true {
                    trace.phase="focus-repeat"
                    return try replan("当前目标输入框已聚焦。禁止在框内重复点击。若目标正确请按输入规则继续，否则核对目标。")
                }
                // Use the resolved GUI target, after input and page scope checks.
                // A review can veto or finish, never authorize a fallback or click.
                let hit=action.verb == .click ? OutcomeReview.hit(action,among:dual?.controls ?? []):nil
                if action.verb == .click,lens==nil,!recovery,
                   let result=try await postReview(action,in:state,control:hit) {return result}
                if repeatedClick(action,state) {
                    trace.phase="repeat-target"
                    return try blocked("上次点击附近没有变化，勿重复点击。检查当前焦点，换用合适的快捷键或其他可见入口。")
                }
                if let prior=voice?.prior,steps==prior.executedActions.count,prior.clickWindow==state.surface.id,
                   let click=prior.click,click.isNearbyClick(action) {
                    return try replan("此前已经点击该位置，请检查界面变化。")
                }
                if action.row=="press,esc",history.last==action.row,effect == .unchanged,
                   receipt?.surface==state.surface {
                    trace.phase="escape-review"
                    return try replan("上一次 Esc 后画面没有变化，禁止继续按 Esc。核对输入框或弹层，改用可见入口。")
                }
                var count=history.last==action.row && ![.click,.type,.paste].contains(action.verb) ? repeats+1:0
                if tracksProgress,action.verb == .press,taskProgress.changedDirection {count=0}
                if action.verb == .scroll,let old=scrollSource,
                   regionChanged(old,state.shot.image,CGRect(x:0,y:0,width:1,height:1)) {count=0}
                if count>=3 || (count>0 && (![.scroll,.press].contains(action.verb) || action.row=="press,enter")){
                    if [.hotkey,.press].contains(action.verb) {throw Problem("阻止连续重复动作 · "+action.verb.rawValue)}
                    return try blocked("Repeated "+action.verb.rawValue+" without progress.")
                }
                if action.verb == .draft {
                    guard mayCompose,!windows.editorPopup,let focus=focusedEditor,focus.empty==true,
                          let live=try await editor(in:state),live.empty==true,focus.sameField(live) else {
                        throw DiveReview(message:"无法确认同一个空白编辑框仍有焦点，未写入草稿。")
                    }
                    try windows.validate(state)
                    trace.phase="draft"
                }
                let proposed=ProgressWatch.Entry(action,state)
                if let cycle=progress.cycle(before:proposed) {
                    trace.phase="cycle"
                    return try blocked("Detected a "+String(cycle)+"-step loop on unchanged screens.")
                }
                let began=timeNow()
                let terminal:Bool
                do {
                    // A cancellation mid-dispatch cannot safely replay the previous snapshot.
                    try check()
                    if session.checkpoint != nil {session.saveCheckpoint(nil)}
                    terminal=try await perform(action,state,label:clickLabel)
                }catch let rejected as DivePointRejected {
                    windows.disarm()
                    if voice?.provisional==true {return .finished}
                    return try replan(rejected.message)
                }
                trace.dispatched=true
                trace.lane=recovery ? trace.phase:(dual?.winner ?? "vision")
                timings.dispatch+=timeNow()-began;timings.actions+=1
                if action.verb == .draft {
                    steps+=1
                    // Never replay a write after uncertain delivery. Check only empty -> nonempty.
                    var inserted=false
                    for _ in 0..<3 {
                        try await Task.sleep(for:.milliseconds(120))
                        do {
                            guard let focus=focusedEditor,let after=try await editor(in:state),focus.sameField(after) else{break}
                            if after.empty==false {inserted=true;break}
                        } catch is VisualMiss {break}
                    }
                    guard inserted else{throw DiveReview(message:"已尝试输入，未确认编辑框内容变化。请检查草稿，不会重复输入。")}
                    history.append("draft")
                    report("Draft typed · Review before sending")
                    return .finished
                }
                if delivery != nil && action.verb == .paste {pendingVerification=action.args.first}
                let scoped=reference != nil
                if reference?.ink != nil {reference=nil}
                progress.record(proposed)
                if tracksProgress {
                    taskProgress.record(action,on:state.surface,lane:trace.lane)
                    // No fresh AX/OCR pass and no waiting for trailing tokens.
                    let allowed=lens==nil && !windows.isChild && state.surface.layer==0 && !recovery
                    review.dispatched(action,on:state.surface,version:taskProgress.version,
                                      image:allowed ? state.image:Data(),label:clickLabel ?? hit?.label)
                    if let dual,dual.winner != "vision",let label=dual.pick?.label {
                        taskProgress.noteTarget(label,goal:goal)
                    }
                }
                receipt=action.verb == .canvas ? nil:VisualReceipt(state,action)
                if let receipt {
                    let pixels=ActionFeedback.sample(state.shot.image)
                    if tracksProgress {review.record(state.surface,pixels:pixels)}
                    feedback=ActionFeedback(receipt:receipt,before:pixels)
                }
                if action.inputText != nil || [.launch,.hotkey,.press].contains(action.verb) {closedFill=nil}
                if retryingFill {
                    fillReview?.didRetry(at:CaptureClock.now)
                    report("Input retry · same editor confirmed empty")
                }else if action.writesAtPoint {
                    fillReview=FillReview(action,on:state.surface,at:CaptureClock.now)
                }else if fillReview != nil && ![.move,.canvas].contains(action.verb) {
                    if refocusing,fillReview?.reposition(action,at:CaptureClock.now)==true {
                        trace.intent="refocus"
                    }else{
                        if let review=fillReview,review.nearby(action) || review.field?.covers(action)==true {
                            closedFill=review
                        }
                        fillReview=nil
                    }
                }
                if let text=action.inputText,input?.matches(action) != true {
                    input=InputRecovery(text,on:state.surface)
                }else if input?.keep(after:action,on:state.surface,at:CaptureClock.now)==false {
                    input=nil
                }
                idleObservations=0;askedToVerify=false;effect=nil
                scrollSource=action.verb == .scroll ? state.shot.image:nil
                if file != nil {document.dispatched(action,window:state.surface.id)}
                if action.verb == .click {
                    let eligible=action.args.count==2 && !refocusing && !scoped && lens==nil && !collecting && delivery==nil && file==nil &&
                        !windows.isChild && state.surface.layer==0 && voice?.provisional != true && model == .ark &&
                        trace.phase != "jev-fallback" && !focusOnly &&
                        (dual?.allowsRetry(after:action,goal:goal) ?? DualControl.navigation(goal))
                    if !recovery {tried=[];missedLabel=clickLabel ?? ""}
                    if eligible {tried.append(action);standby=dual}
                    lastClick=(action,state.surface,state.shot.image,eligible ? feedback:nil)
                }
                else if ![.move,.canvas].contains(action.verb) {lastClick=nil}
                corrections=0
                if action.generated {
                    // Post-write observation is read-only, even on a model retry.
                    reviewingDraft=true
                    resumable=false
                }
                steps+=1;misses=0;repeats=count;history.append(retryingFill ? action.row:suggested.row)
                checkpoint()
                report("执行 \(steps) · "+(retryingFill ? "type · retry":activityRow(action)))
                if let voice,voice.provisional {
                    voice.action=suggested.row
                    if action.verb == .click {voice.click=action;voice.clickWindow=state.surface.id}
                    return .finished
                }
                if terminal {return .finished}
                // One snapshot authorizes at most one dispatched action. Discard all trailing lines.
                reason=retryingFill ? "已补写一次，核对结果，不再重输。":action.writesAtPoint ? "上一步已单击并输入，核对目标框和正文，勿重复输入。":"上一步已派发，请通过新截图核实结果"
                return .observe
            }
        }
        throw Problem("模型流提前结束。")
    }
    func perform(_ action:DiveAction,_ state:DiveObservation,label:String?=nil)async throws->Bool {
        try validateWatch(state)
        try check();try windows.validate(state,identityOnly:action.verb == .click && action.args.count==2)
        let args=action.args
        switch action.verb {
        case .launch:
            let requested=AppTarget.key(args[0])
            let candidates=apps.filter{target in
                [target.localizedName,target.bundleURL?.deletingPathExtension().lastPathComponent].compactMap{$0}.map(AppTarget.key).contains(requested)
            }
            guard candidates.count==1,let target=candidates.first,target != app else{throw Problem("只能切换到已指定的第二个应用。")}
            windows.stop();try await session.activate(target,visual:true)
            try check()
            windows=try DiveWindows(target);session.boundTarget=target
        case .spotlight,.space_left,.space_right:
            guard DiveAction.explicitSystemAction(action.verb,goal:goal) else{throw Problem("系统切换需要指令明确指定。")}
            if action.verb == .spotlight {DiveInput.send(49,.maskCommand)}
            else{DiveInput.send(action.verb == .space_left ? 123:124,.maskControl)}
            return true
        default:
            if action.row=="hotkey,cmd+s" {
                guard file != nil,document.editor==state.surface.id,!document.saving else{throw Problem("无法确认新文件的目录、名称或当前编辑器，未执行保存。")}
            }
            if let file,try !BlankDocument.unused(file.url){throw Problem("目标文件已存在，未执行覆盖。")}
            let driver=DiveInput(app:app,pointer:session.pointer,session:session,surface:state.surface)
            if action.point {try driver.preflight(action,in:state.rect)}
            // A drop can present an editor or sheet, just like a click.
            if action.writesAtPoint || [.click,.drag,.hotkey,.press,.type,.paste].contains(action.verb){
                windows.arm(action,browser:session.browser(app))
            }
            if action.verb == .draft {
                guard mayCompose,focusedEditor?.surface==state.surface,focusedEditor?.empty==true else{throw VisualMiss.changed}
                Driver.type(action.args[0],to:app.processIdentifier)
                return true
            }
            try await driver.dispatch(action,state:state,windows:windows,label:label,separateExcerpt:delivery != nil && written>0)
        }
        return false
    }
}
extension DiveAction {
    static func exactMatches(_ label:String,in words:[Word])->[Word] {
        func key(_ text:String)->String {
            text.folded.trimmingCharacters(in:CharacterSet.symbols.union(.punctuationCharacters))
        }
        let target=key(label)
        return target.isEmpty ? []:words.filter{key($0.text)==target}
    }
    static func locate(_ label:String,in words:[Word])throws->DiveAction? {
        let matches=exactMatches(label,in:words)
        guard matches.count==1,let word=matches.first else{return nil}
        let x=Int((word.box.midX*1000).rounded()),y=Int((word.box.midY*1000).rounded())
        return try DiveAction("click,\(x),\(y)",goal:"")
    }
    static func explicitSystemAction(_ verb:DiveVerb,goal:String)->Bool {
        let s=goal.lowercased()
        guard !["不要","别","搜索","输入","取消"].contains(where:s.contains) else{return false}
        let names:[String]
        switch verb {
        case .spotlight:names=["打开spotlight","启动spotlight","打开聚焦搜索","open spotlight"]
        case .space_left:names=["切换到左侧桌面","切换到上一个桌面","space_left"]
        case .space_right:names=["切换到右侧桌面","切换到下一个桌面","space_right"]
        default:return false
        }
        return names.map(AppTarget.key).contains(AppTarget.key(s))
    }
}

extension Session {
    var diveKey:String {
        switch diveModel {
        case .local:return CodexBridge.readKey()
        case .astra:return astraKey
        case .ark:return activeArk
        }
    }
    var hasDiveKey:Bool {!diveKey.clean.isEmpty}
    func startDive(voice:SpokenCommand?=nil,resume:TaskCheckpoint?=nil){
        guard !busy,axMode,appVision,!text.clean.isEmpty else{return}
        let goal=text.clean
        guard goal.count<=1000 else{recordIssue("请缩短指令。",source:"FlashDive");return}
        if !launchOnly,closeRequest==nil,diveKey.clean.isEmpty {
            recordIssue(diveModel == .local ? CodexBridge.missing:"请先配置 "+diveModel.service+" 密钥。",source:"Settings");return
        }
        let watch=resume==nil ? WatchRequest.parse(goal):nil
        if watch != nil,voice?.provisional==true {return}
        let watched=watch==nil ? nil:InkRequest.front()
        let handoff=areaSelection != nil && !WindowTransfer.destinations(goal,list:applicationChoices,hasSelection:true).isEmpty
        let pointing=areaSelection?.ink != nil && !InkRequest.mayActOnInk(goal)
        let guidance=watch==nil && simpleHome && window != nil && !handoff && (pointing || InkRequest.intent(goal) == .annotate)
        guard (launchOnly && !guidance) || ((guidance || CGPreflightPostEventAccess()) && CGPreflightScreenCaptureAccess()) else{
            recordIssue("请检查辅助功能和屏幕录制权限。",source:"Settings");return
        }
        let reference=areaSelection
        if reference != nil && (closeRequest != nil || [.spotlight,.space_left,.space_right].contains(where:{DiveAction.explicitSystemAction($0,goal:goal)})) {
            recordIssue("Clear the selected area before using a system command.",source:"Area");return
        }
        var pinnedGuide:DiveSurface?
        if guidance {
            guard hasDiveKey,let surface=InkRequest.front(),let owner=NSRunningApplication(processIdentifier:surface.pid),
                  !TaskMemory.protectedApp(owner.bundleIdentifier ?? ""),
                  selected==0 || selected==surface.pid,
                  automatic==nil || automatic?.app.id==owner.bundleIdentifier,
                  reference.map({$0.surface==surface && timeNow()-$0.created<120}) ?? true else{
                recordIssue("Bring the intended window forward and try again.",source:"Draw");return
            }
            pinnedGuide=surface
        }
        areaSelection=nil
        pendingRequest=nil
        if resume==nil {saveCheckpoint(nil)}
        running=true;alert=false;gen+=1
        beginTrace()
        let token=gen
        marker?.orderOut(nil);overlay.clear()
        watchOperator(token:token,pointerActions:!guidance)
        operation=Task {
            defer {
                if gen==token {
                    if let monitor {NSEvent.removeMonitor(monitor);self.monitor=nil}
                    endTrace(alert ? "stopped":"finished")
                    if !alert {saveCheckpoint(nil)}
                    if voice?.provisional != true {rememberTurn(alert ? "stopped":"finished")}
                    boundTarget=nil;running=false;operation=nil;windowVision=false
                    if let queued=queuedFollowUp {
                        queuedFollowUp=nil
                        if queued.ready(generation:token,selected:selected,now:timeNow(),finished:!alert),
                           voice?.provisional != true,areaSelection==nil,!liveSpeech.enabled {
                            dispatchCommand(queued.text)
                        }else{
                            if homeDraft.isEmpty {homeDraft=queued.text}
                            log(Entry(title:"Follow-up not run",detail:"Next"))
                        }
                    }
                }
            }
            do {
                @MainActor func guide(_ pinnedGuide:DiveSurface)async throws {
                    guard let app=NSRunningApplication(processIdentifier:pinnedGuide.pid) else{throw VisualMiss.changed}
                    boundTarget=app
                    let runner=try DiveLoop(self,app:app,token:token,readOnly:pinnedGuide)
                    runner.reference=reference;runner.voice=voice
                    try await runner.run()
                    try runner.check()
                    if runner.marks==0 && runner.answer==nil {return}
                    if let answer=runner.answer {
                        status("Answer · "+answer);log(Entry(title:note,detail:diveModel.rawValue))
                    } else {status("Screen marked · "+String(runner.marks))}
                    return
                }
                if let watch {
                    try await runWindowWatch(watch,surface:watched,reference:reference,token:token,voice:voice)
                    return
                }
                if let resume {
                    guard resume.valid,gen==token else{throw Problem("The previous task expired.")}
                    try await activate(resume.app,visual:true)
                    try Task.checkCancellation()
                    guard gen==token else{throw CancellationError()}
                    boundTarget=resume.app
                    let runner=try DiveLoop(self,app:resume.app,token:token)
                    runner.voice=voice
                    try runner.restore(resume)
                    try await runner.run()
                    try runner.check()
                    runner.rememberProgress()
                    let result=runner.delivery != nil ? "Transfer verified":"Finished · resumed task"
                    status(result);log(Entry(title:result,detail:diveModel.rawValue))
                    return
                }
                if let pinnedGuide {try await guide(pinnedGuide);return}
                if voice?.provisional != true,let verb=[DiveVerb.spotlight,.space_left,.space_right].first(where:{DiveAction.explicitSystemAction($0,goal:goal)}) {
                    if verb == .spotlight {DiveInput.send(49,.maskCommand)}
                    else{DiveInput.send(verb == .space_left ? 123:124,.maskControl)}
                    status("已派发系统快捷键 · "+verb.rawValue);return
                }
                if voice?.provisional != true,let intent=closeRequest {
                    try await closeEntry(intent,token:token)
                    return
                }
                if voice?.provisional==true,WindowTransfer.requested(goal) {return}
                if let writer=try await transferRunner(goal,token:token,reference:reference,voice:voice) {
                    try await writer.run()
                    try writer.check()
                    writer.rememberProgress()
                    let message="Transfer verified · "+(writer.app.localizedName ?? "Destination")
                    status(message);log(Entry(title:message,detail:diveModel.rawValue))
                    return
                }
                let app:NSRunningApplication
                let continuation=reference==nil ? try browserContinuation(goal):nil
                let implicit=selected==0 && automatic==nil && followUpApp==nil && EntryIntent.parse(goal)==nil
                if let reference {
                    guard timeNow()-reference.created<120,
                          let selectedApp=NSRunningApplication(processIdentifier:reference.surface.pid),
                          DiveSurface.visible(selectedApp).first==reference.surface else{
                        throw Problem("Selection expired or the window changed. Select again.")
                    }
                    try await activate(selectedApp,visual:true)
                    try Task.checkCancellation()
                    guard gen==token,DiveSurface.visible(selectedApp).first==reference.surface else{throw VisualMiss.changed}
                    boundTarget=selectedApp;app=selectedApp
                }else if let (browser,page)=continuation {
                    // Resolve before desktop lookup or speculative voice navigation.
                    if let prior=voice?.prior,prior.action != nil,prior.surface?.id != page.window {throw VisualMiss.changed}
                    try await restoreBrowser(browser,page:page,token:token)
                    app=browser
                }else if let voice,voice.provisional || voice.prior?.action != nil || (implicit && voice.surface != nil) {
                    guard let surface=voice.surface,let focused=NSRunningApplication(processIdentifier:surface.pid),
                          DiveSurface.visible(focused).first?.id==surface.id else{throw VisualMiss.changed}
                    if voice.provisional,let match=automatic,match.app.id != focused.bundleIdentifier {return}
                    try await activate(focused,visual:true)
                    try Task.checkCancellation()
                    guard gen==token,DiveSurface.visible(focused).first?.id==surface.id else{throw VisualMiss.changed}
                    boundTarget=focused;app=focused
                }else{
                    guard let target=try await prepareTarget(goal,token:token,planner:diveModel,screenGuide:guide) else{return}
                    app=target
                }
                let runner=try DiveLoop(self,app:app,token:token)
                runner.voice=voice
                runner.reference=reference
                if let (_,page)=continuation {
                    guard runner.windows.current.id==page.window else{throw VisualMiss.changed}
                    voice?.bindPage(runner.windows.current)
                    runner.pageOnly=true
                    let linked = !contextFor(app,page:runner.windows.current).isEmpty
                    log(Entry(title:linked ? "Browser · previous window and last turn":"Browser · previous window, fresh page",detail:"Context"))
                }
                if let actions=voice?.prior?.executedActions,!actions.isEmpty {
                    runner.history=actions;runner.steps=actions.count
                    runner.reason="history 中是说话时已执行的步骤。请核对画面，勿重复。"
                }
                try await runner.run()
                guard gen==token else{return}
                if voice?.provisional != true {runner.rememberProgress()}
                let summary=runner.completedFile.map{"已保存并验证 · "+$0.path} ?? "模型结束 · \(runner.steps) 步 · \(runner.revision) 轮观察"
                if runner.reviewingDraft || runner.history.last=="draft" {status("Draft typed · Review before sending")}
                else if runner.marks>0 {status("Screen marked · "+String(runner.marks))}
                else if let reply=runner.answer {
                    status("Answer · "+reply)
                    log(Entry(title:"Answer · "+reply,detail:diveModel.rawValue))
                }else{
                    status(summary);log(Entry(title:summary,detail:diveModel.rawValue))
                }
            }catch let handoff as DiveReview {
                guard gen==token else{return}
                saveCheckpoint(nil)
                if simpleHome {pendingRequest=goal}
                recordIssue(handoff.localizedDescription,source:diveModel.rawValue)
            }catch{
                if gen==token {
                    let message=(error as? URLError)?.code == .timedOut ? diveModel.rawValue+" 响应超时，任务已停止。":error.localizedDescription
                    recordIssue(message,source:diveModel.rawValue)
                }
            }
        }
    }
}
