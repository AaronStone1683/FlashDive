import Foundation

/// Text-only, per-task evidence. No screenshots, model findings or authorization
/// are retained here. An executor receipt proves dispatch, not UI success.
struct DiveActionHistory {
    static let capacity=10,followUpCapacity=4
    enum Event {case proposal,rejected,dispatched}
    struct Entry:Equatable {
        let step:Int,frame:Int,window:UInt32,action:String,label:String
        var feedback=""
        var payload:[String:Any] {
            var value:[String:Any]=["step":step,"frame":frame,"window":window,"action":action]
            if !label.isEmpty {value["label"]=label}
            if !feedback.isEmpty {value["observationAfterDispatch"]=feedback}
            return value
        }
        var summary:String {
            "#\(step) f\(frame) w\(window) \(action)"+(label.isEmpty ? "":" [\(label)]")+(feedback.isEmpty ? "":" → \(feedback)")
        }
    }
    let initialGoal:String,appKey:String
    private(set) var initialFrame:Int?,initialWindow:UInt32?
    private(set) var total=0
    private(set) var entries=[Entry]()
    private var pendingStep:Int?

    init(goal:String,appKey:String) {
        initialGoal=Self.clip(goal,1000);self.appKey=appKey
    }
    private static func clip(_ text:String,_ limit:Int)->String {
        text.count>limit ? String(text.prefix(limit-1))+"…":text
    }
    // Pin the first dispatch as a reference point, then retain the latest tail.
    // A rolling suffix alone loses the action that resolved a relative target.
    private static func bounded(_ entries:[Entry],_ count:Int)->[Entry] {
        entries.count>count ? [entries[0]]+Array(entries.suffix(count-1)):entries
    }
    mutating func record(_ event:Event,action:String,frame:Int,window:UInt32,label:String="") {
        guard event == .dispatched else{return}
        let verb=action.split(separator:",",maxSplits:1).first.map(String.init) ?? ""
        guard ["click","drag","move","scroll","type","press","hotkey","paste","launch",
               "spotlight","space_left","space_right","canvas"].contains(verb) else{return}
        total+=1
        let safeAction=["type","paste"].contains(verb) ? verb+",[text omitted]":Self.clip(action,260)
        entries.append(Entry(step:total,frame:frame,window:window,action:safeAction,label:Self.clip(label,64)))
        entries=Self.bounded(entries,Self.capacity)
        pendingStep=total
    }
    mutating func observe(frame:Int,window:UInt32,feedback:String) {
        if initialFrame==nil {initialFrame=frame;initialWindow=window}
        guard let step=pendingStep,let i=entries.firstIndex(where:{$0.step==step}),frame>entries[i].frame else{return}
        entries[i].feedback=Self.clip(feedback,120)
        pendingStep=nil // Later rejection/wait frames must not overwrite this receipt.
    }
    var payload:[String:Any] {
        var value:[String:Any]=["initialGoal":initialGoal,"evidence":"dispatch_only_not_goal_verification",
            "totalDispatched":total,"omitted":total-entries.count,"dispatched":entries.map(\.payload)]
        if let initialFrame {value["initialFrame"]=initialFrame}
        if let initialWindow {value["initialWindow"]=initialWindow}
        return value
    }

    /// Pure Home lifecycle state, scoped to one application instance. Keep three
    /// dialogue turns, but dispatch detail only for the immediately preceding one.
    struct FollowUp {
        private var appKey:String?
        private(set) var turns=[[String:String]]()
        mutating func expireTurns(){turns.removeAll()}
        private var active:(token:Int,history:DiveActionHistory)?
        mutating func clearActive(){active=nil}
        mutating func update(_ history:DiveActionHistory,token:Int) {
            if appKey != history.appKey {turns=[];appKey=history.appKey}
            active=(token,history)
        }
        func context(for app:String)->[[String:String]] {appKey==app ? turns:[]}
        mutating func finish(goal:String,app:String,token:Int,outcome:String) {
            let current=active.flatMap{$0.token==token && $0.history.appKey==app ? $0.history:nil}
            var entry=["goal":DiveActionHistory.clip(current?.initialGoal ?? goal,320),"outcome":outcome,
                       "completionEvidence":"lifecycle_only_not_goal_verification"]
            if let current,!current.entries.isEmpty {
                let kept=DiveActionHistory.bounded(current.entries,DiveActionHistory.followUpCapacity)
                entry["dispatchedContext"]=kept.map(\.summary).joined(separator:"\n")
                entry["totalDispatched"]=String(current.total)
                entry["omittedDispatched"]=String(current.total-kept.count)
            }
            turns=Array(context(for:app).suffix(2)).map { old in
                old.filter{!["dispatchedContext","totalDispatched","omittedDispatched"].contains($0.key)}
            }+[entry]
            appKey=app;active=nil
        }
    }
}

extension DiveActionHistory {
    /// Foundation-only fixtures: no app/window lookup, input, network or defaults.
    static func verify()throws {
        func check(_ ok:Bool,_ name:String)throws {
            if !ok {throw NSError(domain:"DiveActionHistory",code:1,userInfo:[NSLocalizedDescriptionKey:name])}
        }
        let goal="不是这一张，是它左边那张"
        var h=Self(goal:goal,appKey:"app-a:1")
        h.observe(frame:1,window:11,feedback:"初始观察")
        try check(h.entries.isEmpty && h.initialGoal==goal && h.initialFrame==1,"empty initial anchor")
        for event in [Event.proposal,.rejected] {
            h.record(event,action:"click,200,500",frame:1,window:11)
        }
        for row in ["wait,300","screenshot","hangup","confirm,review"] {
            h.record(.dispatched,action:row,frame:1,window:11)
        }
        try check(h.entries.isEmpty && h.total==0,"proposals/rejections/control packets are not dispatches")
        h.record(.dispatched,action:"click,200,500",frame:1,window:11,label:"目标原文")
        h.record(.proposal,action:"click,999,999",frame:2,window:11)
        h.record(.rejected,action:"click,999,999",frame:2,window:11)
        h.observe(frame:1,window:11,feedback:"stale observation")
        try check(h.entries[0].feedback.isEmpty && h.entries[0].action=="click,200,500" && h.entries[0].label=="目标原文",
                  "only the resolved dispatch and its label are retained, not a newer rejected proposal")
        h.observe(frame:2,window:11,feedback:"画面已变化，请核实")
        h.observe(frame:3,window:11,feedback:"未派发新动作")
        try check(h.entries[0].feedback=="画面已变化，请核实" && h.initialFrame==1 && h.initialGoal==goal,
                  "first reference and dispatch feedback survive replans")
        for n in 2...30 {h.record(.dispatched,action:"press,left",frame:n+2,window:11)}
        try check(h.entries.count==10 && h.total==30 && h.entries.map(\.step)==[1]+Array(22...30),"ten entries, pinned first, chronological tail")
        try check(h.payload["omitted"] as? Int==20 && h.payload["evidence"] as? String=="dispatch_only_not_goal_verification",
                  "dispatch is not verified completion")
        var long=Self(goal:String(repeating:"目",count:3000),appKey:"app-a:1")
        for n in 1...20 {
            long.record(.dispatched,action:"type,"+String(repeating:"文",count:2000),frame:n,window:11,label:String(repeating:"字",count:200))
            long.observe(frame:n+1,window:11,feedback:String(repeating:"观",count:300))
        }
        try check(long.initialGoal.count==1000 && long.entries.count==10 && long.entries.allSatisfy{
            $0.action.count<=260 && $0.label.count<=64 && $0.feedback.count<=120},"bounded text as well as entry count")
        try check(long.entries.allSatisfy{$0.action=="type,[text omitted]"},"typed values are not retained by the ledger")
        _=try JSONSerialization.data(withJSONObject:long.payload)
        var home=FollowUp()
        home.update(h,token:1);home.finish(goal:goal,app:"app-a:1",token:1,outcome:"finished")
        let completed=home.context(for:"app-a:1").last!
        try check(completed["outcome"]=="finished" && completed["totalDispatched"]=="30" && completed["omittedDispatched"]=="26" &&
                  completed["dispatchedContext"]?.split(separator:"\n").count==4 && completed["completionEvidence"]=="lifecycle_only_not_goal_verification",
                  "same-app finished context, four dispatches, no completion claim")
        var next=Self(goal:"查看新的目标",appKey:"app-a:1")
        home.clearActive();home.update(next,token:2)
        try check(next.entries.isEmpty && next.initialFrame==nil && home.context(for:"app-a:1")==[completed],
                  "new goal clears live ledger, not dialogue")
        next.record(.dispatched,action:"press,right",frame:1,window:11)
        home.update(next,token:2)
        // submitDraft -> cancel -> rememberTurn happens BEFORE text is replaced.
        home.finish(goal:"查看新的目标",app:"app-a:1",token:2,outcome:"interrupted")
        home.clearActive();home.update(Self(goal:"本轮纠正",appKey:"app-a:1"),token:3)
        let interrupted=home.context(for:"app-a:1")
        try check(interrupted.count==2 && interrupted[0]["goal"]==goal && interrupted[0]["dispatchedContext"]==nil &&
                  interrupted[1]["goal"]=="查看新的目标" && interrupted[1]["outcome"]=="interrupted" &&
                  interrupted[1]["dispatchedContext"]?.contains("press,right")==true,
                  "cancel then replacement preserves dialogue and interrupted dispatch, not an old plan")
        home.finish(goal:"本轮纠正",app:"app-a:1",token:3,outcome:"stopped")
        try check(home.context(for:"app-a:1").last?["dispatchedContext"]==nil,"no stale ledger on zero-action turn")
        for n in 4...10 {home.finish(goal:"turn \(n)",app:"app-a:1",token:n,outcome:"finished")}
        try check(home.context(for:"app-a:1").count==3 && home.context(for:"app-a:1").first?["goal"]=="turn 8","bounded dialogue")
        home.update(h,token:11)
        home.finish(goal:"new token",app:"app-a:1",token:12,outcome:"interrupted")
        try check(home.context(for:"app-a:1").last?["dispatchedContext"]==nil,"stale generation cannot supply dispatch context")
        try check(home.context(for:"app-b:2").isEmpty && home.context(for:"app-a:99").isEmpty,"no cross-app or relaunched-app disclosure")
        home.update(h,token:13)
        home.finish(goal:"other app",app:"app-b:2",token:13,outcome:"interrupted")
        try check(home.context(for:"app-b:2").last?["dispatchedContext"]==nil,"cross-app cancellation cannot inherit active dispatch")
        home.update(h,token:14)
        home.update(Self(goal:"other app",appKey:"app-b:2"),token:15)
        try check(home.context(for:"app-a:1").isEmpty && home.context(for:"app-b:2").isEmpty,"app change clears old dialogue and ledger")
        home.finish(goal:"other app",app:"app-b:2",token:15,outcome:"interrupted")
        try check(home.context(for:"app-b:2").last?["dispatchedContext"]==nil,"other app cannot inherit pending dispatch")
        home=FollowUp()
        try check(home.context(for:"app-b:2").isEmpty,"explicit reset")
        print("ACTION HISTORY PASS · 10-entry ledger / dispatch-only / fixed reference / bounded text / Home completion-interruption / generation and app isolation")
    }
}
