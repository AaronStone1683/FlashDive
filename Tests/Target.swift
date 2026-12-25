import AppKit
final class RouteScreen:NSView {
    private var step=0
    private let message=NSTextField(labelWithString:"")
    private let library=NSButton(title:"资料库",target:nil,action:nil)
    private let help=NSButton(title:"帮助",target:nil,action:nil)
    private let charts=NSButton(title:"图表列表",target:nil,action:nil)
    private let preview=NSButton(title:"预览图表",target:nil,action:nil)
    func start(){
        wantsLayer=true;layer?.backgroundColor=NSColor.windowBackgroundColor.cgColor
        let heading=NSTextField(labelWithString:"FlashDive   /   窗口导航演示")
        heading.font=NSFont.systemFont(ofSize:22,weight:.semibold)
        heading.frame=NSRect(x:44,y:306,width:540,height:40);addSubview(heading)
        message.font=NSFont.systemFont(ofSize:16)
        message.frame=NSRect(x:44,y:225,width:585,height:65);addSubview(message)
        message.stringValue="第一次选择返回前，资料库按钮会移到右侧。"
        for button in [library,help,charts,preview] {
            button.bezelStyle = .rounded
            button.controlSize = .large
            button.target=self;button.action=#selector(clicked(_:))
            button.frame=NSRect(x:44,y:140,width:176,height:46)
        }
        help.frame.origin.x=248
        addSubview(library);addSubview(help)
        DispatchQueue.main.asyncAfter(deadline:.now()+0.35){ [self] in
            guard step==0 else{return}
            step=1;help.removeFromSuperview();library.removeFromSuperview()
            message.stringValue="旧选项已消失，等待资料库重新出现。"
            print("MOVED");fflush(stdout)
            DispatchQueue.main.asyncAfter(deadline:.now()+0.23){ [self] in
                library.frame.origin.x=458;addSubview(library)
            }
        }
    }
    @objc func clicked(_ b:NSButton) {
        switch (step,b) {
        case (1,library):
            step=2;library.removeFromSuperview()
            message.stringValue="已经进入资料库，下一步需要在两个按钮之间选择。"
            addSubview(help);addSubview(charts);print("LIBRARY")
        case (2,charts):
            step=3;help.removeFromSuperview();charts.removeFromSuperview()
            message.stringValue="目标按钮已出现。定位后应立即停止。"
            preview.frame.origin.x=320;addSubview(preview);print("CHARTS")
        default:print("UNEXPECTED");fflush(stdout);exit(3)
        }
        fflush(stdout)
    }
}

class Target:NSView {
    override var isFlipped:Bool{true}
    override var acceptsFirstResponder:Bool{true}
    override func acceptsFirstMouse(for event:NSEvent?)->Bool{true}
    @objc func nativeTap(_ sender:NSButton) {
        print("NATIVE HIT");fflush(stdout)
        for child in subviews {child.removeFromSuperview()}
        window?.makeFirstResponder(self)
    }
    var round=0
    var label:String {
        if CommandLine.arguments.contains("--vision-mixed") {return ["高山","白云","星空","海面","船帆","阳光"][round]}
        return ["开始体验","继续前进","查看详情","确认选择","完成测试","全部命中"][round]}
    var rect=CGRect(x:100,y:100,width:184,height:70)
    var start=timeNow()
    var samples=[Double]()
    func place(){
        let left=round%2==0
        rect.origin.x=left ? .random(in:30...149):.random(in:367...480)
        rect.origin.y = .random(in:84...300)
        display()
        start=timeNow()
    }
    override func draw(_ dirty:NSRect){
        NSColor.white.setFill();bounds.fill()
        let head="FlashDive     /     真实窗口验证     /     \(round) of 5"
        head.draw(at:NSPoint(x:24,y:20),withAttributes:[.font:NSFont.systemFont(ofSize:20,weight:.semibold),.foregroundColor:NSColor.darkGray])
        NSColor.black.setFill()
        NSBezierPath(roundedRect:rect,xRadius:10,yRadius:10).fill()
        let attrs:[NSAttributedString.Key:Any]=[.font:NSFont.systemFont(ofSize:32,weight:.medium),.foregroundColor:NSColor.white]
        let size=label.size(withAttributes:attrs)
        label.draw(at:NSPoint(x:rect.midX-size.width/2,y:rect.midY-size.height/2),withAttributes:attrs)
    }
    override func mouseDown(with e:NSEvent){
        let t=timeNow()
        guard rect.contains(convert(e.locationInWindow,from:nil)),round<5 else{print("MISS");fflush(stdout);return}
        samples.append((t-start)*1000)
        print("CLICK",round+1,"delay",samples.last!)
        fflush(stdout)
        round+=1;place()
    }
    override func keyDown(with event:NSEvent){
        print("KEY",event.characters ?? "");fflush(stdout)
    }
}
func timeNow()->Double{ProcessInfo.processInfo.systemUptime}
let app=NSApplication.shared
app.setActivationPolicy(.regular)
let w=NSWindow(contentRect:NSRect(x:0,y:0,width:700,height:410),styleMask:[.titled,.closable],backing:.buffered,defer:false)
w.title="FlashDive Target";w.center()
// The replay pins the first frame. Do not sample a launch animation mid-resize.
if ["--ax-drag","--ax-window","--panels","--menus","--focus","--twins","--twins-back-key"].contains(CommandLine.arguments.dropFirst().first ?? "") {w.animationBehavior = .none}
final class PageFixture:NSView {
    var page=0
    override func draw(_ dirty:NSRect) {
        NSColor(white:CGFloat(page%5+1)/6,alpha:1).setFill();bounds.fill()
        ("Page "+String(page)).draw(at:NSPoint(x:30,y:35),withAttributes:[.font:NSFont.systemFont(ofSize:32)])
    }
    override func mouseDown(with event:NSEvent) {
        page+=1;needsDisplay=true
        print(page);fflush(stdout)
    }
}
if CommandLine.arguments.contains("--browser-pair") {
    w.animationBehavior = .none
    w.title="Board fixture"
    w.contentView=PageFixture(frame:w.contentView!.bounds)
    let other=NSWindow(contentRect:w.contentRect(forFrameRect:w.frame),styleMask:[.titled,.closable],backing:.buffered,defer:false)
    other.animationBehavior = .none
    other.title="Other fixture"
    w.makeKeyAndOrderFront(nil)
    other.makeKeyAndOrderFront(nil)
    app.activate(ignoringOtherApps:true)
    DispatchQueue.main.asyncAfter(deadline:.now()+0.4){print("READY");fflush(stdout)}
    DispatchQueue.main.asyncAfter(deadline:.now()+20){exit(2)}
    app.run()
    exit(0)
}
if CommandLine.arguments.contains("--pages") {
    w.animationBehavior = .none
    w.contentView=PageFixture(frame:w.contentView!.bounds)
    w.makeKeyAndOrderFront(nil);app.activate(ignoringOtherApps:true)
    DispatchQueue.main.asyncAfter(deadline:.now()+0.3){print("READY");fflush(stdout)}
    DispatchQueue.main.asyncAfter(deadline:.now()+60){exit(2)}
    app.run()
    exit(0)
}
if CommandLine.arguments.contains("--excerpt-source") {
    let view=w.contentView!
    for (i,name) in ["Alpha","Bravo","Charlie","Delta"].enumerated() {
        let title=NSTextField(labelWithString:name)
        title.font = .systemFont(ofSize:28)
        title.frame=NSRect(x:70,y:300-i*70,width:400,height:46)
        view.addSubview(title)
    }
    w.makeKeyAndOrderFront(nil);app.activate(ignoringOtherApps:true)
    DispatchQueue.main.asyncAfter(deadline:.now()+0.3){print("READY");fflush(stdout)}
    DispatchQueue.main.asyncAfter(deadline:.now()+60){exit(2)}
    app.run()
    exit(0)
}
final class EditorFixture:NSView,NSTextFieldDelegate {
    var firstWrite=true
    func controlTextDidChange(_ notification:Notification) {
        if CommandLine.arguments.contains("--draft-editor") {
            if field.stringValue=="你好, FlashDive" {print("FILL");fflush(stdout)}
            if field.stringValue=="这段观察很细致，也很有启发。" {print("DRAFT");fflush(stdout)}
            return
        }
        guard let host=window,field.stringValue=="Atlas" else{return}
        print("WRITE");fflush(stdout)
        guard firstWrite else{return}
        firstWrite=false
        if CommandLine.arguments.contains("--input-miss") || CommandLine.arguments.contains("--input-empty") {
            field.currentEditor()?.string=""
            field.stringValue=""
            if CommandLine.arguments.contains("--input-miss") {host.makeFirstResponder(nil)}
        }else{
            host.setFrameOrigin(NSPoint(x:host.frame.minX+22,y:host.frame.minY))
        }
    }
    let field=NSTextField(frame:NSRect(x:68,y:236,width:365,height:42))
    let result=NSTextField(labelWithString:"暂无预览")
    func start(){
        let title=NSTextField(labelWithString:"文字预览")
        title.font = .systemFont(ofSize:27,weight:.semibold)
        title.frame=NSRect(x:68,y:312,width:450,height:42);addSubview(title)
        field.font = .systemFont(ofSize:22)
        field.placeholderString="关键词";field.setAccessibilityLabel("关键词");addSubview(field)
        let button=NSButton(title:"预览",target:self,action:#selector(preview))
        button.bezelStyle = .regularSquare;button.frame=NSRect(x:465,y:236,width:140,height:42)
        button.font = .systemFont(ofSize:20);addSubview(button)
        if CommandLine.arguments.contains("--dual-input") {
            let inert=NSButton(title:"说明",target:self,action:#selector(ignoreClick))
            inert.bezelStyle = .regularSquare;inert.frame=NSRect(x:465,y:55,width:140,height:42)
            addSubview(inert)
        }
        if CommandLine.arguments.contains("--draft-editor") {
            field.delegate=self
            field.action=#selector(entered)
            field.target=self
            field.focusRingType = .none
            field.placeholderString="Share a thought"
        }
        if inputFixture {field.delegate=self}
        if inputFixture || CommandLine.arguments.contains("--vision-direct") {
            button.removeFromSuperview()
            field.target=self;field.action=#selector(entered)
        }
        result.font = .systemFont(ofSize:24);result.frame=NSRect(x:68,y:108,width:550,height:58);addSubview(result)
        window?.makeFirstResponder(nil)
    }
    @objc func entered(){
        print("RETURN",field.stringValue);fflush(stdout)
        field.action=nil
        let ok=NSButton(title:"确定",target:self,action:#selector(accepted(_:)))
        ok.bezelStyle = .regularSquare;ok.frame=NSRect(x:465,y:236,width:140,height:42)
        addSubview(ok)
        result.stringValue="输入完成，请点击确定"
    }
    @objc func accepted(_ button:NSButton){
        print("ACCEPT",field.stringValue);fflush(stdout)
        button.removeFromSuperview()
        result.stringValue="预览完成"
    }
    @objc func ignoreClick(){print("INERT");fflush(stdout)}
    @objc func preview(){
        print("PREVIEW",field.stringValue);fflush(stdout)
        result.stringValue="预览内容    "+field.stringValue
    }
}
let inputFixture=CommandLine.arguments.contains("--input-empty") || CommandLine.arguments.contains("--input-miss") || CommandLine.arguments.contains("--input-reflow")
if inputFixture || CommandLine.arguments.contains("--draft-editor") || CommandLine.arguments.contains("--dual-input") || CommandLine.arguments.contains("--vision-input") || CommandLine.arguments.contains("--vision-direct"){
    let scene=EditorFixture(frame:NSRect(x:0,y:0,width:700,height:410))
    w.contentView=scene;w.makeKeyAndOrderFront(nil);app.activate(ignoringOtherApps:true)
    DispatchQueue.main.asyncAfter(deadline:.now()+0.25){scene.start();print("READY");fflush(stdout)}
    DispatchQueue.main.asyncAfter(deadline:.now()+245){exit(2)}
    app.run()
    exit(0)
}
// The main window loses its title while a non-key suggestion list is open.
// The next character opens a key dialog that temporarily cannot answer AX.
final class FocusFixture:NSView,NSTextFieldDelegate {
    let input=NSTextField(frame:NSRect(x:40,y:180,width:380,height:32))
    private var popup:NSWindow?
    func start() {
        input.delegate=self;addSubview(input)
        window?.makeFirstResponder(input)
    }
    func controlTextDidChange(_ notification:Notification) {
        guard let host=window,let field=notification.object as? NSTextField else{return}
        if field !== input {print("CHILD",field.stringValue);fflush(stdout);return}
        let rect=NSRect(x:host.frame.minX+65,y:host.frame.maxY-195,width:460,height:135)
        switch input.stringValue {
        case "F":
            host.title=""
            let list=NSPanel(contentRect:rect,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
            list.animationBehavior = .none;list.level = .normal
            popup=list;host.addChildWindow(list,ordered:.above)
        case "Fl":
            if let old=popup {host.removeChildWindow(old);old.orderOut(nil)}
            let dialog=NSWindow(contentRect:rect,styleMask:[.titled,.closable],backing:.buffered,defer:false)
            let next=NSTextField(frame:NSRect(x:20,y:75,width:360,height:30))
            next.delegate=self;dialog.contentView?.addSubview(next)
            dialog.animationBehavior = .none;popup=dialog
            dialog.makeKeyAndOrderFront(nil);dialog.makeFirstResponder(next)
            DispatchQueue.main.asyncAfter(deadline:.now()+0.06) {
                if dialog.isKeyWindow {print("DIALOG");fflush(stdout)}
                Thread.sleep(forTimeInterval:1.2)
                dialog.title="Confirm"
            }
        default:print("UNEXPECTED",input.stringValue);fflush(stdout)
        }
    }
}
if CommandLine.arguments.contains("--focus") {
    let scene=FocusFixture(frame:w.contentView!.bounds)
    w.contentView=scene;w.makeKeyAndOrderFront(nil);app.activate(ignoringOtherApps:true)
    DispatchQueue.main.asyncAfter(deadline:.now()+0.2){scene.start();print("READY");fflush(stdout)}
    DispatchQueue.main.asyncAfter(deadline:.now()+45){exit(2)}
    app.run()
    exit(0)
}
// Two identical-frame windows stacked in the same app. First keep focus on the
// front window with an untitled layer-0 popup; then move the twin forward as
// key window under the popup to verify input never leaks to the wrong window.
final class TwinFixture:NSView,NSTextFieldDelegate {
    let inputA=NSTextField(frame:NSRect(x:40,y:180,width:380,height:32))
    let inputB=NSTextField(frame:NSRect(x:40,y:180,width:380,height:32))
    private var twin:NSWindow?
    private var popup:NSPanel?
    func start() {
        guard let host=window else{return}
        inputA.delegate=self;addSubview(inputA)
        let other=NSWindow(contentRect:host.contentRect(forFrameRect:host.frame),styleMask:[.titled,.closable],backing:.buffered,defer:false)
        other.title="FlashDive Twin";other.animationBehavior = .none
        other.setFrame(host.frame,display:false)
        inputB.delegate=self;other.contentView?.addSubview(inputB)
        twin=other
        other.orderFront(nil)
        host.makeKeyAndOrderFront(nil);host.makeFirstResponder(inputA)
        other.order(.below,relativeTo:host.windowNumber)
    }
    func controlTextDidChange(_ notification:Notification) {
        guard let host=window,let field=notification.object as? NSTextField else{return}
        if field === inputB {print("TWIN_LEAK",inputB.stringValue);fflush(stdout);return}
        let rect=NSRect(x:host.frame.minX+65,y:host.frame.maxY-195,width:460,height:135)
        switch inputA.stringValue {
        case "F":
            let list=NSPanel(contentRect:rect,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
            list.animationBehavior = .none;list.level = .normal
            popup=list;host.addChildWindow(list,ordered:.above)
            print("FRONT_OK");fflush(stdout)
        case "Fl":
            print("FRONT_TYPED",inputA.stringValue);fflush(stdout)
            DispatchQueue.main.asyncAfter(deadline:.now()+0.04) { [self] in
                if CommandLine.arguments.contains("--twins-back-key") {
                    twin?.makeKey()
                    twin?.makeFirstResponder(inputB)
                    twin?.order(.below,relativeTo:host.windowNumber)
                } else {
                    if let list=popup {host.removeChildWindow(list)}
                    twin?.makeKeyAndOrderFront(nil)
                    twin?.makeFirstResponder(inputB)
                    if let list=popup {twin?.addChildWindow(list,ordered:.above)}
                }
            }
        default:print("UNEXPECTED",inputA.stringValue);fflush(stdout)
        }
    }
}
if CommandLine.arguments.contains("--twins") || CommandLine.arguments.contains("--twins-back-key") {
    let scene=TwinFixture(frame:w.contentView!.bounds)
    w.contentView=scene;w.makeKeyAndOrderFront(nil);app.activate(ignoringOtherApps:true)
    DispatchQueue.main.asyncAfter(deadline:.now()+0.15){
        scene.start()
        DispatchQueue.main.asyncAfter(deadline:.now()+0.1){print("READY");fflush(stdout)}
    }
    DispatchQueue.main.asyncAfter(deadline:.now()+45){exit(2)}
    app.run()
    exit(0)
}
// A non-browser Find shortcut opens a real child, then a floating tool panel.
// A narrow overlay blocks just the middle of the first attempted drag.
final class PanelFixture:NSView {
    private var child:NSWindow?
    private var preview:NSPanel?
    private var dragged=false
    func openPanel(level:NSWindow.Level) {
        let panel=NSPanel(contentRect:NSRect(x:0,y:0,width:460,height:220),styleMask:[.titled,.closable,.utilityWindow],backing:.buffered,defer:false)
        panel.level=level
        panel.title=level == .popUpMenu ? "" : (level == .floating ? "Tools":"Find")
        panel.animationBehavior = .none
        panel.contentView=PanelFixture(frame:panel.contentView!.bounds)
        panel.center()
        child=panel
        panel.makeKeyAndOrderFront(nil)
        if level == .floating {
            let frame=NSRect(x:panel.frame.midX-10,y:panel.frame.maxY-100,width:20,height:50)
            let blocker=NSPanel(contentRect:frame,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
            blocker.level = .popUpMenu
            panel.addChildWindow(blocker,ordered:.above)
            blocker.orderFront(nil)
        }
    }
    override func mouseDown(with event:NSEvent) {
        dragged=false
        guard let panel=window,panel.level == .floating else{return}
        print("DOWN");fflush(stdout)
        let rect=NSRect(x:panel.frame.minX+65,y:panel.frame.minY+15,width:155,height:48)
        let box=NSPanel(contentRect:rect,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        box.level = .popUpMenu;box.ignoresMouseEvents=true;box.animationBehavior = .none
        preview=box;box.orderFront(nil)
    }
    override func mouseDragged(with event:NSEvent) {dragged=true}
    override func mouseUp(with event:NSEvent) {
        if window?.level == .normal {openPanel(level:.floating);return}
        if window?.level == .popUpMenu {
            let menu=NSMenu()
            for n in 1...5 {
                let item=menu.addItem(withTitle:"Test item \(n)",action:#selector(choose(_:)),keyEquivalent:"")
                item.target=self;item.tag=n
            }
            menu.popUp(positioning:menu.items.first,at:NSPoint(x:100,y:160),in:self)
            return
        }
        print(preview?.isVisible==true && dragged && event.locationInWindow.x>bounds.width*0.7 ? "DROP":"UNEXPECTED CLICK")
        let lingering=preview;preview=nil
        DispatchQueue.main.asyncAfter(deadline:.now()+0.65){lingering?.orderOut(nil)}
        fflush(stdout)
    }
    @objc func choose(_ item:NSMenuItem){
        print("MENU",item.tag);fflush(stdout)
        window?.orderOut(nil)
    }
}
if CommandLine.arguments.contains("--panels") || CommandLine.arguments.contains("--menus") {
    let scene=PanelFixture(frame:w.contentView!.bounds)
    w.contentView=scene
    _=NSEvent.addLocalMonitorForEvents(matching:.keyDown) { event in
        guard event.keyCode==3,event.modifierFlags.contains(.command) else{return event}
        scene.openPanel(level:CommandLine.arguments.contains("--menus") ? .popUpMenu:.normal)
        return nil
    }
    w.makeKeyAndOrderFront(nil);app.activate(ignoringOtherApps:true)
    DispatchQueue.main.asyncAfter(deadline:.now()+0.2){print("READY");fflush(stdout)}
    DispatchQueue.main.asyncAfter(deadline:.now()+45){exit(2)}
    app.run()
    exit(0)
}
final class AXCourse:NSView {
    let names=["海风","青山","晨星","松林","白云","晚霞"]
    var pop:NSWindow?
    var shiftPending=false
    private var populatesInOrder:Bool {CommandLine.arguments.contains("--ax-window") || CommandLine.arguments.contains("--ax-drag")}
    func show(_ items:[String]){
        for (i,name) in (populatesInOrder ? items:items.shuffled()).enumerated(){
            let b=NSButton(title:name,target:self,action:#selector(pressed(_:)))
            b.bezelStyle = .regularSquare
            b.frame=NSRect(x:50+210*(i%3),y:90+130*(i/3),width:170,height:68)
            addSubview(b)
        }
    }
    func start(_ mode:String){
        if mode=="--ax-drag" {return}
        if mode=="--ax-window" {show(["目录","帮助"]);return}
        show(mode=="--ax-direct" ? ["确定"]+Array(names.dropFirst()):names)
        let field=NSSearchField(frame:NSRect(x:50,y:22,width:260,height:30))
        field.setAccessibilityLabel("关键词")
        field.stringValue="PRIVATE_TEST_VALUE"
        addSubview(field)
        let password=NSSecureTextField(frame:NSRect(x:340,y:22,width:260,height:30))
        password.setAccessibilityLabel("PRIVATE_TEST_FIELD")
        password.stringValue="SECRET_TEST_VALUE"
        addSubview(password)
        if mode=="--ax-shift" {
            shiftPending=true
            NotificationCenter.default.addObserver(self,selector:#selector(reactivated),name:NSApplication.didBecomeActiveNotification,object:nil)

        }
    }
    @objc func reactivated(){
        guard shiftPending else{return}
        shiftPending=false
        DispatchQueue.main.asyncAfter(deadline:.now()+0.22){ [self] in
            for b in subviews where b is NSButton {b.frame.origin.y+=22}
            print("SHIFT");fflush(stdout)
        }
    }
    @objc func pressed(_ b:NSButton){
        let tag=NSApp.currentEvent?.cgEvent?.getIntegerValueField(.eventSourceUserData) ?? 0
        print("HIT",b.title,timeNow(),tag);fflush(stdout)
        if b.title=="目录" {openDetail()}
    }
    private var dragged=false
    private var preview:NSPanel?
    override func mouseDown(with event:NSEvent) {
        dragged=false
        guard CommandLine.arguments.contains("--ax-drag"),let host=window else{return}
        let rect=NSRect(x:host.frame.minX+65,y:host.frame.minY+40,width:155,height:48)
        let box=NSPanel(contentRect:rect,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        box.level = .floating;box.ignoresMouseEvents=true;box.animationBehavior = .none
        preview=box;box.orderFront(nil)
    }
    override func mouseDragged(with event:NSEvent) {
        if CommandLine.arguments.contains("--ax-drag") {dragged=true}
    }
    override func mouseUp(with event:NSEvent) {
        guard dragged else{return}
        dragged=false
        print("DROP");fflush(stdout)
        openDetail()
        let lingering=preview;preview=nil
        DispatchQueue.main.asyncAfter(deadline:.now()+0.65){lingering?.orderOut(nil)}
    }
    private func openDetail(){
        let next=NSWindow(contentRect:NSRect(x:0,y:0,width:700,height:410),styleMask:[.titled,.closable],backing:.buffered,defer:false)
        pop=next;next.title="章节";next.center();next.animationBehavior = .none
        let scene=AXCourse(frame:NSRect(x:0,y:0,width:700,height:410))
        scene.show(["摘要","附录","正文"])
        next.contentView=scene
        next.makeKeyAndOrderFront(nil)
    }
}
if let arg=CommandLine.arguments.dropFirst().first,arg.hasPrefix("--ax-"){
    let scene=AXCourse(frame:NSRect(x:0,y:0,width:700,height:410))
    w.contentView=scene;w.makeKeyAndOrderFront(nil);app.activate(ignoringOtherApps:true)
    DispatchQueue.main.asyncAfter(deadline:.now()+0.2){scene.start(arg);print("READY");fflush(stdout)}
    DispatchQueue.main.asyncAfter(deadline:.now()+245){exit(2)}
    app.run()
    exit(0)
}
final class ClickGrid:NSView {
    func start(){
        for (i,name) in ["17","4","31","9","23","12"].shuffled().enumerated(){
            let b=NSButton(title:name,target:self,action:#selector(pressed(_:)))
            b.bezelStyle = .regularSquare
            b.frame=NSRect(x:50+210*(i%3),y:90+130*(i/3),width:170,height:68)
            addSubview(b)
        }
    }
    @objc func pressed(_ b:NSButton){print("HIT",b.title,timeNow());fflush(stdout)}
}
if CommandLine.arguments.contains("--click-grid"){
    let scene=ClickGrid(frame:NSRect(x:0,y:0,width:700,height:410))
    w.contentView=scene;w.makeKeyAndOrderFront(nil);app.activate(ignoringOtherApps:true)
    DispatchQueue.main.asyncAfter(deadline:.now()+0.25){scene.start();print("READY");fflush(stdout)}
    DispatchQueue.main.asyncAfter(deadline:.now()+45){exit(2)}
    app.run()
    exit(0)
}
if CommandLine.arguments.contains("--navigation"){
    let scene=RouteScreen(frame:NSRect(x:0,y:0,width:700,height:410))
    w.contentView=scene;w.makeKeyAndOrderFront(nil);app.activate(ignoringOtherApps:true)
    DispatchQueue.main.asyncAfter(deadline:.now()+0.20){scene.start();print("READY");fflush(stdout)}
    DispatchQueue.main.asyncAfter(deadline:.now()+15){exit(2)}
    app.run()
    exit(0)
}
let t=Target(frame:NSRect(x:0,y:0,width:700,height:410));w.contentView=t
if CommandLine.arguments.contains("--native") || CommandLine.arguments.contains("--vision-mixed"){
    w.appearance=NSAppearance(named:.aqua)
    for (i,name) in ["本机按钮","同名按钮","同名按钮"].enumerated(){
        let b=NSButton(title:name,target:t,action:#selector(Target.nativeTap(_:)))
        b.frame=NSRect(x:30+180*i,y:46,width:150,height:32)
        t.addSubview(b)
    }
}
w.makeKeyAndOrderFront(nil);w.makeFirstResponder(t);app.activate(ignoringOtherApps:true)
DispatchQueue.main.asyncAfter(deadline:.now()+0.25){t.place();print("READY");fflush(stdout)}
DispatchQueue.main.asyncAfter(deadline:.now()+245){exit(0)}
app.run()
