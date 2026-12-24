import Foundation

/// A prefix stays valid while later words arrive. Rewrites invalidate only
/// decisions that depend on the edited part. No applications or UI labels here.
struct VoiceTurn {
    enum Update {case unchanged,changed,stop,revised,corrected}
    struct Piece:Equatable {
        let text:String
        // An unbroken utterance may have a stable prefix without an endpoint.
        let phase:VoiceGate.Phase
        var tentative:Bool {phase == .preview}
    }
    private(set) var pending=""
    private(set) var previous=""
    private(set) var submitted=0.0
    private(set) var changed=0.0
    private(set) var revision=0
    private var finalResume=false
    private var carry=""
    private var consumed=""
    private var spoken=""
    private var breaks=[String]()
    private var tried=Set<String>()
    // A real WAIT on the complete phrase earns one second look after silence.
    // Never promote a partial ASR hypothesis or a failed request this way.
    private var recheck:Int?
    mutating func waited(_ piece:Piece) {
        if piece.phase == .boundary && pending==piece.text {recheck=revision}
    }
    private var stable=""
    private var lastProbe=0.0
    private static let separators=CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn:"，,。！？!?；;"))
    private static let clauses=try! NSRegularExpression(pattern:#"[，。！？；,;!?](?!\d)|\.(?=\s)|然后|接着|下一步|再帮我|并且|\s+(?:and then|then|next)\s+"#,options:.caseInsensitive)
    static func isResume(_ text:String)->Bool {
        let phrase=text.clean.trimmingCharacters(in:CharacterSet(charactersIn:"。！!.")).clean.lowercased()
        return ["继续","继续执行","继续刚才的任务","恢复任务","resume","continue","resume task","continue task"].contains(phrase)
    }
    static func control(_ phrase:String)->Bool {
        let command=phrase.folded.trimmingCharacters(in:.punctuationCharacters)
        return ["暂停","停下","停一下","停止","等一下","等一等","等下","先停一下","取消","别动","pause","stop","holdon","wait"].contains(command)
    }
    // The binary classifier sometimes treats quoted or negated imperatives
    // as requests. Block unambiguous lead-ins before any speculative work.
    static func nonRequest(_ text:String)->Bool {
        text.clean.range(of:#"^(?:(?:请|麻烦你|你|我)?\s*(?:先别|别|不要|不用|不需要|不想|不许|禁止|千万别|如果|假如|假设)|(?:他|她|他们|她们|有人|别人)(?:刚才)?说|(?:please\s+)?(?:don't|don’t|do not|never|if|what if|(?:he|she|they) (?:said|says?))\b)"#,options:[.regularExpression,.caseInsensitive]) != nil
    }
    static func correction(_ phrase:String)->Bool {
        phrase.range(of:#"^(?:不对|说错了|改成|改为|算了|先别|取消|不要|别打开|no[ ,]|instead\b|actually\b|cancel\b|don't\b)"#,options:[.regularExpression,.caseInsensitive]) != nil
    }
    static func suffix(_ words:String,after prefix:String)->String? {
        var rest=words[...]
        for c in prefix.folded {
            while rest.first?.isWhitespace==true {rest=rest.dropFirst()}
            guard let first=rest.first,first.lowercased()==String(c) else{return nil}
            rest=rest.dropFirst()
        }
        // A partial token is not a complete app name, URL or number.
        // Keep CJK verb boundaries (for example a Chinese verb after a Latin name).
        if let last=prefix.last,let first=rest.first,last.isASCII,first.isASCII,
           last.isLetter || last.isNumber,
           first.isLetter || first.isNumber || "@_-".contains(first) ||
           (first == "." && rest.dropFirst().first?.isWhitespace == false) {return nil}
        if rest=="." {return ""}
        return String(rest).trimmingCharacters(in:separators)
    }
    func contains(_ piece:Piece)->Bool {
        if piece.phase == .settled {return pending==piece.text}
        guard let tail=Self.suffix(pending,after:piece.text) else{return false}
        return !Self.correction(tail) && !Self.control(tail) && !Self.nonRequest(tail)
    }
    func hasBoundary(_ piece:Piece)->Bool {
        breaks.contains(piece.text)
    }
    private mutating func mark(_ value:String) {
        let prefix=value.trimmingCharacters(in:Self.separators)
        if !prefix.isEmpty && !breaks.contains(prefix) {breaks.append(prefix)}
    }
    mutating func hear(_ words:String,now:Double,final:Bool=false,pauses:[String]=[])->Update {
        guard let tail=Self.suffix(words,after:consumed) else{return .revised}
        if Self.control(tail) {return .stop}
        // A correction starting a fresh ASR segment supersedes pending work.
        // Don't let a slow gate commit the earlier target after the correction.
        let corrected = !carry.isEmpty && (Self.correction(tail) || Self.nonRequest(tail))
        if corrected {carry="";stable="";breaks=[];tried=[];recheck=nil}
        let next=[carry,tail].filter{!$0.isEmpty}.joined(separator:" ").trimmingCharacters(in:Self.separators)
        finalResume=final && Self.isResume(next) && Self.isResume(words)
        for pause in pauses {
            if let part=Self.suffix(pause,after:consumed),!part.isEmpty {
                let candidate=[carry,part].filter{!$0.isEmpty}.joined(separator:" ")
                if next.hasPrefix(candidate) {mark(candidate)}
            }
        }
        spoken=words
        if next==pending && !corrected {
            if final {mark(next)}
            return .unchanged
        }
        let old=corrected ? "":pending
        if !old.isEmpty,let diff=Self.suffix(next,after:old) {
            if Self.control(diff) {return .stop}
            if now-changed>=0.14 {stable=old}
        }else if !old.isEmpty {
            stable="";lastProbe=0
            tried=tried.filter{next.hasPrefix($0.hasPrefix("~") ? String($0.dropFirst()):$0)}
        }
        changed=now;revision+=1;pending=next
        breaks.removeAll{Self.suffix(next,after:$0)==nil}
        let ns=next as NSString
        for match in Self.clauses.matches(in:next,range:NSRange(location:0,length:ns.length)) where match.range.location>0 {
            if Self.control(ns.substring(from:NSMaxRange(match.range))) {return .stop}
            mark(ns.substring(to:match.range.location))
        }
        if final {mark(next)}
        return corrected ? .corrected:.changed
    }
    mutating func boundary(){
        carry=pending;spoken="";consumed=""
    }
    mutating func next(now:Double,quiet:Double,allowProbe:Bool,streaming:Bool=false,previewBase:String?=nil)->Piece? {
        // A bare continuation can dispatch a real suspended task locally.
        // Never treat a partial "continue…" as that command.
        if Self.isResume(pending) && !finalResume {return nil}
        let pause=quiet>=0.32 && now-changed>=0.18
        // A microphone pause may precede the final recognition callback.
        // Probe it early, but only commit at a known transcript boundary.
        if pause && !streaming {mark(pending)}
        let solid=breaks.filter{!tried.contains($0) && !VoiceRecognition.incompleteAddress($0) &&
            ($0==pending || ($0.last?.isNumber != true && !Self.isResume($0)))}
        if let first=solid.filter({contains(Piece(text:$0,phase:.boundary))}).min(by:{$0.count<$1.count}) {
            tried.insert(first)
            return Piece(text:first,phase:.boundary)
        }
        if recheck==revision,quiet>=1.05,now-changed>=0.55,breaks.contains(pending),
           !pending.isEmpty,!VoiceRecognition.incompleteAddress(pending) {
            recheck=nil
            return Piece(text:pending,phase:.settled)
        }
        guard allowProbe,now-lastProbe >= (pause ? 0.32:0.85) else{return nil}
        let sample=now-changed>=0.18 ? pending:stable
        if let previewBase {
            guard let added=Self.suffix(sample,after:previewBase),added.folded.count>=4 else{return nil}
        }
        guard sample.count>=4,!tried.contains(sample),!tried.contains("~"+sample),
              pending.hasPrefix(sample),!VoiceRecognition.incompleteAddress(sample),contains(Piece(text:sample,phase:.preview)) else{return nil}
        lastProbe=now;tried.insert("~"+sample)
        return Piece(text:sample,phase:.preview)
    }
    mutating func commit(_ text:String,now:Double){
        guard let rest=Self.suffix(pending,after:text) else{return}
        finalResume=false;previous=text;submitted=now
        if !rest.isEmpty,spoken.hasSuffix(rest) {
            consumed=String(spoken.dropLast(rest.count));carry=""
        }else{consumed=spoken;carry=rest}
        breaks=breaks.compactMap{Self.suffix($0,after:text)}.filter{!$0.isEmpty}
        pending=rest;stable="";revision+=1;tried=[];lastProbe=now
    }
    mutating func discard(_ words:String) {
        carry="";consumed=words;spoken=words;pending="";stable="";breaks=[];tried=[];revision+=1
    }
}
