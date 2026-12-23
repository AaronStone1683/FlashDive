import Foundation

enum TraceChecks {
    static func verify(_ dir:URL)throws {
        let root=dir.appendingPathComponent("test-traces")
        let goal="private fixture", sentinel="sk-123456TEST"
        for detail in [false,true] {
            let failure=Problem("trace storage or filtering failed")
            guard let trace=DiveTrace(detailed:detail,root:root) else{throw failure}
            trace.record("start",text:goal)
            trace.record("observe",["frame":1],jpeg:Data([1,2,3]))
            let a=try DiveAction("type,"+goal,goal:goal)
            trace.record("proposal",["action":trace.action(a)])
            let reply=DiveReplyTrace(trace,frame:1)
            reply.append("type,sk-");reply.append("123456TEST")
            if detail {reply.complete(timing:.init(headers:0,firstText:0,complete:0))}
            reply.complete();reply.append("late-output");reply.complete()
            trace.failure(Problem("输入协议只接受指令原文"),frame:1,phase:"loop")
            trace.finish("failed")
            trace.finish("ignore-duplicate")
            let path=trace.folder.appendingPathComponent("events.jsonl")
            let raw=try String(contentsOf:path,encoding:.utf8)
            let rows=try raw.split(separator:"\n").map{try JSONSerialization.jsonObject(with:Data($0.utf8)) as? [String:Any]}
            guard rows.compactMap({$0?["seq"] as? Int})==Array(1...6),rows[5]?["result"] as? String=="failed",
                  rows[3]?["event"] as? String=="received",rows[3]?["streamComplete"] as? Bool==detail,
                  !raw.contains("late-output"),!raw.contains(sentinel),raw.contains(goal)==detail,raw.contains("[redacted]")==detail,
                  FileManager.default.fileExists(atPath:trace.folder.appendingPathComponent("frame-2.jpg").path)==detail,
                  (try FileManager.default.attributesOfItem(atPath:path.path)[.posixPermissions] as? NSNumber)?.intValue==0o600 else{throw failure}
        }
        print("TRACE PASS · JSONL, permissions, privacy, segmented output, single completion")
    }
}
