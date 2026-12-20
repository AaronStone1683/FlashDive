import AppKit
import SwiftUI

enum InkTool:String, CaseIterable {
    case pen, marker, arrow, ellipse, box, eraser
    var symbol:String {
        switch self {
        case .pen:return "pencil.tip"
        case .marker:return "highlighter"
        case .arrow:return "arrow.up.right"
        case .ellipse:return "circle"
        case .box:return "rectangle"
        case .eraser:return "eraser"
        }
    }
}
enum InkColor:String, CaseIterable {
    case coral, amber, green, blue, violet, white
    var color:NSColor {
        let rgb:Int
        switch self {
        case .coral:rgb=0xff4935
        case .amber:rgb=0xffc423
        case .green:rgb=0x16cf90
        case .blue:rgb=0x338bff
        case .violet:rgb=0xae68ff
        case .white:rgb=0xffffff
        }
        return NSColor(srgbRed:CGFloat(rgb>>16)/255,green:CGFloat((rgb>>8)&255)/255,blue:CGFloat(rgb&255)/255,alpha:1)
    }
}

/// Immutable strokes use AppKit screen points, including negative display origins.
struct InkStroke:Identifiable {
    let id=UUID()
    let tool:InkTool
    let endPoint:CGPoint
    let path:CGPath
    let color:InkColor
    let width:CGFloat
    let marker:Bool
    var illustration:InkIllustration?
    init(path:CGPath,color:InkColor,illustration:InkIllustration?=nil) {
        self.tool = .pen;self.color=color;self.width=3.8;self.path=path
        self.illustration=illustration;marker=false;endPoint=path.currentPoint
    }
    var extent:CGRect {path.boundingBoxOfPath.insetBy(dx:-width-3,dy:-width-3)}
    func touches(_ p:CGPoint)->Bool {
        extent.insetBy(dx:-9,dy:-9).contains(p) &&
        path.copy(strokingWithWidth:width+18,lineCap:.round,lineJoin:.round,miterLimit:1).contains(p)
    }

    init(_ tool:InkTool,_ color:InkColor,_ thickness:CGFloat,_ points:[CGPoint],encloseTarget:Bool=false) {
        self.tool=tool
        endPoint=points.last ?? .zero
        self.color=color
        marker=tool == .marker
        width=marker ? thickness*5:thickness
        let line=CGMutablePath()
        let a=points.first ?? .zero,b=points.last ?? a
        let box=CGRect(x:min(a.x,b.x),y:min(a.y,b.y),width:abs(a.x-b.x),height:abs(a.y-b.y))
        line.move(to:a)
        switch tool {
        case .box:line.addRoundedRect(in:box,cornerWidth:min(6,box.width/2),cornerHeight:min(6,box.height/2))
        case .ellipse:
            // The model reports a target rectangle. A directly inscribed oval
            // cuts through its corners. Use round ends for long runs of text.
            if !encloseTarget {line.addEllipse(in:box)}
            else if max(box.width,box.height)>2.5*min(box.width,box.height) {
                let pad=min(box.width,box.height)*0.5+5
                let outline=box.insetBy(dx:box.width>box.height ? -pad:-6,dy:box.height>box.width ? -pad:-6)
                let r=min(outline.width,outline.height)/2
                line.addRoundedRect(in:outline,cornerWidth:r,cornerHeight:r)
            }else{
                let gap=(sqrt(CGFloat(2))-1)/2
                line.addEllipse(in:box.insetBy(dx:-box.width*gap-4,dy:-box.height*gap-4))
            }
        case .arrow:
            let angle=atan2(b.y-a.y,b.x-a.x)
            let len=min(hypot(box.width,box.height)*0.44,max(14,width*4))
            line.addLine(to:b)
            for offset:CGFloat in [-0.52,0.52] {
                line.move(to:b)
                line.addLine(to:CGPoint(x:b.x-len*cos(angle+offset),y:b.y-len*sin(angle+offset)))
            }
        case .pen,.marker,.eraser:
            for (u,v) in zip(points,points.dropFirst()) {
                line.addQuadCurve(to:CGPoint(x:(u.x+v.x)/2,y:(u.y+v.y)/2),control:u)
            }
            line.addLine(to:points.count<=1 ? CGPoint(x:a.x+0.01,y:a.y):b)
        }
        path=line
    }
}

@MainActor private final class InkPanel:NSPanel {
    override var canBecomeKey:Bool {!ignoresMouseEvents}
    override var canBecomeMain:Bool {false}
}

@MainActor final class InkSurface:NSView {
    weak var ink:ScreenInk?
    override var acceptsFirstResponder:Bool {true}
    override func acceptsFirstMouse(for event:NSEvent?)->Bool {true}
    override func resetCursorRects() {if ink?.drawing==true {addCursorRect(bounds,cursor:.crosshair)}}
    private func point(_ event:NSEvent)->CGPoint {
        event.window?.convertPoint(toScreen:event.locationInWindow) ?? NSEvent.mouseLocation
    }
    override func mouseDown(with event:NSEvent){ink?.begin(point(event))}
    override func mouseDragged(with event:NSEvent){ink?.extend(point(event))}
    override func mouseUp(with event:NSEvent){ink?.extend(point(event));ink?.end()}
    override func rightMouseDown(with event:NSEvent){ink?.finish()}
    private var gpu:MetalInk?
    private var snapshot=InkFrame()
    private var fills=[UUID:CALayer]()
    private func renderFills(_ snapshot:InkFrame,in frame:CGRect) {
        guard let layer,let gpu else{return}
        CATransaction.begin();CATransaction.setDisableActions(true)
        defer{CATransaction.commit()}
        var keep=Set<UUID>()
        for item in snapshot.layers where item.fill>0 {
            guard let artwork=item.stroke.illustration,frame.intersects(artwork.frame) else{continue}
            let id=item.stroke.id
            keep.insert(id)
            let child=fills[id] ?? CALayer()
            if child.superlayer==nil {
                child.contents=artwork.image
                child.frame=artwork.frame.offsetBy(dx:-frame.minX,dy:-frame.minY)
                layer.insertSublayer(child,below:gpu.layer)
                fills[id]=child
            }
            child.opacity=Float(item.opacity*item.fill)
        }
        for (id,child) in fills where !keep.contains(id) {child.removeFromSuperlayer();fills.removeValue(forKey:id)}
    }
    var usesMetal:Bool {gpu != nil}

    func installRenderer(){
        guard let gpu=MetalInk() else{return}
        self.gpu=gpu
        let host=CALayer()
        gpu.layer.frame=bounds
        gpu.layer.autoresizingMask=[.layerWidthSizable,.layerHeightSizable]
        host.frame=bounds;host.addSublayer(gpu.layer)
        layer=host
        wantsLayer=true
    }
    func paint(_ frame:InkFrame,dirty:CGRect?) {
        guard let window else{return}
        if let gpu {
            renderFills(frame,in:window.frame)
            if gpu.draw(frame,frame:window.frame,scale:window.backingScaleFactor){return}
            // A driver or drawable allocation failure must not leave an
            // invisible, input-blocking panel in front of the user's apps.
            self.gpu=nil
            wantsLayer=false
            layer=nil
            needsDisplay=true
        }
        snapshot=frame
        if let dirty {
            setNeedsDisplay(dirty.offsetBy(dx:-window.frame.minX,dy:-window.frame.minY))
        }else{needsDisplay=true}
    }
    override func draw(_ dirtyRect:NSRect){
        guard gpu==nil,let window,let ctx=NSGraphicsContext.current?.cgContext else{return}
        let origin=window.frame.origin
        ctx.clear(dirtyRect)
        if snapshot.interactive {ctx.setFillColor(CGColor(gray:0,alpha:0.012));ctx.fill(dirtyRect)}
        ctx.saveGState()
        ctx.translateBy(x:-origin.x,y:-origin.y)
        ctx.setShouldAntialias(true);ctx.setLineCap(.round);ctx.setLineJoin(.round)
        let area=dirtyRect.offsetBy(dx:origin.x,dy:origin.y)
        for item in snapshot.layers {
            let stroke=item.stroke
            guard area.intersects(stroke.extent) else{continue}
            if let art=stroke.illustration,item.fill>0 {
                ctx.saveGState();ctx.setAlpha(item.fill*item.opacity)
                ctx.draw(art.image,in:art.frame);ctx.restoreGState()
                if item.fill>=1 {continue}
            }
            ctx.setStrokeColor(stroke.color.color.withAlphaComponent(item.opacity*(1-item.fill)*(stroke.marker ? 0.38:1)).cgColor)
            ctx.setLineWidth(stroke.width)
            ctx.addPath(item.partial ?? stroke.path);ctx.strokePath()
        }
        InkNib.draw(snapshot,in:ctx)
        ctx.restoreGState()
    }
}

@MainActor final class ScreenInk:ObservableObject {
    @Published private(set) var drawing=false
    @Published private(set) var hasInk=false
    @Published var tool=InkTool.pen
    @Published var color=InkColor.coral
    @Published var width:CGFloat=4
    @Published private(set) var revision=0
    private(set) var strokes=[InkStroke]()
    var onReset:(()->Void)?
    var onHandBegin:((CGPoint)->Void)?
    var onHandChange:(([InkStroke])->Void)?
    private var playback=InkPlayback()
    private var anchor:DiveSurface?
    private var link:CADisplayLink?
    var guides:[InkStroke] {playback.strokes}
    var remaining:TimeInterval {playback.remaining(at:CACurrentMediaTime())}
    var isAnimating:Bool {playback.active(at:CACurrentMediaTime())}
    var usesMetal:Bool {!boards.isEmpty && boards.allSatisfy(\.usesMetal)}
    private(set) var preview:InkStroke?
    private var points=[CGPoint]()
    private var past=[[InkStroke]](),future=[[InkStroke]]()
    private var beforeErase:[InkStroke]?
    private var expiry:Task<Void,Never>?
    private var monitor:Any?
    private weak var bar:NSWindow?
    private var restoreBar=false
    private var originalLevel=NSWindow.Level.floating
    private var surfaces=[NSPanel]()
    private var palette:NSPanel?
    var isStroking:Bool {!points.isEmpty}
    var canUndo:Bool {!past.isEmpty}
    var canRedo:Bool {!future.isEmpty}
    var isClickThrough:Bool {surfaces.allSatisfy(\.ignoresMouseEvents)}
    var boards:[InkSurface] {surfaces.compactMap{$0.contentView as? InkSurface}}
    var toolbar:NSPanel? {palette}

    private func redraw(_ rect:CGRect?=nil,at time:TimeInterval=CACurrentMediaTime()){
        var frame=InkFrame(layers:strokes.map{.init(stroke:$0)},interactive:drawing)
        playback.render(into:&frame,at:time)
        if let preview {frame.layers.append(.init(stroke:preview))}
        for view in boards {view.paint(frame,dirty:rect)}
    }
    private func syncAnimation(at time:TimeInterval=CACurrentMediaTime()){
        guard playback.active(at:time) else{link?.invalidate();link=nil;return}
        guard link==nil,let window=surfaces.first else{return}
        let display=window.displayLink(target:self,selector:#selector(animate(_:)))
        display.preferredFrameRateRange=CAFrameRateRange(minimum:30,maximum:60,preferred:60)
        display.add(to:.main,forMode:.common)
        link=display
    }
    @objc private func animate(_ sender:CADisplayLink) {
        // Decide whether to park the display link at the exact timestamp
        // rendered. Sampling after GPU submission can miss the final frame.
        let now=CACurrentMediaTime()
        redraw(at:now)
        syncAnimation(at:now)
    }
    private func changed(hand:Bool=false){
        revision+=1
        hasInk = !strokes.isEmpty || !playback.isEmpty
        if hand {onHandChange?(strokes)}
        let now=CACurrentMediaTime()
        redraw(at:now)
        syncAnimation(at:now)
    }
    func begin(_ p:CGPoint) {
        guard drawing else{return}
        end()
        if tool != .eraser {onHandBegin?(p)}
        playback.hold(true,at:CACurrentMediaTime());syncAnimation()
        points=[p]
        if tool == .eraser {beforeErase=strokes;erase(p);redraw();return}
        preview=InkStroke(tool,color,width,points)
        redraw(preview?.extent)
    }
    func extend(_ p:CGPoint) {
        guard drawing,let last=points.last,hypot(p.x-last.x,p.y-last.y)>0.5 else{return}
        if beforeErase != nil {
            let count=strokes.count
            let distance=hypot(p.x-last.x,p.y-last.y)
            let steps=min(256,Int(distance/7)+1)
            for i in 1...steps {
                let f=CGFloat(i)/CGFloat(steps)
                erase(CGPoint(x:last.x+(p.x-last.x)*f,y:last.y+(p.y-last.y)*f))
            }
            if count != strokes.count {redraw()}
            points=[p];return
        }
        let old=preview?.extent ?? .null
        if tool == .pen || tool == .marker {
            if points.count>=4096 {end();begin(last)}
            points.append(p)
        }else{points=[points[0],p]}
        preview=InkStroke(tool,color,width,points)
        redraw(old.union(preview?.extent ?? .null))
    }
    private func erase(_ point:CGPoint){
        strokes.removeAll{$0.touches(point)}
    }
    func end(){
        guard !points.isEmpty else{return}
        defer {
            points=[];preview=nil;beforeErase=nil
            playback.hold(false,at:CACurrentMediaTime())
            changed(hand:true)
        }
        if let old=beforeErase {
            if old.count != strokes.count {checkpoint(old)}
        }else if let preview,!preview.path.boundingBoxOfPath.isNull {
            checkpoint(strokes)
            strokes.append(preview)
            if strokes.count>400 {strokes.removeFirst()}
        }
    }
    private func checkpoint(_ previous:[InkStroke]){
        past.append(previous)
        if past.count>60 {past.removeFirst()}
        future.removeAll()
    }
    func undo(){end();guard let old=past.popLast() else{return};future.append(strokes);strokes=old;changed(hand:true)}
    func redo(){end();guard let next=future.popLast() else{return};past.append(strokes);strokes=next;changed(hand:true)}
    func clear(){
        end()
        if !strokes.isEmpty {checkpoint(strokes)}
        strokes=[];onHandChange?([]);onReset?();clearGuides()
    }
    func clearGuides(){
        expiry?.cancel();expiry=nil;anchor=nil
        playback=InkPlayback()
        changed()
        if !drawing && !hasInk {removePanels()}
    }
    func reset(){
        points=[];preview=nil;beforeErase=nil
        past=[];future=[];strokes=[];onHandChange?([]);onReset?()
        clearGuides()
        if drawing {finish()}
    }
    private func prepare(){
        guard surfaces.isEmpty else{return}
        for screen in NSScreen.screens {
            let panel=InkPanel(contentRect:screen.frame,styleMask:.borderless,backing:.buffered,defer:false)
            panel.isOpaque=false;panel.backgroundColor = .clear;panel.hasShadow=false
            panel.ignoresMouseEvents=true;panel.level = .statusBar
            panel.hidesOnDeactivate=false;panel.isReleasedWhenClosed=false
            panel.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary,.stationary,.ignoresCycle]
            let view=InkSurface(frame:CGRect(origin:.zero,size:screen.frame.size));view.ink=self;view.installRenderer()
            panel.contentView=view;panel.orderFrontRegardless();surfaces.append(panel)
        }
        monitor=NSEvent.addGlobalMonitorForEvents(matching:.keyDown) { [weak self] event in
            guard event.keyCode==53 else{return}
            Task { @MainActor in self?.reset() }
        }
    }
    private func removePanels(){
        if let monitor {NSEvent.removeMonitor(monitor);self.monitor=nil}
        surfaces.forEach{$0.orderOut(nil)}
        surfaces=[]
    }
    func start(_ window:NSWindow){
        guard !drawing,let display=window.screen ?? NSScreen.main else{return}
        bar=window;restoreBar=window.isVisible
        originalLevel=window.level
        drawing=true;prepare()
        NSApp.activate(ignoringOtherApps:true)
        for panel in surfaces {
            panel.level = .screenSaver
            panel.ignoresMouseEvents=false
            panel.contentView.map{panel.invalidateCursorRects(for:$0)}
            panel.orderFrontRegardless()
        }
        redraw()
        let focus=surfaces.first{$0.screen==display} ?? surfaces.first
        focus?.makeKeyAndOrderFront(nil);focus?.makeFirstResponder(focus?.contentView)
        window.level = NSWindow.Level(rawValue:NSWindow.Level.screenSaver.rawValue+1)
        window.orderFrontRegardless()
        let tools=NSHostingView(rootView:InkToolbar(ink:self))
        let size=tools.fittingSize
        let area=display.visibleFrame
        var frame=CGRect(x:round(area.midX-size.width/2),y:area.maxY-size.height-24,width:size.width,height:size.height)
        if window.frame.insetBy(dx:-12,dy:-12).intersects(frame) {
            frame.origin.y=max(area.minY+8,window.frame.minY-size.height-16)
        }
        let panel=NSPanel(contentRect:frame,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        panel.backgroundColor = .clear;panel.isOpaque=false;panel.hasShadow=true;panel.hidesOnDeactivate=false
        panel.isReleasedWhenClosed=false;panel.isMovableByWindowBackground=true
        panel.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle]
        panel.level=NSWindow.Level(rawValue:NSWindow.Level.screenSaver.rawValue+2)
        panel.contentView=tools;panel.orderFrontRegardless();palette=panel
    }
    func finish(){
        guard drawing else{return}
        end();drawing=false
        palette?.orderOut(nil);palette=nil
        for panel in surfaces {
            panel.ignoresMouseEvents=true;panel.level = .statusBar
            panel.contentView.map{panel.invalidateCursorRects(for:$0)}
        }
        if !hasInk {removePanels()}else{redraw()}
        bar?.level=originalLevel
        if !restoreBar {bar?.orderOut(nil)}
        else if NSApp.isActive {bar?.makeKeyAndOrderFront(nil)}
        restoreBar=false;bar=nil
    }
    func show(_ annotations:[InkStroke],surface:DiveSurface){
        clearGuides()
        for stroke in annotations {append(stroke,surface:surface)}
    }

    func append(_ stroke:InkStroke,surface:DiveSurface,ttl:Double=12) {
        if let anchor,anchor != surface {clearGuides()}
        guard guides.count<128 else{return}
        prepare()
        anchor=surface
        let now=CACurrentMediaTime()
        if !points.isEmpty {playback.hold(true,at:now)}
        playback.append(stroke,ttl:ttl,at:now,reduceMotion:NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        changed()
        if expiry==nil {
            expiry=Task { [weak self] in
                while !Task.isCancelled {
                    do{try await Task.sleep(for:.milliseconds(180))}catch{return}
                    guard let self,!Task.isCancelled else{return}
                    guard InkRequest.front()==self.anchor else{self.clearGuides();return}
                    let oldCount=self.guides.count
                    self.playback.prune(at:CACurrentMediaTime())
                    if self.playback.isEmpty {self.clearGuides();return}
                    if oldCount != self.guides.count {self.changed()}
                    else {self.syncAnimation()}
                }
            }
        }
    }
}

extension Session {
    func toggleInk(){
        if inkPad.drawing {inkPad.finish();return}
        guard simpleHome,!running,areaPicker==nil,let window,window.attachedSheet==nil,
              (window as? DiveWindow)?.editor?.hasMarkedText() != true else{return}
        overlay.clear()
        inkPad.start(window)
    }
}
