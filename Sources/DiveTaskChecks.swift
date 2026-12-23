import Foundation

@MainActor enum DiveTaskChecks {
    static func verify()throws {
        try ArkHTTPFailure.verify()
        print("HTTP LIMIT PASS · Retry-After seconds/dates / clock skew / invalid headers / metadata privacy")
        try DiveRetry.verify()
        try DiveClickSafety.verify()
        print("CLICK SAFETY PASS · actual target / reversible focus and links / commitment controls / unknowns unchanged")
        try DiveTextGate.verify()
        print("TEXT GATE PASS · public search intent / field / value / readback")
        try DiveProgress.verify()
        print("DIVE PROGRESS PASS · reversible navigation may repeat / side effects blocked")
        let goal="Anthropic封锁了模型在预训练研究上的使用，网民和各大组织进行了强烈反抗，你用浏览器（edge）看下x上Anthropic的人员是否有相关回应、是怎么回应的"
        let bad=Problem("调研任务协议回归失败")
        guard DiveTurn.requested(goal),!DiveTurn.requested("玩 2048，尽量得高分"),
              (try? DiveAction("type,Anthropic pretraining",goal:goal))==nil else{throw bad}
        let request=try DiveModel.ark.request(policy:DiveTurn.policy,input:goal,jpeg:Data([0,1]),key:"fixture",research:true)
        guard let body=try JSONSerialization.jsonObject(with:request.httpBody!) as? Ark.Object,
              body["model"] as? String==Ark.model,body["max_tokens"] as? Int==1600,
              SchedulerChecks.matchesReasoning(body) else{throw bad}
        for sample:Any in [0,123,true,-1,NSNull()] {
            var usage=Ark.PlanStream()
            let event:Ark.Object=["model":Ark.model,"choices":[],"usage":["completion_tokens_details":["reasoning_tokens":sample]]]
            try usage.consume(String(decoding:try JSONSerialization.data(withJSONObject:event),as:UTF8.self))
            let expected = sample is Bool ? nil : (sample as? Int).flatMap{$0>=0 ? $0:nil}
            guard usage.reasoningTokens==expected else{throw bad}
        }
        // Replay a role-only prefix, text, stop and trailing usage. A null
        // placeholder isn't a refusal; actual refusals must discard partial text.
        func deltaPacket(_ delta:Ark.Object,finish:Any=NSNull())throws->String {
            let choice:Ark.Object=["index":0,"delta":delta,"finish_reason":finish]
            let event:Ark.Object=["model":Ark.model,"choices":[choice]]
            return String(decoding:try JSONSerialization.data(withJSONObject:event),as:UTF8.self)
        }
        var compatible=Ark.PlanStream()
        try compatible.consume(deltaPacket(["role":"assistant","content":"","refusal":NSNull()]))
        try compatible.consume(deltaPacket(["content":"press,left"]))
        guard (try? compatible.finish())==nil else{throw bad}
        for invalid:Ark.Object in [["refusal":"declined"],["refusal":false],["refusal":""],
                                  ["tool_calls":[["index":0]]],["function_call":["name":"example"]]] {
            var copy=compatible
            let raw=try deltaPacket(invalid,finish:"stop")
            guard (try? copy.consume(raw))==nil else{throw bad}
        }
        try compatible.consume(deltaPacket([:],finish:"stop"))
        let trailer:Ark.Object=["model":Ark.model,"choices":[],"usage":["completion_tokens_details":["reasoning_tokens":0]]]
        try compatible.consume(String(decoding:try JSONSerialization.data(withJSONObject:trailer),as:UTF8.self))
        guard try compatible.finish()=="press,left",compatible.reasoningTokens==0 else{throw bad}
        print("PLAN STREAM PASS · nullable refusal, non-null refusals, tool isolation and usage trailer")
        var stream=Ark.PlanStream()
        func packet(_ chunk:String,stop:Bool=false)throws->String {
            var choice:Ark.Object=["index":0,"delta":["content":chunk]]
            if stop {choice["finish_reason"]="stop"}
            let msg:Ark.Object=["model":Ark.model,"choices":[choice]]
            return String(decoding:try JSONSerialization.data(withJSONObject:msg),as:UTF8.self)
        }
        try stream.consume(packet(#"{"action":"type,Anthropic "#))
        guard (try? stream.finish())==nil else{throw bad}
        try stream.consume(packet(#"pretraining","progress":"检索原始声明"}"#,stop:true))
        let first=try DiveTurn(stream.finish(),goal:goal)
        guard first.action?.row=="type,Anthropic pretraining",first.answer==nil else{throw bad}
        var notes=DiveMemory()
        notes.remember(first,frame:1)
        let page="https://x.com/example/status/123"
        notes.observe(frame:3,page:page+"?tracking=fixture#anchor")
        let finding=try DiveTurn(#"{"action":"scroll,500,500,2","finding":"示例作者：第一份声明","evidence":true}"#,goal:goal)
        notes.remember(finding,frame:3);notes.remember(finding,frame:4)
        for i in 4...25 {notes.observe(frame:i,page:"https://example.org/\(i)")}
        let data=try JSONSerialization.data(withJSONObject:notes.payload)
        let serialized=String(decoding:data,as:UTF8.self)
        let final=try DiveTurn(#"{"answer":"测试回答\n第二行","sources":[3,3,99]}"#,goal:goal)
        guard notes.facts.count==1,notes.progress=="检索原始声明",serialized.contains("第一份声明"),
              !serialized.contains("tracking"),!serialized.contains("https:"),final.action==nil,
              let result=notes.result(final),result.sources==["[3] "+page],result.text.contains("\n"),
              DiveMemory().result(final)?.sources.isEmpty==true else{throw bad}
        for i in 1...24 {
            let t=try DiveTurn("{\"action\":\"wait,300\",\"finding\":\"fact \(i)\"}",goal:goal)
            notes.remember(t,frame:25+i)
        }
        notes.observe(frame:51,page:"https://example.org/news")
        let retained=String(decoding:try JSONSerialization.data(withJSONObject:notes.payload),as:UTF8.self)
        guard notes.facts.count==16,notes.facts.first?.text=="fact 9",retained.contains("第一份声明"),
              notes.result(final)?.sources==["[3] "+page] else{throw bad}
        for u in ["file:///tmp/abc","https://127.0.0.1/","https://example.org/login","https://x.com/messages/abc","https://foo@example.org/"] {
            guard DiveMemory.publicPage(u)==nil else{throw bad}
        }
        for raw in [#"{"action":"press,enter","answer":"ambiguous"}"#,#"{"answer":"a","sources":[true]}"#,
                    #"{"answer":"a","sources":["https://example.org"]}"#,#"{"action":"hotkey,cmd+s"}"#,
                    #"{"action":"type,abc\npress,enter"}"#,#"{"action":"click,12,20","second":"press,enter"}"#,
                    #"{"action":"launch,Terminal"}"#,"click,25,25\npress,enter","press,space","hangup","{}","{\"action\":"] {
            guard (try? DiveTurn(raw,goal:goal))==nil else{throw bad}
        }
        for action in ["hotkey,cmd+f","click,@Posts","click,@发布说明","click,@支付行业报告","type,C++ site:arxiv.org \"LLM research\""] {
            guard try DiveTurn(action,goal:goal).action?.row==action else{throw bad}
        }
        let suite="dev.glide.budget-test."+UUID().uuidString
        guard let defaults=UserDefaults(suiteName:suite) else{throw bad}
        let savedArguments=defaults.volatileDomain(forName:UserDefaults.argumentDomain)
        defer {
            defaults.removePersistentDomain(forName:suite)
            defaults.setVolatileDomain(savedArguments,forName:UserDefaults.argumentDomain)
        }
        defaults.setVolatileDomain([:],forName:UserDefaults.argumentDomain)
        let keys=["diveSteps","diveFrames","diveSeconds"]
        func arguments(_ values:[Any]) {
            defaults.setVolatileDomain(Dictionary(uniqueKeysWithValues:zip(keys,values)),forName:UserDefaults.argumentDomain)
        }
        func limit(_ expected:DiveBudget.Limit,_ check:()throws->Void)throws {
            do {try check()}
            catch let actual as DiveBudget.Limit {
                guard actual==expected else{throw bad}
                return
            }
            throw bad
        }
        func checkBudget(_ expected:[Int])throws {
            var budget=DiveBudget(defaults:defaults,now:100)
            guard [budget.steps,budget.frames,budget.seconds]==expected else {
                throw Problem("预算解析回归失败：期望 \(expected)，实际 \([budget.steps,budget.frames,budget.seconds])")
            }
            let steps=expected[0],frames=expected[1],seconds=expected[2]
            let full=["steps":steps,"frames":frames,"seconds":seconds]
            guard budget.start==100,budget.remaining(0,0,now:100)==full,
                  budget.remaining(steps-1,frames-1,now:Double(100+seconds-1))==["steps":1,"frames":1,"seconds":1],
                  budget.remaining(steps+1,frames+1,now:Double(100+seconds+1))==["steps":0,"frames":0,"seconds":0] else{throw bad}
            try budget.checkStep(steps-1);try budget.checkFrame(frames-1)
            try budget.checkTime(now:Double(100+seconds)-0.001)
            try limit(.actions){try budget.checkStep(steps)}
            try limit(.frames){try budget.checkFrame(frames)}
            try limit(.time){try budget.checkTime(now:Double(100+seconds))}
            budget.renew(steps:1000,frame:2000,now:3000)
            guard [budget.steps,budget.frames,budget.seconds]==expected,budget.start==3000,
                  budget.remaining(1000,2000,now:3000)==full,
                  budget.remaining(1000+steps-1,2000+frames-1,now:Double(3000+seconds-1))==["steps":1,"frames":1,"seconds":1] else{throw bad}
            try budget.checkStep(1000);try budget.checkFrame(2000);try budget.checkTime(now:3000)
            try budget.checkStep(1000+steps-1);try budget.checkFrame(2000+frames-1)
            try budget.checkTime(now:Double(3000+seconds)-0.001)
            try limit(.actions){try budget.checkStep(1000+steps)}
            try limit(.frames){try budget.checkFrame(2000+frames)}
            try limit(.time){try budget.checkTime(now:Double(3000+seconds))}
        }
        try checkBudget([20,28,240]) // Missing values retain the existing defaults.
        let persisted:[String:Any]=["diveSteps":12,"diveFrames":NSNumber(value:18),"diveSeconds":90]
        defaults.setPersistentDomain(persisted,forName:suite)
        try checkBudget([12,18,90])
        arguments(["80","120","900"])
        guard defaults.object(forKey:"diveSteps") as? String=="80" else{throw bad}
        try checkBudget([80,120,900]) // Argument strings override, but never raise stored budgets.
        defaults.setVolatileDomain([:],forName:UserDefaults.argumentDomain)
        try checkBudget([12,18,90])
        let cases:[(values:[Any],expected:[Int])]=[
            ([5,8,30],[5,8,30]),(["5","8","30"],[5,8,30]),
            ([80,120,900],[80,120,900]),(["80","120","900"],[80,120,900]),
            ([999,-1,9999],[80,8,900]),(["999","-1","9999"],[80,8,900]),
            (["+25","0029","-0"],[25,29,30]),([0,0,0],[5,8,30]),
            ([Int.min,Int.max,Int.max],[5,120,900]),
            ([String(Int.min),String(Int.max),String(Int.max)],[5,120,900])
        ]
        for test in cases {arguments(test.values);try checkBudget(test.expected)}
        let invalid:[Any]=["","NaN","nan","inf","Infinity","80.5","80.0","8e1","0x50","true","false",
                           " "," 80","80 ","\t80","80\n","80junk","80 junk","80\n120","+","-","--80","８０","٨٠",
                           String(Int.max)+"0",String(Int.min)+"0",true,false,NSNumber(value:true),NSNumber(value:80.5),
                           NSNumber(value:Double.nan),NSNumber(value:Double.infinity),[80],["value":80]]
        for value in invalid {arguments([value,value,value]);try checkBudget([20,28,240])}
        guard NSDictionary(dictionary:defaults.persistentDomain(forName:suite) ?? [:]).isEqual(to:persisted) else{throw bad}
        defaults.setVolatileDomain([:],forName:UserDefaults.argumentDomain)
        try checkBudget([12,18,90])
        print("TASK PASS · Edge/X goal / streaming / memory / citations / answer / budget")
    }
}
