import Foundation

/// Session-only. Neither frames nor action arguments are archived. A retained
/// excerpt is data, and cannot turn a past instruction into new authorization.
struct TaskMemory {
    struct Turn {
        let appID:String, process:Int32, app:String, goal:String, outcome:String
        let steps:Int, lastVerb:String?, facts:[String], literals:[String], time:Date
        let navigationOnly:Bool
        let page:BrowserPage?
        let window:UInt32?
        // Only a continuation actually restored by the app can link two documents.
        let continuedFrom:BrowserPage?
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
                         navigationOnly:Bool=false,page:BrowserPage?=nil,window:UInt32?=nil,
                         continuedFrom:BrowserPage?=nil,now:Date=Date()) {
        // An unrecordable task breaks the chain. "Previous" must never
        // fall back to a different, older item after a sensitive request.
        guard !Self.protectedApp(appID),!Self.sensitive(goal),!Self.sensitive(app),!goal.isEmpty else{
            turns.removeAll()
            return
        }
        let finished=outcome=="finished"
        let turn=Turn(appID:appID,process:process,app:String(app.prefix(80)),
                      goal:String(goal.prefix(320)),outcome:outcome,
                      steps:steps,lastVerb:lastVerb,
                      facts:finished ? Self.bounded(facts).filter(Self.copyable):[],
                      literals:finished ? Self.bounded(literals.filter{goal.contains($0)}):[],
                      time:now,navigationOnly:navigationOnly,page:page,window:page?.window ?? window,
                      continuedFrom:finished ? continuedFrom:nil)
        turns=Array(recent(now:now).suffix(Self.capacity-1))+[turn]
    }

    // Truncate at the first broken link. A matching older app/window is never
    // permission to jump past another task. Title hashes alone are weak evidence.
    private static func linked(_ older:Turn,_ newer:Turn)->Bool {
        guard older.outcome=="finished",newer.outcome=="finished",older.appID==newer.appID,
              older.process==newer.process,older.window==newer.window else{return false}
        if older.page==nil && newer.page==nil {return true}
        guard let before=older.page,let after=newer.page,
              before.document != nil,after.document != nil else{return false}
        return before==after || newer.continuedFrom==before
    }
    private static func chain(_ turns:[Turn])->[Turn] {
        guard let newest=turns.last else{return []}
        var list=[newest]
        for turn in turns.dropLast().reversed() {
            guard let next=list.last,linked(turn,next) else{break}
            list.append(turn)
        }
        return list.reversed()
    }
    static func refersBack(_ goal:String)->Bool {
        match(goal,#"刚才|刚刚|之前|上次|上述|前面|继续|接着|然后|回复|评论|它|同样|上一|下一|再看|第\s*[零一二三四五六七八九十0-9]|这[个条篇封些两]|那[个条篇封些两]|\b(?:next|it|reply|comment|those|these|that|previous|continue|again|earlier|last|same|both|first|second|third)\b"#)
    }
    static func extendedRecall(_ goal:String)->Bool {
        match(goal,#"前面|之前|这些|上述|最初|刚才|刚刚|上次|这[两二三四五六七八2-8]|那[两二三四五六七八2-8]|\b(?:earlier|both|previous|those|these|last)\b"#)
    }
    private static func recall(_ turns:[Turn],goal:String?,fallback:Int)->[[String:String]] {
        guard let last=turns.last else{return []}
        guard let goal else{return turns.suffix(fallback).map(\.context)}
        guard !sensitive(goal),refersBack(goal) else{return []}
        let deep=extendedRecall(goal) && last.outcome=="finished"
        let count=deep ? WindowTransfer.requestedCount(goal):nil
        if let count,count>min(6,turns.count) {return []}
        let limit=deep ? (count ?? 6):fallback
        let includeEvidence=deep && !requestsTransfer(goal)
        return turns.suffix(limit).map { turn in
            var record=turn.context
            record["goal"]=String(turn.goal.prefix(deep ? 120:220))
            // Read-only evidence under previousTurns. It never grants type/paste permission.
            if includeEvidence,let fact=turn.facts.first,copyable(fact) {
                record["observed"]=String(fact.prefix(128))
            }
            return record
        }
    }
    func context(appID:String,process:Int32,window:UInt32?=nil,goal:String?=nil,now:Date=Date())->[[String:String]] {
        let history=recent(now:now)
        guard let last=history.last,last.appID==appID,last.process==process,last.page==nil,
              last.window==window else{return []}
        if window==nil,let goal {
            guard Self.refersBack(goal),!Self.sensitive(goal) else{return []}
            return [last.context]
        }
        return Self.recall(Self.chain(history),goal:goal,fallback:3)
    }
    func pageContext(appID:String,current:BrowserPage,goal:String?=nil,now:Date=Date())->[[String:String]] {
        let history=recent(now:now)
        guard let last=history.last,last.outcome=="finished",last.appID==appID,last.process==current.pid,
              last.page==current,current.titleStamp != nil else{return []}
        if let goal,Self.sensitive(goal) {return []}
        if current.document==nil {
            // Legacy one-turn prompt only, never include OCR history on weak identity.
            return [last.context]
        }
        return Self.recall(Self.chain(history),goal:goal,fallback:1)
    }
    static func historicalCount(_ goal:String)->Int? {
        guard requestsTransfer(goal),!match(goal,#"当前|第.{1,3}条|\b(?:current|first|second|third)\b"#),
              let n=WindowTransfer.requestedCount(goal),n>1 else{return nil}
        return n
    }
    func transfer(goal:String,destination:String,now:Date=Date())->Transfer? {
        guard Self.requestsTransfer(goal),!Self.protectedApp(destination) else{return nil}
        var recent=recent(now:now)
        // Permit "open Notes" between the search and "put the last result here".
        if let last=recent.last,last.navigationOnly,last.appID==destination,last.outcome=="finished" {
            recent.removeLast()
        }
        guard let source=recent.last,source.outcome=="finished" else{return nil}
        let wantsLiteral=Self.match(goal,#"搜索词|关键词|关键字|我.{0,4}(?:说|写|输入|提供)的|(?:上条|上次|上一条)(?:的)?(?:指令|输入)|\b(?:query|queries|search terms?|keywords?|my (?:input|text)|i (?:typed|said|wrote))\b"#)
        let wantsScreen=Self.match(goal,#"结果|看到|看见|屏幕|网页|页面|标题|文章|新闻|\b(?:results?|screen|page|saw|titles?|headlines?)\b"#)
        let useFacts = !wantsLiteral && (wantsScreen || !source.facts.isEmpty)
        if let count=Self.historicalCount(goal) {
            // Require exactly N explicit, unique results. Do not guess between
            // multiple OCR candidates or silently replace a missing prior result.
            guard count<=Self.capacity,source.window != nil,source.page==nil || source.page?.document != nil,
                  wantsLiteral || wantsScreen else{return nil}
            let group=Self.chain(recent).suffix(count)
            guard group.count==count else{return nil}
            let needsTitle=Self.match(goal,#"标题|\b(?:titles?|headlines?)\b"#)
            var results=[String]()
            for turn in group {
                let items=useFacts ? turn.facts:turn.literals
                guard !turn.navigationOnly,items.count==1,let value=items.first,Self.copyable(value),
                      !needsTitle || Self.match(turn.goal,#"标题|\b(?:title|headline)\b"#) else{return nil}
                results.append(value)
            }
            guard Set(results.map(WindowTransfer.normalized)).count==count else{return nil}
            return Transfer(source:source.app,kind:useFacts ? "visibleText":"userText",values:results)
        }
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
        return match(s,#"刚才|刚刚|上一步|上一(?:个|条|次|轮)|上次|之前|前面|上述|先前|这些结果|这[两二三四五六七八2-8][个条篇项]的?(?:结果|标题)|\b(?:previous|last|earlier|above|just (?:saw|read|found|typed|wrote|said)|(?:those|these) (?:(?:two|three|four|five|six|seven|eight|\d+) )?(?:results|titles|headlines|keywords|queries))\b"#)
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
