import Foundation

/// Offline validation of recorded action replies only. No provider, screen,
/// AppKit, OCR, or dispatched input. Never echo the goal or generated text.
enum ProtocolReplay {
    private struct Sample:Decodable {
        let goal:String
        let reply:String
        let enabled:Bool
        let finalSpace:Bool
    }
    static func run() {
        var index=0
        while let row=readLine() {
            index+=1
            do {
                guard row.utf8.count<=32768 else{throw Problem("oversize")}
                let item=try JSONDecoder().decode(Sample.self,from:Data(row.utf8))
                var parser=DiveRows(goal:item.goal)
                let actions=try parser.feed(item.reply,final:true)
                let config=ActionChunk.Options(enabled:item.enabled,finalSpace:item.finalSpace && ActionChunk.permitsSpace(item.goal))
                let plan=try ActionChunk(actions,options:config)
                print("{\"sample\":\(index),\"format\":true,\"kind\":\"\(plan.kind)\",\"count\":\(actions.count)}")
            }catch{
                print("{\"sample\":\(index),\"format\":false}")
            }
        }
    }
}
