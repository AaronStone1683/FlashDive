import AppKit

struct Runner {
    @MainActor static func main() {
        do {
            try verify()
            try SchedulerChecks.diveProtocol()
            print("FEEDBACK PASS · display clock, stale frames, settling, selection, pointer, loops, protocol")
        } catch {print("FEEDBACK FAIL",error);exit(1)}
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
