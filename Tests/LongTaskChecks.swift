import AppKit

/// Real AppKit input and screen capture, deterministic model replies, no network.
@MainActor struct Runner {
    static func main() {
        NSApplication.shared.setActivationPolicy(.accessory)
        Task {
            do {
                try await browserPair()
                if CommandLine.arguments.contains("--browser-pair") {exit(0)}
                try SchedulerChecks.diveProtocol()
                try SchedulerChecks.diveWindowPolicy()
                try await escapeRecovery()
                try await pointWrite(.virtual)
                try await pointWrite(.system)
                try await pointWrite(.virtual,compose:true)
                try await pointWrite(.virtual,compose:true,unexpected:true)
                try await draft()
                try await navigationBeforeEditor()
                try await lostFill(refocus:false)
                try await lostFill(refocus:true)
                try await lostFill(refocus:true,ordinary:true)
                try await clickRecovery()
                try await fallback(axFirst:false)
                try await fallback(axFirst:true)
                try await fallback(axFirst:true,success:true)
                try await fallback(axFirst:true,sameTarget:true)
                try await fallback(axFirst:false,twoMisses:true)
                try await duplicateInput(miss:false)
                try await duplicateInput(miss:true)
                try await verify();try await batch();exit(0)
            }
            catch {print("LONG TASK FAIL",error.localizedDescription);exit(1)}
        }
        NSApplication.shared.run()
    }
    static func browserPair()async throws {
        let target=DemoWindow()
        defer{target.close()}
        let app=try await target.open(mode:"--browser-pair")
        let s=Session()
        s.axMode=true;s.appVision=true;s.simpleHome=true;s.running=true
        s.text="查看第二个条目";s.apps=[app];s.pointer = .virtual;s.key="fixture"
        defer{s.cancel()}
        let all=DiveSurface.visible(app)
        guard let board=all.first(where:{$0.titleStamp=="Board fixture".hashValue}),
              all.first?.titleStamp=="Other fixture".hashValue else{throw Problem("Browser pair did not start in reverse order")}
        let page=BrowserPage(board)
        try await s.restoreBrowser(app,page:page,token:s.gen)
        let runner=try DiveLoop(s,app:app,token:s.gen)
        runner.pageOnly=true
        runner.testPlan={ [unowned runner] state in
            guard state.surface.id==page.window,try runner.payload(state).contains("pageScope") else{
                throw Problem("Wrong browser surface")
            }
            return runner.steps==0 ? "click,500,500":"hangup"
        }
        try await runner.run()
        guard try target.received().clean=="1" else{throw Problem("Expected exactly one click in the restored window")}
        print("BROWSER PAIR PASS · raised original same-size window and clicked once")
    }
    static func pointWrite(_ pointer:DivePointer,compose:Bool=false,unexpected:Bool=false)async throws {
        let target=DemoWindow()
        defer{target.close()}
        let app=try await target.open(mode:"--draft-editor")
        let s=Session()
        let body=compose ? "这段观察很细致，也很有启发。":"你好, FlashDive"
        let verb="fill"
        s.axMode=true;s.appVision=true;s.simpleHome=true
        s.text=compose ? "在这里写一条评论":"输入："+body
        s.key="fixture";s.pointer=pointer
        s.apps=[app];s.selected=app.processIdentifier;s.boundTarget=app;s.running=true
        try await s.activate(app,visual:true)
        s.watchOperator(token:s.gen,pointerActions:pointer == .system)
        defer{s.cancel()}
        let runner=try DiveLoop(s,app:app,token:s.gen)
        _=try await runner.windows.observe()
        try await Task.sleep(for:.milliseconds(700))
        let expected=compose ? "DRAFT\n":"FILL\n"
        var i=0
        runner.testPlan={ [unowned runner] state in
            defer{i+=1}
            if i==0 {return verb+",280,407,"+body}
            guard i==1,runner.steps==1,
                  try !runner.payload(state).contains("focusedEditor") else {
                throw Problem("Point write failed before next plan. "+s.traceReport)
            }
            return unexpected ? "press,enter":"hangup"
        }
        do {
            try await runner.run()
            if unexpected {throw Problem("Draft review allowed another action.")}
        } catch is DiveReview where unexpected {}
        try await Task.sleep(for:.milliseconds(200))
        // Reading the event pipe terminates the fixture. Capture the
        // session before the process-exit notification can cancel it.
        runner.rememberProgress()
        guard s.conversation.pending?.literals==(compose ? []:[body]) else{throw Problem("Point-write memory mismatch")}
        let result=try target.received()
        guard runner.steps==1,i==2,result==expected,!s.traceReport.contains(body) else{throw Problem("Point write failed \(verb) \(pointer), got [\(result)] "+s.traceReport)}
        print("POINT WRITE PASS",verb,pointer,"generated",compose,"blocked extra action",unexpected)
    }
    static func draft()async throws {
        let target=DemoWindow()
        defer{target.close()}
        let app=try await target.open(mode:"--draft-editor")
        let s=Session()
        s.axMode=true;s.appVision=true;s.simpleHome=true
        s.text="在这里写一条评论";s.key="fixture";s.pointer = .virtual
        s.apps=[app];s.selected=app.processIdentifier;s.boundTarget=app;s.running=true
        try await s.activate(app,visual:true)
        s.watchOperator(token:s.gen,pointerActions:false)
        defer{s.cancel()}
        let runner=try DiveLoop(s,app:app,token:s.gen)
        try await Task.sleep(for:.milliseconds(600))
        var i=0
        let body="这段观察很细致，也很有启发。"
        runner.testPlan={ [unowned runner] frame in
            defer{i+=1}
            if i==0 {return "click,280,407"}
            let input=try runner.payload(frame)
            guard input.contains("focusedEditor"),input.contains("\"draftAllowed\":true") else{
                throw Problem("Missing editor evidence on frame \(i). "+s.traceReport)
            }
            if i==1 {return "click,470,406"}
            guard i==2 else{throw Problem("Unexpected extra action")}
            return "draft,"+body
        }
        try await runner.run()
        try await Task.sleep(for:.milliseconds(350))
        let received=try target.received()
        guard received=="DRAFT\n",runner.steps==2,i==3,
              s.traces.contains(where:{$0.phase=="focus-repeat" && $0.dispatch==0 && $0.effect=="focused"}),
              s.traces.last?.phase=="draft",!s.traceReport.contains(body) else{
            throw Problem("Could not verify exact draft. "+s.traceReport)
        }
        print("DRAFT PASS · one focus click, different coordinate in same editor suppressed, exact Unicode draft, no Return")
    }
    static func navigationBeforeEditor()async throws {
        let target=DemoWindow()
        defer{target.close()}
        let app=try await target.open(mode:"--draft-editor")
        let s=Session()
        s.axMode=true;s.appVision=true;s.simpleHome=true
        s.text="Draft a reply";s.key="fixture";s.pointer = .virtual
        s.apps=[app];s.selected=app.processIdentifier;s.boundTarget=app;s.running=true
        try await s.activate(app,visual:true)
        s.watchOperator(token:s.gen,pointerActions:false)
        defer{s.cancel()}
        let runner=try DiveLoop(s,app:app,token:s.gen)
        _=try await runner.windows.observe()
        try await Task.sleep(for:.milliseconds(700))
        let plan=["click,300,780","click,400,780","click,500,780","fill,280,407,这段观察很细致，也很有启发。","hangup"]
        var i=0
        runner.testPlan={_ in
            guard i<plan.count else{throw Problem("Extra navigation")}
            defer{i+=1}
            return plan[i]
        }
        try await runner.run()
        let result=try target.received()
        guard runner.steps==4,result=="DRAFT\n" else{throw Problem(s.traceReport)}
        print("NAVIGATION PASS · three unrelated clicks, then one draft")
    }
    static func lostFill(refocus:Bool,ordinary:Bool=false)async throws {
        let target=DemoWindow()
        defer{target.close()}
        let app=try await target.open(mode:refocus ? "--input-miss":"--input-empty")
        let s=Session()
        s.axMode=true;s.appVision=true;s.simpleHome=true
        s.text="Input Atlas";s.key="fixture";s.pointer = .virtual
        s.apps=[app];s.selected=app.processIdentifier;s.boundTarget=app;s.running=true
        try await s.activate(app,visual:true)
        s.watchOperator(token:s.gen,pointerActions:false)
        defer{s.cancel()}
        let runner=try DiveLoop(s,app:app,token:s.gen)
        try await Task.sleep(for:.milliseconds(600))
        let plan=ordinary ? ["fill,280,407,Atlas","click,320,407","type,Atlas","confirm,Verify"] : ["fill,280,407,Atlas"]+(refocus ? ["click,320,407,focus"]:[])+["type,Atlas","type,Atlas","hangup"]
        var i=0
        runner.testPlan={_ in
            guard i<plan.count else{throw Problem("Unexpected fill loop")}
            defer{i+=1}
            return plan[i]
        }
        do {try await runner.run()}
        catch is DiveReview where ordinary {
            let result=try target.received()
            guard runner.steps==2,result=="WRITE\n",s.traces.contains(where:{$0.phase=="write-withheld"}) else{throw Problem(s.traceReport)}
            print("WRITE PASS · ordinary click never authorizes another write")
            return
        }
        let result=try target.received()
        guard runner.steps==(refocus ? 3:2),result=="WRITE\nWRITE\n",
              s.traces.filter({$0.phase=="write-retry"}).count==1,
              s.traces.contains(where:{$0.phase=="write-withheld" && $0.dispatch==0}),
              !s.traceReport.contains("Atlas") else{throw Problem(result+s.traceReport)}
        print("WRITE PASS · dropped first write, refocus",refocus,"one retry, duplicate refused")
    }
    static func clickRecovery()async throws {
        let target=DemoWindow()
        defer{target.close()}
        let app=try await target.open(mode:"--excerpt-source")
        let s=Session()
        s.axMode=true;s.appVision=true;s.simpleHome=true
        s.text="Open Alpha";s.key="fixture";s.jevKey="fixture";s.jevGrounding=true;s.pointer = .virtual
        s.apps=[app];s.selected=app.processIdentifier;s.boundTarget=app;s.running=true
        try await s.activate(app,visual:true)
        s.watchOperator(token:s.gen,pointerActions:false)
        defer{s.cancel()}
        let runner=try DiveLoop(s,app:app,token:s.gen)
        // Let the fixture finish its initial AppKit draw before using a
        // deterministic zero-latency planner on a deliberately static window.
        // Start the stream before the first measured frame so the recording indicator can settle.
        _=try await runner.windows.observe()
        try await Task.sleep(for:.milliseconds(700))
        var i=0,calls=0
        runner.testPlan={_ in
            guard calls==(i<2 ? 0:1) else{throw Problem("Unexpected recovery timing. "+s.traceReport)}
            defer{i+=1}
            switch i {
            case 0:return "click,@Missing"
            case 1:return "click,160,245"
            case 2,3:return "hangup"
            default:throw Problem("Unexpected replan.")
            }
        }
        runner.testGround={ [unowned runner] query in
            calls+=1
            guard i==2,runner.steps==1,query.label.isEmpty,query.previous?.count==2,query.cause == .unchanged else{
                throw Problem("Unexpected recovery context.")
            }
            throw JevGrounding.Failure.none
        }
        do {try await runner.run()} catch {
            print("Click recovery fixture",s.note,s.traceReport)
            throw error
        }
        guard i==4,runner.steps==1,calls==1,
              s.traces.contains(where:{$0.phase=="label-miss" && $0.dispatch==0 && $0.ocr==0}),
              s.traces.filter({$0.phase=="grounding" && $0.action=="none"}).count==1 else{
            throw Problem("Click recovery mismatch. "+s.traceReport)
        }
        print("CLICK PASS · no preflight on OCR miss or first click, direct recovery before another planning request")
    }
    static func fallback(axFirst:Bool,success:Bool=false,sameTarget:Bool=false,twoMisses:Bool=false)async throws {
        let target=DemoWindow()
        defer{target.close()}
        let app=try await target.open(mode:"--dual-input")
        let s=Session()
        s.axMode=true;s.appVision=true;s.simpleHome=true;s.structureContext=true
        s.text="查看内容";s.key="fixture";s.dualPlanning=true;s.pointer = .virtual
        s.apps=[app];s.selected=app.processIdentifier;s.boundTarget=app;s.running=true
        try await s.activate(app,visual:true)
        s.watchOperator(token:s.gen,pointerActions:false)
        defer{s.cancel()}
        let runner=try DiveLoop(s,app:app,token:s.gen)
        // Start the stream before the first measured frame so the recording indicator can settle.
        _=try await runner.windows.observe()
        try await Task.sleep(for:.milliseconds(700))
        let surface=runner.windows.current
        let items=await Task.detached{DualControls.scan(surface,context:true)}.value
        guard let targetItem=items.first(where:{$0.label=="预览"}),targetItem.canLead(s.text),
              await Task.detached(operation:{DualControls.hit(targetItem,on:surface)}).value else{throw Problem("Missing AX control")}
        guard let inert=items.first(where:{$0.label=="说明"}) else{throw Problem("Missing inert control")}
        let query=DualQuery(goal:s.text,app:"Test",recent:[],items:items)
        let pick=items.firstIndex(of:(axFirst && !success) || twoMisses ? inert:targetItem)!+1
        let visual=twoMisses ? try DiveAction("click,500,785",goal:""):(axFirst && !success && !sameTarget ? targetItem:inert).click!
        var recoveries=0
        s.jevKey="fixture";s.jevGrounding=true
        runner.testGround={ [unowned runner] _ in
            recoveries+=1
            guard (sameTarget || twoMisses),recoveries==1,runner.steps==(twoMisses ? 2:1) else{
                throw Problem("Premature or repeated Jev fallback")
            }
            return targetItem.click!
        }
        var first=true
        runner.testRound={_ in
            guard first else{return nil}
            first=false
            let dual=DualRound(),pair=DualRound.Events.makeStream()
            dual.fixtureControls(items)
            dual.start(pair.stream){ side in
                if !axFirst {try await Task.sleep(for:.milliseconds(65))}
                try await side.receive("pick,"+String(pick),query:query,on:surface,avoid:nil,validate:{})
            }
            Task {
                if axFirst {try await Task.sleep(for:.milliseconds(140))}
                pair.continuation.yield(.line(visual))
                pair.continuation.finish()
            }
            return dual
        }
        var end=0
        runner.testPlan={_ in end+=1;guard end<=2 else{throw Problem("Unexpected replan")};return "hangup"}
        try await runner.run()
        let phases=s.traces.filter{$0.action=="click" && $0.dispatch>0 && $0.ocr==0}.map(\.phase)
        var expected=success || sameTarget ? ["ax"]:(axFirst ? ["ax","vision-fallback"]:["vision","ax-fallback"])
        if sameTarget || twoMisses {expected.append("jev-fallback")}
        let actual=try target.received()
        guard recoveries==((sameTarget || twoMisses) ? 1:0),runner.steps==expected.count,actual==(success ? "":"INERT\n")+"PREVIEW \n",phases==expected else{
            throw Problem("Missed alternate. "+actual+" / "+s.traceReport)
        }
        print("ALTERNATE PASS ·",phases,"· native button receipts, no OCR")
    }
    static func escapeRecovery()async throws {
        let target=DemoWindow()
        defer{target.close()}
        let app=try await target.open(mode:"--draft-editor")
        let s=Session()
        s.axMode=true;s.appVision=true;s.simpleHome=true
        s.text="输入 你好, FlashDive";s.key="fixture"
        s.apps=[app];s.selected=app.processIdentifier;s.boundTarget=app;s.running=true
        try await s.activate(app,visual:true)
        defer{s.cancel()}
        let runner=try DiveLoop(s,app:app,token:s.gen)
        try await Task.sleep(for:.milliseconds(550))
        let plan=["press,esc","press,esc","fill,280,407,你好, FlashDive","hangup"]
        var i=0
        runner.testPlan={ [unowned runner] frame in
            guard i<plan.count else{throw Problem("Unexpected extra plan after Esc.")}
            if i==2 {
                guard runner.steps==1,try runner.payload(frame).contains("上一次 Esc") else{
                    throw Problem("Unchanged Escape repeated. "+s.traceReport)
                }
            }
            defer{i+=1}
            return plan[i]
        }
        try await runner.run()
        let result=try target.received()
        guard runner.steps==2,result=="FILL\n",s.traces.contains(where:{$0.phase=="escape-review" && $0.dispatch==0}) else{
            throw Problem("Escape replan failed. "+s.traceReport)
        }
        print("ESCAPE PASS · no second Esc, resumed with one write")
    }
    static func duplicateInput(miss:Bool)async throws {
        let target=DemoWindow()
        defer{target.close()}
        let app=try await target.open(mode:miss ? "--input-miss":"--input-reflow")
        let s=Session()
        s.axMode=true;s.appVision=true;s.simpleHome=true
        s.text="Enter Atlas";s.key="fixture"
        s.apps=[app];s.selected=app.processIdentifier;s.boundTarget=app;s.running=true
        try await s.activate(app,visual:true)
        s.watchOperator(token:s.gen)
        defer{s.cancel()}
        let runner=try DiveLoop(s,app:app,token:s.gen)
        let plan=["click,280,407","type,Atlas","wait,120",miss ? "paste,Atlas":"type,Atlas"] +
            (miss ? ["click,280,407","paste,Atlas"]:[]) + ["press,enter","hangup"]
        var i=0
        runner.testPlan={ [unowned runner] frame in
            guard i<plan.count else{throw Problem("Too many replans.")}
            if i==4 || (miss && i==5) {
                let payload=try runner.payload(frame)
                let hint:InputRecovery.Evidence = !miss ? .visible : (i==4 ? .unconfirmed:.refocused)
                guard payload.contains(hint.hint) else{throw Problem("Missing input evidence at step "+String(i))}
            }
            defer{i+=1}
            return plan[i]
        }
        try await runner.run()
        let result=try target.received()
        guard i==plan.count,runner.steps==(miss ? 5:3),
              s.traces.filter({$0.phase=="input-review" && $0.dispatch==0}).count==1,
              miss || s.traces.contains(where:{$0.effect=="window"}),
              result==(miss ? "WRITE\nWRITE\nRETURN Atlas\n":"WRITE\nRETURN Atlas\n") else{
            throw Problem("Input replay mismatch: "+result+" / "+s.traceReport)
        }
        print("INPUT PASS ·",miss ? "discarded write, refocus and one retry":"window moved, no duplicate", "· RETURN Atlas")
    }
    static func batch()async throws {
        let source=DemoWindow(),destination=DemoWindow()
        defer{source.close();destination.close()}
        let app=try await source.open(mode:"--excerpt-source")
        let s=Session()
        s.axMode=true;s.appVision=true;s.simpleHome=true
        s.text="Copy four titles";s.key="fixture"
        s.apps=[app];s.selected=app.processIdentifier;s.boundTarget=app;s.running=true
        try await s.activate(app,visual:true)
        s.watchOperator(token:s.gen)
        defer{s.cancel()}
        let reader=try DiveLoop(s,app:app,token:s.gen)
        reader.collecting=true;reader.collectionCount=4
        var batch=0
        reader.testPlan={_ in
            defer{batch+=1}
            return batch==0 ? "collect,1,2,3":"collect,4"
        }
        try await reader.run()
        guard reader.collected==["Alpha","Bravo","Charlie","Delta"] else{throw Problem("Source OCR mismatch.")}
        let next=try await destination.open(mode:"--vision-direct")
        guard next.processIdentifier != app.processIdentifier else{throw Problem("Same process.")}
        s.apps=[next];s.boundTarget=next;s.selected=next.processIdentifier
        try await s.activate(next,visual:true)
        let writer=try DiveLoop(s,app:next,token:s.gen)
        writer.delivery=TaskMemory.Transfer(source:"Test",kind:"visibleText",values:reader.collected)
        // As with the other zero-latency fixtures, start capture before the
        // initial model response so that the launch animation can settle.
        _=try await writer.windows.observe()
        try await Task.sleep(for:.milliseconds(700))
        var index=0
        writer.testPlan={_ in
            defer{index+=1}
            return index==0 ? "click,280,407":"paste,@"+String(index)
        }
        try await writer.run()
        guard index==5,s.traces.filter({$0.effect=="verified"}).count==4 else{throw Problem("Missing verification.")}
        print("TRANSFER PASS · two native processes / two OCR batches / four verified writes")
    }
    static func verify()async throws {
        let target=DemoWindow()
        defer{target.close()}
        let app=try await target.open(mode:"--pages")
        let s=Session()
        s.axMode=true;s.appVision=true;s.simpleHome=true
        s.text="Advance through the pages";s.key="fixture";s.jevKey="fixture";s.jevGrounding=true
        s.apps=[app];s.selected=app.processIdentifier;s.boundTarget=app;s.running=true
        try await s.activate(app,visual:true)
        s.watchOperator(token:s.gen)
        defer{s.cancel()}
        let runner=try DiveLoop(s,app:app,token:s.gen)
        var n=0,recoveries=0
        runner.testGround={_ in recoveries+=1;throw JevGrounding.Failure.none}
        runner.testPlan={ [unowned runner] frame in
            let obj=try JSONSerialization.jsonObject(with:Data(runner.payload(frame).utf8)) as? Ark.Object
            guard let context=obj?["taskProgress"] as? Ark.Object,
                  context["version"] as? Int == n else{throw Problem("Missing dispatch version")}
            if n>=2 {
                guard context["completed"] as? [String]==["Advance"],
                      context["pending"] as? String=="through the pages" else{throw Problem("Stage lost")}
            }
            defer {n+=1}
            if n==0 {return "click,500,500\n@Advance"}
            if n==1 {return "click,500,500\n+Advance\n@through the pages"}
            return n<24 ? "click,500,500":"hangup"
        }
        try await runner.run()
        guard runner.taskProgress.completed==["Advance","through the pages"],runner.steps==24,recoveries==0,s.traces.filter({$0.effect=="changed"}).count>=20,
              s.rows.contains(where:{$0.title.contains("budget extended")}),
              try target.received().split(separator:"\n").map(String.init)==(1...24).map(String.init)
        else{throw Problem("Incomplete progress, budget extension or ordered receipt sequence.")}
        print("LONG TASK PASS · 24 real clicks / 24 ordered receipts / budget extended / fresh frames")
    }
}
