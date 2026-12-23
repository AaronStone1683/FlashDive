import AppKit

extension Session {
    var diveKey:String {
        switch diveModel {
        case .local:return CodexBridge.readKey()
        case .astra:return astraKey
        case .ark:return activeArk
        }
    }
    var hasDiveKey:Bool {
        diveModel == .local ? FileManager.default.isReadableFile(atPath:CodexBridge.keyFile.path):!diveKey.clean.isEmpty
    }
    func startDive(voice:SpokenCommand?=nil){
        guard !busy,axMode,appVision,!text.clean.isEmpty else{return}
        let goal=text.clean
        diveAnswer=nil;budgetPause=nil
        let detail=detailNextDive && voice==nil
        detailNextDive=false
        let trace=DiveTrace.enabled ? DiveTrace(detailed:detail):nil
        let effort = diveModel == .ark ? ProviderConfig.active.reasoningEffort.rawValue : (diveModel == .astra ? "low":"omit")
        trace?.record("start",["model":diveModel.id,"reasoningEffort":effort,"detailed":detail,"voice":voice != nil,"goalLength":goal.count],text:goal)
        func reject(_ code:String,_ note:String,_ source:String="Settings"){
            trace?.record("preflight",["reason":code]);trace?.finish("blocked")
            recordIssue(note,source:source)
        }
        guard goal.count<=1000 else{reject("length","请缩短指令。","FlashDive");return}
        if !launchOnly,closeRequest==nil,diveKey.clean.isEmpty {
            reject("missing_key",diveModel == .local ? CodexBridge.missing:"请在设置中激活邀请码，或在 Developer 填写 "+diveModel.service+" 密钥。");return
        }
        let handoff=areaSelection != nil && !WindowTransfer.destinations(goal,list:applicationChoices,hasSelection:true).isEmpty
        let pointing=areaSelection?.ink != nil && !InkRequest.mayActOnInk(goal)
        let guidance=simpleHome && window != nil && !handoff && (pointing || InkRequest.intent(goal) == .annotate)
        if !launchOnly || guidance {
            let ax=AXIsProcessTrusted(), post=CGPreflightPostEventAccess(), screen=CGPreflightScreenCaptureAccess()
            trace?.record("permissions",["ax":ax,"post":post,"capture":screen,"guidance":guidance])
            guard (launchOnly && !guidance) || ((guidance || post) && screen) else{
                reject("permissions","请检查辅助功能和屏幕录制权限。");return
            }
        }
        let reference=areaSelection
        if reference != nil && (closeRequest != nil || [.spotlight,.space_left,.space_right].contains(where:{DiveAction.explicitSystemAction($0,goal:goal)})) {
            reject("area_conflict","Clear the selected area before using a system command.","Area");return
        }
        var pinnedGuide:DiveSurface?
        if guidance {
            guard hasDiveKey,let surface=InkRequest.front(),let owner=NSRunningApplication(processIdentifier:surface.pid),
                  !TaskMemory.protectedApp(owner.bundleIdentifier ?? ""),
                  selected==0 || selected==surface.pid,
                  automatic==nil || automatic?.app.id==owner.bundleIdentifier,
                  reference.map({$0.surface==surface && timeNow()-$0.created<120}) ?? true else{
                reject("guide_window","Bring the intended window forward and try again.","Draw");return
            }
            pinnedGuide=surface
        }
        let snapshot=PromptCatalog.snapshot()
        guard snapshot.isComplete else{reject("prompts","Missing prompt resources. Rebuild the app.");return}
        taskPrompts=snapshot
        activeTrace=trace
        areaSelection=nil
        pendingRequest=nil
        conversation.memory.clearActive()
        running=true;alert=false;gen+=1
        let token=gen
        marker?.orderOut(nil);overlay.clear()
        watchOperator(token:token,pointerActions:!guidance)
        operation=Task {
            var outcome="finished"
            defer {
                trace?.finish(gen==token ? outcome:"cancelled")
                if gen==token {
                    activeTrace=nil;budgetPause=nil;taskPrompts=nil
                    if let monitor {NSEvent.removeMonitor(monitor);self.monitor=nil}
                    if voice?.provisional != true {rememberTurn(alert ? "stopped":"finished")}
                    boundTarget=nil;running=false;operation=nil;windowVision=false
                }
            }
            do {
                @MainActor func guide(_ pinnedGuide:DiveSurface)async throws {
                    guard let app=NSRunningApplication(processIdentifier:pinnedGuide.pid) else{throw VisualMiss.changed}
                    boundTarget=app
                    trace?.record("target",["bundle":app.bundleIdentifier ?? "unknown","pid":app.processIdentifier,"guide":true])
                    let runner=try DiveLoop(self,app:app,token:token,readOnly:pinnedGuide)
                    runner.trace=trace
                    runner.reference=reference;runner.voice=voice
                    try await runner.run()
                    try runner.check()
                    if runner.marks==0 && runner.answer==nil {return}
                    if let answer=runner.answer {
                        status("Answer · "+answer);log(Entry(title:note,detail:diveModel.rawValue))
                    } else {status("Screen marked · "+String(runner.marks))}
                    return
                }
                if let pinnedGuide {try await guide(pinnedGuide);return}
                if voice?.provisional != true,let verb=[DiveVerb.spotlight,.space_left,.space_right].first(where:{DiveAction.explicitSystemAction($0,goal:goal)}) {
                    if verb == .spotlight {DiveInput.send(49,.maskCommand)}
                    else{DiveInput.send(verb == .space_left ? 123:124,.maskControl)}
                    status("已派发系统快捷键 · "+verb.rawValue);return
                }
                if voice?.provisional != true,let intent=closeRequest {
                    try await closeEntry(intent,token:token)
                    return
                }
                if voice?.provisional==true,WindowTransfer.requested(goal) {return}
                if let writer=try await transferRunner(goal,token:token,reference:reference,voice:voice) {
                    writer.trace=trace
                    trace?.record("target",["bundle":writer.app.bundleIdentifier ?? "unknown","pid":writer.app.processIdentifier,"transfer":true])
                    try await writer.run()
                    try writer.check()
                    writer.rememberProgress()
                    let message="Transfer verified · "+(writer.app.localizedName ?? "Destination")
                    status(message);log(Entry(title:message,detail:diveModel.rawValue))
                    return
                }
                let app:NSRunningApplication
                let implicit=selected==0 && automatic==nil && followUpApp==nil && EntryIntent.parse(goal)==nil
                if let reference {
                    guard timeNow()-reference.created<120,
                          let selectedApp=NSRunningApplication(processIdentifier:reference.surface.pid),
                          DiveSurface.visible(selectedApp).first==reference.surface else{
                        throw Problem("Selection expired or the window changed. Select again.")
                    }
                    try await activate(selectedApp,visual:true)
                    try Task.checkCancellation()
                    guard gen==token,DiveSurface.visible(selectedApp).first==reference.surface else{throw VisualMiss.changed}
                    boundTarget=selectedApp;app=selectedApp
                }else if let voice,voice.provisional || voice.prior?.action != nil || (implicit && voice.surface != nil) {
                    guard let surface=voice.surface,let focused=NSRunningApplication(processIdentifier:surface.pid),
                          DiveSurface.visible(focused).first?.id==surface.id else{throw VisualMiss.changed}
                    if voice.provisional,let match=automatic,match.app.id != focused.bundleIdentifier {return}
                    try await activate(focused,visual:true)
                    try Task.checkCancellation()
                    guard gen==token,DiveSurface.visible(focused).first?.id==surface.id else{throw VisualMiss.changed}
                    boundTarget=focused;app=focused
                }else{
                    guard let target=try await prepareTarget(goal,token:token,planner:diveModel,screenGuide:guide) else{return}
                    app=target
                }
                trace?.record("target",["bundle":app.bundleIdentifier ?? "unknown","pid":app.processIdentifier])
                let runner=try DiveLoop(self,app:app,token:token)
                trace?.record("window_bound",["window":runner.windows.current.id,"width":runner.windows.current.rect.width,"height":runner.windows.current.rect.height])
                runner.trace=trace
                runner.voice=voice
                runner.reference=reference
                if let prior=voice?.prior,!prior.executedActions.isEmpty {runner.inherit(prior)}
                try await runner.run()
                guard gen==token else{return}
                if voice?.provisional != true {runner.rememberProgress()}
                if let result=diveAnswer {
                    status("Answer ready · \(result.sources.count) sources")
                    log(Entry(title:"Answer ready",detail:diveModel.rawValue))
                    return
                }
                let summary=runner.completedFile.map{"已保存并验证 · "+$0.path} ?? "模型结束 · \(runner.steps) 步 · \(runner.revision) 轮观察"
                if runner.marks>0 {status("Screen marked · "+String(runner.marks))}
                else if let reply=runner.answer {
                    status("Answer · "+reply)
                    log(Entry(title:"Answer · "+reply,detail:diveModel.rawValue))
                }else{
                    status(summary);log(Entry(title:summary,detail:diveModel.rawValue))
                }
            }catch let handoff as DiveReview {
                outcome="review"
                trace?.record("review",text:handoff.localizedDescription)
                guard gen==token else{return}
                if simpleHome {pendingRequest=goal}
                recordIssue(handoff.localizedDescription,source:diveModel.rawValue)
            }catch{
                if Task.isCancelled || gen != token {outcome="cancelled";return}
                outcome="failed"
                trace?.failure(error,frame:0,phase:"task")
                if gen==token {
                    let message=(error as? URLError)?.code == .timedOut ? diveModel.rawValue+" 响应超时，任务已停止。":error.localizedDescription
                    recordIssue(message,source:diveModel.rawValue)
                }
            }
        }
    }
}
