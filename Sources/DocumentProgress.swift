import AppKit

// The file check only supplies a permitted filename and verifies the result.
// No directory listing, window title or document contents enter the model request.
struct VisualFile {
    let url:URL
    let content:String
    // Separate literal text from the document specification before resolving
    // formats and directories. Never interpret its contents as commands.
    static func requested(_ instruction:String,root:URL?)throws->Self? {
        let marker=instruction.range(of:#"(?:文件内容|内容|正文)\s*(?:(?:是|为|写上|写入)\s*)?[:：]?\s*|(?:并|，|,|\s)(?:写入|写上|输入|填入|键入)\s*[:：]?\s*|\b(?:containing|with\s+(?:the\s+)?(?:text|content)|and\s+(?:write|type))\s*[:：]?\s*"#,options:[.regularExpression,.caseInsensitive])
        let goal=marker.map{String(instruction[..<$0.lowerBound])} ?? instruction
        guard BlankDocument.candidate(goal) else{return nil}
        var content=""
        if let marker {
            content=String(instruction[marker.upperBound...]).clean
            for (left,right) in [("「","」"),("“","”"),("\"","\""),("'","'"),("『","』")] where content.hasPrefix(left) && content.hasSuffix(right) && content.count>=2 {
                content=String(content.dropFirst().dropLast());break
            }
            guard !content.isEmpty,content.count<=240,content.rangeOfCharacter(from:.controlCharacters)==nil else{throw Problem("请指定单行文件内容，最多 240 字。")}
        }
        let range=goal.range(of:#"[a-zA-Z0-9_-]+(?:\.[a-zA-Z0-9_-]+)*\.[a-zA-Z0-9]+"#,options:.regularExpression)
        let name=range.map{String(goal[$0])} ?? ""
        for dir in BlankDocument.Folder.allCases where dir.names.contains(where:goal.lowercased().contains) {
            let suffixes=BlankDocument.literalSuffix(goal).map{[$0]} ?? Array(BlankDocument.types.keys)
            for ext in suffixes {
                let raw=String(decoding:try JSONEncoder().encode([dir.rawValue,ext,name]),as:UTF8.self)
                guard let plan=try? BlankDocument.decode(raw,goal:goal,allowLiteral:true) else{continue}
                let folder=try root ?? FileManager.default.url(for:dir.location,in:.userDomainMask,appropriateFor:nil,create:false)
                return try Self(url:plan.destination(in:folder),content:content)
            }
        }
        return nil
    }
    func verified()throws->Bool {
        if try BlankDocument.unused(url){return false}
        let a=try FileManager.default.attributesOfItem(atPath:url.path)
        guard a[.type] as? FileAttributeType == .typeRegular,
              (a[.size] as? NSNumber)?.intValue==content.utf8.count,
              try Data(contentsOf:url)==Data(content.utf8) else{
            throw Problem("文件内容与指令不符，未执行覆盖。")
        }
        return true
    }
}

// The planner chooses the action. Reject a misplaced filename before it can
// become document content and explain the missing step on the next frame.
struct DocumentProgress {
    private(set) var editor:CGWindowID?
    private(set) var saving=false
    private(set) var bodyEntered=false
    var content=""
    var phase:String {
        if saving {return "saveDialog"}
        if editor==nil {return "newDocument"}
        return content.isEmpty || bodyEntered ? "readyToSave":"enterContent"
    }
    func correction(_ action:DiveAction,window:CGWindowID,name:String)->String? {
        if action.row=="hotkey,cmd+n",editor != nil {return "本轮已新建文档，勿再次新建。"}
        if action.row=="hotkey,cmd+s" {
            if saving {return "已派发保存，请观察保存对话框和文件名。"}
            if editor != window {return "尚未在此窗口新建文档，不能保存已有文档。"}
            if phase=="enterContent" {return "尚未输入完整正文，先输入 documentText。"}
        }
        if [.type,.paste].contains(action.verb) {
            if !saving {
                if phase=="enterContent",editor==window,action.args.first==content {return nil}
                return "仅在本轮新建的编辑器中输入一次完整 documentText，不要把文件名输入正文。"
            }
            if action.args.first != name {return "仅在保存面板中全选文件名后输入完整 fileName。"}
        }
        return nil
    }
    mutating func dispatched(_ action:DiveAction,window:CGWindowID) {
        if action.row=="hotkey,cmd+n" {editor=window;bodyEntered=false}
        if !saving,[.type,.paste].contains(action.verb),editor==window,action.args.first==content {bodyEntered=true;return}
        if action.row=="hotkey,cmd+s" {saving=true}
        if !saving && ![.move,.canvas].contains(action.verb) && action.row != "hotkey,cmd+n" {editor=nil}
    }
}
