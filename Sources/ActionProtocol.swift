import Foundation

struct Problem: LocalizedError {
    let errorDescription: String?
    init(_ s:String){errorDescription=s}
}
extension String {
    var clean: String {trimmingCharacters(in:.whitespacesAndNewlines)}
    var folded: String {lowercased().filter { !$0.isWhitespace }}
}

enum DiveVerb:String,CaseIterable {
    case click,drag,move,scroll,type,press,hotkey,paste
    case launch,spotlight,space_left,space_right
    case canvas,confirm,wait,screenshot,hangup,answer,collect
}

struct DiveAction:Equatable {
    let verb:DiveVerb
    let args:[String]
    var row:String {([verb.rawValue]+args).joined(separator:",")}
    var point:Bool {[.click,.move,.drag,.scroll,.canvas].contains(verb)}
    static let keys:[String:UInt16]=["enter":36,"tab":48,"space":49,"esc":53,"left":123,"right":124,"down":125,"up":126]
    static let shortcuts:[String:UInt16]=["cmd+n":45,"cmd+s":1,"cmd+l":37,"cmd+t":17,"cmd+f":3,"cmd+a":0,"cmd+,":43,"cmd+shift+n":45,"cmd+shift+d":2,"cmd+shift+o":31,"cmd+alt+l":37]
    init(_ line:String,goal:String,values:Set<String>=[],allowGenerated:Bool=false)throws {
        let bad=Problem("模型动作格式或参数不在当前协议内。")
        guard !line.isEmpty,line.utf8.count<=1024,line.rangeOfCharacter(from:.controlCharacters)==nil else{throw bad}
        let pair=line.split(separator:",",maxSplits:1,omittingEmptySubsequences:false)
        guard let v=DiveVerb(rawValue:String(pair[0]).clean.lowercased()) else{throw bad}
        var rest=pair.count==2 ? String(pair[1]).clean:""
        if v == .hotkey || v == .press {rest=rest.lowercased().replacingOccurrences(of:"command+",with:"cmd+")}
        let a=pair.count==2 ? rest.split(separator:",",maxSplits:v == .canvas ? 2:Int.max,omittingEmptySubsequences:false).map{String($0).clean}:[]
        func number(_ i:Int,_ range:ClosedRange<Int>)->Bool {
            guard a.indices.contains(i),let n=Int(a[i]),String(n)==a[i] else{return false}
            return range.contains(n)
        }
        verb=v
        switch v {
        case .click,.move,.drag,.scroll,.canvas:
            if v == .click,a.count==1,a[0].hasPrefix("@"),(2...65).contains(a[0].count){break}
            let count=v == .drag ? 4:v == .move ? 2:3
            guard a.count==count || (v == .click && a.count==2),
                  (0..<(v == .drag ? 4:2)).allSatisfy({number($0,0...1000)}) else{throw bad}
            if v == .scroll && (!number(2,-6...6) || a[2]=="0"){throw bad}
            if v == .canvas && !(1...64).contains(a[2].count){throw bad}
            if v == .click && a.count==3 && !["left","right","double"].contains(a[2]){throw bad}
        case .type,.paste:
            guard Self.permittedInput(rest,goal:goal,values:values) || (allowGenerated && (1...240).contains(rest.count) && !rest.lowercased().hasSuffix(",enter") && !rest.lowercased().hasSuffix(",return")) else{throw Problem("输入协议只接受指令原文或公开域名，回车必须另起一轮。")}
            args=[rest];return
        case .hotkey:
            guard Self.shortcuts[rest] != nil else{throw bad}
            args=[rest];return
        case .press:guard Self.keys[rest] != nil else{throw bad}
        case .launch:guard a.count==1,!rest.isEmpty,rest.count<=80 else{throw bad}
        case .collect:
            guard (1...3).contains(a.count),Set(a).count==a.count,a.indices.allSatisfy({number($0,1...96)}) else{throw bad}
        case .answer:
            guard (1...240).contains(rest.count),!rest.unicodeScalars.contains(where:{$0.properties.generalCategory == .format}) else{throw bad}
            args=[rest];return
        case .confirm:guard rest.count<=120 else{throw bad}
        case .wait:guard a.isEmpty || (a.count==1 && number(0,100...30000)) else{throw bad}
        case .space_left,.space_right,.spotlight,.screenshot,.hangup:guard a.isEmpty else{throw bad}
        }
        args=a
    }
    static func permittedInput(_ rest:String,goal:String,values:Set<String>)->Bool {
        guard (1...240).contains(rest.count),
              !rest.lowercased().hasSuffix(",enter"),!rest.lowercased().hasSuffix(",return") else{return false}
        if (!goal.isEmpty && goal.localizedCaseInsensitiveContains(rest)) || values.contains(rest) {return true}
        return !goal.isEmpty && publicAddress(rest)
    }
    static func publicAddress(_ raw:String)->Bool {
        guard !raw.contains(where:\.isWhitespace),raw.contains("."),!raw.contains("@"),
              !raw.lowercased().hasPrefix("http://"),
              let u=URL(string:raw.contains("://") ? raw:"https://"+raw),
              u.scheme=="https",u.user==nil,u.password==nil,u.port==nil,
              let host=u.host?.lowercased(),
              host.range(of:#"^(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,24}$"#,options:.regularExpression) != nil,
              let suffix=host.split(separator:".").last,
              !["local","localhost","lan","test","invalid","internal","home","arpa","onion"].contains(String(suffix)),
              !host.hasSuffix(".localhost"),!host.hasSuffix(".localdomain"),
              !["exe","dmg","pkg","sh","command","app","msi","bat","apk"].contains(u.pathExtension.lowercased()) else{return false}
        let path=(u.path.removingPercentEncoding ?? u.path).lowercased()
        return path.range(of:#"(^|[/_.-])(login|signin|signup|logout|signout|admin|register|account|settings|checkout|cart|purchase|delete|remove|unsubscribe|download|oauth|auth|pay|reset|confirm|subscribe|token|authorize|billing)([/_.-]|$)"#,options:.regularExpression)==nil
    }
    func isNearbyClick(_ other:Self)->Bool {
        guard verb == .click,other.verb == .click,args.count>=2,other.args.count>=2,args.dropFirst(2)==other.args.dropFirst(2),
              let x=Int(args[0]),let y=Int(args[1]),let ox=Int(other.args[0]),let oy=Int(other.args[1]) else{return false}
        return abs(x-ox)<=10 && abs(y-oy)<=10
    }
}

struct DiveRows {
    private var pending="",count=0
    private var ended=false
    let goal:String
    let values:Set<String>
    init(goal:String,values:Set<String>=[]){self.goal=goal;self.values=values}
    mutating func feed(_ chunk:String,final:Bool=false)throws->[DiveAction] {
        pending+=chunk
        guard pending.utf8.count<=4096 else{throw Problem("动作流过长。")}
        var rows=[DiveAction]()
        while let i=pending.utf8.firstIndex(of:10) {
            let row=String(decoding:pending.utf8[..<i],as:UTF8.self).clean
            pending=String(decoding:pending.utf8[pending.utf8.index(after:i)...],as:UTF8.self)
            if !row.isEmpty{rows.append(try accept(row))}
        }
        if final && !pending.clean.isEmpty {rows.append(try accept(pending.clean));pending=""}
        if final && count==0 {throw Problem("没有收到动作。")}
        return rows
    }
    private mutating func accept(_ row:String)throws->DiveAction {
        guard !ended,count<ActionChunk.limit else{throw Problem("动作协议：本轮动作超限或结束后仍有动作。")}
        if CommandLine.arguments.contains("--dive-test"){print("MODEL",row.prefix(140));fflush(stdout)}
        let action=try DiveAction(row,goal:goal,values:values)
        ended=[.collect,.answer,.hangup,.confirm,.spotlight,.space_left,.space_right].contains(action.verb)
        count+=1
        return action
    }
}
