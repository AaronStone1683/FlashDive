import AppKit
import Carbon

/// Only a decision rejected before dispatch may be planned again.
enum VisualMiss:String,LocalizedError {
    case changed="目标窗口或画面已更新"
    case covered="目标落点被其他窗口遮挡"
    case pixels="落点附近画面已变化"
    var errorDescription:String? {rawValue}
}

struct DiveSurface:Equatable {
    let pid:pid_t,id:CGWindowID,rect:CGRect,layer:Int
    init?(_ row:[String:Any]) {
        guard let pid=row[kCGWindowOwnerPID as String] as? pid_t,
              let id=row[kCGWindowNumber as String] as? CGWindowID,
              let layer=row[kCGWindowLayer as String] as? Int,layer>=0,
              (row[kCGWindowAlpha as String] as? Double ?? 1)>0,
              let b=row[kCGWindowBounds as String] as? [String:CGFloat],
              let x=b["X"],let y=b["Y"],let w=b["Width"],let h=b["Height"],
              w>0,h>0 else{return nil}
        self.pid=pid;self.id=id;self.layer=layer
        rect=CGRect(x:x,y:y,width:w,height:h)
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
}

struct DiveObservation {
    let surface:DiveSurface,shot:Shot,image:Data
    var rect:CGRect {surface.rect}
}

@MainActor final class DiveWindows {
    let app:NSRunningApplication
    private var stack:[CGWindowID]
    var isChild:Bool {stack.count>1}
    private var known:Set<CGWindowID>
    private var deadline=0.0
    private var typed=false
    private var suggestion:CGWindowID?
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
        let first:DiveSurface
        if let readOnly {first=readOnly}
        else {first=try BrowserWindowSelection.initial(all,app:app)}
        self.app=app;current=first;known=Set(all.map(\.id));stack=[first.id]
    }
    func arm(typing:Bool=false){
        known=Set(DiveSurface.visible(app,panels:true).map(\.id))
        typed=typing;deadline=timeNow()+2.5
    }
    func disarm(){deadline=0}
    func stop(){feed?.stop();feed=nil;inspectedSerial=0}
    @discardableResult func sync()throws->Bool {
        if let pinned=readOnlySurface {
            try Task.checkCancellation()
            guard current==pinned,InkRequest.front()==pinned,!IsSecureEventInputEnabled() else{throw VisualMiss.changed}
            return false
        }
        try Self.foreground(app)
        // Track floating menus only if a dispatched action just opened them
        // above the current surface. Existing utility panels are never targets.
        let all=DiveSurface.visible(app,panels:true).filter { candidate in
            candidate.layer==0 || stack.contains(candidate.id) ||
            (timeNow()<=deadline && !known.contains(candidate.id) &&
             current.rect.insetBy(dx:-24,dy:-24).intersects(candidate.rect))
        }
        guard var top=all.first else{throw Problem("目标窗口已关闭或最小化。")}
        if !isChild,top != current,BrowserWindowSelection.isStrip(top),
           let verified=try? BrowserWindowSelection.initial(all,app:app),verified==current {
            // Cmd+F may create a new strip after the task starts. Prove its
            // relationship to the already-bound document on EVERY sync. Other
            // windows/overlays still follow the original arming and hit tests.
            top=verified
        }
        if top==current {suggestion=nil;return false}
        // Autocomplete lists can be separate layer-zero windows. Keep the frame
        // containing the typed text. Hit testing still rejects covered points.
        if top.layer==0,top.id != current.id,all.contains(current),
           top.rect.height<current.rect.height*0.85,top.rect.width<=current.rect.width,
           current.rect.contains(CGPoint(x:top.rect.midX,y:top.rect.midY)),
           suggestion==top.id || (typed && timeNow()<=deadline && !known.contains(top.id)) {
            suggestion=top.id
            return false
        }
        suggestion=nil
        let ids=Set(all.map(\.id))
        if top.id != current.id {
            if let index=stack.lastIndex(of:top.id),
               stack[(index+1)...].allSatisfy({!ids.contains($0)}) {
                // Closing a sheet may dismiss several nested popovers at once.
                stack.removeSubrange((index+1)...)
            }else{
                guard timeNow()<=deadline,!known.contains(top.id),stack.count<5 else{
                    throw Problem("切换到无关窗口，已停止。")
                }
                stack.append(top.id)
            }
        }
        current=top;known=ids;revision+=1;deadline=0;stop()
        return true
    }
    private(set) var refreshCount=0
    private(set) var streamStarts=0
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
            case .waiting:try await Task.sleep(for:.milliseconds(32))
            case .stable:return
            case .recapture:refreshCount+=1;stop();return
            }
        }
    }
    // No JPEG or planner request between micro-steps. A stale stream, a large
    // visual change or a new surface invalidates the rest of this chunk.
    func checkpoint(_ initial:DiveObservation,after receipt:VisualReceipt)async throws->DiveObservation {
        let deadline=CaptureClock.now+0.115
        repeat {
            try validate(initial)
            guard current==receipt.surface,!isChild,let shot=feed?.current else{throw VisualMiss.changed}
            if shot.serial>receipt.serial,shot.stamp.isFinite,shot.stamp>receipt.time {
                return DiveObservation(surface:current,shot:shot,image:Data())
            }
            try await Task.sleep(for:.milliseconds(8))
        }while CaptureClock.now<deadline
        throw ChunkRefusal(.freshFrameTimeout)
    }
    func waitForChange(_ state:DiveObservation,milliseconds:Int,check:(()throws->Void)?=nil)async throws {
        let began=CaptureClock.now
        let end=timeNow()+Double(milliseconds)/1000
        while timeNow()<end {
            try check?()
            try Task.checkCancellation()
            let left=end-timeNow()
            if left<=0 {break}
            try await Task.sleep(for:.milliseconds(min(milliseconds>2000 ? 200:35,max(1,left*1000))))
            if try sync() {return}
            if milliseconds<=2000,let next=feed?.current,next.serial>state.shot.serial,
               regionChanged(state.shot.image,next.image,CGRect(x:0,y:0,width:1,height:1)){return}
        }
        try check?()
        guard let feed else{return}
        if let failure=feed.error {throw Problem(failure)}
        // A pure wait can keep a pinned static image if ScreenCaptureKit just
        // reported idle. Do not apply this to settle(), checkpoint() or a
        // screenshot request: those still require fresh pixels.
        if feed.current?.serial==state.shot.serial,
           !FrameGate.liveIdle(feed.lastIdleAt,began:began,now:CaptureClock.now) {
            refreshCount+=1;stop()
        }
    }
    func observe(point:VisualReceipt?=nil,selection:AreaReference?=nil)async throws->DiveObservation {
        try sync()
        let target=current
        if feed==nil {
            let next=Feed()
            do {
                try await next.start(app.processIdentifier,pinned:target.id,layer:target.layer)
                guard next.owner==target.pid,next.windowID==target.id,
                      abs(next.rect.minX-target.rect.minX)<2,abs(next.rect.minY-target.rect.minY)<2,
                      abs(next.rect.width-target.rect.width)<2,abs(next.rect.height-target.rect.height)<2 else{throw VisualMiss.changed}
                feed=next;streamStarts+=1
            } catch {next.stop();throw error}
        }
        guard let feed else{throw Problem("无法采集目标窗口。")}
        // A static window need not produce another frame. Reuse only this pinned stream.
        _=try await feed.frame(after:0,timeout:2.5)
        guard try !sync(),current==target else{throw VisualMiss.changed}
        guard feed.error==nil,let shot=feed.current,
              let image=GuideArtwork.render(shot.image,point:point?.surface==target ? point?.endpoint:nil,reference:selection?.surface==target ? selection:nil),
              let data=NSBitmapImageRep(cgImage:image).representation(using:.jpeg,properties:[.compressionFactor:0.82]) else{throw Problem("目标窗口画面不可用。")}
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
    func validate(_ state:DiveObservation,near point:CGPoint?=nil)throws {
        guard try !sync(),state.surface==current else{throw VisualMiss.changed}
        guard let feed,feed.error==nil,let latest=feed.current else{throw Problem("窗口画面流已中断。")}
        if let point {
            try current.verify(point)
            let r=current.rect
            let patch=CGRect(x:(point.x-r.minX)/r.width-0.09,y:(point.y-r.minY)/r.height-0.045,width:0.18,height:0.09)
            if latest.serial != state.shot.serial && regionChanged(state.shot.image,latest.image,patch.intersection(CGRect(x:0,y:0,width:1,height:1))) {throw VisualMiss.pixels}
        }
        if latest.serial != inspectedSerial {
            if regionChanged(state.shot.image,latest.image,CGRect(x:0,y:0,width:1,height:1)){throw VisualMiss.changed}
            inspectedSerial=latest.serial
        }
    }
}
