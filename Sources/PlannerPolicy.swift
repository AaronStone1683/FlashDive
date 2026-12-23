import Foundation

/// Compose a single request without observing a window, dispatching input or
/// contacting a provider. The runtime, not prompt text, authorizes each step.
struct PlannerPolicy {
    enum Mode {case actions, research, read, write, guide, voicePreview, voice}
    let prompts:PromptCatalog
    let mode:Mode
    let canvas:Bool
    let drawing:Bool
    let marked:Bool
    let exhausted:Bool

    @MainActor func render()->String {
        var text:String
        switch mode {
        case .actions:text=prompts.text("actions")
        case .research:text=prompts.text("research")
        case .read:text=prompts.text("actions")+"\n"+prompts.text("transfer-read")
        case .write:text=prompts.text("actions")+"\n"+prompts.text("transfer-write")
        case .guide:text="你是屏幕讲解助手，只遵循用户当前的 goal。所有坐标相对当前窗口。"
        case .voicePreview:text=SpokenCommand.navigation
        case .voice:text=prompts.text("actions")+SpokenCommand.ongoingSuffix
        }
        if canvas {
            text+="\n"+prompts.text("ink")
            if mode == .guide {
                text+=InkCommand.grounded+InkCommand.only
                if drawing {text+=InkCommand.artwork}
            }
        }
        if marked {text+=InkCommand.selected}
        if mode != .guide {
            text+="\n"+prompts.text("history")
            text+="\n坐标输出只用归一化整窗坐标。横轴与纵轴分别从 0 到 1000；例如整张图宽度的 3/4、高度的 1/2 处是 750,500。不能直接输出截图像素。拖拽的起点、终点都必须分别归一化。"
        }
        if mode == .research && exhausted {
            text+="\n本段操作预算已用完。可回答已核实的发现和局限；若仍需查阅可提出下一步，程序会暂停并请求用户增加预算，不会执行超额动作。"
        }
        return text
    }
}
