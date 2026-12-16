import AppKit

extension Delegate {
    func verifyClicks(_ dir:URL,local:Bool,variant:String)async {
        let fixture=DemoWindow()
        do {
            let app=try await fixture.open(mode:"--click-grid")
            w.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps:true)
            try await Task.sleep(for:.milliseconds(250))
            session.apps=[app];session.selected=app.processIdentifier
            session.coordinateMode=true
            try await Task.sleep(for:.milliseconds(100))
            let expected:[String]
            session.clickReasoning = !variant.hasPrefix("fast")
            switch variant {
            case "fast":
                session.text="依次点击 17、9、31、4"
                expected=["17","9","31","4"]
            case "fastRepeat":
                session.text="先点 23，再点两次 12，最后点 4"
                expected=["23","12","12","4"]
            case "reverse":
                session.text="从大到小点击所有两位数"
                expected=["31","23","17","12"]
            case "repeat":
                session.text="先点两次最大的数，再点最小的数，最后点 17"
                expected=["31","31","4","17"]
            default:
                session.text="按从小到大的顺序，依次点击所有奇数"
                expected=["9","17","23","31"]
            }
            if local {
                print("OFFLINE · parser and executor only")
                let map=try ClickMap.capture(app)
                let wire=expected.compactMap{title in map.buttons.values.first{$0.label==title}?.position.line}.joined(separator:"\n")
                var stream=Ark.PlanStream()
                for (i,chunk) in ["cli",String(wire.dropFirst(3))].enumerated(){
                    let choice:Ark.Object=["index":0,"delta":["content":chunk],"finish_reason":i==1 ? "stop" as Any:NSNull()]
                    let event=try JSONSerialization.data(withJSONObject:["model":Ark.model,"choices":[choice]] as Ark.Object)
                    try stream.consume(String(decoding:event,as:UTF8.self))
                }
                session.clickQueue=ClickQueue(map:map,points:try ClickPoint.parse(stream.finish(),allowed:Set(map.buttons.keys)))
                session.status("离线测试 · "+expected.joined(separator:" → "))
            } else {
                session.startClicks()
                await session.operation?.value
            }
            print(session.note)
            guard !session.alert,let queue=session.clickQueue,queue.titles==expected,
                  queue.map.app==app,queue.map.buttons.count==6 else{throw Problem("坐标计划不符。")}
            print(queue.points.map(\.line).joined(separator:"\n"))
            try await Task.sleep(for:.milliseconds(300))
            _=try snapshot(dir.appendingPathComponent("plan.png"))
            let approved=timeNow()
            session.startClicks()
            await session.operation?.value
            for entry in session.rows.reversed(){print(entry.detail,entry.title)}
            print(session.note)
            guard !session.alert,queue.sent==expected.count else{throw Problem("派发失败。")}
            guard (try? await queue.drain(current:{true}))==nil else{throw Problem("不应允许重放。")}
            try await Task.sleep(for:.milliseconds(300))
            let stale=ClickQueue(map:queue.map,points:queue.points)
            var pos=queue.map.bounds.origin
            pos.x+=36
            guard AXUIElementSetAttributeValue(queue.map.window,"AXPosition" as CFString,AXValueCreate(.cgPoint,&pos)!) == .success else{throw Problem("移动测试窗口失败。")}
            try await Task.sleep(for:.milliseconds(100))
            guard (try? await stale.drain(current:{true}))==nil,stale.sent==0 else{throw Problem("窗口移动后不应继续执行。")}
            print("STALE AND REPLAY PASS")
            let received=try fixture.received()
            print(received)
            let hits=received.split(separator:"\n").map{$0.split(separator:" ")}
            guard hits.allSatisfy({$0.count==3 && $0[0]=="HIT"}),hits.map({String($0[1])})==expected else{throw Problem("点击回执不符。")}
            if let end=Double(hits[expected.count-1][2]) {
                print(String(format:"APPROVAL_TO_LAST_HIT_MS %.1f",(end-approved)*1000))
            }
            print("CLICK PASS")
            exit(0)
        } catch {
            fixture.close()
            print("CLICK FAIL",error.localizedDescription)
            exit(1)
        }
    }
}
