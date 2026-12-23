import Foundation

enum DiveModel:String,CaseIterable {
    case astra="GPT-6.3 Astra",ark="DeepSeek",local="本地 GPT"
    var id:String {
        switch self {
        case .local:return CodexBridge.model
        case .ark:return Ark.model
        case .astra:return "gpt-6.3-astra"
        }
    }
    var endpoint:String {
        switch self {
        case .local:return CodexBridge.chat
        case .ark:return Ark.endpoint
        case .astra:return "https://portdan.com/v1/chat/completions"
        }
    }
    var service:String {
        switch self {
        case .local:return "Codex 云端（经本机 CodexBridge）"
        case .ark:return Ark.providerName
        case .astra:return "Portdan"
        }
    }
    func request(policy:String,input:String,jpeg:Data?,key:String,canvas:Bool=false,research:Bool=false)throws->URLRequest {
        guard !key.clean.isEmpty else{throw Problem(self == .local ? CodexBridge.missing:"请先配置 "+service+" 密钥。")}
        var r=URLRequest(url:URL(string:endpoint)!,timeoutInterval:self == .local ? 240:self == .astra ? 120:42)
        r.httpMethod="POST"
        r.setValue("Bearer "+key.clean,forHTTPHeaderField:"Authorization")
        r.setValue("application/json",forHTTPHeaderField:"Content-Type")
        let msgs:[Ark.Object]=[["role":"system","content":policy],Ark.visualMessage(input,jpeg)]
        var body:Ark.Object=["model":id,"messages":msgs,"stream":true]
        if self == .local {
            guard (jpeg?.count ?? 0)<=8*1024*1024 else{throw Problem("窗口图像超过 CodexBridge 的 8 MiB 限制。")}
        }else{body["max_tokens"]=(canvas || research) ? 1600:256}
        if self == .astra {body["reasoning_effort"]="low"}
        else if self == .ark {ProviderConfig.active.reasoningEffort.apply(to:&body)}
        r.httpBody=try JSONSerialization.data(withJSONObject:body)
        return r
    }
    func extract(_ goal:String,key:String,allowGuidance:Bool=false)async throws->String {
        let req=try request(policy:"仅逐字提取指令明确要求操作的首个应用名称。不要返回路径、搜索词、输入内容或解释。无明确应用只写 stop。"+(allowGuidance ? "只有用户请求对当前可见画面做只读指示、涂鸦、标记或教学且未指定其他应用时，返回 @canvas。":""),input:goal,jpeg:nil,key:key)
        return try await Ark.streamPlan(req,expected:id,progress:{_ in}).0
    }
}

extension DiveAction {
    static var rules:String {PromptCatalog.snapshot().text("actions")}
}

enum DivePacket {
    case tick,line(DiveAction),chunk([DiveAction]),ink(InkCommand),turn(DiveTurn),end(Ark.PlanTiming)
}
struct DiveStream {
    let events:AsyncThrowingStream<DivePacket,Error>
    let producer:Task<Void,Never>,observer:Task<Void,Never>
    init(_ request:URLRequest,model:DiveModel,goal:String,values:Set<String>=[],reply:DiveReplyTrace?=nil,research:Bool=false) {
        let (events,sink)=AsyncThrowingStream<DivePacket,Error>.makeStream()
        self.events=events
        producer=Task.detached {
            var rows=PlannerRows(goal:goal,values:values)
            var proposed=[DiveAction]()
            func buffer(_ packets:[DivePacket]) {
                for packet in packets {
                    if case .line(let action)=packet {proposed.append(action)}
                    else {sink.yield(packet)} // ink remains read-only pending .end
                }
            }
            do {
                let result=try await Ark.streamPlan(request,expected:model.id,progress:{_ in}){ piece in
                    try Task.checkCancellation()
                    reply?.append(piece)
                    if !research {buffer(try rows.feed(piece))}
                }
                try Task.checkCancellation()
                reply?.complete(timing:result.1)
                if research {
                    // Wait for finish_reason=stop and [DONE]; never act on partial JSON.
                    sink.yield(.turn(try DiveTurn(result.0,goal:goal,values:values)))
                } else {
                    // All GUI proposals wait for stop + [DONE]. A truncated or mixed
                    // response must not execute a valid-looking prefix.
                    buffer(try rows.feed("",final:true))
                    if proposed.count>1 {sink.yield(.chunk(proposed))}
                    else if let first=proposed.first {sink.yield(.line(first))}
                }
                sink.yield(.end(result.1));sink.finish()
            }catch{sink.finish(throwing:error)}
        }
        observer=Task.detached {
            while !Task.isCancelled {
                do{try await Task.sleep(for:.milliseconds(120))}catch{return}
                if case .terminated=sink.yield(.tick){return}
            }
        }
    }
    func cancel(){producer.cancel();observer.cancel()}
}
