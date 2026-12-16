import AppKit

extension ClickMap {
    var ordered:[Button] {buttons.values.sorted{($0.position.y,$0.position.x)<($1.position.y,$1.position.x)}}
    func same(_ other:Self)->Bool {
        guard app==other.app,CFEqual(window,other.window),bounds==other.bounds,buttons.count==other.buttons.count else{return false}
        return buttons.allSatisfy{p,b in
            guard let n=other.buttons[p] else{return false}
            return n.role==b.role && n.path==b.path && n.label==b.label && CFEqual(n.element,b.element)
        }
    }
}

@MainActor final class AXLive {
    let apps:[NSRunningApplication]
    private let goal:String
    private let source:AXSource
    private let session:Session
    private let token:Int
    private let started=timeNow()
    private var index=0
    private var frames:WindowFrames?
    private var revision="首次读取"
    private var app:NSRunningApplication {apps[index]}
    private(set) var history=[String]()
    private(set) var requests=0
    private(set) var discarded=0
    private(set) var first:Double?
    private(set) var beforeEnd=0
    private var visited=Set<String>()
    private var elapsed:Double {timeNow()-started}
    init(_ session:Session,apps:[NSRunningApplication],source:@escaping AXSource) {
        self.apps=apps;self.goal=session.text.clean;self.session=session;token=session.gen
        self.source=source
    }
    private func report(_ line:String) {
        guard session.gen==token else{return}
        session.status(line)
        session.log(Entry(title:line,detail:String(format:"+%.3f s",elapsed)))
    }
    private func check()throws {
        try Task.checkCancellation()
        guard session.gen==token,session.axMode,session.text.clean==goal else{throw CancellationError()}
        guard elapsed<60 else{throw Problem("AX 运行超时。")}
        try DesktopAX(app).check()
    }
    private func input(_ map:ClickMap)throws->String {
        let controls:[[Any]]=map.ordered.enumerated().map{i,b in
            [(b.role=="AXTextField" ? "f,":"c,")+String(i+1),b.label,b.role,b.path,b.position.x,b.position.y]
        }
        let targets=apps.enumerated().map{ i,app in
            ["id":"应用\(i+1)","name":app.localizedName ?? "App","action":i==index ? "当前应用":"a,\(i+1)"]
        }
        let data=try JSONSerialization.data(withJSONObject:["goal":goal,"change":revision,"active":"应用\(index+1)","apps":targets,"controls":controls,"history":history] as Ark.Object,options:.sortedKeys)
        return String(decoding:data,as:UTF8.self)
    }
    func run()async throws {
        guard (1...2).contains(apps.count),goal.utf8.count<=2000 else{throw Problem("请缩短目标或减少应用数量。")}
        try await session.activate(app)
        defer{frames?.feed.stop()}
        if session.windowVision {
            guard apps.count==1,let w=DesktopAX(app).window else{throw Problem("窗口画面只允许绑定一个应用窗口。")}
            frames=try WindowFrames(app,window:w)
            try await frames?.start()
        }
        while requests<6 {
            try check()
            var map=try ClickMap.capture(app,live:true)
            // Allow temporarily empty views to mount. Never reuse a previous view's identifiers.
            if requests>0 {
                for _ in 0..<6 {
                    if !map.buttons.isEmpty {break}
                    try await Task.sleep(for:.milliseconds(70))
                    try check()
                    map=try ClickMap.capture(app,live:true)
                }
            }
            try DesktopAX(app).check(map.window)
            if map.buttons.isEmpty && apps.count==1 {throw Problem("没有可用的 AX 控件。可切到快捷指令，选择附图规划。")}
            requests+=1
            report("第 \(requests) 轮 · 读取 \(map.buttons.count) 个 AX 控件")
            if try await consume(map){return}
            discarded+=1
            report(revision+" · 清空旧队列并重新规划")
            try await Task.sleep(for:.milliseconds(65))
        }
        throw Problem("达到 6 轮上限，已停止重新规划。")
    }
    private func unchanged(_ map:ClickMap,afterPress:Bool)throws->Bool {
        try check()
        if let frames {
            try frames.check()
            if frames.changed(){revision="窗口画面已改变";return false}
        }
        let current=try ClickMap.capture(app,live:true)
        if !CFEqual(current.window,map.window) && !afterPress {throw Problem("目标窗口发生意外切换，已停止。")}
        if map.same(current){return true}
        revision=CFEqual(current.window,map.window) ? "当前窗口的控件已改变":"已进入同一应用的新窗口"
        return false
    }
    private func consume(_ map:ClickMap)async throws->Bool {
        var jpeg:Data?
        if let frames {
            let frame=try await frames.latest()
            try check()
            guard try map.same(ClickMap.capture(app,live:true)) else{revision="采样期间控件变化";return false}
            jpeg=frame.0
            report("方舟 · 仅发送当前窗口第 \(frame.1) 帧")
        }
        let channel=AXChannel(input:try input(map),jpeg:jpeg,source:source)
        defer{channel.cancel()}
        let controls=map.ordered
        let prior=visited
        var observedAt=timeNow()
        var terminal:AXCommand?
        var lastPress=0.0
        for try await packet in channel.events {
            try check()
            let changedByPress=timeNow()-lastPress<0.6
            switch packet {
            case .observe:
                if timeNow()-observedAt>=0.07 {
                    if try !unchanged(map,afterPress:changedByPress) {return false}
                    observedAt=timeNow()
                }
            case .end(let metrics):
                guard terminal == .done else{throw Problem("模型无法继续，已停止。")}
                // Menu and screen changes can be committed after the event is posted.
                if changedByPress {try await Task.sleep(for:.milliseconds(65))}
                if try !unchanged(map,afterPress:timeNow()-lastPress<0.6){return false}
                if history.isEmpty {throw Problem("模型未返回可执行动作。")}
                report(metrics.label)
                return true
            case .command(let cmd):
                if cmd == .done || cmd == .stop {terminal=cmd;continue}
                guard history.count<8 else{throw Problem("达到 8 步上限。")}
                if try !unchanged(map,afterPress:changedByPress) {return false}
                observedAt=timeNow()
                switch cmd {
                case .activate(let n):
                    guard history.last?.hasPrefix("切换至应用") != true else{throw Problem("模型试图连续切换应用，已停止。")}
                    guard (1...apps.count).contains(n),n != index+1 else{throw Problem("应用编号不在切换范围内。")}
                    if changedByPress {try await Task.sleep(for:.milliseconds(60))}
                    if try !unchanged(map,afterPress:changedByPress){return false}
                    try channel.clock.verify()
                    index=n-1
                    guard !app.isTerminated else{throw Problem("待切换的应用已经退出。")}
                    _=AXUIElementSetAttributeValue(DesktopAX(app).root,"AXFrontmost" as CFString,kCFBooleanTrue)
                    try await session.activate(app)
                    try check()
                    if channel.clock.streaming {beforeEnd+=1}
                    revision="已切换应用"
                    record("切换至应用\(n)")
                    return false
                case .focus(let n),.press(let n):
                    guard (1...controls.count).contains(n) else{throw Problem("控件编号已越界。")}
                    let item=controls[n-1]
                    let focus=cmd == .focus(n)
                    guard focus==(item.role=="AXTextField") else{throw Problem("动作与控件类型不符。")}
                    let id="\(index+1)/\(item.role)/\(item.label)"
                    guard !prior.contains(id) else{throw Problem("重新规划试图重放已执行的动作，已停止。")}
                    let point:CGPoint
                    do {point=try map.validate(item.position)}
                    catch {
                        if try !unchanged(map,afterPress:timeNow()-lastPress<0.6){return false}
                        throw error
                    }
                    try check()
                    try channel.clock.verify()
                    if focus {
                        guard AXUIElementSetAttributeValue(item.element,"AXFocused" as CFString,kCFBooleanTrue) == .success,
                              let active=DesktopAX(app).focused,CFEqual(active,item.element) else{throw Problem("输入框无法聚焦。")}
                    } else {
                        Driver.click(point)
                        lastPress=timeNow()
                    }
                    if channel.clock.streaming {beforeEnd+=1}
                    visited.insert(id)
                    record("应用\(index+1) · "+(focus ? "聚焦":"点击")+"「"+item.label+"」")
                    await Task.yield()
                default:break
                }
            }
        }
        try Task.checkCancellation()
        throw Problem("动作流中断，已丢弃余下动作。")
    }
    private func record(_ action:String) {
        if first==nil {first=elapsed}
        history.append(action)
        report(action)
    }
}

extension Session {
    func startAX(testSource:AXSource?=nil){
        guard !busy,axMode,!text.clean.isEmpty else{return}
        if appVision {startAppVision();return}
        if chromeRoute {startChrome();return}
        guard launchOnly || (ark && (testSource != nil || !key.clean.isEmpty)) else{status("请先配置方舟。",true);return}
        guard launchOnly || AXIsProcessTrusted() else{status("请允许辅助功能。",true);return}
        guard text.clean.utf8.count<=2000 else{status("请缩短指令。",true);return}
        let goal=text.clean
        let secret=key,thinking=clickReasoning
        let provider:AXSource=testSource ?? { input,jpeg,emit in
            try await Ark.streamAX(input,jpeg:jpeg,key:secret,reasoning:thinking,delta:emit)
        }
        gen+=1
        let token=gen
        marker?.orderOut(nil);marker=nil
        running=true;alert=false
        watchOperator(token:token)
        status("正在读取 AX 树…")
        operation=Task {
            defer {
                if gen==token {
                    if let monitor {NSEvent.removeMonitor(monitor);self.monitor=nil}
                    boundTarget=nil;windowVision=false;running=false;operation=nil
                }
            }
            var current:AXLive?
            do {
                guard let target=try await prepareTarget(goal,token:token) else{return}
                var permitted=[target]
                if secondPID != 0 {
                    guard let second=apps.first(where:{$0.processIdentifier==secondPID}),second != target,!second.isTerminated else{throw Problem("请重新选择第二个应用。")}
                    permitted.append(second)
                }
                let runner=AXLive(self,apps:permitted,source:provider)
                current=runner
                try await runner.run()
                guard gen==token else{return}
                let summary=String(format:"已派发 %d 步 · 首动作 %.0f ms · %d 轮规划",runner.history.count,(runner.first ?? 0)*1000,runner.requests)
                log(Entry(title:"响应结束前已派发 \(runner.beforeEnd) 步",detail:"重读 \(runner.discarded) 次"))
                status(summary);log(Entry(title:summary,detail:"AX"))
            } catch {
                if gen==token {
                    let message="已派发 \(current?.history.count ?? 0) 步 · "+error.localizedDescription
                    status(message,true);log(Entry(title:message,detail:"AX",bad:true))
                }
            }
        }
    }
}
