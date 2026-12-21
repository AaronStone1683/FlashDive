import AppKit

/// Only local bundles may be opened. The model never supplies a path or a URL.
struct AppTarget {
    let url:URL
    let id:String
    let name:String
    let aliases:Set<String>
    let shortNames:Set<String>
    static let known=[
        "com.tencent.weworkmac":["企微","企业微信","WeCom","WeWork"],
        "com.tencent.xinwechat":["微信","WeChat"],
        "com.google.chrome":["Chrome","谷歌浏览器","Chrome浏览器"],
        "com.apple.safari":["Safari","Safari浏览器"],
        "com.apple.finder":["访达","Finder"],
        "com.apple.systempreferences":["系统设置","系统偏好设置"],
        "com.apple.calculator":["计算器"],"com.apple.textedit":["文本编辑"],
        "com.apple.music":["音乐"],"com.apple.reminders":["提醒事项"],
        "com.apple.notes":["备忘录"],"com.apple.ical":["日历"],
        "com.microsoft.vscode":["VS Code","VSCode"],
        "com.microsoft.edgemac":["Edge","微软浏览器"]
    ]
    static func key(_ s:String)->String {
        s.lowercased().filter{!$0.isWhitespace}
    }
    init(url:URL,id:String,name:String,extra:[String]=[]) {
        self.url=url;self.id=id;self.name=name
        let names=[name,url.deletingPathExtension().lastPathComponent]+extra+(Self.known[id.lowercased()] ?? [])
        aliases=Set(names.map(Self.key).filter{!$0.isEmpty})
        // Only a complete leading word, never an arbitrary character prefix.
        shortNames=Set(names.compactMap { label in
            let words=label.lowercased().split{!$0.isLetter && !$0.isNumber}
            guard words.count>1,let first=words.first,first.count>=3,first.first?.isLetter==true else{return nil}
            return String(first)
        }).subtracting(aliases)
    }
    static func installed()->[Self] {
        let workspace=NSWorkspace.shared
        let browser=workspace.urlForApplication(toOpen:URL(string:"https://example.org")!)
        var roots=["/Applications","/System/Applications","/System/Applications/Utilities","/Applications/Utilities"].map{URL(fileURLWithPath:$0)}
        roots.append(FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications"))
        // Launch Services also finds Finder, hidden Safari links and relocated apps.
        let registered=known.keys.compactMap{workspace.urlForApplication(withBundleIdentifier:$0)}
        let standard=roots.flatMap{(try? FileManager.default.contentsOfDirectory(at:$0,includingPropertiesForKeys:nil,options:.skipsHiddenFiles)) ?? []}
        let files=standard+registered+[browser].compactMap{$0}
        let fm=FileManager.default
        var list=[Self](),seen=Set<URL>()
        for url in files where url.pathExtension.lowercased()=="app" {
            let path=url.resolvingSymlinksInPath()
            guard seen.insert(path).inserted,let bundle=Bundle(url:url),let id=bundle.bundleIdentifier,
                  !id.hasPrefix("dev.glide.macos"),bundle.executableURL != nil,
                  bundle.infoDictionary?["LSBackgroundOnly"] as? Bool != true else{continue}
            let names=["CFBundleDisplayName","CFBundleName"].compactMap{bundle.object(forInfoDictionaryKey:$0) as? String}
            let title=fm.displayName(atPath:url.path).replacingOccurrences(of:#"\.app$"#,with:"",options:.regularExpression)
            let generic=browser?.resolvingSymlinksInPath()==path ? ["浏览器","browser"]:[]
            list.append(Self(url:url,id:id,name:title,extra:names+generic))
        }
        return list
    }
    struct Match {
        let app:AppTarget
        let openOnly:Bool
    }
    static func named(_ name:String,in list:[Self])->[Self] {
        let value=key(name)
        let exact=list.filter{$0.aliases.contains(value)}
        return exact.isEmpty ? list.filter{$0.shortNames.contains(value)}:exact
    }
    /// Match the longest complete name, never a mention inside a search or typed string.
    static func match(_ text:String,in list:[Self]) -> Match? {
        let command=text.clean.lowercased().replacingOccurrences(of:#"^(?:请帮我|帮我|麻烦你|请|我想要?|please\s+)?\s*(?:先\s*)?(?:切换到|打开一下|打开应用|打开|进入|启动|使用|在|用|去|open\s+|launch\s+|in\s+|use\s+)?"#,with:"",options:.regularExpression).clean
        let explicit=text.clean.range(of:#"^(?:请帮我|帮我|麻烦你|请|我想要?)?\s*(?:先\s*)?(?:在|用|使用|打开|进入|切换到|去)"#,options:.regularExpression) != nil
        let compact=key(command)
        var best=0,results=[Match]()
        let allowShort=explicit || text.clean.range(of:#"^(?:(?:please\s+)?(?:open|launch|use|in)\s+|启动)"#,options:[.regularExpression,.caseInsensitive]) != nil
        let reserved=Set(list.flatMap(\.aliases))
        for item in list {
            let names=allowShort ? item.aliases.union(item.shortNames.subtracting(reserved)):item.aliases
            for alias in names where alias.count>=best && compact.hasPrefix(alias) {
                var end=command.startIndex,count=0
                while count<alias.count && end<command.endIndex {
                    if !command[end].isWhitespace {count+=1}
                    end=command.index(after:end)
                }
                let tail=String(command[end...])
                if item.shortNames.contains(alias),let first=tail.clean.first,first.isASCII,first.isLetter || first.isNumber {continue}
                guard tail.isEmpty || (explicit && tail.first?.isLetter==true && tail.first?.isASCII==false) || tail.range(of:#"^(?:在|的|里|中|内|上|，|,|。|！|!|、|：|:|\s|并|然后|帮我|搜索|查找|打开|点击|查看|切换|输入|点开|设置|发给|发送|联系|消息|发消息|给|找到|搜一下|搜一搜|访问|播放|新建)"#,options:.regularExpression) != nil else{continue}
                if alias.count>best {best=alias.count;results=[]}
                results.append(Match(app:item,openOnly:tail.trimmingCharacters(in:CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn:"。！!，,"))).isEmpty))
            }
        }
        return results.count==1 ? results[0]:nil
    }
    static func extracted(_ raw:String,goal:String,list:[Self])->Self? {
        let name=raw.clean
        guard !name.isEmpty,name.count<=80,name.lowercased() != "stop" else{return nil}
        // Check both edges of a name in the original instruction. Chinese
        // verbs may touch a Latin name, but a word, domain or path may contain it.
        func joined(_ c:Character?)->Bool {
            guard let c,c.isASCII else{return false}
            return c.isLetter || c.isNumber || "._-+/@".contains(c)
        }
        var start=goal.startIndex
        while start<goal.endIndex,let range=goal.range(of:name,options:.caseInsensitive,range:start..<goal.endIndex) {
            let prefix=goal[..<range.lowerBound]
            guard prefix.range(of:#"[「“\"『]|输入|搜索|查找|发送|复制|不要|别打开"#,options:.regularExpression)==nil else{return nil}
            if !joined(prefix.last),!joined(goal[range.upperBound...].first) {
                let matches=named(name,in:list)
                return matches.count==1 ? matches[0]:nil
            }
            start=range.upperBound
        }
        return nil
    }
}

extension Session {
    var applicationChoices:[AppTarget] {
        var options=catalog
        for app in apps where !app.isTerminated {
            guard let url=app.bundleURL,let id=app.bundleIdentifier,let title=app.localizedName,
                  !id.hasPrefix("dev.glide.macos"),!catalog.contains(where:{$0.id==id}) else{continue}
            options.append(AppTarget(url:url,id:id,name:title))
        }
        return options
    }
    func updateMatch() {
        guard axMode,!text.clean.isEmpty else{automatic=nil;return}
        automatic=AppTarget.match(text,in:applicationChoices)
    }
    var launchOnly:Bool {areaSelection==nil && axMode && selected==0 && automatic?.openOnly==true && secondPID==0}
    var targetLabel:String {
        if let name=target?.localizedName {return name}
        if axMode,selected==0,let name=automatic?.app.name {return name}
        return chromeRoute ? "Google Chrome":axMode ? "自动识别应用":"选择应用"
    }

    func prepareTarget(_ goal:String,token:Int,planner:DiveModel?=nil,pinned:AppTarget?=nil,screenGuide:(@MainActor (DiveSurface)async throws->Void)?=nil)async throws->NSRunningApplication? {
        func checkIntent()throws {
            try Task.checkCancellation()
            guard gen==token,axMode,text.clean==goal else{throw CancellationError()}
        }
        try checkIntent()
        var only=pinned==nil && launchOnly
        var active=pinned==nil ? target:nil
        var choice=pinned ?? (selected==0 ? automatic?.app:nil)
        if pinned==nil && selected != 0 && active==nil {throw Problem("手动选择的应用已退出，请清除选择后重试。")}
        if selected==0,choice==nil,planner != nil,let destination=transferTarget(for:goal) {
            choice=destination;active=nil;only=false
        }
        if active==nil,choice==nil,planner != nil,selected==0,
           let intent=EntryIntent.parse(goal),intent.kind == .open {
            let matches=AppTarget.named(intent.name,in:applicationChoices)
            // Preserve application context unless the user explicitly asks for the desktop.
            // Visible .app bundles on the desktop are checked in either case.
            let desktop=goal.range(of:#"(?:打开|进入|启动)\s*桌面(?:上|的)"#,options:.regularExpression) != nil
            let scope=desktop ? nil:followUpApp.map{Set([$0.processIdentifier])}
            if let match=try await visibleEntry(intent,among:scope,token:token) {
                try checkIntent()
                switch match {
                case .application(let item):
                    choice=item
                    only=true
                case .window(let hit):
                    if matches.isEmpty || matches.contains(where:{$0.id==hit.app.bundleIdentifier}) {
                        try await bindEntry(hit,token:token)
                        try checkIntent()
                        if !matches.isEmpty {
                            entryStatus("Opened "+(hit.app.localizedName ?? intent.name),"Desktop")
                            return nil
                        }
                        try await openEntry(hit,intent:intent,token:token)
                        return nil
                    }
                }
            }
            guard matches.count<=1 || choice != nil else{throw Problem("More than one app matches. Use the full name.")}
        }
        if active==nil && choice==nil,planner != nil,let previous=followUpApp {
            // An application mentioned outside the usual command prefix may need model resolution.
            let compact=AppTarget.key(goal)
            let other=catalog.contains { item in
                item.id != previous.bundleIdentifier && item.aliases.contains { alias in
                    alias.count>=2 && compact.contains(alias) && AppTarget.extracted(alias,goal:goal,list:[item]) != nil
                }
            }
            if !other {active=previous}
        }
        if active==nil && choice==nil {
            status("正在从指令识别应用…")
            let policy="仅提取用户明确要求操作的首个桌面应用名，逐字复制指令中的名称或简称。不要返回网址、路径、搜索词、待输入内容或解释。没有明确目标、存在歧义或否定时只返回 stop。"
            let resolved:String
            if let planner {
                if EntryIntent.parse(goal)?.kind == .open {
                    throw Problem("No unique app or visible desktop entry found. Use a full name or bring the entry into view.")
                }
                let visible=screenGuide != nil && simpleHome && window != nil ? InkRequest.front():nil
                resolved=try await planner.extract(goal,key:diveKey,allowGuidance:visible != nil)
                if resolved.clean=="@canvas",let visible,let screenGuide {
                    try checkIntent()
                    guard visible==InkRequest.front(),selected==0,
                          let owner=NSRunningApplication(processIdentifier:visible.pid),
                          !TaskMemory.protectedApp(owner.bundleIdentifier ?? "") else{throw VisualMiss.changed}
                    try await screenGuide(visible);return nil
                }
            }
            else{resolved=try await Ark.shortPlan(goal,policy:policy,key:key,limit:40)}
            try checkIntent()
            choice=AppTarget.extracted(resolved,goal:goal,list:catalog)
            guard choice != nil else{throw Problem("没找到唯一的本机应用。请在指令里写出应用全名，或手动指定窗口。")}
        }
        if let choice {
            let running=NSRunningApplication.runningApplications(withBundleIdentifier:choice.id).filter{!$0.isTerminated}
            guard running.count<=1 else{throw Problem("有多个同名进程，请手动指定窗口。")}
            active=running.first
        }
        let label=choice?.name ?? active?.localizedName ?? "应用"
        status("正在打开 \(label)…")
        let needsWindow=choice != nil && active.map({planner != nil ? DiveSurface.visible($0).isEmpty : (AXIsProcessTrusted() && DesktopAX($0).window==nil)})==true
        // When focus was handed to the reader, FlashDive is now in the background.
        // Use the workspace to raise the explicitly chosen destination and
        // re-check the running instance instead of assuming activate() won.
        let raiseWindow=pinned != nil && active?.isActive==false
        if active==nil || needsWindow || raiseWindow {
            let previousPID=active?.processIdentifier
            guard let choice,Bundle(url:choice.url)?.bundleIdentifier==choice.id else{throw Problem("未找到 \(label)，请检查安装位置。")}
            let configuration=NSWorkspace.OpenConfiguration()
            configuration.createsNewApplicationInstance=false
            configuration.activates=true
            active=try await withCheckedThrowingContinuation { result in
                NSWorkspace.shared.openApplication(at:choice.url,configuration:configuration){app,error in
                    if let app {result.resume(returning:app)}
                    else {result.resume(throwing:error ?? Problem("无法打开应用。"))}
                }
            }
            try checkIntent()
            if pinned != nil,let previousPID,active?.processIdentifier != previousPID {
                throw Problem("The selected app restarted. Please retry.")
            }
        }
        guard let app=active,!app.isTerminated,app.processIdentifier != getpid(),
              choice==nil || app.bundleIdentifier==choice?.id else{throw Problem("无法核对目标应用。")}
        boundTarget=app
        if !apps.contains(app) {apps.append(app)}
        if app.isHidden {_=app.unhide()}
        if !app.isActive {_=app.activate()}
        let end=timeNow()+10
        while timeNow()<end {
            try checkIntent()
            guard !app.isTerminated else{throw Problem("\(label) 已退出。")}
            if app.isActive,NSWorkspace.shared.frontmostApplication?.processIdentifier==app.processIdentifier {
                if only {
                    status("已打开 \(label)");log(Entry(title:note,detail:"本机启动"));return nil
                }
                if planner != nil {
                    if !DiveSurface.visible(app).isEmpty {status("已连接 "+label);return app}
                }else if let window=DesktopAX(app).window {
                    let role=DesktopAX.string(window,"AXRole")
                    if role=="AXSheet" {
                        guard BlankDocument.candidate(goal),DesktopAX.string(window,"AXIdentifier")=="save-panel" else{
                            throw Problem("目标应用有未处理的面板，请先完成或关闭它。")
                        }
                    } else if role != "AXWindow" {
                        throw Problem("目标应用当前没有可操作的普通窗口。")
                    }
                    status("已连接 \(label)")
                    return app
                }
            }
            try await Task.sleep(for:.milliseconds(80))
        }
        throw Problem("未等到 \(label) 的前台窗口。请检查应用是否已就绪。")
    }
}
