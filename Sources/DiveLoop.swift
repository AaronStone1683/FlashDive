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
    var voice:SpokenCommand?
    var history=[String]()
    var completedFile:URL?
    private var scrollSource:CGImage?
    private var textFrame:(id:CGWindowID,image:CGImage,words:[Word])?
    private func words(in state:DiveObservation)async throws->[Word] {
        if let last=textFrame,last.id==state.surface.id,last.image===state.shot.image {return last.words}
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
    private var lastClick:(action:DiveAction,surface:DiveSurface,image:CGImage)?
    var steps=0,revision=0,misses=0,repeats=0
    var reason="初始观察"
    var app:NSRunningApplication {windows.app}
    init(_ s:Session,app:NSRunningApplication,token:Int)throws {
        session=s;self.token=token;goal=s.text.clean;model=s.diveModel;secret=s.diveKey
        file=try VisualFile.requested(goal,root:s.documentRoot)
        document.content=file?.content ?? ""
        dates=file==nil ? TaskDate.resolve(goal):[]
        windows=try DiveWindows(app);apps=[app]
        if s.secondPID != 0 {
            guard let other=s.apps.first(where:{$0.processIdentifier==s.secondPID}),other != app,!other.isTerminated else{throw Problem("第二个应用已失效。")}
            apps.append(other)
        }
    }
    func check()throws {
        try Task.checkCancellation()
        guard session.gen==token,session.running,session.axMode,session.appVision,session.text.clean==goal,session.target==app else{throw CancellationError()}
        guard timeNow()-start<240 else{throw Problem("任务超过 240 秒。")}
    }
    func report(_ line:String) {
        guard session.gen==token else{return}
        session.status(line);session.log(Entry(title:line,detail:String(format:"+%.2f s",timeNow()-start)))
    }
    func payload(_ state:DiveObservation,labels:[Word]=[])throws->String {
        var info:Ark.Object=["goal":goal,"app":app.localizedName ?? "App","apps":apps.compactMap{$0.localizedName},
            "revision":revision,"change":reason,"history":model == .local ? history:Array(history.suffix(14)),
            "imageSize":[state.shot.image.width,state.shot.image.height]]
        info["surface"]=state.surface.layer>0 ? "popup":(windows.isChild ? "childWindow":"mainWindow")
        info["clock"]=clock
        if !dates.isEmpty {info["dates"]=dates.map(\.fields)}
        if !labels.isEmpty {
            info["landmarks"]=labels.filter{(1...36).contains($0.text.count)}.prefix(64).map{ w in
                [w.text,String(Int(w.box.midX*1000)),String(Int(w.box.midY*1000))]
            }
        }
        let context=session.contextFor(app)
        if !context.isEmpty {info["previousTurns"]=context}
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
    private func repeatedClick(_ action:DiveAction,_ state:DiveObservation)->Bool {
        guard action.verb == .click,let old=lastClick,old.surface==state.surface,
              action.isNearbyClick(old.action) else{return false}
        guard let x=Double(action.args[0]),let y=Double(action.args[1]) else{return false}
        let point=CGRect(x:x/1000-0.06,y:y/1000-0.04,width:0.12,height:0.08)
        return !regionChanged(old.image,state.shot.image,point.intersection(CGRect(x:0,y:0,width:1,height:1)))
    }
    func run()async throws {
        defer{windows.stop()}
        var retries=0
        for _ in 0..<28 {
            try check()
            let previous=steps
            do {
                let state=try await windows.observe()
                try check()
                if try verifiedFile(){return}
                revision+=1
                let labels = !dates.isEmpty || (file==nil && windows.isChild) ? try await words(in:state) : []
                let policy=voice.map{$0.provisional ? SpokenCommand.navigation : SpokenCommand.ongoing} ?? DiveAction.rules
                let request=try model.request(policy:policy,input:payload(state,labels:labels),jpeg:state.image,key:secret)
                session.beginVisualWait(frame:revision,model:model.rawValue,token:token)
                if try await consume(request,state) == .finished{return}
                retries=0
                try await Task.sleep(for:.milliseconds(220))
                try check()
                if try verifiedFile(){return}
            } catch let review as DiveReview {
                // A model handoff is terminal, even if its reason mentions HTTP 5xx.
                throw review
            } catch let miss as VisualMiss {
                session.endVisualWait(token:token,"画面更新，已撤销旧请求",interrupted:true)
                try await recover(miss)
            } catch {
                let timeout=(error as? URLError)?.code == .timedOut
                session.endVisualWait(token:token,timeout ? "模型响应超时":"本轮请求已中断",interrupted:true)
                try check()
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
        throw Problem("已达到 28 轮观察上限。")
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
    func consume(_ request:URLRequest,_ state:DiveObservation)async throws->Result {
        let permitted=goal+(file.map{"\n"+$0.url.lastPathComponent} ?? "")
        let stream=DiveStream(request,model:model,goal:permitted,values:Set(dates.flatMap{[$0.day,$0.time].compactMap{$0}}))
        defer{stream.cancel()}
        return try await consume(events:stream.events,state)
    }
    func consume(events:AsyncThrowingStream<DivePacket,Error>,_ state:DiveObservation)async throws->Result {
        var finish=false
        for try await event in events {
            try check()
            try windows.validate(state)
            switch event {
            case .tick:
                session.updateVisualWait(token:token)
            case .end:
                session.endVisualWait(token:token)
                guard finish,!history.isEmpty else{throw Problem("没有可核实的已执行动作。")}
                if file != nil,try !verifiedFile(){return try replan("尚未验证目标文件，请核实保存目录和完整文件名。")}
                return .finished
            case .line(let suggested):
                if voice?.provisional==true && !SpokenCommand.allows(suggested) {
                    session.endVisualWait(token:token)
                    return .finished
                }
                if steps==1,suggested.verb == .click,suggested.row==voice?.prior?.action {
                    session.endVisualWait(token:token)
                    return try replan("第一步已经执行，请根据新画面选择下一步。")
                }
                var action=suggested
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
                if action.verb == .hangup {finish=true;continue}
                session.endVisualWait(token:token)
                if action.verb == .confirm {throw DiveReview(message:action.args.joined(separator:","))}
                if action.verb == .wait || action.verb == .screenshot {
                    try await Task.sleep(for:.milliseconds(Int(action.args.first ?? "") ?? 350))
                    reason="模型请求新截图";return .observe
                }
                guard steps<20 else{throw Problem("达到 20 步上限。")}
                if try verifiedFile(){return .finished}
                if let file,let fix=document.correction(action,window:state.surface.id,name:file.url.lastPathComponent){
                    return try replan(fix)
                }
                if steps==1,let prior=voice?.prior,prior.clickWindow==state.surface.id,
                   let click=prior.click,click.isNearbyClick(action) {
                    return try replan("此前已经点击该位置，请检查界面变化。")
                }
                if repeatedClick(action,state) {
                    return try replan("上次点击附近没有变化，勿重复点击。检查当前焦点，换用合适的快捷键或其他可见入口。")
                }
                var count=history.last==action.row && action.verb != .click ? repeats+1:0
                if action.verb == .scroll,let old=scrollSource,
                   regionChanged(old,state.shot.image,CGRect(x:0,y:0,width:1,height:1)) {count=0}
                if count>=3 || (count>0 && (![.scroll,.press].contains(action.verb) || action.row=="press,enter")){
                    throw Problem("阻止连续重复动作 · "+action.verb.rawValue)
                }
                let terminal:Bool
                do {
                    terminal=try await perform(action,state,label:clickLabel)
                }catch let rejected as DivePointRejected {
                    windows.disarm()
                    if voice?.provisional==true {return .finished}
                    return try replan(rejected.message)
                }
                scrollSource=action.verb == .scroll ? state.shot.image:nil
                if file != nil {document.dispatched(action,window:state.surface.id)}
                if action.verb == .click {lastClick=(action,state.surface,state.shot.image)}
                else if ![.move,.canvas].contains(action.verb) {lastClick=nil}
                corrections=0
                steps+=1;misses=0;repeats=count;history.append(suggested.row)
                report("执行 \(steps) · "+action.row)
                if let voice,voice.provisional {
                    voice.action=suggested.row
                    if action.verb == .click {voice.click=action;voice.clickWindow=state.surface.id}
                    return .finished
                }
                if terminal {return .finished}
                // One snapshot authorizes at most one dispatched action. Discard all trailing lines.
                reason="上一步已派发，请通过新截图核实结果"
                return .observe
            }
        }
        throw Problem("模型流提前结束。")
    }
    static func armsTyping(_ action:DiveAction)->Bool {
        action.verb == .type || action.verb == .paste || ["hotkey,cmd+l","hotkey,cmd+t","hotkey,cmd+f"].contains(action.row)
    }
    func perform(_ action:DiveAction,_ state:DiveObservation,label:String?=nil)async throws->Bool {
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
            let driver=DiveInput(app:app,pointer:session.pointer,session:session,surface:state.surface)
            if action.point {try driver.preflight(action,in:state.rect)}
            // A drop can present an editor or sheet, just like a click.
            if [.click,.drag,.hotkey,.press,.type,.paste].contains(action.verb){
                windows.arm(typing:Self.armsTyping(action))
            }
            try await driver.dispatch(action,state:state,windows:windows,label:label)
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

extension Session {
    var diveKey:String {
        switch diveModel {
        case .local:return CodexBridge.readKey()
        case .astra:return astraKey
        case .ark:return activeArk
        }
    }
    var hasDiveKey:Bool {
        diveModel == .local ? FileManager.default.isReadableFile(atPath:CodexBridge.keyFile.path):!diveKey.clean.isEmpty
    }
    func startDive(voice:SpokenCommand?=nil){
        guard !busy,axMode,appVision,!text.clean.isEmpty else{return}
        let goal=text.clean
        guard goal.count<=1000 else{recordIssue("请缩短指令。",source:"Glide");return}
        if !launchOnly,closeRequest==nil,diveKey.clean.isEmpty {
            recordIssue(diveModel == .local ? CodexBridge.missing:"请先配置 "+diveModel.service+" 密钥。",source:"Settings");return
        }
        guard launchOnly || (CGPreflightPostEventAccess() && CGPreflightScreenCaptureAccess()) else{
            recordIssue("请检查辅助功能和屏幕录制权限。",source:"Settings");return
        }
        pendingRequest=nil
        running=true;alert=false;gen+=1
        let token=gen
        marker?.orderOut(nil);overlay.clear()
        watchOperator(token:token)
        operation=Task {
            defer {
                if gen==token {
                    if let monitor {NSEvent.removeMonitor(monitor);self.monitor=nil}
                    if voice?.provisional != true {rememberTurn(alert ? "stopped":"finished")}
                    boundTarget=nil;running=false;operation=nil;windowVision=false
                }
            }
            do {
                if voice?.provisional != true,let verb=[DiveVerb.spotlight,.space_left,.space_right].first(where:{DiveAction.explicitSystemAction($0,goal:goal)}) {
                    if verb == .spotlight {DiveInput.send(49,.maskCommand)}
                    else{DiveInput.send(verb == .space_left ? 123:124,.maskControl)}
                    status("已派发系统快捷键 · "+verb.rawValue);return
                }
                if voice?.provisional != true,let intent=closeRequest {
                    try await closeEntry(intent,token:token)
                    return
                }
                let app:NSRunningApplication
                let implicit=selected==0 && automatic==nil && followUpApp==nil && EntryIntent.parse(goal)==nil
                if let voice,voice.provisional || voice.prior?.action != nil || (implicit && voice.surface != nil) {
                    guard let surface=voice.surface,let focused=NSRunningApplication(processIdentifier:surface.pid),
                          DiveSurface.visible(focused).first?.id==surface.id else{throw VisualMiss.changed}
                    if voice.provisional,let match=automatic,match.app.id != focused.bundleIdentifier {return}
                    try await activate(focused,visual:true)
                    try Task.checkCancellation()
                    guard gen==token,DiveSurface.visible(focused).first?.id==surface.id else{throw VisualMiss.changed}
                    boundTarget=focused;app=focused
                }else{
                    guard let target=try await prepareTarget(goal,token:token,planner:diveModel) else{return}
                    app=target
                }
                let runner=try DiveLoop(self,app:app,token:token)
                runner.voice=voice
                if let first=voice?.prior?.action {
                    runner.history=[first];runner.steps=1
                    runner.reason="history 中第一步在说话时已执行。请核对画面，继续未完成的部分，禁止重复操作。"
                }
                try await runner.run()
                guard gen==token else{return}
                let summary=runner.completedFile.map{"已保存并验证 · "+$0.path} ?? "模型结束 · \(runner.steps) 步 · \(runner.revision) 轮观察"
                status(summary);log(Entry(title:summary,detail:diveModel.rawValue))
            }catch let handoff as DiveReview {
                guard gen==token else{return}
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
