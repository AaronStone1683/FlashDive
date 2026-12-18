import AppKit
import Vision
import ScreenCaptureKit
import CoreImage

func timeNow() -> Double { ProcessInfo.processInfo.systemUptime }
struct Problem: LocalizedError {
    let errorDescription: String?
    init(_ s:String){errorDescription=s}
}
extension String {
    var clean: String {trimmingCharacters(in:.whitespacesAndNewlines)}
    var folded: String {lowercased().filter { !$0.isWhitespace }}
}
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
final class Feed:NSObject,SCStreamOutput,SCStreamDelegate {
    private struct PendingFrame {
        let buffer:CVPixelBuffer
        let serial:Int
        let stamp:Double
    }
    private struct Waiter {
        let after:Int
        let continuation:CheckedContinuation<Shot,Error>
    }
    private struct State {
        var stream:SCStream?
        var rect=CGRect.zero
        var windowID:CGWindowID=0
        var owner:pid_t=0
        var last:Shot?
        var pending:PendingFrame?
        var failure:String?
        var count=0
        var stopped=false
        var waiters:[UUID:Waiter]=[:]
        var cancelledWaiters:Set<UUID>=[]
    }
    private let lock=NSLock()
    private var state=State()
    private let queue=DispatchQueue(label:"dive.frames",qos:.userInitiated)
    private let ci=CIContext(options:[.cacheIntermediates:false])
    @MainActor var lastPress=0
    private func withLock<T>(_ body:(inout State)->T)->T {
        lock.lock()
        defer { lock.unlock() }
        return body(&state)
    }
    var rect:CGRect { withLock { $0.rect } }
    var windowID:CGWindowID { withLock { $0.windowID } }
    var owner:pid_t { withLock { $0.owner } }
    var error:String? { withLock { $0.failure } }
    var isStopped:Bool { withLock { $0.stopped } }
    var hasStream:Bool { withLock { $0.stream != nil } }
    var waiterCount:Int { withLock { $0.waiters.count } }
    private func render(_ pending:PendingFrame)->Shot? {
        let frame=CIImage(cvPixelBuffer:pending.buffer)
        guard let cg=ci.createCGImage(frame,from:frame.extent) else{return nil}
        return Shot(image:cg,serial:pending.serial,stamp:pending.stamp)
    }
    var current:Shot? {
        let snapshot:(last:Shot?,pending:PendingFrame?)=withLock { state in
            guard !state.stopped else{return (nil,nil)}
            if let pending=state.pending,pending.serial>(state.last?.serial ?? 0) {
                return (state.last,pending)
            }
            return (state.last,nil)
        }
        guard let pending=snapshot.pending else{return snapshot.last}
        guard let shot=render(pending) else {
            return withLock { state in
                if state.pending?.serial==pending.serial {state.pending=nil}
                return state.stopped ? nil:state.last
            }
        }
        return withLock { state in
            guard !state.stopped else{return nil}
            if state.last==nil || shot.serial>state.last!.serial {state.last=shot}
            if state.pending?.serial==shot.serial {state.pending=nil}
            return state.last
        }
    }
    private func waitForFrame(after serial:Int) async throws -> Shot {
        try Task.checkCancellation()
        let id=UUID()
        defer { withLock { _=$0.cancelledWaiters.remove(id) } }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont:CheckedContinuation<Shot,Error>) in
                enum Decision {
                    case resume(Result<Shot,Error>)
                    case materialize(PendingFrame)
                    case waiting
                }
                let decision:Decision=withLock { state in
                    if state.cancelledWaiters.remove(id) != nil {return .resume(.failure(CancellationError()))}
                    if let failure=state.failure {return .resume(.failure(Problem(failure)))}
                    if state.stopped {return .resume(.failure(Problem("窗口采集已结束。")))}
                    if let pending=state.pending,pending.serial>serial,pending.serial>(state.last?.serial ?? 0) {
                        return .materialize(pending)
                    }
                    if let shot=state.last,shot.serial>serial {return .resume(.success(shot))}
                    state.waiters[id]=Waiter(after:serial,continuation:cont)
                    return .waiting
                }
                switch decision {
                case .resume(let result):
                    cont.resume(with:result)
                case .waiting:
                    break
                case .materialize(let pending):
                    let rendered=render(pending)
                    let followUp:Result<Shot,Error>?=withLock { state in
                        if let shot=rendered {
                            if !state.stopped {
                                if state.last==nil || shot.serial>state.last!.serial {state.last=shot}
                                if state.pending?.serial==shot.serial {state.pending=nil}
                            }
                            if state.cancelledWaiters.remove(id) != nil {return .failure(CancellationError())}
                            if let failure=state.failure {return .failure(Problem(failure))}
                            if state.stopped {return .failure(Problem("窗口采集已结束。"))}
                            return .success(shot)
                        }
                        if state.pending?.serial==pending.serial {state.pending=nil}
                        if state.cancelledWaiters.remove(id) != nil {return .failure(CancellationError())}
                        if let failure=state.failure {return .failure(Problem(failure))}
                        if state.stopped {return .failure(Problem("窗口采集已结束。"))}
                        if let shot=state.last,shot.serial>serial {return .success(shot)}
                        state.waiters[id]=Waiter(after:serial,continuation:cont)
                        return nil
                    }
                    if let followUp {cont.resume(with:followUp)}
                }
            }
        } onCancel: {
            let waiter:Waiter?=withLock { state in
                if let existing=state.waiters.removeValue(forKey:id) {return existing}
                state.cancelledWaiters.insert(id)
                return nil
            }
            waiter?.continuation.resume(throwing:CancellationError())
        }
    }
    func frame(after serial:Int,timeout:Double)async throws->Shot {
        try Task.checkCancellation()
        if let error {throw Problem(error)}
        if let shot=current,shot.serial>serial {return shot}
        return try await withThrowingTaskGroup(of:Shot.self){ group in
            defer{group.cancelAll()}
            group.addTask { [self] in
                try await waitForFrame(after:serial)
            }
            group.addTask {
                try await Task.sleep(for:.seconds(max(0.01,timeout)))
                throw Problem("等待目标窗口更新超时。")
            }
            guard let shot=try await group.next() else{throw CancellationError()}
            return shot
        }
    }
    func start(_ pid:pid_t,pinned:CGWindowID?=nil,layer:Int=0) async throws {
        try Task.checkCancellation()
        let list=try await SCShareableContent.excludingDesktopWindows(true,onScreenWindowsOnly:true)
        try Task.checkCancellation()
        let candidates=list.windows.filter{(pinned==nil || $0.windowID==pinned) && $0.owningApplication?.processID==pid && Int($0.windowLayer)==layer && (layer==0 || pinned != nil) && $0.frame.width>45 && $0.frame.height>26}
        let order=windowList()
        guard let w=order.compactMap({row in candidates.first{$0.windowID==row[kCGWindowNumber as String] as? UInt32}}).first else {throw Problem("找不到目标窗口。请先打开应用窗口并取消最小化。")}
        let frame=w.frame
        let cfg=SCStreamConfiguration()
        let scale=min(2,1800/max(frame.width,frame.height))
        cfg.width=Int(frame.width*scale);cfg.height=Int(frame.height*scale)
        cfg.minimumFrameInterval=CMTime(value:1,timescale:10)
        if pinned != nil {cfg.includeChildWindows=false}
        cfg.showsCursor=false;cfg.queueDepth=4;cfg.ignoreShadowsSingleWindow=true
        cfg.pixelFormat=kCVPixelFormatType_32BGRA
        let stream=SCStream(filter:SCContentFilter(desktopIndependentWindow:w),configuration:cfg,delegate:self)
        let accepted:Bool=withLock { state in
            guard !state.stopped else{return false}
            state.rect=frame;state.windowID=w.windowID;state.owner=pid;state.stream=stream
            return true
        }
        guard accepted else{throw CancellationError()}
        do {
            try stream.addStreamOutput(self,type:.screen,sampleHandlerQueue:queue)
            try Task.checkCancellation()
            try await stream.startCapture()
        } catch {
            stop()
            throw error
        }
        if Task.isCancelled || isStopped {
            let hadStream=withLock { $0.stream === stream }
            stop()
            if !hadStream {stopStream(stream)}
            throw CancellationError()
        }
    }
    private func stopStream(_ stream:SCStream) { stream.stopCapture(completionHandler:{_ in}) }
    func stop(){
        let (stream,waiters,message):(SCStream?,[Waiter],String)=withLock { state in
            state.stopped=true
            let s=state.stream
            state.stream=nil;state.last=nil;state.pending=nil
            let pendingWaiters=Array(state.waiters.values)
            state.waiters.removeAll()
            return (s,pendingWaiters,state.failure ?? "窗口采集已结束。")
        }
        for waiter in waiters {waiter.continuation.resume(throwing:Problem(message))}
        if let stream {stopStream(stream)}
    }
    func fail(_ message:String) {
        let (waiters,reason):([Waiter],String)=withLock { state in
            if state.failure==nil {state.failure=message}
            let reason=state.failure ?? message
            state.stopped=true
            state.stream=nil;state.last=nil;state.pending=nil
            let pendingWaiters=Array(state.waiters.values)
            state.waiters.removeAll()
            return (pendingWaiters,reason)
        }
        for waiter in waiters {waiter.continuation.resume(throwing:Problem(reason))}
    }
    func receive(pixelBuffer:CVPixelBuffer,stamp:Double=timeNow()) {
        let toRender:PendingFrame?=withLock { state in
            guard !state.stopped else{return nil}
            state.count+=1
            let pending=PendingFrame(buffer:pixelBuffer,serial:state.count,stamp:stamp)
            state.pending=pending
            let hasWaiter=state.waiters.values.contains{pending.serial>$0.after}
            return hasWaiter ? pending:nil
        }
        guard let pending=toRender else{return}
        guard let shot=render(pending) else {
            withLock { state in
                if state.pending?.serial==pending.serial {state.pending=nil}
            }
            return
        }
        let readyWaiters:[Waiter]=withLock { state in
            guard !state.stopped else{return []}
            if state.last==nil || shot.serial>state.last!.serial {state.last=shot}
            if state.pending?.serial==shot.serial {state.pending=nil}
            let readyIDs=state.waiters.compactMap{shot.serial>$0.value.after ? $0.key:nil}
            return readyIDs.compactMap{state.waiters.removeValue(forKey:$0)}
        }
        for waiter in readyWaiters {waiter.continuation.resume(returning:shot)}
    }
    func stream(_ stream:SCStream,didStopWithError error:Error) { fail(error.localizedDescription) }
    func stream(_ stream:SCStream,didOutputSampleBuffer buffer:CMSampleBuffer,of type:SCStreamOutputType){
        guard type == .screen, let attachments=CMSampleBufferGetSampleAttachmentsArray(buffer,createIfNecessary:false) as? [[SCStreamFrameInfo:Any]], let status=attachments.first?[.status] as? Int, status==SCFrameStatus.complete.rawValue, let pb=buffer.imageBuffer else{return}
        receive(pixelBuffer:pb)
    }
}
func windowList()->[[String:Any]] {
    CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements],kCGNullWindowID) as? [[String:Any]] ?? []
}
func verifyPoint(_ p:CGPoint,feed:Feed) throws {
    let owner=feed.owner,windowID=feed.windowID,rect=feed.rect
    var obj:AXUIElement?
    var pid:pid_t=0
    let hit=AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(),Float(p.x),Float(p.y),&obj)
    if let obj,hit == .success {AXUIElementGetPid(obj,&pid)}
    if pid>0 && pid != owner {throw Problem("点击位置属于其他应用，已停止。")}
    for row in windowList() {
        guard let layer=row[kCGWindowLayer as String] as? Int, layer>=0,
              let b=row[kCGWindowBounds as String] as? [String:CGFloat],
              let x=b["X"],let y=b["Y"],let w=b["Width"],let h=b["Height"] else{continue}
        let r=CGRect(x:x,y:y,width:w,height:h)
        if !r.contains(p){continue}
        if layer>0 && pid==owner && row[kCGWindowOwnerPID as String] as? pid_t != owner {continue}
        if row[kCGWindowOwnerPID as String] as? pid_t==getpid() && layer==Int(NSWindow.Level.statusBar.rawValue){continue}
        guard row[kCGWindowNumber as String] as? UInt32==windowID, abs(x-rect.minX)<2,abs(y-rect.minY)<2,abs(w-rect.width)<2,abs(h-rect.height)<2 else {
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
