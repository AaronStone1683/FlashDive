import AppKit
import SwiftUI
struct Runner {
    @MainActor static func main(){
        let app=NSApplication.shared
        app.setActivationPolicy(.accessory)
        Task { @MainActor in
            let s=Session()
            do{
                let pid=Int32(CommandLine.arguments[1])!
                guard let target=NSRunningApplication(processIdentifier:pid),target.executableURL?.lastPathComponent=="DiveTarget" else {throw Problem("Fixture missing")}
                try await s.activate(target)
                let ax=DesktopAX(target)
                do {
                    _=try ax.native("同名按钮",press:false)
                    throw CancellationError()
                }catch let e as Problem where e.localizedDescription.contains("同名") {}
                let begin=timeNow()
                guard try ax.native("本机按钮",press:true) != nil else{throw Problem("未找到测试按钮。")}
                print("AX PASS", (timeNow()-begin)*1000,"ms")
                try await Task.sleep(for:.milliseconds(80))
                s.apps=[target];s.selected=pid
                s.text="点击 开始体验；点击 继续前进；点击 查看详情；点击 确认选择；点击 完成测试；输入 FlashDive"
                s.run()
                await s.operation?.value
                for row in s.rows.reversed(){print(row.title,row.detail)}
                print("QUEUE",s.note)
                guard !s.alert,s.rows.count==6,s.note.hasPrefix("已完成 6 步") else{throw Problem(s.note)}
                try await Task.sleep(for:.milliseconds(200))
                s.closeFeed();exit(0)
            }catch{print("FAIL",error);exit(1)}
        }
        app.run()
    }
}
