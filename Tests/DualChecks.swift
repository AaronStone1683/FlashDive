import AppKit
@MainActor struct Runner {
    static func main(){
        Task {
            do {try await checks();print("DUAL PASS · private context, strict selection, evidence, cancellation, single dispatch");exit(0)}
            catch {print("DUAL FAIL",error);exit(1)}
        }
        dispatchMain()
    }
    static func sharedProgress()async throws {
        let goal="进入目录，查看第一条记录"
        let surface=DiveSurface(pid:21,id:9,rect:CGRect(x:0,y:0,width:1280,height:636),layer:0)
        let first=DualControl(label:"目录",role:"AXLink",box:CGRect(x:0.06,y:0.07,width:0.1,height:0.05))
        let second=DualControl(label:"记录",role:"AXButton",box:CGRect(x:0.4,y:0.35,width:0.4,height:0.12))
        var progress=TaskProgress()
        let notes=ProgressNotes(goal:goal)
        var parser=PlannerRows(goal:goal,notes:notes)
        // The first action is executable before the first annotation byte.
        guard case .line(let click)=try parser.feed("click,111,94\n").first else{throw Problem("No immediate action")}
        precondition(notes.read().intent==nil)
        progress.record(click,on:surface)
        let annotation=try parser.feed("@进入目")+parser.feed("录",final:true)
        precondition(annotation.isEmpty)
        progress.apply(notes,at:1)
        progress.observe(.changed)
        precondition(progress.pending=="进入目录" && progress.completed.isEmpty && progress.shouldReview)
        let next=ProgressNotes(goal:goal)
        var continuation=PlannerRows(goal:goal,notes:next)
        let packets=try continuation.feed("click,680,405\n+进入目录\n@查看第一条记录\n",final:true)
        guard packets.count==1,case .line(let row)=packets[0] else{throw Problem("Unexpected action count")}
        progress.record(row,on:surface)
        progress.apply(next,at:2)
        progress.apply(notes,at:1)
        progress.observe(.changed)
        precondition(progress.pending=="查看第一条记录" && progress.completed==["进入目录"])
        precondition(progress.revisits(first,on:surface) && progress.revisits(second,on:surface))
        let unsafe=ProgressNotes(goal:goal)
        unsafe.append("@not from goal");unsafe.append("+click,1,2")
        precondition(unsafe.read().intent==nil && unsafe.read().confirmed==nil)
        precondition((try? continuation.feed("press,enter\n"))==nil)
        let q=DualQuery(goal:goal,app:"Demo",recent:[],items:[first,second],effect:"changed",progress:progress)
        let request=String(decoding:try q.request(key:"fixture").httpBody!,as:UTF8.self)
        precondition(request.contains("111,94") && request.contains("680,405") && request.contains("查看第一条记录"))
        let repeatRound=DualRound(snapshot:progress)
        try await repeatRound.receive("pick,1",query:q,on:surface,avoid:nil,validate:{fatalError("Unexpected hit test")})
        precondition(repeatRound.status=="revisit" && repeatRound.pick==nil)
        repeatRound.cancel()
        for early in [true,false] {
            let pair=DualRound.Events.makeStream(),round=DualRound(snapshot:progress)
            round.start(pair.stream){side in
                if !early {try await Task.sleep(for:.milliseconds(45))}
                side.propose(first);try side.accept(first)
            }
            if early {try await Task.sleep(for:.milliseconds(30))}
            pair.continuation.yield(.line(try DiveAction("hangup",goal:goal)));pair.continuation.finish()
            var rows=[String]()
            for try await packet in round.events {if case .line(let cmd)=packet {rows.append(cmd.row)}}
            precondition(round.winner=="vision" && rows==["hangup"])
            round.cancel()
        }
        for i in 0..<19 {
            let step=try DiveAction(i%2==0 ? "press,left":"press,right",goal:goal)
            progress.record(step,on:surface)
            progress.observe(i==0 ? .unchanged:.changed)
            progress.observe(.changed)
        }
        precondition(progress.version==21 && progress.directions==19 && progress.changedDirections==18)
        precondition(progress.recent.count==6 && progress.shouldReview && progress.completed==["进入目录"])
        precondition(!progress.revisits(first,on:surface))
        precondition(!DualControl(label:"Restart",role:"AXButton",box:first.box).canLead(goal))
        for raw in ["type,private","paste,private","draft,private","fill,310,120,private","click,@private","press,private","hotkey,private"] {
            precondition(TaskProgress.fact(raw)?.contains("private")==false)
        }
        print("PROGRESS PASS · stream, version, bounded facts, confirmed milestones, AX races, repeated keys")
    }
    static func grounding()async throws {
        // Negative X models a second display. Only injected web-area geometry
        // is used here, no permission requests or real AX operations.
        let surface=DiveSurface(pid:7,id:4,rect:CGRect(x:-1320,y:64,width:1280,height:900),layer:0)
        var aligned=0
        let goal="Search Alpha,Beta"
        for side in [0,-56,56] {
            for z in [0.8,1.0,1.25] {
                let left=max(0,-Double(side)),width=1280-abs(Double(side))
                let area=CGRect(x:surface.rect.minX+left,y:164,width:width,height:800)
                for role in ["AXTextField","AXTextArea"] {
                    let h=role=="AXTextField" ? 32.0:96.0
                    let box=[160.0,200,320,h]
                    let target=ChromeStructure.Row(node:1,role:role,name:"Keywords",group:"",box:box,emptyEditor:true)
                    var page=ChromeStructure.Page(window:[-1320,64,1280,900],viewport:[width/z,800/z],zoom:z,doc:"p",rows:[target])
                    var calls=0
                    let controls=ChromeStructure.controls(page,on:surface){calls+=1;return area}
                    precondition(calls==(side==0 ? 0:1) && controls.count==1)
                    let item=controls[0],click=item.click!
                    let expectedX=Int(((left+320*z)*1000/1280).rounded())
                    let expectedY=Int(((100+(200+h/2)*z)*1000/900).rounded())
                    precondition(click.row=="click,\(expectedX),\(expectedY)" && item.focusOnly)
                    page.focus = .init(node:1,empty:true,box:box)
                    let focus=ChromeStructure.focus(page,on:surface){area}
                    precondition(focus?.covers(click)==true && focus?.documentNode==item.identity)
                    precondition(ChromeStructure.controls(page,on:surface,webArea:{area}).isEmpty)
                    if side != 0 {
                        precondition(ChromeStructure.focus(page,on:surface)==nil)
                        precondition(ChromeStructure.focus(page,on:surface,webArea:{area.offsetBy(dx:100,dy:0)})==nil)
                        precondition(ChromeStructure.focus(page,on:surface,webArea:{area.insetBy(dx:5,dy:5)})==nil)
                    }
                    let y=Int(((98+200*z)*1000/900).rounded())
                    let edge=try DiveAction("fill,\(expectedX),\(y),Alpha,Beta",goal:goal)
                    let result=item.alignedFill(edge,goal:goal,on:surface,among:controls)
                    precondition(result?.inputText=="Alpha,Beta" && focus?.covers(result!)==true)
                    precondition(item.alignedFill(result!,goal:goal,on:surface,among:controls)==nil)
                    precondition(item.alignedFill(edge,goal:goal,on:surface,among:[item,item])==nil)
                    var occupied=item;occupied.emptyEditor=false
                    precondition(occupied.alignedFill(edge,goal:goal,on:surface,among:[occupied])==nil)
                    page.focus?.search=true
                    precondition(ChromeStructure.focus(page,on:surface,webArea:{area})?.empty==nil)
                    let dual=DualRound()
                    dual.fixtureControls(controls)
                    let q=DualQuery(goal:goal,app:"Demo",recent:[],items:controls)
                    try await dual.receive("pick,1",query:q,on:surface,avoid:nil,validate:{})
                    precondition(dual.editorHint==item && dual.pick==nil && dual.winner=="pending")
                    let data=try q.request(key:"mock").httpBody!
                    precondition(!String(decoding:data,as:UTF8.self).contains("emptyEditor"))
                    dual.cancel()
                    aligned+=1
                }
            }
        }
        print("GROUNDING PASS · \(aligned)/18 geometric fixtures · sidebar, zoom, text area, field, ambiguity, occupied fields")
    }

    static func checks()async throws {
        try checkSettingsDraft()
        try await grounding()
        try await sharedProgress()
        try checkLedger()
        let old=try JSONDecoder().decode(ProviderKeys.self,from:Data(#"{"ark":"first","jev":"voice"}"#.utf8))
        precondition(old.valid && old.secondArk==nil)
        var saved=old
        saved.secondArk="first";precondition(!saved.valid)
        saved.secondArk="second";precondition(saved.valid)
        let invited=ProviderKeys(ark:"",jev:"",invite:String(repeating:"A",count:32),secondArk:"second")
        precondition(invited.valid)
        let item=DualControl(label:"Atlas",role:"AXButton",box:CGRect(x:0.1,y:0.2,width:0.25,height:0.1))
        let goal="Open Atlas"
        let q=DualQuery(goal:goal,app:"Test",recent:["click,120,220","type,hidden"],items:[item])
        let body=String(decoding:try q.request(key:"mock-secret").httpBody!,as:UTF8.self)
        var scoped=q
        scoped.pageOnly=true
        let scopedBody=String(decoding:try scoped.request(key:"mock-secret").httpBody!,as:UTF8.self)
        guard !body.contains("pageScope"),scopedBody.contains("pageScope"),
              !scopedBody.contains("previousTurns"),!scopedBody.contains("type,hidden") else{throw Problem("Page scope leaked history")}
        precondition(!body.contains("hidden") && !body.contains("mock-secret") && !body.contains("image_url"))
        precondition(!DualControl.eligible("Password") && !DualControl.eligible("test@example.com") && !DualControl.eligible("支付"))
        for role in DualControl.roles {
            let ctl=DualControl(label:"More details",role:role,box:item.box)
            precondition(ctl.canLead("查看第一条结果") && ctl.canLead("Find the latest report"))
            for unsafe in ["提交","创建会议","删除","Save changes","Book now","Subscribe","Authorize","Start transfer","立即付款"] {
                precondition(!DualControl(label:unsafe,role:role,box:item.box).canLead(goal))
            }
        }
        for unsafe in ["打开日历并预定会议","Open and create an event","打开账户并付款","Click Delete","只读查看"] {
            precondition(!item.canLead(unsafe))
        }
        let field=DualControl(label:"Keywords",role:"AXTextField",box:item.box)
        let focused=DualRound()
        focused.fixtureControls([field])
        focused.propose(field)
        try focused.accept(field)
        precondition(focused.winner=="pending" && focused.status=="deferred-input")
        precondition(!focused.allowsRetry(after:item.click!,goal:goal))
        precondition(!focused.allowsRetry(after:item.click!,goal:"打开日历并创建会议"))
        precondition(q.resolve("pick,1")==item)
        for wrong in ["pick,1\npick,1","pick,0","pick,2","click,10,20","type,Atlas","skip","pick,01","press,enter"] {
            precondition(q.resolve(wrong)==nil)
        }
        precondition(DualQuery(goal:goal,app:"Test",recent:[],items:[item,item]).resolve("pick,1")==nil)
        var first=item,second=item
        first.group="Article A";second.group="Article B"
        let grouped=DualQuery(goal:goal,app:"Test",recent:[],items:[first,second])
        precondition(grouped.resolve("pick,2")==second)
        second.group="password"
        do {
            _=try DualQuery(goal:goal,app:"Test",recent:[],items:[second]).request(key:"mock")
            throw Problem("Private group")
        } catch let e as Problem where e.localizedDescription.contains("unavailable") {}
        precondition(item.canLead(goal) && !item.canLead("Do not open Atlas") && !item.canLead("Open Atlas and send"))
        let surface=DiveSurface(pid:7,id:11,rect:CGRect(x:20,y:40,width:1000,height:900),layer:0)
        let dom=ChromeStructure.Page(window:[20,40,1000,900],viewport:[800,640],zoom:1.25,doc:"doc1",
            rows:[.init(node:5,role:"AXLink",name:"Paper",group:"Title",box:[80,80,160,32]),
                  .init(node:6,role:"AXLink",name:"Password",group:"Title",box:[80,80,160,32])])
        let converted=ChromeStructure.controls(dom,on:surface)
        precondition(converted.count==1 && converted.first?.click?.row=="click,200,244")
        precondition(ChromeStructure.controls(dom,on:DiveSurface(pid:7,id:11,rect:.zero,layer:0)).isEmpty)
        let guarded=DualRound()
        let denied=DualControl(label:"Book now",role:"AXButton",box:item.box)
        for (text,target,task,avoid,expected) in [
            ("pick,1",denied,goal,nil,"restricted-control"),
            ("pick,1",item,"Open and send",nil,"restricted-goal"),
            ("pick,1",item,goal,item.click,"repeat"),
            ("skip",item,goal,nil,"skip"),
            ("pick,3",item,goal,nil,"invalid")
        ] {
            let query=DualQuery(goal:task,app:"Demo",recent:[],items:[target])
            try await guarded.receive(text,query:query,on:surface,avoid:avoid,validate:{})
            precondition(guarded.status==expected && guarded.pick==nil)
        }
        guarded.cancel()
        var editorPage=dom
        editorPage.focus = .init(node:8,empty:true,box:[80,80,160,32])
        let focus=ChromeStructure.focus(editorPage,on:surface)!
        precondition(focus.covers(converted[0].click!) && focus.empty==true)
        editorPage.focus = .init(node:9,empty:true,box:[80,80,160,32])
        precondition(!focus.sameField(ChromeStructure.focus(editorPage,on:surface)!))
        editorPage.focus = .init(node:8,empty:false,box:[80,80,160,32])
        precondition(ChromeStructure.focus(editorPage,on:surface)?.empty==false)
        for task in ["打开评论区","看看大家的评论","不要写评论","转发原文","Read the comments","Copy this reply"] {
            precondition(!DraftRequest.requested(task),task)
        }
        for task in ["帮我在这里评论","写一段反馈","Draft a reply","Leave a short comment"] {
            precondition(DraftRequest.requested(task),task)
            precondition((try? DiveAction("draft,我的想法",goal:task)) != nil)
            for row in ["draft,","type,我的想法","draft,hello\npress,enter","draft,https://example.org","draft,hello,enter"] {
                precondition((try? DiveAction(row,goal:task))==nil)
            }
        }
        let mismatch=try DiveAction("click,900,800",goal:"")
        let other=DualControl(label:"Details",role:"AXLink",box:CGRect(x:0.8,y:0.7,width:0.15,height:0.15))
        for test in ["ax","vision","failed","cancel","late","blocked","repeated","malformed","same","dom"] {
            let standby=test=="dom" ? converted[0]:item
            let sideWins=["ax","blocked","repeated","malformed","dom"].contains(test)
            let pair=DualRound.Events.makeStream(),round=DualRound()
            round.fixtureControls([standby,other])
            round.start(pair.stream,avoid:test=="repeated" ? mismatch:nil){ r in
                if test=="failed" {throw Problem("simulated outage")}
                if test=="late" || test=="same" || test=="blocked" || test=="repeated" || test=="malformed" {try await Task.sleep(for:.milliseconds(30))}
                r.propose(standby)
                if sideWins || test=="late" || test=="same" {try r.accept(standby)}
            }
            if test=="cancel" {round.cancel()}
            if test=="ax" || test=="dom" || test=="failed" {try await Task.sleep(for:.milliseconds(25))}
            let answer=test=="blocked" ? try DiveAction("blocked",goal:goal):mismatch
            if test=="malformed" {pair.continuation.finish(throwing:Problem("invalid response"))}
            else {
                pair.continuation.yield(.line(test=="same" ? item.click!:answer))
                pair.continuation.finish()
            }
            var rows=[String]()
            for try await e in round.events {if case .line(let cmd)=e {rows.append(cmd.row)}}
            if test=="same" {
                try await Task.sleep(for:.milliseconds(60))
                precondition(round.pick==item && round.alternative(to:item.click!,goal:goal)==nil)
            }
            if test=="late" {
                try await Task.sleep(for:.milliseconds(60))
                precondition(round.alternative(to:mismatch,goal:goal)==item)
                precondition(round.alternative(to:item.click!,goal:goal)==nil)
                precondition(round.alternative(to:mismatch,goal:"Submit Atlas")==nil)
            }
            if test=="ax" {
                try await Task.sleep(for:.milliseconds(10))
                precondition(round.alternative(to:item.click!,goal:goal)==other)
            }
            let expected=(sideWins || test=="same") ? standby.click!.row:mismatch.row
            precondition(rows==(test=="cancel" ? []:[expected]),"dispatch mismatch: "+test)
            if test=="dom" {precondition(round.winner=="dom")}
            if test=="repeated" {precondition(round.visualClick==nil)}
            round.cancel()
        }
    }
}
