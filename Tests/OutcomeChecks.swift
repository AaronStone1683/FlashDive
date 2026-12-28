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
        print("REVIEW PASS · direct progress skips, return/stall/weak completion/course change, stale and bounded verdicts")
    }
}
