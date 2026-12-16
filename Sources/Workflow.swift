import Foundation

/// File discovery is non-recursive. Only names and modification times enter the workflow.
struct RecentFiles {
    static let roots=["下载":"Downloads","文稿":"Documents","桌面":"Desktop","图片":"Pictures","音乐":"Music","影片":"Movies"]
    let folder:String
    let ext:String
    let count:Int
    var label:String {"\(folder) · 最近修改的 \(count) 个 \(ext.uppercased())"}
    init(_ folder:String,_ ext:String,_ count:Int)throws {
        guard Self.roots[folder] != nil,ext.range(of:"^[a-zA-Z0-9]{1,12}$",options:.regularExpression) != nil,
              (1...50).contains(count) else{throw Problem("请指定常用文件夹、扩展名和 1 到 50 个文件。")}
        self.folder=folder;self.ext=ext.lowercased();self.count=count
    }

    func names(home:URL)async throws->[String] {
        try Task.checkCancellation()
        guard let name=Self.roots[folder] else{throw Problem("无法定位源目录。")}
        let root=home.appendingPathComponent(name,isDirectory:true)
        let keys:Set<URLResourceKey>=[.isRegularFileKey,.isSymbolicLinkKey,.contentModificationDateKey,.isHiddenKey,.isAliasFileKey]
        let info=try root.resourceValues(forKeys:[.isDirectoryKey,.isSymbolicLinkKey])
        guard info.isDirectory==true,info.isSymbolicLink==false else{throw Problem("无法确认文件夹，已停止。")}
        let files=try FileManager.default.contentsOfDirectory(at:root,includingPropertiesForKeys:Array(keys),options:.skipsHiddenFiles)
        var found=[(Date,String)]()
        for u in files where u.pathExtension.lowercased()==ext {
            try Task.checkCancellation()
            let v=try u.resourceValues(forKeys:keys)
            guard v.isRegularFile==true,v.isSymbolicLink==false,v.isHidden != true,v.isAliasFile != true,
                  let date=v.contentModificationDate else{continue}
            let name=u.lastPathComponent
            guard !name.unicodeScalars.contains(where:{CharacterSet.controlCharacters.contains($0) || CharacterSet.newlines.contains($0)}) else{throw Problem("文件名包含控制字符，已停止。")}
            found.append((date,name))
        }
        guard !found.isEmpty else{throw Problem("目录中没有匹配的普通文件，未创建输出。")}
        return found.sorted{ $0.0==$1.0 ? $0.1<$1.1:$0.0>$1.0 }.prefix(count).map{$0.1}
    }
}

extension DesktopPlan {
    static let recentExample="打开下载文件夹，找到最近的三个 PDF，把文件名整理到文本编辑"
    static let workflowExample="流程 最近 下载 pdf 3 → 编号 → TXT → 访达"
    static func recentSentence(_ line:String)throws -> String? {
        let p=#"^(?:请|帮我|请帮我)?(?:打开|在|从|把|将)?(?:访达|finder)?(?:中的?|里的?)?(下载|桌面|文稿|图片|音乐|影片)(?:文件夹|目录)?[里中]?[，,]?(?:查找|找到|列出|获取|把|将)?(?:最近|最新)(?:修改)?的?([0-9]{1,2}|[一二两三四五六七八九十])(?:个|份)?\.?([a-z0-9]{1,12})(?:文件|文档)?[，,]?(?:并|再)?(?:把|将)?(?:这些)?(?:文件名|名称|名字)?(?:按名称排序)?(编号)?(?:整理|保存|列|写|放|记录|导出|存)(?:为|到|入|进|在)(?:一个|一份)?(?:新建的|新)?(文本编辑|textedit|备忘录|文本文件|txt)[。！!]?$"#
        let s=line.folded
        guard let m=try NSRegularExpression(pattern:p).firstMatch(in:s,range:NSRange(s.startIndex...,in:s)) else{return nil}
        func group(_ i:Int)->String {(s as NSString).substring(with:m.range(at:i))}
        let chinese=["一":1,"二":2,"两":2,"三":3,"四":4,"五":5,"六":6,"七":7,"八":8,"九":9,"十":10]
        let n=Int(group(2)) ?? chinese[group(2)] ?? 0
        let target=["文本编辑":"文本编辑","textedit":"文本编辑","备忘录":"备忘录","文本文件":"TXT","txt":"TXT"]
        var steps=["流程 最近 \(group(1)) \(group(3)) \(n)"]
        if s.contains("按名称排序"){steps.append("排序")}
        if m.range(at:4).location != NSNotFound{steps.append("编号")}
        guard let output=target[group(5)] else{return nil}
        steps.append(output)
        return steps.joined(separator:" → ")
    }

    // Parse the whole workflow and validate all transitions before invoking any app.
    init(workflow line:String)throws {
        let bad=Problem("流程不完整或顺序有误。示例为「"+Self.workflowExample+"」。")
        guard line.hasPrefix("流程 "),line.count<=600,line.rangeOfCharacter(from:.controlCharacters)==nil else{throw bad}
        let parts=line.dropFirst(3).components(separatedBy:"→").map{$0.clean}
        guard (2...8).contains(parts.count),let first=parts.first,!parts.contains("") else{throw bad}
        let words=first.split(separator:" ").map(String.init)
        if words.count==4,words[0]=="最近",let n=Int(words[3]) {
            input = .recent(try RecentFiles(words[1],words[2],n))
        }else if first=="访达所选"{input = .selection}
        else if first.hasPrefix("计算 "){input = .math(try Calculation(String(first.dropFirst(3))))}
        else if first.hasPrefix("网页 "){
            let goal=String(first.dropFirst(3)).clean
            _=try WebPolicy(goal)
            input = .web(goal)
        }else if first.hasPrefix("文字「"),first.hasSuffix("」"),first.count>4 {
            let literal=String(first.dropFirst(3).dropLast())
            guard !literal.clean.isEmpty,!literal.contains("」"),!literal.contains("「") else{throw bad}
            input = .text(literal)
        }else{throw bad}
        let commands:[String:Output]=["编号":.number,"排序":.sort,"去重":.unique,"倒序":.reverse,
                                      "TXT":.file,"访达":.reveal,"文件名":.selectedName,"备忘录":.notes,"文本编辑":.editor]
        var path=[Output]()
        for part in parts.dropFirst(){
            guard let step=commands[part],!path.contains(step) else{throw bad}
            switch path.last {
            case .file: guard step == .reveal else{throw bad}
            case .reveal: guard step == .selectedName else{throw bad}
            case .editor,.notes: throw bad
            default: guard step != .reveal,step != .selectedName else{throw bad}
            }
            path.append(step)
        }
        guard let end=path.last,[Output.file,.editor,.notes,.reveal].contains(end) else{throw bad}
        outputs=path
    }
}

extension DesktopPlan.Output {
    func transform(_ value:String)throws->String {
        let lines=value.components(separatedBy:"\n")
        var seen=Set<String>()
        switch self {
        case .sort:return lines.sorted{$0.localizedStandardCompare($1) == .orderedAscending}.joined(separator:"\n")
        case .reverse:return lines.reversed().joined(separator:"\n")
        case .unique:return lines.filter{seen.insert($0).inserted}.joined(separator:"\n")
        case .number:return lines.enumerated().map{"\($0.offset+1). \($0.element)"}.joined(separator:"\n")
        default:throw Problem("不是文本处理动作。")
        }
    }
}

extension DesktopPlan {
    func checkOrder(for goal:String)throws {
        guard case .recent=input else{return}
        let s=goal.folded
        if ["由新到旧","从新到旧","最新在前","最新的在前","newestfirst"].contains(where:s.contains),
           outputs.contains(.sort) || outputs.contains(.reverse) {
            throw Problem("计划改变了指定的时间顺序，未执行。最近文件默认按修改时间从新到旧排列。")
        }
    }
    var needsAX:Bool {
        switch input {
        case .text,.recent:return !Set(outputs).isDisjoint(with:[.editor,.notes,.reveal])
        default:return true
        }
    }
}
