import AppKit

/// One outstanding write per task. A different window, a new frame, and
/// switching between type and paste are not evidence that the write failed.
struct InputRecovery {
    let text:String
    let origin:DiveSurface
    private(set) var recovering=false
    private var refocus:(surface:DiveSurface,time:Double)?
    private var retried=false
    private var seenInWindow:CGWindowID?

    init(_ text:String,on surface:DiveSurface) {
        self.text=text
        origin=surface
    }

    func matches(_ action:DiveAction)->Bool {
        action.inputText==text
    }

    mutating func withheld() {
        recovering=true
        refocus=nil
    }

    /// Track only dispatched actions, never suggestions. Outside recovery,
    /// ordinary focus changes start a new field as before.
    mutating func keep(after action:DiveAction,on surface:DiveSurface,at time:Double)->Bool {
        if matches(action) {
            retried=true
            refocus=nil
            return true
        }
        switch action.verb {
        case .launch:return false
        case .click,.press,.hotkey:
            guard recovering else{return false}
            if ["press,enter","press,esc","hotkey,cmd+n","hotkey,cmd+t","hotkey,cmd+s"].contains(action.row) {
                return false
            }
            let focus=(action.verb == .click && (action.args.count==2 || action.args.last=="left")) ||
                ["press,tab","hotkey,cmd+l","hotkey,cmd+f"].contains(action.row)
            refocus=focus ? (surface,time):nil
        case .drag,.scroll:refocus=nil
        default:break
        }
        return true
    }

    enum Evidence {
        case visible,previouslyVisible,unconfirmed,refocused,exhausted
        var hint:String {
            switch self {
            case .visible:return "画面中可见相同文字，可能位于其他位置。核对目标框，已有正确内容就继续下一步，勿重复写入。"
            case .previouslyVisible:return "此窗口此前可见相同文字。可能因选中或遮挡而暂时不可见，先核对结果，不重输。"
            case .unconfirmed:return "上次输入结果不明。核对目标框，已有内容就继续。仅在明确为空时先点击该框或用聚焦快捷键，等新截图。不要直接重输。"
            case .refocused:return "已尝试重新聚焦。仅在新截图能确认正确输入框已聚焦且为空时，可重试一次。否则检查已有内容或换路径。"
            case .exhausted:return "已重试输入，禁止再次写入。核对结果或换路径。"
            }
        }
    }

    mutating func evidence(in state:DiveObservation,words:[Word])->Evidence {
        if retried {return .exhausted}
        // A screen-wide match can veto a replay but cannot prove field contents.
        let needle=WindowTransfer.normalized(text).lowercased()
        if !needle.isEmpty && (words.contains{WindowTransfer.normalized($0.text).lowercased().contains(needle)} ||
            WindowTransfer.visible(text,in:words)) {
            seenInWindow=state.surface.id
            return .visible
        }
        // A selection highlight or a blinking caret can break OCR on the next frame.
        if seenInWindow==state.surface.id {return .previouslyVisible}
        guard recovering,let refocus,refocus.surface==state.surface,
              state.shot.stamp>refocus.time,!words.isEmpty else{return .unconfirmed}
        return .refocused
    }
}

/// A point write is one uninterrupted gesture. Only the *next* observation
/// can authorize recovery. Never infer emptiness from pixels or OCR absence.
struct FillReview {
    let action:DiveAction
    let surface:DiveSurface
    private(set) var attempted:Double
    private(set) var refocus:DiveAction?
    private(set) var retried=false
    private(set) var field:EditorFocus?
    private(set) var status:Status = .unknown
    enum Status:String {
        case unknown,empty,occupied,mismatch,exhausted
        var hint:String {
            switch self {
            case .unknown:return "未取得目标框状态，核对正文。若截图明确显示原落点偏离且目标框为空，可返回 click,x,y,focus 重新定位到附近编辑行一次，暂不重输。不可用它点击按钮或提交。"
            case .empty:return "目标编辑框为空。若截图确认目标正确且确实为空，只能用 type 加上次完整原文补写一次。不可提交。"
            case .occupied:return "目标框已有内容。逐字核对用户原文，不要重复写入或自动推断已提交。"
            case .mismatch:return "焦点或窗口与上一次输入不匹配。核对目的地，禁止重输或提交。"
            case .exhausted:return "已尝试恢复，未确认写入。不要重输或提交。"
            }
        }
    }
    init(_ action:DiveAction,on surface:DiveSurface,at time:Double) {
        self.action=action;self.surface=surface;attempted=time
    }
    func nearby(_ click:DiveAction)->Bool {
        guard click.verb == .click,click.args.count==2,let x=Double(click.args[0]),let y=Double(click.args[1]),
              let a=Double(action.args[0]),let b=Double(action.args[1]) else{return false}
        return abs(x-a)<=120 && abs(y-b)<=60
    }
    mutating func observe(_ current:DiveSurface,focus:EditorFocus?) {
        guard status != .mismatch,status != .occupied,status != .exhausted else{return}
        guard current==surface else{status = .mismatch;return}
        guard let focus else{
            status = retried || field != nil || refocus != nil ? .exhausted:.unknown
            return
        }
        guard focus.surface==surface,focus.covers(refocus ?? action),
              field?.sameField(focus) != false else{status = .mismatch;return}
        field=focus
        if focus.empty==false {status = .occupied}
        else if retried {status = .exhausted}
        else if focus.empty==true {status = .empty}
        else {status = .unknown}
    }
    mutating func reposition(_ click:DiveAction,at time:Double)->Bool {
        guard status == .unknown,field==nil,refocus==nil,!retried,nearby(click) else{return false}
        refocus=click;attempted=time
        return true
    }
    func permits(_ proposal:DiveAction,on current:DiveSurface,live:EditorFocus?,now:Double)->Bool {
        guard !retried,!action.generated,status == .empty,current==surface,now-attempted>=0.35,
              let field,field.empty==true,let live,live.empty==true,field.sameField(live),
              proposal.inputText==action.inputText,!proposal.generated else{return false}
        return !proposal.writesAtPoint || live.covers(proposal)
    }
    mutating func didRetry(at time:Double){retried=true;attempted=time;status = .unknown}
}
