import AppKit

struct HomeConversation {
    var app:NSRunningApplication?
    var tasks=TaskMemory()
    // Only the active generation may commit observations on completion.
    struct Progress {
        let generation:Int, process:pid_t
        var facts=[String](), literals=[String]()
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

    func contextFor(_ app:NSRunningApplication)->[[String:String]] {
        guard simpleHome,!app.isTerminated,
              selected==0 || selected==app.processIdentifier else{return []}
        // Returning to a previously used app only recalls that app's own turns.
        return conversation.tasks.context(appID:app.bundleIdentifier ?? "",process:app.processIdentifier)
    }

    func rememberTurn(_ outcome:String) {
        defer{conversation.pending=nil}
        guard simpleHome,let app=boundTarget,!app.isTerminated else{return}
        let id=app.bundleIdentifier ?? ""
        let pending=conversation.pending.flatMap{$0.generation==gen && $0.process==app.processIdentifier ? $0:nil}
        var tasks=conversation.tasks
        tasks.record(appID:id,process:app.processIdentifier,app:app.localizedName ?? id,
                     goal:text.clean,outcome:outcome,steps:pending?.steps ?? 0,lastVerb:pending?.lastVerb,
                     facts:pending?.facts ?? [],literals:pending?.literals ?? [],navigationOnly:pending==nil && launchOnly)
        conversation.expiry?.cancel()
        conversation=HomeConversation(app:app,tasks:tasks)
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
        guard simpleHome,TaskMemory.requestsTransfer(goal) else{return nil}
        let list=applicationChoices
        var found=[AppTarget]()
        if let initial=AppTarget.match(goal,in:list) {found.append(initial.app)}
        let separator=#"(?:到|至|在|进|入|\b(?:into|to|in)\s+)\s*(?:the\s+)?"#
        var rest=goal
        while let range=rest.range(of:separator,options:[.regularExpression,.caseInsensitive]) {
            rest=String(rest[range.upperBound...])
            let label=rest.trimmingCharacters(in:.whitespacesAndNewlines.union(.punctuationCharacters))
            if let match=AppTarget.match(label,in:list) {found.append(match.app)}
        }
        guard let first=found.first,found.allSatisfy({$0.id==first.id}) else{return nil}
        return first
    }

    func resetConversation() {
        guard !running else{return}
        conversation.expiry?.cancel()
        conversation=HomeConversation()
        pendingRequest=nil
        selected=0
        text=""
        status(Session.prompt)
    }
}

extension DiveLoop {
    private var transfer:TaskMemory.Transfer? {
        guard session.simpleHome,voice?.provisional != true,file==nil,
              session.gen==token,let id=app.bundleIdentifier,
              let item=session.conversation.tasks.transfer(goal:goal,destination:id) else{return nil}
        let target=session.transferTarget(for:goal)
        let here=goal.range(of:#"这里|此处|当前窗口|\bhere\b"#,options:[.regularExpression,.caseInsensitive]) != nil
        guard target?.id==id || (target==nil && here && session.selected==app.processIdentifier) else{return nil}
        return item
    }

    func attachMemory(to info:inout Ark.Object) {
        guard let item=transfer else{return}
        info["memoryTransfer"]=["source":item.source,"kind":item.kind,"values":item.values] as Ark.Object
    }

    var memoryTypeValues:Set<String> {Set(transfer?.values ?? [])}

    func activityRow(_ action:DiveAction)->String {
        guard [.type,.paste].contains(action.verb),let text=action.args.first,
              !goal.contains(text),TaskMemory.requestsTransfer(goal) else{return action.row}
        return action.verb.rawValue+" · session excerpt"
    }

    func rememberVisibleFacts(_ state:DiveObservation) async {
        guard session.simpleHome,voice?.provisional != true,let id=app.bundleIdentifier,
              !TaskMemory.protectedApp(id),TaskMemory.shouldRead(goal),
              state.surface.layer==0,!windows.isChild,session.gen==token else{return}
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
            var pending=HomeConversation.Progress(generation:token,process:app.processIdentifier)
            pending.facts=TaskMemory.excerpts(goal:goal,lines:Array(lines))
            session.conversation.pending=pending
        } catch {return}
    }

    func rememberProgress() {
        guard session.simpleHome,session.gen==token,voice?.provisional != true else{return}
        var pending=session.conversation.pending.flatMap{
            $0.generation==token && $0.process==app.processIdentifier ? $0:nil
        } ?? HomeConversation.Progress(generation:token,process:app.processIdentifier)
        pending.steps=steps
        pending.lastVerb=history.last.flatMap{$0.split(separator:",").first.map(String.init)}
        // The app can repeat only verbatim strings the user asked it to type.
        // File paths, OCR matches and model-generated action arguments stay out.
        pending.literals=history.compactMap{line in
            let args=line.split(separator:",",maxSplits:1)
            guard args.count==2,args[0]=="type" || args[0]=="paste",goal.contains(args[1]) else{return nil}
            return String(args[1])
        }
        session.conversation.pending=pending
    }
}
