import AppKit

extension Delegate {
    /// Isolated Chrome profile for either the offline swatch test or a live search.
    func checkScroll(_ dir:URL,search:Bool)async {
        let proc=Process()
        let root=FileManager.default.temporaryDirectory.appendingPathComponent("FlashDive-"+UUID().uuidString)
        var passed=false
        do {
            guard let url=appURL("Google Chrome"),let binary=Bundle(url:url)?.executableURL else{throw Problem("未找到 Chrome。")}
            try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
            let file=root.appendingPathComponent("swatches.html")
            let document="""
            <!doctype html><meta charset="utf-8"><title>色卡</title>
            <style>body{margin:0;text-align:center;font:28px system-ui;background:#faf9ff;color:#3d3560}
            header{height:102vh;box-sizing:border-box;padding-top:32vh}main{height:68vh}button{border:0;padding:26px 42px;font:30px system-ui;border-radius:12px;margin:8px;background:#bfe7f4}button+button{background:#d3c4fa}</style>
            <header><h1>收藏色卡</h1>向下滚动，选择一个颜色 ↓</header>
            <main><button>天蓝色</button><button onclick="document.title='已选紫罗兰';this.parentElement.innerHTML='<h2>已选紫罗兰</h2>'">紫罗兰</button></main>
            """
            try document.write(to:file,atomically:true,encoding:.utf8)
            proc.executableURL=binary
            proc.arguments=["--user-data-dir="+root.appendingPathComponent("profile").path,"--no-first-run","--no-default-browser-check","--disable-sync",search ? "about:blank":"--app="+file.absoluteString]
            proc.standardOutput=FileHandle.nullDevice;proc.standardError=FileHandle.nullDevice
            try proc.run()
            try await Task.sleep(for:.seconds(2))
            guard let app=NSRunningApplication(processIdentifier:proc.processIdentifier),let window=DesktopAX(app).window else{throw Problem("未创建测试窗口。")}
            session.axMode=true;session.appVision=true;session.apps=[app];session.selected=app.processIdentifier
            session.text=search ? "打开baidu.com 搜索deepseek，并确认已出现结果页":"向下滚动找到「紫罗兰」，点击它，看到「已选紫罗兰」就停止。"
            guard !session.chromeRoute else{throw Problem("误入 Chrome 搜索。")}
            _=try snapshot(dir.appendingPathComponent("start.png"))
            session.startAppVision {jpeg,i in try? jpeg.write(to:dir.appendingPathComponent("frame-\(i).jpg"))}
            await session.operation?.value
            for row in session.rows.reversed(){print(row.detail,row.title)}
            print("STATUS",session.note)
            guard !session.alert,session.note.contains("模型判断目标已完成"),let active=DesktopAX(app).window,CFEqual(active,window) else{throw Problem("窗口变化或任务未完成。")}
            if search {
                let titles=session.rows.map{$0.title}
                guard ["已核对地址栏","视觉回读一致","网页已核实","模型根据新画面"].allSatisfy({label in titles.contains(where:{$0.hasPrefix(label)})}),
                      DesktopAX.string(window,"AXTitle").lowercased().contains("deepseek") else{throw Problem("缺少必要的回读或后续规划。")}
            } else {
                guard session.rows.contains(where:{$0.title.hasPrefix("scroll,")}),
                      DesktopAX.string(window,"AXTitle").contains("已选紫罗兰") else{throw Problem("测试页标题或动作记录不符。")}
            }
            passed=true
        }catch{print("VISION FAIL",error.localizedDescription)}
        if proc.isRunning {proc.terminate();proc.waitUntilExit()}
        try? FileManager.default.removeItem(at:root)
        if passed {print(search ? "VISION PASS search":"VISION PASS scroll")}
        exit(passed ? 0:1)
    }
    func checkVisionApp(_ dir:URL,variant:String)async {
        if variant=="scroll" || variant=="search" {await checkScroll(dir,search:variant=="search");return}
        let demo=DemoWindow()
        do {
            let goal:String,mode:String
            switch variant {
            case "mixed":
                goal="先点击「本机按钮」，再依次点击「高山」「白云」，看到「星空」就停止。"
                mode="--vision-mixed"
            case "direct":
                goal="在关键词输入框输入「FlashDive」，按回车，等「确定」按钮出现后点击它。看到「预览完成」就停止。"
                mode="--vision-direct"
            case "input":
                goal="在「关键词」输入框中输入「FlashDive」，然后点击「预览」，看到预览内容后结束。"
                mode="--vision-input"
            default:throw Problem("测试场景无效。")
            }
            let app=try await demo.open(mode:mode)
            w.makeKeyAndOrderFront(nil);NSApp.activate(ignoringOtherApps:true)
            session.axMode=true;session.appVision=true;session.apps=[app];session.selected=app.processIdentifier
            session.text=goal
            try await Task.sleep(for:.milliseconds(300))
            _=try snapshot(dir.appendingPathComponent("start.png"))
            var images=0
            session.startAppVision { jpeg,i in
                do {try jpeg.write(to:dir.appendingPathComponent("frame-\(i).jpg"));images+=1} catch {self.session.cancel()}
            }
            await session.operation?.value
            for row in session.rows.reversed(){print(row.detail,row.title)}
            print("STATUS",session.note)
            _=try snapshot(dir.appendingPathComponent("end.png"))
            let raw=try demo.received()
            print(raw)
            guard !session.alert,session.note.contains("模型判断目标已完成"),images>=3 else{throw Problem("未完成目标。")}
            if variant=="mixed" {
                guard raw.hasPrefix("NATIVE HIT\nCLICK 1 "),raw.contains("\nCLICK 2 "),raw.split(separator:"\n").count==3,images>=4 else{throw Problem("窗口点击回执未通过。")}
            } else if variant=="direct" {
                guard raw=="RETURN FlashDive\nACCEPT FlashDive\n",session.rows.contains(where:{$0.title=="按回车"}) else{throw Problem("回车或按钮回执不符。")}
            } else {
                guard raw=="PREVIEW FlashDive\n" else{throw Problem("文本或按钮回执不符。")}
            }
            print("VISION PASS",variant);exit(0)
        }catch{demo.close();print("VISION FAIL",error.localizedDescription);exit(1)}
    }
}
