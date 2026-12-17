import AppKit

// Disposable offline dashboard. One real button, no send action or network.

let app=NSApplication.shared
app.setActivationPolicy(.regular)
let w=NSWindow(contentRect:NSRect(x:180,y:110,width:850,height:530),styleMask:[.titled,.closable],backing:.buffered,defer:false)
w.appearance=NSAppearance(named:.aqua)
w.title="Local project fixture"
w.backgroundColor = .white
func text(_ s:String,_ x:Double,_ y:Double) {
    let label=NSTextField(labelWithString:s);label.font=NSFont.systemFont(ofSize:19);label.textColor = .black
    label.frame=NSRect(x:x,y:y,width:420,height:32);w.contentView!.addSubview(label)
}
class Handler:NSObject {
    @objc func clicked(){
        print("OPEN",ProcessInfo.processInfo.systemUptime);fflush(stdout)
        text("工作进度",210,366);text("最近更新",210,416);text("本周数据",210,300)
    }
}
let h=Handler()
let b=NSButton(title:"项目概览",target:h,action:#selector(Handler.clicked))
b.frame=NSRect(x:30,y:414,width:145,height:48)
b.bezelStyle = .regularSquare;b.font=NSFont.systemFont(ofSize:19)
w.contentView!.addSubview(b)
text("仪表盘",60,320);text("统计",60,264);text("归档",60,208)
w.makeKeyAndOrderFront(nil);app.activate(ignoringOtherApps:true)
print("READY");fflush(stdout)
app.run()
