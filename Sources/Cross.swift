import Foundation
import AppKit
extension Session {
    func crossTest(){
        guard !busy,!trial.running else{return}
        refresh()
        guard assist && capture else{status("跨窗口测试需要辅助功能和屏幕录制，请前往设置。",true);return}
        status("正在打开独立测试窗口…")
        running=true;gen+=1;let token=gen
        operation=Task{
            do{
                let timings=try await measure()
                try Task.checkCancellation()
                trial.rows=timings.enumerated().map {ResultRow(id:$0.offset+1,delay:$0.element,scan:0,hit:true)}
                let median=timings.dropFirst().sorted()
                let value=(median[1]+median[2])/2
                let str=String(format:"5/5 命中   ·   首击 %.0f ms   ·   后四次中位 %.0f ms",timings[0],value)
                status(str)
                log(Entry(title:"跨窗口测试  "+str,detail:""))
            }catch{if token==gen {status(error.localizedDescription,true)}}
            if token==gen{operation=nil;running=false;window?.makeKeyAndOrderFront(nil);NSApp.activate(ignoringOtherApps:true)}
        }
    }
    func measure() async throws -> [Double] {
        let proc=Process()
        let exe=Bundle.main.executableURL!.deletingLastPathComponent().appendingPathComponent("DiveTarget")
        proc.executableURL=exe
        let pipe=Pipe();proc.standardOutput=pipe
        let watcher=NSEvent.addGlobalMonitorForEvents(matching:[.keyDown,.mouseMoved]){[weak self] e in
            if (e.type == .keyDown && e.keyCode==53) || (e.type == .mouseMoved && hypot(e.deltaX,e.deltaY)>5){
                Task { @MainActor in self?.operation?.cancel() }
            }
        }
        var ownFeed:Feed?
        defer{
            if let watcher{NSEvent.removeMonitor(watcher)}
            if activeFeed===ownFeed {closeFeed()}
            if proc.isRunning {proc.terminate()}
        }
        try proc.run()
        try pipe.fileHandleForWriting.close()
        let hello=try await Task.detached{
            try pipe.fileHandleForReading.read(upToCount:6) ?? Data()
        }.value
        try Task.checkCancellation()
        guard String(decoding:hello,as:UTF8.self)=="READY\n",proc.isRunning,let target=NSRunningApplication(processIdentifier:proc.processIdentifier) else{throw Problem("测试窗口未能启动。")}
        try await activate(target)
        for (i,label) in ["开始体验","继续前进","查看详情","确认选择","完成测试"].enumerated(){
            try Task.checkCancellation()
            status("跨窗口识别   \(i+1) / 5   ·   "+label)
            guard proc.isRunning else{throw Problem("测试窗口已关闭。")}
            do {
                try await perform(.tap(label),on:target)
                ownFeed=activeFeed
            }catch{if activeFeed?.owner==target.processIdentifier {closeFeed()};throw error}
            try Task.checkCancellation()
        }
        try await Task.sleep(for:.milliseconds(125))
        if proc.isRunning {proc.terminate()}
        let data=try await Task.detached{try pipe.fileHandleForReading.readToEnd() ?? Data()}.value
        let samples=String(decoding:data,as:UTF8.self).split(separator:"\n").compactMap{line->Double? in
            guard line.hasPrefix("CLICK "),let last=line.split(separator:" ").last else{return nil}
            return Double(last)
        }
        guard samples.count==5 else{throw Problem("测试窗口仅收到 \(samples.count) 次命中。")}
        return samples
    }
}
