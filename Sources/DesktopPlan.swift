import Foundation

/// Two operands, parsed without evaluating code. The result is checked against Calculator.
struct Calculation {
    let left:String
    let op:String
    let right:String
    let expected:Decimal
    var label:String {left+" "+op+" "+right}
    var expression:String {left+op+right}
    init(_ value:String)throws {
        var input=value.folded
        for (word,symbol) in [("乘以","×"),("乘","×"),("除以","÷"),("加上","+"),("减去","-"),("加","+"),("减","-"),("*","×"),("x","×"),("/","÷"),("−","-"),("＋","+")] {
            input=input.replacingOccurrences(of:word,with:symbol)
        }
        let pattern=#"^([0-9]{1,9}(?:\.[0-9]{1,6})?)([+×÷-])([0-9]{1,9}(?:\.[0-9]{1,6})?)$"#
        guard let m=try NSRegularExpression(pattern:pattern).firstMatch(in:input,range:NSRange(input.startIndex...,in:input)) else {
            throw Problem("请使用两个非负数的四则运算，例如 128 × 36。")
        }
        func part(_ i:Int)->String {(input as NSString).substring(with:m.range(at:i))}
        let locale=Locale(identifier:"en_US_POSIX")
        guard let a=Decimal(string:part(1),locale:locale),let b=Decimal(string:part(3),locale:locale) else {throw Problem("数字无效。")}
        left=NSDecimalNumber(decimal:a).stringValue;right=NSDecimalNumber(decimal:b).stringValue
        op=part(2)
        switch op {
        case "+":expected=a+b
        case "-":expected=a-b
        case "×":expected=a*b
        default:
            guard b != 0 else{throw Problem("除数不能为零。")}
            expected=a/b
        }
    }
    func matches(_ result:String)->Bool {
        guard let n=Decimal(string:result,locale:Locale(identifier:"en_US_POSIX")),
              result.range(of:#"^-?\d+(?:\.\d+)?$"#,options:.regularExpression) != nil else{return false}
        return n==expected || (op=="÷" && abs(expected-n)<=abs(expected)*Decimal(string:"0.000000000001")!)
    }
}

struct DesktopPlan {
    static let example="用计算器算 128 × 36，把结果保存为文本文件，再在 Finder 中显示"
    static let chain="用计算器算 128 × 36，保存为文本文件，在 Finder 选中，再把文件名写入文本编辑"
    enum Input {
        case settings(SettingsPane), recent(RecentFiles), math(Calculation), selection, text(String), web(String), folder(URL)
    }
    enum Output:String,Hashable {
        case sort="按名称排序",unique="去重",reverse="倒序",number="编号"
        case notes="新建备忘录", editor="文本编辑新草稿", file="新建 TXT", reveal="访达",selectedName="选中文件名"
    }
    let input:Input
    let outputs:[Output]
    var route:String {
        let first:String
        switch input {
        case .settings(let pane):first="系统设置 · "+pane.rawValue
        case .recent(let q):first=q.label
        case .math(let c): first="计算器 "+c.label
        case .selection:first="访达所选项名称"
        case .text:first="指定文字"
        case .folder(let u):first="访达 · "+u.lastPathComponent
        case .web:first="Safari 链接"
        }
        return ([first]+outputs.map(\.rawValue)).joined(separator:" → ")
    }
    var disclosure:String {
        if case .settings=input {return "只定位页面，不改动设置。"}
        if case .recent=input {
            if outputs.contains(.notes) {return "仅提取文件名，备忘录可能同步。"}
            return outputs.contains(.file) ? "只取文件名，在 ~/FlashDive 新建文件。":"仅提取文件名，不读取文件内容。"
        }
        if outputs.contains(.notes){return (outputs.contains(.file) ? "~/FlashDive · ":"")+"备忘录使用当前文件夹，可能同步。"}
        if outputs.contains(.file){return "仅在 ~/FlashDive 新建文件。"}
        return "使用本机辅助功能。"
    }

    static func candidate(_ text:String)->Bool {
        let s=text.folded
        guard !s.contains("；"),!s.contains(";"),!s.contains("\n"),
              !["输入","点击","按键","定位","键入","type","click"].contains(where:s.hasPrefix) else{return false}
        return ["备忘录","文本编辑","textedit","finder","访达","计算器","算一下","文本文件","保存为txt","存为txt"].contains(where:s.contains)
            || s.hasPrefix("计算") || s.hasPrefix("算") || s.range(of:#"^[0-9.]+[×÷+*/-][0-9.]+$"#,options:.regularExpression) != nil
    }

    init(_ goal:String)throws {
        if goal.hasPrefix("流程 "){self=try Self(workflow:goal);return}
        if goal.count<80,goal.contains("系统设置"),let pane=SettingsPane.parse(goal) {
            input = .settings(pane);outputs=[];return
        }
        if goal.count<=600,!goal.contains("「"),!goal.contains("“"),!goal.contains("\""),!goal.contains("链接"),!goal.contains("网址"),goal.contains("最近") || goal.contains("最新") {
            guard let workflow=try Self.recentSentence(goal) else{throw Problem("请指定文件夹、数量、扩展名和输出。")}
            self=try Self(workflow:workflow);return
        }
        let bad=Problem("请指定运算、访达选中项、网页链接或引号内文字，以及要新建的目标。")
        guard Self.candidate(goal),goal.count<=600 else{throw bad}
        var request=goal.clean
        let quote=try NSRegularExpression(pattern:#"[「“\"]([^」”\"]{1,500})[」”\"]"#)
        let ranges=quote.matches(in:request,range:NSRange(request.startIndex...,in:request))
        var literal:String?
        if let m=ranges.first {
            guard ranges.count==1 else{throw bad}
            literal=(request as NSString).substring(with:m.range(at:1))
            request=(request as NSString).replacingCharacters(in:m.range,with:" ")
        }
        let s=request.folded
        guard !["删除","不想","不要","别","不保存","不写","覆盖","替换","追加","发送","分享","移动","改名","清空","发给","上传","粘贴","剪贴板","已有","原来","旧的","发邮件","打开终端"].contains(where:s.contains) else {
            throw Problem("桌面任务只支持读取和新建，不修改已有内容。")
        }
        let finder=s.contains("finder") || s.contains("访达")
        let fromSelection=finder && ["选中","所选","选择的","选取"].contains(where:s.contains)
        let saving=["保存","存为","存成","写入","导出","新建","生成","创建"].contains(where:s.contains)
        let file=saving && ["文本文件","txt","文本档案"].contains(where:s.contains)
        let nameHandoff=file && finder && (s.contains("文件名写入") || s.contains("文件名整理到") || s.contains("文件名记录到"))
        let selection=fromSelection && !nameHandoff && !(file && s.contains("计算器"))
        let note=s.contains("备忘录")
        let editor=s.contains("文本编辑") || s.contains("textedit")
        let hasVerb=saving || ["记录","记到","记在","记入","写到","写进","记下","整理","放到","填入","放进","输入","写下"].contains(where:s.contains)
        guard !note && !editor || hasVerb else{throw bad}
        var destinations=[Output]()
        guard !(editor && note),!file || (!note && !editor) || nameHandoff else{throw Problem("请明确指定唯一的写入目标。")}
        if file {
            guard !s.contains("命名"),!s.contains("取名"),!s.contains("桌面"),!s.contains("文稿"),!s.contains("下载目录"),!s.contains("下载文件夹"),!s.contains("~/"),!s.contains(".txt") else{throw Problem("目前仅支持自动命名，文件保存在 ~/FlashDive。")}
            destinations.append(.file)
            if finder && (!selection || s.contains("显示") || s.contains("定位")) {destinations.append(.reveal)}
            if nameHandoff {
                guard !selection,editor || note else{throw bad}
                destinations.append(.selectedName)
            }
        }
        if editor {destinations.append(.editor)}
        if note {destinations.append(.notes)}
        if let literal {
            guard !destinations.isEmpty,!selection,!s.contains("计算器"),!literal.clean.isEmpty else{throw bad}
            input = .text(literal)
        } else if selection {
            guard !s.contains("内容"),!s.contains("正文"),!s.contains("计算器") else{throw bad}
            input = .selection
        } else if !destinations.isEmpty,s.contains("链接") || s.contains("网址") {
            guard let cut=request.range(of:#"[,，]\s*(?:再|然后|并)?(?:将|把|保存|记录|写|新建|存)"#,options:.regularExpression) else{throw bad}
            let part=String(request[..<cut.lowerBound]).clean
            _=try WebPolicy(part)
            input = .web(part)
        } else if finder && !file && destinations.isEmpty {
            let folders=[("下载", "Downloads"),("桌面","Desktop"),("文稿","Documents"),("图片","Pictures"),("影片","Movies"),("音乐","Music"),("flashdive","FlashDive"),("glide","Glide")]
            guard let folder=folders.first(where:{s.contains($0.0)}),!s.contains("查找"),!s.contains("搜索"),!s.contains("."),!s.contains("/") else{throw bad}
            input = .folder(FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(folder.1,isDirectory:true))
        } else {
            let math=try NSRegularExpression(pattern:#"[0-9.]+\s*(?:[+＋−×÷*/xX-]|乘以?|除以|加上?|减去?)\s*[0-9.]+"#)
            let matches=math.matches(in:request,range:NSRange(request.startIndex...,in:request))
            guard let m=matches.first,matches.count==1 else{throw bad}
            let extra=(request as NSString).replacingCharacters(in:m.range,with:"")
            guard extra.range(of:#"[0-9()（）%％+−×÷*/=-]"#,options:.regularExpression)==nil else{throw Problem("暂不支持多项算式、括号、负数或百分号。")}
            input = .math(try Calculation((request as NSString).substring(with:m.range)))
        }
        outputs=destinations
    }
}
