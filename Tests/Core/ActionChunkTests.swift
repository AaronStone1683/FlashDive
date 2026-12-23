import Foundation

@main struct CoreChecks {
    static func parse(_ text:String, enabled:Bool=true, space:Bool=true) throws -> ActionChunk {
        var parser=DiveRows(goal:"hello")
        return try ActionChunk(parser.feed(text,final:true), options:.init(enabled:enabled,finalSpace:space))
    }
    @MainActor static func main() async throws {
        if CommandLine.arguments.dropFirst().first=="--replay" {ProtocolReplay.run();return}
        let failure=Problem("Action chunk regression")
        var parser=DiveRows(goal:"")
        let first=try parser.feed("press,up\r\npress,le")
        let next=try parser.feed("ft\npress,left\npress,left\npress,down\npress,space",final:true)
        let plan=try ActionChunk(first+next,options:.init(enabled:true,finalSpace:true))
        guard plan.actions.count==6,plan.kind == .arrows,
              try parse("click,@放大\nclick,@放大").kind == .adjustment,
              try parse("press,enter",enabled:false).kind == .single,
              (try? parse("press,left\npress,space",space:false))==nil,
              (try? parse("press,left\npress,left",enabled:false))==nil,
              ActionChunk.permitsSpace("方向键和空格"),!ActionChunk.permitsSpace("不要按空格"),
              !ActionChunk.permitsSpace("avoid pressing space") else{throw failure}
        for line in ["press,enter","press,tab","press,esc","hotkey,cmd+s","type,hello","click,10,20","hangup","wait,100"] {
            guard (try? parse("press,right\n"+line))==nil else{throw failure}
        }
        for text in ["press,space\npress,left","press,left,3","click,1,2\nclick,2,2","click,1,2,double\nclick,1,2,double",String(repeating:"press,left\n",count:7)] {
            guard (try? parse(text))==nil else{throw failure}
        }
        var seen=[String]()
        try await plan.execute(interval:.zero) { i,a in
            guard i<1 else{return false};seen.append(a.row);return true
        }
        guard seen==["press,up"] else{throw failure}
        let task=Task { @MainActor in
            var sent=0
            do {try await plan.execute(interval:.zero) { _,_ in
                sent+=1;withUnsafeCurrentTask{$0?.cancel()};return true
            }} catch is CancellationError {return sent}
            return -1
        }
        guard try await task.value==1 else{throw failure}
        try await verifyTargets(plan)
        try DiveActionHistory.verify()
        print("CORE PASS · fragmented rows, bounds, mixed inputs, cancellation and partial execution")
    }
}
