import AppKit

/// A narrow research-mode duplicate-check exemption, NOT dispatch authorization.
/// Call assess with the resolved coordinate click, immediately before BOTH
/// duplicate checks. mayRepeat may bypass those checks only; keep normal surface
/// validation, authorization, text gates and the total task budget. A nil reason
/// is not authorization. Unknowns retain old protection and bounded replanning.
///
/// Read-only, no AXValue/selected text, focus changes, events or network requests.
/// AX/ARIA and HTTP GET are not a side-effect proof: script handlers, redirects
/// and server behavior remain outside this helper's visibility.
@MainActor enum DiveClickSafety {
    private typealias AX = DesktopAX

    struct Assessment {
        let mayRepeat:Bool
        /// Closed-vocabulary reason, never webpage text or an instruction.
        let blockReason:String?
    }
    static func mayRepeat(_ action:DiveAction,app:NSRunningApplication,state:DiveObservation)->Bool {
        assess(action,app:app,state:state).mayRepeat
    }
    static func rejection(_ action:DiveAction,app:NSRunningApplication,state:DiveObservation)->String? {
        assess(action,app:app,state:state).blockReason
    }
    /// Prefer this when both decisions are needed: one bounded AX parent walk.
    /// No cache: do not carry an exemption to a later observation/dispatch.
    static func assess(_ action:DiveAction,app:NSRunningApplication,state:DiveObservation)->Assessment {
        let unknown=Assessment(mayRepeat:false,blockReason:nil)
        let surface=state.surface,pid=app.processIdentifier
        guard isBrowser(app.bundleIdentifier ?? ""),surface.pid==pid,pid>0,surface.layer==0,
              let point=clickPoint(action,in:state.rect,single:false),action.args.last != "right",
              (try? DiveWindows.foreground(app)) != nil,
              (try? surface.verify(point)) != nil else{return unknown}
        // Do not instantiate DesktopAX: its initializer sets an AX timeout.
        let root=AXUIElementCreateApplication(pid)
        guard let window=AX.child(root,"AXFocusedWindow"),owns(window,pid),
              let frame=try? ClickMap.rect(window),matches(frame,surface.rect),
              WindowFrames.ids(pid,matching:frame)==[surface.id],
              let hit=hitTest(point) else{return unknown}
        var elements=[AXUIElement](),nodes=[Node](),cursor:AXUIElement?=hit
        for _ in 0..<32 {
            guard let element=cursor,!elements.contains(where:{CFEqual($0,element)}),owns(element,pid) else{return unknown}
            let isWindow=CFEqual(element,window)
            guard isWindow || AX.child(element,"AXWindow").map({CFEqual($0,window)})==true else{return unknown}
            elements.append(element)
            nodes.append(readNode(element,pid:pid))
            if isWindow {break}
            cursor=AX.child(element,"AXParent")
        }
        guard let last=elements.last,CFEqual(last,window) else{return unknown}
        // A radio role alone could be a form choice. Require actual membership
        // in the enclosing AXTabGroup's tabs, not a name/role-description hint.
        for index in nodes.indices where nodes[index].role=="AXTabGroup" {
            if let tabs=AX.get(elements[index],"AXTabs") as? [AXUIElement] {
                nodes[index].tabs=Set(elements.indices.filter { child in
                    child<index && tabs.contains(where:{CFEqual($0,elements[child])})
                })
            }
        }
        let evidence=Evidence(bundle:app.bundleIdentifier ?? "",appPID:pid,surfacePID:surface.pid,
                              surfaceID:surface.id,windowIDs:WindowFrames.ids(pid,matching:frame),
                              frameMatches:matches(frame,surface.rect),nodes:nodes)
        guard (try? DiveWindows.foreground(app)) != nil,
              (try? surface.verify(point)) != nil,
              let current=AX.child(root,"AXFocusedWindow"),CFEqual(current,window),
              let currentFrame=try? ClickMap.rect(window),matches(currentFrame,surface.rect),
              WindowFrames.ids(pid,matching:currentFrame)==[surface.id],
              let again=hitTest(point),CFEqual(again,hit),owns(again,pid) else{return unknown}
        return assessment(evidence,single:clickPoint(action,in:state.rect) != nil)
    }

    private static func clickPoint(_ action:DiveAction,in rect:CGRect,single:Bool=true)->CGPoint? {
        guard action.verb == .click,action.args.count==2 || action.args.count==3,
              action.args.count==2 || (single ? action.args[2]=="left":["left","right","double"].contains(action.args[2])),
              let x=Int(action.args[0]),let y=Int(action.args[1]),
              (0...1000).contains(x),(0...1000).contains(y) else{return nil}
        // Exactly the dispatcher's normalized-coordinate conversion and margins.
        return try? WindowAction.point(x,y,in:rect)
    }
    private static func owns(_ node:AXUIElement,_ pid:pid_t)->Bool {
        var actual:pid_t=0
        return AXUIElementGetPid(node,&actual) == .success && actual==pid
    }
    private static func hitTest(_ point:CGPoint)->AXUIElement? {
        var hit:AXUIElement?
        return AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(),Float(point.x),Float(point.y),&hit) == .success ? hit:nil
    }
    private static func matches(_ a:CGRect,_ b:CGRect)->Bool {
        abs(a.minX-b.minX)<2 && abs(a.minY-b.minY)<2 && abs(a.width-b.width)<2 && abs(a.height-b.height)<2
    }
    private static func isBrowser(_ bundle:String)->Bool {
        ["com.apple.safari","com.google.chrome","com.microsoft.edgemac"].contains(bundle.lowercased())
    }

    // Facts only. The same classifier below is exercised without AX in verify().
    private struct Node {
        var pid:pid_t
        var role:String
        var sameWindow=true
        var subrole="",aria="",identifier=""
        var names=[String]()
        var enabled:Bool?=nil
        var modal=false,protected=false,readOnly=false,multiline=false
        var editable=false // IsAttributeSettable only; never fetch AXValue.
        var actions:[String]?=nil
        var url:String?=nil
        var tabs=Set<Int>()
    }
    private struct Evidence {
        var bundle:String
        var appPID:pid_t,surfacePID:pid_t
        var surfaceID:CGWindowID
        var windowIDs:[CGWindowID]
        var frameMatches:Bool
        var nodes:[Node] // actual hit first, verified focused AXWindow last
    }
    private static func readNode(_ element:AXUIElement,pid:pid_t)->Node {
        let role=AX.string(element,"AXRole")
        var node=Node(pid:pid,role:role)
        node.subrole=AX.string(element,"AXSubrole")
        node.aria=normalized(AX.string(element,"AXARIARole"))
        node.enabled=AX.get(element,"AXEnabled") as? Bool
        node.modal=AX.get(element,"AXModal") as? Bool==true
        node.protected=AX.get(element,"AXProtectedContent") as? Bool==true
        node.readOnly=AX.get(element,"AXReadOnly") as? Bool==true
        node.multiline=AX.get(element,"AXMultiline") as? Bool==true
        if ["AXTextField","AXSearchField","AXComboBox","AXLink","AXRadioButton","AXButton"].contains(role) {
            node.names=["AXTitle","AXDescription","AXPlaceholderValue"].map {AX.string(element,$0)}
            node.identifier=AX.string(element,"AXIdentifier")
        }
        if ["AXTextField","AXSearchField","AXComboBox"].contains(role) {
            var writable:DarwinBoolean=false
            node.editable=AXUIElementIsAttributeSettable(element,"AXValue" as CFString,&writable) == .success && writable.boolValue
        }
        if role=="AXLink" || role=="AXWebArea" {
            let raw=AX.get(element,"AXURL")
            node.url=(raw as? URL)?.absoluteString ?? (raw as? String)
        }
        if role=="AXStaticText" || role=="AXImage" {
            var names:CFArray?
            if AXUIElementCopyActionNames(element,&names) == .success {node.actions=names as? [String]}
        }
        return node
    }

    private static func bound(_ e:Evidence)->Bool {
        isBrowser(e.bundle) && e.appPID>0 && e.appPID==e.surfacePID && e.surfaceID>0 &&
        e.windowIDs==[e.surfaceID] && e.frameMatches && (2...32).contains(e.nodes.count) &&
        e.nodes.allSatisfy({$0.pid==e.appPID && $0.sameWindow}) && e.nodes.last?.role=="AXWindow"
    }
    private static func targetIndex(_ nodes:[Node])->Int? {
        var index=0
        // Never climb past an actionable child (especially a tab close button).
        while index<min(2,nodes.count),["AXStaticText","AXImage"].contains(nodes[index].role) {
            guard let actions=nodes[index].actions,actions.allSatisfy({["AXShowMenu","AXScrollToVisible"].contains($0)}) else{return nil}
            index+=1
        }
        return index<nodes.count-1 ? index:nil
    }
    private static func assessment(_ e:Evidence,single:Bool=true)->Assessment {
        guard bound(e),let index=targetIndex(e.nodes) else{return Assessment(mayRepeat:false,blockReason:nil)}
        let target=e.nodes[index]
        var reason:String?
        if target.enabled==true {
            if target.role=="AXButton",target.names.contains(where:sideEffectButton) {
                reason="研究只读模式未点击已识别的提交或状态变更按钮。"
            } else if target.role=="AXLink",let url=target.url,urlKind(url) == .action {
                reason="研究只读模式未点击带有已识别操作 URL 的链接。"
            }
        }
        return Assessment(mayRepeat:reason==nil && single && classify(e),blockReason:reason)
    }
    private static func classify(_ e:Evidence)->Bool {
        guard bound(e),e.nodes.last?.subrole=="AXStandardWindow",
              e.nodes.allSatisfy({!$0.modal && !$0.protected && $0.enabled != false}),
              let index=targetIndex(e.nodes) else{return false}
        let target=e.nodes[index],parents=Array(e.nodes[(index+1)..<(e.nodes.count-1)])
        let containers=["AXGroup","AXToolbar","AXScrollArea","AXSplitGroup","AXTabGroup","AXBrowser","AXLayoutArea","AXWebArea"]
        guard target.enabled==true,parents.allSatisfy({containers.contains($0.role)}),
              // A page can name a group a toolbar, but cannot escape its WebArea.
              parents.filter({$0.role=="AXWebArea"}).count<=1 else{return false}
        let web=parents.first(where:{$0.role=="AXWebArea"})
        if let web {guard let url=web.url,httpURL(url) != nil else{return false}}
        let names=target.names.map(normalized).filter{!$0.isEmpty}

        switch target.role {
        case "AXTextField","AXSearchField","AXComboBox":
            guard target.editable,!target.readOnly,!target.multiline,
                  ["","AXSearchField"].contains(target.subrole),
                  ["","textbox","searchbox","combobox"].contains(target.aria) else{return false}
            if let web {
                guard let url=web.url,publicSearchPage(url),
                      names.contains(where:searchNames.contains),
                      !parents.contains(where:{$0.role=="AXToolbar"}) else{return false}
                return true
            }
            if parents.contains(where:{$0.role=="AXToolbar"}),
               names.contains(where:addressNames.contains) || ["web_browser_address_and_search_field","omniboxviewviews"].contains(normalized(target.identifier)) {return true}
            return names.contains(where:findNames.contains)
        case "AXRadioButton":
            guard ["","AXTabButton"].contains(target.subrole),["","tab"].contains(target.aria),
                  !names.contains(where:actionName),
                  let group=parents.first(where:{$0.role != "AXGroup"}),group.role=="AXTabGroup",
                  group.tabs.contains(index) else{return false}
            // Deliberately no general AXRadioGroup/form-radio exemption.
            return true
        case "AXLink":
            guard web != nil,target.subrole.isEmpty,["","link"].contains(target.aria),
                  !names.contains(where:actionName),let url=target.url else{return false}
            return urlKind(url) == .navigation
        default:return false // all buttons, confirmations, toggles, unknown roles
        }
    }

    private static func normalized(_ text:String)->String {
        text.trimmingCharacters(in:.whitespacesAndNewlines).lowercased()
    }
    private static let addressNames:Set<String>=[
        "address and search bar","address bar","search or enter website name","smart search field","smart search",
        "search or type url","地址和搜索栏","地址栏和搜索栏","地址栏","智能搜索栏","智能搜索字段","搜索或输入网站名称","搜索或输入网址","搜索或键入网址"
    ]
    private static let findNames:Set<String>=[
        "find","find in page","find on page","find in webpage","查找","页内查找","在页面中查找","在网页中查找","查找网页"
    ]
    private static let searchNames:Set<String>=[
        "search","search query","search field","search box","search x","search twitter","google search","search google","search the web",
        "搜索","搜索词","搜索框","搜索查询","搜索 x","搜索 twitter","搜寻","搜尋","搜尋查詢"
    ]
    private static func httpURL(_ raw:String)->URLComponents? {
        guard raw.utf8.count<=4096,raw.rangeOfCharacter(from:.controlCharacters)==nil,
              let c=URLComponents(string:raw),["http","https"].contains(c.scheme?.lowercased() ?? ""),
              let host=c.host,!host.isEmpty,c.user==nil,c.password==nil else{return nil}
        return c
    }
    private static func publicSearchPage(_ raw:String)->Bool {
        guard let c=httpURL(raw),c.scheme=="https",c.port==nil else{return false}
        let paths:[String]
        switch c.host?.lowercased() {
        case "google.com","www.google.com","bing.com","www.bing.com","cn.bing.com":paths=["","/","/search","/webhp"]
        case "baidu.com","www.baidu.com":paths=["","/","/s"]
        case "duckduckgo.com","www.duckduckgo.com":paths=["","/"]
        case "x.com","www.x.com","twitter.com","www.twitter.com":paths=["","/","/home","/search","/explore","/explore/tabs/for-you","/explore/tabs/trending"]
        default:return false
        }
        return paths.contains(c.percentEncodedPath)
    }
    // A small set of explicit action semantics, not a topic-word blacklist.
    // In particular Posts, 发布说明 and 支付行业文章 are ordinary navigation names.
    private static let actionWords:Set<String>=[
        "send","pay","payment","checkout","publish","post","delete","remove","confirm","submit","download",
        "logout","signout","log out","sign out","authorize","allow","grant access",
        "发送","支付","付款","发布","发帖","删除","确认","提交","下载","退出登录","登出","授权","允许","允许访问"
    ]
    private static func actionName(_ raw:String)->Bool {
        let name=normalized(raw).trimmingCharacters(in:CharacterSet(charactersIn:".!！。…"))
        if actionWords.contains(name){return true}
        // Exact, common imperative phrases; never substring-match topic labels.
        return ["send message","send now","pay now","publish now","post now","delete account","delete item","confirm payment","confirm order",
                "download file","allow access","authorize payment","发送消息","立即发送","立即支付","立即付款","立即发布","确认支付","确认删除","删除账户","确认订单","允许授权"].contains(name)
    }
    private static func sideEffectButton(_ raw:String)->Bool {
        // A bare confirmation/payment heading does not identify its effect.
        // Still nonrepeatable, like every other unknown button.
        actionName(raw) && !["confirm","确认","payment"].contains(normalized(raw).trimmingCharacters(in:CharacterSet(charactersIn:".!！。…")))
    }
    private enum URLKind {case navigation,action,unknown}
    private static func urlKind(_ raw:String)->URLKind {
        guard raw.utf8.count<=4096,raw.rangeOfCharacter(from:.controlCharacters)==nil,
              let scheme=URLComponents(string:raw)?.scheme?.lowercased() else{return .unknown}
        if ["javascript","vbscript"].contains(scheme){return .action}
        guard let c=httpURL(raw) else{return .unknown}
        // URL operation tokens are distinct from topic labels. /posts and
        // /post/123 are reading routes, whereas ?action=post is an operation.
        let commands=actionWords.subtracting(["post","payment","allow","允许","确认"])
        let route=c.path.lowercased(),fragment=(c.fragment ?? "").lowercased()
        guard !route.contains("%"),!fragment.contains("%"),!route.contains("\\") else{return .unknown}
        let segments=(route+"/"+fragment).split(whereSeparator:{"/;=&?".contains($0)}).map(String.init)
        var uncertain=false
        for segment in segments {
            if commands.contains(segment) || ["log-out","sign-out","log_out","sign_out"].contains(segment){return .action}
            let ext=(segment as NSString).pathExtension
            if ["zip","dmg","pkg","exe","msi","tar","gz"].contains(ext){return .action}
            // PDF/CSV may be inline documents: not proven downloads, but no
            // duplicate exemption either. No Content-Disposition/network probe.
            if ["pdf","csv"].contains(ext){uncertain=true}
            if !ext.isEmpty,commands.contains((segment as NSString).deletingPathExtension){return .action}
        }
        for item in c.queryItems ?? [] {
            let key=normalized(item.name),value=normalized(item.value ?? "")
            if key.contains("%") || value.contains("%") {uncertain=true;continue}
            if commands.contains(key){return .action}
            if ["action","op","operation","command","do","method"].contains(key) {
                if actionName(value) || ["put","patch"].contains(value){return .action}
                if !["view","show","search","list","read","open","get"].contains(value){uncertain=true}
            }
            // An opaque redirect target is not a verified navigation destination.
            if ["url","redirect","redirect_uri","redirect_url","next","return_to"].contains(key){uncertain=true}
        }
        return uncertain ? .unknown:.navigation
    }
}

extension DiveClickSafety {
    /// Pure classification and coordinate fixtures. No running app, AX, window
    /// lookup, input contents or browser is accessed, even on a failed fixture.
    static func verify()throws {
        func require(_ ok:Bool,_ fixture:String)throws {
            if !ok {throw Problem("点击重复豁免自检失败："+fixture)}
        }
        func node(_ role:String,_ name:String="",subrole:String="",url:String?=nil)->Node {
            var n=Node(pid:42,role:role)
            n.names=[name];n.subrole=subrole;n.url=url;n.enabled=true
            return n
        }
        let window=node("AXWindow",subrole:"AXStandardWindow")
        let web=node("AXWebArea",url:"https://www.google.com/search?q=test")
        func evidence(_ nodes:[Node])->Evidence {
            Evidence(bundle:"com.google.chrome",appPID:42,surfacePID:42,surfaceID:11,
                     windowIDs:[11],frameMatches:true,nodes:nodes+[window])
        }
        func input(_ name:String,role:String="AXTextField")->Node {
            var n=node(role,name);n.editable=true;return n
        }
        func link(_ title:String,_ url:String)->Evidence {evidence([node("AXLink",title,url:url),web])}
        let search=evidence([input("Search"),web])
        let address=evidence([input("Address and search bar",role:"AXComboBox"),node("AXToolbar")])
        let find=evidence([input("Find in page"),node("AXGroup")])
        try require(classify(search) && classify(address) && classify(find),"search / address / Find focus")
        for title in ["Posts","发布说明","支付行业文章","支付行业报告","How to delete an account"] {
            let result=assessment(link(title,"https://example.org/articles/123"))
            try require(result.mayRepeat && result.blockReason==nil,"topic is not an imperative: "+title)
        }
        try require(classify(link("Posts","http://example.org/posts?page=2")) &&
                    classify(link("Search","https://www.google.com/search?q=delete")),"ordinary HTTP(S) navigation")
        var tab=node("AXRadioButton","Posts",subrole:"AXTabButton")
        var group=node("AXTabGroup");group.tabs=[0]
        try require(classify(evidence([tab,group,web])) && classify(evidence([tab,group])),"web and chrome tabs")
        tab.subrole="" // Chromium/native radio-style tab, proved by AXTabs.
        try require(classify(evidence([tab,group])),"radio tab membership")
        var leaf=node("AXStaticText");leaf.actions=[]
        try require(classify(evidence([leaf,node("AXLink","Posts",url:"https://example.org/posts"),web])),"inert link label hit")

        for title in ["Send","Pay","Publish","Delete","Confirm","发送","支付","发布","删除","确认","Search","Posts","Next","Continue","Unknown"] {
            try require(!classify(evidence([node("AXButton",title),web])),"all buttons keep protection: "+title)
        }
        for title in ["Send","Pay now","Publish","Delete","Confirm order","Download","Log out","发送","支付","发布","删除","确认"] {
            try require(!classify(link(title,"https://example.org/endpoint")),"explicit action link: "+title)
        }
        for url in ["javascript:alert(1)","data:text/html,x","file:///tmp/x","mailto:a@example.org","https://example.org/download",
                    "https://example.org/send","https://example.org/logout","https://example.org/delete/1","https://example.org/pay",
                    "https://example.org/delete.php?id=1","https://example.org/a.zip","https://example.org/%64elete",
                    "https://example.org/%2564elete","https://example.org/#/delete/1","https://example.org/?action=send",
                    "https://example.org/?download=1","https://example.org/?next=https://example.org/delete","https://user:pw@example.org/page"] {
            try require(!classify(link("Read",url)),"non-navigation URL")
        }
        for page in ["https://google.com.evil.org/search","https://evil.org/search","http://www.google.com/search",
                     "https://x.com/messages","https://x.com/i/flow/login","https://www.google.com:444/search"] {
            try require(!classify(evidence([input("Search"),node("AXWebArea",url:page)])),"untrusted search origin/route")
        }
        var changed=search;changed.nodes[0].role="AXButton";changed.nodes[0].aria="searchbox"
        try require(!classify(changed),"forged button search role")
        changed=search;changed.nodes[0].subrole="AXSecureTextField"
        try require(!classify(changed),"secure input")
        changed=search;changed.nodes[0].names=["Message"]
        try require(!classify(changed),"not ordinary search")
        changed=search;changed.nodes[0].editable=false
        try require(!classify(changed),"role without editable evidence")
        changed=search;changed.nodes[0].multiline=true
        try require(!classify(changed),"multiline editor")
        changed=address;changed.nodes.insert(web,at:2)
        try require(!classify(changed),"page impersonates address bar")
        try require(!classify(evidence([input("Find in page"),web])),"page impersonates native Find")
        try require(!classify(evidence([tab,node("AXRadioGroup"),web])),"form radio is not navigation")
        group.tabs=[]
        try require(!classify(evidence([tab,group,web])),"fake tab without AXTabs membership")
        changed=link("Posts","https://example.org/posts");changed.nodes[0].role="AXGroup";changed.nodes[0].aria="link"
        try require(!classify(changed),"forged link role")
        changed=link("Posts","https://example.org/posts");changed.nodes[0].url=nil
        try require(!classify(changed),"link without destination")
        changed=link("Posts","https://example.org/posts");changed.nodes[0].aria="button"
        try require(!classify(changed),"link used as button")
        group.tabs=[1]
        try require(!classify(evidence([node("AXButton","Close"),tab,group])),"never climb past close button")
        leaf.actions=["AXPress"]
        try require(!classify(evidence([leaf,node("AXLink","Read",url:"https://example.org/page"),web])),"interactive child hit")
        for index in search.nodes.indices {
            changed=search;changed.nodes[index].pid=99
            try require(!classify(changed),"cross-PID node")
            changed=search;changed.nodes[index].sameWindow=false
            try require(!classify(changed),"cross-window node")
        }
        changed=search;changed.bundle="org.example.fake-browser"
        try require(!classify(changed),"nonbrowser")
        changed=search;changed.surfacePID=99
        try require(!classify(changed),"cross-PID surface")
        changed=search;changed.windowIDs=[12]
        try require(!classify(changed),"cross-window surface")
        changed=search;changed.windowIDs=[11,12]
        try require(!classify(changed),"ambiguous coincident windows")
        changed=search;changed.frameMatches=false
        try require(!classify(changed),"moved window")
        changed=search;changed.nodes[0].enabled=false
        try require(!classify(changed),"disabled target")
        changed=search;changed.nodes[2].modal=true
        try require(!classify(changed),"modal window")
        changed=search;changed.nodes.insert(node("AXWebArea",url:"https://example.org"),at:2)
        try require(!classify(changed),"nested frame ambiguity")
        for title in ["Send","Submit","Pay now","Publish","Delete","Confirm payment","Authorize","Allow access","Download","发送","提交","支付","发布","授权","下载","删除"] {
            let result=assessment(evidence([node("AXButton",title),web]))
            try require(!result.mayRepeat && result.blockReason != nil,"identified operation button: "+title)
        }
        for title in ["Posts","发布说明","支付行业报告","Next","Continue","Confirm","确认","Unknown"] {
            let result=assessment(evidence([node("AXButton",title),web]))
            try require(!result.mayRepeat && result.blockReason==nil,"unknown button is not a new stop: "+title)
        }
        for url in ["javascript:alert(1)","https://example.org/download","https://example.org/send","https://example.org/logout",
                    "https://example.org/delete/1","https://example.org/pay","https://example.org/?action=post","https://example.org/?method=delete"] {
            let result=assessment(link("Posts",url))
            try require(!result.mayRepeat && result.blockReason != nil,"URL operation independent of title")
        }
        for url in ["https://example.org/a.pdf","https://example.org/?action=unrecognized","https://example.org/?next=/page","https://example.org/%2564elete"] {
            let result=assessment(link("Read",url))
            try require(!result.mayRepeat && result.blockReason==nil,"uncertain URL is not a new stop")
        }
        try require(assessment(link("Delete","https://example.org/articles/123")).blockReason==nil,"link topic is not an action URL")
        try require(assessment(link("Posts","https://example.org/post/123")).mayRepeat,"singular post reading route")
        try require(!assessment(search,single:false).mayRepeat,"double click never exempt")
        try require(assessment(evidence([node("AXButton","Send"),web]),single:false).blockReason != nil,"double click operation still checked")
        var dangerous=evidence([node("AXButton","Send"),web])
        for index in dangerous.nodes.indices {
            var alien=dangerous;alien.nodes[index].pid=99
            try require(assessment(alien).blockReason==nil && !assessment(alien).mayRepeat,"unbound PID is not evidence")
            alien=dangerous;alien.nodes[index].sameWindow=false
            try require(assessment(alien).blockReason==nil && !assessment(alien).mayRepeat,"unbound window is not evidence")
        }
        dangerous.windowIDs=[12]
        try require(assessment(dangerous).blockReason==nil,"wrong click surface is not evidence")
        dangerous=evidence([node("AXGroup","Send"),web]);dangerous.nodes[0].aria="button"
        try require(assessment(dangerous).blockReason==nil && !assessment(dangerous).mayRepeat,"label and ARIA cannot forge an AXButton")
        let rect=CGRect(x:100,y:200,width:1000,height:800)
        for line in ["click,500,500","click,500,500,left"] {
            let action=try DiveAction(line,goal:"")
            try require(clickPoint(action,in:rect)==CGPoint(x:600,y:600),"dispatcher coordinates")
        }
        for line in ["click,@Posts","click,500,500,right","click,500,500,double","click,0,0","move,500,500","press,enter"] {
            let action=try DiveAction(line,goal:"")
            try require(clickPoint(action,in:rect)==nil,"only resolved single left click")
        }
    }
}
