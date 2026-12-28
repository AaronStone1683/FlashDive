import AppKit
import CoreVideo

// Exercise the production feed and pre-click checks with synthetic pixels only.
@MainActor struct Runner {
    static func main() {
        Task {
            do {
                let dark=try buffer(0),light=try buffer(255)
                try clickRegion(dark,light)
                try ocr(dark,light)
                try await failedConversion(dark,light)
                try await waiters(dark)
                exit(0)
            } catch {print("FEED FAIL",error.localizedDescription);exit(1)}
        }
        dispatchMain()
    }
    static let region=CGRect(x:0.4,y:0.4,width:0.2,height:0.2)
    static func buffer(_ shade:UInt32)throws->CVPixelBuffer {
        var out:CVPixelBuffer?
        guard CVPixelBufferCreate(nil,160,100,kCVPixelFormatType_32BGRA,nil,&out)==kCVReturnSuccess,let out,
              CVPixelBufferLockBaseAddress(out,[])==kCVReturnSuccess else{throw Problem("Pixel buffer unavailable")}
        defer{CVPixelBufferUnlockBaseAddress(out,[])}
        let base=CVPixelBufferGetBaseAddress(out)!
        for y in 0..<100 {
            let row=base.advanced(by:y*CVPixelBufferGetBytesPerRow(out)).assumingMemoryBound(to:UInt32.self)
            row.update(repeating:0xff000000 | shade*0x010101,count:160)
        }
        return out
    }
    static func registered(_ feed:Feed,_ count:Int=1)async throws {
        let until=timeNow()+1
        while feed.waiterCount != count && timeNow()<until {try await Task.sleep(for:.milliseconds(1))}
        guard feed.waiterCount==count else{throw Problem("Expected \(count) waiting tasks, got \(feed.waiterCount)")}
    }
    static func clickRegion(_ dark:CVPixelBuffer,_ light:CVPixelBuffer)throws {
        let feed=Feed()
        defer{feed.stop()}
        feed.receive(pixelBuffer:dark)
        let shot=try feed.checkedFrame()
        let row:[String:Any]=[kCGWindowNumber as String:CGWindowID(1),kCGWindowLayer as String:0,
            kCGWindowOwnerPID as String:getpid(),kCGWindowBounds as String:["X":CGFloat(0),"Y":0,"Width":160,"Height":100]]
        let state=DiveObservation(surface:DiveSurface(row)!,shot:shot,image:Data())
        let point=CGPoint(x:80,y:50)
        feed.receive(pixelBuffer:light)
        let other=try feed.checkedFrame().image
        var cache=ObservationCache()
        let start=timeNow()
        var uncached=Data()
        for _ in 0..<30 {
            var fresh=ObservationCache()
            uncached=fresh.jpeg(shot,point:nil,reference:nil)!
        }
        let mid=timeNow()
        for _ in 0..<30 {
            precondition(cache.jpeg(shot,point:nil,reference:nil)==uncached)
        }
        let end=timeNow()
        precondition(cache.encodes==1)
        let altered=cache.jpeg(shot,point:point,reference:nil)
        precondition(altered != uncached && cache.encodes==2)
        let ref=AreaReference(surface:state.surface,region:CGRect(x:0,y:0,width:400,height:400),name:"fixture",created:start)
        precondition(cache.jpeg(shot,point:point,reference:ref) != altered && cache.encodes==3)
        precondition(cache.jpeg(Shot(image:other,serial:shot.serial,stamp:shot.stamp),point:point,reference:ref) != nil && cache.encodes==4)
        let report=RoundTrace.latestSummary([RoundTrace(phase:"run",action:"start",run:42),RoundTrace(phase:"task",run:42,elapsedMS:1030,requests:2,dispatched:true,lane:"dom")])
        precondition(report?.contains("2 calls")==true && report?.contains("1 structural")==true)
        print("CACHE PASS · 30 identical frames, encodes 30 -> 1, ms",1000*(mid-start),1000*(end-mid),"overlay and source invalidation, bounded report")
        precondition(state.acceptsClick(shot.image,near:point))
        precondition(!state.acceptsClick(other,near:point))
        let ctx=CGContext(data:nil,width:shot.image.width,height:shot.image.height,bitsPerComponent:8,bytesPerRow:0,
            space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.setFillColor(CGColor(gray:0,alpha:1));ctx.fill(CGRect(x:0,y:0,width:160,height:100))
        ctx.setFillColor(CGColor(gray:1,alpha:1));ctx.fill(CGRect(x:0,y:0,width:160,height:10))
        precondition(state.acceptsClick(ctx.makeImage()!,near:point))
        ctx.fill(CGRect(x:75,y:46,width:10,height:8))
        precondition(!state.acceptsClick(ctx.makeImage()!,near:point))
        print("CLICK REGION PASS · unrelated banner, target shift and page replacement")
    }
    static func ocr(_ dark:CVPixelBuffer,_ light:CVPixelBuffer)throws {
        let feed=Feed()
        feed.receive(pixelBuffer:dark)
        let shot=try feed.checkedFrame()
        var clicks=0
        func attempt()throws->Bool {
            try Session.clickIfUnchanged(shot,region:region,feed:feed){clicks+=1}
        }
        feed.receive(pixelBuffer:dark)
        guard try attempt(),clicks==1,feed.lastPress==2 else{throw Problem("Rejected a stable OCR target")}
        feed.receive(pixelBuffer:light)
        guard try !attempt(),clicks==1 else{throw Problem("Clicked changed OCR pixels")}
        feed.fail("Stream failed during OCR")
        do {_=try attempt();throw Problem("Ignored failure during OCR")}
        catch let error as Problem where error.localizedDescription=="Stream failed during OCR" {}
        guard clicks==1,feed.lastPress==2 else{throw Problem("Dispatched after capture failure")}
        print("OCR PASS · stable click, changed target, interrupted capture")
    }
    static func failedConversion(_ first:CVPixelBuffer,_ second:CVPixelBuffer)async throws {
        let source=Feed()
        source.receive(pixelBuffer:second)
        let good=try source.checkedFrame().image
        source.stop()
        weak var target:Feed?
        let feed=Feed { buffer in
            if buffer===first {
                // Force delivery between the conversion and re-registration.
                target?.receive(pixelBuffer:second,stamp:2)
                return nil
            }
            return good
        }
        target=feed
        defer{feed.stop()}
        let result=Task {try await feed.frame(after:0,timeout:1)}
        try await registered(feed)
        feed.receive(pixelBuffer:first,stamp:1)
        let received=try await result.value
        guard received.serial==2,received.stamp==2,received.image===good,feed.waiterCount==0 else{
            throw Problem("Lost the newer buffer during a failed conversion")
        }
        print("RENDER PASS · recovered the pending frame without a third delivery")
    }
    static func waiters(_ dark:CVPixelBuffer)async throws {
        let source=Feed()
        source.receive(pixelBuffer:dark)
        let image=try source.checkedFrame().image
        source.stop()
        let lock=NSLock()
        var conversions=0
        let feed=Feed { _ in
            lock.withLock{conversions+=1}
            return image
        }
        let other=Task {try await feed.frame(after:0,timeout:2)}
        try await registered(feed)
        do {_=try await feed.frame(after:0,timeout:0.02);throw Problem("Expected a timeout")}
        catch let error as Problem where error.localizedDescription.contains("超时") {}
        guard feed.waiterCount==1 else{throw Problem("Timeout affected another waiter")}
        let cancelled=Task {try await feed.frame(after:0,timeout:2)}
        try await registered(feed,2)
        cancelled.cancel()
        do {_=try await cancelled.value;throw Problem("Ignored cancellation")}catch is CancellationError {}
        let later=Task {try await feed.frame(after:0,timeout:2)}
        try await registered(feed,2)
        feed.receive(pixelBuffer:dark)
        guard try await other.value.serial==1,try await later.value.serial==1,feed.waiterCount==0 else{
            throw Problem("Timeout or cancellation broke later deliveries")
        }
        guard lock.withLock({conversions})==1 else{throw Problem("Converted a shared buffer more than once")}
        let pending=Task {try await feed.frame(after:1,timeout:2)}
        try await registered(feed)
        feed.stop()
        do {_=try await pending.value;throw Problem("Delivered after stop")}
        catch let error as Problem where error.localizedDescription.contains("已结束") {}
        guard feed.waiterCount==0,feed.current==nil else{throw Problem("Stopped feed retained state")}
        print("WAITERS PASS · independent timeout, cancellation, shared conversion, recovery, stop")
    }
}
