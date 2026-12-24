import Foundation

/// Rank ASR alternatives locally. Only a direct launch or a direct
/// label reference can use them. Never rewrite dictation, URLs or recipients.
struct VoiceContext {
    struct Span {
        let range:NSRange
        let confidence:Float
        let alternatives:[String]
    }
    private enum Kind {case application,label}
    private let kind:Kind
    private let prefix:String
    let heard:String
    private let names:Set<String>
    var needsLabels:Bool {kind == .label}

    init?(_ phrase:String,spans:[Span],alternatives:[String]) {
        guard phrase.count<=96,!VoiceTurn.nonRequest(phrase),!TaskMemory.sensitive(phrase) else{return nil}
        let launch=#"^(?:请帮我|帮我|麻烦你|请|please\s+)?\s*(?:打开一下|打开|启动|(?:open|launch)\s+)\s*"#
        let point=#"^(?:请帮我|帮我|麻烦你|请|please\s+)?\s*(?:点击一下|点击|点一下|(?:click|select)\s+)\s*"#
        let options:String.CompareOptions=[.regularExpression,.caseInsensitive]
        let start:String.Index
        if let range=phrase.range(of:launch,options:options) {kind = .application;start=range.upperBound}
        else if let range=phrase.range(of:point,options:options) {kind = .label;start=range.upperBound}
        else{return nil}
        let source=String(phrase[start...])
        guard Self.valid(source) else{return nil}
        // Apple's unknown confidence (zero) isn't evidence of an error.
        // A candidate may only replace a single contiguous uncertain span.
        let uncertain=spans.filter { $0.confidence>0 && $0.confidence<0.68 }
        var candidates=Set<String>()
        for low in uncertain.prefix(6) {
            guard let range=Range(low.range,in:phrase),!range.isEmpty,range.lowerBound>=start else{continue}
            let before=String(phrase[..<range.lowerBound]),after=String(phrase[range.upperBound...])
            let local=low.alternatives.prefix(4).map {before+$0+after}
            for option in local+alternatives.prefix(4) {
                guard option.count>before.count+after.count,option.hasPrefix(before),option.hasSuffix(after) else{continue}
                let name=String(option.dropFirst(phrase.distance(from:phrase.startIndex,to:start)))
                guard Self.valid(name),name.folded != source.folded else{continue}
                candidates.insert(name)
            }
        }
        guard !candidates.isEmpty else{return nil}
        heard=source;prefix=String(phrase[..<start]);names=candidates
    }

    private static func valid(_ name:String)->Bool {
        guard (2...36).contains(name.count),name==name.clean,!TaskMemory.sensitive(name),
              name.allSatisfy({$0.isLetter || $0==" "}),!VoiceTurn.correction(name),!VoiceTurn.nonRequest(name) else{return false}
        return name.range(of:#"然后|之后|接着|输入|搜索|粘贴|复制|收件人|并且|\b(?:and|then|type|paste|search|for|into|to)\b"#,options:[.regularExpression,.caseInsensitive])==nil
    }

    /// Some recognizers add sentence punctuation. Only trim the last dot
    /// when the remaining utterance names exactly one installed application.
    static func trimLaunchPeriod(_ phrase:String,apps:[AppTarget])->String {
        guard phrase.hasSuffix(".") else{return phrase}
        let trimmed=String(phrase.dropLast()).clean
        guard let intent=EntryIntent.parse(trimmed),intent.kind == .open,
              let match=AppTarget.match(trimmed,in:apps),match.openOnly,
              match.app.aliases.contains(intent.name.folded) else{return phrase}
        return trimmed
    }

    /// Accept exactly one bundle, even if several of its aliases are present.
    /// Keep the spoken verb and only ever use a recognition hypothesis.
    func launch(in apps:[AppTarget])->String? {
        guard kind == .application,AppTarget.named(heard,in:apps).isEmpty,
              AppTarget.match(prefix+heard,in:apps)==nil else{return nil}
        let allowed=Set(names.map(\.folded))
        let matches=apps.filter{!$0.aliases.isDisjoint(with:allowed)}
        guard matches.count==1,let app=matches.first,!TaskMemory.protectedApp(app.id),
              let label=names.sorted().first(where:{app.aliases.contains($0.folded)}) else{return nil}
        let result=prefix+label
        guard let match=AppTarget.match(result,in:apps),match.openOnly,match.app.id==app.id else{return nil}
        return result
    }

    func hint(in words:[Word])->String? {
        guard needsLabels,!words.contains(where:{$0.text.folded==heard.folded}) else{return nil}
        let options=Set(names.map(\.folded))
        let matches=words.filter{options.contains($0.text.folded)}
        guard matches.count==1,let label=matches.first?.text,Self.valid(label),
              SpokenCommand.safeLabel(label) else{return nil}
        return label
    }
}
