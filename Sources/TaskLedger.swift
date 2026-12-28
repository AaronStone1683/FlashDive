import Foundation

/// Compact non-executable observations. Only user-provided spans can be
/// milestones. A matching visual change never promotes one by itself.
struct TaskLedger {
    private(set) var scope=0
    private var surface:DiveSurface?
    private var observed=[String]()
    private var stages=[String]()
    private var expectation:String?
    private var origin:String?
    private var epoch=0
    private var revision=0
    private var activeObject:String?
    var clauseCount:Int {stages.count}
    var stamp:[Int] {[epoch,scope,revision]}

    mutating func start(_ goal:String,epoch:Int) {
        self.epoch=epoch;stages=[]
        guard !TaskMemory.sensitive(goal),goal.count<=500,
              goal.range(of:#"[“”"'「」‘’]|(?:https?://)"#,options:.regularExpression)==nil else{return}
        // Hints for independent clauses, never action boundaries. Avoid splitting
        // payload text, bare commas, or raw values into new executable requests.
        let marker=#"\s*(?:[，,。；;]?\s*(?:然后|接下来|随后|最后)|[,;]?\s+\b(?:and then|then|after that|finally)\b\s+)"#
        let spans=goal.replacingOccurrences(of:marker,with:"\n",options:[.regularExpression,.caseInsensitive])
            .split(separator:"\n").map{String($0).clean}
        guard (2...6).contains(spans.count),
              spans.allSatisfy({(2...48).contains($0.count) && goal.contains($0)}) else{return}
        stages=spans
    }
    mutating func bind(_ next:DiveSurface) {
        defer{surface=next}
        if surface==next && surface?.titleStamp==next.titleStamp {return}
        scope+=1;revision+=1;activeObject=nil
    }
    mutating func dispatched(_ action:DiveAction,on target:DiveSurface,lane:String) {
        bind(target)
        revision+=1
        origin=["ax","dom","vision"].contains(lane) ? lane:"executor"
        switch action.verb {
        case .click:expectation="navigationOrFocus"
        case .type,.fill,.paste,.draft:expectation="textPresent"
        case .scroll,.drag:expectation="viewportOrPosition"
        case .launch:expectation="window"
        default:expectation="visibleResult"
        }
    }
    mutating func evidence(_ value:ActionFeedback.Effect) {
        revision+=1
        observed=Array((observed+[value.rawValue]).suffix(4))
    }
    mutating func target(_ userSpan:String) {activeObject=userSpan;revision+=1}
    func fields(completed:[String])->Ark.Object {
        var result:Ark.Object=["scope":scope,"revision":revision]
        if let origin {result["via"]=origin}
        if let expectation {result["check"]=expectation}
        if let activeObject {result["targetHint"]=activeObject}
        if !observed.isEmpty {result["outcomes"]=observed}
        if !stages.isEmpty {result["unconfirmed"]=stages.filter{!completed.contains($0)}}
        return result
    }
}

/// Explicit continuation while a command is running. One pending user request,
/// never a queue of model actions. Only a successful, still-current run drains it.
struct PendingFollowUp {
    let text:String
    let generation:Int
    let selected:Int32
    let queuedAt:Double
    init?(_ input:String,generation:Int,selected:Int32,now:Double) {
        let value=input.clean
        guard value.count<=500,!TaskMemory.sensitive(value),TaskCheckpoint.eligible(value,appID:""),
              value.range(of:#"^(?:然后|接着|完成后|之后再|接下来|and then\b|then\b|after that\b)[,，\s]*\S+"#,options:[.regularExpression,.caseInsensitive]) != nil,
              !VoiceTurn.correction(value) else{return nil}
        text=value;self.generation=generation;self.selected=selected;queuedAt=now
    }
    func ready(generation:Int,selected:Int32,now:Double,finished:Bool)->Bool {
        finished && self.generation==generation && self.selected==selected && (0...120).contains(now-queuedAt)
    }
}
