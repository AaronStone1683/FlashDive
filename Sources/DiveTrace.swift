import Foundation

/// Local diagnostics for visual tasks. Never serialize a URLRequest, headers, or a session.
/// Metadata mode has no goal, typed values, OCR labels, screenshots, or arbitrary error text.
final class DiveTrace: @unchecked Sendable {
    static let preference = "recordVisualTraces"
    static var root: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Glide/Traces", isDirectory: true)
    }
    static var enabled: Bool { (UserDefaults.standard.object(forKey: preference) as? Bool) ?? true }
    private let queue = DispatchQueue(label: "dev.glide.trace", qos: .utility)
    let folder: URL
    let detailed: Bool
    private let log: FileHandle
    private let start = timeNow()
    private var closed = false, sequence = 0, imageBytes = 0
    private let stamp = ISO8601DateFormatter()
    private let id = UUID().uuidString
    private let imageBudget = 32 * 1024 * 1024

    init?(detailed: Bool, root: URL = DiveTrace.root) {
        self.detailed = detailed
        folder = root.appendingPathComponent("run-" + id, isDirectory: true)
        let fm = FileManager.default
        do {
            let priv: [FileAttributeKey:Any] = [.posixPermissions: 0o700]
            try fm.createDirectory(at: root, withIntermediateDirectories: true, attributes: priv)
            guard try root.resourceValues(forKeys:[.isSymbolicLinkKey]).isSymbolicLink == false else {return nil}
            try fm.createDirectory(at: folder, withIntermediateDirectories: false, attributes: priv)
            let file = folder.appendingPathComponent("events.jsonl")
            guard fm.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {return nil}
            log = try FileHandle(forWritingTo: file)
            stamp.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            var values = URLResourceValues(); values.isExcludedFromBackup = true
            var local = folder; try? local.setResourceValues(values)
            queue.async { Self.prune(root) }
        } catch {return nil}
    }

    // Prune only recognized trace directories. Never remove a concurrent active run.
    private static func prune(_ root:URL) {
        let fm = FileManager.default
        let keys: Set<URLResourceKey> = [.isDirectoryKey,.isSymbolicLinkKey,.creationDateKey]
        guard let urls = try? fm.contentsOfDirectory(at:root,includingPropertiesForKeys:Array(keys)) else{return}
        let runs = urls.compactMap { u -> (URL,Date)? in
            guard u.lastPathComponent.hasPrefix("run-"), UUID(uuidString:String(u.lastPathComponent.dropFirst(4))) != nil,
                  let v = try? u.resourceValues(forKeys:keys), v.isDirectory==true, v.isSymbolicLink==false,
                  let t = v.creationDate, fm.fileExists(atPath:u.appendingPathComponent("events.jsonl").path) else{return nil}
            return (u,t)
        }.sorted{$0.1 > $1.1}
        for (i,run) in runs.enumerated() {
            let age = -run.1.timeIntervalSinceNow
            if age > 7*86400 || (i >= 30 && age > 600) {try? fm.removeItem(at:run.0)}
        }
    }
    private static func mask(_ text:String) -> String {
        String(text.prefix(4096)).replacingOccurrences(of:#"(?i)(?:bearer\s+|sk-|(?:api[_ -]?key|token|password|密码|验证码|密钥)\s*[:=：]?\s*)[^\s,，;；]+"#,
            with:"[redacted]",options:.regularExpression)
    }
    func action(_ a:DiveAction) -> String {
        if detailed {return Self.mask(a.row)}
        switch a.verb {
        case .hotkey,.press,.move,.scroll,.drag,.wait: return a.row
        case .click: return a.args.count>=2 ? a.row : "click,@[label]"
        default: return a.verb.rawValue
        }
    }
    func record(_ event:String, _ fields:[String:Any] = [:], text:String? = nil, jpeg:Data? = nil) {
        let now = Date(), elapsed = Int((timeNow()-start)*1000)
        let image = detailed ? jpeg : nil, content = detailed ? text : nil
        queue.async { [self] in
            guard !closed else{return}
            sequence += 1
            var row = fields
            row["event"] = event; row["seq"] = sequence; row["run"] = id
            row["time"] = stamp.string(from:now); row["ms"] = elapsed
            if let content {row["text"] = Self.mask(content)}
            if let image {
                if image.count + imageBytes <= imageBudget {
                    let name = "frame-\(sequence).jpg", url = folder.appendingPathComponent(name)
                    if FileManager.default.createFile(atPath:url.path,contents:image,attributes:[.posixPermissions:0o600]) {
                        imageBytes += image.count; row["jpeg"] = name
                    } else {row["imageError"] = "write"}
                } else {row["imageError"] = "size_limit"}
            }
            do {
                var line = try JSONSerialization.data(withJSONObject:row,options:[.sortedKeys])
                line.append(10); try log.write(contentsOf:line)
            } catch {NSLog("Glide: could not append local trace")}
        }
    }
    func finish(_ result:String) {
        record("end",["result":result])
        queue.sync {
            guard !closed else{return}
            closed=true; try? log.close()
        }
    }
    func failure(_ error:Error, frame:Int, phase:String) {
        var info:[String:Any] = ["frame":frame,"phase":phase,"kind":String(describing:type(of:error))]
        if let urlError=error as? URLError {info["urlCode"]=urlError.errorCode}
        if let http=error as? ArkHTTPFailure {
            info["httpStatus"]=http.status
            if let delay=http.retryAfter {info["retryAfterSeconds"]=delay}
        }
        let message=error.localizedDescription
        let tags=["输入协议","模型动作格式","无效参数","模型计划流","HTTP","中断","超时","未找到","失去焦点","权限","阻止连续重复","重新规划未解决问题","安全输入","已更新","遮挡","已变化","目标窗口","上限"]
        info["reason"]=tags.first(where:message.contains) ?? "other"
        record("error",info,text:message)
    }
}

/// The stream can fail while parsing a line or be cancelled before emitting a packet.
/// Keep only the bounded response content (not the request, headers or reasoning).
final class DiveReplyTrace: @unchecked Sendable {
    private let lock = NSLock()
    private var content="", bytes=0, first:Int?, closed=false
    private let start=timeNow(), trace:DiveTrace, frame:Int
    init(_ trace:DiveTrace,frame:Int){self.trace=trace;self.frame=frame}
    func append(_ delta:String) {
        lock.lock(); defer{lock.unlock()}
        guard !closed else{return}
        if first==nil {first=Int((timeNow()-start)*1000)}
        bytes+=delta.utf8.count
        if trace.detailed && content.utf8.count<4096 {content.append(delta)}
    }
    // The producer seals at [DONE], before yielding actionable proposals. The
    // consumer's deferred close is only a fallback for cancelled/failed streams.
    func complete(timing:Ark.PlanTiming?=nil) {
        lock.lock(); defer{lock.unlock()}
        guard !closed else{return}
        closed=true
        let elapsed=Int((timeNow()-start)*1000)
        if let count=timing?.reasoningTokens {trace.record("model_usage",["frame":frame,"reasoningTokens":count])}
        var info:[String:Any]=["frame":frame,"bytes":bytes,"elapsedMs":elapsed,"streamComplete":timing != nil]
        if let first {info["firstMs"]=first}
        trace.record("received",info,text:content)
    }
}
