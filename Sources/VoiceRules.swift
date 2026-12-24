import Foundation

/// A local decision only authorizes opening one unambiguously named bundle.
/// Never infer a target from a substring of a search, message or URL.
enum VoiceRules {
    static let shortPause=0.18
    static let stableText=0.15
    static let wordGap=0.32
    struct Launch:Equatable {
        let command:String
        let url:URL
        let acceptsPause:Bool
    }
    private static let options:String.CompareOptions=[.regularExpression,.caseInsensitive]
    static func withoutConnector(_ text:String)->String {
        text.replacingOccurrences(of:#"^(?:然后|接着|接下来|下一步|随后|并且|(?:and then|then|next)\b)[\s，,]*"#,with:"",options:options)
    }
    // Suppress speculative requests on bare verbs and dictation-like
    // searches. The normal boundary decision still sees the full query.
    static func canProbe(_ partial:String)->Bool {
        let words=withoutConnector(partial).replacingOccurrences(
            of:#"^(?:请帮我|帮我|麻烦你|请|我想要?|please\b)\s*(?:先\s*)?"#,with:"",options:options)
        guard words.folded.count>=3 else{return false}
        return words.range(of:#"^(?:搜索|查找|搜一下|搜一搜|搜$|(?:search|find|look up)\b|(?:打开一下|切换到|点击一下|open|launch|show|click|scroll)$)"#,options:options)==nil
    }
    static func opensApp(_ text:String)->Bool {
        EntryIntent.parse(withoutConnector(text))?.kind == .open
    }
    static func launch(_ text:String,apps:[AppTarget])->Launch? {
        guard text.count<=96 else{return nil}
        let command=VoiceContext.trimLaunchPeriod(withoutConnector(text),apps:apps)
        guard let intent=EntryIntent.parse(command),intent.kind == .open,
              let match=AppTarget.match(command,in:apps),match.openOnly,
              match.app.aliases.contains(intent.name.folded) else{return nil}
        // ASR may grow a Latin token ("Mail" → "Mailbox") or finish a
        // longer local name. Require a real clause boundary in those cases.
        let name=intent.name.folded
        let ambiguous=apps.contains { app in
            app.url != match.app.url && app.aliases.contains { $0.hasPrefix(name) }
        }
        let acceptsPause = !ambiguous && name.last?.isASCII==false && name.last?.isNumber==false
        return Launch(command:command,url:match.app.url,acceptsPause:acceptsPause)
    }
    static func timedBoundary(gap:Double,tail:String)->Bool {
        gap>=wordGap || (gap>=shortPause && startsTask(tail))
    }
    static func startsTask(_ tail:String)->Bool {
        let next=withoutConnector(tail)
        return next != tail || next.range(of:#"^(?:再|帮我|请|麻烦你|打开|进入|切换|搜索|查找|查看|找到|点击|选择|新建|输入|滚动|向[上下左右]|关闭|(?:please|open|switch|search|find|show|select|type|click|scroll|close)\b)"#,options:options) != nil
    }
    static func objection(_ tail:String)->Bool {
        let rest=withoutConnector(tail)
        return VoiceTurn.control(rest) || VoiceTurn.correction(rest) || VoiceTurn.nonRequest(rest) ||
            rest.range(of:#"^(?:还是|或者|要不|是不是|好不好|可以吗|吗|不如|等等|改用|不[，,]|(?:or|rather|wait|sorry|no)\b)"#,options:options) != nil
    }
    /// Dictated content can itself include commas and words like "then".
    /// Keep it whole for the ordinary endpoint decision.
    static func needsEndpoint(_ text:String)->Bool {
        text.range(of:#"[“「『\"‘]|不对|说错了|还是|或者|\b(?:instead|actually|or)\b|输入|键入|粘贴|正文|内容是|发送|发布|删除|支付|购买|转账|\b(?:type|paste|send|post|publish|delete|pay|buy)\b"#,options:options) != nil
    }
}
