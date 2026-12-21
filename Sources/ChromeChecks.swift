import AppKit

extension Delegate {
    func checkChrome(_ dir:URL,mode:String,goal:String)async {
        let proc=Process()
        let profile=FileManager.default.temporaryDirectory.appendingPathComponent("FlashDive-"+UUID().uuidString)
        var success=false
        do {
            guard let chrome=appURL("Google Chrome"),let exe=Bundle(url:chrome)?.executableURL else{throw Problem("缺少 Chrome。")}
            proc.executableURL=exe
            proc.arguments=["--user-data-dir="+profile.path,"--no-first-run","--no-default-browser-check","--disable-sync","about:blank"]
            proc.standardOutput=FileHandle.nullDevice;proc.standardError=FileHandle.nullDevice
            try proc.run()
            try await Task.sleep(for:.milliseconds(1650))
            guard let app=NSRunningApplication(processIdentifier:proc.processIdentifier),app.bundleIdentifier==ChromeGoal.bundle,
                  let prior=DesktopAX(app).window else{throw Problem("测试 Chrome 未启动。")}
            session.axMode=false;session.apps=[app];session.selected=app.processIdentifier;session.text=goal
            session.windowVision=mode=="--check-chrome-vision"
            try await Task.sleep(for:.milliseconds(150))
            _=try snapshot(dir.appendingPathComponent("start.png"))
            print("ROUTE",session.chromeRoute)
            guard session.chromeRoute,session.target==app else{throw Problem("未路由到 Chrome")}
            var stages=[String]()
            var missingEvidence=false
            if session.windowVision {
                session.chromeEvidence={data,stage in
                    stages.append(stage)
                    do {try data.write(to:dir.appendingPathComponent(stage+".jpg"))}catch{missingEvidence=true}
                }
            }
            session.startChrome()
            await session.operation?.value
            for row in session.rows.reversed(){print(row.detail,row.title)}
            print("STATUS",session.note)
            _=try snapshot(dir.appendingPathComponent("end.png"))
            guard let active=DesktopAX(app).window,!CFEqual(prior,active) else{throw Problem("没有独立的新窗口。")}
            try await Task.sleep(for:.milliseconds(500))
            if CGPreflightScreenCaptureAccess(),app.isActive {
                let feed=try await session.openFeed(app)
                defer{feed.stop()}
                let shot=try await session.next(feed)
                try NSBitmapImageRep(cgImage:shot.image).representation(using:.png,properties:[:])?.write(to:dir.appendingPathComponent("chrome.png"))
            }
            guard !session.alert,session.note.contains("已验证"),DesktopAX.children(prior).contains(where:{(DesktopAX.get($0,"AXURL") as? URL)?.absoluteString=="about:blank"}) else{throw Problem("未通过结果或原窗口核查。")}
            if mode=="--check-chrome-vision",ChromeGoal.split(goal).1 != nil {
                let order=stages.reduce(into:[String]()){if $0.last != $1 {$0.append($1)}}
                guard !missingEvidence,order==["locate","focus","readback","results"],
                      !session.rows.contains(where:{$0.title.contains("查询网址")}) else{throw Problem("缺少视觉操作证据。")}
            }
            print("CHROME PASS")
            success=true
        }catch{print("CHROME FAIL",error.localizedDescription)}
        if proc.isRunning {proc.terminate();proc.waitUntilExit()}
        try? FileManager.default.removeItem(at:profile)
        exit(success ? 0:1)
    }
}
