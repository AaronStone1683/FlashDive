import AppKit

extension Delegate {
    /// Opt-in live regression. No model/API, no Enter in a web form, no clicks,
    /// no reading/logging prior field contents. Uses only the already-open public
    /// Edge page and leaves browser chrome closed, without changing that page.
    func checkResearchBrowser()async {
        var runner:DiveLoop?
        do {
            guard let app=NSRunningApplication.runningApplications(withBundleIdentifier:"com.microsoft.edgemac").first,
                  !app.isTerminated else{throw Problem("请先打开 Edge 的公开网页。")}
            UserDefaults.standard.setVolatileDomain(["diveTaskMode":"answer","diveSteps":40,"diveFrames":80,"diveSeconds":90],forName:UserDefaults.argumentDomain)
            session.axMode=true;session.appVision=true;session.apps=[app];session.selected=app.processIdentifier
            session.text="在当前 Edge 浏览器查找公开网页内容，测试搜索与页内查找的纠错，不发送任何消息。"
            session.running=true
            // LaunchServices may still finish activating this test instance.
            // Let that settle before requesting the target, just as a real Run
            // button press occurs after the application has opened.
            try await Task.sleep(for:.milliseconds(900))
            try await session.activate(app,visual:true)
            session.watchOperator(token:session.gen)
            let loop=try DiveLoop(session,app:app,token:session.gen);runner=loop
            func observe()async throws->DiveObservation {
                for attempt in 1...6 {
                    do {return try await loop.windows.observe()}
                    catch let miss as VisualMiss {
                        try await loop.recover(miss)
                        if attempt==6 {throw miss}
                    }
                }
                throw Problem("未取得稳定的测试画面。")
            }
            let initial=try await observe()
            guard let page=DiveMemory.currentPage(app,initial),URL(string:page)?.host=="x.com" else{
                throw Problem("此检查仅用于已打开的 X 公开页面。")
            }
            func proposal(_ row:String,dispatch:Bool=true)async throws {
                print("CHECK",row);fflush(stdout)
                for attempt in 1...6 {
                    let state=try await observe()
                    loop.revision+=1
                    let before=loop.steps
                    let raw=String(decoding:try JSONSerialization.data(withJSONObject:["action":row]),as:UTF8.self)
                    let (events,channel)=AsyncThrowingStream<DivePacket,Error>.makeStream()
                    channel.yield(.turn(try DiveTurn(raw,goal:loop.goal)));channel.finish()
                    do {
                        _=try await loop.consume(events:events,state)
                        guard loop.steps==before+(dispatch ? 1:0) else{
                            throw Problem("浏览器纠错测试未满足派发断言："+row+" · "+loop.reason)
                        }
                        try await Task.sleep(for:.milliseconds(400))
                        return
                    }catch let miss as VisualMiss {
                        try await loop.recover(miss)
                        if attempt==6 {throw miss}
                    }
                }
            }
            try await proposal("hotkey,cmd+f")
            try await proposal("hotkey,cmd+a")
            try await proposal("type,Anthropic")
            for query in ["C++ site:arxiv.org","预训练研究","Anthropic"] {
                try await proposal("hotkey,cmd+a")
                try await proposal("type,"+query)
            }
            print("FIND EDIT PASS · three replacements, Unicode and punctuation, no provider call");fflush(stdout)
            try await proposal("press,enter")
            try await proposal("press,enter")
            try await proposal("press,esc")
            try await proposal("press,enter",dispatch:false)
            print("FIND RECEIPT PASS · repeated next-match / Esc revokes old Enter");fflush(stdout)
            try await proposal("hotkey,cmd+l")
            try await proposal("type,?Anthropic pretraining")
            try await proposal("press,esc")
            try await proposal("press,enter",dispatch:false)
            let final=try await observe()
            guard DiveMemory.currentPage(app,final)==page else{throw Problem("检查不应导航离开初始页面。")}
            loop.windows.stop();session.cancel()
            print("BROWSER RECOVERY PASS · find / repair / cancel / no stale submit / original page unchanged");exit(0)
        }catch{
            runner?.windows.stop();session.cancel()
            print("BROWSER RECOVERY FAIL",error.localizedDescription);exit(1)
        }
    }
}
