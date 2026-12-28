import AppKit

func checkLedger()throws {
    let one=DiveSurface(pid:2,id:1,rect:.zero,layer:0)
    let two=DiveSurface(pid:2,id:2,rect:.zero,layer:0)
    let goal="查看记录，然后展开详情，然后提取标题"
    var state=TaskProgress()
    state.start(goal,epoch:1);state.bind(one)
    state.record(try DiveAction("click,100,200",goal:goal),on:one,lane:"ax")
    state.noteTarget("查看记录",goal:goal)
    let first=state
    state.observe(.changed)
    precondition(!first.matches(state) && state.completed.isEmpty)
    let same=state
    state.bind(one)
    precondition(state.matches(same))
    let note=ProgressNotes(goal:goal)
    note.append("+查看记录");note.append("@展开详情")
    state.record(try DiveAction("click,460,760",goal:goal),on:one)
    state.apply(note,at:2)
    let ledger=state.fields["ledger"] as! Ark.Object
    precondition(ledger["unconfirmed"] as? [String]==["展开详情","提取标题"])
    precondition(ledger["targetHint"] as? String=="展开详情")
    let snapshot=state
    state.bind(two)
    precondition(!snapshot.matches(state))
    precondition((state.fields["ledger"] as! Ark.Object)["targetHint"]==nil)
    state.apply(note,at:1)
    precondition(state.completed==["查看记录"])
    let stale=state
    state.start(goal,epoch:2)
    precondition(!stale.matches(state))
    var redacted=TaskProgress()
    redacted.start("输入密码，然后继续",epoch:44)
    redacted.record(try DiveAction("type,private",goal:"private"),on:one)
    let data=try JSONSerialization.data(withJSONObject:redacted.fields)
    let wire=String(decoding:data,as:UTF8.self)
    precondition(!wire.contains("private") && !wire.contains("密码"))
    for command in ["然后看下一条","接着打开文档","Then see the last one"] {
        let queued=PendingFollowUp(command,generation:4,selected:1,now:0)!
        precondition(queued.ready(generation:4,selected:1,now:1,finished:true))
        precondition(!queued.ready(generation:4,selected:1,now:1,finished:false))
        precondition(!queued.ready(generation:4,selected:1,now:121,finished:true))
        precondition(!queued.ready(generation:5,selected:1,now:1,finished:true))
        precondition(!queued.ready(generation:4,selected:2,now:1,finished:true))
    }
    for command in ["然后提交","改为查看下一条","打开新任务","Then delete the document"] {
        precondition(PendingFollowUp(command,generation:4,selected:1,now:0)==nil)
    }
    print("LEDGER PASS · confirmed vs attempted, stale rounds, surface reset, private payload, typed append/revision/stop")
}
