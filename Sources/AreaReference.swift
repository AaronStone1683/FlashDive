import AppKit

/// A single-use reference to a region of one existing app window. No desktop
/// screenshot, cropped image, AX tree or accessibility labels are retained.
struct AreaReference {
    let surface:DiveSurface
    let region:CGRect
    let name:String
    let created:Double
    var ink:InkReference?=nil
    var coordinates:[Int] {[region.minX,region.minY,region.maxX,region.maxY].map{Int($0.rounded())}}
    static func normalized(_ box:CGRect,in surface:CGRect)->CGRect? {
        guard box.width>=10,box.height>=10,surface.width>0,surface.height>0,surface.contains(box) else{return nil}
        return CGRect(x:(box.minX-surface.minX)*1000/surface.width,y:(box.minY-surface.minY)*1000/surface.height,
                      width:box.width*1000/surface.width,height:box.height*1000/surface.height)
    }
    // Display-sized utility layers can have transparent, click-through pixels.
    // Keep real windows, menus and partial panels in the geometry check. At
    // submission also hit-test the uncovered window through WindowServer.
    @MainActor static func candidates()->[DiveSurface] {
        guard let top=NSScreen.screens.first?.frame.maxY else{return []}
        let displays=NSScreen.screens.map{CGRect(x:$0.frame.minX,y:top-$0.frame.maxY,width:$0.frame.width,height:$0.frame.height)}
        return windowList().compactMap(DiveSurface.init).filter { surface in
            surface.layer==0 || !displays.contains(where:{surface.rect.insetBy(dx:-1,dy:-1).contains($0)})
        }
    }
    @MainActor static func hitTest(_ rect:CGRect,on surface:DiveSurface)->Bool {
        for fx:CGFloat in [0.05,0.5,0.95] {
            for fy:CGFloat in [0.05,0.5,0.95] {
                let point=CGPoint(x:rect.minX+rect.width*fx,y:rect.minY+rect.height*fy)
                do {try surface.verify(point)}catch{return false}
            }
        }
        return true
    }
    static func resolve(_ rect:CGRect,among windows:[DiveSurface],excluding pid:pid_t)->DiveSurface? {
        // A partially covering panel must not silently redirect to a window behind it.
        // The WindowServer cursor may appear as a standalone surface at the
        // drag endpoint. It neither receives events nor hides app content.
        let cursor=Int(CGWindowLevelForKey(.cursorWindow))
        guard let top=windows.first(where:{$0.pid != pid && $0.layer>=0 && $0.layer != cursor && $0.rect.intersects(rect)}),
              top.layer==0,top.rect.contains(rect) else{return nil}
        return top
    }
}

@MainActor private final class AreaPanel:NSPanel {
    override var canBecomeKey:Bool {true}
    override var canBecomeMain:Bool {false}
}
@MainActor private final class AreaView:NSView {
    weak var picker:AreaPicker?
    private var start:CGPoint?
    private var box:CGRect?
    override var acceptsFirstResponder:Bool {true}
    override func resetCursorRects(){addCursorRect(bounds,cursor:.crosshair)}
    override func acceptsFirstMouse(for event:NSEvent?)->Bool {true}
    override func mouseDown(with e:NSEvent){start=convert(e.locationInWindow,from:nil)}
    override func mouseDragged(with e:NSEvent) {
        guard let start else{return}
        let end=convert(e.locationInWindow,from:nil)
        box=CGRect(x:min(start.x,end.x),y:min(start.y,end.y),
                   width:abs(start.x-end.x),height:abs(start.y-end.y)).intersection(bounds)
        needsDisplay=true
    }
    override func mouseUp(with e:NSEvent) {
        mouseDragged(with:e)
        guard let box,let window,let primary=NSScreen.screens.first else{picker?.finish();return}
        let screen=window.convertToScreen(convert(box,to:nil))
        picker?.finish(CGRect(x:screen.minX,y:primary.frame.maxY-screen.maxY,width:screen.width,height:screen.height))
    }
    override func rightMouseDown(with e:NSEvent){picker?.finish()}
    override func keyDown(with e:NSEvent){if e.keyCode==53 {picker?.finish()}}
    override func draw(_ dirtyRect:NSRect){
        NSColor.black.withAlphaComponent(0.26).setFill();bounds.fill()
        if let box,!box.isEmpty {
            NSColor.clear.setFill();box.fill(using:.copy)
            let border=NSBezierPath(roundedRect:box,xRadius:4,yRadius:4)
            NSColor.systemBlue.setStroke();border.lineWidth=2;border.stroke()
        } else {
            let message="Drag inside one window    ·    Esc to cancel" as NSString
            let attributes:[NSAttributedString.Key:Any]=[.font:NSFont.systemFont(ofSize:14,weight:.medium),.foregroundColor:NSColor.white]
            let size=message.size(withAttributes:attributes)
            let rect=CGRect(x:bounds.midX-size.width/2,y:bounds.maxY-88,width:size.width,height:size.height)
            NSColor.black.withAlphaComponent(0.75).setFill()
            NSBezierPath(roundedRect:rect.insetBy(dx:-16,dy:-9),xRadius:18,yRadius:18).fill()
            message.draw(in:rect,withAttributes:attributes)
        }
    }
}

@MainActor final class AreaPicker {
    private weak var session:Session?
    private var panels=[NSPanel]()
    private var timeout:Task<Void,Never>?
    init(_ session:Session){self.session=session}
    func start(){
        guard let s=session else{return}
        s.window?.orderOut(nil)
        for screen in NSScreen.screens {
            let p=AreaPanel(contentRect:screen.frame,styleMask:[.borderless],backing:.buffered,defer:false)
            p.isOpaque=false;p.backgroundColor = .clear;p.level = .screenSaver
            p.hasShadow=false;p.hidesOnDeactivate=false;p.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary]
            let v=AreaView(frame:CGRect(origin:.zero,size:screen.frame.size))
            v.picker=self;p.contentView=v;panels.append(p)
            p.makeKeyAndOrderFront(nil);p.makeFirstResponder(v)
        }
        timeout=Task { [weak self] in
            do{try await Task.sleep(for:.seconds(40));self?.finish()}catch{}
        }
    }
    func finish(_ box:CGRect?=nil) {
        timeout?.cancel();timeout=nil
        panels.forEach{$0.orderOut(nil)};panels.removeAll()
        guard let s=session,s.areaPicker===self else{return}
        s.areaPicker=nil
        defer {
            s.window?.makeKeyAndOrderFront(nil)
            if let editor=(s.window as? DiveWindow)?.editor {s.window?.makeFirstResponder(editor)}
        }
        guard let box else{return}
        let windows=AreaReference.candidates()
        guard let surface=AreaReference.resolve(box,among:windows,excluding:getpid()),AreaReference.hitTest(box,on:surface),
              let app=NSRunningApplication(processIdentifier:surface.pid),app.activationPolicy == .regular,
              let name=app.localizedName,DiveSurface.visible(app).first==surface,
              let normalized=AreaReference.normalized(box,in:surface.rect) else{
            s.recordIssue("Select an unobstructed area inside a single foreground window.",source:"Area")
            return
        }
        s.selected=0
        s.areaSelection=AreaReference(surface:surface,region:normalized,name:name,created:timeNow())
        s.status(Session.prompt)
    }
}

extension Session {
    func selectArea(){
        guard simpleHome,!busy,areaPicker==nil else{return}
        liveSpeech.stop()
        areaSelection=nil
        let picker=AreaPicker(self)
        areaPicker=picker
        picker.start()
    }
}
