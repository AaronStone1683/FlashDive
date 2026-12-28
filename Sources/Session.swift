import AppKit
import SwiftUI

struct Entry:Identifiable {
    let id=UUID()
    let title:String
    var detail:String
    var bad=false
    var pending=false
}
@MainActor final class Session:ObservableObject {
    static let prompt="输入指令，或从下方选择一个示例"
    @Published var dark=UserDefaults.standard.bool(forKey:"nightMode"){didSet{UserDefaults.standard.set(dark,forKey:"nightMode")}}
    @Published var page=1 {didSet{if page != 1 {windowVision=false};if page != 1 && coordinateMode {clickQueue=nil;status(Session.prompt)}}}
    @Published var running=false
    @Published var clickQueue:ClickQueue?
    @Published var diveModel:DiveModel = .ark {
        didSet {
            if oldValue != diveModel {conversation=HomeConversation();saveCheckpoint(nil)}
        }
    }
    @Published var showAstra=false
    @Published var astraKey=""
    @Published var pointer:DivePointer = .system
    let overlay=DiveOverlay()
    let inkPad=ScreenInk()
    let inkReferences=InkReferenceTracker()
    let inkText=InkText()
    var pendingInkText=[UUID:Task<Void,Never>]()
    var inkExpiry:Task<Void,Never>?
    var inkEscape:Any?
    var documentRoot:URL?
    @Published var secondPID:pid_t=0
    var chromeEvidence:((Data,String)->Void)?
    @Published var windowVision=false
    @Published var appVision=false {
        didSet {secondPID=0;windowVision=false;history=false;status(Session.prompt)}
    }
    @Published var axMode=false {
        didSet {
            windowVision=false;secondPID=0
            updateMatch()
            if axMode {coordinateMode=false;includeFrame=false} else if appVision {appVision=false}
            desktop=axMode || coordinateMode || navigation ? nil : try? DesktopPlan(text.clean)
            status(Session.prompt)
        }
    }
    @Published var coordinateMode=false {
        didSet {
            clickQueue=nil
            desktop=axMode || coordinateMode || navigation ? nil : try? DesktopPlan(text.clean)
            plannedSeconds=nil
            status(Session.prompt)
        }
    }
    @Published var areaSelection:AreaReference? {
        didSet {if areaSelection?.ink==nil {inkReferences.detach()}}
    }
    var areaPicker:AreaPicker?
    let liveSpeech=LiveSpeech()
    @Published var voiceGate=VoiceGate.jev
    @Published var jevKey=""
    @Published var jevGrounding=false
    @Published var dualPlanning=false
    @Published var structureContext=UserDefaults.standard.bool(forKey:"structureContext")
    @Published var invitedKeys:InvitePack.Keys?
    @Published var storedKeys:ProviderKeys?
    @Published var keychainError:String?
    @Published var homeDraft="" {
        didSet {
            // Cancel pending voice decisions as soon as a typed draft takes over.
            if !homeDraft.isEmpty && liveSpeech.enabled {liveSpeech.stop()}
        }
    }
    @Published var pendingRequest:String?
    @Published var checkpoint:TaskCheckpoint?
    var checkpointExpiry:Task<Void,Never>?
    @Published var conversation=HomeConversation()
    @Published var text="" {
        didSet {
            if text != oldValue {
                let previous=automatic?.app.id
                updateMatch()
                windowVision=false;clickQueue=nil
                if axMode && !running {
                    history=false
                    if text.clean.isEmpty || previous != automatic?.app.id {selected=0;secondPID=0}
                }
            }
            desktop=axMode || coordinateMode || navigation ? nil : try? DesktopPlan(text.clean)
            plannedSeconds=nil
        }
    }
    private(set) var desktop:DesktopPlan?
    @Published var plannedSeconds:Double?
    @Published var note=Session.prompt
    @Published var alert=false
    @Published var choosingApp=false
    var catalog:[AppTarget]=[] {didSet{updateMatch()}}
    var automatic:AppTarget.Match?
    var boundTarget:NSRunningApplication?
    @Published var apps:[NSRunningApplication]=[] {didSet{updateMatch()}}
    @Published var selected:pid_t=0 {didSet{if oldValue != selected {windowVision=false;clickQueue=nil;secondPID=0;if axMode && !running && !alert {history=false;status(Session.prompt)};if coordinateMode {status(Session.prompt)}}}}
    @Published var history=false
    @Published var rows:[Entry]=[]
    @Published var queuedFollowUp:PendingFollowUp?
    var traceOrigin:Double?
    @Published var traces=[RoundTrace]()
    private var visualWait:(id:UUID,token:Int,frame:Int,started:Double)?
    func beginVisualWait(frame:Int,model:String,token:Int) {
        guard running,gen==token else{return}
        let title="第 \(frame) 帧 · 等待 \(model)"
        let row=Entry(title:title,detail:"已等 0 秒",pending:true)
        visualWait=(row.id,token,frame,timeNow())
        status(title);log(row)
    }
    func updateVisualWait(token:Int) {
        guard let wait=visualWait,wait.token==token,gen==token,
              let i=rows.firstIndex(where:{$0.id==wait.id}) else{return}
        let elapsed=Int(timeNow()-wait.started)
        let detail="已等 \(elapsed) 秒"
        guard rows[i].detail != detail else{return}
        rows[i].detail=detail
        status(rows[i].title+" · "+detail)
    }
    func endVisualWait(token:Int,_ outcome:String="已收到模型回复",interrupted:Bool=false) {
        guard let wait=visualWait,wait.token==token,gen==token else{return}
        visualWait=nil
        guard let i=rows.firstIndex(where:{$0.id==wait.id}) else{return}
        rows[i]=Entry(title:"第 \(wait.frame) 帧 · "+outcome,
                      detail:String(format:"本轮 %.2f s",timeNow()-wait.started),bad:interrupted)
        status(rows[i].title,interrupted)
    }
    @Published var model=Ark.model
    @Published var url=Ark.endpoint
    var codex:Bool {url==Terra.endpoint}
    var ark:Bool {url==Ark.endpoint && model==Ark.model}
    var supportsBrowsing:Bool {ark || codex}
    var provider:String {ark ? "DeepSeek":"Terra"}
    @Published var key="" {didSet{clickQueue=nil}}
    @Published var connection="预连接"
    func preconnect() {
        guard ark,connection != "连接中…" else{return}
        connection="连接中…"
        Task {
            let ok=await Ark.preconnect()
            connection=ok ? "预连接成功":"重试连接"
        }
    }
    @Published var includeFrame=false
    @Published var assist=false
    @Published var capture=false
    @Published var compact=false
    @Published var original=""
    let trial=Trial()
    var operation:Task<Void,Never>?
    var gen=0
    @Published var simpleHome=false
    var monitor:Any?
    var marker:NSWindow?
    weak var window:NSWindow?
    var target:NSRunningApplication? {
        if let boundTarget, !boundTarget.isTerminated {return boundTarget}
        if selected != 0 {return apps.first{$0.processIdentifier==selected && !$0.isTerminated}}
        guard axMode,let id=automatic?.app.id else{return nil}
        let matches=apps.filter{$0.bundleIdentifier==id && !$0.isTerminated}
        return matches.count==1 ? matches.first:nil
    }
    var busy:Bool {running}
    func refresh(){
        assist=AXIsProcessTrusted();capture=CGPreflightScreenCaptureAccess()
        let a=NSWorkspace.shared.runningApplications.filter{$0.activationPolicy == .regular && $0.processIdentifier != getpid()}.sorted{($0.localizedName ?? "") < ($1.localizedName ?? "")}
        if !running {catalog=AppTarget.installed()}
        apps=a
        if target==nil {selected=0}
    }
    func settings(_ name:String){
        refresh()
        if (name=="Accessibility" && assist) || (name=="ScreenCapture" && capture) {return}
        if name=="Accessibility" && !assist {_=AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt":true] as CFDictionary)}
        if name=="ScreenCapture" && !capture {_=CGRequestScreenCaptureAccess()}
        if let u=URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_"+name){NSWorkspace.shared.open(u)}
    }
    func status(_ message:String,_ error:Bool=false){note=message;alert=error}
    func recordIssue(_ message:String,source:String) {
        status(message,true)
        log(Entry(title:message,detail:source,bad:true))
    }
    func cancel(reason:String="已停止，未执行的动作已取消"){
        queuedFollowUp=nil
        endTrace("interrupted")
        clearGuidance()
        let cancelledVisual=running && appVision
        if cancelledVisual {
            rememberTurn("interrupted")
            if visualWait != nil {
                endVisualWait(token:gen,reason,interrupted:true)
            }else{
                log(Entry(title:reason,detail:"停止",bad:true))
            }
        }
        clickQueue=nil;windowVision=false
        overlay.clear();boundTarget=nil;closeFeed();gen+=1;operation?.cancel();operation=nil
        if let monitor {NSEvent.removeMonitor(monitor);self.monitor=nil}
        marker?.orderOut(nil);marker=nil
        running=false
        window?.level=(compact || simpleHome) ? .floating:.normal
        if trial.running {trial.end()}
        status(reason,cancelledVisual && !simpleHome)
    }
    var navigation:Bool {text.clean.hasPrefix("导航到")}
    func watchOperator(token:Int,pointerActions:Bool=true){
        var events:NSEvent.EventTypeMask=[.keyDown,.leftMouseDown,.rightMouseDown,.otherMouseDown,.scrollWheel]
        if pointerActions {events.formUnion([.mouseMoved,.leftMouseDragged,.rightMouseDragged,.otherMouseDragged])}
        monitor=NSEvent.addGlobalMonitorForEvents(matching:events){ [weak self] e in
            Task { @MainActor in self?.operatorEvent(e,token:token) }
        }
    }
    func operatorEvent(_ e:NSEvent,token:Int) {
        guard gen==token,running,!Driver.isOurs(e.cgEvent) else{return}
        if e.type == .mouseMoved && hypot(e.deltaX,e.deltaY)<=5 {return}
        let source:String
        switch e.type {
        case .keyDown:source=e.keyCode==53 ? "Esc":"键盘输入"
        case .scrollWheel:source="滚轮输入"
        case .mouseMoved,.leftMouseDragged,.rightMouseDragged,.otherMouseDragged:source="鼠标移动"
        default:source="鼠标点击"
        }
        cancel(reason:"检测到用户接管（"+source+"），已停止。")
        liveSpeech.stop()
    }
    func run(plan:Bool=false) {
        guard !busy,!text.clean.isEmpty else{return}
        if navigation && !plan {startNavigation();return}
        running=true;alert=false;gen+=1;let token=gen
        let line=text.clean
        marker?.orderOut(nil);marker=nil
        let active=target
        let snap=includeFrame
        let planner=Planner(url:url,key:key,model:model)
        let t=timeNow()
        operation=Task {
            defer {
                if gen==token {
                    if let monitor {NSEvent.removeMonitor(monitor);self.monitor=nil}
                    closeFeed();running=false;operation=nil
                }
            }
            do {
                if plan {
                    status(codex ? "Codex  ·  GPT-6.1 Terra 正在规划…":"正在请求模型生成计划…")
                    var image:CGImage?
                    if snap {
                        guard let active else{throw Problem("附图前，请选择目标应用。")}
                        let feed=try await openFeed(active)
                        defer{feed.stop()}
                        image=try await next(feed).image
                    }
                    try Task.checkCancellation()
                    var metrics:Ark.PlanTiming?
                    let new=try await planner.plan(goal:line,app:active?.localizedName ?? "未选择",image:image,progress:{ [weak self] msg in
                        if self?.gen==token {self?.status(msg)}
                    },timing:{metrics=$0})
                    try Task.checkCancellation()
                    original=line;text=new
                    let seconds=timeNow()-t
                    plannedSeconds=seconds
                    let duration=String(format:"%.2f s",seconds)
                    log(Entry(title:(codex ? "Codex / GPT-6.1 Terra":model)+"  ·  生成计划",detail:metrics?.label ?? duration))
                    if let desktop=try? DesktopPlan(new) {
                        status(desktop.route+" · "+desktop.disclosure)
                    }else {status("规划用时 "+duration+"。请检查所有步骤，确认后再点运行。")}
                    return
                }
                plannedSeconds=nil
                if line.hasPrefix("流程 ") { _=try DesktopPlan(line) }
                let steps=try Step.parse(line)
                if case .launch=steps[0] {} else if active==nil {throw Problem("请先选择目标应用，或从「打开 应用名」开始。")}
                if steps.contains(where:{switch $0 {case .launch,.watch:return false;default:return true}}) && !AXIsProcessTrusted() {throw Problem("请到设置页开启辅助功能，再运行输入或点击。")}
                watchOperator(token:token)
                let queue=AgentScheduler(steps,token:token)
                if !compact {window?.orderBack(nil)}
                var app=active
                if case .launch=steps[0] {} else if let app {try await activate(app);queue.bind(app)}
                while let job=try queue.next(gen) {
                    let i=job.index,step=job.step
                    try Task.checkCancellation()
                    let start=timeNow()
                    status("\(i+1)/\(steps.count)  "+step.title)
                    if case let .launch(name)=step {
                        closeFeed()
                        guard let url=appURL(name),Bundle(url:url)?.bundleIdentifier != Bundle.main.bundleIdentifier else {throw Problem("找不到应用「"+name+"」")}
                        let a:NSRunningApplication=try await withCheckedThrowingContinuation { result in
                            NSWorkspace.shared.openApplication(at:url,configuration:NSWorkspace.OpenConfiguration()){ app,error in
                                if let app {result.resume(returning:app)}
                                else {result.resume(throwing:error ?? Problem("无法打开应用"))}
                            }
                        }
                        try Task.checkCancellation()
                        app=a;try await activate(a);queue.bind(a)
                        refresh();selected=a.processIdentifier
                    } else {
                        guard let a=app else{throw Problem("目标已关闭。")}
                        try queue.validate(a,current:gen)
                        try await perform(step,on:a)
                        if case .key("新建")=step {closeFeed();queue.bind(a)}
                    }
                    try Task.checkCancellation()
                    try queue.commit(job,current:gen)
                    let title:String
                    if case .type=step {title="输入文字"}else{title=step.title}
                    log(Entry(title:title,detail:String(format:"%.0f ms",(timeNow()-start)*1000)))
                    if let next=job.next {
                        switch next {
                        case .tap,.watch:if activeFeed==nil {try await Task.sleep(for:.milliseconds(16))}
                        default:try await Task.sleep(for:.milliseconds(65))
                        }
                    }
                }
                status("已完成 \(steps.count) 步  ·  "+String(format:"%.0f ms",(timeNow()-t)*1000))
            }catch {
                if token==gen {
                    status(error.localizedDescription,true)
                    log(Entry(title:note,detail:"停止",bad:true))
                    if !compact && NSApp.isActive {window?.makeKeyAndOrderFront(nil)}
                }
            }
        }
    }
    func log(_ row:Entry){history=true;rows.insert(row,at:0);rows=Array(rows.prefix(30))}
    func check(_ a:NSRunningApplication)throws{
        try Task.checkCancellation()
        guard !a.isTerminated,NSWorkspace.shared.frontmostApplication?.processIdentifier==a.processIdentifier else {throw Problem("目标失去焦点，已停止操作。")}
    }
    func activate(_ a:NSRunningApplication,visual:Bool=false) async throws {
        try Task.checkCancellation()
        guard !a.isTerminated,a.processIdentifier != getpid() else{throw Problem("请重新选择应用。")}
        _=a.activate(options:[])
        for _ in 0..<80 {
            if a.isActive,NSWorkspace.shared.frontmostApplication?.processIdentifier==a.processIdentifier {
                if visual ? !DiveSurface.visible(a).isEmpty : (!AXIsProcessTrusted() || DesktopAX(a).window != nil) {try check(a);return}
            }
            try await Task.sleep(for:.milliseconds(20))
        }
        throw Problem("无法切换到目标窗口。")
    }
    func openFeed(_ a:NSRunningApplication) async throws -> Feed {
        guard CGPreflightScreenCaptureAccess() else{throw Problem("请先允许屏幕录制。")}
        let f=Feed()
        do{try await f.start(a.processIdentifier);return f}catch{f.stop();throw error}
    }
    func next(_ f:Feed) async throws -> Shot {
        try await f.frame(after:0,timeout:2.4)
    }
    var activeFeed:Feed?
    func closeFeed(){activeFeed?.stop();activeFeed=nil}
    static func clickIfUnchanged(_ shot:Shot,region:CGRect,feed:Feed,click:()->Void)throws->Bool {
        let recent=try feed.checkedFrame()
        if recent.serial != shot.serial && regionChanged(shot.image,recent.image,region) {return false}
        // Only record the frame we actually checked. If a new buffer arrived
        // during the comparison, let the OCR loop inspect it before dispatch.
        guard try feed.isCurrent(recent) else{return false}
        feed.lastPress=recent.serial
        click()
        return true
    }
    private func frontWindowMatches(_ feed:Feed,pid:pid_t)->Bool {
        guard !feed.isStopped,feed.owner==pid,feed.error==nil,feed.windowID != 0 else{return false}
        guard let row=windowList().first(where:{ row in
            guard row[kCGWindowOwnerPID as String] as? pid_t==pid,
                  row[kCGWindowLayer as String] as? Int==0,
                  (row[kCGWindowAlpha as String] as? Double ?? 1)>0,
                  let b=row[kCGWindowBounds as String] as? [String:CGFloat],
                  let w=b["Width"],let h=b["Height"],
                  w>45,h>26 else{return false}
            return true
        }),
        let id=row[kCGWindowNumber as String] as? CGWindowID,
        let b=row[kCGWindowBounds as String] as? [String:CGFloat],
        let x=b["X"],let y=b["Y"],let w=b["Width"],let h=b["Height"] else{return false}
        let r=feed.rect
        return id==feed.windowID && abs(x-r.minX)<2 && abs(y-r.minY)<2 && abs(w-r.width)<2 && abs(h-r.height)<2
    }
    func perform(_ step:Step,on a:NSRunningApplication) async throws {
        try check(a)
        switch step {
        case .launch:break
        case .key(let k):Driver.press(k)
        case .type(let s):Driver.type(s)
        case .scroll(let d):
            guard let row=windowList().first(where:{$0[kCGWindowOwnerPID as String] as? pid_t==a.processIdentifier && $0[kCGWindowLayer as String] as? Int==0}),let b=row[kCGWindowBounds as String] as? [String:CGFloat],let x=b["X"],let y=b["Y"],let w=b["Width"],let h=b["Height"] else {throw Problem("找不到可滚动的窗口。")}
            Driver.scroll(d,at:CGPoint(x:x+w/2,y:y+h/2))
        case .tap(let label),.watch(let label):
            let ax=DesktopAX(a)
            let pinned=AXIsProcessTrusted() ? ax.window:nil
            let click:Bool
            if case .tap=step {click=true}else{click=false}
            if AXIsProcessTrusted() {
                let deadline=timeNow()+(CGPreflightScreenCaptureAccess() ? 0:2)
                repeat {
                    if let point=try ax.native(label,press:click,in:pinned) {
                        closeFeed()
                        showMark(point)
                        return
                    }
                    if timeNow()>=deadline {break}
                    try await Task.sleep(for:.milliseconds(45))
                }while true
            }
            guard CGPreflightScreenCaptureAccess() else{throw Problem("未找到同名原生按钮。请允许屏幕录制以使用 OCR。")}
            let f:Feed
            if let existing=activeFeed,frontWindowMatches(existing,pid:a.processIdentifier) {
                f=existing
            } else {
                closeFeed()
                let opened=try await openFeed(a)
                if Task.isCancelled {opened.stop();throw CancellationError()}
                f=opened
                activeFeed=f
            }
            let start=timeNow()
            var last=f.lastPress
            while timeNow()-start<5 {
                let shot=try await f.frame(after:last,timeout:5-(timeNow()-start))
                try check(a)
                last=shot.serial
                let lines=try await recognize(shot.image)
                try ax.check(pinned)
                guard let word=try Word.match(label,in:lines) else{continue}
                let r=f.rect
                let p=CGPoint(x:r.minX+word.box.midX*r.width,y:r.minY+word.box.midY*r.height)
                if case .tap=step {
                    guard word.text.folded==label.folded else{throw Problem("点击须精确匹配整行，识别到「"+word.text+"」。")}
                    try verifyPoint(p,feed:f);try ax.check(pinned)
                    guard try Self.clickIfUnchanged(shot,region:word.box,feed:f,click:{Driver.click(p)}) else{continue}
                }
                showMark(p)
                return
            }
            throw Problem("5 秒内未找到稳定的「"+label+"」。确认目标文字可见。")
        }
    }
    func showMark(_ p:CGPoint){
        marker?.orderOut(nil)
        let box=NSRect(x:p.x-23,y:(NSScreen.screens.first?.frame.height ?? 0)-p.y-23,width:46,height:46)
        let m=NSWindow(contentRect:box,styleMask:.borderless,backing:.buffered,defer:false)
        m.level = .statusBar;m.isOpaque=false;m.backgroundColor = .clear;m.ignoresMouseEvents=true;m.hasShadow=false
        m.contentView=NSHostingView(rootView:Circle().strokeBorder(Color.mint,lineWidth:3).background(Circle().fill(Color.mint.opacity(0.2))).frame(width:46,height:46))
        m.orderFrontRegardless();marker=m
        DispatchQueue.main.asyncAfter(deadline:.now()+0.75){[weak m] in m?.orderOut(nil)}
    }
}
func regionChanged(_ a:CGImage,_ b:CGImage,_ region:CGRect)->Bool {
    guard a.width==b.width,a.height==b.height else{return true}
    let rect=region.applying(CGAffineTransform(scaleX:CGFloat(a.width),y:CGFloat(a.height))).integral
    func thumb(_ source:CGImage)->[UInt8]? {
        guard let img=source.cropping(to:rect) else{return nil}
        var pixels=[UInt8](repeating:0,count:512)
        let ok=pixels.withUnsafeMutableBytes{raw -> Bool in
            guard let c=CGContext(data:raw.baseAddress,width:32,height:16,bitsPerComponent:8,bytesPerRow:32,space:CGColorSpaceCreateDeviceGray(),bitmapInfo:0) else{return false}
            c.draw(img,in:CGRect(x:0,y:0,width:32,height:16));return true
        }
        return ok ? pixels:nil
    }
    guard let x=thumb(a),let y=thumb(b) else{return true}
    var changed=0
    for i in x.indices where abs(Int(x[i])-Int(y[i]))>30 {
        changed+=1
        if changed>20 {return true}
    }
    return false
}
