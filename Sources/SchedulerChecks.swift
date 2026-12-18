import AppKit

@MainActor enum SchedulerChecks {
    private static func checkCreatePanel(in directory:URL)throws {
        let bad=Problem("创建面板回归失败。")
        let goal="帮我用vscode在桌面新建一个python文件，名字为test.py"
        let raw=#"["desktop","py","test.py"]"#
        let plan=try BlankDocument.decode(raw,goal:goal)
        let file=try plan.destination(in:directory)
        guard file.lastPathComponent=="test.py",plan.folder == .desktop,
              EditorDocument.resumable(button:"Create File",actual:"test.py",expected:"test.py",explicit:true),
              !EditorDocument.resumable(button:"Save",actual:"test.py",expected:"test.py",explicit:true),
              !EditorDocument.resumable(button:"Create File",actual:"other.py",expected:"test.py",explicit:true),
              !EditorDocument.resumable(button:"Create File",actual:"test.py",expected:"test.py",explicit:false)
        else{throw bad}
        for badPlan in [#"["desktop","py",""]"#,#"["desktop","py","est.py"]"#,
                        #"["desktop","py","test"]"#,#"["documents","py","test.py"]"#,
                        #"["desktop","txt","test.py"]"#,#"["desktop","py","../test.py"]"#] {
            guard (try? BlankDocument.decode(badPlan,goal:goal))==nil else{throw bad}
        }
        try Data("keep".utf8).write(to:file,options:.withoutOverwriting)
        guard (try? plan.destination(in:directory))==nil,try Data(contentsOf:file)==Data("keep".utf8) else{throw bad}
        let md=try BlankDocument.decode(#"["desktop","md","notes.md"]"#,goal:"在桌面新建 notes.md")
        guard md.name=="notes.md" else{throw bad}
        print("CREATE FILE SHEET PASS")
    }
    static func verify()async throws {
        let bad=Problem("调度回归失败。")
        var turn=VoiceTurn()
        _=turn.hear("打开浏览器",now:1)
        turn.commit("打开浏览器",now:1)
        let old=turn.revision
        _=turn.hear("打开浏览器，然后搜索",now:2)
        guard turn.pending=="然后搜索",turn.revision>old else{throw bad}
        turn.boundary()
        _=turn.hear("明天的天气",now:3)
        guard turn.pending=="然后搜索 明天的天气",turn.previous=="打开浏览器",
              VoiceTurn.control("等一下"),!VoiceTurn.control("输入暂停"),
              VoiceTurn.suffix("open Mail",after:"open Maps")==nil,
              try VoiceGate.decode(Data(#"{"answers":{"gate":{"choice":"ready"}}}"#.utf8),status:200),
              try !VoiceGate.decode(Data(#"{"answers":{"gate":{"choice":"wait"}}}"#.utf8),status:200),
              (try? VoiceGate.decode(Data(#"{"answers":{"gate":{"choice":"click"}}}"#.utf8),status:200))==nil,
              (try? VoiceGate.decode(Data(),status:451))==nil else{throw bad}
        let gate=try VoiceGate.request("continuation",previous:"previous",key:"test-only")
        guard gate.url?.host=="api.typesafe.ai",let bytes=gate.httpBody,
              let gatePayload=try JSONSerialization.jsonObject(with:bytes) as? [String:Any],
              gatePayload["assets"]==nil,gatePayload["state"] as? [String:String]==["previous":"previous","speech":"continuation"],
              !String(decoding:bytes,as:UTF8.self).contains("test-only") else{throw bad}
        var segments=VoiceTurn()
        _=segments.hear("展开光谱图",now:2)
        guard segments.next(now:2.3,quiet:0.3,allowProbe:false)==nil,
              let segment=segments.next(now:2.4,quiet:0.4,allowProbe:false),!segment.tentative else{throw bad}
        _=segments.hear("展开光谱图，然后切换到红外",now:3,final:true)
        guard segments.contains(segment),segments.next(now:3,quiet:0,allowProbe:false)?.text=="展开光谱图，然后切换到红外" else{throw bad}
        segments.commit(segment.text,now:3)
        guard segments.pending=="然后切换到红外",
              let probe=segments.next(now:3.1,quiet:0,allowProbe:true) else{throw bad}
        _=segments.hear("展开光谱图，然后切换到紫外",now:4)
        guard !segments.contains(probe),
              VoiceRecognition.hints(language:"zh-CN",apps:[],custom:"Atlas，atlas，测试").prefix(2)==["Atlas","测试"],
              VoiceRecognition.finalized("邮箱是 tina 艾特 example 点 com")=="邮箱是 tina@example.com",
              VoiceRecognition.finalized("地址是123@126 .com")=="地址是123@126.com",
              VoiceRecognition.finalized("明天三点开会")=="明天三点开会",
              VoiceRecognition.incompleteAddress("邮箱是 tom@126"),
              VoiceRecognition.incompleteAddress("邮箱是小明艾特栗子点C"),
              !VoiceRecognition.incompleteAddress("tina@example.com") else{throw bad}
        var end=VoiceTurn()
        _=end.hear("检查明天的安排",now:1,final:true)
        guard let complete=end.next(now:1,quiet:0,allowProbe:false,streaming:true),complete.phase == .boundary else{throw bad}
        end.waited(complete)
        end.boundary()
        guard end.next(now:2,quiet:0.9,allowProbe:false,streaming:true)==nil,
              let retry=end.next(now:2.2,quiet:1.1,allowProbe:false,streaming:true),retry.phase == .settled,
              end.next(now:5,quiet:4,allowProbe:true,streaming:true)==nil else{throw bad}
        _=end.hear("改成下周一",now:5.1,final:true)
        guard !end.contains(retry),VoiceTurn.nonRequest("请不要点击"),!VoiceTurn.nonRequest("在文档里输入不要点击") else{throw bad}
        var delayed=VoiceTurn()
        _=delayed.hear("查找编号123",now:1)
        guard delayed.next(now:1.4,quiet:0.4,allowProbe:false,streaming:true)==nil else{throw bad}
        _=delayed.hear("查找编号123456 的记录并排序",now:2,pauses:["查找编号123456 的记录"])
        guard delayed.next(now:2,quiet:0,allowProbe:false,streaming:true)?.text=="查找编号123456 的记录",
              SpokenCommand.allows(try DiveAction("click,@光谱分析",goal:"")),
              !SpokenCommand.allows(try DiveAction("click,@删除",goal:"")),
              !SpokenCommand.allows(try DiveAction("press,enter",goal:"")),
              !SpokenCommand.allows(try DiveAction("click,42,99",goal:"")) else{throw bad}
        print("VOICE SEGMENTS PASS · pauses, retained prefixes, corrections, vocabulary and complete addresses")
        print("VOICE GATE PASS · bounded text, binary decisions, partial revisions and rollover")
        let locate=VisualStage.locate
        let typed=VisualStage.readback
        let desktop=CGRect(x:-900,y:20,width:800,height:600)
        let webStart=VisionNavigation.parse("打开baidu.com 搜索deepseek，并打开第一个结果")
        guard webStart?.goal.query=="deepseek",webStart?.remaining=="打开第一个结果",
              webStart?.goal.home.host=="www.baidu.com",
              VisionNavigation.parse("打开 baidu.com")?.remaining=="",
              VisionNavigation.parse("在 Chrome，打开 bing.com，搜索 2048")?.goal.query=="2048",
              VisionNavigation.parse("打开 http://baidu.com")==nil,
              VisionNavigation.parse("打开baidu.com/login")==nil,
              VisionNavigation.parse("打开baidu.com@evil.com")==nil,
              VisionNavigation.parse("把baidu.com发给他")==nil,
              (try? WindowAction.preventDuplicate(.press("enter"),previous:.press("enter")))==nil else{throw bad}
        print("VISION NAVIGATION AND DUPLICATE GUARD PASS")
        let text="输入「Glide, 2048」"
        guard try WindowAction.parse("type,Glide, 2048",goal:text,count:0) == .type("Glide, 2048"),
              try WindowAction.parse("ax,2",goal:text,count:2) == .control(1),
              try WindowAction.parse("click, 120, 600",goal:text,count:0) == .click(120,600),
              try WindowAction.parse("scroll,380,412,-4",goal:text,count:0) == .scroll(380,412,-4),
              try WindowAction.parse("press,tab",goal:text,count:0) == .press("tab"),
              try WindowAction.point(300,500,in:desktop)==CGPoint(x:-660,y:320),
              (try? WindowAction.point(300,12,in:desktop))==nil else{throw bad}
        let chromeRect=CGRect(x:0,y:25,width:1512,height:949)
        let popupRect=CGRect(x:120,y:96,width:640,height:260)
        guard (try? WindowAction.point(20,18,in:chromeRect))==nil,
              try WindowAction.point(250,18,in:chromeRect).y>chromeRect.minY+8,
              try WindowAction.point(20,40,in:popupRect,borderless:true).y>popupRect.minY+4,
              (try? WindowAction.point(20,10,in:popupRect,borderless:true))==nil,
              try DiveLoop.armsTyping(DiveAction("hotkey,cmd+l",goal:"")),
              try DiveLoop.armsTyping(DiveAction("hotkey,cmd+t",goal:"")),
              try DiveLoop.armsTyping(DiveAction("hotkey,cmd+f",goal:"")),
              try DiveLoop.armsTyping(DiveAction("type,abc",goal:"abc")),
              try DiveLoop.armsTyping(DiveAction("paste,abc",goal:"abc")),
              try !DiveLoop.armsTyping(DiveAction("hotkey,cmd+s",goal:"")),
              try !DiveLoop.armsTyping(DiveAction("click,250,18",goal:"")) else{throw bad}
        let mainWin=DiveSurface(pid:100,id:1,rect:chromeRect,layer:0)
        let omnibox=DiveSurface(pid:100,id:2,rect:popupRect,layer:0)
        guard DiveWindows.isSuggestion(top:omnibox,current:mainWin,visible:[omnibox,mainWin],known:[1],suggestion:nil,typed:true,armed:true),
              !DiveWindows.isSuggestion(top:omnibox,current:mainWin,visible:[omnibox,mainWin],known:[1],suggestion:nil,typed:false,armed:true),
              DiveWindows.isSuggestion(top:omnibox,current:mainWin,visible:[omnibox,mainWin],known:[1,2],suggestion:2,typed:false,armed:false) else{throw bad}
        for command in ["ax,0","ax,3","type,hidden","type,","press,cmd+v","press,delete","click,1010,400","click,33,99\npress,enter","scroll,20,30,0","scroll,20,30,-9","done,ok","launch,Other"] {
            guard (try? WindowAction.parse(command,goal:text,count:2))==nil else{throw bad}
        }
        func fixture(_ name:String,_ id:String)->AppTarget {
            AppTarget(url:URL(fileURLWithPath:"/Applications/"+name+".app"),id:id,name:name)
        }
        let apps=[fixture("Clash Verge","test"),fixture("Safari","com.apple.Safari"),fixture("企业微信","com.tencent.WeWorkMac"),fixture("Google Chrome","com.google.Chrome")]
        func named(_ text:String)->String? {AppTarget.match(text,in:apps)?.app.name}
        guard named("打开clash verge的设置")=="Clash Verge",named("在 Safari 中搜索")=="Safari",
              named("帮我去企业微信定一个明天下午4点的会议")=="企业微信",
              named("去 Safari查看书签")=="Safari",named("去 SafariBeta查看书签")==nil,
              named("打开企微的设置")=="企业微信",named("请帮我在企微里搜索王明")=="企业微信",
              named("打开 Chrome，搜索企微")=="Google Chrome",named("用chrome搜索2048")=="Google Chrome",
              AppTarget.match("打开企微",in:apps)?.openOnly==true,AppTarget.match("打开企微的设置",in:apps)?.openOnly==false,
              AppTarget.match("打开 Clash Verge 的设置",in:apps+[apps[0]])==nil,
              named("输入 Safari")==nil,named("打开 SafariBeta")==nil,
              AppTarget.extracted("Safari",goal:"搜索 Safari",list:apps)==nil,
              AppTarget.extracted("企微",goal:"请把企微切到前台",list:apps)?.id=="com.tencent.WeWorkMac",
              AppTarget.extracted("Safari",goal:"打开企微",list:apps)==nil,
              VisionChoice.next(compact:false,hasGoal:true,launchOnly:true,ark:true,hasKey:true,canLoad:false,allowed:true) == .launch,
              VisionChoice.next(compact:false,hasGoal:true,launchOnly:false,ark:true,hasKey:false,canLoad:true,allowed:true) == .load,
              VisionChoice.next(compact:false,hasGoal:true,launchOnly:false,ark:true,hasKey:true,canLoad:false,allowed:false) == .access,
              VisionChoice.next(compact:false,hasGoal:true,launchOnly:false,ark:true,hasKey:true,canLoad:false,allowed:true) == .run,
              VisionChoice.readArk("OTHER=hello\nARK_API_KEY='test-only'")=="test-only",
              VisionChoice.readArk("ARK_API_KEY=$TOKEN")==nil else{throw bad}
        let collision=apps+[fixture("Clash Mini","mini")]
        guard named("打开clash")=="Clash Verge",named("打开 Clash 的设置")=="Clash Verge",
              named("打开ClashX")==nil,named("打开Clash Plus")==nil,
              AppTarget.match("打开clash",in:apps)?.openOnly==true,
              AppTarget.match("打开clash",in:collision)==nil,
              AppTarget.match("打开Clash Verge",in:collision)?.app.name=="Clash Verge",
              AppTarget.named("Clash",in:collision).count==2,
              AppTarget.named("Clash",in:collision+[fixture("Clash","exact")]).first?.id=="exact",
              EntryIntent.parse("打开桌面上的Example")==EntryIntent(kind:.open,name:"Example"),
              EntryIntent.parse("关闭浏览器里的示例标签页")==EntryIntent(kind:.tab,name:"示例"),
              EntryIntent.parse("关掉浏览器标签页")==EntryIntent(kind:.tab,name:"浏览器"),
              EntryIntent.parse("请把当前标签页关掉")==EntryIntent(kind:.tab,name:""),
              EntryIntent.parse("关闭 Chrome 的当前标签页")==EntryIntent(kind:.tab,name:"Chrome"),
              EntryIntent.parse("Close the current tab")==EntryIntent(kind:.tab,name:""),
              EntryIntent.parse("然后把当前窗口关掉")==EntryIntent(kind:.window,name:""),
              EntryIntent.parse("把这个应用关了")==EntryIntent(kind:.window,name:""),
              EntryIntent.parse("关闭浏览器窗口")?.windowShortcut(bundle:"com.google.Chrome",browser:true,buttonVisible:false)==[.maskCommand,.maskShift],
              EntryIntent.parse("关闭当前窗口")?.windowShortcut(bundle:"org.example.app",browser:false,buttonVisible:false) == .maskCommand,
              EntryIntent.parse("关闭当前窗口")?.windowShortcut(bundle:"org.example.app",browser:false,buttonVisible:true)==nil,
              EntryIntent.parse("关闭当前窗口")?.windowShortcut(bundle:"org.example.browser",browser:true,buttonVisible:false)==nil,
              EntryIntent.parse("关闭标签页")?.windowShortcut(bundle:"com.google.Chrome",browser:true,buttonVisible:false)==nil,
              EntryIntent.parse("关闭Clash")==EntryIntent(kind:.close,name:"Clash"),
              EntryIntent.parse("退出 Clash Verge")?.kind == .quit,
              EntryIntent.parse("关闭当前窗口")?.kind == .window,
              EntryIntent.parse("不要关闭浏览器")==nil,EntryIntent.parse("搜索关掉浏览器标签页")==nil,
              DesktopEntry.score("Clash Verge.app",query:"clash")==1,
              DesktopEntry.score("Gmail",query:"mail")==0,
              DesktopEntry.global(CGRect(x:0.25,y:0.5,width:0.5,height:0.25),display:desktop)==CGRect(x:-700,y:320,width:400,height:150),
              (try? DiveAction("hotkey,cmd+w",goal:"打开网页"))==nil else{throw Problem("Entry routing checks failed.")}
        print("ENTRY PASS · unique short names, ambiguous apps, desktop transforms and close scope")
        let mail=fixture("Mail","com.apple.mail")
        let choices=apps+[mail]
        for goal in ["打开gmail","打开 Gmail","打开 Hotmail","Open webmail","打开 Mailbox","打开 mail.example.com","打开 work-mail","打开 https://example.org/mail","搜索 Mail"] {
            guard AppTarget.match(goal,in:choices)==nil,AppTarget.extracted("Mail",goal:goal,list:choices)==nil else{
                throw Problem("Embedded app name matched: "+goal)
            }
        }
        for goal in ["打开Mail","请把 Mail 切到前台","从 Gmail 切换到 Mail"] {
            guard AppTarget.extracted("mail",goal:goal,list:choices)?.id==mail.id else{throw bad}
        }
        guard AppTarget.match("打开 Mail",in:choices)?.app.id==mail.id else{throw bad}
        print("APP NAME PASS · browser follow-ups and explicit app names")
        let auto=Session()
        auto.catalog=apps;auto.axMode=true;auto.text="打开企微"
        guard auto.launchOnly,auto.target==nil,auto.targetLabel=="企业微信" else{throw bad}
        auto.selected=42;auto.text="打开 Chrome 的设置"
        guard auto.selected==0,!auto.launchOnly,auto.targetLabel=="Google Chrome" else{throw bad}
        auto.appVision=true;auto.text="打开企微"
        guard auto.visionNext == .launch else{throw bad}
        auto.text="输入「打开 Safari」"
        guard auto.automatic==nil,AppTarget.extracted("Safari",goal:auto.text,list:apps)==nil else{throw bad}
        let request="帮我用vscode在桌面新建一个txt"
        auto.catalog=apps+[fixture("Visual Studio Code","com.microsoft.VSCode")]
        auto.text=request
        let good=#"["desktop","txt",""]"#
        guard auto.targetLabel=="Visual Studio Code",!auto.launchOnly,
              BlankDocument.candidate(request),try BlankDocument.decode(good,goal:request).folder == .desktop,
              !BlankDocument.candidate("用 VS Code 打开桌面现有的 txt"),
              !BlankDocument.candidate("用 Chrome 搜索 如何在桌面新建txt"),
              (try? BlankDocument.decode(good,goal:"不要在桌面新建txt"))==nil,
              (try? BlankDocument.decode(good,goal:"在桌面新建txt，写入内容"))==nil else{throw bad}
        for invalid in [#"["documents","txt",""]"#,#"["desktop","md",""]"#,#"["desktop","txt","notes"]"#,#"["desktop","txt","../test.txt"]"#,"stop"] {
            guard (try? BlankDocument.decode(invalid,goal:request))==nil else{throw bad}
        }
        let testDir=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:testDir,withIntermediateDirectories:false)
        defer{try? FileManager.default.removeItem(at:testDir)}
        let plan=try BlankDocument.decode(good,goal:request)
        let initialFile=try plan.destination(in:testDir)
        try Data("original".utf8).write(to:initialFile,options:.withoutOverwriting)
        let named=try BlankDocument.decode(#"["desktop","txt","未命名.txt"]"#,goal:"在桌面新建未命名.txt")
        guard try plan.destination(in:testDir).lastPathComponent=="未命名 2.txt",
              (try? named.destination(in:testDir))==nil,try String(contentsOf:initialFile,encoding:.utf8)=="original" else{throw bad}
        try checkCreatePanel(in:testDir)
        try diveProtocol()
        try visualWaitHistory()
        print("EDITOR DOCUMENT PASS")
        print("AUTOMATIC APP TARGET PASS")
        print("VISION ENTRY PASS")
        let original=Session()
        original.axMode=true;original.appVision=true;original.text=ChromeGoal.sample
        guard !original.chromeRoute else{throw bad}
        original.text="另一项任务"
        original.axMode=false
        guard !original.appVision else{throw bad}
        print("APP VISION POLICY PASS")
        guard try locate.parse("click, 260, 230",query:nil) == .click(260,230),
              try VisualAction.point(260,230,in:desktop)==CGPoint(x:-692,y:158),
              (try? VisualAction.point(240,100,in:desktop))==nil,
              try locate.parse("scroll,3",query:nil) == .scroll(3),
              try VisualStage.focus(260,230).parse("type",query:"词") == .type,
              try typed.parse("enter,C++ 中文, test",query:"C++ 中文, test") == .enter,
              (try? typed.parse("enter,DeepSeek",query:"deepseek"))==nil,
              (try? typed.parse("enter",query:"deepseek"))==nil,
              (try? VisualStage.focus(260,230).parse("type,hello",query:"词"))==nil,
              (try? VisualStage.results.parse("enter,again",query:"again"))==nil,
              try VisualStage.results.parse("done",query:"词") == .done,
              !typed.prompt(query:"secret_query").contains("secret_query")
        else{throw bad}
        for command in ["click,-1,45","click,10,1000","click,20,50,30","click,10,99\nenter","scroll,5","scroll,-2","type","done","stop","click,NaN,30"] {
            guard (try? locate.parse(command,query:nil))==nil else{throw bad}
        }
        let chrome=try ChromeGoal.local(ChromeGoal.sample)
        let plus=try ChromeGoal.local("用 Google Chrome 打开 www.baidu.com，搜索 C++ 中文 & Swift")
        let selected=try ChromeGoal.local("打开baidu.com，搜索2048")
        let engine=try ChromeGoal.local("在 Chrome 搜索苹果")
        guard ChromeGoal.routes(ChromeGoal.sample,selected:false),
              ChromeGoal.routes("打开baidu.com，搜索2048",selected:true),
              !ChromeGoal.routes("搜索 Google Chrome",selected:false),
              !ChromeGoal.routes("打开 Chrome；按 地址栏",selected:false),
              chrome.home.host=="www.baidu.com",chrome.query=="deepseek",selected.query=="2048",engine.query=="苹果",
              let url=chrome.results,let special=plus.results,
              chrome.verified(url,title:"deepseek_百度搜索 - Google Chrome"),
              plus.verified(special,title:"C++ 中文 & Swift_百度搜索"),
              !chrome.verified(url,title:"百度安全验证"),
              !chrome.verified(URL(string:"https://www.baidu.com/s?wd=other")!,title:"deepseek_百度搜索"),
              !chrome.verified(URL(string:"https://www.baidu.com.example.org/s?wd=deepseek")!,title:"deepseek_百度搜索"),
              !chrome.verified(URL(string:"https://www.baidu.com/s?wd=deepseek&wd=x")!,title:"deepseek_百度搜索"),
              (try? ChromeGoal(goal:ChromeGoal.sample,site:"evil.org",query:"deepseek"))==nil,
              (try? ChromeGoal(goal:ChromeGoal.sample,site:"baidu.com",query:"seek"))==nil else{throw bad}
        for goal in ["打开 http://baidu.com，搜索test","打开 a.local，搜索test","打开 https://user@baidu.com","打开baidu.com，搜索密码","打开baidu.com，搜索","打开baidu.com/checkout，搜索test"]{
            guard (try? ChromeGoal.local(goal))==nil else{throw bad}
        }
        guard try ChromeGoal.decode(#"[["baidu.com","DeepSeek"]]"#,goal:ChromeGoal.sample).query=="deepseek",
              (try? ChromeGoal.decode(#"[["baidu.com","deepseek"],["x.com","deepseek"]]"#,goal:ChromeGoal.sample))==nil else{throw bad}
        print("CHROME POLICY PASS")
        var stream=AXRows()
        guard try stream.feed("c,").isEmpty,try stream.feed("1\r").isEmpty,
              try stream.feed("\nf,2\na,2\ndo")==[.press(1),.focus(2),.activate(2)],
              try stream.feed("ne",final:true)==[.done] else{throw bad}
        var single=AXRows()
        guard try single.feed("c,1").isEmpty,try single.feed("",final:true)==[.press(1),.done] else{throw bad}
        for raw in ["c,","c,0\ndone","c,81\ndone","a,3\ndone","c,1,3\ndone","done\nc,1","c,1\ndone extra","click,260,230\ndone",String(repeating:"c,1\n",count:9)+"done"] {
            var parser=AXRows()
            guard (try? parser.feed(raw,final:true))==nil else{throw bad}
        }
        print("AX STREAM PASS · 分片、截断、终止、越界")
        let point=ClickPoint(x:260,y:230)
        guard try ClickPoint.parse("click, 260, 230\r\nclick,260,230",allowed:[point])==[point,point] else{throw bad}
        for input in ["stop","click,260,230\nclick,1,2","click,-1,230","click,260,230 extra","tap,260,230","click,260,230\n\nclick,260,230",String(repeating:"click,260,230\n",count:9)] {
            guard (try? ClickPoint.parse(input,allowed:[point]))==nil else{throw bad}
        }
        print("CLICK PROTOCOL PASS")
        let queue=AgentScheduler([.watch("目标"),.tap("按钮")],token:23)
        guard let first=try queue.next(23),first.next == .tap("按钮"),(try? queue.next(23))==nil,
              (try? queue.commit(first,current:24))==nil else{throw bad}
        try queue.commit(first,current:23)
        guard (try? queue.commit(first,current:23))==nil,let last=try queue.next(23),last.next==nil else{throw bad}
        try queue.commit(last,current:23)
        guard try queue.next(23)==nil else{throw bad}
        let nav=try NavigationGoal(NavigationGoal.example)
        guard nav.target=="预览",nav.allowed.count==3 else{throw bad}
        for input in ["导航到「预览」，可点击「预览」","导航到「预览」，可点击「删除」","导航到「预览」，可点击「视图」「视图」","导航到「预览」，可点击「视图」；按 回车"] {
            guard (try? NavigationGoal(input))==nil else{throw bad}
        }
        let element=AXUIElementCreateApplication(getpid())
        let store=EnvironmentStore()
        func sample(_ x:Int)->ControlSnapshot {
            ControlSnapshot(controls:[.init(name:"测试",element:element,center:CGPoint(x:x,y:12),enabled:true)])
        }
        guard store.observe(sample(0))==1,store.observe(sample(0))==1,
              store.observe(sample(1))==2,store.observe(.init(controls:[]))==3 else{throw bad}
        print("SCHEDULER PASS · 顺序、旧任务、重复提交、按钮移动与消失")
    }
    static func visualWaitHistory()throws {
        let s=Session()
        s.axMode=true;s.appVision=true;s.running=true
        let token=s.gen
        let failure=Problem("等待记录没有正确结算。")
        s.beginVisualWait(frame:14,model:"DeepSeek",token:token)
        guard s.rows.first?.pending==true,
              let click=NSEvent.mouseEvent(with:.leftMouseDown,location:.zero,modifierFlags:[],timestamp:timeNow(),windowNumber:0,context:nil,eventNumber:1,clickCount:1,pressure:1) else{throw failure}
        s.operatorEvent(click,token:token)
        guard !s.running,s.rows.count==1,s.rows[0].bad,!s.rows[0].pending,s.rows[0].title.contains("第 14 帧"),s.rows[0].title.contains("鼠标点击") else{throw failure}
        s.running=true
        s.beginVisualWait(frame:1,model:"DeepSeek",token:s.gen)
        s.endVisualWait(token:token)
        guard s.rows[0].pending else{throw failure}
        s.endVisualWait(token:s.gen)
        guard !s.rows[0].bad,!s.rows[0].pending,s.rows[0].title.contains("已收到") else{throw failure}
        s.beginVisualWait(frame:2,model:"DeepSeek",token:s.gen)
        s.cancel(reason:"已按 Esc，剩余动作已取消")
        guard s.rows.first?.title.contains("Esc")==true,!s.rows.contains(where:{$0.pending}) else{throw failure}
        print("VISUAL HISTORY PASS · 第 14 帧接管 / 旧请求隔离 / 正常回复 / Esc 停止")
    }
    static func takeover(_ s:Session)async throws {
        s.startNavigation(demo:true)
        guard let task=s.operation else{throw Problem(s.note)}
        let end=timeNow()+4
        while s.rows.isEmpty && s.running && timeNow()<end {try await Task.sleep(for:.milliseconds(8))}
        guard s.running,s.rows.first?.title.contains("观察窗口变化")==true,
              let event=NSEvent.mouseEvent(with:.leftMouseDown,location:.zero,modifierFlags:[],timestamp:timeNow(),windowNumber:0,context:nil,eventNumber:1,clickCount:1,pressure:1) else{
            s.cancel();await task.value;throw Problem("接管测试无法启动。")
        }
        // Exercise the same local handler without posting an input event to the user's desktop.
        s.operatorEvent(event,token:s.gen)
        await task.value
        try await Task.sleep(for:.milliseconds(850))
        guard !s.running,s.operation==nil,s.monitor==nil,s.note.contains("用户接管"),
              !s.rows.contains(where:{$0.title.contains("已点击")}) else{throw Problem("接管后仍有动作。")}
        print("TAKEOVER PASS · 已撤销推理与后续动作")
    }
}
