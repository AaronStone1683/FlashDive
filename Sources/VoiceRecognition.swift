import Foundation

/// Bias Apple's decoder before it transcribes. Never turn a similar-sounding
/// name into an address or silently substitute a contact from a dictionary.
enum VoiceRecognition {
    static var defaultLanguage:String {Locale.preferredLanguages.first?.hasPrefix("zh")==true ? "zh-CN":"en-US"}
    static let termsKey="voiceCustomTerms"
    static func vocabulary(_ custom:String=UserDefaults.standard.string(forKey:termsKey) ?? "")->[String] {
        var seen=Set<String>()
        let terms=custom.components(separatedBy:CharacterSet(charactersIn:",，、\n;；"))
            .map(\.clean).filter{(1...64).contains($0.count) && seen.insert($0.folded).inserted}
        return Array(terms.prefix(24))
    }
    static func hints(language:String,apps:[String],custom:String=UserDefaults.standard.string(forKey:termsKey) ?? "")->[String] {
        let terms=vocabulary(custom)
        let actions=language.hasPrefix("zh") ?
            ["打开","启动","显示","查看","搜索","新建","切换","关闭","输入","暂停","停止","等一下","撰写","邮件","邮箱地址","收件人","主题","日程","会议","提醒事项","往上滚","往下滚","返回上一页","继续执行","不对"] :
            ["open","launch","show","search","create","switch","close","type","pause","stop","compose","email","recipient","meeting","reminder","scroll up","scroll down","go back one page","resume"]
        var seen=Set<String>()
        return Array((Array(terms)+actions+apps).filter{!$0.isEmpty && seen.insert($0.folded).inserted}.prefix(64))
    }

    /// Only for on-device recognition. Keep app names ahead of the static
    /// catalog without evicting the user's custom terms or sending history.
    static func prioritized(_ base:[String],active:[String],custom:String=UserDefaults.standard.string(forKey:termsKey) ?? "")->[String] {
        let names=active.filter{ (1...64).contains($0.count) && !TaskMemory.sensitive($0) }
        var seen=Set<String>()
        return Array((vocabulary(custom)+names+base).filter{seen.insert($0.folded).inserted}.prefix(64))
    }
    // Change separators only within an otherwise complete, literal address.
    // Do not guess letters, provider names, or top-level domains.
    static func finalized(_ raw:String)->String {
        let pattern=#"(?<![a-zA-Z0-9._%+-])([a-zA-Z0-9_%+-]+(?:\.[a-zA-Z0-9_%+-]+)*)\s*(?:@|＠|艾特)\s*([a-zA-Z0-9-]+(?:\s*(?:\.|点|．)\s*[a-zA-Z0-9-]+)*)\s*(?:\.|点|．)\s*([a-zA-Z]{2,24})(?![a-zA-Z0-9_-])"#
        guard let re=try? NSRegularExpression(pattern:pattern) else{return raw}
        var result=raw
        for m in re.matches(in:raw,range:NSRange(raw.startIndex...,in:raw)).reversed(){
            let text=raw as NSString
            let host=text.substring(with:m.range(at:2)).replacingOccurrences(of:#"\s*(?:点|．|\.)\s*"#,with:".",options:.regularExpression)
            let replacement=text.substring(with:m.range(at:1))+"@"+host+"."+text.substring(with:m.range(at:3))
            result=(result as NSString).replacingCharacters(in:m.range,with:replacement)
        }
        return result
    }
    static func incompleteAddress(_ text:String)->Bool {
        let markers=text.components(separatedBy:CharacterSet(charactersIn:"@＠")).count-1
        if text.contains("艾特") && text.range(of:#"邮箱|邮件|地址|收件人"#,options:.regularExpression) != nil {return true}
        guard markers>0 else{return false}
        let complete=try! NSRegularExpression(pattern:#"[a-zA-Z0-9_%+-](?:[a-zA-Z0-9._%+-]*[a-zA-Z0-9_%+-])?@[a-zA-Z0-9-]+(?:\.[a-zA-Z0-9-]+)*\.[a-zA-Z]{2,24}(?![a-zA-Z0-9_-])"#)
        return markers != complete.numberOfMatches(in:text,range:NSRange(text.startIndex...,in:text))
    }
}
