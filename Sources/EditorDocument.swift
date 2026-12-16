import AppKit

/// A document request must be backed by the user's literal destination and file type.
/// No paths, keyboard shortcuts or menu IDs come from the model.
struct BlankDocument {
    enum Folder:String,CaseIterable {
        case desktop,documents,downloads
        var names:[String] {
            switch self {
            case .desktop:return ["桌面","desktop"]
            case .documents:return ["文稿","documents"]
            case .downloads:return ["下载目录","下载文件夹","downloads"]
            }
        }
        var location:FileManager.SearchPathDirectory {
            switch self {
            case .desktop:return .desktopDirectory
            case .documents:return .documentDirectory
            case .downloads:return .downloadsDirectory
            }
        }
    }
    let folder:Folder
    let suffix:String
    let name:String
    // Derive the format from the instruction, never from an open dialog alone.
    static let types:[String:[String]]=[
        "txt":["txt","文本文件","纯文本"],"md":["markdown",".md"],"py":["python",".py"],
        "json":["json"],"csv":["csv"],"html":["html"],"css":["css"],"js":["javascript",".js"],
        "ts":["typescript",".ts"],"swift":["swift"],"yaml":["yaml"],"yml":[".yml"],"xml":["xml"]
    ]
    static func candidate(_ goal:String)->Bool {
        let s=goal.lowercased()
        guard !["搜索","查找","search ","输入「","输入“","键入","复制","粘贴"].contains(where:s.contains) else{return false}
        return ["新建","创建","生成","create","new "].contains(where:s.contains)
            && (types.values.contains{$0.contains(where:s.contains)} || s.contains("文件"))
            && Folder.allCases.contains{$0.names.contains(where:s.contains)}
    }
    // Match a complete extension token. A format name such as Python remains an alias.
    static func literalSuffix(_ text:String)->String? {
        let s=text.lowercased()
        guard let range=s.range(of:#"(?<![a-z0-9_-])[a-z][a-z0-9]{0,11}(?=\s*(?:格式的?|类型的?)?\s*文件)"#,options:.regularExpression) else{return nil}
        let token=String(s[range])
        if let alias=types.first(where:{$0.value.contains(token)}) {return alias.key}
        return token
    }
    static func decode(_ response:String,goal:String,allowLiteral:Bool=false)throws->Self {
        let s=goal.lowercased()
        let literal=literalSuffix(s)
        let invalid=Problem("请明确要新建的单个空白文件、格式与目录。不会覆盖已有文件。")
        guard candidate(goal),!["/","\\","..","覆盖","替换","不要","别","不想","删除","写入","输入","重命名","怎么","如何","instead","overwrite","don't"].contains(where:s.contains),
              let a=try? JSONDecoder().decode([String].self,from:Data(response.utf8)),a.count==3,
              let folder=Folder(rawValue:a[0]),Folder.allCases.filter({$0.names.contains(where:s.contains)})==[folder],
              literal==nil || literal==a[1],
              types[a[1]] != nil || (allowLiteral && literal==a[1]) else{throw invalid}
        let name=a[2],suffix=a[1]
        let hasExtension=s.range(of:#"[\p{L}\d_-]\.[a-z0-9]+"#,options:.regularExpression) != nil
        if name.isEmpty {
            guard !hasExtension,!["叫","名为","命名","取名","名字","名称","named ","called "].contains(where:s.contains) else{throw invalid}
        } else {
            guard name==name.clean,name.count<=100,name.utf8.count<=220,
                  name.range(of:#"^[\p{L}\d_-][\p{L}\d_. -]*$"#,options:.regularExpression) != nil,
                  let range=goal.range(of:name,options:.literal),
                  !types.keys.contains(name.lowercased()) else{throw invalid}
            let before=goal[..<range.lowerBound],after=goal[range.upperBound...]
            let token=CharacterSet(charactersIn:"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_.-")
            guard before.unicodeScalars.last.map(token.contains) != true,after.unicodeScalars.first.map(token.contains) != true,
                  !hasExtension || name.lowercased().hasSuffix("."+suffix),
                  !name.contains(".") || name.lowercased().hasSuffix("."+suffix) else{throw invalid}
        }
        // Strip the literal filename so words in the stem do not imply a second format.
        let context=name.isEmpty ? s:goal.replacingOccurrences(of:name,with:" ").lowercased()
        let hints=types.filter { entry in
            entry.value.contains { word in
                if !word.allSatisfy(\.isASCII) {return context.contains(word)}
                let token=NSRegularExpression.escapedPattern(for:word)
                return context.range(of:"(?<![a-z0-9_])"+token+"(?![a-z0-9_])",options:.regularExpression) != nil
            }
        }
        guard hints.keys.allSatisfy({$0==suffix}),
              literal==suffix || !hints.isEmpty || name.lowercased().hasSuffix("."+suffix) else{throw invalid}
        return Self(folder:folder,suffix:suffix,name:name)
    }
    func destination(in directory:URL)throws->URL {
        for i in 1...999 {
            let base=name.isEmpty ? "未命名"+(i==1 ? "":" \(i)"):name
            let url=directory.appendingPathComponent(base.contains(".") ? base:base+"."+suffix)
            if try Self.unused(url) {return url}
            if !name.isEmpty {break}
        }
        throw Problem("目标文件已存在或目录不可用，未执行覆盖。")
    }
    static func unused(_ url:URL)throws->Bool {
        var info=stat()
        if lstat(url.path,&info)==0 {return false}
        guard errno==ENOENT else{throw Problem("无法检查目标目录，请检查 macOS 文件夹访问权限。")}
        return true
    }
}

@MainActor final class EditorDocument {
    typealias AX=DesktopAX
    let ax:DesktopAX
    let checkIntent:()throws->Void
    let report:(String)->Void
    init(_ app:NSRunningApplication,check:@escaping ()throws->Void,report:@escaping (String)->Void) {
        ax=AX(app);checkIntent=check;self.report=report
    }
    private func check()throws {
        try checkIntent()
        try ax.check()
    }
    private func wait<T>(_ reason:String,_ read:()throws->T?)async throws->T {
        let end=timeNow()+6
        while timeNow()<end {
            try check()
            if let value=try read(){return value}
            try await Task.sleep(for:.milliseconds(80))
        }
        throw Problem(reason)
    }
    private func focused(_ id:String)->AXUIElement? {
        guard let w=ax.window,AX.string(w,"AXRole")=="AXSheet",AX.string(w,"AXIdentifier")==id else{return nil}
        return w
    }
    private func field(_ sheet:AXUIElement,_ id:String)->AXUIElement? {
        AX.children(sheet).first{AX.string($0,"AXIdentifier")==id && AX.string($0,"AXRole")=="AXTextField"}
    }
    private func assign(_ value:String,to field:AXUIElement,in sheet:AXUIElement)throws {
        try check();try ax.check(sheet)
        guard AXUIElementSetAttributeValue(field,"AXValue" as CFString,value as CFString) == .success,
              AX.string(field,"AXValue")==value else{throw Problem("保存面板未接受指定内容。")}
    }
    // Native save sheets are hosted by macOS. Bind the two system shortcuts to
    // the exact focused sheet immediately before each dispatch.
    private func panelKey(_ key:CGKeyCode,flags:CGEventFlags,in sheet:AXUIElement)throws {
        try check();try ax.check(sheet)
        for down in [true,false] {
            let event=CGEvent(keyboardEventSource:nil,virtualKey:key,keyDown:down)
            event?.flags=flags;Driver.post(event)
        }
    }
    private func owns(_ sheet:AXUIElement,window:AXUIElement)->Bool {
        guard let parent=AX.child(sheet,"AXParent"),CFEqual(parent,window),
              AX.string(window,"AXRole")=="AXWindow" else{return false}
        return AX.children(window).contains{CFEqual($0,sheet)}
    }
    static func untitled(_ current:String)->Bool {current.range(of:#"(?i)^(?:●\s*)?(?:untitled|无标题|未命名|未命名文件|未命名檔案)[- ]?\d+"#,options:.regularExpression) != nil}
    static func resumable(button:String,actual:String,expected:String,explicit:Bool)->Bool {
        explicit && !expected.isEmpty && actual==expected &&
            ["Create File","创建文件","新建文件","建立檔案","新增檔案"].contains(button)
    }
    func run(_ plan:BlankDocument,window initial:AXUIElement,directory:URL,owned:Bool)async throws->URL {
        try check();try ax.check(initial)
        let file=try plan.destination(in:directory)
        let window:AXUIElement,sheet:AXUIElement
        let resuming=AX.string(initial,"AXRole")=="AXSheet" && !owned
        if owned {
            guard let panel=focused("save-panel"),CFEqual(panel,initial),
                  let parent=AX.child(panel,"AXParent"),owns(panel,window:parent),
                  Self.untitled(AX.string(parent,"AXTitle")),field(panel,"saveAsNameTextField") != nil else{throw Problem("新建窗口与保存面板不匹配。")}
            sheet=panel;window=parent
        } else if resuming {
            // A pre-existing Save As panel might hold an unrelated document.
            // Resume only Create File with a user-specified, matching filename.
            guard let panel=focused("save-panel"),CFEqual(panel,initial),
                  let parent=AX.child(panel,"AXParent"),owns(panel,window:parent),
                  let name=field(panel,"saveAsNameTextField"),
                  let button=AX.children(panel).first(where:{AX.string($0,"AXIdentifier")=="OKButton"}),
                  Self.resumable(button:AX.string(button,"AXTitle"),actual:AX.string(name,"AXValue"),
                                 expected:file.lastPathComponent,explicit:!plan.name.isEmpty)
            else{throw Problem("已有面板与当前新建文件任务不匹配，请检查文件名或先关闭该面板。")}
            sheet=panel;window=parent
            report("已接续编辑器的创建文件面板 · "+file.lastPathComponent)
        } else {
            throw Problem("保存需要先打开并绑定目标面板。")
        }
        try check();try ax.check(sheet)
        guard owns(sheet,window:window) else{throw Problem("保存面板所属窗口已变化，已停止。")}
        report("选择保存目录 · "+directory.lastPathComponent)
        try panelKey(5,flags:[.maskCommand,.maskShift],in:sheet)
        let go:AXUIElement=try await wait("未出现前往文件夹面板。"){
            guard let panel=focused("GoToWindow"),field(panel,"PathTextField") != nil else{return nil}
            return panel
        }
        let path=directory.path+"/"
        guard let input=field(go,"PathTextField") else{throw Problem("未找到路径输入框。")}
        try assign(path,to:input,in:go)
        try await Task.sleep(for:.milliseconds(350))
        guard AX.string(input,"AXValue")==path else{throw Problem("目录发生变化。")}
        try panelKey(36,flags:[],in:go)
        let labels=[directory.lastPathComponent,FileManager.default.displayName(atPath:directory.path)]
        func directoryMatches()->Bool {
            AX.children(sheet).contains(where:{AX.string($0,"AXIdentifier")=="where popup" && labels.contains(AX.string($0,"AXValue"))})
        }
        let nameField:AXUIElement=try await wait("未确认目标目录，已停止保存。"){
            guard let panel=focused("save-panel"),CFEqual(panel,sheet),directoryMatches() else{return nil}
            return field(panel,"saveAsNameTextField")
        }
        if !resuming {try assign(file.lastPathComponent,to:nameField,in:sheet)}
        guard let ok=AX.children(sheet).first(where:{AX.string($0,"AXIdentifier")=="OKButton"}),
              owns(sheet,window:window),directoryMatches(),AX.string(nameField,"AXValue")==file.lastPathComponent,try BlankDocument.unused(file) else{throw Problem("文件名已变化或已被占用，未保存。")}
        try check()
        try ax.press(ok,in:sheet)
        report("核对编辑器标题与磁盘文件")
        return try await wait("未核实文件已保存，请检查编辑器和目标目录。"){
            guard let active=ax.window,CFEqual(active,window),AX.string(active,"AXTitle").contains(file.lastPathComponent) else{return nil}
            var info=stat()
            guard lstat(file.path,&info)==0,(info.st_mode & S_IFMT)==S_IFREG,info.st_size==0 else{return nil}
            return file
        }
    }
}
