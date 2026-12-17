import AppKit
import AVFoundation

extension Delegate {
    // Exercise the command field without recording audio or issuing a network
    // request. An unconfigured test provider stops submission at preflight.
    func checkHome(_ dir:URL)async {
        let s=session
        func capture(_ name:String)async throws {
            try await Task.sleep(for:.milliseconds(280))
            if let view=w.firstResponder as? NSTextView,let layout=view.layoutManager,let c=view.textContainer {
                layout.ensureLayout(for:c)
                guard abs(view.frame.width-view.visibleRect.width)<1,
                      layout.usedRect(for:c).width<=view.visibleRect.width+1 else{
                    throw Problem("Editor wider than the visible area at "+name)
                }
            }
            _=try snapshot(dir.appendingPathComponent(name+".png"))
        }
        func send(_ key:UInt16,_ value:String,_ flags:NSEvent.ModifierFlags=[])throws {
            guard let event=NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:flags,
                timestamp:timeNow(),windowNumber:w.windowNumber,context:nil,characters:value,
                charactersIgnoringModifiers:value,isARepeat:false,keyCode:key) else{throw Problem("Missing key event.")}
            NSApp.sendEvent(event)
        }
        do {
            guard s.simpleHome,s.appVision,s.axMode,w.styleMask == .borderless,
                  w.level == .floating,!w.isOpaque,w.canBecomeKey,w.frame.size==homeSize else{
                throw Problem("Floating bar layout failed.")
            }
            try await capture("home")
            let oldFrame=w.frame
            let center=CGPoint(x:oldFrame.midX,y:NSScreen.screens[0].frame.maxY-oldFrame.midY)
            s.avoidBar(center)
            guard !w.frame.contains(NSPoint(x:oldFrame.midX,y:oldFrame.midY)) else{throw Problem("Bar did not move.")}
            w.setFrameOrigin(oldFrame.origin)
            let before=s.gen
            guard let field=w.firstResponder as? CommandTextView,field.promptVisible else{throw Problem("Placeholder missing.")}
            field.setMarkedText("d",selectedRange:NSRange(location:1,length:0),replacementRange:field.selectedRange())
            try await capture("marked")
            s.submitDraft()
            guard field.hasMarkedText(),!field.promptVisible,s.homeDraft.isEmpty,!s.running else{throw Problem("IME pre-edit leaked.")}
            field.insertText("打",replacementRange:field.markedRange())
            try await capture("committed")
            guard !field.hasMarkedText(),s.homeDraft=="打",!field.promptVisible else{throw Problem("IME commit failed.")}
            field.selectAll(nil)
            field.deleteBackward(nil)
            try await Task.sleep(for:.milliseconds(240))
            guard field.promptVisible else{throw Problem("Placeholder did not return.")}
            let sample="dsddddjksjdlsjfdkiklsdkjksjdkjlksdjsdlkjdsldkjs"
            for char in sample {
                field.insertText(String(char),replacementRange:field.selectedRange())
                try await Task.sleep(for:.milliseconds(12))
            }
            try await capture("continuous")
            guard w.frame.height==homeSize.height,w.frame.width>500,s.homeDraft==sample,field.string==sample,
                  let container=field.textContainer,let layout=field.layoutManager,layout.usedRect(for:container).height<28 else {
                throw Problem("Continuous input wrapped prematurely.")
            }
            print("IME PASS · marked text, commit, clear, continuous typing")
            let voice=s.dictation
            let first=voice.begin(s,selection:NSRange(location:0,length:sample.utf16.count))
            voice.receive("修改",final:false,failed:false,token:first)
            voice.receive("修改文字",final:false,failed:false,token:first)
            guard s.homeDraft=="修改文字",!s.running else{throw Problem("Partial results appended or ran.")}
            voice.cancel()
            let second=voice.begin(s,selection:NSRange(location:0,length:sample.utf16.count))
            voice.receive("迟到的结果",final:true,failed:false,token:first)
            guard s.homeDraft==sample,voice.busy else{throw Problem("Late voice callback overwrote input.")}
            voice.receive("保留文字",final:false,failed:false,token:second)
            voice.receive("",final:false,failed:true,token:second)
            guard s.homeDraft=="保留文字",!s.running,!s.alert,!voice.busy,s.gen==before else{throw Problem("Recognition interruption lost text.")}
            print("DRAFT PASS · corrections, cancel, late callback, partial recovery")
            s.homeDraft="  "
            s.submitDraft()
            guard !s.busy,!s.alert,s.gen==before else{throw Problem("Empty command accepted.")}
            guard let editor=w.firstResponder as? NSTextView else{throw Problem("Missing editor.")}
            editor.selectAll(nil)
            editor.insertText("打开浏览器",replacementRange:editor.selectedRange())
            guard s.homeDraft=="打开浏览器" else{throw Problem("Text entry failed.")}
            try await capture("short")
            let short=w.frame
            editor.insertText("，搜索 Glide，然后帮我找到它的项目主页和安装说明。",replacementRange:editor.selectedRange())
            try await capture("long")
            guard short.width>homeSize.width,w.frame.width>short.width,w.frame.height==homeSize.height,
                  abs(oldFrame.midX-w.frame.midX)<=1,oldFrame.maxY==w.frame.maxY else{
                throw Problem("Width or anchor failed.")
            }
            let bounds=w.screen!.visibleFrame
            w.setFrameOrigin(NSPoint(x:bounds.maxX-w.frame.width-12,y:bounds.minY+12))
            let wrapped=String(repeating:"核对每份文件的标题、版本和日期，按日期从新到旧排列，并将重复的文件标出来。",count:3)
            s.homeDraft=wrapped
            try await capture("wrap")
            guard bounds.contains(w.frame),w.frame.width<=820,w.frame.height>homeSize.height else{throw Problem("Wrap failed.")}
            s.homeDraft=String(repeating:"Long text 🚀 ",count:55)
            try await capture("limit")
            guard bounds.contains(w.frame),w.frame.height>homeSize.height+60,w.frame.height<=homeSize.height+90 else{throw Problem("Line limit failed.")}
            editor.selectAll(nil)
            editor.deleteBackward(nil)
            try await Task.sleep(for:.milliseconds(250))
            guard w.frame.size==homeSize else{throw Problem("Shrink failed.")}
            w.setFrameOrigin(oldFrame.origin)
            print("LAYOUT PASS · grow, center, wrap, screen edges, five-line limit, shrink")
            s.homeDraft="Show me my next meeting"
            try await capture("command")
            guard !s.busy,s.gen==before else{throw Problem("Typing ran the command.")}
            try await checkSpeech(dir)
            s.homeDraft="Show me my next meeting"
            try await Task.sleep(for:.milliseconds(240))
            let visibleBefore=Set(NSApp.windows.filter{$0.isVisible}.map(ObjectIdentifier.init))
            s.key=""
            try send(36,"\r")
            try await Task.sleep(for:.milliseconds(180))
            guard !s.busy,s.alert,s.note.contains("方舟") else{throw Problem("Return did not reach model preflight.")}
            guard let issue=s.rows.first,issue.bad,issue.title==s.note else{throw Problem("Missing preflight log.")}
            s.status(Session.prompt)
            try await Task.sleep(for:.milliseconds(80))
            s.running=true
            let review=RecoveryHandoff(kind:.confirm,message:"Check the saved file.").localizedDescription
            s.recordIssue(review,source:"Test")
            s.running=false
            try await Task.sleep(for:.milliseconds(330))
            guard s.alert,s.rows.first?.title==review,s.rows.first?.bad==true,s.rows.contains(where:{$0.id==issue.id}),
                  NSApp.windows.allSatisfy({!$0.isVisible || visibleBefore.contains(ObjectIdentifier($0))}) else{
                throw Problem("Unexpected popup or missing Activity log.")
            }
            print("QUIET ACTIVITY PASS · preflight and final review logged without opening a window")
            print("RETURN PASS · command field, explicit submission, empty input")
            s.status(Session.prompt)
            s.homeDraft=""
            s.running=true
            s.beginVisualWait(frame:1,model:"Test",token:s.gen)
            try await capture("running")
            let activeGoal=s.text
            s.homeDraft="再打开第一个结果"
            try await capture("follow")
            guard s.text==activeGoal,s.running else{throw Problem("Draft changed the live goal.")}
            try send(53,"\u{1b}")
            guard !s.running,s.gen != before,!s.rows.contains(where:{$0.pending}),w.level == .floating else{throw Problem("Escape did not cancel.")}
            guard s.homeDraft=="再打开第一个结果" else{throw Problem("Lost follow-up.")}
            s.showHome(false)
            guard !s.simpleHome,w.frame.size==fullSize else{throw Problem("Console size mismatch.")}
            s.showHome(true)
            guard s.simpleHome,w.frame.size==homeSize else{throw Problem("Bar size mismatch.")}
            guard s.homeDraft=="再打开第一个结果" else{throw Problem("Console lost follow-up.")}
            print("TEXT HOME PASS · floating bar / Esc / console / restore")
            exit(0)
        }catch{print("TEXT HOME FAIL",error.localizedDescription);exit(1)}
    }
}

extension Delegate {
    // Optional, generated speech files only. Run through the same streaming
    // request and draft handling as the mic. Never touch the live input node.
    func checkSpeech(_ dir:URL)async throws {
        for (name,locale,word) in [("mandarin","zh-CN","文件夹"),("english","en-US","calendar")] {
            let file=dir.appendingPathComponent(name+".aiff")
            guard FileManager.default.fileExists(atPath:file.path) else{continue}
            let audio=try AVAudioFile(forReading:file)
            let voice=session.dictation
            let before=session.gen
            session.homeDraft=""
            let token=voice.begin(session,selection:nil)
            let stream=try voice.connect(language:locale,token:token,hints:[])
            while audio.framePosition<audio.length {
                let buffer=AVAudioPCMBuffer(pcmFormat:audio.processingFormat,frameCapacity:1024)!
                try audio.read(into:buffer)
                stream.append(buffer)
                try await Task.sleep(for:.seconds(Double(buffer.frameLength)/audio.processingFormat.sampleRate))
            }
            session.submitDraft()
            guard session.gen==before,!session.running else{throw Problem("Dictation started a task.")}
            for _ in 0..<45 where voice.busy {try await Task.sleep(for:.milliseconds(100))}
            guard session.homeDraft.lowercased().contains(word),!voice.busy,!session.running,before==session.gen else {
                throw Problem("Voice check failed for "+locale+" · "+session.note+" · "+session.homeDraft)
            }
            print("VOICE PASS",locale,session.homeDraft)
            session.homeDraft=""
        }
    }
}
