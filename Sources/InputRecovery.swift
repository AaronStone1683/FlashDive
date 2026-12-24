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
