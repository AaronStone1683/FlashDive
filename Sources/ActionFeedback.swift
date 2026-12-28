import AppKit

/// Small, ephemeral luminance maps. Compare the target separately so a banner
/// animation elsewhere cannot be mistaken for evidence that a click succeeded.
struct ActionFeedback {
    enum Effect:String {
        case unknown, unchanged, highlight, elsewhere, changed, window, verified, focused
        var progress:Bool { self == .changed || self == .window || self == .verified }
    }
    static let policy="""
    effect 描述上次动作后的本地视觉变化，不等同任务完成。unchanged 无变化，highlight 仅微小变化，elsewhere 仅目标外变化，均先检查加载、焦点或改用别的入口。changed 目标变化，window 窗口变化，focused 上次点击的编辑区已聚焦，verified 已校验，unknown 不确定。仅依据当前截图核实结果，不重复输入、保存或提交。仅找不到入口、加载失败或暂时无进展时可输出 blocked；涉及风险、权限、用户接管或不确定能否安全操作仍用 confirm。
    """
    let receipt:VisualReceipt
    let before:[UInt8]
    private static let w=96,h=60
    static func sample(_ image:CGImage)->[UInt8] {
        var pixels=[UInt8](repeating:0,count:w*h)
        let ok=pixels.withUnsafeMutableBytes { bytes -> Bool in
            guard let ctx=CGContext(data:bytes.baseAddress,width:w,height:h,bitsPerComponent:8,
                bytesPerRow:w,space:CGColorSpaceCreateDeviceGray(),bitmapInfo:0) else{return false}
            ctx.interpolationQuality = .low
            ctx.draw(image,in:CGRect(x:0,y:0,width:w,height:h))
            return true
        }
        return ok ? pixels:[]
    }
    func evaluate(_ state:DiveObservation)->Effect {
        guard state.surface==receipt.surface else{return .window}
        guard state.shot.stamp>receipt.time else{return .unknown}
        return Self.compare(before,Self.sample(state.shot.image),near:receipt.action.verb == .click || receipt.action.writesAtPoint ? receipt.endpoint:nil)
    }
    func permitsRecovery(_ proposal:DiveAction,in state:DiveObservation,effect:Effect?)->Bool {
        // Even a change away from the pointer may be a successful navigation.
        guard effect == .unchanged,proposal.args.count==2,proposal.isNearbyClick(receipt.action),
              !before.isEmpty,receipt.surface==state.surface,state.shot.stamp>receipt.time else{return false}
        return evaluate(state) == .unchanged
    }
    static func compare(_ prior:[UInt8],_ current:[UInt8],near point:CGPoint?)->Effect {
        guard prior.count==w*h,current.count==prior.count else{return .unknown}
        var total=0,local=0
        for i in current.indices where abs(Int(current[i])-Int(prior[i]))>16 {
            total+=1
            if let p=point,abs(i%w-Int(p.x*CGFloat(w)/1000))<=6,
               abs(i/w-Int(p.y*CGFloat(h)/1000))<=4 {local+=1}
        }
        if total<=1 {return .unchanged}
        if point != nil && local==0 {return .elsewhere}
        if total<18 || (point != nil && total<80 && local<12) {return .highlight}
        return .changed
    }
}

/// Count actions, observations and elapsed time independently. A stage must
/// earn its own extension. Observations of an idle screen never earn credit.
struct TaskBudget {
    private(set) var actions=20,observations=28,seconds=240
    private(set) var extensions=0
    private var recent=[Bool]()
    mutating func record(_ effect:ActionFeedback.Effect) {
        recent=Array((recent+[effect.progress]).suffix(6))
    }
    mutating func extendIfNeeded(steps:Int,round:Int,elapsed:Double)->Bool {
        guard steps>=actions-1 || round>=observations-1 || elapsed>=Double(seconds-18),
              extensions<3,recent.suffix(3).contains(true),recent.filter({$0}).count>=2 else{return false}
        actions+=10;observations+=16;seconds+=90
        extensions+=1;recent.removeAll()
        return true
    }
}

/// Export contains no screenshots, action arguments, transcripts or model text.
struct RoundTrace {
    var frame=0
    var phase="task",action="observe",effect="—"
    var settle=0.0,capture=0.0,ocr=0.0,model=0.0,dispatch=0.0
    // Closed categories only. Never export a goal, a field value or free-form reason.
    var intent="—",outcome="—"
    var first:Double?
    var run=0,elapsedMS=0,requests=0
    var dispatched=false
    var lane="-"
    var line:String {
        let values=[settle,capture,ocr,model,dispatch].map{String(max(0,Int(($0*1000).rounded())))}
        return ([String(frame),phase,action,effect]+values+[first.map{String(Int($0*1000))} ?? "-",intent,outcome,String(run),String(elapsedMS),String(requests),dispatched ? "1":"0",lane]).joined(separator:"\t")
    }
}

@MainActor extension Session {
    func traceVoice(stage:String,ms:Int) {
        var trace=RoundTrace()
        trace.phase="voice";trace.action=stage;trace.model=Double(ms)/1000
        appendTrace(trace)
    }
    func beginTrace() {
        traceOrigin=timeNow()
        appendTrace(RoundTrace(phase:"run",action:"start"))
    }
    func endTrace(_ state:String) {
        guard traceOrigin != nil else{return}
        appendTrace(RoundTrace(phase:"run",action:state))
        traceOrigin=nil
    }
    func appendTrace(_ row:RoundTrace) {
        var trace=row
        if let start=traceOrigin {
            trace.run=gen
            trace.elapsedMS=max(0,Int(1000*(timeNow()-start)))
        }
        traces.append(trace)
        if traces.count>256 {traces.removeFirst(traces.count-256)}
    }
    var traceReport:String {
        (["round\tphase\taction\tprior_effect\tsettle_ms\tcapture_ms\tocr_ms\tmodel_or_voice_ms\tdispatch_ms\tfirst_text_ms\tintent\tdecision\trun\telapsed_ms\tplanner_requests\tdispatched\tlane"]+traces.map(\.line)).joined(separator:"\n")
    }
}

extension RoundTrace {
    static func latestSummary(_ traces:[Self])->String? {
        guard let start=traces.lastIndex(where:{$0.phase=="run" && $0.action=="start"}) else{return nil}
        let rows=traces[start...].filter{$0.run==traces[start].run}
        guard let last=rows.last else{return nil}
        let ms=last.elapsedMS
        let moves=rows.filter(\.dispatched)
        let plans=rows.reduce(0){$0+$1.requests}
        let structured=moves.filter{["ax","dom"].contains($0.lane)}.count
        let reviews=rows.filter{$0.phase=="review"}.count
        var parts=[String(format:"%.2f s",Double(ms)/1000),"\(moves.count) actions","\(plans) calls"]
        if structured>0 {parts.append("\(structured) structural")}
        if reviews>0 {parts.append("\(reviews) reviews")}
        return parts.joined(separator:" · ")
    }
}
