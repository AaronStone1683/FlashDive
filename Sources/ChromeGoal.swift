import Foundation

/// A browser request is bound to the user's domain and literal query before any keyboard events.
struct ChromeGoal {
    static let bundle="com.google.Chrome"
    static let sample="在chrome，打开baidu.com，搜索deepseek"
    struct Engine {
        let host:String
        let aliases:[String]
        let path:String
        let key:String
    }
    static let engines=[
        Engine(host:"www.baidu.com",aliases:["百度","baidu"],path:"/s",key:"wd"),
        Engine(host:"www.bing.com",aliases:["必应","bing"],path:"/search",key:"q"),
        Engine(host:"www.google.com",aliases:["谷歌搜索","google搜索"],path:"/search",key:"q"),
        Engine(host:"duckduckgo.com",aliases:["duckduckgo"],path:"/",key:"q")
    ]
    let home:URL
    let query:String?
    let engine:Engine?
    static let invalid=Problem("请指定公开网站和搜索词，例如「在 Chrome 打开 baidu.com，搜索天气」。")
    static func stripped(_ goal:String)->String {
        goal.replacingOccurrences(of:#"(?i)^\s*(?:请|帮我|请帮我)?\s*(?:(?:用|使用|在|启动|打开|进入|切换到)\s*)?(?:(?:google\s*)?chrome(?:浏览器)?|谷歌浏览器)(?![a-z0-9.])\s*(?:里|中|上)?[\s,，、。]*"#,with:"",options:.regularExpression).clean
    }
    static func routes(_ goal:String,selected:Bool)->Bool {
        let raw=goal.clean
        guard !raw.contains("；"),!raw.contains(";"),!raw.contains("\n") else{return false}
        let rest=stripped(raw)
        return (selected || rest != raw) && (rest.range(of:#"(?i)搜索|搜一下|搜一搜|百度一下|检索|\bsearch\b|[a-z0-9-]+\.[a-z]{2,}"#,options:.regularExpression) != nil)
    }
    static func hostKey(_ host:String)->String {
        let h=host.lowercased()
        return h.hasPrefix("www.") ? String(h.dropFirst(4)):h
    }
    static func split(_ goal:String)->(String,String?) {
        let raw=stripped(goal).trimmingCharacters(in:CharacterSet(charactersIn:" 。！!"))
        guard let r=raw.range(of:#"(?i)(?:搜索一下|搜索|搜一下|搜一搜|百度一下|检索|\bsearch(?: for)?\s+)"#,options:.regularExpression) else{return (raw,nil)}
        let q=String(raw[r.upperBound...]).trimmingCharacters(in:CharacterSet(charactersIn:" \t,，:：‘’“”「」\""))
        return (String(raw[..<r.lowerBound]),q)
    }
    static func decode(_ raw:String,goal:String)throws->Self {
        let data=Data(raw.utf8)
        let decoder=JSONDecoder()
        let args:[String?]
        if let pair=try? decoder.decode([String?].self,from:data){args=pair}
        else if let rows=try? decoder.decode([[String?]].self,from:data),rows.count==1 {args=rows[0]}
        else {throw invalid}
        guard args.count==2,let site=args[0] else{throw invalid}
        let literal=split(goal).1
        let query=literal?.lowercased()==args[1]?.lowercased() ? literal:args[1]
        return try Self(goal:goal,site:site,query:query)
    }
    static func local(_ goal:String)throws->Self {
        let (prefix,query)=split(goal)
        let site=prefix.replacingOccurrences(of:#"(?i)^(?:请帮我|请|帮我)?\s*(?:在|打开|访问|进入|前往|open\s+)?\s*"#,with:"",options:.regularExpression)
            .replacingOccurrences(of:#"[\s,，、。]*(?:然后|再|并|上|里|中)?\s*$"#,with:"",options:.regularExpression)
        if let q=query,q.range(of:#"[，,。](?:再|然后|打开|进入|点击|查找|找到)"#,options:.regularExpression) != nil {throw invalid}
        return try Self(goal:goal,site:site,query:query)
    }
    init(goal:String,site:String,query:String?)throws {
        let (prefix,literal)=Self.split(goal)
        let context=prefix.lowercased()
        let raw=site.clean.lowercased().replacingOccurrences(of:#"^https://"#,with:"",options:.regularExpression)
        let host=raw.hasSuffix("/") ? String(raw.dropLast()):raw
        let engine=Self.engines.first{Self.hostKey($0.host)==Self.hostKey(host) || $0.aliases.contains(host)}
        let implicit=host.isEmpty && query != nil && prefix.clean.isEmpty
        let target=implicit ? Self.engines[0]:engine
        let chosen=target?.host ?? host
        guard goal.count<=320,goal.rangeOfCharacter(from:.controlCharacters)==nil,!context.contains("http://"),
              !context.contains("@"),!context.contains("%"),!context.contains("\\"),
              let url=URL(string:"https://"+chosen+"/"),url.host==chosen,WebPolicy.validSite(url) else{throw Self.invalid}
        let pattern=#"(?i)(?:[a-z0-9-]+\.)+[a-z]{2,}"#
        let matches=try NSRegularExpression(pattern:pattern).matches(in:context,range:NSRange(context.startIndex...,in:context))
        if let match=matches.first {
            let named=(context as NSString).substring(with:match.range)
            guard matches.count==1,Self.hostKey(named)==Self.hostKey(chosen),
                  let range=Range(match.range,in:context),
                  String(context[range.upperBound...]).range(of:#"^/?(?:[\s,，。、“”」]*|[\s,，。]*(?:上|里|中|然后|并|再|进行|并在站内)\s*)$"#,options:.regularExpression) != nil else{throw Self.invalid}
        } else {
            guard let target,implicit || target.aliases.contains(where:context.contains) ||
                    (target.host==Self.engines[0].host && context.clean.isEmpty) else{throw Self.invalid}
        }
        if let q=query {
            guard (1...100).contains(q.count),q==q.clean,q.rangeOfCharacter(from:.controlCharacters)==nil,
                  goal.contains(q),!q.contains("@"),!q.contains("://"),
                  !["密码","密钥","验证码","password","api_key","token="].contains(where:q.lowercased().contains),
                  literal==nil || literal==q else{throw Self.invalid}
        } else if literal != nil {throw Self.invalid}
        self.home=url;self.engine=target;self.query=query
    }
    func sameSite(_ url:URL)->Bool {
        guard url.scheme=="https",url.user==nil,url.password==nil,url.port==nil,let host=url.host else{return false}
        return Self.hostKey(host)==Self.hostKey(home.host!) || (engine?.host=="www.bing.com" && host=="cn.bing.com")
    }
    var results:URL? {
        guard let query,let engine else{return nil}
        var parts=URLComponents(url:home,resolvingAgainstBaseURL:false)!
        parts.path=engine.path;parts.queryItems=[URLQueryItem(name:engine.key,value:query)]
        parts.percentEncodedQuery=parts.percentEncodedQuery?.replacingOccurrences(of:"+",with:"%2B")
        return parts.url
    }
    func verified(_ url:URL,title:String)->Bool {
        guard let query,sameSite(url),!title.isEmpty,title.folded.contains(query.folded),
              !Self.blocked(title),let parts=URLComponents(url:url,resolvingAgainstBaseURL:false) else{return false}
        let values=URLComponents(string:"https://local.invalid/?"+(parts.percentEncodedQuery ?? "").replacingOccurrences(of:"+",with:"%20"))?.queryItems ?? []
        if let engine {
            let params=values.filter{$0.name==engine.key || (engine.key=="wd" && $0.name=="word")}
            return parts.path==engine.path && params.count==1 && params.first?.value==query
        }
        return values.contains{$0.value==query}
    }
    static func blocked(_ title:String)->Bool {
        ["安全验证","访问验证","人机验证","captcha","verify you are human","unusual traffic","隐私设置错误","无法访问此网站","site can’t be reached"].contains(where:title.lowercased().contains)
    }
}

extension Ark {
    static func planChrome(_ goal:String,key:String)async throws->ChromeGoal {
        let policy="""
        你负责 Chrome 公开网站导航和站内搜索。严格输出含两个元素的一维 JSON 数组，例如 ["example.org","关键词"]。禁止嵌套数组。域名只用用户指定的主机名，不加路径。未指定站点的搜索用空字符串。搜索词逐字复制，保留大小写和空格，不加标点或解释。仅访问网站时第二项为 null。不要把 Chrome 当作搜索词。要求登录、敏感操作、打开搜索结果或有其他未支持步骤时只返回 stop。
        """
        let raw=try await shortPlan(goal,policy:policy,key:key,limit:150)
        return try ChromeGoal.decode(raw,goal:goal)
    }
    static func shortPlan(_ goal:String,policy:String,key:String,limit:Int)async throws->String {
        let messages:[Object]=[["role":"system","content":policy],["role":"user","content":goal]]
        var request=URLRequest(url:URL(string:endpoint)!,timeoutInterval:14)
        request.httpMethod="POST"
        request.setValue("Bearer "+key.clean,forHTTPHeaderField:"Authorization")
        request.setValue("application/json",forHTTPHeaderField:"Content-Type")
        var body:Object=["model":model,"messages":messages,"max_tokens":limit,"stream":true]
        ProviderConfig.active.reasoningEffort.apply(to:&body)
        request.httpBody=try JSONSerialization.data(withJSONObject:body)
        let (raw,_)=try await streamPlan(request,progress:{_ in})
        return raw
    }
}
