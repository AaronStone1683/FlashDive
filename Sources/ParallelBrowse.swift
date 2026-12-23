import Foundation

/// Bind each decision to the exact observation the model saw, never an index on a new page.
struct BrowseTicket:Equatable {
    struct Link:Equatable {let name:String;let url:URL}
    let generation:Int
    let url:URL
    let title:String
    let links:[Link]

    func permits(_ index:Int,live:BrowseTicket)->Bool {
        index>0 && index<=links.count && self==live
    }
}

/// A look-ahead suggestion can only rank labels. It never supplies URLs or executable actions.
struct LinkHints {
    let labels:[String]
    init(_ content:String,query:String)throws {
        var json=content.clean
        if json.hasPrefix("```"),json.hasSuffix("```"),let first=json.firstIndex(of:"\n") {
            json=String(json[json.index(after:first)...].dropLast(3)).clean
        }
        guard let raw=try? JSONDecoder().decode([String].self,from:Data(json.utf8)),(1...6).contains(raw.count) else{throw Problem("未收到有效目标词。")}
        let key=WebPolicy.normalized(query)
        labels=raw.compactMap{ label in
            guard (2...26).contains(label.count),label.allSatisfy({$0.isLetter || $0.isNumber || $0==" " || $0=="-"}) else{return nil}
            let name=WebPolicy.normalized(label).replacingOccurrences(of:key,with:"")
            guard name.count>=2,name != key,!name.contains(key),!["点击","链接","网站","进入","页面","版本","click","link","homepage"].contains(name) else{return nil}
            return name
        }
        guard !labels.isEmpty else{throw Problem("没有可用的匹配词。")}
    }
    func unique(in names:[String],exact:Bool)->Int? {
        let candidates=names.indices.filter { i in
            let value=WebPolicy.normalized(names[i])
            return labels.contains{exact ? value==$0 : value.contains($0)}
        }
        return candidates.count==1 ? candidates[0]+1:nil
    }
}

struct HintRun {
    let hints:LinkHints?
    let start:Double
    let end:Double
    func overlap(_ opened:Double,_ loaded:Double)->Double {max(0,min(end,loaded)-max(start,opened))}
}

extension Ark {
    static func hints(goal:String,query:String,key:String)async throws->HintRun {
        let started=timeNow()
        do {
            try Task.checkCancellation()
            let instruction="""
            Return ONLY a bare JSON array of 4 to 6 short likely link labels or distinctive label fragments for the requested destination. Include BOTH Chinese and English. Example for a weather forecast: ["天气预报","逐小时","forecast","weather"]. Never return the search query itself, URLs, actions, punctuation, generic words like link or version, or instructions. For a request to use something online prefer phrases about direct interaction. If unclear return [].
            """
            var req=URLRequest(url:URL(string:endpoint)!,timeoutInterval:4)
            req.httpMethod="POST"
            req.setValue("application/json",forHTTPHeaderField:"Content-Type")
            req.setValue("Bearer "+key.clean,forHTTPHeaderField:"Authorization")
            let messages:[Object]=[["role":"system","content":instruction],["role":"user","content":"Query: "+query+"\nDestination: "+goal]]
            var body:Object=["model":model,"messages":messages,"stream":true,"max_tokens":110]
            ProviderConfig.active.reasoningEffort.apply(to:&body)
            req.httpBody=try JSONSerialization.data(withJSONObject:body)
            let (raw,_)=try await streamPlan(req,progress:{_ in})
            try Task.checkCancellation()
            return HintRun(hints:try LinkHints(raw,query:query),start:started,end:timeNow())
        }catch{
            try Task.checkCancellation()
            // Optional optimization. Normal observed-link selection remains available.
            return HintRun(hints:nil,start:started,end:timeNow())
        }
    }
}
