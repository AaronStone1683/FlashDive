import AppKit

/// One gate per DiveLoop. Read-only: never focuses, edits or submits a control.
/// Research callers checkNext, then prepare for type/paste, on a COPY and commit
/// that copy only after successful dispatch. Other tasks keep their literal path.
@MainActor struct DiveTextGate {
    private typealias AX = DesktopAX
    private enum Kind:String {case webSearch,addressBar,pageFind}
    private struct Target {
        let surface:DiveSurface
        let window:AXUIElement,owner:AXUIElement,field:AXUIElement,web:AXUIElement?
        let page:URL?,kind:Kind

        func sameField(as old:Target)->Bool {
            guard surface==old.surface,kind==old.kind,CFEqual(window,old.window),CFEqual(owner,old.owner),CFEqual(field,old.field),
                  page?.absoluteString==old.page?.absoluteString else{return false}
            switch (web,old.web) {
            case (nil,nil):return true
            case let (a?,b?):return CFEqual(a,b)
            default:return false
            }
        }
    }
    // Missing readback and active suggestions prevent submission, not editing.
    // Never retain previous field contents in the receipt.
    private struct Snapshot {
        let target:Target,text:String?,selection:CFRange?,activeChoice:Bool
        var replaceable:Bool {
            guard let text,let selection else{return false}
            return DiveTextGate.fullySelected(text,selection)
        }
    }
    private enum Phase {case idle,typed,editing}
    private enum Step {case observe,selectAll,replace,submit,abandon}
    private struct Evidence {
        var verified=false,sameField=false,replaceable=false,exact=false,activeChoice=false,readable=false,pageFind=false
    }
    private var pending:(target:Target,value:String)?
    private var phase=Phase.idle
    var hasPending:Bool {pending != nil}
    init() {}
    mutating func reset(){pending=nil;phase = .idle}

    /// Pure transaction policy. No retry quota; only fresh field evidence matters.
    private static func transition(_ phase:Phase,_ step:Step,_ proof:Evidence=Evidence())throws->Phase {
        switch step {
        case .observe:return phase
        case .abandon:return .idle
        case .selectAll:
            guard proof.verified else{throw Problem("全选仅适用于已核实的搜索框、地址栏或页内查找，请重新观察或使用 Cmd+L。")}
            // Selecting a different verified field abandons the old receipt.
            return phase != .idle && proof.sameField ? .editing:.idle
        case .replace:
            guard proof.verified,proof.readable,proof.replaceable,phase == .idle || proof.sameField else{
                throw Problem("请在已核实的同一输入框全选后重新输入，或先用 Esc / Cmd+L 放弃旧输入。")
            }
            return .typed
        case .submit:
            guard phase == .typed,proof.verified,proof.readable,proof.sameField,proof.exact,!proof.activeChoice else{
                throw Problem("未核实原窗口、焦点和完整输入，或候选项仍激活，未提交。可全选重输，或 Esc / Cmd+L 放弃后换入口。")
            }
            // Find-next is local navigation, not a form submission. Its receipt
            // may be reused only while every fresh field/readback check passes.
            return proof.pageFind ? .typed:.idle
        }
    }
    private static func step(_ action:DiveAction)->Step {
        switch action.verb {
        case .wait,.screenshot:return .observe
        case .type,.paste:return .replace
        case .press where action.args==["enter"]:return .submit
        case .hotkey where action.args==["cmd+a"]:return .selectAll
        default:return .abandon // Includes Esc, clicks, scrolling and all navigation.
        }
    }
    private func evidence(_ now:Snapshot)->Evidence {
        let same=pending.map{now.target.sameField(as:$0.target)} ?? false
        let exact:Bool
        if let pending,let text=now.text,let selection=now.selection {
            exact=Self.matches(text,pending.value,selection)
        }else{exact=false}
        return Evidence(verified:true,sameField:same,replaceable:now.replaceable,exact:exact,
                        activeChoice:now.activeChoice,readable:now.text != nil && now.selection != nil,pageFind:now.target.kind == .pageFind)
    }
    private static func status(_ phase:Phase,_ kind:Kind,_ proof:Evidence)->String {
        guard proof.verified else{return "unverified"}
        guard proof.readable else{return "readbackUnavailable"}
        if phase != .idle,proof.sameField,proof.replaceable{return "replacementReady"}
        if phase == .typed,proof.sameField,proof.exact,!proof.activeChoice{return "readbackVerified"}
        if proof.activeChoice{return "editingOnly"}
        if phase == .idle{return proof.replaceable ? kind.rawValue:"selectionRequired"}
        return "recoveryRequired"
    }
    // Closed vocabulary only. Failures are recoverable, never a manual-stop hint.
    func hint(app:NSRunningApplication,state:DiveObservation,goal:String)->String {
        guard Self.browser(app),Self.intent(goal) else{return hasPending ? "recoveryRequired":"literalOnly"}
        do {
            let now=try Self.inspect(app,state)
            return Self.status(phase,now.target.kind,evidence(now))
        } catch {return hasPending ? "recoveryRequired":"unverified"}
    }

    mutating func prepare(_ value:String,app:NSRunningApplication,state:DiveObservation,goal:String)throws {
        guard Self.intent(goal) else{throw Problem("当前目标未授权研究搜索，或明确要求不要搜索；请重新规划。")}
        let now=try Self.inspect(app,state)
        guard Self.allowed(value,kind:now.target.kind,page:now.target.page,goal:goal) else{
            throw Problem("请使用不含凭据的搜索词（最多240字符）；地址栏请用 ?搜索词，或目标明确指定的公开域名。")
        }
        let next=try Self.transition(phase,.replace,evidence(now))
        pending=(now.target,value);phase=next
    }

    /// Research only. Cmd+A is checked even without a receipt, so it cannot edit
    /// an unknown page editor. All other detours revoke Enter WITHOUT requiring
    /// old-text readback. A later prepare must establish a new receipt.
    mutating func checkNext(_ action:DiveAction,app:NSRunningApplication,state:DiveObservation)throws {
        let step=Self.step(action)
        if step == .replace {return} // prepare checks the new text and full selection.
        let proof:Evidence
        if step == .selectAll || step == .submit {
            proof=evidence(try Self.inspect(app,state))
        }else{proof=Evidence()}
        let next=try Self.transition(phase,step,proof)
        if next == .idle {reset()}else{phase=next}
    }
    private nonisolated static func fullySelected(_ text:String,_ range:CFRange)->Bool {
        range.location==0 && range.length==text.utf16.count
    }
    private static func matches(_ text:String,_ expected:String,_ range:CFRange)->Bool {
        text.utf8.elementsEqual(expected.utf8) && range.length==0 && range.location==expected.utf16.count
    }

    // MARK: Live AX evidence. A page cannot qualify as browser chrome by naming
    // its own control "Address and search bar". Require a complete parent chain.
    private static func browser(_ app:NSRunningApplication)->Bool {
        ["com.microsoft.edgemac","com.google.chrome","com.apple.safari"].contains(app.bundleIdentifier?.lowercased() ?? "")
    }
    private static func owns(_ element:AXUIElement,_ pid:pid_t)->Bool {
        var actual:pid_t=0
        return AXUIElementGetPid(element,&actual) == .success && actual==pid
    }
    private static func selection(_ field:AXUIElement)->CFRange? {
        guard let raw=AX.get(field,"AXSelectedTextRange"),CFGetTypeID(raw)==AXValueGetTypeID() else{return nil}
        var range=CFRange(location:0,length:0)
        return AXValueGetValue(raw as! AXValue,.cfRange,&range) ? range:nil
    }
    private static func hits(_ field:AXUIElement,in surface:DiveSurface)->Bool {
        guard let p=AX.point(field),(try? surface.verify(p)) != nil else{return false}
        var hit:AXUIElement?
        guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(),Float(p.x),Float(p.y),&hit) == .success else{return false}
        for _ in 0..<5 {
            guard let node=hit,owns(node,surface.pid) else{return false}
            if CFEqual(node,field){return true}
            hit=AX.child(node,"AXParent")
        }
        return false
    }
    // A combobox may show suggestions without selecting one. Reject an active
    // option in either the field or its associated list, even on exact readback.
    private static func hasChoice(_ element:AXUIElement)->Bool {
        if AX.get(element,"AXActiveDescendant") != nil || AX.get(element,"AXARIAActiveDescendant") != nil {return true}
        for attribute in ["AXSelectedChildren","AXSelectedRows"] {
            if let raw=AX.get(element,attribute),(raw as? [AXUIElement])?.isEmpty != true {return true}
        }
        return false
    }
    // Shape of a complete, PID-checked AX parent chain. Chrome labels cannot
    // override a web-area ancestor, even when that ancestor has no usable URL.
    private static func ancestry(_ roles:[String],reachedWindow:Bool)->(toolbar:Bool,web:Bool)? {
        let permitted=["AXWebArea","AXToolbar","AXGroup","AXScrollArea","AXSplitGroup","AXTabGroup","AXBrowser","AXComboBox","AXLayoutArea"]
        guard reachedWindow,roles.count<32,roles.allSatisfy(permitted.contains),
              roles.filter({$0=="AXWebArea"}).count<=1 else{return nil}
        return (roles.contains("AXToolbar"),roles.contains("AXWebArea"))
    }
    private static func inspect(_ app:NSRunningApplication,_ state:DiveObservation)throws->Snapshot {
        let surface=state.surface,pid=app.processIdentifier
        let focus=Problem("无法核实浏览器前台窗口或焦点，请重新观察或用 Esc / Cmd+L 换入口。")
        let unsafe=Problem("该字段不是已核实的公开搜索框、浏览器地址栏或页内查找；可改用 Cmd+L 后输入 ?搜索词。")
        guard browser(app),surface.layer==0,surface.pid==pid,pid>0 else{throw focus}
        try DiveWindows.foreground(app)
        let ax=AX(app)
        guard let window=ax.window,owns(window,pid),AX.string(window,"AXRole")=="AXWindow",
              AX.string(window,"AXSubrole")=="AXStandardWindow",AX.get(window,"AXModal") as? Bool != true,
              let field=ax.focused,owns(field,pid),let owner=AX.child(field,"AXWindow"),owns(owner,pid),
              AX.get(field,"AXFocused") as? Bool==true,AX.get(field,"AXEnabled") as? Bool==true else{throw focus}
        let detachedFind: DiveSurface?
        if CFEqual(owner,window) {detachedFind=nil}
        else {
            guard let strip=BrowserWindowSelection.findStrip(for:surface,app:app,field:field) else{throw focus}
            detachedFind=strip
        }
        var node=field,roles=[String](),web:AXUIElement?,page:URL?
        for _ in 0..<32 {
            guard let next=AX.child(node,"AXParent"),owns(next,pid) else{throw focus}
            node=next
            if CFEqual(node,owner){break}
            let role=AX.string(node,"AXRole")
            roles.append(role)
            if role=="AXWebArea" {
                guard web==nil,let url=AX.get(node,"AXURL") as? URL else{throw unsafe}
                web=node;page=url
            }
            guard AX.get(node,"AXModal") as? Bool != true else{throw unsafe}
        }
        guard let chain=ancestry(roles,reachedWindow:CFEqual(node,owner)) else{throw unsafe}
        let labels=["AXTitle","AXDescription","AXPlaceholderValue","AXHelp","AXRoleDescription"].map{AX.string(field,$0).lowercased()}
        let identifier=AX.string(field,"AXIdentifier").lowercased()
        guard let kind=classify(role:AX.string(field,"AXRole"),subrole:AX.string(field,"AXSubrole"),
                                labels:labels,identifier:identifier,toolbar:chain.toolbar,page:page),
              kind == .webSearch || !chain.web,
              detachedFind==nil || kind == .pageFind,
              AX.get(field,"AXProtectedContent") as? Bool != true,AX.get(field,"AXReadOnly") as? Bool != true else{throw unsafe}
        var writable:DarwinBoolean=false
        guard AXUIElementIsAttributeSettable(field,"AXValue" as CFString,&writable) == .success,writable.boolValue else{throw unsafe}
        let linked=AX.get(field,"AXLinkedUIElements") as? [AXUIElement] ?? []
        let activeChoice=linked.count>8 || hasChoice(field) || linked.contains(where:hasChoice)
        // Exact, unambiguous AXWindow -> captured WindowServer window binding.
        // findStrip revalidates focused non-web Find identity and its unique
        // main/strip association; never use an arbitrary same-PID overlay here.
        guard let rect=try? ClickMap.rect(window),WindowFrames.ids(pid,matching:rect)==[surface.id] else{throw focus}
        let hitSurface=kind == .pageFind ? detachedFind ?? BrowserWindowSelection.findStrip(for:surface,app:app,field:field) ?? surface:surface
        guard hitSurface.pid==pid,hitSurface.layer==0,hits(field,in:hitSurface) else{throw focus}
        if let web,(AX.get(web,"AXURL") as? URL)?.absoluteString != page?.absoluteString {throw focus}
        let text=AX.get(field,"AXValue") as? String,range=selection(field)
        try DiveWindows.foreground(app)
        guard let current=ax.window,CFEqual(current,window),let focused=ax.focused,CFEqual(focused,field),
              let system=AX.child(AXUIElementCreateSystemWide(),"AXFocusedUIElement"),CFEqual(system,field),
              let currentOwner=AX.child(field,"AXWindow"),CFEqual(currentOwner,owner),
              AX.get(field,"AXFocused") as? Bool==true else{throw focus}
        let target=Target(surface:surface,window:window,owner:owner,field:field,web:web,page:page,kind:kind)
        return Snapshot(target:target,text:text,selection:range,activeChoice:activeChoice)
    }

    // MARK: Pure policy. No navigation, DNS, AX or model calls.
    private static func has(_ text:String,_ pattern:String)->Bool {
        text.range(of:pattern,options:.regularExpression) != nil
    }
    private static func intent(_ goal:String)->Bool {
        let s=goal.lowercased()
        // Only research fields are authorized, never sending or page editors.
        // Topic words (reply, comments, passwords, etc.) are not action grants.
        // Explicit negation of searching itself still wins in research mode.
        let negativeCN=#"(?:不要|别|无需|不必|禁止|取消|不用|不许|不需要|请勿|不能)(?:\s|再|去|进行|任何|帮我|替我|使用|通过|打开|用|网页|网络|互联网|浏览器|网上|在线|google|bing|edge|chrome|在[^，。！？；,;.!?\n]{1,16}[上里中]){0,12}(?:搜|查找|查询|查阅|检索|调研|调查|研究|浏览)|不搜|不查"#
        let negativeEN=#"\b(?:do\s+not|don['’]t|must\s+not|should\s+not|not|never|no\s+need\s+to|without|avoid|stop|cancel)\s+(?:(?:do|perform|conduct|use|using|any|the|a|web|internet|browser|online|please|ever|again|on|in|x|google|bing)\s+){0,6}(?:search\w*|research\w*|find\w*|investigat\w*|look\s+up|brows\w*)\b|\bno\s+(?:(?:web|online|internet)\s+)?search\w*\b"#
        guard !has(s,negativeCN),!has(s,negativeEN) else{return false}
        // “研究” can describe the topic, not the requested action. A request to
        // look for evidence on the web is independent of the topic vocabulary.
        if has(s,#"搜索|搜一下|搜一搜|搜搜|查找|查询|查阅|查一查|查一下|查下|查查|查证|核实|检索|调查|调研|研究一下|帮我研究|了解一下|找一下|找一找|找找|找出|(?:^|上|里|中|帮我|请)\s*(?:搜|查|找)|\b(?:search|research|find|investigate|look up)\b"#){return true}
        let look=#"(?:看一下|看下|看看|查看)"#
        let source=#"(?:(?<![a-z0-9_])x\s*上|网上|网页|浏览器|互联网|twitter)"#
        return has(s,look) && has(s,source) && has(s,#"是否|有没有|有无|如何|怎么|哪些|回应|声明|报道"#)
    }
    private static func isX(_ page:URL?)->Bool {
        ["x.com","www.x.com","twitter.com","www.twitter.com"].contains(page?.host?.lowercased() ?? "")
    }
    // AX names and ARIA roles are page-controlled. Only recognize public search
    // routes on known origins, never a lookalike form on an arbitrary HTTPS site.
    private static func publicSearchPage(_ url:URL)->Bool {
        guard let c=URLComponents(url:url,resolvingAgainstBaseURL:false),c.scheme=="https",
              c.user==nil,c.password==nil,c.port==nil,let host=c.host?.lowercased() else{return false}
        let path=c.percentEncodedPath
        if isX(url) {
            if ["","/","/home","/search","/explore","/explore/tabs/for-you","/explore/tabs/trending"].contains(path){return true}
            let parts=path.split(separator:"/",omittingEmptySubsequences:false)
            guard parts.count>=2,parts[0].isEmpty,has(String(parts[1]),#"\A[A-Za-z0-9_]{1,15}\z"#),
                  !["messages","login","logout","signup","settings","compose","notifications","i","account","intent","share","tos","privacy","help"].contains(parts[1].lowercased()) else{return false}
            // Public profile tabs and original posts only; no DM/login/editor routes.
            if parts.count==2 || (parts.count==3 && ["","with_replies","media","highlights","articles"].contains(String(parts[2]))){return true}
            guard parts.count==4 || parts.count==6,parts[2]=="status",has(String(parts[3]),#"\A[0-9]+\z"#) else{return false}
            return parts.count==4 || (["photo","video"].contains(parts[4]) && has(String(parts[5]),#"\A[1-9][0-9]*\z"#))
        }
        switch host {
        case "google.com","www.google.com","bing.com","www.bing.com","cn.bing.com":return ["","/","/search","/webhp"].contains(path)
        case "www.baidu.com","baidu.com":return ["","/","/s"].contains(path)
        case "duckduckgo.com","www.duckduckgo.com":return path.isEmpty || path=="/"
        default:return false
        }
    }
    private static func classify(role:String,subrole:String,labels:[String],identifier:String,toolbar:Bool,page:URL?)->Kind? {
        guard ["AXTextField","AXComboBox","AXSearchField"].contains(role),["","AXSearchField"].contains(subrole),
              !has((labels+[identifier]).joined(separator:" "),#"secure|passw|passcode|otp|token|secret|login|e-?mail|chat|message|recipient|compose|comment|reply|terminal|command|密码|口令|验证码|密钥|登录|邮件|消息|私信|收件|聊天|评论|回复|终端|命令"#) else{return nil}
        if let page {
            guard !toolbar,publicSearchPage(page) else{return nil}
            let names=["search","search query","search field","search box","search x","search twitter","google search","search google","search the web","搜索","搜索词","搜索框","搜索查询","搜索 x","搜索 twitter","搜寻","搜尋","搜尋查詢"]
            guard subrole=="AXSearchField" || role=="AXSearchField" || labels.prefix(3).contains(where:names.contains) else{return nil}
            return .webSearch
        }
        if BrowserWindowSelection.isFindControl(role:role,subrole:subrole,labels:Array(labels.prefix(4)),web:false){return .pageFind}
        let names=["address and search bar","address bar","search or enter website name","smart search field","smart search","search or type url","地址和搜索栏","地址栏和搜索栏","地址栏","智能搜索栏","智能搜索字段","搜索或输入网站名称","搜索或输入网址","搜索或键入网址"]
        guard toolbar,labels.prefix(3).contains(where:names.contains) || ["web_browser_address_and_search_field","omniboxviewviews"].contains(identifier) else{return nil}
        return .addressBar
    }
    private static func namedHost(_ value:String,_ goal:String)->Bool {
        guard has(value,#"\A(?:[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?\.)+[A-Za-z]{2,24}\z"#) else{return false}
        let host=value.lowercased(),s=goal.lowercased()
        guard let suffix=host.split(separator:".").last,
              ["com","org","net","edu","gov","ai","io","dev","co","cn","uk","de","jp","me","tech","app","info"].contains(String(suffix)),
              !has(host,#"(?:^|\.)(?:xn--|localhost\.|local\.|internal\.|intranet\.|lan\.|home\.|test\.|invalid\.|nip\.io$|sslip\.io$|lvh\.me$|localtest\.me$)"#) else{return false}
        if host=="x.com",has(s,#"(?<![a-z0-9_@./-])x\s*上|\bon x\b(?![.\-])"#){return true}
        let token=NSRegularExpression.escapedPattern(for:host)
        return has(s,#"(?<![a-z0-9_@./:%?=&\\\-])(?:https://)?"#+token+#"(?![a-z0-9_@./:%?=&\\\-])"#)
    }
    private static func safeText(_ value:String)->Bool {
        guard (1...240).contains(value.count),!value.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else{return false}
        // Count like DiveProtocol (characters, not UTF-8 bytes). Ordinary Unicode,
        // combining marks and emoji ZWJ sequences are text, not command syntax.
        for scalar in value.unicodeScalars {
            if [.control,.lineSeparator,.paragraphSeparator].contains(scalar.properties.generalCategory) ||
                [0x061c,0x200e,0x200f,0xfeff].contains(scalar.value) ||
                (0x202a...0x202e).contains(scalar.value) || (0x2066...0x206f).contains(scalar.value) {return false}
        }
        // Obvious credential VALUES, not topic words such as "password manager".
        let credentials=[
            #"(?i)\b(?:sk-(?:proj-|ant-)?[a-z0-9_-]{8,}|gh[pousr]_[a-z0-9]{12,}|github_pat_[a-z0-9_]{12,}|xox[baprs]-[a-z0-9-]{10,}|AKIA[A-Z0-9]{16})\b"#,
            #"\beyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\b"#,
            #"(?i)\bbearer\s+[a-z0-9._~+/-]{8,}=*|-----BEGIN (?:[A-Z]+ )?PRIVATE KEY-----"#,
            #"(?i)\b(?:password|passwd|passcode|api[_ -]?key|access[_ -]?token|secret|token|otp)\s*[:=]\s*["']?[^\s"']{4,}"#,
            #"(?i)\b(?:password|passwd|passcode|otp)\s+[a-z0-9]*[0-9][a-z0-9]{5,}\b|(?:密码|口令|验证码|令牌|密钥)\s*[:=：]?\s*[A-Za-z0-9_/+=.-]{4,}"#,
            #"://[^\s/]+@"#
        ]
        return !credentials.contains{has(value,$0)}
    }
    private static func unsafeAddress(_ value:String)->Bool {
        // These checks apply to the omnibox, not literal search/find fields.
        let patterns=[
            #"(?i)\b(?:javascript|vbscript|data|file|about|chrome|chrome-extension|edge|safari|devtools|mailto|tel|sms|ssh|ftp|smb|view-source)\s*:"#,
            #"(?i)(?<![a-z0-9_-])(?:localhost|intranet)(?![a-z0-9_-])|\.(?:local|internal|intranet|lan|home|test|invalid|nip\.io|sslip\.io|lvh\.me|localtest\.me)(?:[/:\s?]|$)"#,
            #"(?<![0-9])(?:0|10|127)\.[0-9.]+|(?<![0-9])(?:169\.254|192\.168|172\.(?:1[6-9]|2[0-9]|3[01])|100\.(?:6[4-9]|[7-9][0-9]|1[01][0-9]|12[0-7]))\.[0-9.]+"#,
            #"(?i)::1(?:[^0-9a-f]|$)|\[(?:f[cd][0-9a-f]{2}|fe[89ab][0-9a-f]):"#
        ]
        return patterns.contains{has(value,$0)}
    }
    private static func allowed(_ value:String,kind:Kind,page:URL?,goal:String)->Bool {
        guard safeText(value) else{return false}
        if kind != .addressBar {return true} // Google/X operators are just query text.
        guard !unsafeAddress(value) else{return false}
        if namedHost(value,goal){return true}
        // No generated URLs, bare words (intranet resolution), or ambiguous
        // URL-shaped multiword strings. Use the browser's existing search prefix;
        // this is still ordinary type/paste, not a new action or navigation API.
        return value.hasPrefix("?") && !value.dropFirst().trimmingCharacters(in:.whitespaces).isEmpty
    }
}

extension DiveTextGate {
    /// Offline policy/transaction fixtures only; never instantiate a browser or AX.
    @MainActor static func verify()throws {
        func require(_ ok:Bool,_ group:String)throws {
            if !ok {throw Problem("生成输入策略自检失败："+group)}
        }
        let goal="Anthropic封锁了模型在预训练研究上的使用，网民和各大组织进行了强烈反抗，你用浏览器（edge）看下x上Anthropic的人员是否有相关回应、是怎么回应的"
        let background="Anthropic封锁了模型在预训练研究上的使用，网民和各大组织进行了强烈反抗"
        for text in [goal,"看下x上Anthropic的人员是否有相关回应","帮我在 X 上调研 Anthropic 预训练团队","在x上搜一下相关信息","在 X 上找负责人","research on X","Search for papers",
                     "搜索评论，不要发帖","不要发帖只搜索评论","查看x上是否有回复","搜索并发给朋友","Search for replies, do not post","Research password manager security","查找私信诈骗的公开报道"] {
            try require(intent(text),"搜索能力（不含发送许可）")
        }
        for text in [background,"预训练研究","在浏览器中输入预训练研究","打开浏览器","请给同事写消息","不要在 X 上搜索","不要搜索","不用搜索","请勿打开浏览器搜索","研究一下，但不要搜索",
                     "do not search","don't search on X","do not use web search","Research this without searching","never search","no web search","not search"] {
            try require(!intent(text),"无意图或明确撤销搜索")
        }
        let x=URL(string:"https://x.com/home")!,google=URL(string:"https://www.google.com/search?q=test")!
        func field(_ name:String,_ page:URL?,_ toolbar:Bool=false,role:String="AXComboBox",subrole:String="")->Kind? {
            classify(role:role,subrole:subrole,labels:[name],identifier:"",toolbar:toolbar,page:page)
        }
        try require(field("search query",x) == .webSearch && field("搜索",x) == .webSearch &&
                    field("",google,role:"AXTextField",subrole:"AXSearchField") == .webSearch &&
                    field("address and search bar",nil,true) == .addressBar && field("智能搜索栏",nil,true,role:"AXTextField") == .addressBar,"字段识别")
        for name in ["find","find in page","find in page field","在页面上查找","在网页中查找","在網頁中尋找"] {
            try require(field(name,nil,role:"AXTextField") == .pageFind && field(name,x,role:"AXTextField")==nil,"非网页 Find 字段")
        }
        try require(field("search",nil)==nil && field("search",nil,true)==nil && field("",x)==nil &&
                    field("address and search bar",nil)==nil && field("address and search bar",x,true)==nil &&
                    field("search messages",x,subrole:"AXSearchField")==nil && field("reply",x,subrole:"AXSearchField")==nil &&
                    field("search",x,role:"AXTextArea")==nil && field("search",x,subrole:"AXSecureTextField")==nil &&
                    field("find",nil,subrole:"AXSecureTextField")==nil && field("find",nil,role:"AXButton")==nil &&
                    field("search",x,role:"AXButton")==nil,"编辑器/敏感字段拒绝")
        for raw in ["https://x.com/AnthropicAI","https://x.com/AnthropicAI/","https://x.com/AnthropicAI/with_replies",
                    "https://x.com/AnthropicAI/status/1234567890123456789","https://twitter.com/user/status/123/photo/1",
                    "https://x.com/user/status/123/video/1","https://www.google.com/search","https://www.bing.com/search",
                    "https://www.baidu.com/s","https://duckduckgo.com/"] {
            try require(field("search",URL(string:raw)) == .webSearch,"公开搜索来源")
        }
        for raw in ["http://x.com/home","https://x.com.evil.org/home","https://evil.org@x.com/home","https://x.com:444/home",
                    "https://x.com/messages","https://x.com/messages/123","https://x.com/i/flow/login","https://x.com/login",
                    "https://x.com/compose/post","https://x.com/settings","https://x.com/user/status/draft","https://x.com/user/edit",
                    "https://x.com/%6dessages","https://unknown.org/search","https://127.0.0.1/search","file:///search"] {
            try require(field("search",URL(string:raw))==nil && field("find",URL(string:raw))==nil,"网页来源拒绝")
        }
        let chrome=ancestry(["AXGroup","AXToolbar"],reachedWindow:true)
        let web=ancestry(["AXGroup","AXWebArea"],reachedWindow:true)
        try require(chrome?.toolbar==true && chrome?.web==false && web?.web==true &&
                    ancestry(["AXGroup"],reachedWindow:false)==nil && ancestry(["AXSheet"],reachedWindow:true)==nil &&
                    ancestry(["AXWebArea","AXWebArea"],reachedWindow:true)==nil &&
                    ancestry(Array(repeating:"AXGroup",count:32),reachedWindow:true)==nil,"完整祖先链，不把网页识别为 chrome")
        func bar(_ text:String,_ instruction:String=goal)->Bool {allowed(text,kind:.addressBar,page:nil,goal:instruction)}
        func search(_ text:String,_ page:URL=x)->Bool {allowed(text,kind:.webSearch,page:page,goal:goal)}
        try require(bar("x.com") && bar("x.com","在x上搜") && bar("swift.org","在 swift.org 上搜索") &&
                    bar("?Anthropic") && bar("?C++ GPT-4.1") && bar("?site:x.com \"pre-training\"") &&
                    bar("?example.org") && bar("?from:Sam_McCandlish"),"明确公开域名或强制搜索")
        try require(!bar("x.com","在 Linux 上搜索") && !bar("evil.org") && !bar("x.com","搜索 x.com.evil.org") &&
                    !bar("x.com","搜索 user@x.com") && !bar("x.com","搜索 https://evil.org/x.com") &&
                    !bar("x.com","搜索 https://x.com/path") && !bar("from:Sam_McCandlish"),"域名授权边界")
        for text in ["预训练团队","Anthropic","from:Sam_McCandlish pretraining since:2025-01-01 -filter:replies",
                     "site:x.com \"GPT-4.1\" (C++ OR C#) -广告","lang:ja min_faves:100 #AI @AnthropicAI",
                     "日本語 한국어 العربية café русский — … 👩‍💻","x。com","foo,enter","foo && bar","password manager security",
                     "回复 评论 不要发帖","20261221123456789",String(repeating:"界",count:240)] {
            try require(search(text) && search(text,google) && allowed(text,kind:.pageFind,page:nil,goal:goal),"Unicode/标点/搜索操作符/240字符")
        }
        // Search fields treat URLs/shell-like strings as text; the omnibox does not.
        for text in ["javascript:alert(1)","file:///tmp/a","data:text/plain,x","chrome://settings","https://x.com","localhost","127.0.0.1","foo | sh"] {
            try require(search(text) && !bar(text,"搜索 "+text),"搜索文本不等于导航或命令")
        }
        for value in ["?","?   ","word","two words","https://example.org","x.com/login","a@x.com","demo.local","localhost.com",
                      "127.0.0.1.nip.io","?javascript:alert(1)","?file:///tmp/a","?localhost","?http://10.0.0.1",
                      "?192.168.1.1","?172.16.0.1","?169.254.1.1","?http://[::1]","?http://[fd00::1]","?demo.internal"] {
            try require(!bar(value,"搜索 "+value),"危险或歧义地址")
        }
        for value in [""," ","foo\rbar","foo\n","foo\tbar","a\u{0}b","a\u{202e}b","a\u{2066}b","a\u{061c}b","a\u{200f}b","a\u{2028}b",
                      "密码 123456","sk-secretkey","api_key=abcdefgh1234","password=hunter123","Bearer abcdefgh12345678",
                      "ghp_abcdefghijkl12345678","eyJabcdefghij.abcdefghijkl.abcdefghijkl","https://user:password@example.org",
                      String(repeating:"a",count:241),String(repeating:"界",count:241)] {
            try require(!bar(value,"搜索 "+value) && !search(value) && !allowed(value,kind:.pageFind,page:nil,goal:goal),"控制字符/双向符/凭据值/长度")
        }
        let text="读回不一致 👩‍💻",all=CFRange(location:0,length:"读回不一致 👩‍💻".utf16.count)
        try require(fullySelected(text,all) && fullySelected("",CFRange(location:0,length:0)) &&
                    !fullySelected(text,CFRange(location:1,length:all.length-1)) &&
                    !fullySelected(text,CFRange(location:0,length:0)),"按当前内容完全全选，不要求旧值匹配")
        let end=CFRange(location:3,length:0)
        try require(matches("abc","abc",end) && !matches("ABC","abc",end) && !matches("abc ","abc",end) &&
                    !matches("abc","abc",CFRange(location:0,length:3)) && !matches("abc","abc",CFRange(location:1,length:0)) &&
                    !matches("é","e\u{301}",CFRange(location:1,length:0)) &&
                    matches("😀","😀",CFRange(location:2,length:0)),"逐字节完整提交读回与 UTF16 光标")

        // Exhaustive pure transaction decisions, including impossible/missing
        // evidence. Select-all is metadata-only; submit requires every proof.
        for phase in [Phase.idle,.typed,.editing] {
            for bits in 0..<64 {
                func bit(_ i:Int)->Bool {bits & (1<<i) != 0}
                let p=Evidence(verified:bit(0),sameField:bit(1),replaceable:bit(2),exact:bit(3),activeChoice:bit(4),readable:bit(5))
                try require((try? transition(phase,.observe,p))==phase && (try? transition(phase,.abandon,p)) == .idle,"观察保留/导航无条件撤销")
                let replacement=p.verified && p.readable && p.replaceable && (phase == .idle || p.sameField)
                let submit=phase == .typed && p.verified && p.readable && p.sameField && p.exact && !p.activeChoice
                try require(((try? transition(phase,.replace,p)) != nil)==replacement,"替换只需当前全选，不需旧读回/候选状态")
                try require(((try? transition(phase,.submit,p)) != nil)==submit,"提交与编辑严格分离")
                let selected=try? transition(phase,.selectAll,p)
                try require((selected != nil)==p.verified,"无 pending 的全选也需核实字段")
                if p.verified {try require(selected == (phase != .idle && p.sameField ? .editing:.idle),"全选撤销旧提交许可")}
            }
        }
        var committed=Phase.typed
        let replacement=Evidence(verified:true,sameField:true,replaceable:true,exact:false,activeChoice:true,readable:true)
        let exact=Evidence(verified:true,sameField:true,replaceable:false,exact:true,activeChoice:false,readable:true)
        for _ in 0..<100 {
            committed=try transition(committed,.selectAll,replacement)
            try require((try? transition(committed,.submit,exact))==nil,"全选后不能拿旧许可提交")
            committed=try transition(committed,.replace,replacement)
            // No value-inequality condition: same-text retries are equally valid.
            try require(committed == .typed,"同字段重复纠错不限次数")
        }
        var findProof=exact;findProof.pageFind=true
        var findPhase=Phase.typed
        for _ in 0..<100 {findPhase=try transition(findPhase,.submit,findProof)}
        try require(findPhase == .typed,"页内查找的下一匹配可重复，但每次都重新读回")
        findProof.sameField=false
        try require((try? transition(findPhase,.submit,findProof))==nil,"页内查找也不能跨焦点复用许可")
        findPhase=try transition(findPhase,.abandon)
        findProof.sameField=true
        try require((try? transition(findPhase,.submit,findProof))==nil,"离开页内查找使许可失效")
        let candidate=try transition(committed,.abandon)
        try require(candidate == .idle && committed == .typed,"未派发的 candidate 不影响已提交状态")
        committed=candidate
        try require((try? transition(committed,.submit,exact))==nil,"导航派发后旧 Enter 许可失效")
        committed=try transition(committed,.replace,replacement)
        committed=try transition(committed,.submit,exact)
        try require(committed == .idle && (try? transition(committed,.submit,exact))==nil,"一次提交消费一次许可")
        for row in ["press,esc","click,500,500","scroll,500,500,1","hotkey,cmd+l","hotkey,cmd+f","press,tab","press,left","press,up","hotkey,cmd+t"] {
            let action=try DiveAction(row,goal:goal)
            try require(step(action) == .abandon && (try? transition(.typed,step(action))) == .idle,"真实导航动作映射为放弃")
        }
        for (row,want) in [("wait",Step.observe),("screenshot",.observe),("type,same text",.replace),("paste,same text",.replace),("hotkey,cmd+a",.selectAll),("press,enter",.submit)] {
            try require(step(try DiveAction(row,goal:"same text"))==want,"协议动作映射")
        }
        let unreadable=Evidence(verified:true,sameField:true)
        try require((try? transition(.typed,.selectAll,unreadable)) == .editing &&
                    status(.typed,.webSearch,unreadable)=="readbackUnavailable" &&
                    status(.typed,.webSearch,replacement)=="replacementReady" &&
                    status(.typed,.webSearch,exact)=="readbackVerified" &&
                    status(.editing,.pageFind,exact)=="recoveryRequired" &&
                    status(.idle,.webSearch,Evidence())=="unverified","失败读回可恢复，全选无需旧读回")
        var option=exact;option.activeChoice=true
        try require(status(.typed,.addressBar,option)=="editingOnly" &&
                    status(.idle,.pageFind,replacement)=="editingOnly" &&
                    (try? transition(.typed,.submit,option))==nil,"候选 active 可编辑但不可提交")
        var empty=replacement;empty.activeChoice=false
        try require(status(.idle,.pageFind,empty)=="pageFind" && status(.idle,.addressBar,empty)=="addressBar" &&
                    status(.idle,.webSearch,empty)=="webSearch" && status(.idle,.webSearch,exact)=="selectionRequired","字段提示")
        print("TEXT GATE PASS · research-only capability, Unicode, chrome Find, editable recovery, 192 proof combinations and 100 replacements")
    }
}
