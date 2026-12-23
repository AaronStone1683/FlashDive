import AppKit

/// AX identity for one dispatch or short sequence. A later decision must bind
/// again; the previous identity is only a comparison, never authorization.
@MainActor struct ChunkTarget {
    private let window: AXUIElement
    private let element: AXUIElement
    private let role: String
    private let name: String
    private let surface: DiveSurface
    private let point: CGPoint?
    private let includesSpace: Bool

    init(_ plan:ActionChunk, action:DiveAction, state:DiveObservation, app:NSRunningApplication) throws {
        try self.init(kind:plan.kind,space:plan.actions.last?.row=="press,space",action:action,state:state,app:app)
    }

    init(control:ControlDecision.Kind,action:DiveAction,state:DiveObservation,app:NSRunningApplication)throws {
        // Avoid a full window/ancestry walk on every ordinary point click.
        // This prefilter never grants a repeat: binding below checks the hit again.
        if control == .adjustment {
            let button=try Self.button(at:Self.location(action,state))
            let role=DesktopAX.string(button,"AXRole")
            guard role=="AXButton" else{throw ChunkRefusal(.notButton,role:role)}
            try ChunkRefusal.checkAdjustment(role:role,enabled:DesktopAX.get(button,"AXEnabled") as? Bool==true,
                                              name:Self.label(button))
        }
        try self.init(kind:control == .space ? .arrows:.adjustment,space:control == .space,action:action,state:state,app:app)
    }

    private static func location(_ action:DiveAction,_ state:DiveObservation)throws->CGPoint {
        guard action.args.count==2,let x=Int(action.args[0]),let y=Int(action.args[1]),
              let p=try? WindowAction.point(x,y,in:state.rect) else{throw ChunkRefusal(.invalidPoint)}
        return p
    }

    func sameIdentity(as old:Self)->Bool {
        surface==old.surface && CFEqual(window,old.window) && CFEqual(element,old.element) &&
            role==old.role && name==old.name && point==old.point && includesSpace==old.includesSpace
    }

    private init(kind:ActionChunk.Kind,space:Bool,action:DiveAction,state:DiveObservation,app:NSRunningApplication)throws {
        let ax=DesktopAX(app)
        guard state.surface.pid==app.processIdentifier else{throw ChunkRefusal(.wrongProcess)}
        guard state.surface.layer==0 else{throw ChunkRefusal(.notMainLayer)}
        let window=try Self.child(ax.root,"AXFocusedWindow",.noWindow)
        guard let frame=try? ClickMap.rect(window) else{throw ChunkRefusal(.noFrame)}
        guard BrowserWindowSelection.matches(frame,state.rect) else{throw ChunkRefusal(.frameMismatch)}
        let ids=WindowFrames.ids(state.surface.pid,matching:frame)
        guard !ids.isEmpty else{throw ChunkRefusal(.windowMissing)}
        guard ids.count==1 else{throw ChunkRefusal(.windowAmbiguous)}
        guard ids.first==state.surface.id else{throw ChunkRefusal(.windowMismatch)}
        self.window=window;surface=state.surface
        includesSpace=space
        switch kind {
        case .arrows:
            element=try Self.child(ax.root,"AXFocusedUIElement",.noFocus);point=nil;name=""
        case .adjustment:
            let p=try Self.location(action,state)
            let button=try Self.button(at:p)
            element=button;point=p;name=Self.label(button)
        case .single:throw Problem("单步不是连发。")
        }
        role=DesktopAX.string(element,"AXRole")
        guard !role.isEmpty else{throw ChunkRefusal(.noRole)}
        try validate(app)
    }

    private static func child(_ node:AXUIElement,_ attribute:String,_ failure:ChunkRefusal.Code,role:String="")throws->AXUIElement {
        var value:CFTypeRef?
        let status=AXUIElementCopyAttributeValue(node,attribute as CFString,&value)
        guard status == .success,let value,CFGetTypeID(value)==AXUIElementGetTypeID() else{
            throw ChunkRefusal(failure,role:role,axStatus:status.rawValue)
        }
        return value as! AXUIElement
    }
    private static func button(at point:CGPoint)throws->AXUIElement {
        var hit:AXUIElement?
        let status=AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(),Float(point.x),Float(point.y),&hit)
        guard status == .success,let hit else{throw ChunkRefusal(.hitMissing,axStatus:status.rawValue)}
        if DesktopAX.string(hit,"AXRole")=="AXStaticText" {return try child(hit,"AXParent",.noParent,role:"AXStaticText")}
        return hit
    }
    private static func label(_ button:AXUIElement)->String {
        let names=Set(["AXTitle","AXDescription"].map{DesktopAX.string(button,$0).clean.lowercased()}.filter{!$0.isEmpty})
        return names.count==1 ? names.first! : ""
    }
    func validate(_ app:NSRunningApplication)throws {
        let ax=DesktopAX(app)
        var pid:pid_t=0
        guard app.processIdentifier==surface.pid else{throw ChunkRefusal(.wrongProcess,role:role)}
        let status=AXUIElementGetPid(element,&pid)
        guard status == .success else{throw ChunkRefusal(.noElementPID,role:role,axStatus:status.rawValue)}
        guard pid==surface.pid else{throw ChunkRefusal(.elementPID,role:role)}
        let current=try Self.child(ax.root,"AXFocusedWindow",.noWindow,role:role)
        guard CFEqual(window,current) else{throw ChunkRefusal(.windowChanged,role:role)}
        guard DesktopAX.get(window,"AXModal") as? Bool != true else{throw ChunkRefusal(.modal,role:role)}
        guard DesktopAX.get(element,"AXProtectedContent") as? Bool != true else{throw ChunkRefusal(.protectedContent,role:role)}
        guard DesktopAX.string(element,"AXRole")==role else{throw ChunkRefusal(.roleChanged,role:role)}
        let owner=try Self.child(element,"AXWindow",.noOwner,role:role)
        guard CFEqual(owner,window) else{throw ChunkRefusal(.ownerChanged,role:role)}
        if let point {
            try ChunkRefusal.checkAdjustment(role:role,enabled:DesktopAX.get(element,"AXEnabled") as? Bool==true,name:name)
            guard Self.label(element)==name else{throw ChunkRefusal(.labelChanged,role:role)}
            guard CFEqual(try Self.button(at:point),element) else{throw ChunkRefusal(.hitChanged,role:role)}
            do {try surface.verify(point)}catch{throw ChunkRefusal(.covered,role:role)}
        } else {
            let focus=try Self.child(ax.root,"AXFocusedUIElement",.noFocus,role:role)
            guard CFEqual(focus,element) else{throw ChunkRefusal(.focusChanged,role:role)}
            try ChunkRefusal.checkKeyboard(role:role,space:includesSpace)
            if includesSpace {
                guard DesktopAX.get(element,"AXEnabled") as? Bool != false else{throw ChunkRefusal(.disabled,role:role)}
                guard DesktopAX.get(element,"AXEditable") as? Bool != true else{throw ChunkRefusal(.keyboardRole,role:role)}
            }
        }
        var node=element
        for _ in 0..<32 {
            if CFEqual(node,window) {return}
            guard DesktopAX.get(node,"AXModal") as? Bool != true else{throw ChunkRefusal(.modal,role:role)}
            guard !["AXDialog","AXSystemDialog","AXAlertDialog"].contains(DesktopAX.string(node,"AXSubrole")) else{throw ChunkRefusal(.dialog,role:role)}
            node=try Self.child(node,"AXParent",.noParent,role:role)
        }
        throw ChunkRefusal(.ancestryLimit,role:role)
    }
}
