import AppKit

struct DiveReview:LocalizedError {
    static let prefix="Review needed · "
    let message:String
    var errorDescription:String? {Self.prefix+(message.isEmpty ? "Please review the current screen.":message)}
}

@MainActor final class DiveLoop {
    let session:Session,token:Int,goal:String,model:DiveModel,secret:String
    let start=timeNow(),file:VisualFile?
    var windows:DiveWindows
    var apps:[NSRunningApplication]
    var voice:SpokenCommand?
    var history=[String]()
    private var actionHistory:DiveActionHistory
    let prompts:PromptCatalog
    private let chunksEnabled=UserDefaults.standard.object(forKey:"diveActionChunks")==nil || UserDefaults.standard.bool(forKey:"diveActionChunks")
    // Independent decisions also exist with batching disabled. Both pathways
    // require ordinary, foreground, unprotected visual control.
    private var directControl:Bool {
        !research && voice==nil && file==nil && !collecting && delivery==nil &&
            reference==nil && windows.readOnlySurface==nil && !windows.isChild && windows.current.layer==0 &&
            !TaskMemory.protectedApp(app.bundleIdentifier ?? "") && memoryTypeValues.isEmpty
    }
    private var chunkOptions:ActionChunk.Options {
        let allowed=chunksEnabled && directControl
        return .init(enabled:allowed,finalSpace:allowed && ActionChunk.permitsSpace(goal))
    }
    private var priorControl:(decision:ControlDecision,target:ChunkTarget)?
    var completedFile:URL?
    var answer:String?
    private var budget=DiveBudget()
    private var retryCooldown=DiveRetry.Cooldown()
    private var effects=DiveProgress()
    private var receiptNote=""
    private var gate=DiveTextGate()
    private var memory=DiveMemory()
    private var observedPage:String?
    private let taskMode=UserDefaults.standard.string(forKey:"diveTaskMode") ?? "auto"
    private var research:Bool {
        guard voice==nil,file==nil,!collecting,delivery==nil,windows.readOnlySurface==nil,reference==nil else{return false}
        return taskMode=="answer" || (taskMode != "actions" && DiveTurn.requested(goal))
    }
    var collecting=false,allowSourceNavigation=false
    var collected=[String]()
    var delivery:TaskMemory.Transfer?
    private var written=0
    private var pendingVerification:String?
    private var verificationMisses=0
    var reference:AreaReference?
    private(set) var marks=0
    private var inkLines=InkLines([])
    var permitsCanvas:Bool {session.simpleHome && session.window != nil && !collecting && delivery==nil && file==nil && !research}
    private var timings=TaskTimings()
    private(set) var receipt:VisualReceipt?
    private var progress=ProgressWatch()
    private var modelStarted:Double?
    private var textFrame:(id:CGWindowID,image:CGImage,words:[Word])?
    private func words(in state:DiveObservation)async throws->[Word] {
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
    var trace:DiveTrace?
    private var corrections=0
    private var lastClick:(action:DiveAction,surface:DiveSurface,image:CGImage)?
    var steps=0,revision=0,misses=0
    var reason="初始观察"
    var app:NSRunningApplication {windows.app}
    init(_ s:Session,app:NSRunningApplication,token:Int,readOnly:DiveSurface?=nil)throws {
        session=s;self.token=token;goal=s.text.clean;model=s.diveModel;secret=s.diveKey
        prompts=s.taskPrompts ?? PromptCatalog.snapshot()
        guard prompts.isComplete else {throw Problem("Missing prompt resources. Rebuild the app.")}
        actionHistory=DiveActionHistory(goal:s.text.clean,appKey:HomeConversation.key(app))
        file=readOnly == nil ? try VisualFile.requested(goal,root:s.documentRoot):nil
        document.content=file?.content ?? ""
        dates=file==nil ? TaskDate.resolve(goal):[]
        windows=try DiveWindows(app,readOnly:readOnly);apps=[app]
        if s.secondPID != 0 {
            guard let other=s.apps.first(where:{$0.processIdentifier==s.secondPID}),other != app,!other.isTerminated else{throw Problem("第二个应用已失效。")}
            apps.append(other)
        }
    }
    func check()throws {
        try Task.checkCancellation()
        guard session.gen==token,session.running,session.axMode,session.appVision,session.text.clean==goal,session.target==app else{throw CancellationError()}
        try budget.checkTime()
    }
    func report(_ line:String) {
        guard session.gen==token else{return}
        session.status(line);session.log(Entry(title:line,detail:String(format:"+%.2f s",timeNow()-start)))
    }
    private func retainHistory() {
        if actionHistory.appKey != HomeConversation.key(app) {
            actionHistory=DiveActionHistory(goal:goal,appKey:HomeConversation.key(app))
        }
        session.retainActionHistory(actionHistory,app:app,token:token)
    }
    func inherit(_ prior:SpokenCommand) {
        let actions=prior.executedActions
        guard !actions.isEmpty,prior.surface?.pid==app.processIdentifier else{return}
        for (idx,row) in actions.enumerated() {
            let resolved = idx==actions.count-1 ? (prior.click?.row ?? row):row
            actionHistory.record(.dispatched,action:resolved,frame:0,
                                 window:prior.clickWindow ?? prior.surface?.id ?? windows.current.id,
                                 label:row.hasPrefix("click,@") ? String(row.dropFirst(7)):"")
        }
        history=actions
        steps=actions.count
        reason="history 中 frame=0 的步骤在说话时已派发。请核对画面，继续未完成的部分，禁止重复操作。"
    }
    private func plannerPolicy(for state:DiveObservation)async throws->String {
        let mode:PlannerPolicy.Mode
        if windows.readOnlySurface != nil {
            mode = .guide
            if reference==nil {
                inkLines=InkLines((try? await words(in:state)) ?? [])
                try check();try windows.validate(state)
            }
        } else if collecting {mode = .read}
        else if delivery != nil {mode = .write}
        else if let voice {mode = voice.provisional ? .voicePreview:.voice}
        else {mode = research ? .research:.actions}
        let left=budget.remaining(steps,revision)
        return PlannerPolicy(prompts:prompts,mode:mode,canvas:permitsCanvas,
                             drawing:mode == .guide && reference==nil && InkRequest.drawingRequest(goal),
                             marked:reference?.ink != nil,exhausted:left["frames"]==0 || left["steps"]==0).render()
    }
    func payload(_ state:DiveObservation,labels:[Word]=[])throws->String {
        var info:Ark.Object=["goal":goal,"app":app.localizedName ?? "App","apps":apps.compactMap{$0.localizedName},
            "revision":revision,"change":reason,"history":actionHistory.payload,
            "coordinateSpace":["unit":"normalized_0_to_1000_each_axis","topLeft":[0,0],"center":[500,500],"bottomRight":[1000,1000]] as [String:Any]]
        info["surface"]=state.surface.layer>0 ? "popup":(windows.isChild ? "childWindow":"mainWindow")
        info["clock"]=clock
        info["budget"]=budget.remaining(steps,revision)
        if !research {info["actionChunk"]=chunkOptions.payload}
        if !receiptNote.isEmpty {info["lastEffect"]=receiptNote}
        if let reference,reference.surface==state.surface {
            info["selectedArea"]=reference.coordinates
            if let ink=reference.ink {info["userInk"]=ink.metadata}
        }
        if collecting {
            info["sourceLines"]=WindowTransfer.labels(labels)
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
        if research {
            info["taskMemory"]=memory.payload
            let field=gate.hint(app:app,state:state,goal:goal)
            info["inputGate"]=field
            trace?.record("field",["frame":revision,"state":field,"sourceAvailable":observedPage != nil])
            if let page=observedPage {info["source"]=["frame":revision,"host":URL(string:page)?.host ?? ""] as [String:Any]}
        }
        if !dates.isEmpty {info["dates"]=dates.map(\.fields)}
        if windows.readOnlySurface != nil,!inkLines.words.isEmpty {info["inkLines"]=inkLines.fields}
        if !collecting && !labels.isEmpty {
            info["landmarks"]=labels.filter{(1...36).contains($0.text.count)}.prefix(64).map{ w in
                [w.text,String(Int(w.box.midX*1000)),String(Int(w.box.midY*1000))]
            }
        }
        let context=session.contextFor(app)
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
    private func replan(_ message:String, prefix:String="未执行上一个建议。")throws->Result {
        try check()
        corrections+=1
        trace?.record("replan",["frame":revision,"attempt":corrections,"allowed":true],text:message)
        reason=prefix+message
        report(reason+" · 重新截图")
        return .observe
    }
    private func repeatedClick(_ action:DiveAction,_ state:DiveObservation)->Bool {
        guard action.verb == .click,let old=lastClick,old.surface==state.surface,
              action.isNearbyClick(old.action) else{return false}
        guard let x=Double(action.args[0]),let y=Double(action.args[1]) else{return false}
        let point=CGRect(x:x/1000-0.06,y:y/1000-0.04,width:0.12,height:0.08)
        return !regionChanged(old.image,state.shot.image,point.intersection(CGRect(x:0,y:0,width:1,height:1)))
    }
    private func finishPlanning() {
        guard let start=modelStarted else{return}
        modelStarted=nil
        timings.planning+=timeNow()-start;timings.decisions+=1
    }
    func run()async throws {
        defer {
            finishPlanning();windows.stop()
            if session.gen==token {session.log(Entry(title:timings.label,detail:"Timing"))}
        }
        trace?.record("budget_config",["steps":budget.steps,"frames":budget.frames,"seconds":budget.seconds,
                                      "taskMode":["auto","actions","answer"].contains(taskMode) ? taskMode:"auto",
                                      "research":research,"promptRevision":prompts.revision,"actionChunks":chunkOptions.enabled])
        retainHistory()
        while true {
            do {try await runSegment();return}
            catch let limit as DiveBudget.Limit {
                try await requestExtension(limit)
            }
        }
    }
    private func requestExtension(_ limit:DiveBudget.Limit)async throws {
        guard voice==nil,file==nil,windows.readOnlySurface==nil,!collecting,delivery==nil,session.gen==token,session.running else{throw limit}
        let surface=windows.current
        priorControl=nil
        windows.stop();windows.disarm()
        session.endVisualWait(token:token,limit.rawValue,interrupted:true)
        trace?.record("budget_pause",["frame":revision,"steps":steps,"reason":limit.rawValue])
        report(limit.rawValue+" · Continue or stop")
        session.budgetPause=limit.rawValue
        defer {if session.gen==token {session.budgetPause=nil}}
        let deadline=timeNow()+300
        while session.budgetPause != nil {
            try Task.checkCancellation()
            guard session.gen==token,session.running,timeNow()<deadline else {throw Problem("Budget approval expired.")}
            try await Task.sleep(for:.milliseconds(150))
        }
        try Task.checkCancellation()
        guard session.gen==token,session.running,session.target==app,session.text.clean==goal,
              session.diveModel==model,try BrowserWindowSelection.initial(DiveSurface.visible(app,panels:true),app:app)==surface else {
            throw Problem("目标窗口不再匹配，未继续。")
        }
        try await session.activate(app,visual:true)
        try Task.checkCancellation()
        guard session.gen==token,session.running,try !windows.sync(),windows.current==surface else{throw VisualMiss.changed}
        budget.renew(steps:steps,frame:revision)
        reason="用户确认增加本段预算。以新截图为准，未执行中断时的建议，不要重复已完成动作。"
        trace?.record("budget_resume",["frame":revision,"steps":steps])
    }
    private func waitForRateLimit()async throws {
        guard retryCooldown.pending else{return}
        var displayed = -1
        while retryCooldown.remaining()>0 {
            try check()
            let left=retryCooldown.remaining(),seconds=Int(min(3600,ceil(left)))
            if seconds != displayed {
                session.status("HTTP 429 · 等待 \(left>3600 ? "≥":"")\(seconds) 秒后重试 · 可停止")
                displayed=seconds
            }
            try await Task.sleep(for:.milliseconds(min(250,max(1,left*1000))))
        }
        try check()
        retryCooldown.clear()
        reason="限流等待已结束。将重新截图并重新决策，未重放旧请求或旧动作。"
        trace?.record("retry_ready",["frame":revision,"cause":"rateLimit"])
        report(reason)
    }
    private func runSegment()async throws {
        var retries=DiveRetry()
        while true {
            try check()
            try budget.checkFrame(revision)
            try await waitForRateLimit()
            let previous=steps
            revision+=1
            do {
                let began=timeNow(),refreshes=windows.refreshCount
                if let receipt {try await windows.settle(after:receipt)}
                let state=try await windows.observe(point:receipt,selection:reference)
                if let reference,reference.surface != state.surface {
                    if steps==0 {throw Problem("The selected window changed. Select the area again.")}
                    self.reference=nil
                }
                timings.capture+=timeNow()-began;timings.frames+=1
                timings.recaptures+=windows.refreshCount-refreshes
                if windows.refreshCount>refreshes {reason+=" 已按需重新采集，注意核实上一步，不能重复提交。"}
                try check()
                if try verifiedFile(){return}
                receiptNote=effects.observe(state,app:app)
                actionHistory.observe(frame:revision,window:state.surface.id,feedback:receiptNote)
                retainHistory()
                if research {
                    observedPage=DiveMemory.currentPage(app,state)
                    memory.observe(frame:revision,page:observedPage)
                }
                trace?.record("effect",["frame":revision,"feedback":receiptNote,"research":research])
                trace?.record("observe",["frame":revision,"window":state.surface.id,"serial":state.shot.serial,"streamStarts":windows.streamStarts,
                    "bundle":app.bundleIdentifier ?? "unknown","width":state.shot.image.width,"height":state.shot.image.height,
                    "steps":steps,"previousTurns":session.contextFor(app).count],text:reason,jpeg:state.image)
                if let pending=pendingVerification,let delivery {
                    if WindowTransfer.visible(pending,in:try await words(in:state)) {
                        written+=1;pendingVerification=nil;verificationMisses=0
                        report("Verified · "+String(written)+" / "+String(delivery.values.count))
                        if written==delivery.values.count {return}
                        reason="已验证写入，下一条请另起一行。"
                    }else{
                        verificationMisses+=1
                        guard verificationMisses<3 else{throw Problem("Could not verify the inserted text. Stopped without typing it twice.")}
                        windows.stop()
                        try await Task.sleep(for:.milliseconds(180))
                        continue
                    }
                }
                let labels = collecting || !dates.isEmpty || (file==nil && windows.isChild) ? try await words(in:state) : []
                let policy=try await plannerPolicy(for:state)
                let request=try model.request(policy:policy,input:payload(state,labels:labels),jpeg:state.image,key:secret,canvas:permitsCanvas,research:research)
                try check();try windows.validate(state)
                session.beginVisualWait(frame:revision,model:model.rawValue,token:token)
                modelStarted=timeNow()
                if try await consume(request,state) == .finished{return}
                retries.reset()
                if steps==previous {receipt=nil}
                try check()
                if try verifiedFile(){return}
            } catch let limit as DiveBudget.Limit {
                finishPlanning();throw limit
            } catch let review as DiveReview {
                finishPlanning();throw review
            } catch let miss as VisualMiss {
                finishPlanning();receipt=nil
                trace?.record("stale",["frame":revision,"reason":miss.rawValue,"misses":misses+1])
                session.endVisualWait(token:token,"画面更新，已撤销旧请求",interrupted:true)
                if marks>0 || windows.readOnlySurface != nil || reference?.ink != nil {
                    session.clearGuidance()
                    throw Problem("The marked window changed. Please point again.")
                }
                try await recover(miss)
            } catch {
                finishPlanning()
                try Task.checkCancellation()
                trace?.failure(error,frame:revision,phase:"loop")
                let timeout=(error as? URLError)?.code == .timedOut
                let limited=(error as? ArkHTTPFailure)?.status==429
                session.endVisualWait(token:token,limited ? "模型限流，准备等待重试":(timeout ? "模型响应超时":"本轮请求已中断"),interrupted:true)
                try check()
                if windows.readOnlySurface != nil,steps==previous,error is InvalidInkResponse {
                    session.clearGuidance();marks=0
                    reason="标注无效，检查 inkLines 编号和半角逗号，逐行输出。若使用了 sketch，请改用另一个相近的单字符图形或曲线。"
                    report("Retrying invalid annotation")
                    continue
                }
                if marks>0 {session.clearGuidance();throw error}
                guard let retry=retries.recover(error,actionCommitted:previous != steps) else{
                    if limited,previous==steps,retries.rateLimitFailures>=DiveRetry.rateLimitDelays.count {
                        throw Problem("模型接口持续限流（HTTP 429），已等待并连续重试 \(DiveRetry.rateLimitDelays.count) 次，仍未恢复。请稍后再试；未重放任何旧动作。")
                    }
                    throw error
                }
                if retry.cause == .rateLimit {
                    windows.stop();windows.disarm();receipt=nil
                    retryCooldown.schedule(retry.delay)
                    reason="模型接口限流（HTTP 429），等待后自动重试 \(retry.attempt)/\(DiveRetry.rateLimitDelays.count)。未派发动作。"
                    var info:[String:Any]=["frame":revision,"cause":retry.cause.rawValue,"attempt":retry.attempt,"delaySeconds":retry.delay]
                    if let delay=retry.serverDelay {info["retryAfterSeconds"]=delay}
                    trace?.record("retry_wait",info,text:reason)
                    report(reason)
                    continue
                }
                if retry.cause == .protocol {
                    reason=error.localizedDescription+(research ? " 只返回一个合法 JSON 对象；有结论就用 answer。":" 每轮一个动作。type 后仅写原文，禁止追加回车或后续动作。")
                }else{
                    reason=timeout ? "模型响应超时，未派发新动作":"模型请求失败，未派发新动作"
                }
                trace?.record("retry",["frame":revision,"cause":retry.cause.rawValue],text:reason)
                report(reason+" · 重新截图")
                try await Task.sleep(for:.seconds(retry.delay))
            }
        }
    }
    func recover(_ miss:VisualMiss)async throws {
        try check();try DiveWindows.foreground(app)
        windows.disarm()
        misses+=1
        reason=miss.rawValue+"，未派发的后续动作已丢弃。请按 history 核实已派发部分。"
        report(reason+" · 重新截图 \(misses)")
        try await Task.sleep(for:.milliseconds(140*min(misses,5)))
    }
    func consume(_ request:URLRequest,_ state:DiveObservation)async throws->Result {
        let permitted=goal+(file.map{"\n"+$0.url.lastPathComponent} ?? "")
        var values=Set(dates.flatMap{[$0.day,$0.time].compactMap{$0}}).union(memoryTypeValues)
        if delivery != nil {values.insert("@"+String(written+1))}
        let reply=trace.map{DiveReplyTrace($0,frame:revision)}
        let stream=DiveStream(request,model:model,goal:permitted,values:values,reply:reply,research:research)
        defer{stream.cancel();reply?.complete()}
        return try await consume(events:stream.events,state)
    }
    func consume(events:AsyncThrowingStream<DivePacket,Error>,_ state:DiveObservation)async throws->Result {
        var finish=false
        var pending=[InkCommand]()
        for try await event in events {
            try check()
            try windows.validate(state)
            switch event {
            case .tick:
                session.updateVisualWait(token:token)
            case .ink(let mark):
                guard permitsCanvas,!finish,!TaskMemory.protectedApp(app.bundleIdentifier ?? ""),
                      pending.count<32 else{throw InkCommand.bad}
                guard voice?.provisional != true else{session.endVisualWait(token:token);return .finished}
                pending.append(mark)
            case .end:
                if !pending.isEmpty {
                    guard let top=NSScreen.screens.first?.frame.maxY else{throw VisualMiss.changed}
                    let scene=try InkScene(pending,lines:inkLines,rect:state.rect,top:top)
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
                guard finish,steps>0 else{throw Problem("没有可核实的已执行动作。")}
                if file != nil,try !verifiedFile(){return try replan("尚未验证目标文件，请核实保存目录和完整文件名。")}
                if voice?.provisional != true {await rememberVisibleFacts(state);try check()}
                return .finished
            case .turn(let turn):
                guard research else{throw Problem("未启用调研协议。")}
                if let old=observedPage, DiveMemory.currentPage(app,state) != old {throw VisualMiss.changed}
                try check();try windows.validate(state)
                finishPlanning()
                session.endVisualWait(token:token)
                if let result=memory.result(turn) {
                    session.diveAnswer=result
                    trace?.record("answer",["frame":revision,"sourceCount":result.sources.count],text:result.display)
                    return .finished
                }
                guard let turnAction=turn.action else{throw Problem("调研协议缺少动作。")}
                memory.remember(turn,frame:revision)
                trace?.record("memory",["frame":revision,"count":memory.facts.count],text:turn.finding)
                if budget.remaining(steps,revision)["frames"]==0 {throw DiveBudget.Limit.frames}
                if let trace {trace.record("proposal",["frame":revision,"action":trace.action(turnAction)])}
                if let outcome=try await handleAction(turnAction,state,finish:&finish) {return outcome}
            case .chunk(let actions):
                guard pending.isEmpty,marks==0,!finish,!research else{throw Problem("动作协议不允许混合输出。")}
                finishPlanning();session.endVisualWait(token:token)
                return try await executeChunk(actions,state)
            case .line(let suggested):
                guard !research else{throw Problem("调研协议需要完整回复。")}
                guard pending.isEmpty,marks==0 else{throw InkCommand.bad}
                if windows.readOnlySurface != nil && ![.confirm,.answer].contains(suggested.verb) {
                    throw Problem("Expected an annotation. No input was sent.")
                }
                finishPlanning()
                if let trace {trace.record("proposal",["frame":revision,"action":trace.action(suggested)])}
                if let outcome=try await handleAction(suggested,state,finish:&finish) {return outcome}
            }
        }
        try check()
        throw Problem("模型流提前结束。")
    }
    private func executeChunk(_ actions:[DiveAction],_ state:DiveObservation)async throws->Result {
        let plan=try ActionChunk(actions,options:chunkOptions)
        guard plan.kind != .single,let first=actions.first else{throw Problem("动作协议：空序列。")}
        let base=steps
        var stage=ChunkRefusal.Stage.bind
        do {
            var resolved=first
            if plan.kind == .adjustment,first.args.count==1 {
                guard let click=try DiveAction.locate(String(first.args[0].dropFirst()),in:try await words(in:state)) else{
                    throw ChunkRefusal(.unresolvedLabel)
                }
                resolved=click
            }
            try check();try windows.validate(state)
            let target=try ChunkTarget(plan,action:resolved,state:state,app:app)
            trace?.record("chunk_start",["frame":revision,"count":actions.count,"kind":plan.kind.rawValue])
            defer {trace?.record("chunk_end",["frame":revision,"count":actions.count,"sent":steps-base])}
            try await plan.execute { index,proposal in
                try self.check();try self.budget.checkStep(self.steps)
                var current=state
                if index>0 {
                    stage = .checkpoint
                    guard let last=self.receipt else{throw ChunkRefusal(.missingReceipt)}
                    current=try await self.windows.checkpoint(state,after:last)
                }
                stage = .dispatch
                try self.check()
                if let trace=self.trace {trace.record("proposal",["frame":self.revision,"action":trace.action(proposal)])}
                let action=plan.kind == .adjustment ? resolved:proposal
                var finish=false
                _=try await self.handleAction(action,current,finish:&finish,chunkTarget:target)
                return self.steps==base+index+1
            }
            return .observe
        } catch let failure as ChunkRefusal {
            let sent=steps-base
            trace?.record("chunk_rejected",failure.metadata(plan,frame:revision,stage:stage,sent:sent))
            try check();try DiveWindows.foreground(app)
            if stage != .bind {windows.disarm()}
            // Keep the last actual receipt for settling. Never retry the prefix,
            // substitute a click, or claim nothing was sent after a partial plan.
            return try replan(failure.feedback(sent:sent),prefix:"")
        } catch let miss as VisualMiss {
            trace?.record("chunk_stale",["frame":revision,"kind":plan.kind.rawValue,"stage":stage.rawValue,
                "count":actions.count,"sent":steps-base,"reason":miss.rawValue])
            throw miss
        }
    }
    private func handleAction(_ suggested:DiveAction,_ state:DiveObservation,finish:inout Bool,chunkTarget:ChunkTarget?=nil)async throws->Result? {
        if voice?.provisional==true && !SpokenCommand.allows(suggested) {
            session.endVisualWait(token:token)
            return .finished
        }
        if let prior=voice?.prior,steps==prior.executedActions.count,suggested.verb == .click,prior.executedActions.contains(suggested.row) {
            session.endVisualWait(token:token)
            return try replan("第一步已经执行，请根据新画面选择下一步。")
        }
        var action=suggested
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
            collected=values
            report("Read · "+String(values.count)+" excerpt(s)")
            return .finished
        }
        if collecting && ![.wait,.screenshot,.confirm].contains(action.verb) {
            let browse=allowSourceNavigation && ([.click,.scroll,.type].contains(action.verb) ||
                ["hotkey,cmd+l","hotkey,cmd+t","hotkey,cmd+f","press,enter"].contains(action.row))
            guard browse else{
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
                if WindowTransfer.visible(text,in:try await words(in:state)) {
                    session.endVisualWait(token:token)
                    throw Problem("Text is already visible in the destination. Stopped to avoid a duplicate.")
                }
            }else if ![.click,.scroll,.wait,.screenshot,.confirm].contains(action.verb) &&
                    !["hotkey,cmd+n","hotkey,cmd+shift+n","press,tab"].contains(action.row) {
                session.endVisualWait(token:token)
                return try replan("在空白编辑区输入指定摘录，禁止提交。")
            }
        }
        var clickLabel:String?
        if suggested.verb == .click,suggested.args.count==1 {
            session.endVisualWait(token:token)
            session.status("Locating control…")
            let label=String(suggested.args[0].dropFirst())
            let words=try await words(in:state)
            try check();try windows.validate(state)
            guard let click=try DiveAction.locate(label,in:words) else{
                if voice?.provisional==true {return .finished}
                return try replan("文字不唯一或无法精确定位，请改用当前截图中的坐标或快捷键。")
            }
            action=click;clickLabel=label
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
        if action.verb == .hangup {finish=true;return nil}
        session.endVisualWait(token:token)
        if action.verb == .confirm {throw DiveReview(message:action.args.joined(separator:","))}
        if action.verb == .wait || action.verb == .screenshot {
            let milliseconds=Int(action.args.first ?? "") ?? 350
            trace?.record("observation_wait",["frame":revision,"milliseconds":milliseconds])
            if action.verb == .screenshot {windows.stop()}
            else {try await windows.waitForChange(state,milliseconds:milliseconds,check:{try self.check()})}
            reason="模型请求新截图";return .observe
        }
        try budget.checkStep(steps)
        if try verifiedFile(){return .finished}
        if let file,let fix=document.correction(action,window:state.surface.id,name:file.url.lastPathComponent){
            return try replan(fix)
        }
        if let prior=voice?.prior,steps==prior.executedActions.count,prior.clickWindow==state.surface.id,
           let click=prior.click,click.isNearbyClick(action) {
            return try replan("此前已经点击该位置，请检查界面变化。")
        }
        var nextGate=gate
        if research {
            do {
                if action.row=="press,enter" && !gate.hasPending {
                    throw Problem("未验证当前搜索文字，不能提交。请先输入搜索词。")
                }
                try nextGate.checkNext(action,app:app,state:state)
                if action.verb == .type || action.verb == .paste {
                    try nextGate.prepare(action.args[0],app:app,state:state,goal:goal)
                }
            } catch let blocked as Problem {
                trace?.record("reject",["frame":revision,"reason":"input_gate","pending":gate.hasPending],text:blocked.localizedDescription)
                return try replan(blocked.localizedDescription)
            }
        }
        let clickSafety=action.verb == .click ? DiveClickSafety.assess(action,app:app,state:state):nil
        if research,let blocked=clickSafety?.blockReason {
            trace?.record("reject",["frame":revision,"reason":"read_only_target"],text:blocked)
            return try replan(blocked)
        }
        // Bind single controls independently, including the first key after a
        // chunk. A failed optional binding never relaxes the ordinary gates.
        let control:ControlDecision.Kind?
        if action.row=="press,space" || action.verb == .click,directControl {
            control = .init(action,spaceAllowed:action.verb == .press && ActionChunk.permitsSpace(goal))
        }else{control=nil}
        var target=chunkTarget
        var renewed:ControlDecision.Kind?
        var repeatCheck="notEligible"
        if chunkTarget==nil,let control {
            do {
                let bound=try ChunkTarget(control:control,action:action,state:state,app:app)
                target=bound
                if let priorControl {
                    renewed=try priorControl.decision.renewed(action,kind:control,state:state,frame:revision,
                        surfaceRevision:windows.revision,sameTarget:bound.sameIdentity(as:priorControl.target))
                }else{repeatCheck="noPriorBinding"}
            }catch let failure as ChunkRefusal {repeatCheck=failure.code.rawValue}
            catch let denial as ControlDecision.Denial {repeatCheck=denial.rawValue}
        }
        let safeClick=clickSafety?.mayRepeat==true || (action.verb == .click && chunkTarget != nil)
        let checkedInput=research && ([DiveVerb.type,.paste].contains(action.verb) ||
            ["hotkey,cmd+a","press,enter"].contains(action.row))
        if repeatedClick(action,state) && !safeClick && renewed != .adjustment {
            trace?.record("reject",["frame":revision,"reason":"nearby_click_unchanged","check":repeatCheck,"x":action.args[0],"y":action.args[1]])
            return try replan("上次点击未见变化，且无法确认此目标可以安全重复操作。请核实结果或更换入口。")
        }
        if let why=effects.rejection(action,state:state,verifiedReadOnly:safeClick || checkedInput,renewed:renewed) {
            trace?.record("reject",["frame":revision,"reason":"repeat","check":repeatCheck],text:why)
            return try replan(why)
        }
        let proposed=ProgressWatch.Entry(action,state)
        let cycle=chunkTarget==nil ? progress.cycle(before:proposed):nil
        if let trace {trace.record("dispatch_start",["frame":revision,"action":trace.action(action)])}
        let began=timeNow()
        let terminal:Bool
        do {
            terminal=try await perform(action,state,label:clickLabel,chunkTarget:target)
        } catch let failure as ChunkRefusal where chunkTarget==nil {
            windows.disarm();priorControl=nil
            try check();try DiveWindows.foreground(app)
            trace?.record("reject",["frame":revision,"reason":"control_target","check":failure.code.rawValue])
            return try replan(failure.hint)
        }
        if let renewed,let priorControl {
            trace?.record("control_redecided",["frame":revision,"previousFrame":priorControl.decision.frame,"kind":renewed.rawValue])
        }
        timings.dispatch+=timeNow()-began;timings.actions+=1
        actionHistory.record(.dispatched,action:action.row,frame:revision,window:state.surface.id,label:clickLabel ?? "")
        retainHistory()
        if let trace {trace.record("dispatched",["frame":revision,"step":steps+1,"action":trace.action(action)])}
        gate=nextGate
        effects.committed(action,state:state,app:app,inChunk:chunkTarget != nil)
        if delivery != nil && action.verb == .paste {pendingVerification=action.args.first}
        if reference?.ink != nil {reference=nil}
        progress.record(proposed)
        receipt=action.verb == .canvas ? nil:VisualReceipt(state,action)
        if control != nil,let target,let receipt {
            priorControl=(ControlDecision(frame:revision,surfaceRevision:windows.revision,receipt:receipt),target)
        }else{priorControl=nil}
        if file != nil {document.dispatched(action,window:state.surface.id)}
        if action.verb == .click {lastClick=(action,state.surface,state.shot.image)}
        else if ![.move,.canvas].contains(action.verb) {lastClick=nil}
        corrections=0
        steps+=1;misses=0;history.append(suggested.row)
        report("执行 \(steps) · "+activityRow(action))
        if let voice,voice.provisional {
            voice.action=suggested.row
            if action.verb == .click {voice.click=action;voice.clickWindow=state.surface.id}
            return .finished
        }
        if terminal {return .finished}
        reason="上一步已派发，请通过新截图核实结果"
        if let cycle {reason+="。最近动作形成 \(cycle) 步往返循环，请核实是否仍需重复。"}
        return .observe
    }
    func perform(_ action:DiveAction,_ state:DiveObservation,label:String?=nil,chunkTarget:ChunkTarget?=nil)async throws->Bool {
        try check();try windows.validate(state)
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
            // A drop can present an editor or sheet, just like a click.
            if [.click,.drag,.hotkey,.press,.type,.paste].contains(action.verb){
                windows.arm(typing:action.verb == .type || action.verb == .paste)
            }
            let driver=DiveInput(app:app,pointer:session.pointer,session:session,surface:state.surface)
            if let chunkTarget {
                try chunkTarget.validate(app)
                try check()
            }
            try await driver.dispatch(action,state:state,windows:windows,label:label,chunkTarget:chunkTarget)
        }
        return false
    }
}
extension DiveAction {
    static func locate(_ label:String,in words:[Word])throws->DiveAction? {
        func key(_ text:String)->String {
            text.folded.trimmingCharacters(in:CharacterSet.symbols.union(.punctuationCharacters))
        }
        guard !key(label).isEmpty else{return nil}
        let matches=words.filter{key($0.text)==key(label)}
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
