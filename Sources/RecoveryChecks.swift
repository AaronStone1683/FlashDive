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
        func frame(_ black:Bool=false,_ id:Int=12,sidePanel:Bool=false)throws->DiveObservation {
            let entry:[String:Any]=[kCGWindowOwnerPID as String:pid_t(123),kCGWindowNumber as String:CGWindowID(id),
                kCGWindowLayer as String:0,kCGWindowBounds as String:["X":0,"Y":0,"Width":256,"Height":128] as [String:CGFloat]]
            guard let surface=DiveSurface(entry),
                  let context=CGContext(data:nil,width:256,height:128,bitsPerComponent:8,bytesPerRow:256,
                                        space:CGColorSpaceCreateDeviceGray(),bitmapInfo:0) else{throw Problem("Invalid fixture")}
            context.setFillColor(gray:black ? 0:1,alpha:1)
            context.fill(surface.rect)
            if sidePanel {
                context.setFillColor(gray:0,alpha:1)
                context.fill(CGRect(x:160,y:0,width:96,height:128))
            }
            guard let image=context.makeImage() else{throw Problem("Missing screenshot")}
            return DiveObservation(surface:surface,shot:Shot(image:image,serial:42,stamp:0),image:Data())
        }
        let white=try frame(),black=try frame(true),other=try frame(false,13)
        var test=Recovery()
        for row in ["ask,Which file?","confirm,无法确认是否已经提交","confirm,未看到授权按钮","confirm,未找到密码框",
                    "confirm,未看到收件人，需要确认是否发送","confirm,HTTP 500 或协议错误","confirm,未知原因","confirm"] {
            do {
                try test.schedule(signal(row),window:12,last:nil)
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
        func assertFast(_ recovery:Recovery)throws {
            let policy=DiveAction.policy(document:false,dates:false,landmarks:false,recovering:recovery.attempts>0)
            try require(!policy.contains("documentPhase") && policy.contains("lastDispatched") == (recovery.attempts>0) && policy.contains("confirm,"),"planning context")
            let request=try DiveModel.ark.request(policy:policy,input:"{}",jpeg:Data([1]),key:"fixture")
            guard let raw=request.httpBody,let body=try JSONSerialization.jsonObject(with:raw) as? Ark.Object,
                  (body["thinking"] as? [String:String])?["type"]=="disabled",
                  body["reasoning_effort"]==nil,body["max_tokens"] as? Int==256 else{throw Problem("Unexpected planning mode")}
        }
        try assertFast(test)
        let full=DiveAction.policy(document:true,dates:true,landmarks:true,recovering:true)
        try require(["documentPhase","dates 是","landmarks 是","lastDispatched"].allSatisfy{full.contains($0)},"full context")
        let click=try DiveAction("click,320,460",goal:"")
        let jitter=try DiveAction("click,323,462",goal:"")
        let enter=try DiveAction("press,enter",goal:"")
        test.dispatched(click,on:white)
        try test.schedule(issue,window:12,last:click.row)
        try assertFast(test)
        try require(test.stage == .observe,"legacy observation")
        try require(test.rejection(jitter,on:white) != nil && test.rejection(jitter,on:black)==nil && test.rejection(jitter,on:other)==nil,"click patch and window")
        test.observed(white)
        try test.schedule(signal("replan,未能定位"),window:12,last:click.row,proposed:jitter.row)
        try assertFast(test)
        let failures=test.payload?["failures"] as? [[String:String]]
        try require(test.stage == .replan && failures?.last?["rejectedProposal"]==jitter.row && failures?.first?["lastDispatched"]==click.row,"structured memory")
        try test.schedule(signal("retry"),window:12,last:click.row)
        try assertFast(test)
        try require(test.stage == .replan && test.attempts==3,"third attempt")
        do {
            try test.schedule(issue,window:12,last:click.row)
            throw Problem("Recovery exceeded its limit.")
        }catch let stop as RecoveryHandoff {try require(stop.kind == .exhausted,"retry limit")}
        test.observed(black)
        try require(test.attempts==0 && test.payload==nil,"progress")
        test.dispatched(enter,on:white)
        try require(test.rejection(enter,on:white) != nil,"no double submission")
        test.observed(other)
        // A control in a static sidebar may be revisited after navigating
        // elsewhere. The control itself never changes colour.
        let panel=try frame(sidePanel:true)
        var navigate=Recovery()
        navigate.dispatched(click,on:white)
        navigate.observed(panel)
        try require(navigate.rejection(click,on:panel) != nil,"same click despite distant change")
        navigate.dispatched(try DiveAction("click,810,410",goal:""),on:panel)
        navigate.observed(white)
        try require(navigate.rejection(click,on:white)==nil,"valid return to earlier control")
        var loading=Recovery()
        loading.dispatched(enter,on:white)
        loading.observed(white)
        try require(!loading.repeatedWait() && !loading.repeatedWait(),"two waits while loading")
        loading.observed(panel)
        try require(!loading.repeatedWait(),"new page has its own wait budget")
        var fallback=Recovery()
        try require(!fallback.repeatedWait() && !fallback.repeatedWait() && fallback.repeatedWait(),"idle loop")
        fallback.dispatched(try DiveAction("type,hello",goal:"hello"),on:white)
        try require(fallback.rejection(try DiveAction("paste,hello",goal:"hello"),on:white) != nil,"paste alias")
        var stream=Ark.PlanStream()
        try stream.consume(#"{"model":"deepseek-v4-1-flash-1214","choices":[{"index":0,"delta":{"reasoning_content":"click,1,1"}}]}"#)
        try require(stream.text.isEmpty,"reasoning is never an action")
        do {
            try stream.consume(#"{"model":"deepseek-v4-1-flash-1214","choices":[{"index":0,"delta":{},"finish_reason":"length"}]}"#)
            throw Problem("Truncated reasoning accepted.")
        }catch let e as Problem where e.localizedDescription.contains("模型计划流") {}
        print("RECOVERY PASS · legacy confirm, handoff, budgets, patches, progress, stale input, fast planning")
    }
}
