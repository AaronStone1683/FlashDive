import AppKit

/// A local window identity and a weak change detector, never a browser URL or title.
struct BrowserPage:Equatable {
    let pid:pid_t,window:CGWindowID,titleStamp:Int?
    init(_ surface:DiveSurface) {
        pid=surface.pid;window=surface.id;titleStamp=surface.titleStamp
    }

    static let policy="仅在当前网页正文内继续。序号指正文中的条目，忽略浏览器标签、工具栏、书签和历史任务中的其他目标。禁止切换窗口、打开其他网站或用地址栏导航。"
    static func relative(_ goal:String)->Bool {
        // Match the referent at the start, not an ordinal buried in a new search or quoted text.
        let prefix=#"^(?:(?:请|帮我|麻烦|接着|继续|然后|再|把|在|打开|进入|点开|点击|查看|看一下|看看|选中|选择|阅读|展开|给|对|去|please\b|then\b|open\b|go to\b|click\b|view\b|select\b|read\b|show\b|the\b)[\s，,]*)*"#
        let reference=#"(?:第\s*[零〇一二三四五六七八九十百两0-9]+|[上下一这那]一?[条个篇项张封行页]|最后一|刚才|刚刚|当前(?:页面|网页)|评论|回复|继续往|往[上下]滑|(?:first|second|third|fourth|fifth|last|next|previous|this|that|it|reply|comment|[0-9]+(?:st|nd|rd|th))\b)"#
        let flags:String.CompareOptions=[.regularExpression,.caseInsensitive]
        let text=goal.clean
        guard text.range(of:#"标签页|选项卡|窗口|地址栏|书签|桌面|https?://|\b(?:tabs?|windows?|bookmarks?|address bar|desktop)\b"#,options:flags)==nil else{return false}
        return text.range(of:prefix+reference,options:flags) != nil
    }
    static func allows(_ action:DiveAction,goal:String)->Bool {
        if action.verb == .launch {return false}
        if action.verb == .hotkey {return ["cmd+f","cmd+a"].contains(action.args.first ?? "")}
        if let input=action.inputText,DiveAction.publicAddress(input),!goal.localizedCaseInsensitiveContains(input) {return false}
        return true
    }
    func resolve(_ visible:[DiveSurface])throws->DiveSurface {
        guard let found=visible.first(where:{$0.pid==pid && $0.id==window && $0.layer==0}) else {
            throw Problem("Previous browser window unavailable. Bring it forward and retry.")
        }
        // A changed active title may just be a live page. Only the foreground
        // can be used without a matching stamp, with fresh pixels and no history.
        if visible.first?.id != window && (titleStamp==nil || found.titleStamp != titleStamp) {
            throw Problem("The previous page changed in the background. Bring it forward and retry.")
        }
        return found
    }
}

extension Session {
    func browserContinuation(_ goal:String)throws->(NSRunningApplication,BrowserPage)? {
        guard automatic==nil,let app=followUpApp,browser(app),BrowserPage.relative(goal) else{return nil}
        guard let last=conversation.tasks.recent().last,last.appID==app.bundleIdentifier,
              let page=last.page,page.pid==app.processIdentifier else{
            throw Problem("The browser window could not be verified. Start a new session or name the site.")
        }
        return (app,page)
    }

    /// AXRaise is used only to restore a uniquely identified visible window.
    /// Always recheck the WindowServer ID before any capture or model call.
    func restoreBrowser(_ app:NSRunningApplication,page:BrowserPage,token:Int)async throws {
        try entryCheck(token)
        let initial=try page.resolve(DiveSurface.visible(app))
        try await activate(app,visual:true)
        try entryCheck(token)
        let visible=DiveSurface.visible(app)
        let expected=try page.resolve(visible)
        if visible.first?.id != page.window {
            let ax=DesktopAX(app)
            let windows=DesktopAX.get(ax.root,"AXWindows") as? [AXUIElement] ?? []
            let candidates=windows.filter { window in
                guard let rect=try? ClickMap.rect(window),expected.matches(rect),
                      DesktopAX.get(window,"AXMinimized") as? Bool != true else{return false}
                return DesktopAX.string(window,"AXTitle").clean.hashValue==expected.titleStamp
            }
            guard candidates.count==1,let window=candidates.first,
                  initial.titleStamp==expected.titleStamp,
                  AXUIElementPerformAction(window,kAXRaiseAction as CFString) == .success else{
                throw Problem("Cannot identify the previous browser window. Bring it forward and retry.")
            }
            for _ in 0..<12 {
                try entryCheck(token)
                if DiveSurface.visible(app).first?.id==page.window {break}
                try await Task.sleep(for:.milliseconds(30))
            }
        }
        try entryCheck(token)
        try DiveWindows.foreground(app)
        guard DiveSurface.visible(app).first?.id==page.window else{throw VisualMiss.changed}
        boundTarget=app
    }
}
