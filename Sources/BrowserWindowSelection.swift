import AppKit

/// Chromium can put its Find strip ahead of the document at WindowServer layer zero.
/// Never choose a window by largest area: it could belong to another browser task.
enum BrowserWindowSelection {
    static func isStrip(_ item:DiveSurface)->Bool {
        let r=item.rect
        return item.layer==0 && r.width>=160 && r.width<=670 && r.height<=120 && r.width>=r.height*2.5
    }
    static func matches(_ a:CGRect,_ b:CGRect)->Bool {
        abs(a.minX-b.minX)<2 && abs(a.minY-b.minY)<2 && abs(a.width-b.width)<2 && abs(a.height-b.height)<2
    }
    static func document(_ items:[DiveSurface],focused:CGRect,main:CGRect,pageFocus:Bool)->DiveSurface? {
        guard let front=items.first,isStrip(front),pageFocus,matches(focused,main),
              main.width>=front.rect.width+60,main.height>=front.rect.height*3,
              main.insetBy(dx:-2,dy:-2).contains(front.rect),front.rect.minY-main.minY<=200 else{return nil}
        let possible=items.filter{$0.pid==front.pid && $0.layer==0 && matches($0.rect,main)}
        // Don't jump across another panel, sheet or ordinary browser window.
        guard possible.count==1,items.dropFirst().first==possible.first else{return nil}
        return possible.first
    }
    // This is browser chrome, not a webpage ARIA search field. The ancestry
    // proof is shared with the text gate; a page cannot name its input “Find”.
    static func isFindControl(role:String,subrole:String,labels:[String],web:Bool)->Bool {
        guard !web,["AXTextField","AXSearchField","AXComboBox"].contains(role),
              ["","AXSearchField"].contains(subrole) else{return false}
        let names=["find","find in page","find in page field","find on page","search in page",
                   "查找","在页面上查找","在网页上查找","在页面中查找","在网页中查找","在頁面中尋找","在網頁中尋找","尋找"]
        return labels.contains{names.contains($0.trimmingCharacters(in:.whitespacesAndNewlines).lowercased())}
    }
    @MainActor static func isFindField(_ field:AXUIElement,in window:AXUIElement,pid:pid_t)->Bool {
        var actual:pid_t=0
        guard AXUIElementGetPid(field,&actual) == .success,actual==pid,
              let owner=DesktopAX.child(field,"AXWindow"),CFEqual(owner,window),
              isFindControl(role:DesktopAX.string(field,"AXRole"),subrole:DesktopAX.string(field,"AXSubrole"),
                            labels:["AXTitle","AXDescription","AXPlaceholderValue","AXHelp"].map{DesktopAX.string(field,$0)},web:false),
              DesktopAX.get(field,"AXProtectedContent") as? Bool != true else{return false}
        var node=field
        for _ in 0..<32 {
            guard let parent=DesktopAX.child(node,"AXParent"),AXUIElementGetPid(parent,&actual) == .success,actual==pid else{return false}
            if CFEqual(parent,window){return true}
            if DesktopAX.string(parent,"AXRole")=="AXWebArea" || DesktopAX.get(parent,"AXModal") as? Bool==true {return false}
            node=parent
        }
        return false
    }
    @MainActor static func findStrip(for surface:DiveSurface,app:NSRunningApplication,field:AXUIElement)->DiveSurface? {
        guard ["com.microsoft.edgemac","com.google.chrome"].contains(app.bundleIdentifier?.lowercased() ?? ""),
              app.isActive,surface.pid==app.processIdentifier else{return nil}
        let ax=DesktopAX(app),items=DiveSurface.visible(app,panels:true)
        guard let window=ax.window,let main=DesktopAX.child(ax.root,"AXMainWindow"),CFEqual(window,main),
              let focused=ax.focused,CFEqual(focused,field),let owner=DesktopAX.child(field,"AXWindow"),
              isFindField(field,in:owner,pid:surface.pid),
              DesktopAX.string(owner,"AXRole")=="AXWindow",DesktopAX.get(owner,"AXModal") as? Bool != true,
              DesktopAX.get(window,"AXModal") as? Bool != true,
              let rect=try? ClickMap.rect(window),matches(rect,surface.rect),
              document(items,focused:rect,main:rect,pageFocus:true)==surface,
              let strip=items.first,let fieldRect=try? ClickMap.rect(field),strip.rect.insetBy(dx:-1,dy:-1).contains(fieldRect) else{return nil}
        // Chromium's AXFocusedWindow stays on the document, while AXWindow on
        // the Find field may be the separate native strip. Prove both mappings.
        if !CFEqual(owner,window) {
            guard let ownerRect=try? ClickMap.rect(owner),matches(ownerRect,strip.rect),
                  WindowFrames.ids(surface.pid,matching:ownerRect)==[strip.id] else{return nil}
        }
        return strip
    }
    @MainActor static func initial(_ items:[DiveSurface],app:NSRunningApplication)throws->DiveSurface {
        guard let first=items.first else{throw Problem("没有可采集的目标窗口。")}
        guard ["com.microsoft.edgemac","com.google.chrome"].contains(app.bundleIdentifier?.lowercased() ?? ""),isStrip(first) else{return first}
        let blocked=DiveReview(message:"请关闭浏览器的页内查找栏或浮层，点一下网页正文后重试。")
        let ax=DesktopAX(app)
        guard let focused=ax.window,let main=DesktopAX.child(ax.root,"AXMainWindow"),CFEqual(focused,main),
              DesktopAX.string(main,"AXSubrole")=="AXStandardWindow",
              DesktopAX.get(main,"AXModal") as? Bool != true,
              let fr=try? ClickMap.rect(focused),let mr=try? ClickMap.rect(main) else{throw blocked}
        if matches(first.rect,fr){return first} // a real, focused small document window
        guard let field=ax.focused,let owner=DesktopAX.child(field,"AXWindow") else{throw blocked}
        let findFocus=isFindField(field,in:owner,pid:app.processIdentifier)
        guard CFEqual(owner,main) || findFocus else{throw blocked}
        // A verified browser Find field belongs to this same document even
        // when Chromium draws it in a separate layer-zero strip. Text dispatch
        // still revalidates the field and hit-tests its actual strip separately.
        var node:AXUIElement?=field, pageFocus=false
        for _ in 0..<24 {
            guard let element=node,!CFEqual(element,main) else{break}
            if DesktopAX.string(element,"AXRole")=="AXWebArea" {pageFocus=true;break}
            node=DesktopAX.child(element,"AXParent")
        }
        guard let doc=document(items,focused:fr,main:mr,pageFocus:pageFocus || findFocus) else{throw blocked}
        if findFocus {
            guard findStrip(for:doc,app:app,field:field)==first else{throw blocked}
        }
        return doc
    }

    static func verify()throws {
        let bad=Problem("浏览器主窗口选择回归失败")
        func surface(_ id:CGWindowID,_ x:CGFloat,_ y:CGFloat,_ w:CGFloat,_ h:CGFloat)throws->DiveSurface {
            let bounds:[String:CGFloat]=["X":x,"Y":y,"Width":w,"Height":h]
            guard let value=DiveSurface([kCGWindowOwnerPID as String:pid_t(12),kCGWindowNumber as String:id,
                kCGWindowLayer as String:0,kCGWindowBounds as String:bounds]) else{throw bad}
            return value
        }
        let strip=try surface(1,852,109,333,76),main=try surface(2,0,33,1470,876)
        let other=try surface(3,0,33,1470,876),sheet=try surface(4,220,90,540,360)
        func selected(_ windows:[DiveSurface],page:Bool=true)->DiveSurface? {
            document(windows,focused:main.rect,main:main.rect,pageFocus:page)
        }
        guard selected([strip,main])==main,selected([strip,main],page:false)==nil,
              selected([strip,main,other])==nil,selected([strip,sheet,main])==nil,
              selected([sheet,main])==nil,selected([strip])==nil,
              selected([try surface(5,200,510,333,76),main])==nil,
              document([strip,main],focused:sheet.rect,main:main.rect,pageFocus:true)==nil else{throw bad}
        guard isFindControl(role:"AXTextField",subrole:"",labels:["Find in page"],web:false),
              isFindControl(role:"AXTextField",subrole:"",labels:["在页面上查找"],web:false),
              !isFindControl(role:"AXTextField",subrole:"",labels:["Find in page"],web:true),
              !isFindControl(role:"AXTextField",subrole:"AXSecureTextField",labels:["Find"],web:false),
              !isFindControl(role:"AXButton",subrole:"",labels:["Find"],web:false),
              !isFindControl(role:"AXTextField",subrole:"",labels:["Search messages"],web:false) else{throw bad}
        print("BROWSER WINDOW PASS · bound document / verified chrome Find / web impersonation / ambiguity and sheets")
    }
}
