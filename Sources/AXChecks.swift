import AppKit

extension Delegate {
    func checkAX(_ dir:URL,variant:String,local:Bool)async {
        let main=DemoWindow(),second=DemoWindow()
        do {
            if !local {session.preconnect()}
            if variant=="image" && !local {
                let app=try await main.open(mode:"--click-grid")
                let map=try ClickMap.capture(app)
                guard let first=map.ordered.first else{throw Problem("未找到验证按钮。")}
                let feed=try await session.openFeed(app)
                let shot:Shot
                do {shot=try await session.next(feed)}catch{feed.stop();throw error}
                feed.stop()
                let line=try await Planner(url:Ark.endpoint,key:session.key,model:Ark.model).plan(goal:"定位截图中两排数字按钮里最上排最左边的数字，只输出 定位 数字。",app:"测试窗口",image:shot.image)
                main.close()
                print("IMAGE",line,"expected",first.label)
                guard line=="定位 "+first.label else{throw Problem("图像识别不符。")}
                print("AX PASS image");exit(0)
            }
            let expected:[String],goal:String
            switch variant {
            case "window":goal="先点击目录，进入新窗口后点击附录。";expected=["目录","附录"]
            case "pair":goal="在应用1点击白云，然后切换到应用2，在应用2点击松林。";expected=["白云","松林"]
            case "shift":goal="按顺序点击晚霞、青山。";expected=["晚霞","青山"]
            case "direct":goal="点击确定按钮";expected=["确定"]
            case "invalid":goal="检查非法编号";expected=[]
            case "focus":goal="聚焦关键词输入框";expected=[]
            default:goal="依次点击青山、海风、松林、白云";expected=["青山","海风","松林","白云"]
            }
            let app=try await main.open(mode:["window","shift","direct"].contains(variant) ? "--ax-"+variant:"--ax-grid")
            var scope=[app]
            if variant=="pair" {scope.append(try await second.open(mode:"--ax-grid"))}
            w.makeKeyAndOrderFront(nil);NSApp.activate(ignoringOtherApps:true)
            session.apps=scope;session.selected=app.processIdentifier;session.axMode=true
            session.text=goal
            if variant=="pair" {session.secondPID=scope[1].processIdentifier}
            try await Task.sleep(for:.milliseconds(240))
            _=try snapshot(dir.appendingPathComponent("start.png"))
            let source:AXSource={ payload,_,emit in
                guard !payload.contains("PRIVATE_TEST"),!payload.contains("SECRET_TEST"),
                      let value=try JSONSerialization.jsonObject(with:Data(payload.utf8)) as? Ark.Object,
                      let nodes=value["controls"] as? [[Any]],let history=value["history"] as? [String] else{throw Problem("测试数据边界错误。")}
                if variant != "window" {
                    guard nodes.count==7,nodes.contains(where:{$0[1] as? String=="关键词"}) else{throw Problem("AX 控件缺失。")}
                }
                let tick=timeNow()
                if variant=="shift" {try await Task.sleep(for:.milliseconds(700))}
                var actions=[String]()
                let wanted:[String]
                switch variant {
                case "focus":wanted=["关键词"]
                case "window":wanted=[history.isEmpty ? "目录":"附录"]
                case "pair":wanted=[history.isEmpty ? "白云":"松林"]
                default:wanted=expected
                }
                for name in wanted {
                    guard let code=nodes.first(where:{$0[1] as? String==name})?.first as? String else{throw Problem("缺少测试按钮。")}
                    actions.append(code)
                }
                if variant=="pair" && history.isEmpty {actions.append("a,2")}
                if variant=="invalid" {actions=["c,79"]}
                if variant=="window" && history.isEmpty {actions.append("c,79")}
                for action in actions {
                    try emit(String(action.prefix(2)))
                    try await Task.sleep(for:.milliseconds(14))
                    try emit(String(action.dropFirst(2))+"\n")
                }
                try await Task.sleep(for:.milliseconds(170))
                try emit("done")
                return Ark.PlanTiming(headers:0,firstText:0.014,complete:timeNow()-tick)
            }
            session.startAX(testSource:local ? source:nil)
            await session.operation?.value
            print(session.note)
            for row in session.rows.reversed(){print(row.detail,row.title)}
            try await Task.sleep(for:.milliseconds(120))
            if variant=="focus" {
                let ax=DesktopAX(app)
                guard let element=ax.focused,DesktopAX.string(element,"AXRole")=="AXTextField" else{throw Problem("未聚焦。")}
            }
            let raw=try main.received()
            let other=variant=="pair" ? try second.received():""
            try await Task.sleep(for:.milliseconds(180))
            _=try snapshot(dir.appendingPathComponent("end.png"))
            var external=0
            func names(_ text:String)->[String] {
                text.split(separator:"\n").compactMap{line in
                    let parts=line.split(separator:" ")
                    guard parts.count==4,parts[0]=="HIT",let tag=Int64(parts[3]) else{return nil}
                    guard Driver.isOurReceipt(tag) else{external+=1;return nil}
                    print("HIT",parts[1],parts[2])
                    return String(parts[1])
                }
            }
            let left=names(raw),right=names(other)
            print("External events",external)
            guard external==0 else{throw Problem("测试窗口收到外部输入，本轮结果不计。")}
            guard left+right==expected,session.alert==(variant=="invalid") else{throw Problem("回执或任务状态不符。")}
            if variant=="pair" {guard left==["白云"],right==["松林"] else{throw Problem("应用回执不符。")}}
            if variant=="shift" || variant=="window" {
                guard session.rows.contains(where:{$0.title.contains("重新规划")}) else{throw Problem("未触发重新规划。")}
            }
            if variant=="grid" && local {guard session.rows.contains(where:{$0.title.contains("响应结束前已派发 4 步")}) else{throw Problem("流式派发失败。")}}
            print("AX PASS",variant)
            exit(0)
        } catch {
            main.close();second.close()
            print("AX FAIL",error.localizedDescription)
            exit(1)
        }
    }
}
