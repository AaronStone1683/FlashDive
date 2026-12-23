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
        var reasoningTokens:Int? = nil
        var label:String {String(format:"响应 %.2f · 首字 %.2f · 完整 %.2f s",headers,firstText,complete)}
    }
    struct PlanStream {
        let expected:String
        init(expected:String=Ark.model){self.expected=expected}
        private(set) var text=""
        private(set) var reasoningTokens:Int?
        private var stopped=false
        private var size=0
        private var modelID:String?
        mutating func consume(_ payload:String)throws {
            size+=payload.utf8.count
            let bad=Problem("模型计划流格式、结束标记或模型不符，已停止。")
            guard size<=512_000,
                  let event=try JSONSerialization.jsonObject(with:Data(payload.utf8)) as? Object else{throw bad}
            if expected==CodexBridge.model,event["error"] != nil {throw CodexBridge.failure(502)}
            guard let id=event["model"] as? String,(expected==Ark.model ? Ark.accepts(id):id==expected),modelID==nil || modelID==id,
                  event["error"]==nil,let choices=event["choices"] as? [Object],choices.count<=1 else{throw bad}
            modelID=id
            // Missing usage means unknown, not zero. Never retain reasoning content.
            if let usage=event["usage"] as? Object,let details=usage["completion_tokens_details"] as? Object,
               let n=details["reasoning_tokens"] as? NSNumber,CFGetTypeID(n) != CFBooleanGetTypeID(),
               let count=n as? Int,count>=0 {reasoningTokens=count}
            guard let choice=choices.first else{return}
            // OpenAI-compatible role deltas can explicitly send refusal: null.
            // A non-null refusal (even if malformed) still invalidates the plan.
            guard !stopped,choice["index"] as? Int==0,let delta=choice["delta"] as? Object,
                  delta["tool_calls"]==nil,delta["function_call"]==nil,
                  delta["refusal"]==nil || delta["refusal"] is NSNull else{throw bad}
            if let chunk=delta["content"],!(chunk is NSNull) {
                guard let s=chunk as? String else{throw bad}
                text+=s
                guard text.utf8.count<=12_000 else{throw bad}
            }
            if let reason=choice["finish_reason"],!(reason is NSNull) {
                guard reason as? String=="stop" else{throw bad}
                stopped=true
            }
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
        let headers=timeNow()-start
        let http=(response as? HTTPURLResponse)?.statusCode ?? 0
        guard http==200 else {
            // Release the rejected stream without draining an untrusted body.
            bytes.task.cancel()
            if expected==CodexBridge.model {throw CodexBridge.failure(http)}
            if let response=response as? HTTPURLResponse {throw ArkHTTPFailure(response)}
            throw Problem("模型规划失败（HTTP \(http)），请检查权限、额度或请求参数。")
        }
        var stream=PlanStream(expected:expected)
        var first:Double?
        var checked=0
        for try await line in bytes.lines {
            try Task.checkCancellation()
            guard line.hasPrefix("data:") else{continue}
            let payload=String(line.dropFirst(5)).clean
            if payload=="[DONE]" {
                let text=try stream.finish()
                guard let first else{throw Problem("未收到计划正文。")}
                return (text,PlanTiming(headers:headers,firstText:first,complete:timeNow()-start,reasoningTokens:stream.reasoningTokens))
            }
            let offset=stream.text.utf8.count
            try stream.consume(payload)
            if let onText,stream.text.utf8.count>offset {
                try onText(String(decoding:stream.text.utf8.dropFirst(offset),as:UTF8.self))
            }
            if first==nil,!stream.text.clean.isEmpty {
                first=timeNow()-start
                await progress(String(format:"首字 %.2f s · 正在接收计划",first!))
            }
            if onText != nil {continue}
            // Parse complete prefixes in parallel with generation. No partial plan can cause a side effect.
            let parts=stream.text.components(separatedBy:"；")
            if parts.count>checked+1,parts.count<=8,let steps=try? Step.parse(parts.dropLast().joined(separator:"；")) {
                checked=parts.count-1
                await progress("已解析 \(steps.count) 步 · 正在接收计划")
            }
        }
        throw Problem("计划流中断，已丢弃未完成的步骤。")
    }
}
