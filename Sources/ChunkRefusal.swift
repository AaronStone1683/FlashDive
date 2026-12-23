import Foundation

/// Closed vocabulary only. AX names, values, user text and raw system errors must
/// never become planner instructions or metadata, even when an app supplies them.
struct ChunkRefusal: Error {
    enum Code: String {
        case noWindow, wrongProcess, notMainLayer, noFrame, frameMismatch, windowMissing, windowAmbiguous, windowMismatch
        case noFocus, focusChanged, keyboardRole, spaceRole, noRole, roleChanged, noOwner, ownerChanged
        case noElementPID, elementPID, windowChanged, modal, protectedContent, dialog, noParent, ancestryLimit
        case unresolvedLabel, invalidPoint, hitMissing, hitChanged, covered, notButton, disabled, notAdjustment, labelChanged
        case missingReceipt, freshFrameTimeout
    }
    enum Stage: String { case bind, checkpoint, dispatch, beforeClick }
    var stageOverride:Stage?
    let code: Code
    let role: String
    let axStatus: Int32?
    init(_ code:Code, role:String="", axStatus:Int32?=nil) {
        self.code=code;self.axStatus=axStatus
        switch role {
        case "AXWebArea","AXCanvas","AXList","AXTable","AXOutline","AXSlider","AXButton","AXGroup",
             "AXTextField","AXTextArea","AXSearchField","AXComboBox","AXStaticText","AXLink","AXWindow":self.role=role
        case "":self.role="unknown"
        default:self.role="other"
        }
    }
    static func checkKeyboard(role:String, space:Bool)throws {
        guard ["AXWebArea","AXCanvas","AXList","AXTable","AXOutline","AXSlider"].contains(role) else{
            throw Self(.keyboardRole,role:role)
        }
        if space && !["AXWebArea","AXCanvas"].contains(role) {throw Self(.spaceRole,role:role)}
    }
    static func checkAdjustment(role:String, enabled:Bool, name:String)throws {
        guard role=="AXButton" else{throw Self(.notButton,role:role)}
        guard enabled else{throw Self(.disabled,role:role)}
        guard ["zoom in","zoom out","放大","缩小","increment","decrement","递增","递减"].contains(name) else{
            throw Self(.notAdjustment,role:role)
        }
    }
    func metadata(_ plan:ActionChunk, frame:Int, stage:Stage, sent:Int)->[String:Any] {
        var fields:[String:Any]=["frame":frame,"count":plan.actions.count,"sent":sent,"kind":plan.kind.rawValue,
            "reason":code.rawValue,"stage":(stageOverride ?? stage).rawValue,"role":role,"finalSpace":plan.actions.last?.row=="press,space"]
        if let axStatus {fields["axStatus"]=Int(axStatus)}
        return fields
    }
    var hint:String {
        switch code {
        case .notAdjustment,.notButton,.unresolvedLabel,.invalidPoint,.hitMissing:
            return "点击连发仅支持已核实的缩放或步进按钮，不要重复点击普通控件。若画面和任务明确支持方向键且键盘焦点正确，可改用方向键短序列；不要为恢复焦点盲点。"
        case .spaceRole:return "当前焦点只支持方向键连发，空格可能激活控件。核实后可只发方向键，不要追加空格。"
        case .keyboardRole,.noFocus,.focusChanged:
            return "焦点不支持方向键连发或已变化。核实当前控件，勿向输入框或按钮盲发按键；不要靠猜测点击来恢复焦点。"
        case .modal,.protectedContent,.dialog:return "目标受保护或有模态窗口，停止连发。请核实并在需要时请求用户确认。"
        case .missingReceipt,.freshFrameTimeout:return "未取得动作后的新画面，已停止连发，请先观察结果。"
        default:return "无法确认连发目标仍是同一窗口和控件。请按新画面核实，不要盲目点击或重放。"
        }
    }
    func feedback(sent:Int)->String {
        (sent==0 ? "本组未派发。":"本组已派发前 \(sent) 步，剩余动作已丢弃。按 history 核实，不能重放前缀。")+hint
    }
}
