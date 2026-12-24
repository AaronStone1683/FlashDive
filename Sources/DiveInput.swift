import AppKit
import IOKit
import IOKit.hidsystem

enum DivePointer:String,CaseIterable {
    case system="系统指针",virtual="虚拟指针",hid="HID 移动"
}

@MainActor final class DiveOverlay {
    private var panel:NSPanel?
    func clear(){panel?.orderOut(nil);panel=nil}
    func draw(_ p:CGPoint,text:String) {
        clear()
        let top=NSScreen.screens.first?.frame.height ?? 0
        let center=NSPoint(x:p.x,y:top-p.y)
        guard let screen=NSScreen.screens.first(where:{$0.frame.contains(center)}) else{return}
        let frame=screen.frame
        let box=NSPanel(contentRect:frame,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        box.ignoresMouseEvents=true;box.isOpaque=false;box.backgroundColor = .clear;box.hasShadow=false
        box.level = .statusBar;box.hidesOnDeactivate=false
        box.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle]
        let x=center.x-frame.minX,y=center.y-frame.minY
        let ring=NSView(frame:NSRect(x:x-24,y:y-24,width:48,height:48))
        ring.wantsLayer=true;ring.layer?.cornerRadius=24;ring.layer?.borderWidth=3
        ring.layer?.borderColor=NSColor.systemTeal.cgColor
        ring.layer?.backgroundColor=NSColor.systemTeal.withAlphaComponent(0.18).cgColor
        box.contentView?.addSubview(ring)
        let label=NSTextField(labelWithString:"  "+text+"  ")
        label.font = .systemFont(ofSize:15,weight:.semibold);label.textColor = .white
        label.backgroundColor = .systemIndigo;label.drawsBackground=true;label.sizeToFit()
        label.frame.size.width=min(label.frame.width,frame.width-20)
        label.frame.origin=NSPoint(x:max(10,min(x-label.frame.width/2,frame.width-label.frame.width-10)),y:y<68 ? y+32:y-55)
        box.contentView?.addSubview(label);box.orderFrontRegardless();panel=box
        DispatchQueue.main.asyncAfter(deadline:.now()+2.8){[weak box] in box?.orderOut(nil)}
    }
}

@MainActor struct DiveInput {
    let app:NSRunningApplication
    let pointer:DivePointer
    let session:Session
    let surface:DiveSurface
    var pid:pid_t? {pointer == .virtual ? app.processIdentifier:nil}
    static func send(_ key:UInt16,_ flags:CGEventFlags=[],to pid:pid_t?=nil) {
        for down in [true,false] {
            let event=CGEvent(keyboardEventSource:nil,virtualKey:key,keyDown:down)
            event?.flags=flags;Driver.post(event,to:pid)
        }
    }
    func mouse(_ kind:CGEventType,_ point:CGPoint,right:Bool=false,count:Int=1) {
        if let pid {
            // Direct AppKit delivery needs the receiving window number and
            // a window-relative top-left point. NSEvent takes bottom-left
            // screen coordinates and flips Y when creating its CGEvent.
            guard let primary=NSScreen.screens.first,
                  let type=NSEvent.EventType(rawValue:UInt(kind.rawValue)) else{return}
            let local=CGPoint(x:point.x-surface.rect.minX,y:primary.frame.maxY-(point.y-surface.rect.minY))
            let up=kind == .leftMouseUp || kind == .rightMouseUp
            let event=NSEvent.mouseEvent(with:type,location:local,modifierFlags:[],timestamp:timeNow(),
                                         windowNumber:Int(surface.id),context:nil,eventNumber:count,
                                         clickCount:count,pressure:up ? 0:1)
            Driver.post(event?.cgEvent,to:pid)
            return
        }
        let event=CGEvent(mouseEventSource:nil,mouseType:kind,mouseCursorPosition:point,mouseButton:right ? .right:.left)
        event?.setIntegerValueField(.mouseEventClickState,value:Int64(count))
        Driver.post(event)
    }
    // Optional legacy IOKit path for cursor positioning only. Never request additional privileges.
    func hidMove(_ p:CGPoint)->Bool {
        guard IOHIDCheckAccess(kIOHIDRequestTypePostEvent)==kIOHIDAccessTypeGranted else{return false}
        let service=IOServiceGetMatchingService(kIOMainPortDefault,IOServiceMatching("IOHIDSystem"))
        guard service != 0 else{return false}
        defer{IOObjectRelease(service)}
        var port:io_connect_t=0
        guard IOServiceOpen(service,mach_task_self_,UInt32(kIOHIDParamConnectType),&port)==KERN_SUCCESS else{return false}
        defer{IOServiceClose(port)}
        return IOHIDSetMouseLocation(port,Int32(p.x),Int32(p.y))==KERN_SUCCESS
    }
    // A closable panel can use the popup menu level and have an empty title.
    // Only a positive hit on a menu item may relax the title-bar guard.
    private func menuItem(at p:CGPoint)->Bool {
        guard app.processIdentifier==surface.pid,AXIsProcessTrusted(),(try? surface.verify(p)) != nil else{return false}
        var hit:AXUIElement?
        guard AXUIElementCopyElementAtPosition(DesktopAX(app).root,Float(p.x),Float(p.y),&hit) == .success,
              let hit else{return false}
        AXUIElementSetMessagingTimeout(hit,0.4)
        let role=DesktopAX.string(hit,"AXRole")
        if role=="AXMenuItem" {return true}
        if ["AXStaticText","AXImage"].contains(role),let parent=DesktopAX.child(hit,"AXParent") {
            AXUIElementSetMessagingTimeout(parent,0.4)
            return DesktopAX.string(parent,"AXRole")=="AXMenuItem"
        }
        return false
    }
    func coordinate(_ args:[String],at i:Int,in rect:CGRect)throws->CGPoint {
        guard args.indices.contains(i+1),let x=Int(args[i]),let y=Int(args[i+1]) else{throw Problem("坐标无效。")}
        do {return try WindowAction.point(x,y,in:rect)}
        catch let rejected as DivePointRejected {
            // A menu opened over a menu-level panel is one level higher.
            guard surface.untitled,surface.layer>=Int(NSWindow.Level.popUpMenu.rawValue) else{throw rejected}
            let point=try WindowAction.point(x,y,in:rect,borderless:true)
            guard menuItem(at:point) else{throw rejected}
            return point
        }
    }
    func preflight(_ action:DiveAction,in rect:CGRect)throws {
        guard action.point else{return}
        _=try coordinate(action.args,at:0,in:rect)
        if action.verb == .drag {_=try coordinate(action.args,at:2,in:rect)}
    }
    func dispatch(_ action:DiveAction,state:DiveObservation,windows:DiveWindows,label:String?=nil)async throws {
        let a=action.args
        try windows.validate(state)
        // Native sheets can be hosted by a separate view service. Addressing
        // the editor PID directly leaves the sheet's field unchanged.
        let keyboardPID:pid_t? = windows.isChild || surface.layer>0 ? nil:app.processIdentifier
        if action.verb == .press,let key=DiveAction.keys[a[0]] {
            Self.send(key,to:keyboardPID);return
        }
        if action.verb == .hotkey,let key=DiveAction.shortcuts[a[0]] {
            var flags:CGEventFlags = .maskCommand
            if a[0].contains("shift") {flags.insert(.maskShift)}
            if a[0].contains("alt") {flags.insert(.maskAlternate)}
            Self.send(key,flags,to:keyboardPID);return
        }
        if action.verb == .type || action.verb == .paste {
            Driver.type(a[0],to:keyboardPID);return
        }
        guard action.point else{throw Problem("坐标动作需要开启窗口画面。")}
        func point(_ i:Int)throws->CGPoint {
            let p=try coordinate(a,at:i,in:state.rect)
            session.avoidBar(p)
            try windows.validate(state,near:p)
            return p
        }
        if action.verb == .drag {_=try coordinate(a,at:2,in:state.rect)}
        let p=try point(0)
        switch action.verb {
        case .canvas:session.overlay.draw(p,text:a[2]);return
        case .click:
            // Hover-driven menus establish the active item on mouseMoved.
            if pointer != .virtual {
                mouse(.mouseMoved,p)
                try await Task.sleep(for:.milliseconds(65))
                try Task.checkCancellation()
                do {try windows.validate(state,near:p)}
                catch VisualMiss.pixels {
                    // A highlight alone is safe only if the unique visible label
                    // still resolves to this point in a fresh, validated frame.
                    guard let label else{throw VisualMiss.pixels}
                    let hovered=try await windows.observe()
                    guard hovered.surface==state.surface,
                          let same=try DiveAction.locate(label,in:await recognize(hovered.shot.image)),
                          action.isNearbyClick(same) else{throw VisualMiss.changed}
                    try Task.checkCancellation()
                    try windows.validate(hovered,near:p)
                }
            }
            let right=a.last=="right"
            for n in 1...(a.last=="double" ? 2:1) {
                mouse(right ? .rightMouseDown:.leftMouseDown,p,right:right,count:n)
                mouse(right ? .rightMouseUp:.leftMouseUp,p,right:right,count:n)
            }
        case .move:
            if pointer != .virtual && (pointer != .hid || !hidMove(p)){mouse(.mouseMoved,p)}
        case .scroll:Driver.scroll(-90*(Int(a[2]) ?? 0),at:p,to:pid)
        case .drag:
            let end=try point(2)
            let path=(1...16).map { step in
                let t=CGFloat(step)/16
                return CGPoint(x:p.x+(end.x-p.x)*t,y:p.y+(end.y-p.y)*t)
            }
            // Reject an obstructed path before a down/up pair can act as a click.
            for next in path {try surface.verify(next)}
            try windows.validate(state,near:p)
            var last=p
            mouse(.leftMouseDown,p)
            defer{mouse(.leftMouseUp,last)}
            for next in path {
                try await Task.sleep(for:.milliseconds(12))
                // A mouse-down may create a click-through drag preview. Keep
                // the original window pinned until mouse-up, even on panels.
                try DiveWindows.foreground(app)
                guard windows.current==surface,DiveSurface.visible(app,panels:true).contains(surface) else{
                    throw Problem("拖动期间窗口发生变化，已松开鼠标。")
                }
                do{try surface.verify(next)}catch{throw Problem("拖动路径被遮挡，已松开鼠标。")}
                mouse(.leftMouseDragged,next);last=next
            }
        default:throw Problem("未实现的指针动作。")
        }
        session.showMark(p)
    }
}
