import AppKit

/// Value-only snapshot. No AX handles, field values, clipboard, URLs, or AX actions.
struct DualControl:Equatable {
    let label:String,role:String,box:CGRect // unit coordinates in the pinned capture
    var group="",source="ax",identity=""
    var emptyEditor:Bool? // local-only evidence; never sent to the planner
    var center:CGPoint {CGPoint(x:box.midX,y:box.midY)}
    var click:DiveAction? {
        try? DiveAction("click,\(Int((box.midX*1000).rounded())),\(Int((box.midY*1000).rounded()))",goal:"")
    }
    func covers(_ action:DiveAction)->Bool {
        guard action.verb == .click,action.args.count==2,let x=Double(action.args[0]),let y=Double(action.args[1]) else{return false}
        return box.contains(CGPoint(x:x/1000,y:y/1000))
    }
    // Restrict what may race or retry, without requiring the goal to quote a UI label.
    private static func reversible(_ text:String)->Bool {
        SpokenCommand.safeLabel(text) && text.range(of:#"重新开始|重置|从头开始|创建|新建|预[订定]|预约|安排会议|发起|添加|收藏|点赞|关注|切换开关|执行|运行|启动|开启|关闭|清空|注销|退出|结算|报名|拒绝|\b(restart|reset|start over|create|book|schedule|reserve|start|run|execute|add|subscribe|follow|like|toggle|unsubscribe|order|transfer|decline|reject|sign out|log out)\b"#,options:[.regularExpression,.caseInsensitive])==nil
    }
    static func navigation(_ goal:String)->Bool {
        guard !TaskMemory.sensitive(goal),reversible(goal),
              goal.range(of:#"不要|禁止|别点|勿|只读|画笔|圈出|标注|取消|登出|退出|\b(do not|don't|never|avoid|without|mark|draw|annotate|sign out)\b"#,options:[.regularExpression,.caseInsensitive])==nil else{return false}
        return goal.range(of:#"打开|进入|点击|查看|浏览|切换|选中|找到|搜索|查找|访问|跳转|展开|聚焦|定位到|查一下|搜一下|看看|\b(open|visit|go to|click|show|view|find|search|browse|select|navigate|expand|switch|focus|look up)\b"#,options:[.regularExpression,.caseInsensitive]) != nil
    }
    var focusOnly:Bool {Self.editorRoles.contains(role)}
    static let editorRoles:Set<String>=["AXTextField","AXTextArea"]
    func canAssistInput(_ goal:String)->Bool {
        guard focusOnly,emptyEditor==true,Self.eligible(label),Self.reversible(label),
              group.isEmpty || Self.eligible(group),!TaskMemory.sensitive(goal),Self.reversible(goal) else{return false}
        return goal.range(of:#"输入|填写|填入|键入|写入|搜索|查找|搜一下|粘贴|\b(type|fill|enter|paste|search|find)\b"#,
                          options:[.regularExpression,.caseInsensitive]) != nil
    }

    // A second model can rescue a slightly off-edge literal fill. It cannot
    // choose text, move between fields, or override an interior caret choice.
    func alignedFill(_ action:DiveAction,goal:String,on surface:DiveSurface,among controls:[DualControl])->DiveAction? {
        guard action.writesAtPoint,!action.generated,canAssistInput(goal),
              let text=action.inputText,goal.localizedCaseInsensitiveContains(text),
              let x=Double(action.args[0]),let y=Double(action.args[1]),
              surface.rect.width>0,surface.rect.height>0 else{return nil}
        let point=CGPoint(x:x/1000,y:y/1000)
        let dx=4/surface.rect.width,dy=4/surface.rect.height
        guard box.width>=dx*4,box.height>=dy*3,
              box.insetBy(dx:-dx,dy:-dy).contains(point),
              !box.insetBy(dx:dx,dy:dy).contains(point),
              controls.filter({$0.box.insetBy(dx:-dx,dy:-dy).contains(point)})==[self],
              controls.filter({$0.box.contains(center)})==[self],
              let click,let fill=try? DiveAction("fill,"+click.args.joined(separator:",")+","+text,goal:goal),
              fill.inputText==text,!fill.generated else{return nil}
        return fill
    }
    func canLead(_ goal:String)->Bool {
        Self.navigation(goal) && Self.roles.contains(role) && Self.eligible(label) && Self.reversible(label)
            && (group.isEmpty || Self.eligible(group))
    }
    static let roles:Set<String>=["AXButton","AXLink","AXTextField","AXTextArea","AXTab","AXPopUpButton","AXMenuButton"]
    static func eligible(_ label:String)->Bool {
        (2...64).contains(label.count) && label.rangeOfCharacter(from:.controlCharacters)==nil &&
        !label.contains("://") && !label.hasPrefix("/") && !label.hasPrefix("~") &&
        !TaskMemory.sensitive(label) && JevGrounding.permitted(goal:"navigate",label:label)
    }
    func contains(_ word:Word)->Bool {
        box.contains(CGPoint(x:word.box.midX,y:word.box.midY))
    }
}

/// AX IPC may hang behind a busy app. Run on a worker and never await it on
/// the vision critical path. Only send named, visible, enabled controls.
enum DualControls {
    private static func get(_ node:AXUIElement,_ key:String)->CFTypeRef? {
        var v:CFTypeRef?
        AXUIElementCopyAttributeValue(node,key as CFString,&v)
        return v
    }
    private static func element(_ node:AXUIElement,_ key:String)->AXUIElement? {
        guard let v=get(node,key),CFGetTypeID(v)==AXUIElementGetTypeID() else{return nil}
        return (v as! AXUIElement)
    }
    private static func bounds(_ node:AXUIElement)->CGRect? {
        guard let p=get(node,"AXPosition"),let s=get(node,"AXSize"),
              CFGetTypeID(p)==AXValueGetTypeID(),CFGetTypeID(s)==AXValueGetTypeID() else{return nil}
        var pt=CGPoint.zero,sz=CGSize.zero
        guard AXValueGetValue(p as! AXValue,.cgPoint,&pt),AXValueGetValue(s as! AXValue,.cgSize,&sz),
              pt.x.isFinite,pt.y.isFinite,sz.width.isFinite,sz.height.isFinite,sz.width>0,sz.height>0 else{return nil}
        return CGRect(origin:pt,size:sz)
    }
    // Browser-only calibration. Ask AX for geometry, never title or contents.
    // Ignore nested frame bounds and require an ancestor chain to the pinned window.
    static func webArea(_ surface:DiveSurface)->CGRect? {
        guard !Task.isCancelled,surface.layer==0 else{return nil}
        let app=AXUIElementCreateApplication(surface.pid),r=surface.rect
        let until=timeNow()+0.09
        AXUIElementSetMessagingTimeout(app,0.025)
        guard let window=element(app,"AXFocusedWindow"),let rect=bounds(window),surface.matches(rect) else{return nil}
        var current:AXUIElement?,outer:CGRect?
        guard AXUIElementCopyElementAtPosition(app,Float(r.midX),Float(r.midY),&current) == .success else{return nil}
        for _ in 0..<48 {
            guard let node=current,timeNow()<until,!Task.isCancelled else{return nil}
            if CFEqual(window,node) {
                guard let live=element(app,"AXFocusedWindow"),CFEqual(live,window),
                      let now=bounds(live),surface.matches(now) else{return nil}
                return outer
            }
            AXUIElementSetMessagingTimeout(node,0.015)
            guard let role=get(node,"AXRole") as? String else{return nil}
            if role=="AXWebArea" {outer=bounds(node)}
            if role=="AXWindow" || role=="AXSheet" || role=="AXDialog" {return nil}
            current=element(node,"AXParent")
        }
        return nil
    }
    private static func control(_ node:AXUIElement,_ window:AXUIElement,_ rect:CGRect,_ role:String)->DualControl? {
        guard DualControl.roles.contains(role),get(node,"AXEnabled") as? Bool==true,
              let parent=element(node,"AXWindow"),CFEqual(parent,window),
              let box=bounds(node),rect.contains(box),box.width>=8,box.height>=8,box.height<rect.height*0.45 else{return nil}
        // Focus can be invisible in the pixel diff. Never offer an already focused field.
        if DualControl.editorRoles.contains(role) {
            guard get(node,"AXFocused") as? Bool != true,get(node,"AXEditable") as? Bool != false else{return nil}
        }
        let sub=get(node,"AXSubrole") as? String ?? ""
        guard !["AXSecureTextField","AXPasswordField","AXCloseButton","AXMinimizeButton","AXZoomButton","AXFullScreenButton"].contains(sub) else{return nil}
        let emptyEditor=DualControl.editorRoles.contains(role) ? (get(node,"AXNumberOfCharacters") as? Int).map{$0==0}:nil
        let label:String
        if role=="AXTextArea" {
            label=(get(node,"AXPlaceholderValue") as? String ?? "").clean
        }else{
            let title=(get(node,"AXTitle") as? String ?? "").clean
            label=title.isEmpty ? (get(node,"AXDescription") as? String ?? "").clean:title
        }
        guard DualControl.eligible(label) else{return nil}
        return DualControl(label:label,role:role,box:CGRect(x:(box.minX-rect.minX)/rect.width,
            y:(box.minY-rect.minY)/rect.height,width:box.width/rect.width,height:box.height/rect.height),emptyEditor:emptyEditor)
    }
    // Keep the nearest semantic group in memory. Never fetch AXValue,
    // editable contents, URLs or the underlying AX object in a model request.
    static func scan(_ surface:DiveSurface,context:Bool=false,pageOnly:Bool=false)->[DualControl] {
        let end=timeNow()+0.24
        let root=AXUIElementCreateApplication(surface.pid)
        AXUIElementSetMessagingTimeout(root,0.06)
        guard let win=element(root,"AXFocusedWindow"),let rect=bounds(win),surface.matches(rect),
              get(win,"AXRole") as? String=="AXWindow",get(win,"AXMinimized") as? Bool != true else{return []}
        var list=[DualControl](),groups=[Int:String]()
        var queue:[(AXUIElement,Int,Bool)]=[(win,0,false)],index=0,parents=[Int]()
        while index<queue.count && list.count<96 && timeNow()<end && !Task.isCancelled {
            let (node,parent,insidePage)=queue[index];index+=1
            AXUIElementSetMessagingTimeout(node,0.025)
            guard let role=get(node,"AXRole") as? String,get(node,"AXHidden") as? Bool != true else{continue}
            if ["AXSecureTextField","AXImage","AXSheet","AXDialog","AXPasswordField"].contains(role){continue}
            let web=insidePage || role=="AXWebArea"
            if pageOnly && !web && browserRoles.contains(role) {continue}
            if DualControl.roles.contains(role) {
                if pageOnly && !web {continue}
                if let item=control(node,win,surface.rect,role) {list.append(item);parents.append(parent)}
                continue
            }
            var group=parent
            if context && (!pageOnly || web) {
                let grouping=["AXRow","AXGroup","AXListItem","AXArticle","AXCell","AXToolbar"].contains(role)
                if grouping {group=index}
                if grouping || role=="AXHeading" || (role=="AXStaticText" && group>0 && groups[group]==nil),
                   let frame=bounds(node),rect.contains(frame),
                   let name=(get(node,"AXTitle") as? String ?? get(node,"AXDescription") as? String)?.clean,
                   DualControl.eligible(name) {groups[group]=name}
            }
            if role=="AXStaticText" {continue}
            let left=640-queue.count
            if left>0 {
                var values:CFArray?
                if AXUIElementCopyAttributeValues(node,"AXChildren" as CFString,0,min(96,left),&values) == .success,
                   let children=values as? [AXUIElement] {queue+=children.map{($0,group,web)}}
            }
        }
        guard !Task.isCancelled,let current=element(root,"AXFocusedWindow"),CFEqual(current,win) else{return []}
        for i in list.indices {
            if let title=groups[parents[i]],title != list[i].label {list[i].group=title}
        }
        return list
    }
    private static let browserRoles:Set<String>=["AXToolbar","AXTabGroup","AXTab","AXMenuBar"]
    static func isBrowserUI(_ roles:[String])->Bool {
        !roles.contains("AXWebArea") && !browserRoles.isDisjoint(with:roles)
    }
    // Veto a known browser control, never require a web accessibility tree for vision.
    static func browserUI(_ action:DiveAction,on surface:DiveSurface)->Bool {
        guard action.args.count>=2,let x=Double(action.args[0]),let y=Double(action.args[1]) else{return false}
        let root=AXUIElementCreateApplication(surface.pid)
        AXUIElementSetMessagingTimeout(root,0.035)
        var node:AXUIElement?
        guard AXUIElementCopyElementAtPosition(root,Float(surface.rect.minX+x*surface.rect.width/1000),
            Float(surface.rect.minY+y*surface.rect.height/1000),&node) == .success else{return false}
        var roles=[String]()
        let deadline=timeNow()+0.035
        for _ in 0..<18 {
            guard let current=node,timeNow()<deadline,!Task.isCancelled else{break}
            AXUIElementSetMessagingTimeout(current,0.02)
            guard let role=get(current,"AXRole") as? String else{break}
            roles.append(role)
            if role=="AXWebArea" || role=="AXWindow" {break}
            node=element(current,"AXParent")
        }
        return isBrowserUI(roles)
    }

    static func hit(_ item:DualControl,on surface:DiveSurface)->Bool {
        if item.source=="dom" {return ChromeStructure.scan(surface).contains(item)}
        if !item.group.isEmpty && !scan(surface,context:true).contains(item) {return false}
        let root=AXUIElementCreateApplication(surface.pid)
        AXUIElementSetMessagingTimeout(root,0.06)
        guard let win=element(root,"AXFocusedWindow"),let rect=bounds(win),surface.matches(rect) else{return false}
        let x=Float(surface.rect.minX+item.box.midX*surface.rect.width)
        let y=Float(surface.rect.minY+item.box.midY*surface.rect.height)
        var node:AXUIElement?
        guard AXUIElementCopyElementAtPosition(root,x,y,&node) == .success else{return false}
        for _ in 0..<4 {
            guard let n=node,!Task.isCancelled else{return false}
            AXUIElementSetMessagingTimeout(n,0.04)
            if let role=get(n,"AXRole") as? String,DualControl.roles.contains(role) {
                guard let live=control(n,win,surface.rect,role) else{return false}
                return live.label==item.label && live.role==item.role && live.box==item.box && live.emptyEditor==item.emptyEditor
            }
            node=element(n,"AXParent")
        }
        return false
    }
}

extension DualControls {
    static func focus(_ surface:DiveSurface,browser:Bool)->EditorFocus? {
        let root=AXUIElementCreateApplication(surface.pid)
        AXUIElementSetMessagingTimeout(root,0.045)
        guard let w=element(root,"AXFocusedWindow"),let rect=bounds(w),surface.matches(rect),
              let e=element(root,"AXFocusedUIElement") else{return nil}
        AXUIElementSetMessagingTimeout(e,0.035)
        guard let role=get(e,"AXRole") as? String,["AXTextField","AXTextArea"].contains(role),
              let window=element(e,"AXWindow"),CFEqual(w,window),
              get(e,"AXEnabled") as? Bool==true,get(e,"AXFocused") as? Bool==true,
              get(e,"AXEditable") as? Bool != false,
              !["AXSecureTextField","AXPasswordField"].contains(get(e,"AXSubrole") as? String ?? ""),
              let b=bounds(e),rect.intersects(b) else{return nil}
        // Exclude the browser's own address bar, find bar and toolbar fields.
        if browser {
            var cursor=e,web=false
            for _ in 0..<32 {
                guard let p=element(cursor,"AXParent") else{break}
                if get(p,"AXRole") as? String=="AXWebArea" {web=true;break}
                if CFEqual(p,w) {break}
                cursor=p
            }
            guard web else{return nil}
        }
        var writable=DarwinBoolean(false)
        let canSet=AXUIElementIsAttributeSettable(e,"AXValue" as CFString,&writable) == .success && writable.boolValue
        guard canSet || get(e,"AXEditable") as? Bool==true else{return nil}
        // Search focus can direct literal input, never authorize an original draft.
        let search=get(e,"AXSubrole") as? String=="AXSearchField"
        let n=search ? nil:get(e,"AXNumberOfCharacters") as? Int
        let box=CGRect(x:(b.minX-rect.minX)*1000/rect.width,y:(b.minY-rect.minY)*1000/rect.height,
                       width:b.width*1000/rect.width,height:b.height*1000/rect.height)
        return EditorFocus(surface:surface,box:box,empty:n.map{$0==0},element:e)
    }
}
