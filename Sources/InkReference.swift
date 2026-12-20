import AppKit

/// One-shot hand drawn reference. Keeps vectors in memory, never a desktop
/// image. Only the pinned window's outbound model image receives these paths.
struct InkReference {
    let strokes:[InkStroke]
    let anchor:Anchor
    let region:CGRect
    fileprivate let coverage:CGRect

    /// Quartz origin is at the top of the primary display. Global AppKit points
    /// may be negative or above that origin on another display.
    struct Anchor:Equatable {
        let surface:DiveSurface
        let top:CGFloat
        let created:Double
        private let front:CGWindowID?

        private static func firstWindow(_ list:[DiveSurface])->CGWindowID? {
            list.first{$0.pid != getpid() && $0.layer==0 && $0.rect.width>90 && $0.rect.height>60}?.id
        }
        init?(point:CGPoint,top:CGFloat,windows:[DiveSurface],now:Double) {
            let hit=CGRect(x:point.x,y:top-point.y,width:0.01,height:0.01)
            guard let target=AreaReference.resolve(hit,among:windows,excluding:getpid()),
                  target.rect.width>90,target.rect.height>60 else{return nil}
            self.surface=target;self.top=top;self.created=now
            self.front=Self.firstWindow(windows)
        }
        func valid(_ box:CGRect,top:CGFloat,windows:[DiveSurface],now:Double)->Bool {
            self.top==top && now>=created && now-created<120 &&
            Self.firstWindow(windows)==front &&
            AreaReference.resolve(box,among:windows,excluding:getpid())==surface &&
            windows.first{$0.pid==surface.pid && $0.layer==0 && $0.rect.width>90 && $0.rect.height>60}==surface
        }
        func quartz(_ rect:CGRect)->CGRect {
            CGRect(x:rect.minX,y:top-rect.maxY,width:rect.width,height:rect.height)
        }
        func normalized(_ p:CGPoint)->[Int] {
            let r=surface.rect
            return [(p.x-r.minX)/r.width,(top-p.y-r.minY)/r.height].map{Int((min(1,max(0,$0))*1000).rounded())}
        }
    }

    init?(strokes:[InkStroke],anchor:Anchor,top:CGFloat,windows:[DiveSurface],now:Double) {
        guard !strokes.isEmpty else{return nil}
        var coverage=CGRect.null,focus=CGRect.null
        let rect=anchor.surface.rect
        for s in strokes {
            let box=anchor.quartz(s.path.boundingBoxOfPath)
            guard !box.isNull,box.minX>=rect.minX,box.maxX<=rect.maxX,
                  box.minY>=rect.minY,box.maxY<=rect.maxY,s.tool != .eraser else{return nil}
            let margin=max(8,s.width/2+3)
            let visible=box.insetBy(dx:-margin,dy:-margin).intersection(rect)
            coverage=coverage.union(visible)
            if s.tool == .arrow {
                let tip=CGRect(x:s.endPoint.x-16,y:top-s.endPoint.y-16,width:32,height:32)
                focus=focus.union(tip.intersection(rect))
            }else{
                focus=focus.union(visible)
            }
        }
        // Validate the entire shaft of an arrow even though its tip identifies
        // the intended object. Never crop a reference spanning multiple apps.
        coverage=coverage.union(focus)
        guard anchor.valid(coverage,top:top,windows:windows,now:now),
              let region=AreaReference.normalized(focus,in:rect) else{return nil}
        self.strokes=strokes;self.anchor=anchor;self.coverage=coverage;self.region=region
    }

    func valid(top:CGFloat,windows:[DiveSurface],now:Double)->Bool {
        anchor.valid(coverage,top:top,windows:windows,now:now)
    }

    /// Bound the token cost regardless of how densely the pointer was sampled.
    /// The outbound image still carries every active path, in drawing order.
    var metadata:[String:Any] {
        let marks=strokes.suffix(12).map{ s -> [String:Any] in
            let r=s.path.boundingBoxOfPath
            let bounds=anchor.normalized(.init(x:r.minX,y:r.maxY))+anchor.normalized(.init(x:r.maxX,y:r.minY))
            var mark:[String:Any]=["tool":s.tool.rawValue,"color":s.color.rawValue,"bounds":bounds]
            if s.tool == .arrow {mark["tip"]=anchor.normalized(s.endPoint)}
            return mark
        }
        return ["count":strokes.count,"marks":marks]
    }

    fileprivate func composite(_ image:CGImage)->CGImage? {
        let w=image.width,h=image.height
        guard let ctx=CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:0,
                                space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else{return nil}
        ctx.draw(image,in:CGRect(x:0,y:0,width:w,height:h))
        let r=anchor.surface.rect
        // Both the source CGImage and the stroke paths use a bottom-left origin.
        let sx=CGFloat(w)/r.width,sy=CGFloat(h)/r.height
        ctx.scaleBy(x:sx,y:sy)
        ctx.translateBy(x:-r.minX,y:r.maxY-anchor.top)
        ctx.setLineCap(.round);ctx.setLineJoin(.round)
        for s in strokes {
            ctx.setLineWidth(max(1.5/min(sx,sy),s.width))
            ctx.setStrokeColor(s.color.color.withAlphaComponent(s.marker ? 0.32:0.82).cgColor)
            ctx.addPath(s.path);ctx.strokePath()
        }
        return ctx.makeImage()
    }
}

extension GuideArtwork {
    static func render(_ source:CGImage,point:CGPoint?,reference:AreaReference?)->CGImage? {
        guard let ink=reference?.ink else{return render(source,point:point,selection:reference?.region)}
        guard ink.anchor.surface==reference?.surface,let marked=ink.composite(source) else{return nil}
        return render(marked,point:point,selection:nil)
    }
}

/// Only strokes whose mouse-down was observed in the current group can become
/// references. Persistent display ink and undo of a previous group stay local.
@MainActor final class InkReferenceTracker {
    private struct Start {let anchor:InkReference.Anchor?}
    private var origin:Start?
    private var lastVisibleID:UUID?
    private var group=[UUID:Start]()
    private(set) var blocked=false
    fileprivate var publishing=false

    func detach() {
        guard !publishing else{return}
        group.removeAll();origin=nil;blocked=false
    }
    func begin(_ point:CGPoint,top:CGFloat,windows:[DiveSurface],now:Double){
        origin=Start(anchor:.init(point:point,top:top,windows:windows,now:now))
    }
    func update(_ strokes:[InkStroke],top:CGFloat,windows:[DiveSurface],now:Double)->InkReference? {
        if let origin,let last=strokes.last,last.id != lastVisibleID {group[last.id]=origin}
        lastVisibleID=strokes.last?.id
        origin=nil
        // Keep a bounded undo history without retaining any stroke image.
        if group.count>500 {
            let visible=Set(strokes.map(\.id))
            group=group.filter{visible.contains($0.key)}
        }
        let pending=strokes.filter{group[$0.id] != nil}
        blocked = !pending.isEmpty
        guard let first=pending.first,let anchor=group[first.id]?.anchor,
              pending.allSatisfy({group[$0.id]?.anchor?.surface==anchor.surface && group[$0.id]?.anchor?.top==top}),
              let reference=InkReference(strokes:pending,anchor:anchor,top:top,windows:windows,now:now) else{return nil}
        blocked=false
        return reference
    }

    fileprivate func publish(_ strokes:[InkStroke],to s:Session) {
        publishing=true
        defer{publishing=false}
        let top=NSScreen.screens.first?.frame.maxY ?? .nan
        let windows=strokes.isEmpty ? []:AreaReference.candidates()
        if let ink=update(strokes,top:top,windows:windows,now:timeNow()) {
            let surface=ink.anchor.surface
            guard let app=NSRunningApplication(processIdentifier:surface.pid),app.activationPolicy == .regular,
                  let name=app.localizedName,!TaskMemory.protectedApp(app.bundleIdentifier ?? "") else{
                blocked=true;s.areaSelection=nil;return
            }
            s.areaSelection=AreaReference(surface:surface,region:ink.region,name:name,created:ink.anchor.created,ink:ink)
        }else if blocked || s.areaSelection?.ink != nil {
            s.areaSelection=nil
        }
    }
}

extension Session {
    func installInkReferences() {
        inkPad.onHandBegin={ [weak self] point in
            guard let self,let top=NSScreen.screens.first?.frame.maxY else{return}
            inkReferences.begin(point,top:top,windows:AreaReference.candidates(),now:timeNow())
        }
        inkPad.onHandChange={ [weak self] strokes in
            guard let self else{return}
            inkReferences.publish(strokes,to:self)
        }
    }

    /// Close the input-capturing surface before a command can issue real clicks.
    /// Only the normal task entry consumes areaSelection, after all preflights.
    func prepareInkReference(provisional:Bool)->Bool {
        if provisional && (inkPad.drawing || inkReferences.blocked || areaSelection?.ink != nil) {return false}
        if inkPad.drawing {inkPad.finish()}
        let ink=areaSelection?.ink
        guard inkReferences.blocked || ink != nil else{return true}
        guard let ink,let top=NSScreen.screens.first?.frame.maxY,
              (selected==0 || selected==ink.anchor.surface.pid),
              ink.valid(top:top,windows:AreaReference.candidates(),now:timeNow()),
              AreaReference.hitTest(ink.coverage,on:ink.anchor.surface) else{
            // Leave the rejection latched. Repeating the command cannot silently
            // revert to a full-window task while unusable ink remains visible.
            recordIssue("The marks no longer identify one visible window. Press Esc to clear, then mark again.",source:"Draw")
            return false
        }
        return true
    }
}
