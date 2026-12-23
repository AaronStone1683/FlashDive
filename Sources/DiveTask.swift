import AppKit

/// A research turn is data plus at most one GUI action OR a final, display-only answer.
/// The ordinary action grammar remains the only path to desktop input.
struct DiveTurn {
    let action: DiveAction?
    let answer: String?
    let progress: String?
    let finding: String?
    let sources: [Int]
    let evidence: Bool

    static func requested(_ goal: String) -> Bool {
        let text = goal.lowercased()
        if ["新建文件", "创建文件", "保存为", "键入", "输入「", "输入“", "发送给", "打开终端"].contains(where:text.contains){return false}
        return ["调研", "查一下", "查下", "查找", "帮我查", "核实", "查证", "查询", "检索", "搜索", "搜一下", "看下", "看看", "是否", "总结", "回应", "找出", "对比", "分析", "解释", "翻译", "回答", "research", "look up", "search ", "find out", "summariz", "explain ", "compare ", "translate "].contains(where: text.contains) || text.hasSuffix("?") || text.hasSuffix("？")
    }

    static var policy:String {PromptCatalog.snapshot().text("research")}

    init(_ raw:String, goal:String, values:Set<String>=[]) throws {
        let bad=Problem("调研协议要求单个动作或最终回答，不能混用。")
        let text=raw.clean
        guard !text.isEmpty, text.utf8.count <= 12_000 else {throw bad}
        let object:[String:Any]
        if text.hasPrefix("{") {
            guard let obj=try? JSONSerialization.jsonObject(with:Data(text.utf8)) as? [String:Any] else {throw bad}
            object=obj
        } else {
            // Legacy one-line proposals still receive all dispatch-time checks.
            object=["action":text]
        }
        func field(_ key:String,_ limit:Int, multiline:Bool=false) throws -> String? {
            guard let value=object[key] else{return nil}
            guard let s=value as? String, !s.clean.isEmpty, s.count<=limit,
                  !s.unicodeScalars.contains(where:{CharacterSet.controlCharacters.contains($0) && !(multiline && $0=="\n")}) else {throw bad}
            return s.clean
        }
        if let result=try field("answer",3000,multiline:true) {
            guard Set(object.keys).isSubset(of:["answer","sources"]),
                  let ids=(object["sources"] ?? []) as? [NSNumber], ids.count<=12,
                  ids.allSatisfy({CFGetTypeID($0) != CFBooleanGetTypeID() && ($0 as? Int).map{(1...10000).contains($0)}==true}) else {throw bad}
            evidence=false
            answer=result; sources=ids.map(\.intValue); action=nil; progress=nil; finding=nil
        } else {
            guard Set(object.keys).isSubset(of:["action","progress","finding","evidence"]), let line=try field("action",1024) else {throw bad}
            let proposal=try DiveAction(line,goal:goal,values:values,allowGenerated:true)
            guard [.click,.move,.scroll,.press,.hotkey,.type,.paste,.wait,.screenshot,.confirm].contains(proposal.verb) else{throw bad}
            if proposal.verb == .hotkey && !["cmd+l","cmd+a","cmd+t","cmd+f"].contains(proposal.args[0]) {throw bad}
            if proposal.verb == .press && !["enter","esc","up","down","left","right","tab"].contains(proposal.args[0]) {throw bad}
            // Labels are locators, not intent: “Posts” or “发布说明” can be
            // ordinary navigation. Both label and coordinate clicks are checked
            // against the actual target immediately before dispatch.
            if proposal.verb == .click && ["double","right"].contains(proposal.args.last ?? "") {throw bad}
            action=proposal; progress=try field("progress",180); finding=try field("finding",360)
            evidence=object["evidence"] as? Bool == true && finding != nil
            answer=nil; sources=[]
        }
    }
}

struct DiveAnswer {
    let text:String
    let sources:[String]
    var display:String { ([text]+sources).joined(separator:"\n\n") }
}

/// In-memory, bounded and owned by one runner only. Never turn model-provided URLs into links.
struct DiveMemory {
    private(set) var progress=""
    private(set) var facts=[(frame:Int,text:String)]()
    private var pages=[Int:String]()
    // Keep primary evidence out of the rolling tail of routine observations.
    private var anchors=[(frame:Int,text:String)]()
    static func publicPage(_ raw:String) -> String? {
        guard raw.utf8.count<=2048, var c=URLComponents(string:raw),c.scheme=="https",c.user==nil,c.password==nil else{return nil}
        c.query=nil; c.fragment=nil
        guard let url=c.url, url.absoluteString.utf8.count<=420, WebPolicy.validSite(url),
              !url.path.contains("@"), !url.path.contains(".."), !url.path.contains("\\"),
              url.path.range(of:#"(?i)(?:^|/)(?:messages|inbox|private|sessions?|profile|password|secrets?)(?:/|$)"#,options:.regularExpression)==nil else{return nil}
        return url.absoluteString
    }
    @MainActor static func currentPage(_ app:NSRunningApplication, _ state:DiveObservation) -> String? {
        guard ["com.microsoft.edgemac","com.google.Chrome","com.apple.Safari"].contains(app.bundleIdentifier ?? ""),
              app.isActive,state.surface.pid==app.processIdentifier,state.surface.layer==0,
              let w=DesktopAX(app).window,let rect=try? ClickMap.rect(w),
              WindowFrames.ids(app.processIdentifier,matching:rect).first==state.surface.id else{return nil}
        if let u=publicPage(DesktopAX.string(w,"AXDocument")){return u}
        if let area=DesktopAX.find(w,limit:110,{_,role in role=="AXWebArea"}),let u=DesktopAX.get(area,"AXURL") as? URL {
            return publicPage(u.absoluteString)
        }
        return nil
    }
    mutating func observe(frame:Int,page:String?) {
        if let page,let checked=Self.publicPage(page) {pages[frame]=checked}
        let keep=Set(facts.map(\.frame)+anchors.map(\.frame)).union(pages.keys.sorted().suffix(16))
        pages=pages.filter{keep.contains($0.key)}
    }
    mutating func remember(_ turn:DiveTurn,frame:Int) {
        if let p=turn.progress {progress=p}
        if let fact=turn.finding, !facts.contains(where:{$0.text==fact}) {
            if turn.evidence && pages[frame] != nil && !anchors.contains(where:{$0.text==fact}) {
                anchors.append((frame,fact))
                if anchors.count>6 {anchors.remove(at:3)}
            }
            facts.append((frame,fact));facts=Array(facts.suffix(16))
        }
    }
    var payload:[String:Any] {
        let pinned=Set(anchors.map(\.frame))
        let notes=anchors+facts.filter{!pinned.contains($0.frame)}
        return ["progress":progress,"findings":notes.map{["frame":$0.frame,"fact":$0.text,"evidence":pinned.contains($0.frame)] as [String:Any]},
                "sourceFrames":pages.keys.sorted()]
    }
    func result(_ turn:DiveTurn) -> DiveAnswer? {
        guard let text=turn.answer else{return nil}
        var known=Set<String>(),sources=[String]()
        for frame in turn.sources {
            if let page=pages[frame],known.insert(page).inserted {sources.append("[\(frame)] \(page)")}
        }
        return DiveAnswer(text:text,sources:sources)
    }
}

struct DiveBudget {
    enum Limit:String,LocalizedError {
        case time="Time limit",frames="Frame limit",actions="Action limit"
        var errorDescription:String?{rawValue}
    }
    let steps:Int, frames:Int, seconds:Int
    private(set) var start:Double
    private var firstStep=0, firstFrame=0
    init(defaults:UserDefaults = .standard,now:Double=timeNow()) {
        func bound(_ key:String,_ fallback:Int,_ lo:Int,_ hi:Int)->Int {
            let object=defaults.object(forKey:key)
            let value:Int?
            if let text=object as? String {
                // NSArgumentDomain supplies strings; reject partial, fractional and whitespace input.
                value=Int(text,radix:10)
            } else if let number=object as? NSNumber,CFGetTypeID(number) != CFBooleanGetTypeID() {
                value=number as? Int
            } else {value=nil}
            return min(hi,max(lo,value ?? fallback))
        }
        steps=bound("diveSteps",20,5,80); frames=bound("diveFrames",28,8,120); seconds=bound("diveSeconds",240,30,900)
        start=now
    }
    mutating func renew(steps:Int,frame:Int,now:Double=timeNow()) {
        firstStep=steps;firstFrame=frame;start=now
    }
    func remaining(_ count:Int,_ frame:Int,now:Double=timeNow())->[String:Int] {
        ["steps":max(0,steps-count+firstStep),"frames":max(0,frames-frame+firstFrame),"seconds":max(0,seconds-Int(now-start))]
    }
    func checkTime(now:Double=timeNow()) throws {if now-start>=Double(seconds){throw Limit.time}}
    func checkFrame(_ frame:Int)throws {if frame-firstFrame>=frames {throw Limit.frames}}
    func checkStep(_ count:Int)throws {if count-firstStep>=steps {throw Limit.actions}}
}
