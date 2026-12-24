import AppKit

/// Real AppKit input and screen capture, deterministic model replies, no network.
@MainActor struct Runner {
    static func main() {
        NSApplication.shared.setActivationPolicy(.accessory)
        Task {
            do {try await verify();try await batch();exit(0)}
            catch {print("LONG TASK FAIL",error.localizedDescription);exit(1)}
        }
        NSApplication.shared.run()
    }
    static func batch()async throws {
        let source=DemoWindow(),destination=DemoWindow()
        defer{source.close();destination.close()}
        let app=try await source.open(mode:"--excerpt-source")
        let s=Session()
        s.axMode=true;s.appVision=true;s.simpleHome=true
        s.text="Copy four titles";s.key="fixture"
        s.apps=[app];s.selected=app.processIdentifier;s.boundTarget=app;s.running=true
        try await s.activate(app,visual:true)
        s.watchOperator(token:s.gen)
        defer{s.cancel()}
        let reader=try DiveLoop(s,app:app,token:s.gen)
        reader.collecting=true;reader.collectionCount=4
        var batch=0
        reader.testPlan={_ in
            defer{batch+=1}
            return batch==0 ? "collect,1,2,3":"collect,4"
        }
        try await reader.run()
        guard reader.collected==["Alpha","Bravo","Charlie","Delta"] else{throw Problem("Source OCR mismatch.")}
        let next=try await destination.open(mode:"--vision-direct")
        guard next.processIdentifier != app.processIdentifier else{throw Problem("Same process.")}
        s.apps=[next];s.boundTarget=next;s.selected=next.processIdentifier
        try await s.activate(next,visual:true)
        let writer=try DiveLoop(s,app:next,token:s.gen)
        writer.delivery=TaskMemory.Transfer(source:"Test",kind:"visibleText",values:reader.collected)
        var index=0
        writer.testPlan={_ in
            defer{index+=1}
            return index==0 ? "click,280,407":"paste,@"+String(index)
        }
        try await writer.run()
        guard index==5,s.traces.filter({$0.effect=="verified"}).count==4 else{throw Problem("Missing verification.")}
        print("TRANSFER PASS · two native processes / two OCR batches / four verified writes")
    }
    static func verify()async throws {
        let target=DemoWindow()
        defer{target.close()}
        let app=try await target.open(mode:"--pages")
        let s=Session()
        s.axMode=true;s.appVision=true;s.simpleHome=true
        s.text="Advance through the pages";s.key="fixture"
        s.apps=[app];s.selected=app.processIdentifier;s.boundTarget=app;s.running=true
        try await s.activate(app,visual:true)
        s.watchOperator(token:s.gen)
        defer{s.cancel()}
        let runner=try DiveLoop(s,app:app,token:s.gen)
        var n=0
        runner.testPlan={_ in
            defer {n+=1}
            return n<24 ? "click,500,500":"hangup"
        }
        try await runner.run()
        guard runner.steps==24,s.traces.filter({$0.effect=="changed"}).count>=20,
              s.rows.contains(where:{$0.title.contains("budget extended")}),
              try target.received().split(separator:"\n").map(String.init)==(1...24).map(String.init)
        else{throw Problem("Incomplete progress, budget extension or ordered receipt sequence.")}
        print("LONG TASK PASS · 24 real clicks / 24 ordered receipts / budget extended / fresh frames")
    }
}
