import AppKit
import Vision
import ScreenCaptureKit
import CoreImage

func timeNow() -> Double { ProcessInfo.processInfo.systemUptime }
enum Step: Equatable {
    case launch(String), tap(String), watch(String), type(String), key(String), scroll(Int)
    var title:String {
        switch self {
        case .launch(let a): return "打开 "+a
        case .tap(let a): return "点击「"+a+"」"
        case .watch(let a): return "定位「"+a+"」"
        case .type(let a): return "输入 "+String(a.prefix(30))
        case .key(let k):return "按键 "+k
        case .scroll(let d): return d>0 ? "向上滚动":"向下滚动"
        }
    }
    static let keys:[String:(CGKeyCode,Bool)] = ["回车":(36,false),"enter":(36,false),"tab":(48,false),"制表":(48,false),"esc":(53,false),"退出键":(53,false),"全选":(0,true),"复制":(8,true),"粘贴":(9,true),"查找":(3,true),"地址栏":(37,true),"新建标签页":(17,true),"新建":(45,true),"空格":(49,false),"下":(125,false),"上":(126,false),"左":(123,false),"右":(124,false)]
    static func parse(_ line:String) throws -> [Step] {
        let parts=line.components(separatedBy: CharacterSet(charactersIn:"；;\n")).map{$0.clean}.filter{!$0.isEmpty}
        guard (1...8).contains(parts.count) else {throw Problem("请输入 1 到 8 步指令，用分号隔开。")}
        return try parts.map { s in
            let t=s.lowercased()
            for prefix in ["打开应用","打开","启动","open ","点击","单击","点按","click ","定位","查找位置","等待","find ","输入","键入","type ","按下","按键","按","press "] where t.hasPrefix(prefix) {
                let a=String(s.dropFirst(prefix.count)).clean
                guard !a.isEmpty, a.utf16.count<=500 else{throw Problem("请填上动作对象，最多 500 个 UTF-16 单位。")}
                switch prefix {
                case "打开应用","打开","启动","open ":return .launch(a)
                case "点击","单击","点按","click ":return .tap(a)
                case "定位","查找位置","等待","find ":return .watch(a)
                case "输入","键入","type ":return .type(a)
                default:if keys[a.lowercased()] != nil {return .key(a.lowercased())}
                }
            }
            if ["向下滚动","下滚","向下滚","往下滚","下滑","scroll down"].contains(t){return .scroll(-480)}
            if ["向上滚动","上滚","向上滚","往上滚","上滑","scroll up"].contains(t){return .scroll(480)}
            if keys[t] != nil{return .key(t)}
            throw Problem("无法解析「"+String(s.prefix(18))+"」。可用打开、定位、点击、输入、按键、向下滚动。")
        }
    }
}
func appURL(_ name:String) -> URL? {
    guard !name.contains("/"), !name.contains(":"), !name.hasPrefix(".") else{return nil}
    if let entry=AppTarget.known.first(where:{$0.value.map(AppTarget.key).contains(AppTarget.key(name))}),
       let url=NSWorkspace.shared.urlForApplication(withBundleIdentifier:entry.key) {return url}
    if ["浏览器","browser"].contains(name.lowercased()) {
        return NSWorkspace.shared.urlForApplication(toOpen:URL(string:"https://example.org")!)
    }
    if let running=NSWorkspace.shared.runningApplications.first(where:{$0.localizedName?.lowercased()==name.lowercased()}) {return running.bundleURL}
    for folder in ["/Applications","/System/Applications","/System/Applications/Utilities","/Applications/Utilities",FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications").path] {
        let file=URL(fileURLWithPath:folder).appendingPathComponent(name+".app")
        if Bundle(url:file)?.bundleIdentifier != nil{return file}
    }
    return nil
}
struct Word {
    var text:String
    var box:CGRect // normalized, origin top left
    static func match(_ query:String, in words:[Word]) throws -> Word? {
        let key=query.folded
        let exact=words.filter{$0.text.folded==key}
        let set=exact.isEmpty && key.count>=2 ? words.filter{$0.text.folded.contains(key)} : exact
        guard set.count<2 else {throw Problem("找到多个同名目标，请使用更完整的文字。")}
        return set.first
    }
}
func recognize(_ image:CGImage) async throws -> [Word] {
    try await Task.detached(priority:.userInitiated) {
        let req=VNRecognizeTextRequest()
        req.recognitionLevel = .accurate
        req.recognitionLanguages=["zh-Hans","en-US"]
        req.usesLanguageCorrection=false
        req.minimumTextHeight=0.007
        try VNImageRequestHandler(cgImage:image).perform([req])
        return (req.results ?? []).compactMap{ item in
            guard let line=item.topCandidates(1).first else{return nil}
            let b=item.boundingBox
            return Word(text:line.string,box:CGRect(x:b.minX,y:1-b.maxY,width:b.width,height:b.height))
        }
    }.value
}
struct Shot {
    let image:CGImage
    let serial:Int
    let stamp:Double
}
// Only the settings button can request access. A preflight is not consent for
// macOS's separate periodic direct-capture reminder; never try to dismiss it.
enum ScreenOnly {
    static func content(excludingDesktop:Bool) async throws -> SCShareableContent {
        try Task.checkCancellation()
        guard CGPreflightScreenCaptureAccess() else{throw Problem("屏幕录制权限不可用，已停止采集。")}
        return try await SCShareableContent.excludingDesktopWindows(excludingDesktop,onScreenWindowsOnly:true)
    }
    static func configuration()->SCStreamConfiguration {
        let config=SCStreamConfiguration()
        config.capturesAudio=false
        config.captureMicrophone=false
        return config
    }
}

final class Feed:NSObject,SCStreamOutput,SCStreamDelegate {
    private var stream:SCStream?
    private let queue=DispatchQueue(label:"dive.frames",qos:.userInitiated)
    private let ci=CIContext(options:[.cacheIntermediates:false])
    private var last:Shot?
    // One consumer per feed. Keep only the newest signal, never a queue of full images.
    private let signals=AsyncStream<Int>.makeStream(bufferingPolicy:.bufferingNewest(1))
    @MainActor var lastPress=0
    func frame(after serial:Int,timeout:Double)async throws->Shot {
        try Task.checkCancellation()
        if let error {throw Problem(error)}
        if let shot=current,shot.serial>serial {return shot}
        return try await withThrowingTaskGroup(of:Shot.self){ group in
            defer{group.cancelAll()}
            group.addTask { [self] in
                for await _ in signals.stream {
                    try Task.checkCancellation()
                    if let shot=current,shot.serial>serial{return shot}
                }
                try Task.checkCancellation()
                throw Problem(error ?? "窗口采集已结束。")
            }
            group.addTask {
                try await Task.sleep(for:.seconds(max(0.01,timeout)))
                throw Problem("等待目标窗口更新超时。")
            }
            guard let shot=try await group.next() else{throw CancellationError()}
            return shot
        }
    }
    private var failure:String?
    // Idle is a liveness signal, NOT a new image or evidence that input landed.
    private var lastIdle:Double?
    var lastIdleAt:Double? {queue.sync {lastIdle}}
    private var count=0
    var current:Shot? {queue.sync {last}}
    var error:String? {queue.sync {failure}}
    var rect=CGRect.zero
    var windowID:CGWindowID=0
    var owner:pid_t=0
    func start(_ pid:pid_t,pinned:CGWindowID?=nil,layer:Int=0) async throws {
        let list=try await ScreenOnly.content(excludingDesktop:true)
        let candidates=list.windows.filter{(pinned==nil || $0.windowID==pinned) && $0.owningApplication?.processID==pid && Int($0.windowLayer)==layer && (layer==0 || pinned != nil) && $0.frame.width>45 && $0.frame.height>26}
        let order=windowList()
        guard let w=order.compactMap({row in candidates.first{$0.windowID==row[kCGWindowNumber as String] as? UInt32}}).first else {throw Problem("找不到目标窗口。请先打开应用窗口并取消最小化。")}
        rect=w.frame;windowID=w.windowID;owner=pid
        let cfg=ScreenOnly.configuration()
        let scale=min(2,1800/max(rect.width,rect.height))
        cfg.width=Int(rect.width*scale);cfg.height=Int(rect.height*scale)
        cfg.minimumFrameInterval=CMTime(value:1,timescale:30)
        if pinned != nil {cfg.includeChildWindows=false}
        cfg.showsCursor=false;cfg.queueDepth=3;cfg.ignoreShadowsSingleWindow=true
        cfg.pixelFormat=kCVPixelFormatType_32BGRA
        let stream=SCStream(filter:SCContentFilter(desktopIndependentWindow:w),configuration:cfg,delegate:self)
        self.stream=stream
        try stream.addStreamOutput(self,type:.screen,sampleHandlerQueue:queue)
        try Task.checkCancellation()
        try await stream.startCapture()
        if Task.isCancelled {stop();throw CancellationError()}
    }
    func stop(){signals.continuation.finish();let s=stream;stream=nil;s?.stopCapture(completionHandler:{_ in})}
    func stream(_ stream:SCStream,didStopWithError error:Error) { queue.async {self.failure=error.localizedDescription;self.signals.continuation.finish()} }
    func stream(_ stream:SCStream,didOutputSampleBuffer buffer:CMSampleBuffer,of type:SCStreamOutputType){
        guard type == .screen, let attachments=CMSampleBufferGetSampleAttachmentsArray(buffer,createIfNecessary:false) as? [[SCStreamFrameInfo:Any]], let status=attachments.first?[.status] as? Int else{return}
        if status==SCFrameStatus.idle.rawValue {lastIdle=CaptureClock.now;return}
        lastIdle=nil
        guard status==SCFrameStatus.complete.rawValue,let pb=buffer.imageBuffer else{return}
        let frame=CIImage(cvPixelBuffer:pb)
        guard let cg=ci.createCGImage(frame,from:frame.extent) else{return}
        // Missing timestamps cannot establish that a frame postdates an input.
        let ticks=(attachments.first?[.displayTime] as? NSNumber)?.uint64Value ?? 0
        count+=1;last=Shot(image:cg,serial:count,stamp:CaptureClock.displayed(ticks))
        signals.continuation.yield(count)
    }
}
func windowList()->[[String:Any]] {
    CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements],kCGNullWindowID) as? [[String:Any]] ?? []
}
func verifyPoint(_ p:CGPoint,feed:Feed) throws {
    var obj:AXUIElement?
    var pid:pid_t=0
    let hit=AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(),Float(p.x),Float(p.y),&obj)
    if let obj,hit == .success {AXUIElementGetPid(obj,&pid)}
    if pid>0 && pid != feed.owner {throw Problem("点击位置属于其他应用，已停止。")}
    for row in windowList() {
        guard let layer=row[kCGWindowLayer as String] as? Int, layer>=0,
              let b=row[kCGWindowBounds as String] as? [String:CGFloat],
              let x=b["X"],let y=b["Y"],let w=b["Width"],let h=b["Height"] else{continue}
        let r=CGRect(x:x,y:y,width:w,height:h)
        if !r.contains(p){continue}
        if layer>0 && pid==feed.owner && row[kCGWindowOwnerPID as String] as? pid_t != feed.owner {continue}
        if row[kCGWindowOwnerPID as String] as? pid_t==getpid() && layer==Int(NSWindow.Level.statusBar.rawValue){continue}
        guard row[kCGWindowNumber as String] as? UInt32==feed.windowID, abs(x-feed.rect.minX)<2,abs(y-feed.rect.minY)<2,abs(w-feed.rect.width)<2,abs(h-feed.rect.height)<2 else {
            throw Problem("窗口已移动或目标被遮住。请移开遮挡后重试。")
        }
        return
    }
    throw Problem("未确认目标窗口。")
}
enum Driver {
    private static let eventTag=Int64.random(in:1...Int64.max)
    static func isOurReceipt(_ tag:Int64)->Bool {tag==eventTag}
    static func isOurs(_ e:CGEvent?)->Bool {e?.getIntegerValueField(.eventSourceUserData)==eventTag}
    static func post(_ e:CGEvent?,to pid:pid_t?=nil) {
        e?.setIntegerValueField(.eventSourceUserData,value:eventTag)
        if let pid {e?.postToPid(pid);return}
        e?.post(tap:.cghidEventTap)
    }
    static func press(_ name:String,to pid:pid_t?=nil) {
        guard let (code,cmd)=Step.keys[name] else{return}
        for down in [true,false] {
            let e=CGEvent(keyboardEventSource:nil,virtualKey:code,keyDown:down)
            e?.flags=cmd ? .maskCommand:[];post(e,to:pid)
        }
    }
    static func click(_ p:CGPoint,to pid:pid_t?=nil) {
        for type in [CGEventType.leftMouseDown,.leftMouseUp] {
            let e=CGEvent(mouseEventSource:nil,mouseType:type,mouseCursorPosition:p,mouseButton:.left)
            e?.setIntegerValueField(.mouseEventClickState,value:1);post(e,to:pid)
        }
    }
    static func type(_ s:String,to pid:pid_t?=nil) {
        var chunk=[UniChar]()
        func flush(){
            if chunk.isEmpty{return}
            for down in [true,false] {
                let e=CGEvent(keyboardEventSource:nil,virtualKey:0,keyDown:down)
                e?.flags=[];e?.keyboardSetUnicodeString(stringLength:chunk.count,unicodeString:chunk);post(e,to:pid)
            }
            chunk=[]
        }
        for c in s.unicodeScalars {if chunk.count>=(pid==nil ? 18:1){flush()};chunk+=c.utf16}
        flush()
    }
    static func scroll(_ d:Int,at p:CGPoint,to pid:pid_t?=nil){
        let e=CGEvent(scrollWheelEvent2Source:nil,units:.pixel,wheelCount:1,wheel1:Int32(d),wheel2:0,wheel3:0)
        e?.location=p;post(e,to:pid)
    }
}
