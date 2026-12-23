import SwiftUI
import AppKit

@MainActor final class Delegate:NSObject,NSApplicationDelegate,NSWindowDelegate{
    let session=Session()
    var w:NSWindow!
    var monitor:Any?
    func applicationDidFinishLaunching(_ n:Notification){
        var args=ProviderConfig.strippingFlag(from:CommandLine.arguments)
        if let i=args.firstIndex(of:"--prompt-dir"),i+1<args.count {args.removeSubrange(i...i+1)}
        args.removeAll{$0.hasPrefix("--prompt-dir=")}
        if args.contains("--check-cross") || args.contains("--verify") {session.page=0}
        let mode=args.dropFirst().first.flatMap{$0.hasPrefix("--") ? $0:nil}
        // Only ordinary launches restore saved secrets. Tests and CLI sessions
        // never silently inherit or overwrite the user's credentials.
        if ["--ark-key-stdin","--import-provider-keys","--bench-plan","--verify-ark"].contains(mode ?? ""),
           !ProviderConfig.isValidEndpoint(ProviderConfig.active.endpoint) {
            print("Invalid provider configuration; request blocked.");exit(2)
        }
        if mode==nil && !CommandLine.arguments.contains(where:{$0=="--prompt-dir" || $0.hasPrefix("--prompt-dir=")}) {session.restoreProviderKeys()}
        if mode=="--import-provider-keys" {
            guard ProviderKeys.local,let ark=readLine()?.clean,!ark.isEmpty,
                  let jev=readLine()?.clean,!jev.isEmpty else{exit(1)}
            do {
                let keys=ProviderKeys(ark:ark,jev:jev)
                try keys.save(replace:false)
                guard try ProviderKeys.read()==keys else{exit(2)}
                print("Provider keys stored and verified.")
                exit(0)
            }catch{print(error.localizedDescription);exit(1)}
        }
        if mode=="--verify-agent" || mode=="--check-terra" {
            session.url=Terra.endpoint;session.model=Terra.model
        }
        if mode=="--check-vision-app" || mode=="--check-chrome" || mode=="--check-chrome-vision" || mode=="--check-ax" || mode=="--check-clicks" || mode=="--check-nav-ark" || mode=="--verify-planned-workflow" || mode=="--bench-plan" || mode=="--verify-ark" || mode=="--ark-key-stdin" || mode=="--check-desktop-plan" {
            session.key=(readLine() ?? "").clean
            if session.key.isEmpty {print("Missing Ark key");exit(1)}
            if mode=="--ark-key-stdin",args.dropFirst(2).first=="--jev-key-stdin" {
                session.jevKey=(readLine() ?? "").clean
            }
        }
        if mode=="--bench-plan" {
            Task {
                do {
                    let planner=Planner(url:Ark.endpoint,key:session.key,model:Ark.model)
                    if args.contains("--warm") {print("PRECONNECT",await Ark.preconnect())}
                    for i in 1...2 {
                        let line=try await planner.plan(goal:"将我下载目录中按修改时间最新的三份 PDF 文件的名字，逐项加上编号，放进 TextEdit 新草稿。",app:"未选择",image:nil,timing:{print(i,$0.label)})
                        let plan=try DesktopPlan(line)
                        guard case .recent(let q)=plan.input,q.folder=="下载",q.count==3,q.ext=="pdf",plan.outputs==[.number,.editor] else{throw Problem("计划不符")}
                        print("PLAN PASS",plan.route,"未执行");fflush(stdout)
                    }
                    exit(0)
                }catch{print("PLAN FAIL",error.localizedDescription);exit(1)}
            }
            return
        }
        let menu=NSMenu()
        func group(_ name:String)->NSMenu{
            let item=NSMenuItem();menu.addItem(item);let m=NSMenu(title:name);item.submenu=m;return m
        }
        let a=group("FlashDive")
        a.addItem(withTitle:"About FlashDive",action:#selector(NSApplication.orderFrontStandardAboutPanel(_:)),keyEquivalent:"")
        a.addItem(withTitle:"Quit FlashDive",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        let edit=group("Edit")
        for (title,action,key) in [("Undo","undo:","z"),("Cut","cut:","x"),("Copy","copy:","c"),("Paste","paste:","v"),("Select All","selectAll:","a")] {
            edit.addItem(withTitle:title,action:Selector(action),keyEquivalent:key)
        }
        NSApp.mainMenu=menu
        session.simpleHome=mode==nil || ["--ark-key-stdin","--astra-key-stdin","--codex-local","--restore-draft","--home-check"].contains(mode ?? "")
        if mode=="--dive-test",args.dropFirst(2).first=="local" {session.simpleHome=true}
        if session.simpleHome {session.axMode=true;session.appVision=true}
        let launchSize=session.simpleHome ? homeSize:fullSize
        w=DiveWindow(contentRect:NSRect(origin:.zero,size:launchSize),styleMask:[.titled,.closable,.miniaturizable,.fullSizeContentView],backing:.buffered,defer:false)
        w.delegate=self;w.title="FlashDive";w.isReleasedWhenClosed=false
        w.appearance=NSAppearance(named:session.dark ? .darkAqua:.aqua)
        w.titlebarAppearsTransparent=true;w.titleVisibility = .hidden
        w.isOpaque=false;w.backgroundColor = .clear
        w.titlebarSeparatorStyle = .none
        (w as? DiveWindow)?.presentation(floating:session.simpleHome)
        NSApp.applicationIconImage=NSImage(contentsOf:Bundle.main.url(forResource:"Icon",withExtension:"png")!)
        let host=NSHostingView(rootView:Root(s:session,trial:session.trial))
        host.sizingOptions=[]
        w.contentView=host;w.setContentSize(launchSize)
        session.window=w;session.refresh()
        if mode==nil {VoiceHotkeys.shared.install(session)}
        if mode=="--astra-key-stdin" {
            session.astraKey=(readLine() ?? "").clean
            session.diveModel = .astra
            session.axMode=true;session.appVision=true
            if args.contains("--vision-draft"){session.text=String((readLine() ?? "").prefix(1000))}
        }
        if mode=="--ark-key-stdin" || mode=="--codex-local" || mode=="--restore-draft" {
            session.axMode=true;session.appVision=true
            if args.dropFirst(2).first=="--vision-draft" {
                session.appVision=true
                session.text=String((readLine() ?? "").prefix(1000))
                if let identifier=args.dropFirst(3).first {
                    let matches=session.apps.filter{$0.bundleIdentifier==identifier}
                    if matches.count==1 && session.automatic?.app.id != identifier {session.selected=matches[0].processIdentifier}
                }
            }
            if mode=="--codex-local" {session.diveModel = .local}
            else if args.contains("--astra-session") {
                session.astraKey=(readLine() ?? "").clean
                if !session.astraKey.isEmpty {session.diveModel = .astra}
            }else if mode=="--ark-key-stdin" {session.preconnect()}
        }
        session.installInkReferences()
        session.inkPad.onReset={ [weak self] in
            guard let s=self?.session else{return}
            s.clearGuidance()
            if s.areaSelection?.ink != nil {s.areaSelection=nil}
            s.inkReferences.detach()
        }
        session.homeDraft=session.text
        w.center()
        if session.simpleHome,let frame=w.screen?.visibleFrame {
            w.setFrameOrigin(NSPoint(x:frame.midX-homeSize.width/2,y:frame.maxY-homeSize.height-38))
        }
        w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps:true)
        monitor=NSEvent.addLocalMonitorForEvents(matching:.keyDown){ [weak self] event in
            if let s=self?.session,s.simpleHome {
                let modifiers=event.modifierFlags.intersection([.command,.option,.control,.shift])
                if event.keyCode==2,modifiers == [.option],!VoiceHotkeys.shared.enabled,
                   (s.inkPad.drawing || event.window==s.window) {
                    if !event.isARepeat {s.toggleInk()}
                    return nil
                }
                if event.keyCode==53,s.inkPad.drawing {s.inkPad.reset();return nil}
                if s.inkPad.drawing,event.window != s.window {
                    if event.keyCode==6,modifiers == [.command] {s.inkPad.undo();return nil}
                    if event.keyCode==6,modifiers == [.command,.shift] {s.inkPad.redo();return nil}
                    if event.keyCode==36 {s.inkPad.finish();return nil}
                    if !modifiers.contains(.command) {return nil}
                }
                if event.keyCode==53,(s.inkPad.hasInk || s.inkText.isVisible),!s.running,!s.liveSpeech.enabled {
                    s.inkPad.reset();return nil
                }
                if event.keyCode==53,let picker=s.areaPicker {picker.finish();return nil}
                if event.keyCode==53,s.areaSelection != nil,!s.liveSpeech.enabled {
                    s.areaSelection=nil;return nil
                }
                if event.keyCode==15,event.window==s.window,
                   event.modifierFlags.intersection([.command,.control,.shift,.option])==[.command,.shift] {
                    if !event.isARepeat {s.selectArea()}
                    return nil
                }
            }
            if event.keyCode==53,let s=self?.session,s.liveSpeech.enabled {s.liveSpeech.stop();return nil}
            if event.keyCode==36,event.modifierFlags.intersection(.deviceIndependentFlagsMask)==[.command],
               let s=self?.session,s.simpleHome,event.window==s.window {
                if !event.isARepeat {s.submitDraft()}
                return nil
            }
            if event.keyCode==53,let s=self?.session,s.busy || s.trial.running || s.clickQueue != nil {s.cancel(reason:"已按 Esc，剩余动作已取消");return nil}
            return event
        }
        if mode=="--home-check",args.count==3 {
            let out=URL(fileURLWithPath:args[2])
            Task {await self.checkHome(out)}
            return
        }
        if mode=="--dive-pointer" || mode=="--dive-system" {Task{await self.divePointer()};return}
        if mode=="--dive-local" {Task{await self.diveLocal()};return}
        if mode=="--check-research-browser" {Task{await self.checkResearchBrowser()};return}
        if mode=="--dive-test",args.count==4 {
            Task{await self.diveTest(args[2],args[3])};return
        }
        if mode=="--check-vision-app",args.count==4 {
            Task{await self.checkVisionApp(URL(fileURLWithPath:args[2]),variant:args[3])}
            return
        }
        if let mode,["--check-chrome","--check-chrome-local","--check-chrome-vision"].contains(mode),args.count>=3 {
            Task{await self.checkChrome(URL(fileURLWithPath:args[2]),mode:mode,goal:args.dropFirst(3).first ?? ChromeGoal.sample)}
            return
        }
        if mode=="--check-ax" || mode=="--check-ax-local",args.count==4 {
            Task{await self.checkAX(URL(fileURLWithPath:args[2]),variant:args[3],local:mode=="--check-ax-local")}
            return
        }
        if mode=="--check-takeover" {
            Task {
                do{try await SchedulerChecks.takeover(session);exit(0)}
                catch{print("TAKEOVER FAIL",error.localizedDescription);exit(1)}
            }
            return
        }
        if mode=="--check-clicks" || mode=="--check-clicks-local",(3...4).contains(args.count) {
            Task{await self.verifyClicks(URL(fileURLWithPath:args[2]),local:mode=="--check-clicks-local",variant:args.dropFirst(3).first ?? "odd")}
            return
        }
        if mode=="--check-nav" || mode=="--check-nav-ark" {
            Task {
                try? await Task.sleep(for:.milliseconds(300))
                session.startNavigation(demo:true,onlineTest:mode=="--check-nav-ark")
                await session.operation?.value
                for entry in session.rows.reversed(){print(entry.detail,entry.title)}
                print(session.note)
                let ok = !session.alert && session.note.contains("点击 2 次") && session.note.contains("丢弃旧选择 1 次") && session.rows.contains{$0.title.contains("复用规划")}
                if args.count==3 {
                    try? await Task.sleep(for:.milliseconds(320))
                    _=try? snapshot(URL(fileURLWithPath:args[2]).appendingPathComponent("navigation.png"))
                }
                print(ok ? "NAV PASS":"NAV FAIL");exit(ok ? 0:1)
            }
        }
        if mode=="--verify-planned-workflow",args.count==3 {
            Task {await self.verifyPlannedWorkflow(URL(fileURLWithPath:args[2],isDirectory:true))}
        }
        if mode=="--verify-workflow",args.count==3 {
            Task {await self.verifyWorkflow(URL(fileURLWithPath:args[2],isDirectory:true))}
        }
        if mode=="--check-desktop-plan" {
            Task {
                session.text="请在系统自带的算数工具里把四十八和十九相乘，把完整算式连同得数记进一份全新的苹果备忘录。"
                session.run(plan:true)
                await session.operation?.value
                guard !session.alert,let plan=session.desktop,case .math(let c)=plan.input,
                      c.expected==912,plan.outputs==[.notes] else{print("PLAN FAIL",session.note);exit(1)}
                print("PLAN PASS",plan.route,"审核前未执行");exit(0)
            }
        }
        if (mode=="--verify-desktop" || mode=="--verify-chain"),args.count==3 {
            let dir=URL(fileURLWithPath:args[2],isDirectory:true)
            let single=mode=="--verify-chain"
            Task { await self.verifyDesktop(dir,single:single) }
        }
        if (3...4).contains(args.count) && ["--verify-agent","--verify-quick","--verify-ark"].contains(args[1]) {
            let dir=URL(fileURLWithPath:args[2])
            Task {
                let custom=args.count==4
                session.text=custom ? args[3]:WebAgent.sample
                try? await Task.sleep(for:.milliseconds(500))
                _=try? snapshot(dir.appendingPathComponent("agent-start.png"))
                session.startAgent(quick:args[1]=="--verify-quick")
                await session.operation?.value
                for row in session.rows.reversed() {print(row.detail,row.title)}
                print(session.note)
                let passed = !session.alert && session.rows.first?.title.hasPrefix(custom ? "https://":"https://api-docs.deepseek.com/")==true
                if session.compact {Console(s:session).resize()}
                try? await Task.sleep(for:.milliseconds(550))
                _=try? snapshot(dir.appendingPathComponent("agent-end.png"))
                Terra.shared.stop()
                exit(passed ? 0:1)
            }
        }
        if args.count==3 && args[1]=="--preview-ui" {
            let dir=URL(fileURLWithPath:args[2])
            Task {
                let night=session.dark
                do{
                    for (page,name) in [(1,"console"),(2,"settings"),(0,"lab"),(1,"night"),(2,"nightconfig"),(1,"mini"),(1,"expanded"),(2,"other")]{
                        session.dark=["night","nightconfig"].contains(name);session.page=page
                        if name=="other" {ConfigView(s:session).choose("DeepSeek");session.assist=false;session.capture=false}
                        if name=="mini" || name=="expanded" {Console(s:session).resize()}
                        try await Task.sleep(for:.milliseconds(400))
                        _=try snapshot(dir.appendingPathComponent(name+".png"))
                    }
                    session.dark=night
                    print("UI OK");exit(0)
                }catch{session.dark=night;print(error);exit(1)}
            }
        }
        if args.contains("--check-terra") {
            Task{
                do{
                    session.page=1
                    session.text="请帮我打开 Safari 并聚焦地址栏，输入 example.com，不按回车"
                    session.run(plan:true)
                    await session.operation?.value
                    guard !session.alert else{throw Problem(session.note)}
                    print("TEXT",session.text,session.note);fflush(stdout)
                    try await Task.sleep(for:.milliseconds(300))
                    guard let p=try? Step.parse(session.text),p.contains(.launch("Safari")),p.contains(.type("example.com")),!p.contains(.key("回车")) else{throw Problem("文本指令校验失败")}
                    let sample=NSImage(size:NSSize(width:450,height:160))
                    sample.lockFocus()
                    NSColor.white.setFill();NSRect(x:0,y:0,width:450,height:160).fill()
                    "青松测试".draw(at:NSPoint(x:105,y:56),withAttributes:[.foregroundColor:NSColor.black,.font:NSFont.systemFont(ofSize:48)])
                    sample.unlockFocus()
                    guard let img=sample.cgImage(forProposedRect:nil,context:nil,hints:nil) else{throw Problem("测试图生成失败")}
                    let now=timeNow()
                    let result=try await Planner(url:Terra.endpoint,key:"",model:Terra.model).plan(goal:"请仅定位图片中唯一一行中文文本，使用定位动作，不要点击。",app:"测试",image:img)
                    print("IMAGE",result,timeNow()-now)
                    guard try Step.parse(result)==[.watch("青松测试")] else{throw Problem("附图校验失败")}
                    Terra.shared.stop();print("TERRA PASS");exit(0)
                }catch{Terra.shared.stop();print("TERRA FAIL",error);exit(1)}
            }
        }
        if args.contains("--check-cross") {
            Task {
                do {
                    session.trial.cross=true
                    session.crossTest()
                    await session.operation?.value
                    let samples=session.trial.rows.map{$0.delay}
                    print("CROSS",samples,session.note)
                    if args.count==3 {
                        let dir=URL(fileURLWithPath:args[2])
                        try await Task.sleep(for:.milliseconds(300))
                        _=try snapshot(dir.appendingPathComponent("cross.png"))
                        try session.trial.export(dir.appendingPathComponent("window.csv"))
                    }
                    exit(samples.count==5 ? 0:1)
                }catch{print("CROSS FAIL",error);exit(1)}
            }
        }
        if args.count==3 && args[1]=="--verify" {
            Task{await self.verify(URL(fileURLWithPath:args[2]))}
        }
    }
    func applicationDidBecomeActive(_ n:Notification){
        // Never continue injecting actions into a target after the user returns to the bar.
        if session.simpleHome,session.running,session.boundTarget != nil {
            session.cancel(reason:"Stopped. Ready for a follow-up.")
        }
        session.refresh()
    }
    func applicationDidResignActive(_ n:Notification){
        if session.inkPad.drawing {session.inkPad.finish()}
    }
    // The floating bar can be ordered out while the pen or area picker is
    // active. Its utility panels do not count as normal document windows.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication)->Bool{!session.simpleHome}
    func applicationWillTerminate(_ n:Notification){VoiceHotkeys.shared.uninstall();session.inkPad.reset();session.liveSpeech.stop();session.cancel();Terra.shared.stop()}
    func snapshot(_ dest:URL)throws ->CGImage{
        guard let v=w.contentView,let rep=v.bitmapImageRepForCachingDisplay(in:v.bounds) else{throw Problem("view missing")}
        v.cacheDisplay(in:v.bounds,to:rep)
        try rep.representation(using:.png,properties:[:])!.write(to:dest)
        return rep.cgImage!
    }
    private func runDesktopFixture(_ command:String,dir:URL,out:URL,part:Int)async throws {
        session.text=command;session.history=false
        try await Task.sleep(for:.milliseconds(350))
        _=try snapshot(dir.appendingPathComponent("desktop-\(part)-start.png"))
        guard session.desktop != nil else{throw Problem("未解析桌面任务")}
        session.startDesktop(directory:out)
        await session.operation?.value
        if session.compact {Console(s:session).resize()}
        try await Task.sleep(for:.milliseconds(320))
        _=try snapshot(dir.appendingPathComponent("desktop-\(part)-done.png"))
        for row in session.rows.reversed(){print(row.detail,row.title)}
        print(session.note);fflush(stdout)
        guard !session.alert,session.note.contains("s ·") else{throw Problem("桌面执行失败或取消")}
    }
    @inline(never) private func verifyFixtureOutput(in folder:URL)throws {
        let files=try FileManager.default.contentsOfDirectory(at:folder,includingPropertiesForKeys:nil).filter{$0.pathExtension=="txt"}
        guard files.count==1,let file=files.first,try Data(contentsOf:file)==Data("128 × 36 = 4608\n".utf8) else{throw Problem("文件回读不符")}
        guard let app=NSWorkspace.shared.frontmostApplication,app.bundleIdentifier=="com.apple.TextEdit" else{throw Problem("文本编辑不在前台")}
        let ax=DesktopAX(app)
        guard let f=ax.focused,DesktopAX.string(f,"AXValue").clean==file.lastPathComponent else{throw Problem("跨应用内容不符")}
    }
    func verifyDesktop(_ dir:URL,single:Bool) async {
        do {
            try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
            let name="Desktop-"+String(UUID().uuidString.prefix(6))
            let out=dir.standardizedFileURL.appendingPathComponent(name,isDirectory:true)
            if single {
                try await runDesktopFixture(DesktopPlan.chain,dir:dir,out:out,part:0)
            }else {
                try await runDesktopFixture(DesktopPlan.example,dir:dir,out:out,part:0)
                try await runDesktopFixture("把访达选中的文件名整理到文本编辑",dir:dir,out:out,part:1)
            }
            try verifyFixtureOutput(in:out)
            print("DESKTOP PASS");fflush(stdout);exit(0)
        }catch{print("DESKTOP FAIL",error.localizedDescription);exit(1)}
    }
    func verify(_ dir:URL) async {
        do {
            guard PromptCatalog.snapshot().isComplete else{throw Problem("Incomplete prompt resources")}
            try ProviderConfig.verify()
            try TraceChecks.verify(dir)
            try DiveActionHistory.verify()
            try DiveTaskChecks.verify()
            try BrowserWindowSelection.verify()
            try await SchedulerChecks.verify()
            try await WorkflowChecks.run(dir)
            let steps=try Step.parse("打开 Safari；按 地址栏；输入 hello world；按 回车")
            guard steps == [.launch("Safari"),.key("地址栏"),.type("hello world"),.key("回车")],(try? Step.parse("foo"))==nil,(try? Step.parse(String(repeating:"回车；",count:9)))==nil else{throw Problem("parser")}
            func testCall(_ raw:String)->Bool {
                let call:Ark.Object=["type":"function","function":["name":"browse","arguments":raw]]
                return (try? Ark.decodeAction(call)) != nil
            }
            guard Ark.accepts(Ark.model),
                  (!Ark.isDefaultArk || Ark.accepts("deepseek-v4-1-flash-1214")),
                  !Ark.accepts("deepseek-v4-1-flash-261017"),
                  Ark.isValidEndpoint("https://api.example.com/v1/chat/completions"),
                  Ark.isValidEndpoint("http://127.0.0.1:8080/v1/chat/completions"),
                  !Ark.isValidEndpoint("http://example.com/v1/chat/completions"),
                  !Ark.isValidEndpoint("https://user:pass@example.com/v1"),
                  testCall(#"{"action":"open","index":1}"#),
                  !testCall(#"{"action":"open","index":true}"#),
                  !testCall(#"{"action":"open","index":0}"#),
                  !testCall(#"{"action":"open","index":1,"url":"https://example.com"}"#),
                  !testCall(#"{"action":"search","index":0}"#) else{throw Problem("Ark tool validation")}
            let chain=try DesktopPlan(DesktopPlan.chain)
            guard chain.outputs==[.file,.reveal,.selectedName,.editor] else{throw Problem("Desktop handoff validation")}
            let desktop=try DesktopPlan(DesktopPlan.example)
            let selected=try DesktopPlan("把访达选中的文件名整理到文本编辑")
            let link=try DesktopPlan("打开 python.org，进入社区，把链接写入新备忘录")
            let literal=try DesktopPlan("新建备忘录，写入「明天开会」")
            guard case .math(let math)=desktop.input,math.matches("4608"),!math.matches("4609"),
                  desktop.outputs==[.file,.reveal],case .selection=selected.input,selected.outputs==[.editor],
                  case .web(let source)=link.input,source=="打开 python.org，进入社区",link.outputs==[.notes],
                  case .text(let text)=literal.input,text=="明天开会",literal.outputs==[.notes],
                  try Calculation("7-9").matches("-2"),try Calculation("1.5加上2").matches("3.5"),
                  try Calculation("5÷2").matches("2.5"),
                  (try? DesktopPlan("计算 1÷0"))==nil,(try? DesktopPlan("计算 1+2*3"))==nil,
                  (try? DesktopPlan("打开计算器"))==nil,
                  (try? DesktopPlan("输入 2+3"))==nil,
                  (try? DesktopPlan("计算 12+9，把结果覆盖已有备忘录"))==nil,
                  (try? DesktopPlan("计算 12+9，发送给朋友"))==nil,
                  (try? DesktopPlan("计算 12+9，保存为文本文件，写入备忘录"))==nil,
                  (try? DesktopPlan("新建备忘录，写入「」"))==nil
            else{throw Problem("Desktop plan validation")}
            print("Desktop tasks, value checks and invalid task rejection passed")
            let byDomain=try WebPolicy("打开 python.org，进入社区，再找到活动")
            let zh=try WebPolicy("打开浏览器，搜索 大熊猫 栖息地。")
            let direct=try WebPolicy("访问 https://www.w3.org，找到 About")
            let lang=try WebPolicy("search for machine learning")
            guard byDomain.startURL?.host=="python.org",byDomain.targets==["社区","活动"],
                  byDomain.score("Community",target:byDomain.targets.first)>=95,
                  byDomain.score("Community events",target:byDomain.targets.first)<95,
                  byDomain.score("Events",target:"活动")>=95,byDomain.score("Pricing",target:"定价")>=95,
                  zh.searchOnly,zh.brand=="大熊猫 栖息地",lang.searchOnly,lang.brand=="machine learning",
                  direct.linkScore("Read more about W3C",url:URL(string:"https://www.w3.org/about/")!,target:"About")>=95,
                  direct.linkScore("Learn about W3C",url:URL(string:"https://www.w3.org/standards/")!,target:"About")<95,
                  direct.startURL?.host=="www.w3.org",direct.targets==["About"],
                  (try? WebPolicy("打开 https://example.com/checkout"))==nil,
                  (try? WebPolicy("打开 https://example.com?token=abc"))==nil,
                  (try? WebPolicy("打开 https://127.0.0.1"))==nil,
                  (try? WebPolicy("打开 https://service.local"))==nil,
                  !byDomain.eligible("About",URL(string:"https://python.org/logout")!,root:"python.org"),
                  !byDomain.eligible("About",URL(string:"https://python.org.evil.org/about")!,root:"python.org"),
                  !byDomain.eligible("About",URL(string:"https://python.org/test.zip")!,root:"python.org")
            else{throw Problem("General navigation policy")}
            func chunk(_ delta:Ark.Object,_ finish:String?=nil)throws -> String {
                var choice:Ark.Object=["index":0,"delta":delta]
                if let finish {choice["finish_reason"]=finish}
                let payload:Ark.Object=["model":Ark.model,"choices":[choice]]
                return String(decoding:try JSONSerialization.data(withJSONObject:payload),as:UTF8.self)
            }
            let first:Ark.Object=["index":0,"id":"fixture","type":"function","function":["name":"browse","arguments":"{\"action\":\"tar"]]
            let last:Ark.Object=["index":0,"function":["arguments":"get\",\"index\":22}"]]
            var stream=Ark.ToolStream()
            try stream.consume(chunk(["tool_calls":[first]]))
            try stream.consume(chunk(["tool_calls":[last]]))
            guard (try? stream.action())==nil else {throw Problem("stream fragment executed")}
            var malformed=stream
            let multiple=try chunk(["tool_calls":[first,first]])
            guard (try? malformed.consume(multiple))==nil else{throw Problem("parallel calls accepted")}
            try stream.consume(chunk([:],"tool_calls"))
            let action=try stream.action()
            guard action["index"] as? Int==22,action["action"] as? String=="target" else {throw Problem("tool stream reconstruction")}
            print("General browsing and SSE safeguards passed")
            print("Ark tool validation passed")
            session.text=WebAgent.sample
            let brand=try WebPolicy(session.text)
            let root="example.com"
            let rule=try WebPolicy("搜索 Example，进入官网，找到 API 文档")
            guard session.webGoal,brand.docs,brand.api,brand.brand=="DeepSeek",
                  brand.isDocumentTitle("First API Call | Example API Docs"),!brand.isDocumentTitle("Product Docs"),
                  rule.matches(URL(string:"https://www.example.com/")!),
                  rule.eligible("API Docs",URL(string:"https://docs.example.com/api")!,root:root),
                  !rule.eligible("API Docs",URL(string:"https://docs.example.com.evil.org/")!,root:root),
                  !rule.eligible("API Docs",URL(string:"https://docs.example.com/?token=test")!,root:root),
                  !rule.eligible("Example",URL(string:"https://www.baidu.com/other.php?url=ad")!,root:nil),
                  !rule.eligible("Example 广告",URL(string:"https://www.baidu.com/link?url=ad")!,root:nil),
                  !rule.matches(URL(string:"http://example.com")!),!rule.matches(URL(string:"https://example.com.evil.com")!),
                  !rule.matches(URL(string:"https://example.com@evil.com")!),
                  !rule.quickMatch("API Keys",home:false),rule.quickMatch("API 文档",home:false),
                  (try? WebPolicy("搜索 Example；输入密码"))==nil else{throw Problem("browser policy")}
            session.text="输入 搜索 Example，进入官网"
            guard !session.webGoal else{throw Problem("manual input changed to browser action")}
            session.text=""
            print("Browser policy passed")
            let unsafe=Terra.Result(steps:[.init(verb:"输入",value:"abc；按 回车")])
            let empty=Terra.Result(steps:[])
            let valid=Terra.Result(steps:[.init(verb:"按",value:"地址栏"),.init(verb:"输入",value:"example.com")])
            guard (try? unsafe.commands())==nil,(try? empty.commands())==nil,
                  try valid.commands()=="按 地址栏；输入 example.com" else{throw Problem("Terra schema check")}
            let a=Word(text:"FlashDive",box:.zero)
            guard (try? Word.match("FlashDive",in:[a,a]))==nil,try Word.match("flashdive",in:[a]) != nil else{throw Problem("matcher")}
            try await Task.sleep(for:.seconds(0.6))
            let img=try snapshot(dir.appendingPathComponent("lab.png"))
            let t=session.trial
            t.start();try await Task.sleep(for:.milliseconds(100));session.cancel()
            try await Task.sleep(for:.milliseconds(650))
            guard t.rows.isEmpty && !t.running else{throw Problem("cancel")}
            t.start()
            for _ in 0..<255 {if !t.running{break};try await Task.sleep(for:.milliseconds(200))}
            try t.export(dir.appendingPathComponent("results.csv"))
            _=try snapshot(dir.appendingPathComponent("result.png"))
            for page in [1,2] {
                session.page=page;try await Task.sleep(for:.milliseconds(350))
                _=try snapshot(dir.appendingPathComponent("page\(page).png"))
            }
            session.page=1
            try await Task.sleep(for:.milliseconds(300))
            Console(s:session).resize()
            try await Task.sleep(for:.milliseconds(350))
            _=try snapshot(dir.appendingPathComponent("compact.png"))
            let words=try await recognize(img)
            print("parser, cancellation, matching passed. OCR:",words.map{$0.text})
            print("hit",t.rows.filter{$0.hit}.count,"/",t.rows.count,"p50",t.percent(0.5),"p95",t.percent(0.95))
            guard t.rows.count==12 && t.rows.allSatisfy({$0.hit}) && !words.isEmpty else{throw Problem("test failed")}
            print("PASS")
            exit(0)
        }catch{print("FAIL",error);exit(1)}
    }
}
#if FLASHDIVE_LIVE_TEST
MainActor.assumeIsolated {Runner.main()}
#else
if CommandLine.arguments.contains("--verify-action-history") {
    do {try DiveActionHistory.verify();exit(0)}
    catch {print("ACTION HISTORY FAIL",error.localizedDescription);exit(1)}
}
MainActor.assumeIsolated {
if ProviderConfig.strippingFlag(from: CommandLine.arguments).dropFirst().first == "--mcp" { FlashDiveMCP.run() }
let application=NSApplication.shared
let delegate=Delegate()
application.delegate=delegate
application.setActivationPolicy(.regular)
application.run()
}
#endif
