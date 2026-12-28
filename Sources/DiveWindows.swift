import AppKit
import Carbon

/// Only a decision rejected before dispatch may be planned again.
enum VisualMiss:String,LocalizedError {
    case changed="目标窗口或画面已更新"
    case covered="目标落点被其他窗口遮挡"
    case pixels="落点附近画面已变化"
    case focus="暂时无法确认键盘焦点所在的窗口"
    var errorDescription:String? {rawValue}
}

struct DiveSurface:Equatable {
    let pid:pid_t,id:CGWindowID,rect:CGRect,layer:Int
    // Process-random hash for local continuity only. Never log or send window titles.
    private(set) var titleStamp:Int?
    let untitled:Bool
    // A title change can affect popup classification, but not the pinned frame.
    static func ==(lhs:Self,rhs:Self)->Bool {
        lhs.pid==rhs.pid && lhs.id==rhs.id && lhs.layer==rhs.layer && lhs.rect==rhs.rect
    }
    func matches(_ frame:CGRect)->Bool {
        abs(frame.minX-rect.minX)<2 && abs(frame.minY-rect.minY)<2 &&
        abs(frame.width-rect.width)<2 && abs(frame.height-rect.height)<2
    }
    init(pid:pid_t,id:CGWindowID,rect:CGRect,layer:Int,untitled:Bool=false) {
        self.pid=pid;self.id=id;self.rect=rect;self.layer=layer
        self.untitled=untitled
    }
    init?(_ row:[String:Any]) {
        guard let pid=row[kCGWindowOwnerPID as String] as? pid_t,
              let id=row[kCGWindowNumber as String] as? CGWindowID,
              let layer=row[kCGWindowLayer as String] as? Int,layer>=0,
              (row[kCGWindowAlpha as String] as? Double ?? 1)>0,
              let b=row[kCGWindowBounds as String] as? [String:CGFloat],
              let x=b["X"],let y=b["Y"],let w=b["Width"],let h=b["Height"],
              w>0,h>0 else{return nil}
        self.init(pid:pid,id:id,rect:CGRect(x:x,y:y,width:w,height:h),layer:layer,
                  untitled:(row[kCGWindowName as String] as? String)=="")
        if let name=row[kCGWindowName as String] as? String,!name.clean.isEmpty {titleStamp=name.clean.hashValue}
    }
    static func visible(_ app:NSRunningApplication,panels:Bool=false)->[Self] {
        windowList().compactMap(Self.init).filter{
            $0.pid==app.processIdentifier && (($0.layer==0 && $0.rect.width>90 && $0.rect.height>60)
                || (panels && $0.layer>0 && $0.rect.width>45 && $0.rect.height>26))
        }
    }
    @MainActor func verify(_ p:CGPoint)throws {
        guard rect.contains(p),let primary=NSScreen.screens.first else{throw VisualMiss.changed}
        // AppKit hit-testing accounts for click-through overlays. The event
        // destination must be this exact WindowServer ID, never merely its PID.
        let screenPoint=NSPoint(x:p.x,y:primary.frame.maxY-p.y)
        guard NSWindow.windowNumber(at:screenPoint,belowWindowWithWindowNumber:0)==Int(id) else{throw VisualMiss.covered}
    }
    @MainActor var interactive:Bool {
        let inset=rect.insetBy(dx:min(4,rect.width/4),dy:min(4,rect.height/4))
        for (fx,fy) in [(0.5,0.5),(0.25,0.25),(0.75,0.25),(0.25,0.75),(0.75,0.75)] as [(CGFloat,CGFloat)] {
            let p=CGPoint(
                x:min(max(rect.minX+rect.width*fx,inset.minX),inset.maxX),
                y:min(max(rect.minY+rect.height*fy,inset.minY),inset.maxY)
            )
            if (try? verify(p)) != nil {return true}
        }
        return false
    }
}

struct DiveObservation {
    let surface:DiveSurface,shot:Shot,image:Data
    var rect:CGRect {surface.rect}
    func patch(near point:CGPoint)->CGRect {
        let patch=CGRect(x:(point.x-rect.minX)/rect.width-0.09,y:(point.y-rect.minY)/rect.height-0.045,width:0.18,height:0.09)
        return patch.intersection(CGRect(x:0,y:0,width:1,height:1))
    }
    // Animation outside the target need not invalidate a left click. A
    // page replacement, movement at the target or unreadable pixels still do.
    func acceptsClick(_ latest:CGImage,near point:CGPoint)->Bool {
        guard !regionChanged(shot.image,latest,patch(near:point)) else{return false}
        let before=ActionFeedback.sample(shot.image),after=ActionFeedback.sample(latest)
        guard !before.isEmpty,before.count==after.count else{return false}
        return zip(before,after).lazy.filter{abs(Int($0)-Int($1))>24}.prefix(before.count/5).count<before.count/5
    }

}

struct DiveSuggestions {
    private enum Source {case text,browserFocus,editorClick(DiveAction)}
    var editorPopup:Bool {
        if case .editorClick = active?.source {return true}
        return false
    }
    enum Focus {case parent,child,unknown}
    private var pending:Source?
    private var active:(id:CGWindowID,source:Source)?
    private var unresolved:CGWindowID?

    mutating func arm(_ action:DiveAction,browser:Bool) {
        unresolved=nil
        if action.inputText != nil {pending = .text}
        else if action.verb == .click && action.args.count==2 {pending = .editorClick(action)}
        else if browser && ["hotkey,cmd+l","hotkey,cmd+t","hotkey,cmd+f"].contains(action.row) {pending = .browserFocus}
        else {pending=nil}
    }
    mutating func disarm(){pending=nil}
    // nil means the window is not a suggestion candidate. If AX times out,
    // remember only this candidate so a retry can resolve it after disarming,
    // even if a newly opened dialog gains a title or resizes before recovery.
    mutating func candidateFocus(_ top:DiveSurface,over current:DiveSurface,newlyOpened:Bool,focus:@autoclosure ()->Focus,editor:@autoclosure ()->EditorFocus?=nil)->Focus? {
        let source=active?.id==top.id ? active?.source : (newlyOpened ? pending:nil)
        let pendingChild=unresolved==top.id
        active=nil;unresolved=nil
        guard top.pid==current.pid,top.id != current.id else{return nil}
        let matchesCandidate:Bool = {
            guard let source,top.layer==0,top.untitled,
                  top.rect.height<current.rect.height*0.85,top.rect.width<=current.rect.width,
                  current.rect.contains(CGPoint(x:top.rect.midX,y:top.rect.midY)) else{return false}
            // Browser shortcuts can also open dialogs. Only follow an autocomplete
            // list anchored near the toolbar, even after the initial arm expires.
            if case .browserFocus=source {
                return current.layer==0 && current.rect.contains(top.rect) &&
                    top.rect.minY-current.rect.minY<=min(120,current.rect.height/4)
            }
            return true
        }()
        if matchesCandidate,let source {
            let result=focus()
            // A plain click can open a real dialog or menu. Keep the parent
            // only for a non-key popup anchored to the actual focused field.
            if result == .parent,case .editorClick(let click)=source {
                guard let field=editor(),field.surface==current,field.covers(click),
                      field.anchors(top.rect) else{return nil}
            }
            if result != .child {active=(top.id,source)}
            if result == .unknown && (newlyOpened || pendingChild) {unresolved=top.id}
            return result
        }
        guard pendingChild else{return nil}
        let result=focus()
        if result == .unknown {unresolved=top.id;return .unknown}
        return result == .child ? .child:nil
    }
}

@MainActor final class DiveWindows {
    let app:NSRunningApplication
    private var stack:[CGWindowID]
    var isChild:Bool {stack.count>1}
    private var known:Set<CGWindowID>
    private var deadline=0.0
    private var suggestions=DiveSuggestions()
    var editorPopup:Bool {suggestions.editorPopup}
    private var encoding=ObservationCache()
    private var feed:Feed?
    private(set) var current:DiveSurface
    private(set) var revision=0
    private var inspectedSerial=0
    static func foreground(_ app:NSRunningApplication)throws {
        try Task.checkCancellation()
        guard !app.isTerminated,app.isActive,NSWorkspace.shared.frontmostApplication?.processIdentifier==app.processIdentifier else{
            throw Problem("目标应用已失去焦点，已停止。")
        }
        guard !IsSecureEventInputEnabled() else{throw Problem("系统已启用安全输入，已停止。")}
    }
    let readOnlySurface:DiveSurface?
    init(_ app:NSRunningApplication,readOnly:DiveSurface?=nil)throws {
        readOnlySurface=readOnly
        if let readOnly {
            guard readOnly.pid==app.processIdentifier,InkRequest.front()==readOnly,!IsSecureEventInputEnabled() else {throw VisualMiss.changed}
        }else{try Self.foreground(app)}
        let all=DiveSurface.visible(app)
        guard let first=all.first else{throw Problem("没有可采集的目标窗口。")}
        self.app=app;current=first;known=Set(all.map(\.id));stack=[first.id]
    }
    func arm(_ action:DiveAction,browser:Bool){
        known=Set(DiveSurface.visible(app,panels:true).map(\.id))
        suggestions.arm(action,browser:browser && !isChild)
        deadline=timeNow()+2.5
    }
    func disarm(){deadline=0;suggestions.disarm()}
    func stop(){feed?.stop();feed=nil;inspectedSerial=0;encoding=ObservationCache()}
    private static func axWindow(of element:AXUIElement)->AXUIElement? {
        if DesktopAX.string(element,"AXRole")=="AXWindow" {return element}
        if let window=DesktopAX.child(element,"AXWindow") {return window}
        var current:AXUIElement?=element
        for _ in 0..<8 {
            guard let next=current.flatMap({DesktopAX.child($0,"AXParent")}) else{return nil}
            AXUIElementSetMessagingTimeout(next,0.4)
            if DesktopAX.string(next,"AXRole")=="AXWindow" {return next}
            current=next
        }
        return nil
    }
    private static func matchesFocusedWindow(_ surface:DiveSurface,ax:DesktopAX,focused:AXUIElement)->Bool {
        let inset=surface.rect.insetBy(dx:min(4,surface.rect.width/4),dy:min(4,surface.rect.height/4))
        let probes:[(CGFloat,CGFloat)]=[(0.5,0.5),(0.25,0.25),(0.75,0.25),(0.25,0.75),(0.75,0.75),(0.5,0.04),(0.5,0.96),(0.04,0.5),(0.96,0.5)]
        var tried=0
        for (fx,fy) in probes {
            let p=CGPoint(
                x:min(max(surface.rect.minX+surface.rect.width*fx,inset.minX),inset.maxX),
                y:min(max(surface.rect.minY+surface.rect.height*fy,inset.minY),inset.maxY)
            )
            guard (try? surface.verify(p)) != nil else{continue}
            tried+=1
            var hit:AXUIElement?
            let status=AXUIElementCopyElementAtPosition(ax.root,Float(p.x),Float(p.y),&hit)
            if status == .cannotComplete {break}
            guard status == .success,let hit else{if tried>=3 {break};continue}
            AXUIElementSetMessagingTimeout(hit,0.4)
            if let hitWindow=axWindow(of:hit) {return CFEqual(hitWindow,focused)}
            if tried>=3 {break}
        }
        return false
    }
    // A focused child must be observed before it can receive keyboard input.
    // Consult only the focused window's bounds (and AXWindow identity when
    // multiple windows share those bounds), never its text or controls.
    private static func focus(in app:NSRunningApplication,parent:DiveSurface,child:DiveSurface,visible:[DiveSurface])->DiveSuggestions.Focus {
        guard AXIsProcessTrusted() else{return .unknown}
        let ax=DesktopAX(app)
        guard let window=ax.window else{return .unknown}
        AXUIElementSetMessagingTimeout(window,0.4)
        guard let rect=try? ClickMap.rect(window) else{return .unknown}
        let matching=visible.filter{$0.matches(rect)}
        if matching.count==1 {
            if matching[0].id==parent.id {return .parent}
            if matching[0].id==child.id {return .child}
            return .unknown
        }
        if matching.contains(where:{$0.id==parent.id}),matchesFocusedWindow(parent,ax:ax,focused:window) {return .parent}
        if matching.contains(where:{$0.id==child.id}),matchesFocusedWindow(child,ax:ax,focused:window) {return .child}
        return .unknown
    }
    @discardableResult func sync()throws->Bool {
        if let pinned=readOnlySurface {
            try Task.checkCancellation()
            guard current==pinned,InkRequest.front()==pinned,!IsSecureEventInputEnabled() else{throw VisualMiss.changed}
            return false
        }
        try Self.foreground(app)
        let armed=timeNow()<=deadline
        let visible=DiveSurface.visible(app,panels:true)
        // Track floating menus only if a dispatched action just opened them
        // above the current surface and WindowServer can hit-test them.
        // Click-through drag previews and existing utility panels are never targets.
        let all=visible.filter { candidate in
            candidate.layer==0 || stack.contains(candidate.id) ||
            (armed && !known.contains(candidate.id) &&
             current.rect.insetBy(dx:-24,dy:-24).intersects(candidate.rect) &&
             candidate.interactive)
        }
        guard let top=all.first else{throw Problem("目标窗口已关闭或最小化。")}
        // Autocomplete lists can be separate layer-zero windows. Keep the frame
        // containing the typed text. Hit testing still rejects covered points.
        let newlyOpened=armed && !known.contains(top.id)
        let focus=all.contains(current) ? suggestions.candidateFocus(top,over:current,newlyOpened:newlyOpened,
            focus:Self.focus(in:app,parent:current,child:top,visible:visible),
            editor:DualControls.focus(current,browser:false)):nil
        if let focus {
            try Self.foreground(app)
            switch focus {
            case .parent:return false
            case .unknown:throw VisualMiss.focus
            case .child:break
            }
        }
        if top==current {current=top;return false}
        let ids=Set(all.map(\.id))
        if top.id != current.id {
            if let index=stack.lastIndex(of:top.id),
               stack[(index+1)...].allSatisfy({!ids.contains($0)}) {
                // Closing a sheet may dismiss several nested popovers at once.
                stack.removeSubrange((index+1)...)
            }else{
                guard newlyOpened || focus == .child,stack.count<5 else{
                    throw Problem("切换到无关窗口，已停止。")
                }
                stack.append(top.id)
            }
        }
        current=top;known=ids;revision+=1;deadline=0;suggestions=DiveSuggestions();stop()
        return true
    }
    private(set) var refreshCount=0
    // Wait on the pinned stream, allowing a newly opened sheet to take over.
    // Restart the stream on a static window instead of trusting a cached frame.
    func settle(after receipt:VisualReceipt)async throws {
        guard receipt.surface==current,let feed else{return}
        var gate=FrameGate(serial:receipt.serial,after:receipt.time,limit:0.48)
        var last:Shot?
        while true {
            guard try !sync(),current==receipt.surface else{return}
            guard feed.error==nil,let shot=feed.current else{throw Problem("Window stream stopped.")}
            let changed=last.map{shot.serial != $0.serial && regionChanged($0.image,shot.image,CGRect(x:0,y:0,width:1,height:1))} ?? false
            last=shot
            switch gate.sample(shot,now:CaptureClock.now,changed:changed) {
            case .waiting:
                // Wake on a new frame or at the exact quiet-period deadline.
                let deadline=min(gate.after+gate.limit,(gate.lastChange ?? gate.firstFresh ?? CaptureClock.now)+0.065)
                _=try await feed.frameIfAvailable(after:shot.serial,timeout:min(0.08,max(0.01,deadline-CaptureClock.now)))
            case .stable:return
            case .recapture:refreshCount+=1;stop();return
            }
        }
    }
    // Navigation can render while the other planner is still in flight.
    // Return to observation as soon as fresh evidence contradicts "no effect".
    func changedSinceClick(_ state:DiveObservation,limit:Double)async throws->Bool {
        guard let feed else{return true}
        let end=timeNow()+limit
        var serial=state.shot.serial
        let base=ActionFeedback.sample(state.shot.image)
        while timeNow()<end {
            guard let next=try await feed.frameIfAvailable(after:serial,timeout:end-timeNow()) else{break}
            guard !Task.isCancelled else{throw CancellationError()}
            serial=next.serial
            if ActionFeedback.compare(base,ActionFeedback.sample(next.image),near:nil) != .unchanged {return true}
        }
        return try sync() || self.feed !== feed
    }
    func waitForChange(_ state:DiveObservation,milliseconds:Int)async throws {
        let end=timeNow()+Double(milliseconds)/1000
        guard let source=feed else{return}
        var serial=state.shot.serial
        while timeNow()<end {
            let next=try await source.frameIfAvailable(after:serial,timeout:min(0.1,end-timeNow()))
            if try sync() || feed !== source {return}
            if let next {
                serial=next.serial
                if regionChanged(state.shot.image,next.image,CGRect(x:0,y:0,width:1,height:1)){return}
            }
        }
        if feed?.current?.serial==state.shot.serial {refreshCount+=1;stop()}
    }
    func observe(point:VisualReceipt?=nil,selection:AreaReference?=nil)async throws->DiveObservation {
        try sync()
        let target=current
        if feed==nil {
            let next=Feed()
            do {
                try await next.start(app.processIdentifier,pinned:target.id,layer:target.layer)
                guard next.owner==target.pid,next.windowID==target.id,target.matches(next.rect) else{throw VisualMiss.changed}
                feed=next
            } catch {next.stop();throw error}
        }
        guard let feed else{throw Problem("无法采集目标窗口。")}
        // A static window need not produce another frame. Reuse only this pinned stream.
        _=try await feed.frame(after:0,timeout:2.5)
        guard try !sync(),current==target else{throw VisualMiss.changed}
        guard feed.error==nil,let shot=feed.current,
              let data=encoding.jpeg(shot,point:point?.surface==target ? point?.endpoint:nil,
                                     reference:selection?.surface==target ? selection:nil) else{throw Problem("目标窗口画面不可用。")}
        inspectedSerial=shot.serial
        return DiveObservation(surface:target,shot:shot,image:data)
    }
    // Read-only receipt after a one-shot action. Never rebind the stream to
    // a transient hover card or expose an actionable frame to the planner.
    func receiptImage(after state:DiveObservation)->CGImage? {
        guard state.surface==current,let feed,feed.owner==current.pid,feed.windowID==current.id,
              feed.error==nil,let next=feed.current,next.serial>state.shot.serial else{return nil}
        return next.image
    }
    func validate(_ state:DiveObservation,near point:CGPoint?=nil,localClick:Bool=false,identityOnly:Bool=false)throws {
        guard try !sync(),state.surface==current else{throw VisualMiss.changed}
        guard let feed,feed.error==nil,let latest=feed.current else{throw Problem("窗口画面流已中断。")}
        if identityOnly {return}
        if let point {
            try current.verify(point)
            if localClick {
                guard latest.serial==state.shot.serial || state.acceptsClick(latest.image,near:point) else{throw VisualMiss.pixels}
                guard try feed.isCurrent(latest) else{throw VisualMiss.changed}
                return
            }
            if latest.serial != state.shot.serial && regionChanged(state.shot.image,latest.image,state.patch(near:point)) {throw VisualMiss.pixels}
        }
        if latest.serial != inspectedSerial {
            if regionChanged(state.shot.image,latest.image,CGRect(x:0,y:0,width:1,height:1)){throw VisualMiss.changed}
            inspectedSerial=latest.serial
        }
        if point != nil,try !feed.isCurrent(latest) {throw VisualMiss.changed}
    }
}
