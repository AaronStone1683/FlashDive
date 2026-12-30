import AppKit

/// Bind AX identity, owning PID, window-server ID and screen coordinates before capture.
/// The capture filter contains one SCWindow. There is no display capture fallback.
@MainActor final class WindowFrames {
    let app:NSRunningApplication
    let window:AXUIElement
    let id:CGWindowID
    let feed=Feed()
    private var previous=0
    var inspectedSerial:Int {previous}
    private var inspected:CGImage?
    private var lastSignature=[UInt8]()
    static func ids(_ pid:pid_t,matching rect:CGRect?=nil)->[CGWindowID] {
        windowList().compactMap { row in
            guard row[kCGWindowOwnerPID as String] as? pid_t==pid,row[kCGWindowLayer as String] as? Int==0 else{return nil}
            if let rect {
                guard let b=row[kCGWindowBounds as String] as? [String:CGFloat],
                      let x=b["X"],let y=b["Y"],let w=b["Width"],let h=b["Height"],
                      abs(x-rect.minX)<2,abs(y-rect.minY)<2,abs(w-rect.width)<2,abs(h-rect.height)<2 else{return nil}
            }
            return row[kCGWindowNumber as String] as? CGWindowID
        }
    }
    init(_ app:NSRunningApplication,window:AXUIElement,excluding:Set<CGWindowID>=[])throws {
        guard CGPreflightScreenCaptureAccess() else{throw Problem("窗口画面需要屏幕录制权限，请在设置中开启。")}
        try DesktopAX(app).check(window)
        guard let first=Self.ids(app.processIdentifier,matching:try ClickMap.rect(window)).first,!excluding.contains(first) else{throw Problem("无法绑定指定窗口，不采集画面。")}
        self.app=app;self.window=window;self.id=first
    }
    deinit {
        feed.stop()
    }
    func start()async throws {
        do {
            try await feed.start(app.processIdentifier,pinned:id)
            try check()
        } catch {feed.stop();throw error}
    }
    func check()throws {
        try DesktopAX(app).check(window)
        let frame=try ClickMap.rect(window)
        guard feed.owner==app.processIdentifier,feed.windowID==id,Self.ids(feed.owner,matching:frame).first==id,
              abs(frame.minX-feed.rect.minX)<2,abs(frame.minY-feed.rect.minY)<2,
              abs(frame.width-feed.rect.width)<2,abs(frame.height-feed.rect.height)<2,
              DesktopAX.get(window,"AXMinimized") as? Bool != true,feed.error==nil
        else{throw Problem("绑定窗口已改变，停止发送画面。")}
    }
    private func signature(_ image:CGImage)->[UInt8] {
        var pixels=[UInt8](repeating:0,count:32*20)
        pixels.withUnsafeMutableBytes { bytes in
            guard let ctx=CGContext(data:bytes.baseAddress,width:32,height:20,bitsPerComponent:8,bytesPerRow:32,space:CGColorSpaceCreateDeviceGray(),bitmapInfo:0) else{return}
            ctx.interpolationQuality = .medium
            ctx.draw(image,in:CGRect(x:0,y:0,width:32,height:20))
        }
        return pixels
    }
    func changed(near point:CGPoint)->Bool {
        guard let inspected,let current=feed.current else{return true}
        let r=feed.rect
        let patch=CGRect(x:(point.x-r.minX)/r.width-0.1,y:(point.y-r.minY)/r.height-0.045,width:0.2,height:0.09)
        return regionChanged(inspected,current.image,patch.intersection(CGRect(x:0,y:0,width:1,height:1)))
    }
    func changed()->Bool {
        guard let current=feed.current,current.serial>previous,!lastSignature.isEmpty else{return false}
        let updated=signature(current.image)
        return zip(updated,lastSignature).filter{abs(Int($0)-Int($1))>22}.count>96
    }
    func latest(after floor:Int=0)async throws->(Data,Int) {
        try check()
        let bound=max(previous,floor)
        let first=try await feed.frame(after:bound,timeout:2.5)
        try await Task.sleep(for:.milliseconds(120))
        try check()
        let shot=feed.current ?? first
        guard shot.serial>bound,let data=NSBitmapImageRep(cgImage:shot.image).representation(using:.jpeg,properties:[.compressionFactor:0.78]) else{throw Problem("窗口帧不可用。")}
        previous=shot.serial
        inspected=shot.image
        lastSignature=signature(shot.image)
        try check()
        return (data,shot.serial)
    }
}

extension Ark {
    static func visualMessage(_ text:String,_ jpeg:Data?,before:Data?=nil)->Object {
        guard let jpeg else{return ["role":"user","content":text]}
        var parts:[Object]=[["type":"text","text":text]]
        func image(_ bytes:Data)->Object {
            ["type":"image_url","image_url":["url":"data:image/jpeg;base64,"+bytes.base64EncodedString()]]
        }
        if let before {
            parts.append(["type":"text","text":"1 · 上次点击前"])
            parts.append(image(before))
            parts.append(["type":"text","text":"2 · 当前画面"])
        }
        parts.append(image(jpeg))
        return ["role":"user","content":parts]
    }
}
