import AppKit
import AVFoundation

// Compiled only in the isolated test app. Replace desktop dispatch with a
// receipt and feed generated speech through the same recognizer and gate.
struct Runner {
    @MainActor static func main(){
        Task {
            do {try await run();exit(0)}
            catch {print("FAIL",error.localizedDescription);exit(1)}
        }
        #if FLASHDIVE_HEADLESS_VOICE
        dispatchMain()
        #else
        NSApplication.shared.setActivationPolicy(.accessory)
        NSApplication.shared.run()
        #endif
    }
    @MainActor static func run()async throws {
        let s=Session(),v=s.liveSpeech
        s.simpleHome=true;s.axMode=true;s.appVision=true
        #if FLASHDIVE_HEADLESS_VOICE
        precondition(CommandLine.arguments.count==1)
        v.testPin={nil}
        try await checkNavigation()
        #else
        s.refresh()
        #endif
        var commands=[String]()
        v.receipt={commands.append($0);print("RECEIPT",$0);fflush(stdout)}
        let args=CommandLine.arguments
        if args.count==1 {
            try await checkDoubao(s)
            var level=SpeechLevel()
            for i in 0..<60 {_=level.voiced(i%2==0 ? 0.005:0.006,duration:0.02)}
            guard !level.voiced(0.005,duration:0.02),level.voiced(0.045,duration:0.02) else{throw Problem("Background noise pinned speech detection.")}
            try v.replay(s,key:"fixture")
            v.testGate={ phrase,_ in
                if phrase=="old" {try? await Task.sleep(for:.milliseconds(900))}
                return phrase != "wait"
            }
            v.inject("old")
            try await Task.sleep(for:.milliseconds(450))
            v.inject("new")
            try await Task.sleep(for:.milliseconds(1050))
            v.inject("new")
            v.inject("new and more")
            try await Task.sleep(for:.milliseconds(750))
            guard commands==["new","and more"] else{throw Problem("Stale decision or duplicate.")}
            s.running=true
            v.inject("new and more暂停")
            guard !s.running,v.enabled else{throw Problem("Voice pause failed.")}
            v.inject("new and more暂停wait")
            try await Task.sleep(for:.milliseconds(850))
            v.inject("new and more暂停wait again")
            try await Task.sleep(for:.milliseconds(275))
            v.stop()
            try await Task.sleep(for:.milliseconds(500))
            guard commands.count==2,!s.running,!v.enabled else{throw Problem("Stop failed.")}
            try v.replay(s,key:"fixture")
            v.inject("打开浏览器")
            try await Task.sleep(for:.milliseconds(50))
            v.inject("打开浏览器然后搜索")
            try await Task.sleep(for:.milliseconds(220))
            guard commands.last=="打开浏览器" else{throw Problem("Launch prefix did not run.")}
            v.inject("打开浏览器然后搜索今天的天气")
            try await Task.sleep(for:.milliseconds(750))
            v.stop()
            guard commands.suffix(2)==["打开浏览器","然后搜索今天的天气"] else{throw Problem("Lost continuation.")}
            try v.replay(s,key:"fixture")
            s.running=true
            v.inject("切换到周视图，")
            try await Task.sleep(for:.milliseconds(440))
            v.inject("切换到周视图，然后查看周五的安排")
            guard s.running,commands.count==4 else{throw Problem("Follow-up interrupted active work.")}
            s.running=false
            try await Task.sleep(for:.milliseconds(700))
            guard commands.suffix(2)==["切换到周视图","然后查看周五的安排"] else{throw Problem("Queue lost a clause.")}
            v.stop()
            try v.replay(s,key:"fixture")
            var decisions=0
            v.testGate={_,phase in if phase != .preview {decisions+=1};return phase == .settled}
            v.inject("关掉当前窗口")
            try await Task.sleep(for:.milliseconds(1550))
            guard commands.count==7,commands.last=="关掉当前窗口",decisions==2 else{throw Problem("Expected one endpoint retry and one receipt.")}
            v.stop()
            try v.replay(s,key:"fixture")
            decisions=0
            v.testGate={_,phase in if phase != .preview {decisions+=1};return false}
            v.inject("帮我打开")
            try await Task.sleep(for:.milliseconds(1610))
            guard decisions==2,commands.count==7 else{throw Problem("WAIT must end after boundary and one retry.")}
            v.stop()
            try v.replay(s,key:"fixture")
            v.testGate={_,_ in true}
            v.inject("不要关掉这个窗口")
            try await Task.sleep(for:.milliseconds(1150))
            v.inject("他说要打开日历")
            try await Task.sleep(for:.milliseconds(1150))
            guard commands.count==7 else{throw Problem("Non-command was dispatched.")}
            v.stop()
            try v.replay(s,key:"fixture")
            v.testGate={_,_ in try? await Task.sleep(for:.milliseconds(450));return true}
            v.inject("打开日历")
            try await Task.sleep(for:.milliseconds(360))
            s.homeDraft="手动输入"
            try await Task.sleep(for:.milliseconds(600))
            guard !v.enabled,!s.running,s.homeDraft=="手动输入",commands.count==7 else{
                throw Problem("Typing failed to preempt a pending voice command.")
            }
            s.homeDraft=""
            guard !v.enabled else{throw Problem("Clearing text restarted the microphone.")}
            print("HANDOFF PASS · typing cancels pending voice decisions and clearing text stays idle")
            print("ENDPOINT PASS · single retry, incomplete request, negation and reported speech")
            print("LIVE PASS · revision, duplicate, pause, wait, stop, early launch and continuation")
            try await checkTransitions(s)
            try await checkVoiceContext(s)
            try await checkLocalRules(s)
            return
        }
        let localAudio=args.count==4 && args[1]=="--local-audio"
        var gateCalls=[String]()
        if localAudio {
            v.testGate={text,phase in
                gateCalls.append(text)
                return phase != .preview
            }
        }
        let form=args.count==3 && args[1]=="--form"
        let demo=DemoWindow()
        defer{if form {demo.close()}}
        if form {
            let target=try await demo.open(mode:"--voice-form")
            s.apps=[target];s.selected=target.processIdentifier
            try await s.activate(target,visual:true)
            s.key=(readLine() ?? "").clean
            v.allowPreview=true
        }
        let start=timeNow()
        var audioEnd=start
        try v.replay(s,key:(readLine() ?? "").clean,withAudio:true)
        defer{v.stop()}
        for name in args.dropFirst(form || localAudio ? 2:1) {
            let file=try AVAudioFile(forReading:URL(fileURLWithPath:name))
            var last=""
            while file.framePosition<file.length {
                let buffer=AVAudioPCMBuffer(pcmFormat:file.processingFormat,frameCapacity:1024)!
                try file.read(into:buffer)
                v.inject(buffer)
                try await Task.sleep(for:.seconds(Double(buffer.frameLength)/file.processingFormat.sampleRate))
                if v.caption != last {last=v.caption;print("Partial",last);fflush(stdout)}
            }
            audioEnd=timeNow()
            // Keep the audio clock running across pauses, as the mic tap does.
            let silence=AVAudioPCMBuffer(pcmFormat:file.processingFormat,frameCapacity:1024)!
            silence.frameLength=1024
            for channel in 0..<Int(file.processingFormat.channelCount){
                silence.floatChannelData?[channel].update(repeating:0,count:1024)
            }
            for _ in 0..<Int(2.4*file.processingFormat.sampleRate/1024) {
                v.inject(silence)
                try await Task.sleep(for:.seconds(1024/file.processingFormat.sampleRate))
            }
            print("VOICE",v.enabled,v.caption,s.note)
            if !v.enabled {break}
        }
        for e in s.rows.reversed(){print(e.title,e.detail)}
        if form {
            let events=try demo.received()
            let parts=events.split(whereSeparator:{$0.isWhitespace})
            guard parts.count==2,parts[0]=="OPEN",let click=Double(parts[1]),click<audioEnd,
                  commands.joined().contains("项目"),commands.joined().contains("进度"),v.enabled else{
                throw Problem("Expected one early click and retained speech.")
            }
            print(String(format:"VOICE FORM PASS · click %.2fs, end %.2fs, project overview",click-start,audioEnd-start))
            return
        }
        if localAudio {
            guard commands.count==2,commands[0].contains("浏览器"),commands[1].contains("天气"),
                  gateCalls==[commands[1]],v.enabled else{
                throw Problem("Local speech replay missed an app or continuation.")
            }
            print("LOCAL AUDIO PASS · Apple Speech, local launch, one simulated gate call for follow-up")
            return
        }
        guard commands.count==args.count-1,commands[0].contains("浏览器"),commands[1].contains("天气"),!s.running,v.enabled else{throw Problem("Bad live voice sequence")}
        print("SPEECH PASS · local recognition, real Jev, continuous commands, still listening")
    }
}

extension Runner {
    @MainActor static func checkTransitions(_ s:Session)async throws {
        let v=s.liveSpeech
        var receipts=[String]()
        v.receipt={receipts.append($0)}
        v.simulateStreaming=true
        defer{v.stop();v.simulateStreaming=false;v.previewReceipt=nil}
        guard VoiceTurn.suffix("Open Mailbox",after:"Open Mail")==nil,
              VoiceTurn.suffix("查找编号12345",after:"查找编号123")==nil,
              VoiceTurn.suffix("Open Safari.",after:"Open Safari")=="",
              VoiceTurn.suffix("打开Safari然后搜索",after:"打开Safari")=="然后搜索" else{throw Problem("Incomplete token was committed.")}
        for line in ["click,@确认","click,@Share","click,@Sign Out","click,@Join","click,@Enable","click,123,456","press,enter"] {
            guard !SpokenCommand.allows(try DiveAction(line,goal:"")) else{throw Problem("Unsafe preview.")}
        }

        // A revised Latin name cancels a delayed decision, even when the
        // earlier spelling looks like a valid app by itself.
        try v.replay(s,key:"fixture")
        v.testGate={_,phase in
            if phase == .preview {try? await Task.sleep(for:.milliseconds(450))}
            return true
        }
        var previews=[SpokenCommand]()
        v.previewReceipt={_,command in previews.append(command)}
        v.inject("Open Mail")
        try await Task.sleep(for:.milliseconds(290))
        v.inject("Open Mailbox")
        v.injectFinal("Open Mailbox")
        try await Task.sleep(for:.milliseconds(580))
        guard previews.isEmpty,receipts==["Open Mailbox"] else{throw Problem("A revised app name triggered a stale preview.")}
        v.stop()

        try v.replay(s,key:"fixture")
        v.testGate={_,_ in true}
        v.inject("查看年度总结")
        try await Task.sleep(for:.milliseconds(400))
        v.inject("查看年度总结里面所有项目")
        try await Task.sleep(for:.milliseconds(550))
        guard previews.count==1 else{throw Problem("A preview ran without a prior receipt.")}
        previews[0].action="click,@概览"
        try await Task.sleep(for:.milliseconds(550))
        guard previews.count==2,previews.last?.prior?.action=="click,@概览" else{
            throw Problem("Did not carry a successful preview forward.")
        }
        previews[1].action="click,@项目"
        v.inject("查看年度总结里面所有项目按照日期排序")
        try await Task.sleep(for:.milliseconds(570))
        guard previews.count==2,previews[1].executedActions==["click,@概览","click,@项目"] else{throw Problem("Preview limit failed.")}
        v.injectFinal("查看年度总结里面所有项目按照日期排序")
        try await Task.sleep(for:.milliseconds(150))
        guard receipts.count==2,receipts.last=="查看年度总结里面所有项目按照日期排序" else{throw Problem("Final speech was lost after previews.")}
        v.stop()
        print("PREVIEW PASS · token revisions, reversible actions, bounded receipts, final speech")

        try v.replay(s,key:"fixture")
        var attempts=0
        v.testGate={_,_ in
            attempts+=1
            if attempts==1 {throw URLError(.networkConnectionLost)}
            return true
        }
        v.injectFinal("查看下周的安排")
        try await Task.sleep(for:.milliseconds(500))
        guard v.enabled,attempts==2,receipts.count==3 else{throw Problem("Voice retry failed.")}
        v.stop()
        try v.replay(s,key:"fixture")
        v.testGate={phrase,_ in
            if phrase.hasPrefix("查看") {try? await Task.sleep(for:.milliseconds(500))}
            return true
        }
        v.injectFinal("查看下周的安排")
        try await Task.sleep(for:.milliseconds(90))
        v.injectFinal("改成后天的安排")
        try await Task.sleep(for:.milliseconds(560))
        guard receipts.count==4,receipts.last=="改成后天的安排" else{throw Problem("Delayed result beat correction.")}
        s.running=true
        v.inject("请帮我打开，暂停")
        guard !s.running,v.enabled else{throw Problem("Spoken pause was queued behind work.")}
        v.stop()
        print("VOICE GATE PASS · one retry, new-segment correction, immediate pause")

        try v.replay(s,key:"fixture")
        v.testGate={_,_ in true}
        let firstPreview=previews.count
        v.inject("在屏幕上圈出标题")
        try await Task.sleep(for:.milliseconds(600))
        guard previews.count==firstPreview,
              InkRequest.intent("在屏幕上圈出标题") == .annotate else{throw Problem("A provisional drawing escaped")}
        v.injectFinal("在屏幕上圈出标题，改用绿色")
        try await Task.sleep(for:.milliseconds(550))
        guard receipts.last?.contains("绿色")==true else{throw Problem("Lost canvas revision")}
        v.stop()
        try v.replay(s,key:"fixture")
        let previewStart=previews.count
        let previousCount=receipts.count
        let bounds:[String:CGFloat]=["X":0,"Y":0,"Width":720,"Height":480]
        let surface=DiveSurface([kCGWindowOwnerPID as String:pid_t(32),kCGWindowNumber as String:CGWindowID(123),
            kCGWindowLayer as String:0,kCGWindowBounds as String:bounds])!
        s.areaSelection=AreaReference(surface:surface,region:CGRect(x:10,y:10,width:150,height:80),name:"Test",created:timeNow())
        v.inject("解释这里的内容")
        try await Task.sleep(for:.milliseconds(500))
        guard previews.count==previewStart else{throw Problem("Speculative turn consumed a selection")}
        v.injectFinal("解释这里的内容")
        try await Task.sleep(for:.milliseconds(500))
        guard receipts.count==previousCount+1 else{throw Problem("Missing selected-area voice instruction")}
        s.areaSelection=nil
        v.stop()
        print("VOICE CANVAS PASS · no provisional marks, revised phrase, selection waits for final")
        #if !FLASHDIVE_HEADLESS_VOICE
        let window=NSWindow(contentRect:NSRect(x:100,y:100,width:1,height:1),styleMask:.borderless,backing:.buffered,defer:true)
        window.alphaValue=0
        window.isReleasedWhenClosed=false
        defer{window.close();s.window=nil}
        s.window=window
        s.homeDraft="未发送"
        VoiceHotkeys.perform(.voice,session:s)
        guard !v.enabled,s.homeDraft=="未发送",window.isVisible else{throw Problem("Voice hotkey discarded the draft.")}
        s.homeDraft=""
        try v.replay(s,key:"fixture")
        VoiceHotkeys.perform(.voice,session:s)
        guard !v.enabled else{throw Problem("Voice shortcut did not stop.")}
        try v.replay(s,key:"fixture")
        VoiceHotkeys.perform(.bar,session:s)
        guard !v.enabled,!window.isVisible else{throw Problem("Hidden voice session stayed live.")}
        print("SHORTCUT PASS · preserve draft, stop, hide stops listening")
        #endif
    }
}

extension Runner {
    @MainActor static func checkVoiceContext(_ s:Session)async throws {
        func app(_ name:String,_ suffix:String="")->AppTarget {
            AppTarget(url:URL(fileURLWithPath:"/tmp/"+name+".app"),id:"test."+name+suffix,name:name)
        }
        func hypothesis(_ phrase:String,_ raw:String,_ options:[String],confidence:Float=0.3)->VoiceContext? {
            VoiceContext(phrase,spans:[.init(range:(phrase as NSString).range(of:raw),confidence:confidence,alternatives:options)],alternatives:[])
        }
        let palette=app("Palette")
        guard VoiceContext.trimLaunchPeriod("Open Palette.",apps:[palette])=="Open Palette",
              VoiceContext.trimLaunchPeriod("Type Palette.",apps:[palette])=="Type Palette.",
              VoiceContext.trimLaunchPeriod("Open demo.org.",apps:[palette])=="Open demo.org.",
              let candidate=hypothesis("open pallet","pallet",["Palette"]),
              candidate.launch(in:[palette])=="open Palette",
              candidate.launch(in:[palette,app("Pallet")])==nil,
              candidate.launch(in:[palette,app("Palette","Two")])==nil,
              hypothesis("open pallet","pallet",["Palette"],confidence:0.94)==nil,
              hypothesis("输入打开图测","图测",["图册"])==nil,
              hypothesis("打开图测然后搜索","图测",["图册"])==nil,
              hypothesis("open demo.org","demo",["demo"])==nil,
              hypothesis("打开图测","图测",["图册","图册集"])?.launch(in:[app("图册"),app("图册集")])==nil else{
            throw Problem("Speech alternative selected the wrong application.")
        }
        let visible=Word(text:"目录",box:.zero)
        guard let phrase=hypothesis("点击木录","木",["目"]),
              phrase.hint(in:[visible])=="目录",phrase.hint(in:[visible,visible])==nil,
              phrase.hint(in:[visible,Word(text:"木录",box:.zero)])==nil,
              phrase.hint(in:[Word(text:"删除",box:.zero)])==nil,
              hypothesis("click scent","scent",["Send"])?.hint(in:[Word(text:"Send",box:.zero)])==nil else{
            throw Problem("An ambiguous or risky alternative reached the UI prompt.")
        }
        let v=s.liveSpeech
        try v.replay(s,key:"fixture")
        var calls=0,received=[String]()
        let saved=v.receipt
        defer{v.stop();v.receipt=saved;v.testGate=nil}
        v.receipt={received.append($0)}
        v.testGate={_,_ in calls+=1;return false}
        v.inject("继续")
        try await Task.sleep(for:.milliseconds(430))
        guard received.isEmpty,calls==0 else{throw Problem("Partial speech triggered resume.")}
        v.injectFinal("继续")
        try await Task.sleep(for:.milliseconds(110))
        guard received==["继续"],calls==0 else{throw Problem("Explicit resume should work locally.")}
        let ticket=VoicePreflight("next",session:s)
        s.gen+=1
        guard !ticket.valid("next",session:s) else{throw Problem("Cancelled voice preview stayed valid.")}
        print("VOICE CONTEXT PASS · low confidence, ambiguity, OCR, sensitive actions, resume, stale preview")
    }
}

extension Runner {
    @MainActor static func checkLocalRules(_ s:Session)async throws {
        func app(_ name:String)->AppTarget {
            AppTarget(url:URL(fileURLWithPath:"/Fixture/"+name+".app"),id:"fixture."+name,name:name)
        }
        let apps=[app("星图"),app("沙漏"),app("Mail"),app("Visual Studio")]
        let resolve:(String)->VoiceRules.Launch?={VoiceRules.launch($0,apps:apps)}
        guard VoiceRules.timedBoundary(gap:0.181,tail:"查看资料"),
              !VoiceRules.timedBoundary(gap:0.179,tail:"查看资料"),
              !VoiceRules.timedBoundary(gap:0.25,tail:"的设置"),
              VoiceRules.timedBoundary(gap:0.33,tail:"的设置"),
              VoiceRules.launch("打开星图",apps:apps+[app("星图专业版")])?.acceptsPause==false,
              resolve("Open Visual")==nil,resolve("Open Mail")?.acceptsPause==false else{
            throw Problem("Unstable or ambiguous word boundary.")
        }
        for fragment in ["请帮我打","请帮我打开","请帮我帮","然后搜索明天上海","Then search the web"] {
            guard !VoiceRules.canProbe(fragment) else{throw Problem("Probed an incomplete request.")}
        }
        var turn=VoiceTurn()
        _=turn.hear("打开星图",now:1)
        guard turn.next(now:1.12,quiet:0.25,allowProbe:true,streaming:true,resolve:resolve)==nil,
              turn.next(now:1.4,quiet:0.1,allowProbe:true,streaming:true,resolve:resolve)==nil,
              let early=turn.next(now:1.5,quiet:0.18,allowProbe:true,streaming:true,resolve:resolve),
              early.launch?.command=="打开星图",early.tentative else{throw Problem("Both clocks are required.")}
        _=turn.hear("打开星图还是沙漏好",now:1.51)
        guard !turn.contains(early) else{throw Problem("Choice question kept the old launch.")}
        for text in ["打开星图，还是沙漏好？","打开星图，不对，打开沙漏","输入星图，然后打开沙漏",
                     "发送消息，内容是打开星图","打开星图？","打开星图，然后不要打开","打开星图，的设置",
                     "打开星图的设置","打开星图，改成沙漏","打开星图，然后暂停","Open Mail","打开 tom@"] {
            var check=VoiceTurn()
            _=check.hear(text,now:1)
            guard check.next(now:1.4,quiet:0.4,allowProbe:true,streaming:true,resolve:resolve)==nil else{
                throw Problem("Unexpected early decision for "+text)
            }
        }
        for separator in ["，",",","然后","接下来","接着","随后","下一步",""] {
            var check=VoiceTurn()
            let text="打开星图"+separator+"查看资料"
            _=check.hear(text,now:1,pauses:separator.isEmpty ? ["打开星图"]:[])
            guard let part=check.next(now:1,quiet:0,allowProbe:false,streaming:true,resolve:resolve),
                  part.launch?.command=="打开星图" else{throw Problem("Missed boundary "+separator)}
            check.commit(part.text,now:1)
            guard VoiceRules.withoutConnector(check.pending)=="查看资料" else{throw Problem("Lost suffix.")}
        }
        var revised=VoiceTurn()
        _=revised.hear("打开星图，接着打开沙漏，",now:1)
        revised.commit("打开星图",now:1)
        revised.commit("接着打开沙漏",now:1)
        guard revised.hear("打开星图接着打开沙漏然后查看资料",now:2) == .changed,
              revised.pending=="然后查看资料",
              revised.hear("打开星图接着打开计算器然后查看资料",now:3) == .revised else{
            throw Problem("Punctuation or target revision misclassified.")
        }
        let v=s.liveSpeech
        let oldCatalog=s.catalog,oldApps=s.apps
        let oldReceipt=v.receipt,oldGate=v.testGate
        s.apps=[];s.catalog=apps
        v.simulateStreaming=true
        defer {
            v.stop();v.simulateStreaming=false;v.receipt=oldReceipt;v.testGate=oldGate
            s.apps=oldApps;s.catalog=oldCatalog
        }
        var receipts=[String](),requests=[String]()
        var dispatched=0.0
        v.receipt={receipts.append($0);dispatched=timeNow()}
        v.testGate={text,_ in requests.append(text);return true}
        try v.replay(s,key:"fixture")
        let start=timeNow()
        v.inject("打开星图")
        try await Task.sleep(for:.milliseconds(340))
        guard receipts==["打开星图"],requests.isEmpty else{throw Problem("No local pause dispatch.")}
        let latency=Int((dispatched-start)*1000)
        v.inject("打开星图，然后打开沙漏，")
        try await Task.sleep(for:.milliseconds(100))
        v.injectFinal("打开星图然后打开沙漏")
        try await Task.sleep(for:.milliseconds(100))
        guard receipts==["打开星图","打开沙漏"],requests.isEmpty,v.enabled else{throw Problem("Duplicate or missing launch.")}
        v.stop()
        try v.replay(s,key:"fixture")
        v.inject("打开星图")
        v.inject("打开星图，")
        try await Task.sleep(for:.milliseconds(90))
        guard receipts.count==3,requests.isEmpty else{throw Problem("No trailing comma dispatch.")}
        v.injectFinal("打开星图然后输入你好，然后再见")
        try await Task.sleep(for:.milliseconds(120))
        guard requests==["然后输入你好，然后再见"],receipts.last==requests.last else{throw Problem("Dictation split.")}
        v.stop()
        try v.replay(s,key:"fixture")
        s.running=true
        v.inject("打开星图，")
        try await Task.sleep(for:.milliseconds(80))
        v.inject("打开星图，不对，打开沙漏")
        s.running=false
        try await Task.sleep(for:.milliseconds(240))
        guard receipts.count==4,requests.count==1 else{throw Problem("Queued launch beat revision.")}
        print("LOCAL RULES PASS · simulated pause \(latency) ms to receipt · 3 launches, zero gate calls · punctuation, clauses, correction and dictation")
    }
}
