import AppKit

extension SchedulerChecks {
    static func recoveryChecks()throws {
        func require(_ ok:Bool,_ name:String)throws {
            if !ok {throw Problem("Recovery check failed · "+name)}
        }
        func signal(_ row:String)throws->RecoverySignal {
            guard let result=RecoverySignal(try DiveAction(row,goal:"test")) else{throw Problem("Missing recovery signal")}
            return result
        }
        func frame(_ black:Bool=false,_ id:Int=12)throws->DiveObservation {
            let entry:[String:Any]=[kCGWindowOwnerPID as String:pid_t(123),kCGWindowNumber as String:CGWindowID(id),
                kCGWindowLayer as String:0,kCGWindowBounds as String:["X":0,"Y":0,"Width":256,"Height":128] as [String:CGFloat]]
            guard let surface=DiveSurface(entry),
                  let context=CGContext(data:nil,width:256,height:128,bitsPerComponent:8,bytesPerRow:256,
                                        space:CGColorSpaceCreateDeviceGray(),bitmapInfo:0) else{throw Problem("Invalid fixture")}
            context.setFillColor(gray:black ? 0:1,alpha:1)
            context.fill(surface.rect)
            guard let image=context.makeImage() else{throw Problem("Missing screenshot")}
            return DiveObservation(surface:surface,shot:Shot(image:image,serial:42,stamp:0),image:Data())
        }
        let white=try frame(),black=try frame(true),other=try frame(false,13)
        var test=Recovery()
        for row in ["ask,Which file?","confirm,无法确认是否已经提交","confirm,未看到授权按钮","confirm,未找到密码框",
                    "confirm,未看到收件人，需要确认是否发送","confirm,HTTP 500 或协议错误","confirm,未知原因","confirm"] {
            do {
                try test.schedule(signal(row),window:12,last:nil,ark:true)
                throw Problem("Handoff was retried")
            }catch let stop as RecoveryHandoff {
                try require(stop.kind==(row.hasPrefix("ask") ? .ask:.confirm) && test.attempts==0,"handoff isolation")
            }
        }
        var rows=DiveRows(goal:"")
        try require(try rows.feed("ret").isEmpty,"partial control")
        try require(try rows.feed("ry,加载中\n").first?.verb == .retry,"split control")
        try require((try? rows.feed("click,1,1\n"))==nil,"no trailing action")
        try require((try? DiveAction("ask",goal:""))==nil,"empty question")
        try require((try? DiveAction("retry,"+String(repeating:"a",count:121),goal:""))==nil,"bounded reason")
        let issue=try signal("confirm,未看到收件人为 name@example.org 且正文为 hello 的邮件草稿。")
        var safe=Recovery()
        try safe.schedule(signal("confirm,未找到搜索框"),window:12,last:nil,ark:false)
        try safe.schedule(signal("retry"),window:12,last:nil,ark:false)
        try safe.schedule(signal("replan"),window:12,last:nil,ark:false)
        try require(!safe.beginRequest() && safe.stage == .replan,"non-Ark provider")
        let click=try DiveAction("click,320,460",goal:"")
        let jitter=try DiveAction("click,323,462",goal:"")
        let enter=try DiveAction("press,enter",goal:"")
        test.dispatched(click,on:white)
        try test.schedule(issue,window:12,last:click.row,ark:true)
        try require(test.stage == .observe && !test.beginRequest(),"legacy observation")
        try require(test.rejection(jitter,on:white) != nil && test.rejection(jitter,on:black)==nil && test.rejection(jitter,on:other)==nil,"click patch and window")
        test.observed(white)
        try test.schedule(signal("replan,未能定位"),window:12,last:click.row,proposed:jitter.row,ark:true)
        let failures=test.payload?["failures"] as? [[String:String]]
        try require(test.stage == .replan && failures?.last?["rejectedProposal"]==jitter.row && failures?.first?["lastDispatched"]==click.row,"structured memory")
        try test.schedule(signal("retry"),window:12,last:click.row,ark:true)
        try require(test.stage == .reflect && test.beginRequest(),"third attempt")
        try require(!test.beginRequest() && test.reflections==1,"one reflection per blocker")
        do {
            try test.schedule(issue,window:12,last:click.row,ark:true)
            throw Problem("Recovery exceeded its limit.")
        }catch let stop as RecoveryHandoff {try require(stop.kind == .exhausted,"retry limit")}
        test.observed(black)
        try require(test.attempts==0 && test.payload==nil && !test.beginRequest(),"progress")
        for expected in [true,false] {
            for _ in 0..<3 {try test.schedule(issue,window:12,last:nil,ark:true)}
            try require(test.beginRequest()==expected,"task thinking budget")
            test.dispatched(enter,on:white)
            try require(test.rejection(enter,on:white) != nil,"no double submission")
            test.observed(other)
        }
        try require(test.reflections==2,"thinking count")
        var fallback=Recovery()
        for _ in 0..<3 {try fallback.schedule(issue,window:12,last:nil,ark:true)}
        _=fallback.beginRequest()
        fallback.fallback()
        try require(!fallback.beginRequest() && fallback.stage == .replan,"normal-mode fallback")
        try require(!fallback.repeatedWait() && !fallback.repeatedWait() && fallback.repeatedWait(),"idle loop")
        fallback.dispatched(try DiveAction("type,hello",goal:"hello"),on:white)
        try require(fallback.rejection(try DiveAction("paste,hello",goal:"hello"),on:white) != nil,"paste alias")
        var stream=Ark.PlanStream(thinking:true)
        try stream.consume(#"{"model":"deepseek-v4-1-flash-1214","choices":[{"index":0,"delta":{"reasoning_content":"click,1,1"}}]}"#)
        try require(stream.text.isEmpty,"reasoning is never an action")
        do {
            try stream.consume(#"{"model":"deepseek-v4-1-flash-1214","choices":[{"index":0,"delta":{},"finish_reason":"length"}]}"#)
            throw Problem("Truncated reasoning accepted.")
        }catch Ark.ThinkingFailure.exhausted {}
        print("RECOVERY PASS · legacy confirm, handoff, budgets, patches, progress, stale input, fallback")
    }
}
