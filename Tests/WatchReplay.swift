import AppKit
import CoreVideo

/// Production Feed and WatchSensor, synthetic pixels and a stub condition
/// classifier. No desktop access, app launches, credentials or cloud requests.
@MainActor struct Runner {
    static func main(){
        Task {
            do {
                try requests()
                try await pixelSequence()
                try await stale()
                try await bounds()
                try await failureAndStop()
                exit(0)
            } catch { print("WATCH FAIL",error.localizedDescription);exit(1) }
        }
        dispatchMain()
    }

    static func requests()throws {
        for (input,condition,followUp) in [
            ("等这个文件下载完成后，帮我打开","这个文件下载完成","帮我打开"),
            ("请等待页面加载好后再点击下方按钮","页面加载好","点击下方按钮"),
            ("请帮我等第一行出现时提醒我","第一行出现",nil),
            ("盯着这个区域","这个区域",nil),
            ("等新行出现，再点开第三条","新行出现","点开第三条"),
            ("等待完成，然后查看结果","完成","查看结果"),
            ("wait until the circle turns green, then click next","the circle turns green","click next"),
            ("tell me when the icon appears","the icon appears",nil),
            ("watch for a checkmark then notify me","a checkmark",nil),
            ("/watch text visible -> select the result","text visible","select the result")
        ] {
            guard let query=WatchRequest.parse(input),query.condition==condition,query.followUp==followUp else{
                throw Problem("Failed to split watch request: "+input)
            }
        }
        for input in ["wait","等一下","等等","Wait for me","搜索等待结束后点击","输入「等待加载」","say wait until this exists","不要等待完成后再帮我打开","/watchdog"] {
            guard WatchRequest.parse(input)==nil else{throw Problem("Unexpected opt-in: "+input)}
        }
        for raw in ["wait,0,0,5,6","wait,-1,0,999,999","wait,0,0,1001,999","click,70,100","unknown","ready\nclick,70,100","wait,0,0,,1"] {
            guard (try? WatchSignal(raw))==nil else{throw Problem("Unexpected classifier output")}
        }
        let region=try WatchSignal("wait,0,0,500,500")
        precondition(region == .wait(CGRect(x:0,y:0,width:0.5,height:0.5)))
        print("WATCH REQUEST PASS · 10 opt-ins, 9 exclusions, strict read-only replies")
    }

    static let roi=CGRect(x:0,y:0,width:0.5,height:0.5)
    static let sensor=WatchSensor(duration:2,limit:4,settle:0.075,cooldown:0,interval:0.01)

    static func buffer(_ fg:UInt32=0,banner:UInt32=0,noise:Bool=false)throws->CVPixelBuffer {
        var out:CVPixelBuffer?
        guard CVPixelBufferCreate(nil,224,144,kCVPixelFormatType_32BGRA,nil,&out)==kCVReturnSuccess,let out,
              CVPixelBufferLockBaseAddress(out,[])==kCVReturnSuccess else{throw Problem("Pixel buffer unavailable")}
        defer{CVPixelBufferUnlockBaseAddress(out,[])}
        let base=CVPixelBufferGetBaseAddress(out)!
        for y in 0..<144 {
            let row=base.advanced(by:y*CVPixelBufferGetBytesPerRow(out)).assumingMemoryBound(to:UInt32.self)
            row.update(repeating:0xff000000 | (y<72 ? fg:banner),count:224)
            if noise && y<3 {row[3]=0xffffffff}
        }
        return out
    }
    static func pixelSequence()async throws {
        let feed=Feed()
        defer{feed.stop()}
        let base=try buffer(0x00ff00)
        let banner=try buffer(0x00ff00,banner:0xff0000)
        let noise=try buffer(0x00ff00,banner:0xffffff,noise:true)
        let event=try buffer(0x00ffff)
        // Compare the exact full-window change predicate used by waitForChange
        // against this same sequence. These are local signals, not API timings.
        let replay=Feed()
        defer{replay.stop()}
        replay.receive(pixelBuffer:base)
        var previous=try replay.checkedFrame()
        var globalSignals=0
        let frames=[banner,noise,event,base,banner,noise]
        for input in frames+[event] {
            replay.receive(pixelBuffer:input)
            let next=try replay.checkedFrame()
            if regionChanged(previous.image,next.image,WatchSignal.full) {globalSignals+=1}
            previous=next
        }
        guard globalSignals>1 else{throw Problem("Baseline fixture did not exercise unrelated motion")}
        feed.receive(pixelBuffer:base)
        var calls=[Int]()
        let outcome=Task {
            try await sensor.run(feed:feed,region:nil,check:{},probe:{shot,i in
                calls.append(shot.serial)
                return i==1 ? .wait(roi):.ready
            })
        }
        try await registered(feed)
        for frame in frames {
            feed.receive(pixelBuffer:frame)
            try await Task.sleep(for:.milliseconds(22))
        }
        try await Task.sleep(for:.milliseconds(120))
        guard calls==[1] else{throw Problem("Noise or transient changed classification")}
        feed.receive(pixelBuffer:event)
        let proof=try await outcome.value
        guard calls==[1,8],try proof.matches(feed.checkedFrame().image),feed.waiterCount==0 else{
            throw Problem("Expected one wake for persistent change")
        }
        feed.receive(pixelBuffer:base)
        guard try !proof.matches(feed.checkedFrame().image) else{throw Problem("Stale continuation")}
        print("WATCH REGION PASS · 8 frames, 2 checks, unrelated animation, noise and transient filtered")
        print("WATCH A/B · full-window change signals \(globalSignals), stable ROI wakeups \(calls.count-1)")
    }
    static func stale()async throws {
        let feed=Feed()
        defer{feed.stop()}
        let changed=try buffer(0xff0000)
        feed.receive(pixelBuffer:try buffer())
        var calls=[Int]()
        _=try await sensor.run(feed:feed,region:roi,check:{},probe:{shot,i in
            calls.append(shot.serial)
            if i==1 {feed.receive(pixelBuffer:changed)}
            return .ready
        })
        guard calls==[1,2] else{throw Problem("Accepted obsolete ready response")}
        print("WATCH FRESHNESS PASS · stale in-flight ready discarded")
    }
    static func bounds()async throws {
        let feed=Feed()
        defer{feed.stop()}
        let dark=try buffer(),light=try buffer(0xffffff)
        feed.receive(pixelBuffer:dark)
        var calls=0
        let short=WatchSensor(duration:0.18,limit:2,settle:0.02,cooldown:0,interval:0.01)
        do {
            _=try await short.run(feed:feed,region:nil,check:{},probe:{_,_ in calls+=1;return .wait(roi)})
            throw Problem("Expected timeout")
        } catch let issue as Problem where issue.localizedDescription.contains("timed out") {}
        guard calls==1,feed.waiterCount==0 else{throw Problem("Polled a static target")}
        calls=0
        do {
            var bounded=sensor
            bounded.limit=3
            _=try await bounded.run(feed:feed,region:nil,check:{},probe:{_,index in
                calls+=1
                feed.receive(pixelBuffer:index%2==1 ? light:dark)
                return .wait(roi)
            })
            throw Problem("Expected check limit")
        } catch let issue as Problem where issue.localizedDescription.contains("check limit") {}
        guard calls==3 else{throw Problem("Exceeded bounded call count")}
        print("WATCH BOUNDS PASS · static stream 1 initial check, 0 idle retries, 3/3 probe cap")
    }
    static func registered(_ feed:Feed)async throws {
        let end=timeNow()+1
        while feed.waiterCount==0 && timeNow()<end {try await Task.sleep(for:.milliseconds(2))}
        guard feed.waiterCount==1 else{throw Problem("Watch subscription missing")}
    }
    static func failureAndStop()async throws {
        for mode in ["cancel","stream","operator"] {
            let feed=Feed()
            defer{feed.stop()}
            feed.receive(pixelBuffer:try buffer())
            var active=true
            var calls=0
            let pending=Task {
                try await sensor.run(feed:feed,region:nil,check:{
                    guard active else{throw CancellationError()}
                },probe:{_,_ in calls+=1;return .wait(roi)})
            }
            try await registered(feed)
            if mode=="cancel" {pending.cancel()}
            else if mode=="stream" {feed.fail("stream failed")}
            else {active=false;feed.receive(pixelBuffer:try buffer(0xff0000))}
            do {_=try await pending.value;throw Problem("Watch survived cancellation")}
            catch is CancellationError where mode != "stream" {}
            catch let issue as Problem where mode=="stream" && issue.localizedDescription.contains("stream") {}
            guard calls==1,feed.waiterCount==0 else{throw Problem("Watcher leaked a request or continuation")}
        }
        print("WATCH STOP PASS · cancellation, failed feed and operator invalidation")
    }
}
