import AppKit

extension Delegate {
    func diveTest(_ mode:String,_ path:String)async {
        let demo=DemoWindow()
        let browser=Process()
        func cleanup(){
            demo.close()
            if browser.isRunning,let app=NSRunningApplication(processIdentifier:browser.processIdentifier),
               app.bundleIdentifier==ChromeGoal.bundle {_=app.terminate()}
        }
        do {
            let local=mode=="local"
            let key=local ? "" : (readLine() ?? "").clean
            guard local || !key.isEmpty && ["vision","virtual","deepseek","chrome"].contains(mode) else{throw Problem("缺少测试参数。")}
            if local {
                try await CodexBridge.check()
                print("BRIDGE MODELS PASS")
                let appName=try await DiveModel.local.extract("在 TextEdit 中输入 FlashDive",key:CodexBridge.readKey())
                guard appName=="TextEdit" else{throw Problem("本机模型未正确提取测试应用名。")}
                print("BRIDGE TEXT PASS")
            }
            let app:NSRunningApplication
            if mode=="chrome" {
                let root=URL(fileURLWithPath:path,isDirectory:true)
                let profile=root.appendingPathComponent(UUID().uuidString)
                guard let bundle=appURL("Google Chrome"),let exe=Bundle(url:bundle)?.executableURL else{throw Problem("缺少 Chrome。")}
                try FileManager.default.createDirectory(at:profile,withIntermediateDirectories:true)
                browser.executableURL=exe
                browser.arguments=["--user-data-dir="+profile.path,"--no-first-run","--no-default-browser-check","--disable-sync","--disable-extensions","--disable-background-networking","about:blank"]
                browser.standardOutput=FileHandle.nullDevice;browser.standardError=FileHandle.nullDevice
                try browser.run()
                try await Task.sleep(for:.seconds(2.5))
                guard browser.isRunning,let child=NSRunningApplication(processIdentifier:browser.processIdentifier),child.bundleIdentifier==ChromeGoal.bundle else{throw Problem("隔离浏览器未就绪。")}
                app=child
            }else{app=try await demo.open(mode:"--vision-direct")}
            session.axMode=true;session.appVision=true
            if local {session.diveModel = .local}
            else if mode=="deepseek" || mode=="chrome"{session.diveModel = .ark;session.key=key}else{session.diveModel = .astra;session.astraKey=key}
            session.pointer=mode=="virtual" ? .virtual:.system
            session.text=mode=="chrome" ? "在 Chrome 打开 baidu.com，搜索 DeepSeek，直到看见搜索结果。":"在关键词输入框输入「FlashDive」，按回车，等「确定」按钮出现后点击它。看到「预览完成」就停止。"
            session.apps=[app];session.selected=app.processIdentifier
            guard session.target==app else{throw Problem("未绑定隔离测试进程。")}
            if local {
                session.simpleHome=true
                session.runHomeCommand()
            }else{session.startDive()}
            await session.operation?.value
            for item in session.rows.reversed(){print(item.detail,item.title)}
            print("FINAL",session.note)
            guard !session.alert,session.note.hasPrefix("模型结束 · ") else{throw Problem("任务未完成。")}
            try await Task.sleep(for:.milliseconds(120))
            if mode=="chrome"{cleanup();print("CHROME MODEL END · 需独立核验结果");exit(0)}
            let received=try demo.received()
            print(received)
            guard received=="RETURN FlashDive\nACCEPT FlashDive\n" else{throw Problem("回执不匹配。")}
            cleanup()
            print("DIVE PASS",mode);exit(0)
        }catch{
            cleanup()
            print("DIVE FAIL",error.localizedDescription);exit(1)
        }
    }
}

extension SchedulerChecks {
    static func diveWindowPolicy()throws {
        let bad=Problem("窗口边界或候选列表判断回归失败。")
        let main=DiveSurface(pid:100,id:1,rect:CGRect(x:0,y:33,width:1512,height:949),layer:0)
        guard (try? WindowAction.point(20,18,in:main.rect))==nil,
              try WindowAction.point(250,18,in:main.rect).y>main.rect.minY+8 else{throw bad}
        let session=Session()
        func allowed(_ row:String,level:NSWindow.Level,name:String?)throws->Bool {
            var info:[String:Any]=[kCGWindowOwnerPID as String:pid_t(100),kCGWindowNumber as String:CGWindowID(2),
                kCGWindowLayer as String:Int(level.rawValue),kCGWindowBounds as String:["X":200,"Y":100,"Width":460,"Height":244] as [String:CGFloat]]
            info[kCGWindowName as String]=name
            guard let surface=DiveSurface(info) else{throw bad}
            let driver=DiveInput(app:.current,pointer:.virtual,session:session,surface:surface)
            do {try driver.preflight(DiveAction(row,goal:""),in:surface.rect);return true}
            catch is DivePointRejected {return false}
        }
        // (28,53) maps to the close button at (13pt,13pt) in a utility panel.
        guard try !allowed("click,28,53",level:.floating,name:"Tools"),
              try !allowed("click,28,53",level:.floating,name:""),
              try !allowed("drag,500,500,28,53",level:.floating,name:nil),
              try !allowed("click,28,53",level:.popUpMenu,name:nil),
              try !allowed("click,28,53",level:.popUpMenu,name:"Tools"),
              try !allowed("click,28,53",level:.popUpMenu,name:""),
              try allowed("click,500,40",level:.popUpMenu,name:""),
              try WindowAction.point(20,10,in:main.rect,borderless:true).y>main.rect.minY+4,
              try !allowed("click,28,10",level:.popUpMenu,name:"") else{throw bad}
        print("PANEL GUARD PASS · floating controls / unconfirmed menu / drag endpoint")

        let box=CGRect(x:99,y:58,width:1350,height:138)
        let renamed=DiveSurface(pid:main.pid,id:main.id,rect:main.rect,layer:main.layer,untitled:true)
        guard renamed==main,
              DiveSurface(pid:101,id:main.id,rect:main.rect,layer:0) != main,
              DiveSurface(pid:main.pid,id:2,rect:main.rect,layer:0) != main,
              DiveSurface(pid:main.pid,id:main.id,rect:main.rect.offsetBy(dx:1,dy:0),layer:0) != main,
              DiveSurface(pid:main.pid,id:main.id,rect:main.rect,layer:3) != main else{throw bad}
        let list=DiveSurface(pid:100,id:2,rect:box,layer:0,untitled:true)
        let titled=DiveSurface(pid:100,id:2,rect:box,layer:0)
        let dialog=DiveSurface(pid:100,id:3,rect:CGRect(x:350,y:300,width:460,height:192),layer:0,untitled:true)
        var suggestions=DiveSuggestions()
        for row in ["hotkey,cmd+l","hotkey,cmd+t","hotkey,cmd+f"] {
            let action=try DiveAction(row,goal:"")
            suggestions.arm(action,browser:false)
            guard suggestions.candidateFocus(list,over:main,newlyOpened:true,focus:.parent)==nil else{throw bad}
            suggestions.arm(action,browser:true)
            guard suggestions.candidateFocus(list,over:main,newlyOpened:false,focus:.parent)==nil,
                  suggestions.candidateFocus(dialog,over:main,newlyOpened:true,focus:.parent)==nil,
                  suggestions.candidateFocus(list,over:main,newlyOpened:true,focus:.parent) == .parent else{throw bad}
            suggestions.disarm()
            guard suggestions.candidateFocus(list,over:renamed,newlyOpened:false,focus:.unknown) == .unknown,
                  suggestions.candidateFocus(list,over:renamed,newlyOpened:false,focus:.parent) == .parent,
                  suggestions.candidateFocus(titled,over:renamed,newlyOpened:false,focus:.parent)==nil else{throw bad}
        }
        for row in ["type,abc","paste,abc"] {
            suggestions.arm(try DiveAction(row,goal:"abc"),browser:false)
            guard suggestions.candidateFocus(titled,over:main,newlyOpened:true,focus:.parent)==nil,
                  suggestions.candidateFocus(list,over:main,newlyOpened:true,focus:.unknown) == .unknown else{throw bad}
            suggestions.disarm()
            guard suggestions.candidateFocus(list,over:main,newlyOpened:false,focus:.child) == .child,
                  suggestions.candidateFocus(list,over:main,newlyOpened:false,focus:.parent)==nil else{throw bad}
            // A newly opened dialog that gains a title or resizes during AX timeout recovery still resolves.
            suggestions.arm(try DiveAction(row,goal:"abc"),browser:false)
            guard suggestions.candidateFocus(list,over:main,newlyOpened:true,focus:.unknown) == .unknown else{throw bad}
            suggestions.disarm()
            let grown=DiveSurface(pid:100,id:2,rect:main.rect,layer:0)
            guard suggestions.candidateFocus(titled,over:main,newlyOpened:false,focus:.unknown) == .unknown,
                  suggestions.candidateFocus(grown,over:main,newlyOpened:false,focus:.child) == .child,
                  suggestions.candidateFocus(titled,over:main,newlyOpened:false,focus:.child)==nil else{throw bad}
            suggestions.arm(try DiveAction(row,goal:"abc"),browser:false)
            guard suggestions.candidateFocus(list,over:main,newlyOpened:true,focus:.unknown) == .unknown else{throw bad}
            suggestions.disarm()
            guard suggestions.candidateFocus(titled,over:main,newlyOpened:false,focus:.parent)==nil,
                  suggestions.candidateFocus(dialog,over:main,newlyOpened:false,focus:.child)==nil else{throw bad}
        }
        for row in ["hotkey,cmd+s","click,250,18"] {
            suggestions.arm(try DiveAction(row,goal:""),browser:true)
            guard suggestions.candidateFocus(list,over:main,newlyOpened:true,focus:.parent)==nil else{throw bad}
        }
        let field=EditorFocus(surface:main,box:CGRect(x:330,y:36,width:150,height:32),empty:true)
        let popup=DiveSurface(pid:100,id:4,rect:CGRect(x:484,y:110,width:270,height:214),layer:0,untitled:true)
        let fieldClick=try DiveAction("click,405,50",goal:"")
        suggestions.arm(fieldClick,browser:false)
        guard suggestions.candidateFocus(popup,over:main,newlyOpened:true,focus:.parent,editor:field) == .parent,
              suggestions.editorPopup,
              suggestions.candidateFocus(popup,over:main,newlyOpened:false,focus:.parent,editor:field) == .parent,
              suggestions.candidateFocus(popup,over:main,newlyOpened:false,focus:.child,editor:field) == .child,
              !suggestions.editorPopup else{throw bad}
        suggestions.arm(fieldClick,browser:false)
        guard suggestions.candidateFocus(popup,over:main,newlyOpened:true,focus:.parent)==nil,
              suggestions.candidateFocus(dialog,over:main,newlyOpened:true,focus:.parent,editor:field)==nil,
              suggestions.candidateFocus(popup,over:main,newlyOpened:true,focus:.unknown,editor:field) == .unknown else{throw bad}
        suggestions.disarm()
        guard suggestions.candidateFocus(popup,over:main,newlyOpened:false,focus:.parent,editor:field) == .parent else{throw bad}
        suggestions=DiveSuggestions()
        suggestions.arm(try DiveAction("click,743,62",goal:""),browser:false)
        guard suggestions.candidateFocus(popup,over:main,newlyOpened:true,focus:.parent,editor:field)==nil else{throw bad}
        print("AUTOCOMPLETE PASS · editor clicks, browser shortcuts, text, focused and titled children")
    }
    static func diveProtocol()throws {
        let bad=Problem("通用动作协议回归失败")
        let goal="打开 Notes，在桌面新建 test.py，上海,FlashDive"
        let cases=["fill,320,210,上海,FlashDive","click,320,210","click,1,2,right","drag,10,20,200,300","move,410,38","scroll,410,38,-2","type,上海,FlashDive","press,enter","hotkey,cmd+n","paste,FlashDive","launch,Notes","spotlight","space_left","space_right","canvas,20,20,说明","confirm,检查","blocked","wait,300","screenshot","hangup","answer,说明","collect,1,3","zoom,120,150,370,390"]
        var kinds=Set<DiveVerb>()
        for line in cases {
            let action=try DiveAction(line,goal:goal)
            guard action.row==line else{throw bad}
            kinds.insert(action.verb)
        }
        let draft=try DiveAction("draft,Some original prose",goal:"Write a short reply")
        kinds.insert(draft.verb)
        let composed=try DiveAction("fill,450,350,Hello, world",goal:"Write a short reply")
        guard composed.point,composed.generated,composed.inputText=="Hello, world" else{throw bad}
        var fillRows=PlannerRows(goal:goal)
        guard try fillRows.feed("fill,20,30,上海,").isEmpty,
              case .line(let literal)=try fillRows.feed("FlashDive\n").first,
              !literal.generated,literal.inputText=="上海,FlashDive",
              (try? fillRows.feed("press,enter\n"))==nil,
              (try? DiveAction("fill,20,30,@handle",goal:"Write a short reply"))==nil,
              (try? DiveAction("fill,20,30,other",goal:"评论：原文"))==nil else{throw bad}
        guard kinds==Set(DiveVerb.allCases) else{throw bad}
        for invalid in ["fill,1,2,extra","fill,-1,3,上海","fill,0,1001,上海","fill,1,2,上海,enter","fill,1,2,","compose,1,2,hello","draft,Some original prose","retry","replan","ask,Which item?","ax,3","save,desktop,py,test.py","click,1001,3","drag,-1,1,3,5","move,20","hotkey,cmd+q","type,extra","paste,extra","press,cmd+s","scroll,1,2,0","ax,0","launch,","click,1,1,foo","screenshot,1","save,desktop,py,untitled.py","wait,99999","click,1,2\npress,enter"] {
            guard (try? DiveAction(invalid,goal:goal))==nil else{throw bad}
        }
        guard !InkRequest.mayActOnInk("What happens if I click this?"),
              !InkRequest.mayActOnInk("把这里转换成法语"),
              !InkRequest.mayActOnInk("如何打开这里的菜单"),
              InkRequest.mayActOnInk("点击箭头指向的控件") else{throw bad}
        var drawing=PlannerRows(goal:goal)
        guard try drawing.feed("ellipse,green,100,20,200").isEmpty,
              case .ink(.ring)=try drawing.feed(",80,-30\r\ncap").first,
              case .ink(.caption("a,b"))=try drawing.feed("tion,a,b\n").first,
              try drawing.feed("hangup",final:true).isEmpty else{throw bad}
        for invalid in ["pen,coral,1,2,3", "caption,","label,blue,5,1001,text","ring,blue,100,20,10,10,370",
                        "pen,coral,1,1,100,100\nclick,10,10","click,10,10\nclear","clear\nhangup\nclear",
                        String(repeating:"arrow,green,10,20,40,80\n",count:33)] {
            var parser=PlannerRows(goal:goal)
            guard (try? parser.feed(invalid,final:true))==nil else{throw bad}
        }
        guard case .caption("one,two")=try InkCommand.parse("caption,white,one,two"),
              case .label(.white,15,20,"a,b")=try InkCommand.parse("label,15,20,a,b"),
              case .label(.coral,15,20,"a")=try InkCommand.parse("label,15,20,red,a"),
              (try? InkCommand.parse("label,15,1001,red,a"))==nil else{throw bad}
        let lines=InkLines([Word(text:"Beta",box:CGRect(x:0.10,y:0.60,width:0.31,height:0.06)),
                            Word(text:"Alpha",box:CGRect(x:0.10,y:0.20,width:0.29,height:0.06))])
        let area=CGRect(x:-1024,y:-55,width:900,height:600)
        let shape=try InkCommand.parse("ellipse,coral,@2")
        let tag=try InkCommand.parse("label,blue,@2,Details")
        guard let shape,let tag,lines.words.first?.text=="Alpha" else{throw bad}
        let scene=try InkScene([shape,tag],lines:lines,rect:area,top:1000)
        let target=try lines.target(2,in:scene.window)
        guard case let .stroke(oval)=scene.parts[0],case let .label(_,_,pin,avoid)=scene.parts[1],
              oval.path.boundingBoxOfPath.contains(target),abs(target.midY-677)<0.01,
              let avoid,avoid.contains(target),abs(pin.y-target.midY)<0.1,
              (try? InkScene([shape,.tag(.amber,9,"x")],lines:lines,rect:area,top:1000))==nil,
              (try? InkCommand.parse("marker,green,@0"))==nil,
              (try? InkCommand.parse("sketch,🚀,blue,250,700,1800"))==nil,
              (try? InkCommand.parse("curve,amber,2,4,4,5"))==nil,
              case .curve=try InkCommand.parse("curve,coral,0,0,20,50,80,50,100,0") else{throw bad}
        let mixed=try InkScene([.label(.green,402,620,"Note"),shape],lines:lines,rect:area,top:1000)
        guard case let .label(_,_,attached,protected)=mixed.parts.first,
              let protected,protected.contains(target),attached.x==protected.maxX,abs(attached.y-target.midY)<0.1 else{throw bad}
        print("INK SCENE PASS · exact OCR anchors, secondary window, unknown target and size bounds")
        var joined=PlannerRows(goal:goal)
        guard try joined.feed("ellipse,coral,110,220,210,310,-60,ring,blue,350,180,45,80,35,pen,amber,230,410,310,200\n").count==3 else{throw bad}
        var late=PlannerRows(goal:goal)
        guard case .ink=try late.feed("marker,amber,120,240,450,240\n").first,
              (try? late.feed("press,enter\n"))==nil else{throw bad}
        print("CANVAS PASS · incremental rows, rotated shapes, split chunks, bounds and OS input isolation")
        var rows=DiveRows(goal:goal)
        guard try rows.feed("cli").isEmpty,try rows.feed("ck,1,2\r\nwait,10").map(\.row)==["click,1,2"],
              try rows.feed("4\nhang").map(\.row)==["wait,104"],try rows.feed("up",final:true).map(\.row)==["hangup"],
              (try? rows.feed("move,5,4\n"))==nil else{throw bad}
        let local=try DiveModel.local.request(policy:"test",input:"{}",jpeg:Data([1,2,3]),key:"fixture")
        guard local.url?.absoluteString=="http://127.0.0.1:8317/v1/chat/completions",
              local.value(forHTTPHeaderField:"Authorization")=="Bearer fixture",
              local.httpMethod=="POST",local.timeoutInterval==240,
              let json=try JSONSerialization.jsonObject(with:local.httpBody!) as? Ark.Object,
              json["model"] as? String=="codex-local",json["stream"] as? Bool==true,
              Set(json.keys)==Set(["model","messages","stream"]),
              let conversation=json["messages"] as? [Ark.Object],conversation.count==2,
              let content=conversation.last?["content"] as? [Ark.Object],
              let image=content.last?["image_url"] as? [String:String],
              image["url"]=="data:image/jpeg;base64,AQID",
              (try? DiveModel.local.request(policy:"test",input:"{}",jpeg:nil,key:""))==nil else{throw bad}
        var stream=Ark.PlanStream(expected:CodexBridge.model)
        try stream.consume(#"{"model":"codex-local","choices":[{"index":0,"delta":{"role":"assistant"}}]}"#)
        try stream.consume(#"{"model":"codex-local","choices":[{"index":0,"delta":{"content":"hangup"}}]}"#)
        guard (try? stream.finish())==nil else{throw bad}
        try stream.consume(#"{"model":"codex-local","choices":[{"index":0,"delta":{},"finish_reason":"stop"}]}"#)
        guard try stream.finish()=="hangup" else{throw bad}
        func rejects(_ body:()throws->String?)->Bool {
            do{_=try body();return false}catch{return true}
        }
        var incorrect=Ark.PlanStream(expected:CodexBridge.model)
        guard rejects({try incorrect.consume(#"{"model":"other","choices":[]}"#)}),
              rejects({try incorrect.consume(#"{"error":{"message":"test"}}"#)}) else{throw bad}
        print("BRIDGE PROTOCOL PASS · 本机端点、鉴权、截图、流式结束及错误")
        let request=try DiveModel.astra.request(policy:"test",input:"test",jpeg:nil,key:"fixture")
        guard request.timeoutInterval==120,request.url?.host=="portdan.com",
              let body=try JSONSerialization.jsonObject(with:request.httpBody!) as? Ark.Object,
              body["model"] as? String==DiveModel.astra.id,body["thinking"]==nil,body["reasoning_effort"] as? String=="low",
              !DiveAction.explicitSystemAction(.spotlight,goal:"不要打开 Spotlight") else{throw bad}
        let frame=try DiveModel.ark.request(policy:DiveAction.rules,input:"{}",jpeg:Data([1,2,3]),key:"fixture")
        guard let body=try JSONSerialization.jsonObject(with:frame.httpBody!) as? Ark.Object,
              (body["thinking"] as? [String:String])?["type"]=="disabled",body["max_tokens"] as? Int==256,
              let msgs=body["messages"] as? [Ark.Object],msgs.first?["content"] as? String==DiveAction.rules,
              ["documentPhase","dates 是","landmarks 是","confirm,"].allSatisfy({DiveAction.rules.contains($0)}),
              !DiveAction.rules.contains("recovery"),
              let parts=msgs.last?["content"] as? [Ark.Object],
              parts.count==2,parts.last?["type"] as? String=="image_url",
              !DiveAction.rules.contains("ax,"),!DiveAction.rules.contains("controls"),
              try DiveAction("type,zhihu.com",goal:"打开 Chrome 然后进入知乎").row=="type,zhihu.com",
              try DiveAction("type,https://www.zhihu.com",goal:"打开 Chrome 然后进入知乎").row=="type,https://www.zhihu.com",
              try DiveAction("type,GitHub",goal:"搜索 github").row=="type,GitHub",
              (try? DiveAction("type,zhihu.com,enter",goal:"打开 Chrome 然后进入知乎"))==nil,
              (try? DiveAction("type,http://127.0.0.1:8080",goal:"打开 Chrome 然后进入知乎"))==nil,
              (try? DiveAction("type,https://zhihu.com/login",goal:"打开 Chrome 然后进入知乎"))==nil,
              (try? DiveAction("type,https://example.com/setup.dmg",goal:"打开 Chrome 然后进入知乎"))==nil,
              (try? DiveAction("type,baidu.com,enter",goal:"打开 baidu.com"))==nil else{throw bad}
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        defer{try? FileManager.default.removeItem(at:root)}
        let task="帮我用vscode在桌面新建一个txt"
        guard let file=try VisualFile.requested(task,root:root),file.url.lastPathComponent=="未命名.txt",
              try !file.verified() else{throw bad}
        try Data().write(to:file.url,options:.withoutOverwriting)
        guard try file.verified(),try VisualFile.requested(task,root:root)?.url.lastPathComponent=="未命名 2.txt" else{throw bad}
        let goal2="帮我在vscode新建一个txtr文件，并保存在桌面"
        guard let txtr=try VisualFile.requested(goal2,root:root),txtr.url.lastPathComponent=="未命名.txtr",
              try VisualFile.requested("在桌面创建python文件",root:root)?.url.pathExtension=="py",
              try VisualFile.requested("帮我在vscode新建一个txt文件，并保存在桌面",root:root)?.url.pathExtension=="txt",
              try VisualFile.requested("不要在桌面新建一个txtr文件",root:root)==nil else{throw bad}
        var doc=DocumentProgress()
        let save=try DiveAction("hotkey,cmd+s",goal:goal2)
        let early=try DiveAction("type,txtr",goal:goal2)
        let name=txtr.url.lastPathComponent
        guard doc.correction(save,window:1,name:name) != nil else{throw bad}
        doc.dispatched(try DiveAction("hotkey,cmd+n",goal:goal2),window:1)
        doc.dispatched(try DiveAction("move,300,150",goal:goal2),window:1)
        guard doc.correction(early,window:1,name:name) != nil,doc.correction(save,window:1,name:name)==nil,
              doc.correction(save,window:2,name:name) != nil else{throw bad}
        doc.dispatched(save,window:1)
        guard doc.correction(try DiveAction("type,"+name,goal:name),window:2,name:name)==nil,
              doc.correction(early,window:2,name:name) != nil,
              try DiveAction("click,235,211",goal:goal2).isNearbyClick(DiveAction("click,238,211",goal:goal2)) else{throw bad}
        // Verify the same contract with a different editor, folder, extension,
        // body punctuation and dates. No external account or personal files.
        for (goal,ext,body) in [
            ("用vscode在桌面新建一个txt文件，内容是Hello world","txt","Hello world"),
            ("在文稿创建一个markdown文件，写入「你好，周四。Hello, test.py」","md","你好，周四。Hello, test.py"),
            ("用文本编辑在下载目录新建csv文件，正文：a,b,c","csv","a,b,c")] {
            guard let f=try VisualFile.requested(goal,root:root),f.url.pathExtension==ext,f.content==body else{throw bad}
            var progress=DocumentProgress()
            progress.content=body
            progress.dispatched(try DiveAction("hotkey,cmd+n",goal:goal),window:1)
            let write=try DiveAction("type,"+body,goal:goal)
            guard progress.correction(write,window:1,name:name)==nil,
                  progress.correction(save,window:1,name:name) != nil else{throw bad}
            progress.dispatched(write,window:1)
            guard progress.correction(write,window:1,name:name) != nil,
                  progress.correction(save,window:1,name:name)==nil else{throw bad}
            try Data(body.utf8).write(to:f.url,options:.withoutOverwriting)
            guard try f.verified() else{throw bad}
            try Data("incorrect contents".utf8).write(to:f.url)
            guard (try? f.verified())==nil else{throw bad}
        }
        let word=Word(text:"15:30",box:CGRect(x:0.1,y:0.3,width:0.2,height:0.1))
        guard try DiveAction.locate("15:30",in:[word])?.row=="click,200,350",
              try DiveAction.locate("15:30",in:[word,word])==nil,
              try DiveAction("click,@Tomorrow",goal:"").row=="click,@Tomorrow",
              try DiveAction("type,15:30",goal:"",values:["15:30"]).row=="type,15:30",
              (try? DiveAction("type,13:00",goal:"",values:["15:30"]))==nil else{throw bad}
        let tomorrow=TaskDate.resolve("明天下午三点在会议室开会")
        if let t=tomorrow.first {
            guard t.time=="15:00",TaskClock.snapshot()["tomorrow"]?.hasPrefix(t.day)==true else{throw bad}
        }
        let clock=TaskClock.snapshot(Date(timeIntervalSince1970:1735650000),zone:TimeZone(secondsFromGMT:28800)!)
        guard clock["tomorrow"]?.hasPrefix("2025-01-01")==true else{throw bad}
        print("FORM PASS · text content / exact bytes / temporal context / unique screenshot labels")
        print("DOCUMENT PASS · exact extension / move / premature typing / new window / nearby clicks")
        print("DIVE PROTOCOL PASS · \(kinds.count) 个视觉原语、拒绝控件编号、流分片和模型隔离")
    }
}

extension Delegate {
    private func fixtureRunner(_ app:NSRunningApplication,virtual:Bool=false)async throws->DiveLoop {
        session.axMode=true;session.appVision=true;session.text="测试 FlashDive"
        session.apps=[app];session.selected=app.processIdentifier;session.boundTarget=app;session.running=true
        session.pointer=virtual ? .virtual:.system
        try await session.activate(app,visual:true)
        session.watchOperator(token:session.gen)
        return try DiveLoop(session,app:app,token:session.gen)
    }
    private func replay(_ commands:[String],runner:DiveLoop,frame:DiveObservation,probeStaleFocus:Bool=false)async throws {
        let (events,channel)=AsyncThrowingStream<DivePacket,Error>.makeStream()
        for row in commands {channel.yield(.line(try DiveAction(row,goal:runner.goal)))}
        channel.finish()
        let steps=runner.steps
        _=try await runner.consume(events:events,frame)
        if probeStaleFocus {
            // Let the fixture change focus without observing a new surface.
            // The next replay must reject the deliberately stale frame itself.
            try await Task.sleep(for:.milliseconds(225))
        }else if steps != runner.steps,let receipt=runner.receipt {try await runner.windows.settle(after:receipt)}
    }
    private func checkDropWindow()async throws {
        let demo=DemoWindow()
        defer{demo.close()}
        let app=try await demo.open(mode:"--ax-drag")
        let runner=try await fixtureRunner(app)
        defer{
            if !session.running {print("Fixture interrupted",session.note)}
            runner.windows.stop();session.cancel()
        }
        let source=try await runner.windows.observe()
        try await replay(["drag,832,490,862,550","click,493,715"],runner:runner,frame:source)
        guard runner.steps==1 else{throw Problem("Incorrect drag dispatch count.")}
        // The panel can still be animating when its stream starts. Exercise
        // normal stale-frame recovery once, without replaying the drag.
        let panel:DiveObservation
        do {panel=try await runner.windows.observe()}
        catch VisualMiss.changed {
            try await runner.recover(.changed)
            panel=try await runner.windows.observe()
        }
        guard panel.surface.id != source.surface.id,panel.surface.layer==0,runner.windows.isChild else{
            throw Problem("Missing drop window or hijacked by drag preview.")
        }
        do {
            try runner.windows.validate(source)
            throw Problem("Stale drag frame accepted.")
        }catch VisualMiss.changed {}
        try await replay(["click,493,715"],runner:runner,frame:panel)
        try await Task.sleep(for:.milliseconds(500))
        let settled=try await runner.windows.observe()
        guard settled.surface==panel.surface else{throw Problem("Lost drop window after preview faded.")}
        let receipts=try demo.received().split(separator:"\n")
        guard receipts.count==2,receipts.first=="DROP",receipts.last?.hasPrefix("HIT 附录 ")==true else{throw Problem("Unexpected drop receipts.")}
        print("DROP WINDOW PASS · one drag, fresh panel, lingering preview ignored, stale frame rejected")
    }
    private func checkPanels()async throws {
        let demo=DemoWindow()
        defer{demo.close()}
        let app=try await demo.open(mode:"--panels")
        let runner=try await fixtureRunner(app)
        defer{runner.windows.stop();session.cancel()}
        let main=try await runner.windows.observe()
        try await replay(["hotkey,cmd+f"],runner:runner,frame:main)
        let find=try await runner.windows.observe()
        guard find.surface.id != main.surface.id,find.surface.layer==0,runner.windows.isChild else{
            throw Problem("Find window suppressed as autocomplete.")
        }
        try await replay(["click,500,500"],runner:runner,frame:find)
        let panel=try await runner.windows.observe()
        guard panel.surface.layer==Int(NSWindow.Level.floating.rawValue) else{throw Problem("Missing floating panel.")}
        try await replay(["click,28,53"],runner:runner,frame:panel)
        guard runner.steps==2,runner.reason.contains("窗口控制按钮") else{throw Problem("Panel close button accepted.")}
        do {
            try await replay(["drag,250,300,750,300"],runner:runner,frame:panel)
            throw Problem("Obstructed drag accepted.")
        }catch VisualMiss.covered {try await runner.recover(.covered)}
        let fresh=try await runner.windows.observe()
        guard fresh.surface==panel.surface else{throw Problem("Lost panel after rejected input.")}
        try await replay(["drag,250,750,750,750"],runner:runner,frame:fresh)
        let afterDrop=try await runner.windows.observe()
        guard afterDrop.surface==panel.surface else{throw Problem("Lingering drag preview hijacked panel.")}
        guard runner.steps==3,try demo.received()=="DOWN\nDROP\n" else{throw Problem("Unexpected panel drag events.")}
        print("PANEL INPUT PASS · Find child / protected close / blocked path / lingering preview")
    }
    private func checkMenus()async throws {
        let demo=DemoWindow()
        defer{demo.close()}
        let app=try await demo.open(mode:"--menus")
        let runner=try await fixtureRunner(app)
        defer{runner.windows.stop();session.cancel()}
        let main=try await runner.windows.observe()
        try await replay(["hotkey,cmd+f"],runner:runner,frame:main)
        let panel=try await runner.windows.observe()
        guard panel.surface.layer==Int(NSWindow.Level.popUpMenu.rawValue),panel.surface.untitled else{
            throw Problem("Missing untitled menu-level utility panel.")
        }
        try await replay(["click,28,53"],runner:runner,frame:panel)
        guard runner.steps==1,runner.reason.contains("窗口控制按钮") else{throw Problem("Untitled panel close button accepted.")}
        try await replay(["click,500,500"],runner:runner,frame:panel)
        let menu=try await runner.windows.observe()
        guard menu.surface.id != panel.surface.id,menu.surface.layer>=panel.surface.layer else{throw Problem("Missing menu.")}
        // The same 13pt offset that hits the close button above hits a real menu item here.
        let x=Int((13000/menu.rect.width).rounded()),y=Int((13000/menu.rect.height).rounded())
        try await replay(["click,\(x),\(y)"],runner:runner,frame:menu)
        // NSMenu sends its action after the dismissal animation. Reading the
        // receipts terminates the fixture, so wait for the action to hide its panel.
        for _ in 0..<20 {
            if !DiveSurface.visible(app,panels:true).contains(panel.surface) {break}
            try await Task.sleep(for:.milliseconds(50))
        }
        guard runner.steps==3,try demo.received()=="MENU 1\n" else{throw Problem("First menu item not selected.")}
        print("MENU INPUT PASS · untitled close blocked / first menu item selected")
    }
    private func checkFocus()async throws {
        let demo=DemoWindow()
        defer{demo.close()}
        let app=try await demo.open(mode:"--focus")
        let runner=try await fixtureRunner(app)
        defer{runner.windows.stop();session.cancel()}
        let main=try await runner.windows.observe()
        try await replay(["type,F"],runner:runner,frame:main)
        let renamed=try await runner.windows.observe()
        let visible=DiveSurface.visible(app)
        guard !main.surface.untitled,visible.first?.id != main.surface.id,
              visible.contains(where:{$0==main.surface && $0.untitled}),
              renamed.surface==main.surface,runner.windows.revision==0 else{throw Problem("Title change lost the main window.")}
        try await replay(["type,l"],runner:runner,frame:renamed,probeStaleFocus:true)
        do {
            try await replay(["type,ash"],runner:runner,frame:renamed)
            throw Problem("Dispatched input without confirmed keyboard focus.")
        }catch VisualMiss.focus {try await runner.recover(.focus)}
        let dialog:DiveObservation
        while true {
            do {dialog=try await runner.windows.observe();break}
            catch VisualMiss.focus {try await runner.recover(.focus)}
        }
        guard runner.steps==2,dialog.surface.id != main.surface.id,!dialog.surface.untitled,runner.windows.isChild else{
            throw Problem("Focused child not observed after AX timeout and title update.")
        }
        try await replay(["type,d"],runner:runner,frame:dialog)
        guard try demo.received()=="DIALOG\nCHILD d\n" else{throw Problem("Unexpected keyboard input in dialog.")}
        print("FOCUS INPUT PASS · title change / AX timeout + rename / fresh child before typing")
    }
    private func checkTwins(backKey:Bool=false)async throws {
        let demo=DemoWindow()
        defer{demo.close()}
        let app=try await demo.open(mode:backKey ? "--twins-back-key":"--twins")
        let runner=try await fixtureRunner(app)
        defer{runner.windows.stop();session.cancel()}
        let main=try await runner.windows.observe()
        try await replay(["type,F"],runner:runner,frame:main)
        let stillMain=try await runner.windows.observe()
        let stacked=DiveSurface.visible(app)
        guard stacked.first?.id != main.surface.id,
              stacked.filter({$0.matches(main.rect)}).count==2,
              stillMain.surface==main.surface,runner.windows.revision==0 else{
            throw Problem("Stacked identical-rect front window failed focus verification.")
        }
        try await replay(["type,l"],runner:runner,frame:stillMain,probeStaleFocus:true)
        let afterSwitch=DiveSurface.visible(app)
        guard afterSwitch.first?.id != main.surface.id,
              (afterSwitch.dropFirst().first?.id == main.surface.id) == backKey else{
            throw Problem("Unexpected twin window z-order before blocked input.")
        }
        do {
            try await replay(["type,ash"],runner:runner,frame:stillMain)
            throw Problem("Dispatched keyboard input to wrong identical-rect window.")
        }catch VisualMiss.focus {try await runner.recover(.focus)}
        let received=try demo.received()
        guard runner.steps==2,received=="FRONT_OK\nFRONT_TYPED Fl\n" else{
            throw Problem("Unexpected twin-window receipts: "+received)
        }
        print("TWIN WINDOW PASS ·",backKey ? "front-occluding back-key blocked":"front-key allowed / occluded-twin blocked")
    }
    private func checkZoomResume()async throws {
        let demo=DemoWindow()
        let prior=session.simpleHome,level=session.window?.level,originalFrame=session.window?.frame
        defer {
            demo.close();session.cancel();session.resetConversation();session.simpleHome=prior
            if let level {session.window?.level=level}
            if let originalFrame {session.window?.setFrame(originalFrame,display:true)}
        }
        // Mirror the real compact host. cancel() floats the window, and the
        // full-size diagnostics host would cover the fixture on small displays.
        session.simpleHome=true
        session.window?.setContentSize(homeSize)
        let app=try await demo.open(mode:"--vision-direct")
        let runner=try await fixtureRunner(app)
        defer {runner.windows.stop()}
        let state=try await runner.windows.observe()
        let queue=ZoomQueue()
        guard queue.enqueue(try DiveAction("zoom,100,200,500,600",goal:""),state:state),
              let lens=try await queue.take(state) else{throw Problem("Missing zoom fixture.")}
        let (events,sink)=AsyncThrowingStream<DivePacket,Error>.makeStream()
        sink.yield(.line(try DiveAction("click,450,518",goal:"")))
        sink.finish()
        _=try await runner.consume(events:events,state,lens:lens)
        guard let click=runner.receipt,let point=click.endpoint,
              abs(point.x-280)<3,abs(point.y-407)<3 else{throw Problem("Wrong zoom mapping.")}
        try await runner.windows.settle(after:click)
        let focused=try await runner.windows.observe()
        try await replay(["type,FlashDive"],runner:runner,frame:focused)
        guard let saved=session.checkpoint,saved.steps==2,saved.lastLiteral=="FlashDive" else{
            throw Problem("No checkpoint after typing.")
        }
        runner.windows.stop()
        session.cancel()
        let next=try await fixtureRunner(app)
        defer {next.windows.stop()}
        try next.restore(saved)
        let restored=try await next.windows.observe()
        try await replay(["type,FlashDive"],runner:next,frame:restored)
        guard next.steps==0 else{throw Problem("Replayed a completed input.")}
        try await replay(["press,enter"],runner:next,frame:try await next.windows.observe())
        try await replay(["click,760,407"],runner:next,frame:try await next.windows.observe())
        guard try demo.received()=="RETURN FlashDive\nACCEPT FlashDive\n" else{throw Problem("Resume receipts mismatch.")}
        print("ZOOM RESUME PASS · mapped input, interrupted, restored, rejected duplicate and finished")
    }
    func diveLocal()async {
        let demo=DemoWindow()
        do {
            try await checkZoomResume()
            try await checkDropWindow()
            try await checkPanels()
            try await checkMenus()
            try await checkFocus()
            try await checkTwins()
            try await checkTwins(backKey:true)
            let app=try await demo.open(mode:"--ax-window")
            let runner=try await fixtureRunner(app)
            defer{runner.windows.stop();demo.close()}
            let first=try await runner.windows.observe()
            runner.reference=AreaReference(surface:first.surface,region:CGRect(x:20,y:30,width:240,height:150),name:"Fixture",created:timeNow())
            let area=try runner.payload(first)
            guard area.contains("selectedArea") else{throw Problem("Missing selection.")}
            try await replay(["answer,Fixture text","click,193,715"],runner:runner,frame:first)
            guard runner.answer=="Fixture text",runner.steps==0 else{throw Problem("Unexpected answer action.")}
            runner.reference=nil
            do {
                try await replay(["answer,Outside selection"],runner:runner,frame:first)
                throw Problem("Unscoped answer accepted.")
            } catch let issue as Problem {
                guard issue.localizedDescription.contains("current selection") else{throw issue}
            }
            print("AREA PASS · selected answer, no trailing click, unscoped answer rejected")
            let json=try runner.payload(first)
            guard !json.contains("recovery"),!json.contains("controls"),!json.contains("focus"),!json.contains("title"),
                  !first.image.isEmpty else{throw Problem("多余的窗口信息。")}
            do {
                try await replay(["confirm,找不到下一步按钮","click,493,715"],runner:runner,frame:first)
                throw Problem("Confirmation must stop immediately.")
            }catch let review as DiveReview {
                guard review.message=="找不到下一步按钮",runner.steps==0 else{throw Problem("Incorrect handoff.")}
            }
            print("HANDOFF PASS · confirm stops before any trailing action")
            try await replay(["click,193,715","click,493,715"],runner:runner,frame:first)
            guard runner.steps==1 else{throw Problem("执行了过期余行。")}
            do {
                try await replay(["click,193,715"],runner:runner,frame:first)
                throw Problem("旧帧仍可执行。")
            }catch let stale as VisualMiss{try await runner.recover(stale)}
            let second=try await runner.windows.observe()
            guard first.surface.id != second.surface.id else{throw Problem("未跟随新窗口。")}
            try await replay(["click,493,715"],runner:runner,frame:second)
            session.cancel()
            // Continue on the same isolated demo process without a provider or live account.
            session.simpleHome=true
            session.selected=0
            session.boundTarget=app
            session.rememberTurn("finished")
            session.boundTarget=nil
            // No network or personal accounts. A false app switch would need
            // model extraction, which cannot run with an empty fixture key.
            session.catalog=[AppTarget(url:URL(fileURLWithPath:"/Applications/Mail.app"),id:"com.apple.mail",name:"Mail")]
            session.key=""
            session.text="打开gmail"
            session.running=true
            guard session.automatic==nil,try await session.prepareTarget(session.text,token:session.gen,planner:.ark)==app else{
                throw Problem("Embedded app name broke follow-up.")
            }
            session.boundTarget=nil
            print("FOLLOW-UP TARGET PASS · Gmail stayed in the previous app")
            session.text="再点击第一个结果"
            session.running=true
            guard session.automatic==nil,
                  try await session.prepareTarget(session.text,token:session.gen,planner:session.diveModel)==app else{
                throw Problem("Follow-up target missing.")
            }
            let follow=try DiveLoop(session,app:app,token:session.gen)
            defer{follow.windows.stop()}
            let fresh=try await follow.windows.observe()
            let payload=try follow.payload(fresh)
            guard payload.contains("previousTurns"),payload.contains("测试 FlashDive"),!payload.contains("click,"),
                  session.contextFor(NSRunningApplication.current).isEmpty else{throw Problem("Turn isolation failed.")}
            for attempt in 1...3 {
                let observation=try await follow.windows.observe()
                do {
                    try await replay(["click,@MissingFixtureLabel"],runner:follow,frame:observation)
                    guard attempt<3 else{throw Problem("Unexpected third replan.")}
                }catch let issue as Problem where attempt==3 && issue.localizedDescription.hasPrefix("重新规划未解决问题") {}
            }
            guard follow.steps==0 else{throw Problem("Unresolved label caused input.")}
            print("REPLAN PASS · two corrections, no input for missing labels")
            session.cancel()
            do {
                try await replay(["click,193,715"],runner:follow,frame:fresh)
                throw Problem("Cancelled task dispatched a click.")
            }catch is CancellationError {}
            guard session.contextFor(app).last?["outcome"]=="interrupted" else{throw Problem("Lost interruption.")}
            session.resetConversation()
            guard session.followUpApp==nil,session.contextFor(app).isEmpty else{throw Problem("Conversation reset failed.")}
            let raw=try demo.received()
            guard raw.contains("HIT 目录"),raw.contains("HIT 附录"),raw.split(separator:"\n").count==2 else{throw Problem("窗口回执错误。")}
            print("FOLLOW-UP PASS · same process / new frame / history isolation / interruption / reset")
            runner.windows.stop();demo.close()
            print("DIVE WINDOW PASS · 纯截图 / 旧帧与余行撤销 / 跟随窗口 / 两次命中");exit(0)
        }catch{demo.close();print("DIVE WINDOW FAIL",error.localizedDescription);exit(1)}
    }
    func divePointer()async {
        let demo=DemoWindow(),virtual=CommandLine.arguments.contains("--dive-pointer")
        do {
            let app=try await demo.open(mode:"--vision-direct")
            let runner=try await fixtureRunner(app,virtual:virtual)
            defer{runner.windows.stop();demo.close()}
            let before=NSEvent.mouseLocation
            for row in ["canvas,280,407,测试","move,280,407","click,280,407","type,FlashDive","press,enter","click,760,407"] {
                let state=try await runner.windows.observe()
                try await replay([row],runner:runner,frame:state)
            }
            let raw=try demo.received()
            print(raw)
            print("cursor stationary",before==NSEvent.mouseLocation)
            guard raw=="RETURN FlashDive\nACCEPT FlashDive\n",!virtual || before==NSEvent.mouseLocation else{throw Problem("输入或确认回执不符。")}
            session.cancel()
            runner.windows.stop();demo.close()
            print("DIVE POINTER PASS",virtual ? "virtual":"system","· 纯坐标 / 输入 / 回车 / 动态按钮");exit(0)
        }catch{demo.close();print("DIVE POINTER FAIL",error.localizedDescription);exit(1)}
    }
}
