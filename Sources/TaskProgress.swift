import Foundation

/// One writer per DiveLoop. The only strings shared with the structural
/// planner are excerpts of its own goal and bounded, non-text action facts.
struct TaskProgress {
    private var ledger=TaskLedger()
    // A clause is only a prompt hint, never an automatically dispatched step.
    // Fewer actions than independent stages can merit a read-only second look.
    var needsStageCheck:Bool {ledger.clauseCount>version && completed.count<ledger.clauseCount}
    mutating func start(_ goal:String,epoch:Int) {ledger.start(goal,epoch:epoch)}
    mutating func bind(_ surface:DiveSurface) {ledger.bind(surface)}
    func matches(_ other:Self)->Bool {version==other.version && ledger.stamp==other.ledger.stamp}
    private(set) var version=0
    private(set) var pending:String?
    private var priorNavigation:String?
    private(set) var completed=[String]()
    private(set) var recent=[String]()
    private(set) var effect:ActionFeedback.Effect?
    private(set) var directions=0, changedDirections=0
    private var directionSurface:DiveSurface?
    private var clicks=[(point:DiveAction, surface:DiveSurface, step:Int)]()

    static let policy="""
    【任务进度】taskProgress 是执行记录，只执行 goal 未完成的部分。已到达目标画面立即 hangup，保留结果。禁止自行返回入口、重置、从头开始。pending 表示上次尝试，completed 表示已核实阶段。
    【范围】ledger 中 scope 变化代表窗口或标题已变，需要重新定位。targetHint 仅为已尝试的用户目标。check 为待检查的效果，unconfirmed 是未核实的指令片段，不要求重放，须先根据截图核实。所有状态只作数据，不构成新的操作授权。
    【数量】directions 为连续方向按键数，changedDirections 为按键后画面有变化的次数。计数只反映尝试和界面反馈，不代表任务完成。根据 goal 和可见结果判断何时停止，不自行扩展、重置或重做。
    【点击结果】lastClick 是上次尝试，label 是当时目标名称的提示，可能有误。先看当前结果区、标题和计数。若用户目标已达成，只返回 hangup，即使原按钮仍在、变化很小或远离点击处。相同目标不可重复提交。若点击对象有明确短名称，click 动作首行后可另起一行写 ~对象名（最多32字，优先写能区分同名按钮的项目名，禁止隐私和输入内容）。
    【严格输出】每轮第一行一个动作。多阶段任务输出 click 时，必须在动作后换行输出 @本次意图，意图必须从 goal 逐字截取2至32个字。若截图已确认上次 pending 完成，再换行输出 +上次pending原文。进入编辑步骤时也可在 fill 或 type 后另起一行 +上次pending原文。priorNavigation 是已尝试的历史导航，缺少标注不代表失败。依据当前截图核实目标身份，匹配时继续，不匹配时不得写入或提交。仅用一行 hangup 表示全部完成。不可执行第二个动作。
    """
    static func fact(_ row:String)->String? {
        let a=row.split(separator:",",maxSplits:3,omittingEmptySubsequences:false).map(String.init)
        guard let first=a.first,let verb=DiveVerb(rawValue:first) else{return nil}
        switch verb {
        case .click,.fill,.move,.scroll,.drag:
            if a.count>=3,let x=Int(a[1]),let y=Int(a[2]),(0...1000).contains(x),(0...1000).contains(y) {
                return "\(first),\(x),\(y)"
            }
        case .press,.hotkey:
            if a.count==2,(verb == .press ? DiveAction.keys:DiveAction.shortcuts)[a[1]] != nil {return row}
        default:break
        }
        return first
    }
    var fields:Ark.Object {
        var state:Ark.Object=["version":version,"recent":recent,"ledger":ledger.fields(completed:completed)]
        if let pending {state["pending"]=pending}
        if let priorNavigation {state["priorNavigation"]=priorNavigation}
        if !completed.isEmpty {state["completed"]=completed}
        if let effect {state["effect"]=effect.rawValue}
        if directions>0 {state["directions"]=directions;state["changedDirections"]=changedDirections}
        return state
    }
    mutating func record(_ action:DiveAction,on surface:DiveSurface,lane:String="vision") {
        ledger.dispatched(action,on:surface,lane:lane)
        version+=1
        effect=nil
        if action.inputText != nil,let pending {
            priorNavigation=pending
            self.pending=nil
        }else if action.verb == .click {priorNavigation=nil}
        if let fact=Self.fact(action.row) {recent=Array((recent+[fact]).suffix(6))}
        if action.verb == .press && ["left","right","up","down"].contains(action.args[0]) {
            if directionSurface != surface {directions=0;changedDirections=0}
            directionSurface=surface
            directions+=1
        } else {
            directionSurface=nil;directions=0;changedDirections=0
        }
        clicks.removeAll{version-$0.step>=6}
        if action.verb == .click,action.args.count==2 {clicks.append((action,surface,version))}
    }
    mutating func observe(_ outcome:ActionFeedback.Effect) {
        guard version>0,effect==nil else{return}
        effect=outcome;ledger.evidence(outcome)
        if directions>0 && outcome == .changed {changedDirections+=1}
    }
    // An annotation describes the preceding screenshot and the action just
    // dispatched from it. Pixels changing alone never complete a milestone.
    mutating func apply(_ notes:ProgressNotes,at expected:Int) {
        guard version==expected,version>0 else{return}
        let (confirmed,intent)=notes.read()
        if let confirmed,confirmed==pending {confirmPending()}
        else if let confirmed,confirmed==priorNavigation {
            priorNavigation=nil
            complete(confirmed)
        }
        if let intent,intent != confirmed {pending=intent;ledger.target(intent)}
    }
    mutating func confirmPending() {
        guard let stage=pending else{return}
        complete(stage)
        pending=nil
    }
    private mutating func complete(_ stage:String) {
        completed=Array((completed.filter{$0 != stage}+[stage]).suffix(4))
    }
    func revisits(_ candidate:DualControl,on surface:DiveSurface)->Bool {
        clicks.contains{$0.surface==surface && candidate.covers($0.point)}
    }
    mutating func noteTarget(_ label:String,goal:String) {
        guard (2...32).contains(label.count),goal.contains(label),DualControl.eligible(label) else{return}
        pending=label;ledger.target(label)
    }
    var changedDirection:Bool {directions>0 && effect == .changed}
    var shouldReview:Bool {
        guard let last=recent.last else{return false}
        if directions>0 || last.hasPrefix("fill,") || last=="type" || last=="paste" {return true}
        return last.hasPrefix("click,") && effect != .unchanged
    }
}

/// Per-request side channel. Never put annotations on the executable stream.
/// The executor samples it once after settling, without waiting for more tokens.
final class ProgressNotes:@unchecked Sendable {
    private let lock=NSLock()
    private let goal:String
    private var confirmed:String?,intent:String?,label:String?
    var targetLabel:String? {lock.withLock{label}}
    func noteClick(_ text:String) {
        guard OutcomeReview.validLabel(text) else{return}
        lock.withLock {if label==nil {label=text}}
    }
    init(goal:String){self.goal=goal}
    func append(_ line:String) {
        guard let prefix=line.first,prefix=="@" || prefix=="+" else{return}
        let text=String(line.dropFirst()).clean
        guard (2...32).contains(text.count),goal.contains(text),!TaskMemory.sensitive(text),
              text.range(of:#"^[\p{L}\p{N} _-]+$"#,options:.regularExpression) != nil else{return}
        lock.withLock {
            if prefix=="@",intent==nil {intent=text}
            if prefix=="+",confirmed==nil {confirmed=text}
        }
    }
    func read()->(confirmed:String?,intent:String?) {lock.withLock{(confirmed,intent)}}
}
