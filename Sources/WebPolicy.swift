import Foundation

/// Navigation is constrained by the user's starting point and ordered destinations.
struct WebPolicy {
    let brand:String
    let startURL:URL?
    let targets:[String]
    let searchOnly:Bool
    let resultGoal:String?
    var parallelGoal:String? {
        if let resultGoal {return resultGoal}
        guard let first=targets.first,Self.names(first).count==1,first.count>=4 else{return nil}
        return first
    }
    var docs:Bool {targets.contains(where:Self.documentation)}
    var api:Bool {targets.contains{$0.folded.contains("api")}}
    static let choices=24
    static let hint="例如「搜索 大熊猫 栖息地」或「打开 python.org，找到 Community」。"
    private static let aliases=[
        ["价格","定价","价格页","价格方案","pricing","plans","plans and pricing","价格与方案"],
        ["隐私","隐私政策","隐私声明","privacy","privacy policy","privacy notice"],
        ["博客","官方博客","blog","blogs"],["新闻","news","newsroom","新闻中心"],
        ["支持","帮助中心","支持中心","help center","support","help"],
        ["社区","community"],["关于","关于我们","about","about us"],
        ["活动","events","upcoming events"],["工作机会","招聘","careers","jobs"],
        ["入门","快速入门","快速开始","quickstart","getting started","get started"],
        ["文档","开发文档","文档中心","documentation","docs","documents"],
        ["api文档","api docs","api documentation","api reference","api参考","api开发文档"],
        ["更新日志","版本历史","changelog","release notes","更新记录"],
        ["教程","tutorial","tutorials"],["常见问题","faq","faqs","frequently asked questions"],
        ["产品","products"],["安全","security"],["研究","research"]
    ]
    static func normalized(_ s:String)->String {
        s.lowercased().filter{$0.isLetter || $0.isNumber}
    }
    static func names(_ target:String)->[String] {
        let key=normalized(target)
        let group=aliases.first{$0.contains{normalized($0)==key}} ?? []
        return [key]+group.map(normalized).filter{$0 != key}
    }
    static func documentation(_ s:String)->Bool {
        ["docs","documentation","文档","reference","开发指南"].contains(where:s.lowercased().contains)
    }
    func isDocumentTitle(_ title:String)->Bool {
        Self.documentation(title) && (!api || title.folded.contains("api"))
    }
    static func validSite(_ url:URL)->Bool {
        guard url.scheme=="https",url.user==nil,url.password==nil,url.port==nil,
              url.query==nil,url.fragment==nil,let host=url.host?.lowercased(),
              host.range(of:#"^(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,24}$"#,options:.regularExpression) != nil,
              let suffix=host.split(separator:".").last,
              !["local","localhost","lan","test","invalid","internal","home","arpa","onion"].contains(String(suffix)),
              !host.hasSuffix(".localhost"), !host.hasSuffix(".localdomain") else{return false}
        let path=(url.path.removingPercentEncoding ?? url.path).lowercased()
        return ["","html","htm","php","aspx"].contains(url.pathExtension.lowercased())
            && path.range(of:#"(^|[/_.-])(login|signin|signup|logout|signout|admin|register|account|settings|checkout|cart|purchase|delete|remove|unsubscribe|download|oauth|auth|pay|reset|confirm|subscribe|token|authorize|billing)([/_.-]|$)"#,options:.regularExpression)==nil
    }
    init(_ goal:String)throws {
        func replace(_ text:String,_ pattern:String,_ replacement:String="")->String {
            text.replacingOccurrences(of:pattern,with:replacement,options:[.regularExpression,.caseInsensitive]).clean
        }
        let problem=Problem(Self.hint)
        guard (2...300).contains(goal.count),goal.rangeOfCharacter(from:.controlCharacters)==nil,
              !goal.contains("；"),!goal.contains(";"),!goal.contains("http://") else{throw problem}
        var raw=replace(goal,#"^[请帮我 ]*(?:打开(?:浏览器|Safari)|启动(?:浏览器|Safari))\s*[,，]?\s*"#)
        raw=replace(raw,#"[。！!]+$"#)
        raw=replace(raw,#"\s+(?:and |then )?(?:go to|find|click|open)\s+"#,",")
        raw=replace(raw,#"\s*(?:然后|接着|再|并)?(?:找到|进入|查看|看看|前往|点击|点开|访问|跳转到|打开)(?!浏览器)"#,",")
        raw=replace(raw,#"^[请帮我 ]*,\s*"#)
        let pieces=raw.components(separatedBy:CharacterSet(charactersIn:",，、→")).map{
            replace($0,#"^(?:(?:然后|接着|再|并|and|then)\s*)?(?:(?:打开|访问|找到|进入|点击|前往|find |go to |open |click )\s*)?"#)
                .trimmingCharacters(in:CharacterSet(charactersIn:" 「」“”\"‘’'。"))
        }.filter{!$0.isEmpty}
        guard let head=pieces.first,pieces.count<=6 else{throw problem}
        let search=replace(head,#"^[请帮我 ]*(?:在网上|上网)?(?:在(?:百度|浏览器)(?:中|里|上)?)?(?:百度搜索|搜索一下|搜一下|搜索|查找|搜一搜|search(?: for)?\s+)\s*"#)
        var query=search.trimmingCharacters(in:CharacterSet(charactersIn:"「」“”\" "))
        let officialPattern=#"(?i)\s*(?:的?官方网站|的?官网|official (?:website|site))$"#
        let official=query.range(of:officialPattern,options:.regularExpression) != nil
        query=replace(query,officialPattern)
        var labels=Array(pieces.dropFirst())
        // Explicit requests for one public result have no implied official domain.
        // Keep ordinary searches and brand/site navigation on their existing routes.
        var result:String?
        if head != search,!official,labels.count==1,let last=labels.first,
           let prefix=last.range(of:#"^(?:找|选|挑|帮我找|帮我选)?(?:一个|一篇|一份|一条|一家|一款|一张)"#,options:.regularExpression) {
            let description=String(last[prefix.upperBound...]).clean
            guard (2...50).contains(description.count),
                  !["官网","下载","安装","登录","注册","购买","付款","上传","删除","发送","提交","执行","帮我玩","玩几步","按键","并玩","操作","支付"].contains(where:description.contains),
                  !description.contains("://"),!Self.normalized(query).isEmpty else{throw problem}
            result=description
            labels=[]
        }
        resultGoal=result
        var home=official
        if let first=labels.first,["官网","官方网站","官方主页","officialsite","officialwebsite","主页"].contains(first.folded) {
            home=true;labels.removeFirst()
        }
        if labels.isEmpty,let cut=query.range(of:#"(?i)\s*(?:的?官网|的官方网站)\s*(?=.+)"#,options:.regularExpression) {
            labels=[String(query[cut.upperBound...]).clean];query=String(query[..<cut.lowerBound]).clean;home=true
        }
        guard !query.isEmpty,query.count<=100,!query.contains("密码"),!query.contains("密钥"),!query.contains("@"),!query.contains("://") || query.hasPrefix("https://"),
              labels.allSatisfy({!Self.normalized($0).isEmpty && $0.count<=60 && !$0.contains("://")}) else{throw problem}
        if query.contains(".") && !query.contains(" ") && head==search {
            guard !query.contains("\\"),!query.contains("%") else{throw problem}
            guard let u=URL(string:query.hasPrefix("https://") ? query:"https://"+query),Self.validSite(u),
                  let host=u.host else{throw Problem("仅支持无查询参数的公开 HTTPS 网页。")}
            startURL=u;brand=host
        } else {
            guard !query.contains("://"),head != search || home || (goal.contains("打开") && !labels.isEmpty && !["计算器","设置","Safari","浏览器","备忘录","文本编辑"].contains(query)) else{throw problem}
            startURL=nil;brand=query
        }
        targets=labels
        searchOnly=startURL==nil && !home && labels.isEmpty && result==nil
        if !searchOnly && result==nil && startURL==nil && Self.normalized(query).range(of:"^[a-z][a-z0-9]+$",options:.regularExpression)==nil {
            throw Problem("此名称无法直接核对官网域名。请提供公开域名，或仅搜索关键词。")
        }
    }
    func matches(_ url:URL,root:String?=nil)->Bool {
        guard Self.validSite(url),let host=url.host?.lowercased() else{return false}
        if let root {return host==root || host.hasSuffix("."+root)}
        let parts=host.split(separator:".").map(String.init)
        guard parts.count==2 || (parts.count==3 && parts.first=="www") else{return false}
        return Self.normalized(parts[parts.count-2])==Self.normalized(brand)
            && ["com","cn","org","net","ai","io","dev","co","app","edu","me","tech","cc","cloud","us","info"].contains(parts.last!)
    }
    func eligible(_ name:String,_ url:URL,root:String?) -> Bool {
        guard !name.isEmpty,name.count<=100,!["广告","推广","sponsored","登录","注册","购买","下载","删除","注销","退出","订阅","login","logout","sign in","sign out","sign up","buy now","download","unsubscribe","delete"].contains(where:name.lowercased().contains),
              url.port==nil,url.user==nil,url.password==nil else{return false}
        if let root {return matches(url,root:root)}
        guard Self.normalized(name).contains(Self.normalized(brand)) else{return false}
        if let resultGoal {
            guard !["客户端","充值","安装","博彩","赌博","赌场"].contains(where:name.contains),
                  !["百科","贴吧","攻略","百度知道","教程","视频"].contains(where:{name.contains($0) && !resultGoal.contains($0)}) else{return false}
            // If online use is explicit, require the observed title to support it.
            // A matching subject alone may be an article or an app-store listing.
            if ["在线","网页版","浏览器里","online"].contains(where:resultGoal.folded.contains) {
                guard ["在线","网页版","网页端","浏览器","免安装","online","in browser","web app"].contains(where:name.lowercased().contains) else{return false}
            }
            if Self.validSite(url),url.host != "www.baidu.com" {return true}
        }
        return matches(url) || (["http","https"].contains(url.scheme) && url.host=="www.baidu.com" && url.path=="/link" && url.query?.hasPrefix("url=")==true)
    }
    func resultLanding(url:URL,title:String,heading:String,label:String)->Bool {
        let keyword=Self.normalized(brand)
        return resultGoal != nil && Self.validSite(url) && url.host != "www.baidu.com" &&
               !keyword.isEmpty && Self.normalized(label).contains(keyword) &&
               [title,heading].contains{Self.normalized($0).contains(keyword)}
    }
    func score(_ label:String,target:String?)->Int {
        let name=Self.normalized(label)
        if let target {
            let words=Self.names(target)
            if name==words.first{return 100}
            if words.contains(name){return 95}
            if words.contains(where:{$0.count>1 && name.hasPrefix($0)}){return 65}
            if words.contains(where:{$0.count>1 && name.contains($0)}){return 50}
            return 0
        }
        let key=Self.normalized(brand)
        if [key,key+"官网",key+"官方网站",key+"officialwebsite"].contains(name){return 100}
        if ["github","wikipedia","百科","知乎","reddit","youtube","csdn","appstore","linkedin","facebook","微博"].contains(where:{name.contains($0) && !key.contains($0)}) {return 0}
        let lead=label.components(separatedBy:CharacterSet(charactersIn:"|｜–—·")).first ?? ""
        return Self.normalized(lead)==key ? 95:0
    }
    func linkScore(_ label:String,url:URL,target:String?)->Int {
        let textScore=score(label,target:target)
        guard let target,textScore>=50,textScore<95 else{return textScore}
        // A descriptive anchor ("Read more about …") needs an exact corroborating path component.
        return Self.names(target).contains(Self.normalized(url.lastPathComponent)) ? 95:textScore
    }
    func quickMatch(_ name:String,home:Bool)->Bool {
        if home {return score(name,target:nil)>=95}
        return targets.first.map{score(name,target:$0)>=95} ?? false
    }
    func reached(_ target:String,title:String,heading:String,label:String?,link:URL?,url:URL)->Bool {
        if Self.documentation(target) && (target.folded.contains("api") || Self.normalized(target)=="文档") {
            return Self.documentation(title+" "+heading) && (!target.folded.contains("api") || (title+heading).folded.contains("api"))
        }
        if score(title,target:target)>=50 || score(heading,target:target)>=50{return true}
        return link==url && score(label ?? "",target:target)>=95
    }
}
