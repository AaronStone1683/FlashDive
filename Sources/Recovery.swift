import AppKit

// A handoff ends this run. It never schedules an action, even if the model's
// explanation happens to contain a transport or parser error message.
struct RecoveryHandoff:LocalizedError {
    enum Kind:String {
        case ask = "Input needed"
        case confirm = "Review needed"
        case exhausted = "Recovery paused"
    }
    let kind:Kind
    let message:String
    var errorDescription:String? {kind.rawValue+" · "+message}
    static func isNotice(_ text:String)->Bool {
        [Kind.ask,.confirm,.exhausted].contains{text.hasPrefix($0.rawValue+" · ")}
    }
}

enum RecoverySignal {
    case observe(String),replan(String),ask(String),confirm(String)
    init?(_ action:DiveAction) {
        let reason=action.args.joined(separator:",").clean
        switch action.verb {
        case .retry:self = .observe(reason.isEmpty ? "The current view was unclear.":reason)
        case .replan:self = .replan(reason.isEmpty ? "No reliable path found.":reason)
        case .ask:self = .ask(reason)
        case .confirm:
            if Self.missingView(reason) {self = .observe(reason)}
            else {self = .confirm(reason.isEmpty ? "Please review the current screen.":reason)}
        default:return nil
        }
    }

    // Older planners overload confirm. Only a single, plain statement about a
    // missing visual target can become a new observation. Mixed reasons stop.
    private static func missingView(_ reason:String)->Bool {
        let text=reason.lowercased().trimmingCharacters(in:CharacterSet(charactersIn:"。.!！"))
        let sensitive=#"确认|授权|权限|同意|允许|密码|验证码|口令|登录|隐私|敏感|安全|支付|付款|购买|转账|删除|提交|发送|发出|已发|执行|覆盖|是否|不能|需要|请|用户|风险|不确定|confirm|approv|permission|authori|consent|password|credential|login|sign in|security|code|sensitive|pay|purchase|delete|submit|send|sent|allow|unsure|unsafe|please|need"#
        guard text.range(of:sensitive,options:.regularExpression)==nil else{return false}
        let uiTarget=#"(?:草稿|页面|窗口|对话框|文本框|输入框|界面|表单|菜单|入口|选项|按钮|控件|标签|图标|列表|面板|目标|字段|链接|搜索框|结果|工具栏|页签|draft|page|window|dialog|button|menu|field|icon|tab|link|input|toolbar|panel|box)$"#
        guard text.range(of:uiTarget,options:.regularExpression) != nil else{return false}
        let missing=#"^(?:未看到|没有看到|找不到|未找到|看不到|未发现|无法找到|cannot see |cannot find |can't find |could not find |no visible )[\p{L}\p{N}\p{Zs}@._+\"「」“”’'-]{1,86}$"#
        return text.range(of:missing,options:.regularExpression) != nil
    }
}

struct Recovery {
    enum Stage:String {
        case observe="observe",replan="replan",reflect="reflect"
        var title:String {
            switch self {
            case .observe:return "Looking again…"
            case .replan:return "Trying another approach…"
            case .reflect:return "Thinking deeper…"
            }
        }
    }
    private(set) var attempts=0
    private(set) var reflections=0
    private(set) var stage:Stage?
    private var canThink=true
    private var failures=[[String:String]]()
    private var waits=0
    // Keep a bounded set of affected areas, not a history of window captures.
    private struct Click {
        let surface:DiveSurface
        let action:DiveAction
        let patch:CGImage
    }
    private var clicks=[Click]()
    private var baseline:(DiveSurface,CGImage)?
    private var uncertainInput:DiveAction?
    private var reflectionRequested=false

    var payload:Ark.Object? {
        guard attempts>0 else{return nil}
        return ["mode":stage?.rawValue ?? "verify","attempt":attempts,"failures":failures,
                "lastInputUnverified":uncertainInput != nil]
    }

    mutating func schedule(_ signal:RecoverySignal,window:CGWindowID,last:String?,proposed:String?=nil,ark:Bool)throws {
        let reason:String,changeStrategy:Bool
        switch signal {
        case .ask(let text):throw RecoveryHandoff(kind:.ask,message:text)
        case .confirm(let text):throw RecoveryHandoff(kind:.confirm,message:text)
        case .observe(let text):reason=text;changeStrategy=false
        case .replan(let text):reason=text;changeStrategy=true
        }
        guard attempts<3 else{throw RecoveryHandoff(kind:.exhausted,message:reason)}
        attempts+=1
        reflectionRequested=false
        var record=["reason":String(reason.prefix(160)),"window":String(window)]
        record["lastDispatched"]=last
        record["rejectedProposal"]=proposed
        failures.append(record)
        if attempts==3 && ark && canThink && reflections<2 {stage = .reflect}
        else {stage = attempts==1 && !changeStrategy ? .observe:.replan}
    }
    mutating func beginRequest()->Bool {
        guard stage == .reflect else{return false}
        guard canThink,!reflectionRequested,reflections<2 else{stage = .replan;return false}
        reflectionRequested=true
        reflections+=1
        return true
    }
    mutating func fallback(){
        canThink=false
        stage = .replan
    }
    mutating func repeatedWait()->Bool {
        waits+=1
        return waits>2
    }

    private static let whole=CGRect(x:0,y:0,width:1,height:1)
    private func patch(_ action:DiveAction,_ image:CGImage)->CGImage? {
        guard action.verb == .click,action.args.count>=2,let x=Double(action.args[0]),let y=Double(action.args[1]) else{return nil}
        let r=CGRect(x:x/1000-0.06,y:y/1000-0.04,width:0.12,height:0.08).intersection(Self.whole)
        let rect=r.applying(CGAffineTransform(scaleX:CGFloat(image.width),y:CGFloat(image.height))).integral
        guard let crop=image.cropping(to:rect),
              let c=CGContext(data:nil,width:64,height:32,bitsPerComponent:8,bytesPerRow:64,
                              space:CGColorSpaceCreateDeviceGray(),bitmapInfo:0) else{return nil}
        c.draw(crop,in:CGRect(x:0,y:0,width:64,height:32))
        return c.makeImage()
    }
    mutating func dispatched(_ action:DiveAction,on state:DiveObservation) {
        stage=nil
        guard action.verb != .move && action.verb != .canvas else{return}
        waits=0
        // Only an actual UI transition after a dispatched action resets the
        // retry budget. A new serial, wait, pointer move or proposal cannot.
        baseline=(state.surface,state.shot.image)
        uncertainInput=action
        if let crop=patch(action,state.shot.image) {
            clicks.append(Click(surface:state.surface,action:action,patch:crop))
            if clicks.count>4 {clicks.removeFirst()}
        }
    }
    mutating func observed(_ state:DiveObservation) {
        let current=state.shot.image
        // A control can legitimately return after its menu opened and closed.
        // Forget a blocked location once its own pixels have visibly changed.
        clicks=clicks.filter { old in
            guard old.surface==state.surface,let now=patch(old.action,current) else{return false}
            return !regionChanged(old.patch,now,Self.whole)
        }
        guard let (surface,old)=baseline else{return}
        guard surface != state.surface || regionChanged(old,current,Self.whole) else{return}
        baseline=nil
        uncertainInput=nil
        attempts=0
        failures.removeAll()
        stage=nil
    }
    func rejection(_ action:DiveAction,on state:DiveObservation)->String? {
        if action.verb == .click {
            let at=state.shot.image
            for old in clicks.reversed() where old.surface==state.surface && old.action.isNearbyClick(action) {
                // Sample identical coordinates on both frames, even for jitter.
                guard let now=patch(old.action,at),regionChanged(old.patch,now,Self.whole) else{
                    return "No change near the previous click. Inspect the result elsewhere and use a different target."
                }
            }
        }
        if let previous=uncertainInput {
            let text:[DiveVerb]=[.type,.paste]
            if text.contains(previous.verb),text.contains(action.verb),action.args==previous.args {
                return "Text may already be present. Check the field before editing."
            }
            if previous.row=="press,enter" && action.row==previous.row {
                return "Return was already pressed. Check the result without submitting again."
            }
        }
        return nil
    }
}
