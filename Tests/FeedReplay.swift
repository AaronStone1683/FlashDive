import AppKit
import CoreVideo

// Exercise the production feed and pre-click checks with synthetic pixels only.
@MainActor struct Runner {
    static func main() {
        Task {
            do {
                let dark=try buffer(0),light=try buffer(255)
                try await hover(dark,light)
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
    static func hover(_ dark:CVPixelBuffer,_ light:CVPixelBuffer)async throws {
        let feed=Feed()
        defer{feed.stop()}
        feed.receive(pixelBuffer:dark)
        let shot=try feed.checkedFrame()
        let row:[String:Any]=[kCGWindowNumber as String:CGWindowID(1),kCGWindowLayer as String:0,
            kCGWindowOwnerPID as String:getpid(),kCGWindowBounds as String:["X":CGFloat(0),"Y":0,"Width":160,"Height":100]]
        let state=DiveObservation(surface:DiveSurface(row)!,shot:shot,image:Data())
        let point=CGPoint(x:80,y:50)
        // A newer but still pre-move frame must not satisfy the hover check.
        feed.receive(pixelBuffer:dark)
        let action=Task {
            try await state.checkHover(near:point,feed:feed) {throw Problem("Missed the post-move frame")}
        }
        try await registered(feed)
        // Deliver the first changed frame after the old 65 ms click deadline.
        try await Task.sleep(for:.milliseconds(35))
        feed.receive(pixelBuffer:light)
        do {try await action.value;throw Problem("Accepted a stale hover target")}
        catch VisualMiss.pixels {}
        let changed=try feed.checkedFrame()
        // The real window delivered an unrelated refresh around 75 ms, then
        // redrew the target. The early frame must not authorize the click.
        feed.receive(pixelBuffer:dark)
        let redraw=Task {
            try await Task.sleep(for:.milliseconds(75))
            feed.receive(pixelBuffer:dark)
            try await Task.sleep(for:.milliseconds(20))
            feed.receive(pixelBuffer:light)
        }
        do {
            try await state.checkHover(near:point,feed:feed) {changed.image}
            throw Problem("An early refresh authorized a click before the hover redraw")
        } catch VisualMiss.pixels {}
        try await redraw.value
        feed.receive(pixelBuffer:dark)
        var snapshots=0
        try await state.checkHover(near:point,feed:feed) {snapshots+=1;return shot.image}
        guard snapshots==1 else{throw Problem("Static window was not independently checked")}
        do {
            try await state.checkHover(near:point,feed:feed) {changed.image}
            throw Problem("Ignored a changed static-window snapshot")
        } catch VisualMiss.changed {}
        do {
            try await state.checkHover(near:point,feed:feed) {
                feed.fail("Stopped during snapshot")
                return shot.image
            }
            throw Problem("Accepted a snapshot after the stream failed")
        } catch let error as Problem where error.localizedDescription=="Stopped during snapshot" {}
        print("HOVER PASS · delayed change, early refresh, static window, stale and interrupted streams")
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
