import AppKit

@MainActor final class DemoWindow {
    static let instruction="导航到「预览图表」，可点击「资料库」「帮助」「图表列表」"
    private let proc=Process()
    private let output=Pipe()
    func open(mode:String="--navigation")async throws->NSRunningApplication {
        proc.executableURL=Bundle.main.executableURL!.deletingLastPathComponent().appendingPathComponent("DiveTarget")
        proc.arguments=[mode]
        proc.standardOutput=output
        proc.standardInput=FileHandle.nullDevice
        proc.environment=["PATH":"/usr/bin:/bin"]
        try proc.run()
        try output.fileHandleForWriting.close()
        let pipe=output
        let hello=try await Task.detached {try pipe.fileHandleForReading.read(upToCount:6)}.value
        try Task.checkCancellation()
        guard hello==Data("READY\n".utf8),proc.isRunning,let app=NSRunningApplication(processIdentifier:proc.processIdentifier) else{throw Problem("演示窗口启动失败。")}
        return app
    }
    func received()throws->String {
        close()
        return String(decoding:try output.fileHandleForReading.readToEnd() ?? Data(),as:UTF8.self)
    }
    func verify()throws {
        close()
        let bytes=try output.fileHandleForReading.readToEnd() ?? Data()
        guard String(decoding:bytes,as:UTF8.self).split(separator:"\n")==["MOVED","LIBRARY","CHARTS"] else{throw Problem("演示进程没有收到预期的两次点击。")}
    }
    func close(){if proc.isRunning {proc.terminate()}}
}

extension Session {
    func startNavigation(demo:Bool=false,onlineTest:Bool=false) {
        guard !busy else{return}
        guard AXIsProcessTrusted() else{status("请先允许辅助功能。",true);return}
        if demo {text=DemoWindow.instruction;original=""}
        let goal:NavigationGoal
        do {goal=try NavigationGoal(text.clean)}catch{status(error.localizedDescription,true);return}
        let selectedApp=target
        guard demo || selectedApp != nil else{status("请在左下角选择一个已打开的应用。",true);return}
        gen+=1
        let token=gen,started=timeNow()
        running=true;alert=false;plannedSeconds=nil
        marker?.orderOut(nil);marker=nil
        let chooser:RouteChooser?
        if demo && !onlineTest {
            chooser={ _,labels,_ in
                try await Task.sleep(for:.milliseconds(750))
                return (labels.firstIndex(of:"图表列表") ?? 0)+1
            }
        } else if ark && !key.clean.isEmpty {chooser=Ark.routeChooser(key:key)}
        else {chooser=nil}
        watchOperator(token:token)
        status(demo ? "正在打开独立测试窗口":"正在连接目标窗口")
        operation=Task {
            let fixture=demo ? DemoWindow():nil
            defer {
                fixture?.close()
                if gen==token {
                    if let monitor {NSEvent.removeMonitor(monitor);self.monitor=nil}
                    running=false;operation=nil
                }
            }
            do {
                try Task.checkCancellation()
                let app:NSRunningApplication
                if let fixture {app=try await fixture.open()}
                else if let selectedApp {app=selectedApp}
                else {throw Problem("没有目标应用。")}
                try await activate(app)
                let nav=NavigationLoop(goal,choose:chooser){ [weak self] event in
                    guard let self,self.gen==token else{return}
                    self.status(event)
                    self.log(Entry(title:event,detail:String(format:"+%.2f s",timeNow()-started)))
                }
                let point=try await nav.run(app,timeout:demo ? 10:20)
                try Task.checkCancellation()
                showMark(point)
                if let fixture {
                    try await Task.sleep(for:.milliseconds(350))
                    try fixture.verify()
                }
                guard gen==token else{return}
                let mode=demo && !onlineTest ? "模拟决策":chooser==nil ? "本地导航":"\(Ark.providerName) 导航"
                let summary="\(mode) · 点击 \(nav.history.count) 次 · 丢弃旧选择 \(nav.discarded) 次"
                let total=String(format:"%.2f s",timeNow()-started)
                log(Entry(title:summary,detail:total))
                status("已定位「"+goal.target+"」 · "+summary)
            } catch {
                if token==gen {
                    status(error.localizedDescription,true)
                    log(Entry(title:note,detail:"停止",bad:true))
                }
            }
        }
    }
}
