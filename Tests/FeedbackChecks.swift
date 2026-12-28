import AppKit

struct Runner {
    @MainActor static func main() {
        do {
            try verify()
            try inputChecks()
            try fillChecks()
            try groundingChecks()
            try OutcomeChecks.run()
            try SchedulerChecks.diveProtocol()
            print("FEEDBACK PASS · display clock, stale frames, settling, selection, pointer, loops, protocol")
        } catch {print("FEEDBACK FAIL",error);exit(1)}
    }

    static func inputChecks()throws {
        let a=frame(0),b=frame(0,2)
        let click=try DiveAction("click,300,260",goal:"")
        let type=try DiveAction("type,测试文本",goal:"测试文本")
        let paste=try DiveAction("paste,测试文本",goal:"测试文本")
        let different=try DiveAction("type,另一段",goal:"另一段")
        let labels=[Word(text:"Search",box:.zero)]
        let visible=[Word(text:"搜索 测试文本",box:.zero)]
        var input=InputRecovery("测试文本",on:a.surface)
        precondition(input.matches(type) && input.matches(paste) && !input.matches(different))
        precondition(!input.keep(after:click,on:a.surface,at:0))
        input.withheld()
        precondition(input.evidence(in:b,words:labels) == .unconfirmed)
        precondition(input.keep(after:click,on:b.surface,at:1))
        precondition(input.evidence(in:b,words:labels) == .unconfirmed)
        precondition(input.keep(after:click,on:b.surface,at:0.9))
        precondition(input.evidence(in:a,words:labels) == .unconfirmed)
        precondition(input.evidence(in:b,words:[]) == .unconfirmed)
        var found=input
        precondition(found.evidence(in:b,words:visible) == .visible)
        precondition(found.evidence(in:b,words:labels) == .previouslyVisible)
        precondition(input.evidence(in:b,words:labels) == .refocused)
        precondition(input.keep(after:paste,on:b.surface,at:1))
        input.withheld()
        precondition(input.keep(after:click,on:b.surface,at:0.9))
        precondition(input.evidence(in:b,words:labels) == .exhausted)
        let enter=try DiveAction("press,enter",goal:"")
        precondition(!input.keep(after:enter,on:b.surface,at:1))
        print("INPUT GUARD PASS · shared verbs, window, stale frame, OCR, bounded retry")
    }

    static func fillChecks()throws {
        for verb in ["评论","留言","回复"] {
            for separator in [""," ","，","：",": ","， "] {
                let body="这个设计很清晰"
                let goal="进入第一项，然后"+verb+separator+body
                precondition(!DraftRequest.requested(goal),goal)
                let action=try DiveAction("fill,500,560,"+body,goal:goal)
                precondition(!action.generated)
                precondition((try? DiveAction("fill,500,560,替代文字",goal:goal))==nil)
            }
        }
        for goal in ["写一条反馈","给我写一段评论","请回复这封邮件","Draft a reply","Write a comment about the interface"] {
            precondition(DraftRequest.requested(goal),goal)
        }
        let a=frame(0).surface,b=frame(0,2).surface
        let box=CGRect(x:200,y:400,width:400,height:50)
        let focus=EditorFocus(surface:a,box:box,empty:true,documentNode:"doc-1")
        let occupied=EditorFocus(surface:a,box:box,empty:false,documentNode:"doc-1")
        let other=EditorFocus(surface:a,box:box,empty:true,documentNode:"doc-2")
        let fill=try DiveAction("fill,350,421,Atlas",goal:"Enter Atlas")
        let type=try DiveAction("type,Atlas",goal:"Enter Atlas")
        let miss=try DiveAction("fill,350,462,Atlas",goal:"Enter Atlas")
        var review=FillReview(fill,on:a,at:1)
        review.observe(a,focus:focus)
        precondition(review.permits(type,on:a,live:focus,now:2))
        precondition(!review.permits(type,on:a,live:occupied,now:2))
        precondition(!review.permits(type,on:a,live:other,now:2))
        precondition(!review.permits(type,on:b,live:focus,now:2))
        precondition(!review.permits(type,on:a,live:focus,now:1.2))
        precondition(!review.permits(miss,on:a,live:focus,now:2))
        review.didRetry(at:2)
        review.observe(a,focus:focus)
        precondition(review.status == .exhausted && !review.permits(type,on:a,live:focus,now:3))
        var moved=FillReview(miss,on:a,at:0)
        moved.observe(a,focus:nil)
        let click=try DiveAction("click,350,421",goal:"")
        let far=try DiveAction("click,750,821",goal:"")
        precondition(!moved.reposition(far,at:1))
        precondition(moved.reposition(click,at:1))
        moved.observe(a,focus:focus)
        precondition(moved.permits(type,on:a,live:focus,now:2))
        moved.observe(a,focus:occupied)
        precondition(!moved.permits(type,on:a,live:focus,now:3))
        var progress=TaskProgress()
        progress.record(click,on:a)
        progress.noteTarget("Details",goal:"Open Details")
        progress.record(fill,on:a)
        precondition(progress.pending==nil && progress.completed.isEmpty)
        let note=ProgressNotes(goal:"Open Details")
        note.append("+Details")
        progress.apply(note,at:2)
        precondition(progress.completed==["Details"])
        print("FILL PASS · literal vs generated, delayed writes, refocus, one retry, changed fields, navigation notes")
    }

    static func groundingChecks()throws {
        var sample=JevGrounding(goal:"Open the Atlas report",app:"Browser",label:"Read",cause:.unchanged,
            candidates:[CGRect(x:0.1,y:0.3,width:0.1,height:0.04),CGRect(x:0.1,y:0.6,width:0.1,height:0.04)],
            recent:["hotkey,cmd+l","type,hidden text","press,enter","click,150,320"],previous:[150,320],effect:"unchanged")
        let anchor=Word(text:"Atlas",box:CGRect(x:0.3,y:0.60,width:0.08,height:0.04))
        let sensitive=Word(text:"password",box:CGRect(x:0.2,y:0.60,width:0.08,height:0.04))
        sample.neighbors=JevGrounding.rowHints(sample.candidates,words:[anchor,sensitive])
        precondition(sample.neighbors==[[],["Atlas"]])
        for cause:JevGrounding.Cause in [.missing,.ambiguous,.conflict,.unchanged] {
            let early=JevGrounding(goal:"Open",app:"Test",label:"Read",cause:cause,candidates:[],recent:[],
                                   previous:cause == .unchanged ? nil:[150,320],effect:"unchanged")
            do {_=try early.request(jpeg:Data([1]),key:"fixture");throw Problem("Unexpected pre-click request")}
            catch JevGrounding.Failure.unavailable {}
        }
        let req=try sample.request(jpeg:Data([1]),key:"mock-secret")
        let data=req.httpBody!
        let body=try JSONSerialization.jsonObject(with:data) as! Ark.Object
        let state=body["state"] as! Ark.Object
        let raw=String(decoding:data,as:UTF8.self)
        precondition(!raw.contains("hidden text") && !raw.contains("mock-secret") && !raw.contains("cmd+l"))
        precondition(state["recentVerbs"] as? [String]==["type","press","click"])
        precondition((body["questions"] as? Ark.Object)?.count==2 && state["exactMatchCount"] as? Int==2)
        precondition(req.value(forHTTPHeaderField:"TypeSafe-Danger-Zone-Images")=="true")
        precondition(!JevGrounding.permitted(goal:"Enter my password",label:"Read"))
        precondition(!JevGrounding.permitted(goal:"Open a file",label:"Delete"))
        func response(_ count:String="item_2",_ confidence:Double=0.8,_ y:Double=0.60,_ p:Double=0.95)throws->Data {
            let choice:Ark.Object=["choice":count,"probabilities":[count:p]]
            let target:Ark.Object=["confidence":confidence,"box":["left":0.10,"right":0.20,"top":y,"bottom":y+0.04]]
            return try JSONSerialization.data(withJSONObject:["answers":["match":choice,"target":target]])
        }
        let click=try sample.resolve(response())
        precondition(click.row=="click,150,620")
        let bad:[(Data,JevGrounding.Failure)]=try [
            (response("item_1"),.conflict),(response("none"),.none),(response("several"),.several),(response("item_2",0.1),.uncertain),
            (response("item_1",0.9,0.3),.duplicate),(response("item_2",0.9,0.5),.conflict),
            (response("item_2",0.9,-0.1),.invalid),(response("item_2",0.9,0.6,0.55),.uncertain),(Data(),.invalid)]
        for (bytes,expected) in bad {
            do {_=try sample.resolve(bytes);throw Problem("Unexpected dispatch")}
            catch let e as JevGrounding.Failure {precondition(e==expected)}
        }
        let ctx=CGContext(data:nil,width:2880,height:1800,bitsPerComponent:8,bytesPerRow:0,
            space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue)!
        let scaled=NSBitmapImageRep(data:try JevGrounding.image(ctx.makeImage()!))!
        precondition(scaled.pixelsWide==1568 && scaled.pixelsHigh==980)
        print("GROUNDING PASS · minimized context, dual questions, ambiguity, bounds, duplicate suppression and Retina scaling")
    }

    static func surface(_ id:CGWindowID,_ x:CGFloat=0)->DiveSurface {
        let bounds:[String:CGFloat]=["X":x,"Y":0,"Width":500,"Height":250]
        return DiveSurface([kCGWindowOwnerPID as String:pid_t(7),kCGWindowNumber as String:id,
                            kCGWindowLayer as String:0,kCGWindowBounds as String:bounds])!
    }
    static func frame(_ color:CGFloat,_ id:CGWindowID=1)->DiveObservation {
        let ctx=CGContext(data:nil,width:500,height:250,bitsPerComponent:8,bytesPerRow:2000,
                          space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(gray:color,alpha:1))
        ctx.fill(CGRect(x:0,y:0,width:500,height:250))
        return DiveObservation(surface:surface(id),shot:Shot(image:ctx.makeImage()!,serial:2,stamp:1),image:Data())
    }
    @MainActor static func verify() throws {
        let state=frame(0),img=state.shot.image
        let now=CaptureClock.displayed(mach_absolute_time())
        precondition(abs(now-CaptureClock.now)<0.5)
        let before=ActionFeedback.sample(img),center=CGPoint(x:500,y:500)
        var after=before
        precondition(ActionFeedback.compare(before,after,near:center) == .unchanged)
        for i in 0..<200 {after[i]=255}
        precondition(ActionFeedback.compare(before,after,near:center) == .elsewhere)
        after=before
        for i in 2928...2930 {after[i]=255}
        precondition(ActionFeedback.compare(before,after,near:center) == .highlight)
        precondition(ActionFeedback.compare(before,ActionFeedback.sample(frame(1).shot.image),near:center) == .changed)
        let click=try DiveAction("click,500,500",goal:"")
        let feedback=ActionFeedback(receipt:VisualReceipt(state,click,at:1),before:before)
        precondition(feedback.evaluate(frame(1)) == .unknown)
        precondition(feedback.evaluate(frame(0,2)) == .window)
        let sent=ActionFeedback(receipt:VisualReceipt(state,click,at:0.9),before:before)
        let other=try DiveAction("click,600,500",goal:"")
        precondition(sent.permitsRecovery(click,in:state,effect:.unchanged))
        precondition(!feedback.permitsRecovery(click,in:state,effect:.unchanged))
        precondition(!sent.permitsRecovery(click,in:frame(0,2),effect:.unchanged))
        precondition(!sent.permitsRecovery(click,in:frame(1),effect:.unchanged))
        precondition(!sent.permitsRecovery(other,in:state,effect:.unchanged))
        for effect:ActionFeedback.Effect? in [nil,.unknown,.changed,.window,.highlight,.elsewhere,.verified] {
            precondition(!sent.permitsRecovery(click,in:state,effect:effect))
        }
        var budget=TaskBudget()
        for _ in 0..<20 {budget.record(.elsewhere)}
        precondition(!budget.extendIfNeeded(steps:20,round:28,elapsed:230))
        for i in 0..<4 {
            budget.record(.changed);budget.record(.verified)
            precondition(budget.extendIfNeeded(steps:budget.actions,round:1,elapsed:10) == (i<3))
            precondition(!budget.extendIfNeeded(steps:budget.actions,round:1,elapsed:10))
        }
        precondition(budget.actions==50 && budget.observations==76 && budget.seconds==510)
        precondition(!TaskCheckpoint.eligible("send payment",appID:"app"))
        precondition(!TaskCheckpoint.eligible("open window",appID:"com.apple.Terminal"))
        let session=Session()
        session.text="private-test-example"
        session.traceVoice(stage:"asr",ms:210)
        session.gen=12;session.beginTrace()
        session.appendTrace(RoundTrace(phase:"task",action:"click",requests:1,dispatched:true,lane:"dom"))
        session.endTrace("finished")
        precondition(session.traces.suffix(3).allSatisfy{$0.run==12})
        precondition(Set(session.traceReport.split(separator:"\n").map{$0.split(separator:"\t").count})==[17])
        precondition(!session.traceReport.contains(session.text) && session.traceReport.contains("210"))
        print("PROGRESS PASS · local vs unrelated change, stale frames, bounded extensions, private traces")
        var gate=FrameGate(serial:2,after:1,limit:0.48)
        let late=Shot(image:img,serial:3,stamp:0.99),new=Shot(image:img,serial:4,stamp:1.02)
        precondition(gate.sample(late,now:1.01,changed:false) == .waiting)
        precondition(gate.sample(late,now:1.49,changed:false) == .recapture)
        gate=FrameGate(serial:2,after:1,limit:0.48)
        precondition(gate.sample(new,now:1.04,changed:false) == .waiting)
        precondition(gate.sample(new,now:1.10,changed:true) == .waiting)
        precondition(gate.sample(new,now:1.12,changed:false) == .waiting)
        precondition(gate.sample(new,now:1.18,changed:false) == .stable)
        let box=CGRect(x:30,y:20,width:50,height:25),s=state.surface
        precondition(AreaReference.resolve(box,among:[s],excluding:0)==s)
        precondition(AreaReference.resolve(box,among:[surface(2,55),s],excluding:0)==nil)
        precondition(AreaReference.normalized(box,in:s.rect)==CGRect(x:60,y:80,width:100,height:100))
        precondition(AreaReference.normalized(box.offsetBy(dx:-45,dy:0),in:s.rect)==nil)
        let drag=try DiveAction("drag,20,30,600,200",goal:"test")
        let p=VisualReceipt(state,drag).endpoint
        precondition(p==CGPoint(x:600,y:200))
        let rendered=GuideArtwork.render(img,point:p,selection:AreaReference.normalized(box,in:s.rect))!
        func lit(_ image:CGImage,_ x:Int,_ y:Int)->Bool {
            let data=image.dataProvider!.data!
            let offset=y*image.bytesPerRow+4*x
            return (0..<3).contains{CFDataGetBytePtr(data)![offset+$0]>70}
        }
        precondition(!lit(img,307,50) && lit(rendered,307,50) && !lit(rendered,307,200))
        precondition(lit(rendered,30,32) && !lit(rendered,300,50))
        let a=try DiveAction("click,10,20",goal:"test"),b=try DiveAction("click,300,25",goal:"test")
        for seq in [[a,b],[a,b,drag]] {
            var watch=ProgressWatch()
            for item in (seq+seq).dropLast() {
                let entry=ProgressWatch.Entry(item,state)
                precondition(watch.cycle(before:entry)==nil)
                watch.record(entry)
            }
            let last=seq.last!
            precondition(watch.cycle(before:.init(last,state))==seq.count)
            precondition(watch.cycle(before:.init(last,frame(1)))==nil)
            precondition(watch.cycle(before:.init(last,frame(0,2)))==nil)
        }
        precondition(RecoveryHint(rawValue:"wait") == .wait && RecoveryHint(rawValue:"click,5,10")==nil)
    }
}
