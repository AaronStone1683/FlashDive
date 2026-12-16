import AppKit

/// Use a native button only when the foreground, full search and hit test agree.
extension DesktopAX {
    static func point(_ node:AXUIElement)->CGPoint? {
        guard let a=get(node,"AXPosition"),let b=get(node,"AXSize"),
              CFGetTypeID(a)==AXValueGetTypeID(),CFGetTypeID(b)==AXValueGetTypeID() else{return nil}
        var pos=CGPoint.zero,size=CGSize.zero
        guard AXValueGetValue(a as! AXValue,.cgPoint,&pos),AXValueGetValue(b as! AXValue,.cgSize,&size),
              size.width>0,size.height>0 else{return nil}
        return CGPoint(x:pos.x+size.width/2,y:pos.y+size.height/2)
    }
    private static func matches(_ item:AXUIElement,_ label:String)->Bool {
        let title=string(item,"AXTitle").clean
        return (title.isEmpty ? string(item,"AXDescription").clean:title)==label.clean
    }
    func native(_ label:String,press shouldPress:Bool,in pinned:AXUIElement?=nil,expected:ControlSnapshot.Control?=nil)throws->CGPoint? {
        try check(pinned)
        guard let w=window else{return nil}
        var hits=[AXUIElement]()
        var count=0,partial=false
        let until=timeNow()+0.060
        func walk(_ item:AXUIElement,_ depth:Int) {
            if partial || hits.count>1 || Task.isCancelled{return}
            count+=1
            guard count<=220,depth<15,timeNow()<until else{partial=true;return}
            let role=Self.string(item,"AXRole")
            if role=="AXButton" || role=="AXRadioButton" {
                if Self.matches(item,label){hits.append(item)}
                return
            }
            if ["AXStaticText","AXTextArea","AXTextField","AXImage"].contains(role){return}
            if ["AXWebArea","AXBrowser"].contains(role){partial=true;return}
            for child in Self.children(item){walk(child,depth+1)}
        }
        walk(w,0)
        try check(w)
        guard hits.count<2 else{throw Problem("有多个同名控件，已停止。")}
        guard let item=hits.first else{return nil}
        guard !partial else{throw Problem("无法确认控件唯一性，已停止。")}
        guard Self.get(item,"AXEnabled") as? Bool==true,let p=Self.point(item),
              let parent=Self.child(item,"AXWindow"),CFEqual(w,parent) else{throw Problem("控件不可用。")}
        if let expected, !CFEqual(expected.element,item) || expected.center != p {return nil}
        var hit:AXUIElement?
        guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(),Float(p.x),Float(p.y),&hit) == .success else{throw Problem("无法验证控件位置。")}
        for _ in 0..<4 {
            guard let current=hit,!CFEqual(current,item) else{break}
            hit=Self.child(current,"AXParent")
        }
        guard let hit,CFEqual(hit,item),Self.matches(item,label),Self.point(item)==p else{throw Problem("控件已被遮挡或位置发生变化，未操作。")}
        try check(w)
        if shouldPress {try press(item,in:w)}
        return p
    }
}

enum SettingsPane:String,CaseIterable {
    case displays="显示器",sound="声音",appearance="外观",wallpaper="墙纸"
    var name:String {
        switch self {case .displays:return "Displays";case .sound:return "Sound";case .appearance:return "Appearance";case .wallpaper:return "Wallpaper"}
    }
    static func parse(_ value:String)->SettingsPane? {
        for pane in allCases {
            let pattern="^(?:请|帮我|请帮我)?(?:打开|进入|前往)?系统设置[，,里的中]*(?:找到|进入|查看|打开|前往|定位到)?"+pane.rawValue+"(?:设置)?(?:页面|面板|页)?[。！!]?$"
            if value.folded.range(of:pattern,options:.regularExpression) != nil{return pane}
        }
        return nil
    }
    @MainActor func open()async throws {
        try Task.checkCancellation()
        guard let url=URL(string:"x-apple.systempreferences:com.apple."+name+"-Settings.extension"),
              NSWorkspace.shared.open(url) else{throw Problem("无法打开系统设置。")}
        let deadline=timeNow()+6
        var entered=false
        while timeNow()<deadline {
            try Task.checkCancellation()
            if let app=NSWorkspace.shared.frontmostApplication,app.bundleIdentifier=="com.apple.systempreferences" {
                entered=true
                let ax=DesktopAX(app)
                if let w=ax.window,[name,rawValue].contains(DesktopAX.string(w,"AXTitle")) {
                    try ax.check(w)
                    return
                }
            }else if entered {throw Problem("系统设置失去焦点，已停止。")}
            try await Task.sleep(for:.milliseconds(40))
        }
        throw Problem("未能确认系统设置页面标题。")
    }
}
