import AppKit

extension Runner {
    @MainActor static func checkNavigation()async throws {
        let examples:[(String,Int?)]=[
            ("向下滚动",-270),("往下滚一点",-90),("帮我向上滑",270),("往上翻一页",560),
            ("向下翻一页",-560),("往下滑动一下",-270),("上滑",270),("Scroll down",-270),
            ("please scroll up a bit.",90),("Scroll down one page",-560),
            ("返回上一页",nil),("go back one page",nil)
        ]
        let stops=["暂停一下","先停","等一下","停一下","请暂停","暂停任务","停止执行","算了","cancel","stop please","please stop","pause"]
        let nonLocal=[
            "输入往下滚","把“向下滚动”写进去","向上滚一点？","如果往上滚一点会怎样","他说向下滑",
            "向下滚到第三节","帮我向上滑，然后打开第一个","往上翻一页，别动","回到上一页的文章","往下滑动到一半",
            "Don't scroll down","Scroll down?","Scroll down 50 times","Please type scroll up",
            "Can you scroll down","Scroll down then send it","scroll down until the end",
            "scroll up or down","go back one page unless","返回上一页，不对，向下滑"
        ]
        for text in nonLocal {
            var turn=VoiceTurn()
            _=turn.hear(text,now:1,final:true)
            let piece=turn.next(now:1,quiet:0,allowProbe:true,streaming:true)
            guard VoiceNavigation.parse(text)==nil,piece.flatMap({turn.directNavigation($0)})==nil else{
                throw Problem("Ambiguous phrase escaped into local navigation · "+text)
            }
        }
        for stop in stops {
            var turn=VoiceTurn()
            guard turn.hear(stop,now:0) == .stop else{throw Problem("Missed pause · "+stop)}
        }
        for phrase in ["输入暂停","输入，取消任务","type stop","粘贴请暂停","请键入不对，打开设置"] {
            var turn=VoiceTurn()
            _=turn.hear(String(phrase.prefix(phrase.hasPrefix("type") ? 4:2)),now:0)
            let result=turn.hear(phrase,now:1,final:true)
            guard result != .stop,result != .corrected,turn.pending==phrase else{throw Problem("Truncated dictation · "+phrase)}
        }
        for text in ["等图片加载完成，然后打开第一项","等下载结束时，打开文件","盯着进度，结束时提醒我",
                     "留意进度，等完成后提醒我","Wait until complete, then open it","Notify me when ready, then open the result"] {
            var turn=VoiceTurn()
            _=turn.hear(text,now:1)
            guard turn.next(now:1.5,quiet:0.5,allowProbe:true,streaming:true)==nil else{throw Problem("Early watch preview")}
            _=turn.hear(text,now:1.6,final:true)
            guard turn.next(now:1.6,quiet:0,allowProbe:true,streaming:true)?.text==text else{throw Problem("Condition removed")}
        }
        var turn=VoiceTurn()
        _=turn.hear("查看圆形",now:1)
        guard let first=turn.next(now:1.4,quiet:0.4,allowProbe:true,streaming:true),
              turn.hear("查看圆形，不对，查看方形",now:2,final:true) == .corrected,
              !turn.contains(first),turn.pending=="查看方形" else{throw Problem("Stale pre-correction request")}
        var resumed=VoiceTurn()
        _=resumed.hear("继续",now:1)
        guard resumed.next(now:1.8,quiet:0.8,allowProbe:true,streaming:true)==nil else{throw Problem("Early resume")}
        _=resumed.hear("继续",now:2,final:true)
        guard resumed.next(now:2,quiet:0,allowProbe:true,streaming:true)?.text=="继续" else{throw Problem("Missed resume")}

        let hints=VoiceRecognition.prioritized((0..<90).map{"Tool\($0)"},active:["Local","LOCAL","token","Document"],custom:"Custom")
        guard hints.count==64,hints.prefix(3)==["Custom","Local","Document"],!hints.contains("token") else{throw Problem("Hint policy")}

        // Exercise the actual LiveSpeech callback on a synthetic foreground
        // surface. All input and network boundaries are stubbed.
        let s=Session(),v=s.liveSpeech
        s.simpleHome=true
        func pin(_ id:CGWindowID=21,_ gen:Int=0,browser:Bool=true)->VoiceNavigationPin {
            let surface=DiveSurface(pid:20,id:id,rect:CGRect(x:0,y:0,width:1000,height:800),layer:0)
            return VoiceNavigationPin(generation:gen,selected:0,surface:surface,browser:browser)
        }
        var focus=pin(),dispatches=[VoiceNavigation](),gateCalls=[String]()
        guard !pin().permits(.browserBack,current:nil),
              !pin().permits(.browserBack,current:pin(21,1)),
              !pin(browser:false).permits(.browserBack,current:pin(browser:false)) else{throw Problem("Unsafe navigation pin")}
        var unexpected=[String]()
        v.simulateStreaming=true
        v.receipt={unexpected.append($0)}
        v.testPin={focus}
        v.testNavigate={saved,action in
            guard saved.permits(action,current:focus) else{return false}
            dispatches.append(action);return true
        }
        v.testGate={text,_ in gateCalls.append(text);return false}
        try v.replay(s,key:"fixture")
        defer{v.stop()}
        var handoffs=[Double]()
        for (i,example) in examples.enumerated() {
            // Independent requests. Back has a duplicate fence within a turn.
            if i==11 {v.stop();try v.replay(s,key:"fixture")}
            v.injectStream(example.0,false)
            if i==0 {try await Task.sleep(for:.milliseconds(420))}
            guard dispatches.count==i else{throw Problem("Provisional navigation")}
            let start=timeNow()
            v.injectStream(example.0,true)
            handoffs.append((timeNow()-start)*1000)
            guard dispatches.count==i+1,dispatches[i].scrollPixels(height:800)==example.1 else{
                throw Problem("Motion missing or reversed · "+example.0)
            }
        }
        v.injectStream("go back one page",true)
        v.injectStream("往下滚",false)
        focus=pin(99)
        v.injectStream("往下滚",true)
        try await Task.sleep(for:.milliseconds(80))
        guard dispatches.count==examples.count,gateCalls.isEmpty else{throw Problem("Wrong target, stale or redundant decision")}
        let times=handoffs.sorted()
        print(String(format:"VOICE NAVIGATION PASS · %d finals / 0 semantic gates · %d ambiguous · %d pauses · P50 %.2f ms P95 %.2f ms synthetic endpoint→receipt",examples.count,nonLocal.count,stops.count,(times[5]+times[6])/2,times[11]))
        v.testGate={text,_ in
            gateCalls.append(text)
            try? await Task.sleep(for:.milliseconds(120))
            return true
        }
        v.injectStream("查看所有报告",true)
        try await Task.sleep(for:.milliseconds(30))
        v.injectStream("停止",false)
        v.injectStream("停止，然后打开报告",true)
        try await Task.sleep(for:.milliseconds(180))
        guard gateCalls==["查看所有报告"],unexpected.isEmpty,v.enabled,!s.running,dispatches.count==examples.count else{throw Problem("Stop fence failed")}
        v.injectStream("查看旧资料",true)
        try await Task.sleep(for:.milliseconds(30))
        v.injectStream("不对，查看新资料",true)
        try await Task.sleep(for:.milliseconds(180))
        guard unexpected==["查看新资料"] else{throw Problem("Correction lost or earlier gate escaped")}
        v.injectStream("Wait",false)
        v.injectStream("Wait until complete, then open it",true)
        try await Task.sleep(for:.milliseconds(180))
        guard unexpected.last=="Wait until complete, then open it" else{throw Problem("Idle wait swallowed a watch request")}
        print("VOICE REVISION PASS · stopped late gate, stale surface, conditional waits, dictation, replacement, resume and on-device hints")
    }
}
