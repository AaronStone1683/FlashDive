import AppKit

/// Only walk the active window belonging to the intended application.
@MainActor struct DesktopAX {
    let app:NSRunningApplication
    let root:AXUIElement
    init(_ app:NSRunningApplication) {
        self.app=app
        root=AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root,0.4)
    }
    static func get(_ node:AXUIElement,_ name:String)->CFTypeRef? {
        var value:CFTypeRef?
        AXUIElementCopyAttributeValue(node,name as CFString,&value)
        return value
    }
    static func string(_ node:AXUIElement,_ name:String)->String {
        get(node,name) as? String ?? ""
    }
    static func child(_ node:AXUIElement,_ name:String)->AXUIElement? {
        guard let x=get(node,name),CFGetTypeID(x)==AXUIElementGetTypeID() else{return nil}
        return (x as! AXUIElement)
    }
    static func children(_ node:AXUIElement)->[AXUIElement] {
        get(node,"AXChildren") as? [AXUIElement] ?? []
    }
    var window:AXUIElement? {Self.child(root,"AXFocusedWindow")}
    var focused:AXUIElement? {Self.child(root,"AXFocusedUIElement")}
    func check(_ window:AXUIElement?=nil)throws {
        try Task.checkCancellation()
        guard !app.isTerminated,app.isActive,
              NSWorkspace.shared.frontmostApplication?.processIdentifier==app.processIdentifier else{
            throw Problem("目标应用已失去焦点，已停止。")
        }
        if let window {
            guard let latest=self.window else{throw Problem("无法取得当前窗口，已停止。")}
            if !CFEqual(window,latest) {
                if Self.string(latest,"AXRole")=="AXSheet",let parent=Self.child(latest,"AXParent"),CFEqual(parent,window) {
                    throw Problem(Self.string(latest,"AXIdentifier")=="save-panel" ? "出现保存面板，当前任务未指定可核实的新建文件和目录，已停止。":"出现未预期的应用面板，已停止。")
                }
                throw Problem("窗口已切换，已停止。")
            }
        }
    }
    static func find(_ root:AXUIElement,limit:Int=180,_ match:(AXUIElement,String)->Bool)->AXUIElement? {
        var left=limit
        func walk(_ node:AXUIElement,_ level:Int)->AXUIElement? {
            guard left>0,level<13,!Task.isCancelled else{return nil}
            left-=1
            let role=string(node,"AXRole")
            if match(node,role){return node}
            if ["AXTextArea","AXOutline","AXList","AXTable","AXWebArea","AXBrowser"].contains(role){return nil}
            for c in children(node) {if let found=walk(c,level+1){return found}}
            return nil
        }
        return walk(root,0)
    }
    func press(_ element:AXUIElement,in window:AXUIElement)throws {
        try check(window)
        guard Self.get(element,"AXEnabled") as? Bool != false,
              AXUIElementPerformAction(element,"AXPress" as CFString) == .success else{throw Problem("应用未接受该操作，已停止。")}
    }
}

@MainActor final class DesktopAgent {
    typealias AX=DesktopAX
    let report:(String,Bool)->Void
    let home:URL
    let folder:URL
    private(set) var file:URL?
    private(set) var result=""
    private var owner:AX?
    private static var calculator:NSRunningApplication?
    private var ownedCalculator:(AX,AXUIElement,String)?
    private var ownedFinder:(AX,AXUIElement,String)?
    private func cleanUp(_ plan:DesktopPlan) {
        guard !Task.isCancelled else{return}
        var closed=[String]()
        if let (ax,window,value)=ownedCalculator,!plan.outputs.isEmpty,
           !ax.app.isTerminated,let windows=AX.get(ax.root,"AXWindows") as? [AXUIElement],
           windows.count==1,CFEqual(windows[0],window),
           let input=AX.find(window,{x,_ in AX.string(x,"AXIdentifier")=="StandardInputView"}),
           let field=AX.children(input).first,AX.string(field,"AXValue")==value {
            if ax.app.terminate(){closed.append("计算器");Self.calculator=nil}
        }
        if let (ax,w,expected)=ownedFinder,plan.outputs.last != .reveal,
           !ax.app.isActive,let windows=AX.get(ax.root,"AXWindows") as? [AXUIElement],
           windows.contains(where:{CFEqual(w,$0)}),
           AX.string(w,"AXTitle")==folder.lastPathComponent,
           AX.find(w,{x,role in role=="AXSheet" || (role=="AXTabGroup" && (AX.get(x,"AXTabs") as? [AXUIElement])?.count != 1)})==nil,
           (try? selectedNames(in:w))==[expected],
           let button=AX.child(w,"AXCloseButton"),
           AXUIElementPerformAction(button,"AXPress" as CFString) == .success {closed.append("访达")}
        if !closed.isEmpty {report("收起中间窗口 · "+closed.joined(separator:"、"),true)}
    }
    init(folder:URL?=nil,home:URL=FileManager.default.homeDirectoryForCurrentUser,report:@escaping (String,Bool)->Void) {
        self.home=home
        self.folder=(folder ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("FlashDive",isDirectory:true)).standardizedFileURL
        self.report=report
    }
    private func wait<T>(_ message:String,timeout:Double=3,_ read:()throws->T?)async throws->T {
        let end=timeNow()+timeout
        while timeNow()<end {
            try Task.checkCancellation()
            if let value=try read(){return value}
            try await Task.sleep(for:.milliseconds(45))
        }
        throw Problem(message)
    }
    private func launch(_ bundle:String,independent:Bool=false)async throws->AX {
        try Task.checkCancellation()
        guard let url=NSWorkspace.shared.urlForApplication(withBundleIdentifier:bundle) else{throw Problem("找不到所需的系统应用。")}
        let app:NSRunningApplication
        if independent,let existing=Self.calculator,!existing.isTerminated {
            app=existing;_=existing.activate()
        } else {
            let config=NSWorkspace.OpenConfiguration()
            config.createsNewApplicationInstance=independent
            config.activates=true
            let old=NSRunningApplication.runningApplications(withBundleIdentifier:bundle).map{$0.processIdentifier}
            app=try await withCheckedThrowingContinuation{ c in
                NSWorkspace.shared.openApplication(at:url,configuration:config){a,error in
                    if let a {c.resume(returning:a)} else{c.resume(throwing:error ?? Problem("打开应用失败。"))}
                }
            }
            guard app.bundleIdentifier==bundle else{throw Problem("应用标识不符。")}
            if independent {
                guard !old.contains(app.processIdentifier) else {throw Problem("无法启动独立计算器，原有算式已保留。")}
                Self.calculator=app
            }
        }
        let ax=AX(app)
        let _:Bool=try await wait("无法取得目标窗口。",timeout:5){app.isActive && ax.window != nil ? true:nil}
        try ax.check()
        owner=ax
        return ax
    }
    private func calculate(_ c:Calculation) async throws ->String {
        report("计算器 · "+c.label,false)
        let ax=try await launch("com.apple.calculator",independent:true)
        let window:AXUIElement=try await wait("计算器窗口未就绪。"){ax.window}
        let pad:AXUIElement=try await wait("请使用系统计算器的基本模式。"){
            AX.find(window){AX.string($0,"AXIdentifier")=="CalculatorKeypadView" && $1=="AXGroup"}
        }
        func button(_ id:String)->AXUIElement? {
            AX.children(pad).first{AX.string($0,"AXIdentifier")==id}
        }
        func display()->String? {
            guard let input=button("StandardInputView") else{return nil}
            let values=AX.children(input).compactMap { AX.get($0,"AXValue") as? String }
            guard !values.isEmpty else{return nil}
            let locale=Locale.current
            var value=values.joined().filter{!$0.isWhitespace && $0.unicodeScalars.allSatisfy{$0.properties.generalCategory != .format}}
            if let sep=locale.groupingSeparator {value=value.replacingOccurrences(of:sep,with:"")}
            return value.replacingOccurrences(of:locale.decimalSeparator ?? ".",with:".").replacingOccurrences(of:"−",with:"-")
        }
        try ax.check(window)
        if let clear=button("AllClear"){try ax.press(clear,in:window)}
        else if let old=display(),old != "0" {
            // Only clear our own isolated keypad using its accessibility controls.
            for _ in 0..<30 {
                if display()=="0" {break}
                guard let key=button("AllClear") ?? button("Delete") else{break}
                try ax.press(key,in:window)
                try await Task.sleep(for:.milliseconds(25))
            }
        }
        let _:Bool=try await wait("计算器不是空白状态，已停止。",timeout:1.2){display()=="0" ? true:nil}
        let ids:[Character:String]=["0":"Zero","1":"One","2":"Two","3":"Three","4":"Four","5":"Five","6":"Six","7":"Seven","8":"Eight","9":"Nine","+":"Add","-":"Subtract","×":"Multiply","÷":"Divide",".":"Decimal","=":"Equals"]
        var keys=[Character:AXUIElement]()
        for char in Set(c.expression+"=") {
            guard let id=ids[char],let key=button(id) else{throw Problem("计算器缺少所需的按键。")}
            keys[char]=key
        }
        for ch in c.expression {
            guard let b=keys[ch] else{throw Problem("算式包含无效字符。")}
            try ax.press(b,in:window)
            try await Task.sleep(for:.milliseconds(18))
        }
        let _:Bool=try await wait("显示的算式不符，未按等号。",timeout:1.3){
            try ax.check(window)
            return display()==c.expression ? true:nil
        }
        try ax.press(keys["="]!,in:window)
        let answer:String=try await wait("计算器结果未通过数值校验，未继续写入。",timeout:1.5){
            try ax.check(window)
            guard let shown=display(),c.matches(shown) else{return nil}
            return shown
        }
        if let input=button("StandardInputView"),let field=AX.children(input).first {
            ownedCalculator=(ax,window,AX.string(field,"AXValue"))
        }
        let text=c.label+" = "+answer
        report("计算器 · "+text,true)
        return text
    }
    private func finder()async throws->AX {
        guard let app=NSRunningApplication.runningApplications(withBundleIdentifier:"com.apple.finder").first else{throw Problem("找不到正在运行的访达。")}
        let ax=AX(app)
        let _:Bool=try await wait("访达窗口未就绪。"){app.isActive && ax.window != nil ? true:nil}
        try ax.check()
        owner=ax
        return ax
    }
    private func names(_ ax:AX)throws->[String]? {
        try ax.check()
        guard let w=ax.window else{return nil}
        let names=try selectedNames(in:w)
        try ax.check(w);return names
    }
    private func selectedNames(in w:AXUIElement)throws->[String]? {
        guard let view=AX.find(w,{x,role in
            let id=AX.string(x,"AXIdentifier")
            return ["ListView","IconView","ColumnView","GalleryView"].contains(id) ||
                (["AXList","AXBrowser"].contains(role) && !id.lowercased().contains("sidebar"))
        }) else{return nil}
        let rows=(AX.get(view,"AXSelectedRows") as? [AXUIElement]) ?? (AX.get(view,"AXSelectedChildren") as? [AXUIElement]) ?? []
        guard !rows.isEmpty else{return nil}
        guard rows.count<=50 else{throw Problem("最多读取 50 项，请减少访达选择。")}
        let values=try rows.map{row -> String in
            let field=AX.find(row,limit:32){el,_ in !AX.string(el,"AXFilename").isEmpty}
            let raw=field.map{AX.string($0,"AXFilename")} ?? AX.string(row,"AXTitle")
            let name=(raw as NSString).lastPathComponent
            guard !name.isEmpty,name.rangeOfCharacter(from:.controlCharacters)==nil else{throw Problem("无法可靠读取所选名称，请在访达中切换为列表显示。")}
            return name
        }
        return values
    }
    private func selected()async throws->String {
        report("读取访达当前选中项",false)
        guard let app=NSRunningApplication.runningApplications(withBundleIdentifier:"com.apple.finder").first else{throw Problem("请在访达窗口选中文件。")}
        _=app.activate()
        let ax=try await finder()
        let first:[String]=try await wait("请在访达的列表视图中选中文件。",timeout:1.5){try names(ax)}
        try await Task.sleep(for:.milliseconds(75))
        guard try names(ax)==first else{throw Problem("访达选择已变化。")}
        report("访达 · 已读取 \(first.count) 个名称",true)
        return first.joined(separator:"\n")
    }
    private func save(_ text:String)throws->URL {
        try Task.checkCancellation()
        let manager=FileManager.default
        try manager.createDirectory(at:folder,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        guard try folder.resourceValues(forKeys:[.isSymbolicLinkKey]).isSymbolicLink != true else{throw Problem("输出目录是符号链接，已停止。")}
        let url=folder.appendingPathComponent("FlashDive-"+UUID().uuidString.prefix(8)+".txt")
        let bytes=Data((text+"\n").utf8)
        try bytes.write(to:url,options:.withoutOverwriting)
        guard try Data(contentsOf:url)==bytes else{throw Problem("文件回读失败。")}
        file=url
        report("已保存并回读 · "+url.lastPathComponent,true)
        return url
    }
    private func reveal(_ url:URL)async throws {
        try Task.checkCancellation()
        guard file==url,url.deletingLastPathComponent().standardizedFileURL.path==folder.standardizedFileURL.path else{throw Problem("只显示本次保存的文件。")}
        let app=NSRunningApplication.runningApplications(withBundleIdentifier:"com.apple.finder").first
        let before=app.flatMap{AX.get(AX($0).root,"AXWindows") as? [AXUIElement]}
        // LaunchServices reveal, with a fixed executable, no shell or inherited credentials.
        let request=Process()
        request.executableURL=URL(fileURLWithPath:"/usr/bin/open")
        request.arguments=["-R",url.standardizedFileURL.path]
        request.environment=["PATH":"/usr/bin:/bin"]
        request.standardInput=FileHandle.nullDevice
        request.standardOutput=FileHandle.nullDevice
        request.standardError=FileHandle.nullDevice
        try request.run()
        let _:Bool=try await wait("访达未响应。"){request.isRunning ? nil:true}
        guard request.terminationStatus==0 else{throw Problem("已保存文件，访达无法显示它。")}
        let ax=try await finder()
        var retried=false
        let start=timeNow()
        let _:Bool=try await wait("文件已保存，未确认访达选中状态。请使用列表视图。"){
            try ax.check()
            if try self.names(ax)==[url.lastPathComponent] {return true}
            if !retried,timeNow()-start>0.8 {
                retried=true
                self.report("重新定位刚创建的文件",false)
                _=NSWorkspace.shared.selectFile(url.path,inFileViewerRootedAtPath:"")
            }
            return nil
        }
        if let before,let window=ax.window,!before.contains(where:{CFEqual($0,window)}) {
            ownedFinder=(ax,window,url.lastPathComponent)
        }
        report("访达 · 已选中 "+url.lastPathComponent,true)
    }
    private func openFolder(_ url:URL) async throws {
        try Task.checkCancellation()
        guard (try? url.resourceValues(forKeys:[.isDirectoryKey]).isDirectory)==true,
              NSWorkspace.shared.open(url) else{throw Problem("无法打开目标文件夹。")}
        let ax=try await finder()
        let name=FileManager.default.displayName(atPath:url.path)
        let _:Bool=try await wait("未确认目标文件夹。"){
            try ax.check()
            guard let w=ax.window,[name,url.lastPathComponent].contains(AX.string(w,"AXTitle")) else{return nil}
            return true
        }
        report("访达 · "+name,true)
    }
    private func newEditor(notes:Bool)async throws -> (AX,AXUIElement,AXUIElement) {
        let ax=try await launch(notes ? "com.apple.Notes":"com.apple.TextEdit")
        let w:AXUIElement=try await wait("未找到应用窗口。"){ax.window}
        if notes {
            let new:AXUIElement=try await wait("找不到新建备忘录按钮，请先完成系统设置。"){
                AX.find(w){x,r in r=="AXButton" && ["New Note","新建备忘录","新建笔记","新增備忘錄"].contains(AX.string(x,"AXDescription"))}
            }
            try ax.press(new,in:w)
        } else if let new=AX.find(w,{x,r in r=="AXButton" && AX.string(x,"AXIdentifier")=="NewDocumentButton"}) {
            try ax.press(new,in:w)
        } else {
            guard let bar=AX.child(ax.root,"AXMenuBar"),
                  let item=AX.find(bar,limit:450,{e,r in r=="AXMenuItem" && AX.string(e,"AXMenuItemCmdChar").uppercased()=="N" && (AX.get(e,"AXMenuItemCmdModifiers") as? Int ?? 0)==0 &&
                    ["New","新建","新增","New Document","新建文稿"].contains(AX.string(e,"AXTitle"))})
            else{throw Problem("未找到新建文稿菜单。")}
            try ax.press(item,in:w)
        }
        let pair:(AXUIElement,AXUIElement)=try await wait("未确认新的空白编辑区，没有写入。"){
            try ax.check()
            guard let current=ax.window,let f=ax.focused,AX.string(f,"AXRole")=="AXTextArea",
                  let parent=AX.child(f,"AXWindow"),CFEqual(parent,current),
                  (notes ? AX.string(f,"AXIdentifier")=="Note Body Text View":!CFEqual(current,w)),
                  AX.get(f,"AXNumberOfCharacters") as? Int==0 else{return nil}
            return (current,f)
        }
        try await Task.sleep(for:.milliseconds(150))
        try ax.check(pair.0)
        guard let active=ax.focused,CFEqual(active,pair.1),
              AX.get(active,"AXNumberOfCharacters") as? Int==0,
              let value=AX.get(active,"AXValue") as? String,value.isEmpty else{throw Problem("编辑区状态已变化，未写入。")}
        return (ax,pair.0,pair.1)
    }
    private func write(_ text:String,notes:Bool)async throws {
        let name=notes ? "备忘录":"文本编辑"
        report(name+" · 新建空白编辑区",false)
        let (ax,w,field)=try await newEditor(notes:notes)
        try ax.check(w)
        var settable=DarwinBoolean(false)
        AXUIElementIsAttributeSettable(field,"AXSelectedText" as CFString,&settable)
        let attr=settable.boolValue ? "AXSelectedText":"AXValue"
        guard AXUIElementSetAttributeValue(field,attr as CFString,text as CFString) == .success else{
            throw Problem("系统编辑区未接受文字。没有重试写入。")
        }
        let _:Bool=try await wait(name+"没有返回一致的内容，请检查新草稿。",timeout:1.5){
            try ax.check(w)
            guard let active=ax.focused,CFEqual(active,field) else{throw Problem("编辑焦点已改变。")}
            return AX.string(field,"AXValue").clean==text.clean ? true:nil
        }
        report(name+" · 已核对 \(text.count) 个字符",true)
    }
    func run(_ plan:DesktopPlan,web:(String)async throws->String) async throws ->String {
        let text:String
        var summary:String
        switch plan.input {
        case .settings(let pane):
            try await pane.open()
            report("已核对系统设置 · "+pane.rawValue,true)
            return "已打开"+pane.rawValue+"设置"
        case .recent(let query):
            report("读取文件名 · "+query.label,false)
            let names=try await query.names(home:home)
            try Task.checkCancellation()
            text=names.joined(separator:"\n")
            summary="已读取 \(names.count) 个文件名"
            report(summary,true)
        case .math(let c):text=try await calculate(c);summary=text
        case .selection:text=try await selected();summary="已读取 "+String(text.components(separatedBy:"\n").count)+" 项"
        case .text(let literal):text=literal;summary="指定文字"
        case .folder(let url):try await openFolder(url);return "已打开 "+url.lastPathComponent
        case .web(let goal):
            text=try await web(goal)
            guard text.hasPrefix("https://") else{throw Problem("未验证网页地址。")}
            summary="已核对网页"
        }
        guard !text.clean.isEmpty,text.utf16.count<=8000 else{throw Problem("内容为空或超过长度限制。")}
        result=text
        for destination in plan.outputs {
            try Task.checkCancellation()
            try owner?.check()
            switch destination {
            case .sort,.number,.unique,.reverse:
                result=try destination.transform(result)
                guard result.utf16.count<=8000 else{throw Problem("处理结果过长。")}
                report("已"+destination.rawValue,true)
            case .editor,.notes:
                try await write(result,notes:destination == .notes)
                summary=destination == .notes ? "已核对新备忘录正文":"已核对文本编辑新草稿"
            case .file:
                let u=try save(result)
                summary=(u.path as NSString).abbreviatingWithTildeInPath
            case .selectedName:
                guard let file,let owner,owner.app.bundleIdentifier=="com.apple.finder",
                      let values=try names(owner),values==[file.lastPathComponent] else {
                    throw Problem("当前所选项与新建文件不一致，没有传递名称。")
                }
                result=values[0]
                report("访达 · 已回读选中文件名",true)
            case .reveal:
                guard let file else{throw Problem("没有可显示的文件。")}
                try await reveal(file)
            }
        }
        cleanUp(plan)
        return summary
    }
}
