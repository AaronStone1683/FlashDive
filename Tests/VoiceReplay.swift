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
        NSApplication.shared.setActivationPolicy(.accessory)
        NSApplication.shared.run()
    }
    @MainActor static func run()async throws {
        let s=Session(),v=s.liveSpeech
        s.simpleHome=true;s.axMode=true;s.appVision=true
        s.refresh()
        var commands=[String]()
        v.receipt={commands.append($0);print("RECEIPT",$0);fflush(stdout)}
        let args=CommandLine.arguments
        if args.count==1 {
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
            return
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
        for name in args.dropFirst(form ? 2:1) {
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
        guard commands.count==args.count-1,commands[0].contains("浏览器"),commands[1].contains("天气"),!s.running,v.enabled else{throw Problem("Bad live voice sequence")}
        print("SPEECH PASS · local recognition, real Jev, continuous commands, still listening")
    }
}
