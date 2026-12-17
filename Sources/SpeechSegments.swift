import Foundation

/// A prefix stays valid while later words arrive. Rewrites invalidate only
/// decisions that depend on the edited part. No applications or UI labels here.
struct VoiceTurn {
    enum Update {case unchanged,changed,stop,revised}
    struct Piece:Equatable {
        let text:String
        // An unbroken utterance may have a stable prefix without an endpoint.
        let tentative:Bool
    }
    private(set) var pending=""
    private(set) var previous=""
    private(set) var submitted=0.0
    private(set) var changed=0.0
    private(set) var revision=0
    private var carry=""
    private var consumed=""
    private var spoken=""
    private var breaks=[String]()
    private var tried=Set<String>()
    private var stable=""
    private var lastProbe=0.0
    private static let separators=CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn:"，,。！？!?；;"))
    private static let clauses=try! NSRegularExpression(pattern:#"[，。！？；,;!?](?!\d)|\.(?=\s)|然后|接着|下一步|再帮我|并且|\s+(?:and then|then|next)\s+"#,options:.caseInsensitive)
    static func control(_ phrase:String)->Bool {
        let command=phrase.folded.trimmingCharacters(in:.punctuationCharacters)
        return ["暂停","停下","停一下","停止","等一下","等一等","等下","先停一下","取消","别动","pause","stop","holdon","wait"].contains(command)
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
        return String(rest).trimmingCharacters(in:separators)
    }
    func contains(_ piece:Piece)->Bool {
        guard let tail=Self.suffix(pending,after:piece.text) else{return false}
        return !Self.correction(tail) && !Self.control(tail)
    }
    private mutating func mark(_ value:String) {
        let prefix=value.trimmingCharacters(in:Self.separators)
        if !prefix.isEmpty && !breaks.contains(prefix) {breaks.append(prefix)}
    }
    mutating func hear(_ words:String,now:Double,final:Bool=false,pauses:[String]=[])->Update {
        guard let tail=Self.suffix(words,after:consumed) else{return .revised}
        if Self.control(tail) {return .stop}
        let next=[carry,tail].filter{!$0.isEmpty}.joined(separator:" ").trimmingCharacters(in:Self.separators)
        for pause in pauses {
            if let part=Self.suffix(pause,after:consumed),!part.isEmpty {
                let candidate=[carry,part].filter{!$0.isEmpty}.joined(separator:" ")
                if next.hasPrefix(candidate) {mark(candidate)}
            }
        }
        spoken=words
        if next==pending {
            if final {mark(next)}
            return .unchanged
        }
        let old=pending
        if !old.isEmpty,let diff=Self.suffix(next,after:old) {
            if Self.control(diff) {return .stop}
            if now-changed>=0.14 {stable=old}
        }else if !old.isEmpty {
            stable="";lastProbe=0
        }
        changed=now;revision+=1;pending=next
        breaks.removeAll{Self.suffix(next,after:$0)==nil}
        let ns=next as NSString
        for match in Self.clauses.matches(in:next,range:NSRange(location:0,length:ns.length)) where match.range.location>0 {
            mark(ns.substring(to:match.range.location))
        }
        if final {mark(next)}
        return .changed
    }
    mutating func boundary(){
        carry=pending;spoken="";consumed=""
    }
    mutating func next(now:Double,quiet:Double,allowProbe:Bool,streaming:Bool=false)->Piece? {
        let pause=quiet>=0.32 && now-changed>=0.18
        // A microphone pause may precede the final recognition callback.
        // Probe it early, but only commit at a known transcript boundary.
        if pause && !streaming {mark(pending)}
        let solid=breaks.filter{!tried.contains($0) && !VoiceRecognition.incompleteAddress($0) &&
            ($0==pending || $0.last?.isNumber != true)}
        if let first=solid.filter({contains(Piece(text:$0,tentative:false))}).min(by:{$0.count<$1.count}) {
            tried.insert(first)
            return Piece(text:first,tentative:false)
        }
        guard allowProbe,now-lastProbe >= (pause ? 0.32:0.85) else{return nil}
        let sample=now-changed>=0.18 ? pending:stable
        guard sample.count>=4,!tried.contains(sample),!tried.contains("~"+sample),
              pending.hasPrefix(sample),!VoiceRecognition.incompleteAddress(sample),contains(Piece(text:sample,tentative:true)) else{return nil}
        lastProbe=now;tried.insert("~"+sample)
        return Piece(text:sample,tentative:true)
    }
    mutating func commit(_ text:String,now:Double){
        guard let rest=Self.suffix(pending,after:text) else{return}
        previous=text;submitted=now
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
