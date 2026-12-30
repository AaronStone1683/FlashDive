import AppKit
enum OutcomeChecks {
    static func run()throws {
        let a=DiveSurface(pid:42,id:10,rect:CGRect(x:0,y:0,width:800,height:600),layer:0)
        let b=DiveSurface(pid:42,id:11,rect:a.rect,layer:0)
        let first=[UInt8](repeating:0,count:96*60),second=[UInt8](repeating:200,count:96*60)
        let click=try DiveAction("click,210,350",goal:"")
        let done=try DiveAction("hangup",goal:"")
        var check=OutcomeReview(),progress=TaskProgress()
        func run(_ previous:[UInt8],_ current:[UInt8],_ effect:ActionFeedback.Effect) {
            progress.record(click,on:a);progress.observe(effect)
            check.record(a,pixels:previous);check.observe(effect,on:a,pixels:current)
        }
        run(first,second,.changed)
        precondition(check.trigger(for:click,progress:progress)==nil)
        run(second,first,.changed)
        precondition(check.trigger(for:click,progress:progress) == .returnToEarlierState)
        run(first,first,.unchanged)
        precondition(check.trigger(for:done,progress:progress) == .weakFinish)
        run(first,first,.elsewhere)
        precondition(check.trigger(for:click,progress:progress) == .stalled)
        func ticket(_ i:Int,_ s:DiveSurface)->OutcomeReview.Ticket {
            .init(generation:1,version:i,frame:i,surface:s,trigger:.stalled)
        }
        let t=ticket(1,a)
        precondition(check.begin(t) && !check.begin(t))
        precondition(OutcomeReview.parse("reached",ticket:t,live:ticket(1,b))==nil)
        precondition(OutcomeReview.parse("continue",ticket:t,live:ticket(2,a))==nil)
        precondition(OutcomeReview.parse("reached\nclick,4,4",ticket:t,live:t) == .unknown)
        precondition(OutcomeReview.parse("reached",ticket:t,live:t) == .reached)
        precondition(check.begin(ticket(2,a)) && check.begin(ticket(3,a)) && !check.begin(ticket(4,a)))
        var moves=TaskProgress(),route=OutcomeReview()
        for _ in 0..<2 {
            moves.record(try DiveAction("press,right",goal:""),on:a)
            moves.observe(.changed)
        }
        precondition(route.trigger(for:click,progress:moves) == .changeOfCourse)
        var early=TaskProgress()
        early.start("Open the board, then read the last item",epoch:3)
        early.record(click,on:a)
        early.observe(.changed)
        precondition(route.trigger(for:done,progress:early) == .earlyFinish)
        early.record(click,on:a)
        precondition(route.trigger(for:done,progress:early)==nil)
        // Strong progress or disjoint targets on a first weak frame: no extra call.
        var local=OutcomeReview(),stage=TaskProgress()
        stage.record(click,on:a);stage.observe(.elsewhere)
        local.dispatched(click,on:a,version:1,image:Data([1]),label:nil)
        local.observe(.elsewhere,on:a,pixels:[])
        let candidate=try DiveAction("click,227,361",goal:"")
        let other=try DiveAction("click,604,215",goal:"")
        let captured=local.previous(on:a,version:1)!
        precondition(captured.overlaps(candidate,control:nil) && !captured.overlaps(other,control:nil))
        let box=DualControl(label:"Button",role:"AXButton",box:CGRect(x:0.18,y:0.34,width:0.15,height:0.05))
        let within=try DiveAction("click,300,350",goal:"")
        precondition(captured.overlaps(within,control:box))
        precondition(OutcomeReview.hit(within,among:[box])==box)
        precondition(OutcomeReview.hit(within,among:[box,box])==nil)
        var streak=OutcomeReview()
        for _ in 0..<2 {streak.observe(.highlight,on:a,pixels:[])}
        precondition(streak.trigger(for:other,progress:stage) == .stalled)
        precondition(streak.begin(ticket(1,a)))
        streak.observe(.elsewhere,on:a,pixels:[])
        precondition(streak.trigger(for:other,progress:stage)==nil)
        precondition(streak.trigger(for:click,progress:stage,repeated:true) == .repeatClick)
        streak.observe(.changed,on:a,pixels:[])
        for _ in 0..<2 {streak.observe(.highlight,on:a,pixels:[])}
        precondition(streak.trigger(for:other,progress:stage) == .stalled)
        precondition(local.trigger(for:other,progress:stage)==nil)
        precondition(local.trigger(for:candidate,progress:stage,repeated:true) == .repeatClick)
        precondition(local.previous(on:b,version:1)==nil && local.previous(on:a,version:2)==nil)
        precondition(local.planningBefore(on:a,version:1)==Data([1]))
        precondition(local.planningBefore(on:a,version:1)==nil && local.calls==0)
        let side=ProgressNotes(goal:"打开第二项")
        var parse=PlannerRows(goal:"打开第二项",notes:side)
        let packets=try parse.feed("click,210,350\n~Har")
        precondition(packets.count==1 && side.targetLabel==nil)
        let rest=try parse.feed("bor\n",final:true)
        precondition(rest.isEmpty && side.targetLabel=="Harbor")
        local.annotate("password",at:1)
        local.annotate("Different",at:2)
        precondition(local.previous(on:a,version:1)?.label==nil)
        local.annotate(side.targetLabel,at:1)
        precondition(local.previous(on:a,version:1)?.label=="Harbor")
        precondition(!String(describing:stage.fields).contains("Harbor"))
        let hostile=ProgressNotes(goal:"open list")
        hostile.noteClick("click,5,2");hostile.noteClick("person@example.com");hostile.noteClick("验证码")
        precondition(hostile.targetLabel==nil)
        func imageParts(_ surface:DiveSurface)throws->[String] {
            let req=try local.request(goal:"Open second",action:candidate,progress:stage,ticket:ticket(1,surface),
                                      followUp:nil,image:Data([2]),key:"fixture")
            let body=try JSONSerialization.jsonObject(with:req.httpBody!) as! Ark.Object
            let messages=body["messages"] as! [Ark.Object]
            let parts=messages.last!["content"] as! [Ark.Object]
            return parts.compactMap{($0["image_url"] as? [String:String])?["url"]}
        }
        let pair=try imageParts(a),single=try imageParts(b)
        precondition(pair.count==2 && pair[0].hasSuffix("AQ==") && pair[1].hasSuffix("Ag=="))
        precondition(single==[pair[1]])
        local.dispatched(other,on:a,version:2,image:Data([3]),label:"Forest")
        local.observe(.changed,on:a,pixels:[])
        precondition(local.planningBefore(on:a,version:2)==nil)
        precondition(local.trigger(for:other,progress:stage,repeated:true)==nil)
        local.dispatched(done,on:a,version:3,image:Data([4]),label:nil)
        precondition(local.previous(on:a,version:2)==nil && local.calls==0)
        print("REVIEW CONTEXT PASS · single-pass comparison, click overlap, safe notes, two-frame order and isolation")
        print("REVIEW PASS · direct progress skips, return/stall/weak completion/course change, stale and bounded verdicts")
    }
}
