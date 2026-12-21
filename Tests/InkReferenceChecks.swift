import AppKit

/// Synthetic window stacks, AppKit points and RGB pixels only.
struct Runner {
    static func window(_ id:CGWindowID,_ x:CGFloat = -600,_ y:CGFloat = -200,
                       pid:pid_t=23,layer:Int=0)->DiveSurface {
        let bounds:[String:CGFloat]=["X":x,"Y":y,"Width":500,"Height":250]
        return DiveSurface([kCGWindowOwnerPID as String:pid,kCGWindowNumber as String:id,
                            kCGWindowLayer as String:layer,kCGWindowBounds as String:bounds])!
    }
    static func lit(_ image:CGImage,_ x:Int,_ y:Int)->Bool {
        let data=image.dataProvider!.data!
        let offset=y*image.bytesPerRow+4*x
        return (0..<3).contains{CFDataGetBytePtr(data)![offset+$0]>50}
    }
    @MainActor static func main(){
        // Window above and to the left of the main monitor, under FlashDive's panel.
        let top:CGFloat=1000
        let target=window(1),panel=window(2,pid:getpid(),layer:20)
        let cursor=window(99,pid:42,layer:Int(CGWindowLevelForKey(.cursorWindow)))
        let windows=[cursor,panel,target]
        let point=CGPoint(x:-550,y:1150)
        let end=CGPoint(x:-350,y:1150)
        let pen=InkStroke(.pen,.coral,4,[point,end])
        let arrow=InkStroke(.arrow,.blue,4,[.init(x:-350,y:1010),.init(x:-250,y:1125)])
        let other=InkStroke(.ellipse,.amber,4,[.init(x:-270,y:1010),.init(x:-150,y:1080)])
        let tracker=InkReferenceTracker()
        func begin(_ point:CGPoint){tracker.begin(point,top:top,windows:windows,now:7)}
        func update(_ strokes:[InkStroke])->InkReference?{tracker.update(strokes,top:top,windows:windows,now:8)}
        // Without a user mouse-down no stroke becomes a reference.
        precondition(update([other])==nil && !tracker.blocked)
        begin(point)
        let first=update([other,pen])!
        precondition(first.strokes.map(\.id)==[pen.id])
        precondition(first.region.midY==200 && first.region.midX==300)
        let area=AreaReference(surface:target,region:first.region,name:"Reader",created:7,ink:first)
        let ctx=CGContext(data:nil,width:1000,height:500,bitsPerComponent:8,bytesPerRow:4000,
                          space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
        let original=ctx.makeImage()!
        let marked=GuideArtwork.render(original,point:nil,reference:area)!
        precondition(!lit(original,200,100) && lit(marked,200,100) && !lit(marked,200,400))
        precondition(!lit(marked,660,310))
        var mismatched=AreaReference(surface:window(4),region:first.region,name:"Wrong",created:7)
        mismatched.ink=first
        precondition(GuideArtwork.render(original,point:nil,reference:mismatched)==nil)
        // One fresh exact match. Reject moved, reassigned, covered, focus-changed and expired targets.
        precondition(first.valid(top:top,windows:windows,now:126.9))
        precondition(!first.valid(top:top,windows:windows,now:127))
        precondition(!first.valid(top:top+1,windows:windows,now:10))
        for stack in [[window(1,-599)],[window(1,pid:24)],[window(2)],
                      [window(6,-360,-160,layer:3),target],[window(9,100,100),target],[]] {
            precondition(!first.valid(top:top,windows:stack,now:8))
        }
        begin(CGPoint(x:-350,y:1010))
        let both=update([other,pen,arrow])!
        let marks=both.metadata["marks"] as! [[String:Any]]
        precondition(marks.count==2 && marks[1]["tip"] as? [Int]==[700,300])
        precondition(JSONSerialization.isValidJSONObject(both.metadata))
        let tip=update([other,arrow])!
        precondition(tip.region.midX==700 && tip.region.midY==300 && tip.region.width==64)
        precondition(update([other,pen,arrow])?.strokes.count==2)
        tracker.detach()
        precondition(update([other,pen])==nil && update([other,pen,arrow])==nil)
        begin(point)
        let crossing=InkStroke(.pen,.green,4,[point,.init(x:10,y:1040)])
        precondition(update([crossing])==nil && tracker.blocked)
        precondition(update([])==nil && !tracker.blocked)
        begin(point)
        precondition(tracker.update([pen],top:top,windows:[window(8)],now:10)==nil && tracker.blocked)
        tracker.detach()
        // A new mark after use ignores all earlier ink even if it remains on screen.
        begin(point)
        let marker=InkStroke(.marker,.violet,4,[point,end])
        precondition(update([pen,arrow,marker])?.strokes.map(\.id)==[marker.id])
        // A marker remains translucent and bounded at different capture scales.
        let markerRef=update([pen,arrow,marker])!
        let markerArea=AreaReference(surface:target,region:markerRef.region,name:"Reader",created:7,ink:markerRef)
        let wash=GuideArtwork.render(original,point:nil,reference:markerArea)!
        precondition(lit(wash,200,100) && !lit(wash,200,132))
        // A path over two windows must not be interpreted as either one's pixels.
        let second=window(77,0,-200,pid:98)
        let right=CGPoint(x:50,y:1150)
        tracker.begin(right,top:top,windows:[target,second],now:8)
        let line=InkStroke(.pen,.green,3,[right,.init(x:200,y:1150)])
        precondition(tracker.update([marker,line],top:top,windows:[target,second],now:9)==nil && tracker.blocked)
        precondition(update([marker])?.strokes.count==1 && !tracker.blocked)
        tracker.detach()
        // Supplementary metadata is bounded, while the image retains all curves.
        var batch=[InkStroke]()
        for _ in 0..<14 {
            begin(point)
            batch.append(InkStroke(.pen,.white,4,[point,end]))
            _=update(batch)
        }
        let dense=update(batch)!
        precondition(dense.strokes.count==14 && (dense.metadata["marks"] as? [[String:Any]])?.count==12)
        // Resubmission after an invalid selection must never downgrade to an
        // ordinary full-window task, including on partial voice input.
        let session=Session()
        session.inkReferences.begin(point,top:top,windows:windows,now:7)
        _=session.inkReferences.update([crossing],top:top,windows:windows,now:8)
        precondition(!session.prepareInkReference(provisional:true))
        precondition(!session.prepareInkReference(provisional:false))
        precondition(!session.prepareInkReference(provisional:false))
        precondition(session.alert && session.inkReferences.blocked)
        session.areaSelection=nil
        precondition(session.prepareInkReference(provisional:false))
        print("INK REFERENCE PASS · Retina, secondary displays, arrow tip, image isolation, expiry, switched windows, undo and one-shot consumption")
    }
}
