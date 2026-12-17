import AppKit

/// Bounded affordances for opening an empty editor. These are labels seen
/// in the UI, not a parser for the user's speech. No generic "New"/"+" button.
enum VoiceEditor:String,CaseIterable {
    case mail="电子邮件",event="日历日程或会议预约",note="笔记或备忘录",task="任务或提醒事项",document="文档"
    var description:String {rawValue}
    var labels:[String] {
        switch self {
        case .mail:return ["写信","写邮件","撰写邮件","撰写","新邮件","新建邮件","compose","composeemail","newemail","newmail"]
        case .event:return ["新建日程","创建日程","新建事件","预约会议","预定会议","newevent","schedulemeeting","newappointment"]
        case .note:return ["新建笔记","新建备忘录","newnote"]
        case .task:return ["新建任务","新建提醒事项","newtask","newreminder"]
        case .document:return ["新建文档","空白文档","newdocument","blankdocument"]
        }
    }
    static func candidate(_ words:[Word])->(VoiceEditor,Word)? {
        let trim=CharacterSet.symbols.union(CharacterSet(charactersIn:"+＋"))
        let names=words.map{$0.text.folded.trimmingCharacters(in:trim)}
        let hits=words.indices.compactMap { i -> (VoiceEditor,Word)? in
            let b=words[i].box
            guard b.midY<0.55,b.width<0.45,b.height<0.13,
                  let editor=allCases.first(where:{$0.labels.contains(names[i])}) else{return nil}
            if editor == .mail {
                let mailbox=["收件箱","已发送","草稿箱","垃圾邮件","inbox","sent","drafts","spam"]
                let composing=["收件人","主题","发送","subject","recipients","send"]
                guard names.contains(where:{n in mailbox.contains(where:n.hasPrefix)}),
                      !names.contains(where:composing.contains) else{return nil}
            }
            return (editor,words[i])
        }
        return hits.count==1 ? hits.first:nil
    }
}

struct PreparedEditor {
    let app:NSRunningApplication
    let surface:DiveSurface
    let editor:VoiceEditor
    let label:String
    let box:CGRect
    static let policy=DiveAction.rules+"""

    本轮是连续语音的草稿填写阶段。用户还在补充信息。历史首条新建动作已实际执行，禁止再次新建。只需要核对空白编辑器，按当前 goal 已明确给出的字段原文填写，禁止自行补写、猜测、发送、提交、保存或关闭。只能点击明确有值待填的输入框，不要点击空白处或未指定的字段。已给出的值在对应字段可见就立即 hangup 等待下一句。其他字段没有提供值属于正常完成，不要求 confirm。例如只说了收件人，收件人栏出现该地址就 hangup，不需要等待主题或正文，也不要点击地址或按回车。
    """
    func allowsClick(_ action:DiveAction,words:[Word])->Bool {
        guard action.args.count==2,let x=Double(action.args[0]),let y=Double(action.args[1]) else{return false}
        let p=CGPoint(x:x/1000,y:y/1000)
        return !words.contains { word in
            guard word.box.insetBy(dx:-0.017,dy:-0.014).contains(p) else{return false}
            return word.text.range(of:#"发送|提交|保存|删除|发布|确认|预约|send|submit|save|post|delete|publish|confirm|schedule"#,options:[.regularExpression,.caseInsensitive]) != nil
        }
    }
    func repeats(_ action:DiveAction,label proposed:String?,in frame:DiveObservation)->Bool {
        if action.verb == .hotkey {return ["cmd+n","cmd+shift+n"].contains(action.args.first ?? "")}
        guard action.verb == .click else{return false}
        if let proposed {return proposed.folded==label.folded}
        guard frame.surface==surface,action.args.count>=2,let x=Double(action.args[0]),let y=Double(action.args[1]) else{return false}
        return box.insetBy(dx:-0.01,dy:-0.008).contains(CGPoint(x:x/1000,y:y/1000))
    }
}

/// This is independent of the final utterance decision. Growing a compatible
/// prefix keeps the in-flight request alive. Revisions invalidate it.
@MainActor final class VoicePreparation {
    private var task:Task<Void,Never>?
    private var monitor:Any?
    private var current=""
    private var checked=""
    private var attempted=false
    private(set) var result:PreparedEditor?
    private var version=0

    static func compatible(_ prefix:String,_ current:String)->Bool {
        guard !prefix.isEmpty,current.folded.hasPrefix(prefix.folded) else{return false}
        return current.range(of:#"不要|先别|不用|别写|取消|算了|等一下|暂停|不对|改成|改为|不是|停止|别打开|\b(?:stop|wait|cancel|instead|don't|do not)\b"#,options:[.caseInsensitive,.regularExpression])==nil
    }
    func reset(){
        version+=1;task?.cancel();task=nil
        if let monitor {NSEvent.removeMonitor(monitor);self.monitor=nil}
        current="";checked="";attempted=false;result=nil
    }
    private func invalidate(){
        reset()
        attempted=true
    }
    func update(_ text:String,session s:Session,gate:VoiceGate,key:String){
        current=text
        if result != nil && !Self.compatible(checked,text) {
            // A correction cannot move the prepared action to another goal.
            invalidate()
        }
        guard !attempted else{return}
        if !Self.compatible(checked.isEmpty ? text:checked,text){
            reset()
            guard Self.compatible(text,text) else{return}
            current=text
        }
        guard task==nil,text.count>=3,!s.running,s.homeDraft.isEmpty,
              CGPreflightScreenCaptureAccess(),CGPreflightPostEventAccess(),
              let target=Self.front(s),let pinned=DiveSurface.visible(target).first else{return}
        let id=version
        monitor=NSEvent.addGlobalMonitorForEvents(matching:[.keyDown,.leftMouseDown,.rightMouseDown,.otherMouseDown,.scrollWheel,.mouseMoved,.leftMouseDragged]){[weak self] e in
            guard !Driver.isOurs(e.cgEvent),e.type != .mouseMoved || hypot(e.deltaX,e.deltaY)>5 else{return}
            Task { @MainActor [weak s] in
                guard let self,self.version==id else{return}
                if self.result != nil {s?.liveSpeech.stop()}
                else {self.invalidate()}
            }
        }
        task=Task { [weak self] in
            guard let self else{return}
            defer{
                if id==self.version {
                    if self.result==nil,let monitor=self.monitor {NSEvent.removeMonitor(monitor);self.monitor=nil}
                    self.task=nil
                }
            }
            do {
                let feed=Feed()
                defer{feed.stop()}
                try await feed.start(target.processIdentifier,pinned:pinned.id)
                let shot=try await feed.frame(after:0,timeout:1)
                let words=try await recognize(shot.image)
                feed.stop()
                try Task.checkCancellation()
                guard let (editor,word)=VoiceEditor.candidate(words) else{self.attempted=true;return}
                for _ in 0..<5 {
                    try Task.checkCancellation()
                    let prefix=self.current
                    guard prefix != self.checked,prefix.count<=320,!s.running else{return}
                    self.checked=prefix
                    let began=timeNow()
                    let ready=try await gate.ready(prefix,previous:"",key:key,editor:editor)
                    try Task.checkCancellation()
                    guard !s.running,Self.compatible(prefix,self.current) else{return}
                    if !ready {
                        try await Task.sleep(for:.milliseconds(350))
                        continue
                    }
                    if let named=AppTarget.match(self.current,in:s.applicationChoices)?.app,named.id != target.bundleIdentifier {return}
                    guard timeNow()-began<3,Self.front(s)==target,DiveSurface.visible(target).first==pinned,
                          s.homeDraft.isEmpty else{return}
                    try await s.activate(target,visual:true)
                    try Task.checkCancellation()
                    let windows=try DiveWindows(target)
                    defer{windows.stop()}
                    let frame=try await windows.observe()
                    guard frame.surface==pinned,
                          let (kind,fresh)=VoiceEditor.candidate(try await recognize(frame.shot.image)),kind==editor,
                          fresh.text.folded==word.text.folded,word.box.intersects(fresh.box) else{return}
                    try Task.checkCancellation()
                    guard !s.running,Self.compatible(prefix,self.current),s.homeDraft.isEmpty else{return}
                    let box=DesktopEntry.global(fresh.box,display:frame.rect)
                    let p=CGPoint(x:box.midX,y:box.midY)
                    guard p.y>frame.rect.minY+32,frame.rect.insetBy(dx:6,dy:6).contains(p) else{return}
                    s.avoidBar(p)
                    try windows.validate(frame,near:p)
                    self.attempted=true
                    self.result=PreparedEditor(app:target,surface:pinned,editor:editor,label:fresh.text,box:fresh.box)
                    Driver.click(p,to:s.pointer == .virtual ? target.processIdentifier:nil)
                    s.entryStatus("Voice · clicked "+fresh.text,gate.rawValue)
                    return
                }
            }catch is CancellationError {}catch{
                if id==self.version {s.log(Entry(title:"Early action skipped · "+error.localizedDescription,detail:"Voice"))}
            }
        }
    }

    private static func front(_ s:Session)->NSRunningApplication? {
        // Only the frontmost normal window, including the one under Glide.
        guard let top=windowList().compactMap(DiveSurface.init).first(where:{
            $0.pid != getpid() && $0.layer==0 && $0.rect.width>160 && $0.rect.height>100
        }),let app=NSRunningApplication(processIdentifier:top.pid),app.activationPolicy == .regular,
        s.selected==0 || s.selected==top.pid else{return nil}
        if let front=NSWorkspace.shared.frontmostApplication,front.processIdentifier != getpid(),front != app {return nil}
        return app
    }
}
