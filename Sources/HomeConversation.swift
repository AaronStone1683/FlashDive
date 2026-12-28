import AppKit

struct HomeConversation {
    var app:NSRunningApplication?
    var surface:DiveSurface?
    var tasks=TaskMemory()
    var restored:(generation:Int,page:BrowserPage)?
    var navigationStarted=false
    // Only the active generation may commit observations on completion.
    struct Progress {
        let generation:Int, process:pid_t
        var facts=[String](), literals=[String]()
        var surface:DiveSurface?
        var page:BrowserPage?
        var steps=0
        var lastVerb:String?
    }
    var pending:Progress?
    var expiry:Task<Void,Never>?
}

extension Session {
    var taskMemoryCount:Int {conversation.tasks.recent().count}
    var hasTaskMemory:Bool {taskMemoryCount>0}
    var followUpApp:NSRunningApplication? {
        guard simpleHome,hasTaskMemory,let app=conversation.app,!app.isTerminated,
              selected==0 || selected==app.processIdentifier else{return nil}
        return app
    }

    func contextFor(_ app:NSRunningApplication,page:DiveSurface?=nil)->[[String:String]] {
        guard simpleHome,!app.isTerminated,
              selected==0 || selected==app.processIdentifier else{return []}
        guard !TaskMemory.sensitive(text) else{return []}
        let request=running ? text.clean:nil
        if browser(app) {
            guard let page,page.pid==app.processIdentifier,!conversation.navigationStarted,
                  let restored=conversation.restored,restored.generation==gen,
                  restored.page==BrowserPage(page,document:restored.page.document),
                  restored.page.document==nil || (dualPlanning && structureContext) else{return []}
            return conversation.tasks.pageContext(appID:app.bundleIdentifier ?? "",current:restored.page,goal:request)
        }
        let window=conversation.surface == nil ? nil:DiveSurface.visible(app).first?.id
        return conversation.tasks.context(appID:app.bundleIdentifier ?? "",process:app.processIdentifier,window:window,goal:request)
    }

    func rememberTurn(_ outcome:String) {
        defer{conversation.pending=nil}
        guard simpleHome else{return}
        guard let app=boundTarget,!app.isTerminated else{
            // A task without a known target breaks the chain, including a
            // system action that may have switched to another desktop.
            conversation.expiry?.cancel()
            conversation=HomeConversation()
            return
        }
        let id=app.bundleIdentifier ?? ""
        let pending=conversation.pending.flatMap{$0.generation==gen && $0.process==app.processIdentifier ? $0:nil}
        let surface=pending?.surface ?? DiveSurface.visible(app).first
        let page=browser(app) ? surface.map{BrowserPage($0,document:pending?.page?.document)}:nil
        let link=conversation.restored.flatMap{$0.generation==gen ? $0.page:nil}
        var tasks=conversation.tasks
        tasks.record(appID:id,process:app.processIdentifier,app:app.localizedName ?? id,
                     goal:text.clean,outcome:outcome,steps:pending?.steps ?? 0,lastVerb:pending?.lastVerb,
                     facts:pending?.facts ?? [],literals:pending?.literals ?? [],navigationOnly:pending==nil && launchOnly,
                     page:page,window:surface?.id,continuedFrom:link)
        conversation.expiry?.cancel()
        conversation=HomeConversation(app:app,surface:surface,tasks:tasks)
        scheduleExpiry()
    }

    // Only the weak session reference and a timestamp survive the sleep.
    private func scheduleExpiry() {
        guard let delay=conversation.tasks.nextExpiry() else{return}
        conversation.expiry=Task { [weak self] in
            do {try await Task.sleep(for:.seconds(delay))} catch {return}
            guard let self,!Task.isCancelled else{return}
            self.conversation.tasks.expire()
            if !self.hasTaskMemory {self.conversation.app=nil}
            self.scheduleExpiry()
        }
    }

    // Resolve destination phrases such as "into Notes" or "整理到备忘录"
    // against the current catalog. Never use a name supplied by a memory item.
    func transferTarget(for goal:String)->AppTarget? {
        guard simpleHome else{return nil}
        let hits=WindowTransfer.destinations(goal,list:applicationChoices)
        return hits.count==1 ? hits.first:nil
    }

    func resetConversation() {
        guard !running else{return}
        conversation.expiry?.cancel()
        conversation=HomeConversation()
        inkPad.reset()
        pendingRequest=nil;saveCheckpoint(nil)
        selected=0
        text=""
        status(Session.prompt)
    }
}

extension DiveLoop {
    private var transfer:TaskMemory.Transfer? {
        if collecting {return nil}
        if let delivery {return delivery}
        // A batch is valid only inside the verified, numbered delivery loop.
        // Never turn it into a set of individually authorized free-form inputs.
        guard TaskMemory.historicalCount(goal)==nil else{return nil}
        guard session.simpleHome,voice?.provisional != true,file==nil,
              session.gen==token,let id=app.bundleIdentifier,
              let item=session.conversation.tasks.transfer(goal:goal,destination:id) else{return nil}
        let target=session.transferTarget(for:goal)
        let here=goal.range(of:#"这里|此处|当前窗口|\bhere\b"#,options:[.regularExpression,.caseInsensitive]) != nil
        guard target?.id==id || (target==nil && here && session.selected==app.processIdentifier) else{return nil}
        return item
    }

    func attachMemory(to info:inout Ark.Object) {
        // A subsequent action might have changed tabs even if titles are identical.
        // Keep the validated origin only for linking the eventual completed turn.
        if pageOnly,session.gen==token,steps>0 {session.conversation.navigationStarted=true}
        guard let item=transfer else{return}
        info["memoryTransfer"]=["source":item.source,"kind":item.kind,"values":item.values] as Ark.Object
    }

    var memoryTypeValues:Set<String> {Set(transfer?.values ?? [])}

    func activityRow(_ action:DiveAction)->String {
        if action.writesAtPoint {return action.verb.rawValue+","+action.args.prefix(2).joined(separator:",")}
        guard [.type,.paste].contains(action.verb),let text=action.args.first,
              !goal.contains(text),delivery != nil || TaskMemory.requestsTransfer(goal) else{return action.row}
        return action.verb.rawValue+" · session excerpt"
    }

    func rememberVisibleFacts(_ state:DiveObservation) async {
        guard session.simpleHome,voice?.provisional != true,let id=app.bundleIdentifier,
              !TaskMemory.protectedApp(id),!TaskMemory.sensitive(goal),
              state.surface.layer==0,!windows.isChild,session.gen==token else{return}
        var pending=HomeConversation.Progress(generation:token,process:app.processIdentifier)
        if session.browser(app) {
            pending.page=await session.memoryPage(state.surface,app:app,token:token)
            guard session.gen==token,!Task.isCancelled else{return}
            session.conversation.pending=pending
        }
        guard TaskMemory.shouldRead(goal) else{return}
        // Read only the already-captured target window once, with no extra
        // model request. A missed observation cannot fail a completed task.
        do {
            try check()
            let words=try await recognize(state.shot.image)
            try check()
            try windows.validate(state)
            let lines=words.lazy.filter{
                $0.box.midX>0.12 && $0.box.midX<0.95 && $0.box.midY>0.10 && $0.box.midY<0.96
            }.prefix(96).map(\.text)
            pending.facts=TaskMemory.excerpts(goal:goal,lines:Array(lines))
            session.conversation.pending=pending
        } catch {return}
    }

    func rememberProgress() {
        guard session.simpleHome,session.gen==token,voice?.provisional != true else{return}
        var pending=session.conversation.pending.flatMap{
            $0.generation==token && $0.process==app.processIdentifier ? $0:nil
        } ?? HomeConversation.Progress(generation:token,process:app.processIdentifier)
        if let page=pending.page,page != BrowserPage(windows.current,document:page.document) {
            pending.page=nil;pending.facts.removeAll()
        }
        pending.surface=windows.current
        pending.steps=steps
        pending.lastVerb=history.last.flatMap{$0.split(separator:",").first.map(String.init)}
        // The app can repeat only verbatim strings the user asked it to type.
        // File paths, OCR matches and model-generated action arguments stay out.
        pending.literals=history.compactMap{line in
            guard let action=try? DiveAction(line,goal:goal),let text=action.inputText,
                  !action.generated,goal.contains(text) else{return nil}
            return text
        }
        session.conversation.pending=pending
    }
}
