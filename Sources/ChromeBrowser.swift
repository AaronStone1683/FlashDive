import AppKit

/// Chrome browsing creates a fresh window. App vision binds the explicitly selected window.
@MainActor final class ChromeBrowser {
    let app:NSRunningApplication
    let ax:DesktopAX
    let goal:ChromeGoal
    let report:(String)->Void
    private var window:AXUIElement?
    private var frames:WindowFrames?
    private let visualKey:String?
    var evidence:((Data,String)->Void)?
    var mark:((CGPoint)->Void)?
    var recordScroll:(()->Void)?
    private func ensurePage(_ url:URL,_ frames:WindowFrames)throws {
        try frames.check()
        guard let p=page(),p.0==url,!ChromeGoal.blocked(p.1) else{throw Problem("页面已改变，停止发送窗口画面。")}
    }
    private func decide(_ url:URL,stage:VisualStage,after:Int,anchor:CGPoint?=nil)async throws->VisualAction {
        guard let frames,let visualKey else{throw Problem("缺少视觉会话。")}
        for _ in 0..<3 {
            try ensurePage(url,frames)
            let (jpeg,serial)=try await frames.latest(after:after)
            try ensurePage(url,frames)
            evidence?(jpeg,stage.label)
            report("仅发送 Chrome 任务窗口 · 第 \(serial) 帧")
            let query=goal.query
            let output=try await withThrowingTaskGroup(of:String.self){ group in
                defer{group.cancelAll()}
                group.addTask{try await Ark.nextVisual(jpeg,stage:stage,query:query,key:visualKey)}
                group.addTask{ @MainActor in
                    while true {
                        try await Task.sleep(for:.milliseconds(100))
                        try self.ensurePage(url,frames)
                    }
                }
                guard let value=try await group.next() else{throw CancellationError()}
                return value
            }
            try ensurePage(url,frames)
            if frames.changed(){report("画面更新 · 丢弃过期判断");continue}
            let action=try stage.parse(output,query:query)
            var point=anchor
            if case let .click(x,y)=action {point=try VisualAction.point(x,y,in:frames.feed.rect)}
            if let point,frames.changed(near:point){report("输入区已变化 · 重新观察");continue}
            if action != .wait {return action}
            report("等待页面正文加载")
            try await Task.sleep(for:.milliseconds(360))
        }
        throw Problem("没有取得稳定画面，已停止。")
    }
    private func confirmPage(_ url:URL,stage:VisualStage,after:Int=0)async throws {
        guard try await decide(url,stage:stage,after:after) == .done else{throw Problem("无法核对页面。")}
        report(goal.query==nil ? "DeepSeek 识别到网站首页":"DeepSeek 已在窗口正文中看到搜索结果")
    }
    private func searchBySight(_ url:URL,query:String,frames:WindowFrames)async throws->Int {
        let feed=frames.feed,pid=app.processIdentifier
        var floor=0
        func verify(_ point:CGPoint,typing:Bool=false,expected:String?=nil)throws {
            try ensurePage(url,frames)
            try verifyPoint(point,feed:feed)
            if typing {
                guard addressField()==nil else{throw Problem("焦点在工具栏，未继续。")}
                if let field=ax.focused {
                    let role=DesktopAX.string(field,"AXRole")
                    guard !["AXSecureTextField","AXButton","AXLink","AXMenuItem"].contains(role),
                          DesktopAX.string(field,"AXSubrole") != "AXSecureTextField" else{throw Problem("焦点不在可用搜索区。")}
                    if let expected,["AXTextArea","AXTextField","AXComboBox"].contains(role),
                       let value=DesktopAX.get(field,"AXValue") as? String,value != expected {
                        throw Problem("辅助功能读取的搜索词与原文不符，未提交。")
                    }
                }
            }
            try ensurePage(url,frames)
        }
        for attempt in 0...2 {
            let action=try await decide(url,stage:.locate,after:floor)
            switch action {
            case .scroll(let n) where attempt<2:
                let point=try VisualAction.point(500,600,in:feed.rect)
                try verify(point)
                floor=feed.current?.serial ?? 0
                Driver.scroll(-n*80,at:point)
                recordScroll?()
                report("视觉滚动 · scroll,\(n)")
                try await Task.sleep(for:.milliseconds(300))
            case let .click(x,y):
                let point=try VisualAction.point(x,y,in:feed.rect)
                try verify(point)
                floor=feed.current?.serial ?? 0
                Driver.click(point)
                mark?(point)
                report("视觉点击 · click,\(x),\(y)")
                guard try await decide(url,stage:.focus(x,y),after:floor,anchor:point) == .type else{throw Problem("搜索框未确认。")}
                try verify(point,typing:true)
                floor=feed.current?.serial ?? 0
                Driver.type(query,to:pid)
                report("输入原始搜索词 · type")
                try await Task.sleep(for:.milliseconds(240))
                guard try await decide(url,stage:.readback,after:floor,anchor:point) == .enter else{throw Problem("搜索词未确认。")}
                try verify(point,typing:true,expected:query)
                floor=feed.current?.serial ?? 0
                Driver.press("回车",to:pid)
                report("视觉回读一致 · 回车")
                return floor
            default:throw Problem("未定位到可用搜索框，已停止。")
            }
        }
        throw Problem("已达到滚动上限。")
    }
    init(_ app:NSRunningApplication,goal:ChromeGoal,visualKey:String?,report:@escaping (String)->Void) {
        self.app=app;self.ax=DesktopAX(app);self.goal=goal;self.report=report;self.visualKey=visualKey
    }
    private func check()throws {
        try ax.check(window)
        try frames?.check()
    }
    private func wait<T>(_ timeout:Double,_ message:String,_ read:()throws->T?)async throws->T {
        let until=timeNow()+timeout
        repeat {
            try check()
            if let item=try read(){return item}
            try await Task.sleep(for:.milliseconds(65))
        } while timeNow()<until
        throw Problem(message)
    }
    // Prefer native application menu actions to global synthetic shortcuts.
    private func shortcut(_ letter:String,fallback:String)throws {
        try check()
        var matches=[AXUIElement]()
        if let bar=DesktopAX.child(ax.root,"AXMenuBar") {
            for item in DesktopAX.children(bar) {
                guard let menu=DesktopAX.children(item).first else{continue}
                for action in DesktopAX.children(menu) {
                    if DesktopAX.string(action,"AXMenuItemCmdChar").lowercased()==letter,
                       DesktopAX.get(action,"AXMenuItemCmdModifiers") as? Int==0,
                       DesktopAX.get(action,"AXEnabled") as? Bool==true {matches.append(action)}
                }
            }
        }
        try check()
        if matches.count==1 {
            guard AXUIElementPerformAction(matches[0],"AXPress" as CFString) == .success else{throw Problem("Chrome 菜单操作失败。")}
        } else {Driver.press(fallback)}
    }
    private func addressField()->AXUIElement? {
        guard let window else{return nil}
        var budget=400
        func walk(_ el:AXUIElement,_ depth:Int,_ toolbar:Bool)->AXUIElement? {
            guard depth<18,budget>0 else{return nil}
            budget-=1
            let role=DesktopAX.string(el,"AXRole")
            if role=="AXWebArea" || role=="AXTabGroup" || role=="AXSheet" || role=="AXDialog" {return nil}
            if toolbar && role=="AXTextField" && DesktopAX.get(el,"AXFocused") as? Bool==true {return el}
            for child in DesktopAX.children(el) {
                if let match=walk(child,depth+1,toolbar || role=="AXToolbar"){return match}
            }
            return nil
        }
        return walk(window,0,false)
    }
    private func page()->(URL,String)? {
        guard let window else{return nil}
        let title=DesktopAX.string(window,"AXTitle").clean
        for root in DesktopAX.children(window) where DesktopAX.string(root,"AXRole")=="AXGroup" {
            if let url=DesktopAX.get(root,"AXURL") as? URL {return (url,title)}
        }
        if let url=URL(string:DesktopAX.string(window,"AXDocument")),url.host != nil {return (url,title)}
        return nil
    }
    private func navigate(_ url:URL,from previous:URL?=nil)async throws {
        try check()
        if let previous,page()?.0 != previous {throw Problem("Chrome 页面已改变，未继续。")}
        if addressField()==nil {try shortcut("l",fallback:"地址栏")}
        let field=try await wait(2,"Chrome 地址栏未聚焦，未输入网址。"){self.addressField()}
        guard let active=addressField(),CFEqual(active,field) else{throw Problem("地址栏焦点已改变。")}
        try check()
        try await Task.sleep(for:.milliseconds(120))
        try check()
        guard let ready=addressField(),CFEqual(ready,field) else{throw Problem("地址栏焦点已改变。")}
        let result=AXUIElementSetAttributeValue(field,"AXValue" as CFString,url.absoluteString as CFString)
        guard result == .success else{throw Problem("Chrome 不允许写入地址栏（\(result.rawValue)）。")}
        let _:Bool=try await wait(2,"地址栏内容与目标不符，未按回车。"){
            guard let current=self.addressField(),CFEqual(field,current) else{return nil}
            let value=DesktopAX.string(current,"AXValue")
            return value==url.absoluteString ? true:nil
        }
        try check()
        if let previous,page()?.0 != previous {throw Problem("页面在输入期间发生变化。")}
        guard let current=addressField(),CFEqual(field,current),DesktopAX.string(current,"AXValue")==url.absoluteString else{throw Problem("地址栏已发生变化。")}
        try check()
        Driver.press("回车",to:app.processIdentifier)
        report("已核对地址栏 · 打开 "+(url.host ?? "目标网站"))
    }
    private func webSearchField()->AXUIElement? {
        guard let window else{return nil}
        var fields=[AXUIElement](),budget=520
        func walk(_ el:AXUIElement,_ depth:Int,_ page:Bool) {
            guard depth<28,budget>0,fields.count<2 else{return}
            budget-=1
            let role=DesktopAX.string(el,"AXRole")
            if ["AXToolbar","AXTabGroup","AXSheet","AXDialog","AXSecureTextField"].contains(role){return}
            if page && ["AXTextField","AXTextArea","AXComboBox"].contains(role) {
                let sub=DesktopAX.string(el,"AXSubrole")
                guard sub != "AXSecureTextField",DesktopAX.get(el,"AXEnabled") as? Bool==true else{return}
                let name=["AXTitle","AXDescription","AXPlaceholderValue"].map{DesktopAX.string(el,$0)}.joined().lowercased()
                if sub=="AXSearchField" || name.contains("搜索") || name.contains("search") ||
                    (goal.engine != nil && DesktopAX.get(el,"AXFocused") as? Bool==true) {fields.append(el)}
                return
            }
            for child in DesktopAX.children(el){walk(child,depth+1,page || role=="AXWebArea")}
        }
        walk(window,0,false)
        return fields.count==1 && budget>0 ? fields[0]:nil
    }
    private func submit(_ query:String,field:AXUIElement,at url:URL)async throws {
        try check()
        guard page()?.0==url,AXUIElementSetAttributeValue(field,"AXFocused" as CFString,kCFBooleanTrue) == .success else{throw Problem("网页搜索框无法聚焦。")}
        func ready()->Bool {
            guard page()?.0==url,let active=ax.focused,CFEqual(active,field),
                  DesktopAX.string(active,"AXSubrole") != "AXSecureTextField" else{return false}
            return true
        }
        let _:Bool=try await wait(1.5,"网页搜索框失去焦点。"){ready() ? true:nil}
        Driver.press("全选");Driver.type(query)
        let _:Bool=try await wait(1.8,"搜索框内容未通过核对，未提交。"){
            ready() && DesktopAX.string(field,"AXValue")==query ? true:nil
        }
        try check()
        guard ready() else{throw Problem("焦点变化，未提交。")}
        Driver.press("回车")
    }
    func run()async throws->URL {
        try check()
        guard app.bundleIdentifier==ChromeGoal.bundle else{throw Problem("目标应用不是 Google Chrome。")}
        let existing=DesktopAX.get(ax.root,"AXWindows") as? [AXUIElement] ?? []
        guard let current=ax.window,existing.contains(where:{CFEqual($0,current)}) else{throw Problem("请先打开一个普通 Chrome 窗口。")}
        let priorIDs=Set(WindowFrames.ids(app.processIdentifier))
        defer{frames?.feed.stop()}
        try shortcut("n",fallback:"新建")
        window=try await wait(3,"未能创建独立 Chrome 窗口，原标签页未改动。"){
            guard let w=self.ax.window,!existing.contains(where:{CFEqual(w,$0)}),
                  DesktopAX.string(w,"AXSubrole")=="AXStandardWindow" else{return nil}
            return w
        }
        report("已新建 Chrome 窗口")
        return try await navigateAndVerify(priorIDs:priorIDs)
    }
    func runBound(_ bound:WindowFrames)async throws->URL {
        guard app.bundleIdentifier==ChromeGoal.bundle,bound.app==app,visualKey != nil else{throw Problem("未绑定 Chrome 视觉窗口。")}
        window=bound.window
        frames=bound
        try check()
        return try await navigateAndVerify(priorIDs:[])
    }
    private func navigateAndVerify(priorIDs:Set<CGWindowID>)async throws->URL {
        try await navigate(goal.home)
        let home:(URL,String)=try await wait(12,"未确认目标网站已加载，请检查网络或浏览器提示。"){
            guard let p=self.page(),self.goal.sameSite(p.0) else{return nil}
            guard !ChromeGoal.blocked(p.1) else{throw Problem("网站显示验证或网络错误，请在 Chrome 中查看。")}
            guard !p.1.isEmpty,!["New Tab","新标签页","新分頁","about:blank"].contains(where:p.1.hasPrefix),
                  p.0.path=="/" || p.0.path.isEmpty else{return nil}
            return p
        }
        report("已打开 "+(home.0.host ?? "网站"))
        if visualKey != nil,let window {
            if frames==nil {
                frames=try WindowFrames(app,window:window,excluding:priorIDs)
                try await frames?.start()
            }
            if goal.query==nil {try await confirmPage(home.0,stage:.homepage);return home.0}
        } else if visualKey != nil {
            throw Problem("无法绑定任务窗口。")
        }
        guard let query=goal.query else{return home.0}
        var floor=0
        if let frames {
            floor=try await searchBySight(home.0,query:query,frames:frames)
        } else if let field=webSearchField() {
            report("通过网页搜索框提交关键词")
            try await submit(query,field:field,at:home.0)
        } else if let results=goal.results {
            report("网页未暴露搜索框 · 使用站点查询网址")
            try await navigate(results,from:home.0)
        } else {throw Problem("未找到可确认的网页搜索框，仅打开了网站。")}
        let result:(URL,String)=try await wait(14,"未核实搜索结果页。请检查 Chrome 中的网络或站点提示。"){
            guard let p=self.page(),p.0 != home.0 else{return nil}
            guard !ChromeGoal.blocked(p.1) else{throw Problem("网站要求验证或显示访问错误，搜索尚未确认。")}
            guard self.goal.verified(p.0,title:p.1) else{return nil}
            return p
        }
        try await Task.sleep(for:.milliseconds(250))
        try check()
        guard let final=page(),goal.verified(final.0,title:final.1) else{throw Problem("结果页再次变化，未确认搜索成功。")}
        if frames != nil {try await confirmPage(final.0,stage:.results,after:floor)}
        try check()
        guard let current=page(),goal.verified(current.0,title:current.1) else{throw Problem("截图核对后页面已改变。")}
        report("已核对网址、查询参数与标题 · "+String(final.1.prefix(84)))
        return result.0
    }
}

extension Session {
    var chromeRoute:Bool {
        !axMode && !appVision && !coordinateMode && ChromeGoal.routes(text,selected:target?.bundleIdentifier==ChromeGoal.bundle)
    }
    func startChrome(quick:Bool=false) {
        guard !busy,chromeRoute else{return}
        guard AXIsProcessTrusted() else{status("请在设置中允许辅助功能。",true);return}
        let goal=text.clean,chosen=target,useModel=ark && !quick && !key.clean.isEmpty,secret=key
        let vision=windowVision
        guard !vision || (useModel && CGPreflightScreenCaptureAccess()) else{status("窗口画面需要模型服务密钥及屏幕录制权限。",true);return}
        guard chosen==nil || chosen?.bundleIdentifier==ChromeGoal.bundle else{status("指令指定 Chrome，请取消其他应用选择或选择 Google Chrome。",true);return}
        gen+=1
        let token=gen,started=timeNow()
        running=true;alert=false
        marker?.orderOut(nil);marker=nil
        status(useModel ? "DeepSeek 正在规划 Chrome 浏览…":"正在准备 Chrome 浏览…")
        operation=Task {
            defer {
                if gen==token {
                    if let monitor {NSEvent.removeMonitor(monitor);self.monitor=nil}
                    windowVision=false;running=false;operation=nil
                }
            }
            let emit:(String)->Void={ [weak self] line in
                guard let self,self.gen==token else{return}
                self.status(line);self.log(Entry(title:line,detail:String(format:"+%.2f s",timeNow()-started)))
            }
            do {
                let plan=try await useModel ? Ark.planChrome(goal,key:secret):ChromeGoal.local(goal)
                try Task.checkCancellation()
                guard gen==token,goal==text.clean else{throw CancellationError()}
                emit((useModel ? "DeepSeek":"本机")+" · Chrome → "+plan.home.host!+(plan.query.map{" → "+$0} ?? ""))
                let app:NSRunningApplication
                if let chosen {app=chosen}
                else if let open=NSRunningApplication.runningApplications(withBundleIdentifier:ChromeGoal.bundle).first {app=open}
                else {
                    guard let url=appURL("Google Chrome") else{throw Problem("未找到 Google Chrome。")}
                    app=try await withCheckedThrowingContinuation { result in
                        NSWorkspace.shared.openApplication(at:url,configuration:.init()){ app,error in
                            if let app {result.resume(returning:app)}
                            else {result.resume(throwing:error ?? Problem("无法打开 Chrome。"))}
                        }
                    }
                }
                try Task.checkCancellation()
                watchOperator(token:token,pointerActions:vision)
                try await activate(app)
                let browser=ChromeBrowser(app,goal:plan,visualKey:vision ? secret:nil,report:emit)
                browser.evidence=chromeEvidence
                browser.mark={ [weak self] point in self?.showMark(point) }
                let result=try await browser.run()
                try Task.checkCancellation()
                guard gen==token else{return}
                emit("Chrome · 已验证"+(plan.query.map{"搜索「"+$0+"」"} ?? "打开网站")+" · "+(result.host ?? ""))
            } catch {
                if gen==token {status(error.localizedDescription,true);log(Entry(title:note,detail:"Chrome",bad:true))}
            }
        }
    }
}
