import AppKit

@MainActor enum WorkflowChecks {
    static func seed(_ home:URL)throws {
        let manager=FileManager.default
        let folder=home.appendingPathComponent("Downloads")
        try manager.createDirectory(at:folder,withIntermediateDirectories:true)
        for (i,name) in ["old.pdf","Dive-A.pdf","Dive-C.PDF","Dive-B.pdf","skip.txt",".hidden.pdf"].enumerated() {
            let path=folder.appendingPathComponent(name)
            try Data("fixture".utf8).write(to:path,options:.withoutOverwriting)
            try manager.setAttributes([.modificationDate:Date(timeIntervalSince1970:1700000000+Double(i)*100)],ofItemAtPath:path.path)
        }
        try manager.createDirectory(at:folder.appendingPathComponent("dir.pdf"),withIntermediateDirectories:false)
        try manager.createSymbolicLink(at:folder.appendingPathComponent("link.pdf"),withDestinationURL:folder.appendingPathComponent("old.pdf"))
    }
    static let names="Dive-B.pdf\nDive-C.PDF\nDive-A.pdf"
    static func run(_ dir:URL)async throws {
        let bad=Problem("工作流校验失败")
        guard try DesktopPlan(DesktopPlan.recentExample).outputs==[.editor],
              try DesktopPlan("将文稿里最近修改的2份docx文件编号保存为TXT").outputs==[.number,.file],
              try DesktopPlan(DesktopPlan.workflowExample).outputs==[.number,.file,.reveal],
              try DesktopPlan("流程 访达所选 → 去重 → 排序 → 倒序 → 编号 → TXT → 访达").outputs==[.unique,.sort,.reverse,.number,.file,.reveal],
              try DesktopPlan("流程 计算 42*7 → TXT → 访达 → 文件名 → 文本编辑").outputs==[.file,.reveal,.selectedName,.editor],
              try DesktopPlan("流程 网页 打开 python.org，进入社区 → 备忘录").outputs==[.notes],
              case .settings(.displays)=try DesktopPlan("打开系统设置，找到显示器设置页面").input,
              try DesktopPlan.Output.unique.transform("a\nb\na")=="a\nb" else{throw bad}
        let simple=try WebPolicy("打开浏览器搜索2048")
        let result=try WebPolicy("打开浏览器搜索2048，找一个能在线玩的版本")
        let other=try WebPolicy("搜索 Swift，找到一篇入门教程")
        let demo=URL(string:"https://example.org/learn")!
        let target=BrowseTicket.Link(name:"Swift guide",url:demo)
        let old=BrowseTicket(generation:1,url:demo,title:"guide",links:[target])
        let new=BrowseTicket(generation:2,url:demo,title:"guide",links:[target])
        let changed=BrowseTicket(generation:1,url:demo,title:"guide",links:[.init(name:"other",url:demo)])
        let clues=try LinkHints(#"["Swift Guide","入门"]"#,query:"Swift")
        guard simple.searchOnly,simple.parallelGoal==nil,result.brand=="2048",!result.searchOnly,
              !result.eligible("2048 - 滑动棋盘",demo,root:nil),
              result.eligible("Play 2048 Online",demo,root:nil),
              result.parallelGoal=="能在线玩的版本",other.resultGoal=="入门教程",
              (try WebPolicy("搜索 DeepSeek，进入官网，找到 API 文档")).parallelGoal==nil,
              other.eligible("Swift Guide",demo,root:nil),!other.eligible("Swift 下载",demo,root:nil),
              other.resultLanding(url:demo,title:"Swift guide",heading:"",label:"Swift guide"),
              !other.resultLanding(url:demo,title:"Elsewhere",heading:"",label:"Swift guide"),
              clues.unique(in:["Swift guide","Other"],exact:false)==1,
              clues.unique(in:["Swift guide","Swift 入门"],exact:false)==nil,
              (try? LinkHints(#"["https://example.org"]"#,query:"Swift"))==nil,
              old.permits(1,live:old),!old.permits(1,live:new),!old.permits(1,live:changed),!old.permits(2,live:old),
              HintRun(hints:nil,start:10,end:13).overlap(11,14)==2 else{throw bad}
        print("PARALLEL PASS · 纯搜索、语义搜索、歧义、落地页、过期决策")
        let inconsistent=try DesktopPlan("流程 最近 下载 pdf 3 → 倒序 → TXT")
        guard (try? inconsistent.checkOrder(for:"从新到旧"))==nil else{throw bad}
        for wrong in ["流程 最近 ../ pdf 3 → TXT","流程 最近 下载 pdf 0 → 文本编辑","流程 最近 桌面 jpg 51 → TXT",
                      "流程 访达所选 → 编号","流程 访达所选 → 访达","流程 计算 7*12 → 文本编辑 → TXT",
                      "流程 计算 1+1 → TXT → 文件名 → 备忘录","流程 文字「x」 → TXT → 访达 → 文件名 → TXT",
                      "流程 文字「a」 → TXT → 删除","流程 访达所选 → 排序 → 排序 → TXT",
                      "打开系统设置，找到显示器设置页面，修改分辨率","把下载里最近三份 PDF 内容写入备忘录"] {
            guard (try? DesktopPlan(wrong))==nil else{throw bad}
        }
        let home=dir.appendingPathComponent(UUID().uuidString,isDirectory:true)
        try seed(home)
        let plan=try DesktopPlan("流程 最近 下载 pdf 3 → 排序 → 倒序 → 编号 → TXT")
        let task=DesktopAgent(folder:home.appendingPathComponent("out"),home:home,report:{_,_ in})
        let start=timeNow()
        _=try await task.run(plan){_ in throw bad}
        guard !plan.needsAX,let out=task.file,try String(contentsOf:out,encoding:.utf8)=="1. Dive-C.PDF\n2. Dive-B.pdf\n3. Dive-A.pdf\n" else{throw bad}
        print(String(format:"WORKFLOW PASS · 文件名 → 排序 → 倒序 → 编号 → TXT · %.2f ms",(timeNow()-start)*1000))
        let missing=try DesktopPlan("流程 最近 下载 jpg 2 → TXT")
        let dummy=DesktopAgent(folder:home.appendingPathComponent("empty"),home:home,report:{_,_ in})
        do{_=try await dummy.run(missing){_ in throw bad};throw CancellationError()}catch is Problem{}
        guard dummy.file==nil else{throw bad}
        var stream=Ark.PlanStream()
        func packet(_ text:String,_ finish:String?=nil,_ model:String=Ark.model)throws->String {
            var item:Ark.Object=["index":0,"delta":["content":text]]
            item["finish_reason"]=finish
            let obj:Ark.Object=["model":model,"choices":[item]]
            return String(decoding:try JSONSerialization.data(withJSONObject:obj),as:UTF8.self)
        }
        func rejects(_ body:()throws->String?)->Bool {
            do{_=try body();return false}catch{return true}
        }
        guard try stream.consume(packet("流程 最近 下载 pdf 3"))=="流程 最近 下载 pdf 3" else{throw bad}
        guard (try? stream.finish())==nil else{throw bad}
        guard try stream.consume(packet(" → 编号 → TXT","stop"))==" → 编号 → TXT" else{throw bad}
        guard try stream.finish()=="流程 最近 下载 pdf 3 → 编号 → TXT",
              rejects({try stream.consume(packet("extra"))}) else{throw bad}
        var invalid=Ark.PlanStream()
        guard rejects({try invalid.consume(packet("x","stop","other"))}),
              rejects({try invalid.consume(packet("x","length"))}),
              rejects({try invalid.consume(#"{"model":"\#(Ark.model)","choices":[{"index":false,"delta":{"content":"x"},"finish_reason":"stop"}]}"#)}) else{throw bad}
        print("PLAN STREAM PASS · 分片、截断、额外步骤、模型校验")
    }
}

extension Delegate {
    func verifyWorkflow(_ dir:URL) async {
        do {
            let home=dir.appendingPathComponent(UUID().uuidString,isDirectory:true)
            try WorkflowChecks.seed(home)
            session.text=DesktopPlan.recentExample
            try await Task.sleep(for:.milliseconds(300))
            _=try snapshot(dir.appendingPathComponent("workflow-start.png"))
            guard session.desktop != nil else{throw Problem("任务解析失败")}
            session.startDesktop(directory:home.appendingPathComponent("out"),home:home)
            await session.operation?.value
            for row in session.rows.reversed(){print(row.detail,row.title)}
            print(session.note)
            guard !session.alert,let editor=NSWorkspace.shared.frontmostApplication,editor.bundleIdentifier=="com.apple.TextEdit",
                  let field=DesktopAX(editor).focused,DesktopAX.string(field,"AXValue").clean==WorkflowChecks.names else{throw Problem("未匹配修改时间顺序")}
            if session.compact {Console(s:session).resize()}
            try await Task.sleep(for:.milliseconds(350))
            _=try snapshot(dir.appendingPathComponent("workflow-done.png"))
            print("EDITOR PASS");exit(0)
        }catch{print("EDITOR FAIL",error.localizedDescription);exit(1)}
    }
}

extension Delegate {
    /// Only accept the exact test plan, with synthetic filenames under an isolated home.
    func verifyPlannedWorkflow(_ dir:URL)async {
        do {
            let home=dir.appendingPathComponent("Trial-"+UUID().uuidString,isDirectory:true)
            let docs=home.appendingPathComponent("Documents",isDirectory:true)
            let output=home.appendingPathComponent("Output",isDirectory:true)
            let manager=FileManager.default
            try manager.createDirectory(at:docs,withIntermediateDirectories:true)
            for (i,name) in ["older.png","Seaside.png","Mountain.PNG","ignore.jpg"].enumerated() {
                let path=docs.appendingPathComponent(name)
                try Data("fixture".utf8).write(to:path,options:.withoutOverwriting)
                try manager.setAttributes([.modificationDate:Date(timeIntervalSince1970:1710000000+Double(i)*50)],ofItemAtPath:path.path)
            }
            session.text="请从我的文稿目录挑出改动时间离现在最近的两张 PNG 图片，只要它们的文件名，按由新到旧依次编号，存进一个新的 TXT 文件。"
            try await Task.sleep(for:.milliseconds(300))
            let start=timeNow()
            session.run(plan:true)
            await session.operation?.value
            let reviewed=timeNow()
            guard !session.alert,let plan=session.desktop,case .recent(let q)=plan.input,q.count==2,q.folder=="文稿",
                  q.ext=="png",plan.outputs==[.number,.file],!plan.needsAX,
                  !manager.fileExists(atPath:output.path) else{
                print("测试实际计划",session.desktop?.route ?? "无桌面计划")
                throw Problem("未通过测试计划审核 · "+session.note)
            }
            session.startDesktop(directory:output,home:home)
            await session.operation?.value
            let finished=timeNow()
            let files=try manager.contentsOfDirectory(at:output,includingPropertiesForKeys:nil)
            guard !session.alert,files.count==1,let file=files.first,file.pathExtension=="txt",
                  try String(contentsOf:file,encoding:.utf8)=="1. Mountain.PNG\n2. Seaside.png\n" else{throw Problem("模型计划的执行结果不符")}
            for row in session.rows.reversed(){print(row.detail,row.title)}
            print(String(format:"PLANNED PASS · plan %.3f s · execute %.3f s · total %.3f s",reviewed-start,finished-reviewed,finished-start))
            if session.compact {Console(s:session).resize()}
            try await Task.sleep(for:.milliseconds(350))
            _=try snapshot(dir.appendingPathComponent("planned.png"))
            exit(0)
        }catch{print("PLANNED FAIL",error.localizedDescription);exit(1)}
    }
}
