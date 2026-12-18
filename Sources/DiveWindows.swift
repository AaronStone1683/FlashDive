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
    func patch(near point:CGPoint)->CGRect {
        let patch=CGRect(x:(point.x-rect.minX)/rect.width-0.09,y:(point.y-rect.minY)/rect.height-0.045,width:0.18,height:0.09)
        return patch.intersection(CGRect(x:0,y:0,width:1,height:1))
    }
    func checkHover(near point:CGPoint,feed:Feed,snapshot:()async throws->CGImage)async throws {
        // A refresh already in flight can arrive before the hover redraw.
        // Give the app time to react and allow one capture interval to elapse
        // before choosing the serial that the confirmation must exceed.
        let interval=Feed.minimumFrameInterval.seconds
        try await Task.sleep(for:.seconds(interval+0.065))
        let region=patch(near:point)
        let latest:Shot
        if let fresh=try await feed.frameIfAvailable(after:feed.latestSerial,timeout:interval+0.04) {
            latest=fresh
        } else {
            // Static windows may not emit frames. Require independent evidence
            // from the same pinned window before trusting its cached pixels.
            let still=try await snapshot()
            latest=try feed.checkedFrame()
            guard !regionChanged(latest.image,still,region),
                  !regionChanged(latest.image,still,CGRect(x:0,y:0,width:1,height:1)) else{throw VisualMiss.changed}
        }
        guard try feed.isCurrent(latest) else{throw VisualMiss.changed}
        if regionChanged(shot.image,latest.image,region) {throw VisualMiss.pixels}
    }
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
    init(_ app:NSRunningApplication)throws {
        try Self.foreground(app)
        let all=DiveSurface.visible(app)
        guard let first=all.first else{throw Problem("没有可采集的目标窗口。")}
        self.app=app;current=first;known=Set(all.map(\.id));stack=[first.id]
    }
    func arm(typing:Bool=false){
        known=Set(DiveSurface.visible(app,panels:true).map(\.id))
        typed=typing;deadline=timeNow()+2.5
    }
    func disarm(){deadline=0}
    func stop(){feed?.stop();feed=nil;inspectedSerial=0}
    @discardableResult func sync()throws->Bool {
        try Self.foreground(app)
        // Track floating menus only if a dispatched action just opened them
        // above the current surface. Existing utility panels are never targets.
        let all=DiveSurface.visible(app,panels:true).filter { candidate in
            candidate.layer==0 || stack.contains(candidate.id) ||
            (timeNow()<=deadline && !known.contains(candidate.id) &&
             current.rect.insetBy(dx:-24,dy:-24).intersects(candidate.rect))
        }
        guard let top=all.first else{throw Problem("目标窗口已关闭或最小化。")}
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
    func observe()async throws->DiveObservation {
        try sync()
        let target=current
        if feed==nil {
            let next=Feed()
            do {
                try await next.start(app.processIdentifier,pinned:target.id,layer:target.layer)
                guard next.owner==target.pid,next.windowID==target.id,
                      abs(next.rect.minX-target.rect.minX)<2,abs(next.rect.minY-target.rect.minY)<2,
                      abs(next.rect.width-target.rect.width)<2,abs(next.rect.height-target.rect.height)<2 else{throw VisualMiss.changed}
                feed=next
            } catch {next.stop();throw error}
        }
        guard let feed else{throw Problem("无法采集目标窗口。")}
        // A static window need not produce another frame. Reuse only this pinned stream.
        _=try await feed.frame(after:0,timeout:2.5)
        try await Task.sleep(for:.milliseconds(105))
        guard try !sync(),current==target else{throw VisualMiss.changed}
        guard feed.error==nil,let shot=feed.current,
              let data=NSBitmapImageRep(cgImage:shot.image).representation(using:.jpeg,properties:[.compressionFactor:0.82]) else{throw Problem("目标窗口画面不可用。")}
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
    func validateAfterHover(_ state:DiveObservation,near point:CGPoint)async throws {
        guard let feed else{throw Problem("窗口画面流已中断。")}
        try await state.checkHover(near:point,feed:feed,snapshot:feed.snapshot)
        try validate(state,near:point)
    }
    func validate(_ state:DiveObservation,near point:CGPoint?=nil)throws {
        guard try !sync(),state.surface==current else{throw VisualMiss.changed}
        guard let feed,feed.error==nil,let latest=feed.current else{throw Problem("窗口画面流已中断。")}
        if let point {
            try current.verify(point)
            if latest.serial != state.shot.serial && regionChanged(state.shot.image,latest.image,state.patch(near:point)) {throw VisualMiss.pixels}
        }
        if latest.serial != inspectedSerial {
            if regionChanged(state.shot.image,latest.image,CGRect(x:0,y:0,width:1,height:1)){throw VisualMiss.changed}
            inspectedSerial=latest.serial
        }
        if point != nil,try !feed.isCurrent(latest) {throw VisualMiss.changed}
    }
}
