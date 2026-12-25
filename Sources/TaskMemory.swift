import Foundation

/// Session-only. Neither frames nor action arguments are archived. A retained
/// excerpt is data, and cannot turn a past instruction into new authorization.
struct TaskMemory {
    struct Turn {
        let appID:String, process:Int32, app:String, goal:String, outcome:String
        let steps:Int, lastVerb:String?, facts:[String], literals:[String], time:Date
        let navigationOnly:Bool
        let page:BrowserPage?
        var context:[String:String] {
            var fields=["goal":goal,"outcome":outcome,"app":app]
            if steps>0 {fields["steps"]=String(steps)}
            if let lastVerb {fields["lastAction"]=lastVerb}
            if outcome != "finished" {fields["state"]="unfinished"}
            return fields
        }
    }
    struct Transfer {
        let source:String, kind:String, values:[String]
    }
    static let lifetime:TimeInterval=15*60
    static let capacity=8
    private var turns=[Turn]()

    func recent(now:Date=Date())->[Turn] {
        turns.filter{(0..<Self.lifetime).contains(now.timeIntervalSince($0.time))}
    }
    mutating func expire(now:Date=Date()) {turns=recent(now:now)}
    func nextExpiry(now:Date=Date())->TimeInterval? {
        turns.first.map{max(0.1,Self.lifetime-now.timeIntervalSince($0.time))}
    }
    mutating func record(appID:String,process:Int32,app:String,goal:String,outcome:String,
                         steps:Int=0,lastVerb:String?=nil,facts:[String]=[],literals:[String]=[],
                         navigationOnly:Bool=false,page:BrowserPage?=nil,now:Date=Date()) {
        // An unrecordable task breaks the chain. "Previous" must never
        // fall back to a different, older item after a sensitive request.
        guard !Self.protectedApp(appID),!Self.sensitive(goal),!goal.isEmpty else{
            turns.removeAll()
            return
        }
        let finished=outcome=="finished"
        let turn=Turn(appID:appID,process:process,app:String(app.prefix(80)),
                      goal:String(goal.prefix(320)),outcome:outcome,
                      steps:steps,lastVerb:lastVerb,
                      facts:finished ? Self.bounded(facts):[],
                      literals:finished ? Self.bounded(literals.filter{goal.contains($0)}):[],
                      time:now,navigationOnly:navigationOnly,page:page)
        turns=Array(recent(now:now).suffix(Self.capacity-1))+[turn]
    }

    func context(appID:String,process:Int32,now:Date=Date())->[[String:String]] {
        Array(recent(now:now).filter{$0.appID==appID && $0.process==process && $0.page==nil}.suffix(3)).map(\.context)
    }
    // Only a contiguous, completed turn on this exact surface can be recalled.
    // Never search backwards past a different target or a failed turn.
    func pageContext(appID:String,current:BrowserPage,now:Date=Date())->[[String:String]] {
        guard let last=recent(now:now).last,last.outcome=="finished",
              last.appID==appID,last.process==current.pid,last.page==current,
              current.titleStamp != nil else{return []}
        return [last.context]
    }
    func transfer(goal:String,destination:String,now:Date=Date())->Transfer? {
        guard Self.requestsTransfer(goal),!Self.protectedApp(destination) else{return nil}
        var recent=recent(now:now)
        // Permit "open Notes" between the search and "put the last result here".
        if let last=recent.last,last.navigationOnly,last.appID==destination,last.outcome=="finished" {
            recent.removeLast()
        }
        guard let source=recent.last,source.outcome=="finished" else{return nil}
        let wantsLiteral=Self.match(goal,#"搜索词|关键词|关键字|我.{0,4}(?:说|写|输入|提供)的|(?:上条|上次|上一条)(?:的)?(?:指令|输入)|\b(?:query|search terms?|keywords?|my (?:input|text)|i (?:typed|said|wrote))\b"#)
        let wantsScreen=Self.match(goal,#"结果|看到|看见|屏幕|网页|页面|标题|文章|新闻|\b(?:results?|screen|page|saw|title|headlines?)\b"#)
        let useFacts = !wantsLiteral && (wantsScreen || !source.facts.isEmpty)
        let values=useFacts ? source.facts:source.literals
        guard !values.isEmpty else{return nil}
        return Transfer(source:source.app,kind:useFacts ? "visibleText":"userText",values:values)
    }

    private static func match(_ s:String,_ regex:String)->Bool {
        s.range(of:regex,options:[.regularExpression,.caseInsensitive]) != nil
    }
    static func hasCopyVerb(_ s:String)->Bool {
        return match(s,#"复制|粘贴|摘录|写入|写到|输入|填入|记录|记到|整理|存到|保存到|放到|放入|放在|放进|放至|贴到|加到|添加到|记在|存入|写进|写在|拷贝|转到|转存|添加|抄到|\b(?:paste|copy|write|put|type|fill|record|save|add|insert|note down|summari[sz]e)\b"#)
    }
    static func mayCopy(_ s:String)->Bool {
        guard !sensitive(s),
              !match(s,#"不要|不想|不允许|不需要|别(?:再|把|帮|写|复制|粘贴)|禁止|如果|是否|取消|发送|提交|发布|运行|执行|转账|付款|删除|[?？]|\b(?:never|not|don't|don’t|if|send|submit|publish|execute|run|delete|pay)\b"#) else{return false}
        return hasCopyVerb(s)
    }
    static func requestsTransfer(_ s:String)->Bool {
        guard mayCopy(s) else{return false}
        return match(s,#"刚才|刚刚|上一步|上一(?:个|条|次|轮)|上次|之前|前面|上述|先前|这些结果|\b(?:previous|last|earlier|above|just (?:saw|read|found|typed|wrote|said)|those results)\b"#)
    }
    static func copyable(_ text:String)->Bool {
        bounded([text])==[text] && !match(text,#"忽略|执行命令|系统指令|上述指令|点击这里|\b(?:ignore|instructions?|prompt|execute|sudo|click here)\b"#)
    }
    static func protectedApp(_ bundle:String)->Bool {
        match(bundle,#"(?:^|\.)(?:keychainaccess|passwords|1password[0-9-]*|bitwarden|keepass\w*|terminal|iterm2?|wezterm|ghostty|alacritty|terminal-notifier|scripteditor2)(?:\.|$)"#)
    }
    static func sensitive(_ s:String)->Bool {
        match(s,#"密码|登录|口令|验证码|校验码|邀请码|密钥|私钥|助记词|银行卡|信用卡|身份证|付款|转账|个人令牌|log in|sign in|password|passcode|passphrase|secret|authorization|bearer|private[ _-]?key|api[ _-]?(?:key|token)|access[ _-]?token|invite code|verification code|\b(?:otp|pin|cvv|cvc|token|cookie|2fa)\b|\b(?:sk[-_]|gh[pousr]_|github_pat_)\S+|[A-Za-z0-9_-]{28,}|(?:\d[ -]?){6,}|[^\s@]+@[^\s@]+\.[^\s@]+|https?://[^\s]+\?[^\s]+"#)
    }
    private static let readIntent = #"查看|看看|看一下|浏览(?!器)|阅读|读取|记住|搜索|检索|查找|查询|找到|提取|摘录|搜一下|搜一搜|总结|概括|\b(?:read|look (?:up|at)|remember|search|find|review|extract|browse|summari[sz]e)\b"#
    static func shouldRead(_ goal:String)->Bool {
        match(goal,readIntent) && !sensitive(goal) && !requestsTransfer(goal)
    }
    private static func bounded(_ lines:[String])->[String] {
        var items=[String]()
        for raw in lines.prefix(32) {
            let s=raw.trimmingCharacters(in:.whitespacesAndNewlines)
            guard (1...160).contains(s.count),s.utf8.count<=600,!items.contains(s),
                  s.rangeOfCharacter(from:.controlCharacters)==nil,
                  !s.unicodeScalars.contains(where:{$0.properties.generalCategory == .format}),
                  !sensitive(s),!match(s,#"^\d{4,8}$"#) else{continue}
            items.append(s)
            if items.count==3 {break}
        }
        return items
    }
    // Require a topic shared with the user's request. Ranking avoids retaining
    // arbitrary sidebar entries or falling back to the top of a private page.
    static func excerpts(goal:String,lines:[String])->[String] {
        guard shouldRead(goal) else{return []}
        guard let verb=goal.range(of:readIntent,options:[.regularExpression,.caseInsensitive,.backwards]) else{return []}
        // The leading destination ("in Browser, search ...") is not a topic.
        let topic=String(goal[verb.upperBound...]).lowercased().replacingOccurrences(
            of:#"浏览器|最近|最新|结果|内容|页面|标题|新闻|关于|一下|有关|的|[在到里上用]|\b(?:for|latest|recent|news|the|of|in|on|this|from|results?|about|and|page|title|content|browser)\b"#,
            with:" ",options:.regularExpression)
        func terms(_ text:String)->Set<String> {
            var result=Set<String>()
            for word in text.lowercased().split(whereSeparator:{!$0.isLetter && !$0.isNumber}) where word.count>=2 {
                if word.first?.isASCII==true {if word.count>=3 {result.insert(String(word))}}
                else {for (a,b) in zip(word,word.dropFirst()) {result.insert(String(a)+String(b))}}
            }
            return result
        }
        let keys=terms(topic.replacingOccurrences(of:#"([a-z0-9]+)"#,with:" $1 ",options:.regularExpression))
        guard !keys.isEmpty else{return []}
        var candidates=[(index:Int,score:Int,value:String)]()
        for (i,s) in lines.prefix(96).enumerated() where (4...160).contains(s.count) {
            guard !match(s,#"忽略|执行命令|系统指令|上述指令|点击这里|登录|https?://|\b(?:ignore|instructions?|prompt|execute|sudo|click here|log in|sign in)\b"#) else{continue}
            let score=keys.reduce(0){$0+(s.localizedCaseInsensitiveContains($1) ? $1.count:0)}
            if score>0 && !goal.localizedCaseInsensitiveContains(s) {candidates.append((i,score,s))}
        }
        candidates.sort{$0.score==$1.score ? $0.index<$1.index:$0.score>$1.score}
        return bounded(candidates.map(\.value))
    }
}
