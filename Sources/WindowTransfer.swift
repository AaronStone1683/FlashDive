import AppKit

/// Resolve destinations locally. No window text or model reply may supply an app.
enum WindowTransfer {
    static func requested(_ goal:String,hasSelection:Bool=false)->Bool {
        guard TaskMemory.mayCopy(goal),
              goal.range(of:#"[「“『\"]"#,options:.regularExpression)==nil else{return false}
        if hasSelection || TaskMemory.requestsTransfer(goal){return true}
        return goal.range(of:#"标题|正文|摘要|条目|段落|结果|页面|网页|帖子|文章|这[个一条些页]|当前|屏幕|选中|选区|内容|文字|第一条|\b(?:this|these|current|visible|selected|title|headline|heading|paragraph|results?|article|page)\b"#,options:[.regularExpression,.caseInsensitive]) != nil
    }

    static func destinations(_ goal:String,list:[AppTarget],hasSelection:Bool=false)->[AppTarget] {
        guard requested(goal,hasSelection:hasSelection) else{return []}
        let separator=#"(?:到|至|进|入|放在|写在|贴在|存[在进]|添加在|\b(?:into|to|in|onto)\s+)\s*(?:the\s+)?"#
        var rest=goal[...],hits=[AppTarget]()
        while let range=rest.range(of:separator,options:[.regularExpression,.caseInsensitive]) {
            let prefix=String(goal[..<range.lowerBound])
            rest=rest[range.upperBound...]
            let label=String(rest).trimmingCharacters(in:.whitespacesAndNewlines.union(.punctuationCharacters))
            // A match before the copy verb usually names the source.
            guard TaskMemory.hasCopyVerb(prefix+String(goal[range])),
                  let item=AppTarget.match(label,in:list)?.app else{continue}
            if !hits.contains(where:{$0.id==item.id}) {hits.append(item)}
        }
        if hits.isEmpty,(hasSelection || TaskMemory.requestsTransfer(goal) ||
            goal.range(of:#"当前|这[个一条些页]|选中|选区|\b(?:current|this|these|selected)\b"#,options:[.regularExpression,.caseInsensitive]) != nil),
           let leading=AppTarget.match(goal,in:list)?.app {return [leading]}
        return hits
    }

    static func candidates(_ lines:[Word])->[Word] {
        Array(lines.filter { w in
            w.box.midY>0.045 && w.box.midY<0.99 && TaskMemory.copyable(w.text)
        }.prefix(96))
    }
    static func labels(_ words:[Word])->[[Any]] {
        candidates(words).enumerated().map{index,word in
            [index+1,word.text,Int(word.box.midX*1000),Int(word.box.midY*1000)]
        }
    }
    static func normalized(_ text:String)->String {
        text.precomposedStringWithCompatibilityMapping.filter{!$0.isWhitespace}
    }
    static func visible(_ value:String,in words:[Word])->Bool {
        let needle=normalized(value)
        guard !needle.isEmpty else{return false}
        return words.indices.contains { index in
            var combined=""
            for word in words[index...].prefix(4) {
                combined+=normalized(word.text)
                if combined==needle {return true}
                if !needle.hasPrefix(combined) {break}
            }
            return false
        }
    }
    // Once collection succeeds the next model call sees only its own task.
    // Keep the original goal in Session for cancellation and handoff, never as
    // a second navigation request in the destination window.
    static func writeGoal(_ original:String)->String {
        let append=original.range(of:#"追加|末尾|接着写|\bappend\b"#,options:[.regularExpression,.caseInsensitive]) != nil
        let placement=append ? "追加到用户指定的当前编辑区末尾，保留原有文字。" : "写入当前应用的空白笔记或文档。若已有内容则新建，不得修改已有内容。"
        return "只需将 memoryTransfer.values 中的原文按顺序"+placement+"来源已由上一步确认，直接按 paste,@1 等编号输入。"
    }

    static var readPolicy:String {PromptCatalog.snapshot().text("transfer-read")}
    static var writePolicy:String {PromptCatalog.snapshot().text("transfer-write")}
}

@MainActor extension Session {
    /// Scope a live read to a single known window. A stale task never authorizes
    /// scanning unrelated windows or selecting a destination from OCR.
    func transferRunner(_ goal:String,token:Int,reference:AreaReference?,voice:SpokenCommand?) async throws->DiveLoop? {
        guard simpleHome,voice?.provisional != true,WindowTransfer.requested(goal,hasSelection:reference != nil) else{return nil}
        let matches=WindowTransfer.destinations(goal,list:applicationChoices,hasSelection:reference != nil)
        guard matches.count<=1 else{throw Problem("Please name a single destination app.")}
        guard let destination=matches.first else{return nil}
        guard selected==0 || target?.bundleIdentifier==destination.id || target==conversation.app else{
            throw Problem("The selected app conflicts with the transfer. Choose Automatic in Settings.")
        }
        guard !TaskMemory.protectedApp(destination.id) else{throw Problem("This destination does not accept session excerpts.")}
        let explicit=automatic?.app
        let source=explicit?.id==destination.id ? nil:explicit
        let previous=conversation.tasks.recent().last
        let cached=conversation.tasks.transfer(goal:goal,destination:destination.id)
        let item:TaskMemory.Transfer
        if let cached,source==nil,reference==nil,
           cached.kind=="userText" || goal.range(of:#"当前|这个|标题|第.{1,3}条|\b(?:current|this|title|first|second|headline)\b"#,options:[.regularExpression,.caseInsensitive])==nil {
            item=cached
        } else {
            let app:NSRunningApplication
            let expected:DiveSurface?
            if let reference {
                guard timeNow()-reference.created<120,let active=NSRunningApplication(processIdentifier:reference.surface.pid),
                      source==nil || active.bundleIdentifier==source?.id else{throw Problem("Select the source area again.")}
                app=active;expected=reference.surface
            } else if let source {
                guard !TaskMemory.protectedApp(source.id),
                      let active=try await prepareTarget(goal,token:token,planner:diveModel,pinned:source) else{throw Problem("Cannot open source app.")}
                app=active;expected=nil
            } else if let active=conversation.app,let previous,previous.outcome=="finished",
                      !active.isTerminated,previous.process==active.processIdentifier,active.bundleIdentifier != destination.id {
                app=active;expected=conversation.surface
            } else if !TaskMemory.requestsTransfer(goal),
                      let surface=windowList().compactMap(DiveSurface.init).first(where:{
                          $0.pid != getpid() && $0.layer==0 && $0.rect.width>160 && $0.rect.height>100 &&
                          NSRunningApplication(processIdentifier:$0.pid)?.activationPolicy == .regular
                      }),let active=NSRunningApplication(processIdentifier:surface.pid) {
                app=active;expected=surface
            } else {throw Problem("No matching source. Bring the page forward and name the app to copy from.")}
            guard let id=app.bundleIdentifier,id != destination.id,!TaskMemory.protectedApp(id),
                  selected==0 || selected==app.processIdentifier || target?.bundleIdentifier==destination.id,
                  let before=DiveSurface.visible(app).first,expected==nil || expected==before else{
                throw Problem("The source window changed. Select the source again.")
            }
            try await activate(app,visual:true)
            try Task.checkCancellation()
            guard gen==token,running,DiveSurface.visible(app).first==before else{throw VisualMiss.changed}
            boundTarget=app
            let reader=try DiveLoop(self,app:app,token:token)
            reader.reference=reference
            reader.collecting=true
            reader.allowSourceNavigation=source != nil && reference==nil && goal.range(of:#"搜索|打开|进入|点开|查找|访问|\b(?:open|search|visit|find)\b"#,options:[.caseInsensitive,.regularExpression]) != nil
            reader.report("Read · "+(app.localizedName ?? "Source"))
            try await reader.run()
            try reader.check()
            guard !reader.collected.isEmpty else{throw Problem("No matching excerpt. Nothing was written.")}
            item=TaskMemory.Transfer(source:app.localizedName ?? id,kind:"visibleText",values:reader.collected)
        }
        try Task.checkCancellation()
        guard gen==token,running,let target=try await prepareTarget(goal,token:token,planner:diveModel,pinned:destination),
              target.bundleIdentifier==destination.id else{throw Problem("Cannot open the destination.")}
        let writer=try DiveLoop(self,app:target,token:token)
        writer.delivery=item
        writer.report("Write · "+destination.name+" · "+String(item.values.count)+" excerpt(s)")
        return writer
    }
}
