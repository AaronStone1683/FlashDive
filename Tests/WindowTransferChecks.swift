import AppKit

// No access to other windows or credentials. --model uses an Ark key on stdin
// for synthetic screenshots only. No mouse or keyboard events are posted.
struct Runner {
    @MainActor static func main() {
        NSApplication.shared.setActivationPolicy(.prohibited)
        Task {
            do {
                try verify()
                let online=CommandLine.arguments.contains("--model")
                let key=online ? (readLine() ?? ""):""
                for goal in ["把当前页面的标题复制到 FlashDivePad","把刚才的标题复制到 FlashDivePad","在 FlashDiveReader 查看第一篇文章，把标题写到 FlashDivePad"] {
                    try await run(goal,key:key,online:online)
                }
                exit(0)
            } catch {print("TRANSFER FAIL",error.localizedDescription);exit(1)}
        }
        NSApplication.shared.run()
    }

    @MainActor static func verify() throws {
        let list=["FlashDiveReader","FlashDivePad","Notes","TextEdit"].map{AppTarget(url:URL(fileURLWithPath:"/tmp/"+$0+".app"),id:"com.apple."+$0,name:$0)}
        guard WindowTransfer.destinations("复制到 TextEdit",list:list,hasSelection:true).first?.name=="TextEdit",
              WindowTransfer.destinations("Copy to Notes",list:list,hasSelection:true).first?.name=="Notes",
              WindowTransfer.destinations("Copy to Notes and send",list:list,hasSelection:true).isEmpty else{throw Problem("Selection routing")}
        for (goal,destination) in [
            ("打开浏览器，进入知乎主页，把第一个帖子的标题加到备忘录里","Notes"),
            ("把这个标题放入备忘录","Notes"),("将当前页面的标题写到备忘录","Notes"),
            ("把知乎上第一个帖子的标题放入备忘录","Notes"),("把标题粘贴到文本编辑","TextEdit"),
            ("在 FlashDiveReader 查看第一篇文章，把标题写到 FlashDivePad","FlashDivePad"),
            ("Copy this title to Notes","Notes"),("Copy previous results to Notes","Notes"),
            ("把刚才的搜索结果复制到备忘录","Notes"),("把这段文字放进文本编辑","TextEdit")
        ] {
            guard WindowTransfer.destinations(goal,list:list).map(\.name)==[destination] else{throw Problem(goal)}
        }
        for invalid in ["不要把刚才的结果复制到备忘录","复制当前页面验证码到备忘录","把标题放入备忘录并发送","打开备忘录","搜索「把标题复制到备忘录」","把标题复制到 Notes and to TextEdit"] {
            guard WindowTransfer.destinations(invalid,list:list).count != 1 else{throw Problem("Invalid route "+invalid)}
        }
        for invalid in ["collect,0","collect,1,1","collect,97","collect,1,2,3,4","collect,abc","collect,1\npaste,test"] {
            guard (try? DiveAction(invalid,goal:""))==nil else{throw Problem("Invalid selection")}
        }
        guard !WindowTransfer.writeGoal("打开浏览器，进入知乎主页，把第一个帖子的标题加到备忘录里").contains("知乎"),
              !TaskMemory.copyable("密码 123456") else{throw Problem("Source instruction leaked")}
        let batch=try WindowTransfer.merge(["Gamma","Delta"],into:["Alpha","Beta"],count:4)
        guard batch.count==4,WindowTransfer.requestedCount("请复制前五条结果")==5,
              WindowTransfer.requestedCount("复制第五条标题")==nil,
              WindowTransfer.requestedCount("Copy top 6 items")==6,
              (try? WindowTransfer.merge(["A lpha"],into:batch,count:6))==nil,
              (try? WindowTransfer.merge(["Fifth"],into:batch,count:4))==nil,
              (try? WindowTransfer.merge(["password 123"],into:[],count:2))==nil else{throw Problem("Batch collection")}
        print("BATCH PASS · ordinal vs cardinal, de-duplication, bounds, sensitive items")
        print("ROUTE PASS · bilingual destinations, direct and follow-up, rejection and bounds")
    }

    @MainActor static func image(_ lines:[(String,Int,Int)]) throws -> CGImage {
        guard let frame=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:730,pixelsHigh:480,bitsPerSample:8,
            samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0),
            let graphics=NSGraphicsContext(bitmapImageRep:frame) else{throw Problem("Test image")}
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current=graphics
        NSColor.white.setFill();NSRect(x:0,y:0,width:730,height:480).fill()
        for (text,y,size) in lines {
            (text as NSString).draw(at:NSPoint(x:40,y:y),withAttributes:[.font:NSFont.systemFont(ofSize:CGFloat(size)),.foregroundColor:NSColor.black])
        }
        NSGraphicsContext.restoreGraphicsState()
        guard let result=frame.cgImage else{throw Problem("Missing test image")}
        return result
    }
    @MainActor static func run(_ goal:String,key:String,online:Bool) async throws {
        let title="为什么海水是蓝色的？"
        let source=try image([("今日讨论",390,17),(title,298,34),("光在水中传播时，不同颜色被吸收的程度不同。",230,21),("更多文章",130,16),("为什么天空会变红？",90,20)])
        let lines=WindowTransfer.candidates(try await recognize(source))
        guard let n=lines.firstIndex(where:{WindowTransfer.normalized($0.text)==WindowTransfer.normalized(title)}) else{throw Problem("OCR: "+lines.map(\.text).joined(separator:", "))}
        var input:Ark.Object=["goal":goal,"app":"FlashDiveReader","apps":["FlashDiveReader"],"history":[],"sourceLines":WindowTransfer.labels(lines)]
        func plan(_ policy:String,_ frame:CGImage)async throws->String {
            let jpeg=NSBitmapImageRep(cgImage:frame).representation(using:.jpeg,properties:[.compressionFactor:0.82])
            let json=String(decoding:try JSONSerialization.data(withJSONObject:input),as:UTF8.self)
            let request=try DiveModel.ark.request(policy:DiveAction.rules+"\n"+policy,input:json,jpeg:jpeg,key:key)
            return try await Ark.streamPlan(request,progress:{_ in}).0.clean
        }
        let pick=online ? try await plan(WindowTransfer.readPolicy,source):"collect,"+String(n+1)
        let action=try DiveAction(pick,goal:goal)
        guard action.verb == .collect,action.args==[String(n+1)] else{throw Problem("Wrong selection: "+pick)}
        let value=lines[n].text
        input=["goal":WindowTransfer.writeGoal(goal),"app":"FlashDivePad","apps":["FlashDivePad"],"history":[],"memoryTransfer":["source":"FlashDiveReader","kind":"visibleText","values":[value]] as Ark.Object,"insertedCount":0]
        let dest=try image([("新的空白笔记",352,28),("|",262,24)])
        var row=online ? try await plan(WindowTransfer.writePolicy,dest):"paste,@1"
        if row.hasPrefix("click,") {
            input["history"]=[row];input["change"]="Empty editor focused"
            row=try await plan(WindowTransfer.writePolicy,dest)
        }
        let insert=try DiveAction(row,goal:goal,values:["@1",value])
        guard [.type,.paste].contains(insert.verb),["@1",value].contains(insert.args.first ?? "") else{throw Problem("No insertion: "+row)}
        let updated=try image([("新的空白笔记",352,28),(value,262,24)])
        guard WindowTransfer.visible(value,in:try await recognize(updated)),
              !WindowTransfer.visible(value,in:try await recognize(dest)) else{throw Problem("Verification mismatch")}
        print(online ? "DEEPSEEK":"LOCAL",goal,pick,insert.verb.rawValue,"OCR PASS")
    }
}
