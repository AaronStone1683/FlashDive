import Foundation

extension Ark {
    // Separate ephemeral sessions. Never persist cookies or credentials.
    static let transport=makeTransport(45)
    private static let astraTransport=makeTransport(120)
    private static func makeTransport(_ timeout:TimeInterval)->URLSession {
        let config=URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies=false
        config.urlCredentialStorage=nil
        config.urlCache=nil
        config.timeoutIntervalForResource=timeout
        return URLSession(configuration:config,delegate:ArkNoRedirect(),delegateQueue:nil)
    }

    /// No request body, token, inference or user data. HTTP 405 can still establish TLS.
    static func preconnect()async ->Bool {
        var req=URLRequest(url:URL(string:endpoint)!,timeoutInterval:4)
        req.httpMethod="HEAD"
        guard let (_,response)=try? await transport.data(for:req),let http=response as? HTTPURLResponse else{return false}
        return http.url?.host==req.url?.host && !(300...399).contains(http.statusCode)
    }
    struct PlanTiming {
        let headers:Double
        let firstText:Double
        let complete:Double
        var label:String {String(format:"响应 %.2f · 首字 %.2f · 完整 %.2f s",headers,firstText,complete)}
    }
    struct PlanStream {
        let expected:String
        init(expected:String=Ark.model){self.expected=expected}
        private(set) var text=""
        private(set) var stopped=false
        private var size=0
        private var modelID:String?
        @discardableResult
        mutating func consume(_ payload:String)throws -> String? {
            size+=payload.utf8.count
            let bad=Problem("模型计划流格式、结束标记或模型不符，已停止。")
            guard size<=512_000,
                  let event=try JSONSerialization.jsonObject(with:Data(payload.utf8)) as? Object else{throw bad}
            if expected==CodexBridge.model,!Ark.isAbsent(event["error"]) {throw CodexBridge.failure(502)}
            guard let id=event["model"] as? String,(expected==Ark.model ? Ark.accepts(id):id==expected),modelID==nil || modelID==id,
                  Ark.isAbsent(event["error"]) else{throw bad}
            let rawChoices:[Object]?=(stopped && Ark.isAbsent(event["choices"])) ? [] : event["choices"] as? [Object]
            guard let choices=rawChoices,choices.count<=1 else{throw bad}
            modelID=id
            guard let choice=choices.first else{return nil}
            guard !stopped,Ark.exactInt(choice["index"])==0,let delta=choice["delta"] as? Object,
                  Ark.isAbsent(delta["role"]) || delta["role"] is String,
                  Ark.isAbsent(delta["tool_calls"]),Ark.isAbsent(delta["function_call"]),Ark.isAbsent(delta["refusal"]) else{throw bad}
            var added:String?
            if let chunk=delta["content"],!(chunk is NSNull) {
                guard let s=chunk as? String else{throw bad}
                if !s.isEmpty {
                    text+=s
                    guard text.utf8.count<=12_000 else{throw bad}
                    added=s
                }
            }
            if let reason=choice["finish_reason"],!(reason is NSNull) {
                guard reason as? String=="stop" else{throw bad}
                stopped=true
            }
            return added
        }
        func finish()throws->String {
            guard stopped,!text.clean.isEmpty,text.clean != "REFUSE" else{throw Problem("模型未返回完整可用的计划。")}
            return text.clean
        }
    }

    static func streamPlan(_ request:URLRequest,expected:String=Ark.model,progress:@MainActor (String)->Void,onText:((String)throws->Void)?=nil)async throws->(String,PlanTiming) {
        if expected==CodexBridge.model {
            guard request.url?.absoluteString==CodexBridge.chat,request.httpMethod=="POST" else{throw Problem("本机模型地址不匹配。")}
            do{return try await readPlan(request,expected,CodexBridge.transport,progress,onText)}
            catch{throw CodexBridge.connection(error)}
        }
        return try await readPlan(request,expected,expected==DiveModel.astra.id ? astraTransport:transport,progress,onText)
    }

    private static func readPlan(_ request:URLRequest,_ expected:String,_ client:URLSession,_ progress:@MainActor (String)->Void,_ onText:((String)throws->Void)?)async throws->(String,PlanTiming) {
        let start=timeNow()
        let (bytes,response)=try await client.bytes(for:request)
        defer{bytes.task.cancel()}
        let headers=timeNow()-start
        let http=(response as? HTTPURLResponse)?.statusCode ?? 0
        if expected==CodexBridge.model,http != 200 {throw CodexBridge.failure(http)}
        guard http==200 else{throw Problem("模型规划失败（HTTP \(http)），请检查权限、额度或请求参数。")}
        var stream=PlanStream(expected:expected)
        var first:Double?
        var checked=0
        for try await line in bytes.lines {
            try Task.checkCancellation()
            guard line.hasPrefix("data:") else{continue}
            let payload=String(line.dropFirst(5)).clean
            if payload.isEmpty {continue}
            if payload=="[DONE]" {
                let text=try stream.finish()
                guard let first else{throw Problem("未收到计划正文。")}
                return (text,PlanTiming(headers:headers,firstText:first,complete:timeNow()-start))
            }
            if let chunk=try stream.consume(payload) {
                if let onText {try onText(chunk)}
                if first==nil,!stream.text.clean.isEmpty {
                    first=timeNow()-start
                    await progress(String(format:"首字 %.2f s · 正在接收计划",first!))
                }
                if onText == nil && chunk.contains("；") {
                    // Parse complete prefixes in parallel with generation. No partial plan can cause a side effect.
                    let parts=stream.text.components(separatedBy:"；")
                    if parts.count>checked+1,parts.count<=8,let steps=try? Step.parse(parts.dropLast().joined(separator:"；")) {
                        checked=parts.count-1
                        await progress("已解析 \(steps.count) 步 · 正在接收计划")
                    }
                }
            }
        }
        try Task.checkCancellation()
        if stream.stopped {
            let text=try stream.finish()
            guard let first else{throw Problem("未收到计划正文。")}
            return (text,PlanTiming(headers:headers,firstText:first,complete:timeNow()-start))
        }
        throw Problem("计划流中断，已丢弃未完成的步骤。")
    }
}
