import Foundation

/// A prefix stays valid while later words arrive. Rewrites invalidate only
/// decisions that depend on the edited part. No applications or UI labels here.
struct VoiceTurn {
    enum Update {case unchanged,changed,stop,revised,corrected}
    struct Piece:Equatable {
        let text:String
        // An unbroken utterance may have a stable prefix without an endpoint.
        let phase:VoiceGate.Phase
        var launch:VoiceRules.Launch?=nil
        var tentative:Bool {phase == .preview}
    }
    private(set) var pending=""
    private(set) var previous=""
    private(set) var submitted=0.0
    private(set) var changed=0.0
    private(set) var revision=0
    private var finalResume=false
    private var endpoint=false
    private var question=false
    private var sealed=false
    private var carry=""
    private var consumed=[String]()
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
    private static let clauses=try! NSRegularExpression(pattern:#"[，。！？；,;!?](?!\d)|\.(?=\s)|然后|接着|接下来|随后|下一步|再帮我|并且|\s+(?:and then|then|next)\s+"#,options:.caseInsensitive)
    static func isResume(_ text:String)->Bool {
        let phrase=text.clean.trimmingCharacters(in:CharacterSet(charactersIn:"。！!.")).clean.lowercased()
        return ["继续","继续执行","继续刚才的任务","恢复任务","resume","continue","resume task","continue task"].contains(phrase)
    }
    static func control(_ phrase:String)->Bool {
        let command=phrase.folded.trimmingCharacters(in:.punctuationCharacters)
        return ["暂停","暂停一下","暂停任务","停下","停一下","停止","停止执行","停止任务","等一下","等一等","等下","先停","先停一下","先暂停","请暂停","请停止","稍等一下","取消","取消任务","算了","别动",
                "pause","stop","holdon","wait","pleasepause","pleasestop","cancel","stopplease","cancelthat","nevermind"].contains(command)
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
    // Automatic punctuation can be added or removed between already
    // dispatched clauses. Still reject changes to the actual words.
    private func remainder(_ words:String)->String? {
        var rest=words
        for prefix in consumed {
            guard let tail=Self.suffix(rest,after:prefix) else{return nil}
            rest=tail
        }
        return rest.trimmingCharacters(in:Self.separators)
    }
    func contains(_ piece:Piece)->Bool {
        if piece.phase == .settled {return pending==piece.text}
        guard let tail=Self.suffix(pending,after:piece.text) else{return false}
        if piece.launch != nil && !piece.tentative && !hasBoundary(piece) {return false}
        if question && (piece.tentative || piece.launch != nil || !tail.isEmpty || VoiceRules.opensApp(pending)) {return false}
        if !tail.isEmpty {
            if VoiceRules.objection(tail) || VoiceRules.needsEndpoint(piece.text) {return false}
            if piece.launch != nil && !VoiceRules.startsTask(tail) {return false}
        }
        return true
    }
    // Only standalone ASR finals are eligible. A clause inside another
    // instruction can depend on an earlier navigation or dictated content.
    func directNavigation(_ piece:Piece)->VoiceNavigation? {
        guard endpoint,!question,piece.phase == .boundary,piece.text==pending,
              carry.isEmpty,consumed.isEmpty,spoken.trimmingCharacters(in:Self.separators)==pending else{return nil}
        return VoiceNavigation.parse(spoken)
    }
    func hasBoundary(_ piece:Piece)->Bool {
        breaks.contains(piece.text)
    }
    private mutating func mark(_ value:String) {
        let prefix=value.trimmingCharacters(in:Self.separators)
        if !prefix.isEmpty && !breaks.contains(prefix) {breaks.append(prefix)}
    }
    mutating func hear(_ words:String,now:Double,final:Bool=false,pauses:[String]=[])->Update {
        // A late final can extend or replace the same partial that paused
        // the task. Only a fresh recognition segment can authorize new work.
        guard !sealed else{return .unchanged}
        guard let tail=remainder(words) else{return .revised}
        if Self.control(tail) {sealed=true;return .stop}
        // A correction starting a fresh ASR segment supersedes pending work.
        // Don't let a slow gate commit the earlier target after the correction.
        let replacement=VoiceRules.replacement(in:tail)
        let corrected = replacement != nil || (!carry.isEmpty && (Self.correction(tail) || Self.nonRequest(tail)))
        if corrected {carry="";stable="";breaks=[];tried=[];recheck=nil}
        let effective=final ? (replacement ?? tail):tail
        let next=[carry,effective].filter{!$0.isEmpty}.joined(separator:" ").trimmingCharacters(in:Self.separators)
        finalResume=final && Self.isResume(next) && Self.isResume(words)
        endpoint=final
        question=words.clean.last.map{"？?".contains($0)} == true
        // Rebuild evidence on each hypothesis. A comma or word timestamp can
        // disappear even if the normalized words themselves are unchanged.
        breaks.removeAll()
        if !carry.isEmpty && carry != next {mark(carry)}
        for pause in pauses where replacement==nil {
            if let part=remainder(pause),!part.isEmpty {
                let candidate=[carry,part].filter{!$0.isEmpty}.joined(separator:" ")
                if next.hasPrefix(candidate) && !VoiceRules.needsEndpoint(candidate) {mark(candidate)}
            }
        }
        spoken=words
        let ns=next as NSString
        for match in Self.clauses.matches(in:next,range:NSRange(location:0,length:ns.length)) where match.range.location>0 {
            let prefix=ns.substring(to:match.range.location)
            if VoiceRules.needsEndpoint(prefix) {break}
            if Self.control(ns.substring(from:NSMaxRange(match.range))) {sealed=true;return .stop}
            mark(prefix)
        }
        if final || words.clean.last.map({"，,。！!；;".contains($0)}) == true {mark(next)}
        if !final && !breaks.contains(next) && next==pending {tried.remove(next)}
        if next==pending && !corrected {return .unchanged}
        let old=corrected ? "":pending
        if !old.isEmpty,let diff=Self.suffix(next,after:old) {
            if Self.control(diff) && !VoiceRules.needsEndpoint(old) {sealed=true;return .stop}
            if now-changed>=0.14 {stable=old}
        }else if !old.isEmpty {
            stable="";lastProbe=0
            tried=tried.filter{next.hasPrefix($0.hasPrefix("~") ? String($0.dropFirst()):$0)}
        }
        changed=now;revision+=1;pending=next
        return corrected ? .corrected:.changed
    }
    mutating func boundary(){
        sealed=false;carry=pending;spoken="";consumed=[]
    }
    mutating func next(now:Double,quiet:Double,allowProbe:Bool,streaming:Bool=false,previewBase:String?=nil,
                       resolve:((String)->VoiceRules.Launch?)?=nil)->Piece? {
        // A bare continuation can dispatch a real suspended task locally.
        // Never treat a partial "continue…" as that command.
        if Self.isResume(pending) && !finalResume {return nil}
        guard !VoiceRules.withoutConnector(pending).isEmpty else{return nil}
        let pause=quiet>=VoiceRules.wordGap && now-changed>=0.18
        // A microphone pause may precede the final recognition callback.
        // Probe it early, but only commit at a known transcript boundary.
        if pause && !streaming {mark(pending)}
        let solid=breaks.filter{!tried.contains($0) && !VoiceRecognition.incompleteAddress($0) &&
            ($0==pending || ($0.last?.isNumber != true && !Self.isResume($0)))}
        for first in solid.sorted(by:{$0.count<$1.count}) {
            guard contains(Piece(text:first,phase:.boundary)),!VoiceRules.withoutConnector(first).isEmpty else{continue}
            let whole=first==pending
            let local=question ? nil:resolve?(first)
            if let local {
                let piece=Piece(text:first,phase:.boundary,launch:local)
                guard contains(piece) else{continue}
                tried.insert(first)
                return piece
            }
            // A trailing comma can be revised. Only a local launch may
            // consume it before the next words or an actual ASR endpoint.
            if streaming && whole && !endpoint {continue}
            tried.insert(first)
            return Piece(text:first,phase:.boundary)
        }
        if recheck==revision,quiet>=1.05,now-changed>=0.55,breaks.contains(pending),
           !pending.isEmpty,!VoiceRecognition.incompleteAddress(pending) {
            recheck=nil
            return Piece(text:pending,phase:.settled)
        }
        guard allowProbe,!question,!VoiceRules.needsEndpoint(pending),
              VoiceNavigation.parse(pending)==nil else{return nil}
        if streaming && !endpoint,let resolve,VoiceRules.opensApp(pending) {
            // A stalled partial is not a pause. Require both clocks and
            // never promote a short app alias or a loose catalog match.
            guard quiet>=VoiceRules.shortPause,now-changed>=VoiceRules.stableText,
                  !tried.contains("~"+pending),!VoiceRecognition.incompleteAddress(pending),
                  !tried.contains(pending) else{return nil}
            tried.insert("~"+pending)
            guard let local=resolve(pending),local.acceptsPause else{return nil}
            return Piece(text:pending,phase:.preview,launch:local)
        }
        guard now-lastProbe >= (pause ? 0.32:0.85) else{return nil}
        let sample=now-changed>=0.18 ? pending:stable
        if let previewBase {
            guard let added=Self.suffix(sample,after:previewBase),added.folded.count>=4 else{return nil}
        }
        guard sample.count>=4,!tried.contains(sample),!tried.contains("~"+sample),
              !streaming || VoiceRules.canProbe(sample),
              pending.hasPrefix(sample),!VoiceRecognition.incompleteAddress(sample),contains(Piece(text:sample,phase:.preview)) else{return nil}
        lastProbe=now;tried.insert("~"+sample)
        return Piece(text:sample,phase:.preview)
    }
    mutating func commit(_ text:String,now:Double){
        guard let rest=Self.suffix(pending,after:text) else{return}
        finalResume=false;previous=text;submitted=now
        // While a final result is being judged, the recognizer may already
        // have rolled over. Only consume words from this recognition segment.
        let current=remainder(spoken) ?? ""
        if !rest.isEmpty,current.hasSuffix(rest) {
            let part=String(current.dropLast(rest.count)).trimmingCharacters(in:Self.separators)
            if !part.isEmpty {consumed.append(part)}
            carry=""
        }else if !current.isEmpty,rest.hasSuffix(current) {
            carry=String(rest.dropLast(current.count)).clean
        }else{
            if !current.isEmpty {consumed.append(current)}
            carry=rest
        }
        breaks=breaks.compactMap{Self.suffix($0,after:text)}.filter{!$0.isEmpty}
        pending=rest;stable="";revision+=1;tried=[];lastProbe=now
    }
    mutating func discard(_ words:String) {
        carry="";consumed=words.isEmpty ? []:[words];spoken=words;pending="";stable="";breaks=[];tried=[];revision+=1
    }
}
