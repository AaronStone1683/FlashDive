import AppKit
import AVFoundation
import Speech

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
            let measured=ceil((sample as NSString).size(withAttributes:[.font:CommandEditor.font]).width)
            guard w.frame.height==homeSize.height,w.frame.width>homeSize.width,s.homeDraft==sample,field.string==sample,
                  field.visibleRect.width>=measured,let container=field.textContainer,let layout=field.layoutManager,
                  layout.usedRect(for:container).height<28 else {
                throw Problem("Continuous input wrapped prematurely.")
            }
            print("IME PASS · marked text, commit, clear, continuous typing")
            guard field.isEditable,!s.liveSpeech.enabled else{throw Problem("Typing started the microphone or locked the editor.")}
            s.liveSpeech.start(s,language:"zh-CN")
            guard !s.liveSpeech.enabled,s.homeDraft==sample,s.gen==before else{throw Problem("Live Voice took over a typed draft.")}
            s.status(Session.prompt)
            print("DRAFT PASS · typing keeps the microphone off and protects the draft")
            s.homeDraft="  "
            s.submitDraft()
            guard !s.busy,!s.alert,s.gen==before else{throw Problem("Empty command accepted.")}
            guard let editor=w.firstResponder as? NSTextView else{throw Problem("Missing editor.")}
            editor.selectAll(nil)
            editor.insertText("打开浏览器",replacementRange:editor.selectedRange())
            guard s.homeDraft=="打开浏览器" else{throw Problem("Text entry failed.")}
            try await capture("short")
            let short=w.frame
            editor.insertText("，搜索 FlashDive，然后帮我找到它的项目主页和安装说明。",replacementRange:editor.selectedRange())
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
            guard !s.busy,s.alert,s.note.contains("邀请码") else{throw Problem("Return did not reach model preflight.")}
            guard let issue=s.rows.first,issue.bad,issue.title==s.note else{throw Problem("Missing preflight log.")}
            s.status(Session.prompt)
            try await Task.sleep(for:.milliseconds(80))
            s.running=true
            let review=DiveReview(message:"Check the saved file.").localizedDescription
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
            try await checkInk(dir)
            print("TEXT HOME PASS · floating bar / Esc / console / restore")
            exit(0)
        }catch{print("TEXT HOME FAIL",error.localizedDescription);exit(1)}
    }
}

extension Delegate {
    // Optional, generated speech files only. Run through the same streaming
    // request as Live Voice without a microphone, decision API or dispatch.
    func checkSpeech(_ dir:URL)async throws {
        for (name,locale,word) in [("mandarin","zh-CN","文件夹"),("english","en-US","calendar")] {
            let file=dir.appendingPathComponent(name+".aiff")
            guard FileManager.default.fileExists(atPath:file.path) else{continue}
            let audio=try AVAudioFile(forReading:file)
            guard let recognizer=SFSpeechRecognizer(locale:Locale(identifier:locale)),
                  recognizer.supportsOnDeviceRecognition,recognizer.isAvailable else{
                throw Problem("On-device speech unavailable for "+locale)
            }
            let stream=LiveSpeechStream(hints:[])
            let (events,sink)=AsyncStream<String>.makeStream()
            let recognition=recognizer.recognitionTask(with:stream.request){result,error in
                if let result {sink.yield(result.bestTranscription.formattedString)}
                if error != nil || result?.isFinal==true {sink.finish()}
            }
            defer{recognition.cancel();sink.finish()}
            while audio.framePosition<audio.length {
                let buffer=AVAudioPCMBuffer(pcmFormat:audio.processingFormat,frameCapacity:1024)!
                try audio.read(into:buffer)
                stream.append(buffer)
                try await Task.sleep(for:.seconds(Double(buffer.frameLength)/audio.processingFormat.sampleRate))
            }
            stream.end()
            let timeout=Task {try await Task.sleep(for:.seconds(5));sink.finish()}
            defer{timeout.cancel()}
            var transcript=""
            for await text in events {transcript=text}
            guard transcript.lowercased().contains(word),!session.running else {
                throw Problem("Voice check failed for "+locale)
            }
            print("VOICE PASS",locale)
        }
    }
}

extension Delegate {
    // Route synthetic events to FlashDive's own views only. No physical mouse
    // input, other apps, desktop images, keys or model calls are needed.
    func checkInk(_ dir:URL)async throws {
        func bad(_ line:Int = #line)->Problem {Problem("Screen pen regression at "+String(line))}
        try checkMetalInk()
        let ink=session.inkPad
        let draft=session.homeDraft
        defer{ink.reset()}
        guard InkRequest.intent("清除屏幕标注。") == .clear,
              InkRequest.intent("圈出当前窗口的搜索框") == .annotate,
              InkRequest.intent("Open screen pen") == .draw,
              InkRequest.intent("在绘图软件里画圈")==nil,InkRequest.intent("Draw a circle in Freeform")==nil,
              InkRequest.intent("打开 Circle")==nil,InkRequest.intent("不要圈出标题")==nil,InkRequest.intent("搜索画圈软件")==nil else{throw bad()}
        let rect=CGRect(x:-500,y:120,width:500,height:300)
        func strokes(_ raw:String,rect:CGRect,top:CGFloat)throws->[InkStroke] {
            try raw.split(separator:"\n").map{line in
                guard let command=try InkCommand.parse(String(line)) else{throw bad()}
                return try command.stroke(rect:rect,top:top)
            }
        }
        guard InkIllustration.catalog.count>=1000 else{throw bad()}
        let objects=try strokes("sketch,🚀,auto,350,420,380\nsketch,🎈,blue,670,450,290",rect:rect,top:1000)
        var motion=InkPlayback()
        for object in objects {
            guard let art=object.illustration,!art.outline.isEmpty,art.image.width>100 else{throw bad()}
            motion.append(object,ttl:12,at:0,reduceMotion:false)
        }
        var intermediate=InkFrame(),complete=InkFrame()
        motion.render(into:&intermediate,at:0.6)
        motion.render(into:&complete,at:motion.remaining(at:0)+0.1)
        guard intermediate.tip != nil,intermediate.layers.first?.fill==0,
              complete.layers.count==2,complete.layers.allSatisfy({$0.fill==1}),complete.tip==nil else{throw bad()}
        print("INK SKETCH PASS · bundled catalog, outlines, tint and completed fills")
        let examples=try strokes("box,blue,20,40,140,240\narrow,coral,60,700,300,40",rect:rect,top:1000)
        guard examples.count==2,examples[0].path.boundingBoxOfPath==CGRect(x:-490,y:808,width:60,height:60) else{throw bad()}
        let rings=try strokes("ellipse,blue,100,300,900,400\nellipse,green,100,300,160,400",rect:rect,top:1000)
        for (ring,x) in zip(rings,[-50,-420]) {
            guard ring.path.contains(CGPoint(x:-450,y:790)),ring.path.contains(CGPoint(x:x,y:760)) else{throw bad()}
        }
        for line in ["click,100,200","marker,red,0,0,2,2","pen,blue,0,0,1001,1","box,white,20,20,20,300","arrow,amber,20,20,200,90\npress,enter"] {
            guard (try? strokes(line,rect:rect,top:1000))==nil else{throw bad()}
        }
        print("INK START · toolbar")
        session.toggleInk()
        try await Task.sleep(for:.milliseconds(280))
        guard ink.drawing,!ink.isClickThrough,w.isVisible,let view=ink.boards.first,
              let panel=view.window,let tools=ink.toolbar,let root=tools.contentView,
              tools.isVisible,tools.frame.width>400 else{throw Problem("Missing toolbar or transparent drawing surface.")}
        if let rep=root.bitmapImageRepForCachingDisplay(in:root.bounds){
            root.cacheDisplay(in:root.bounds,to:rep)
            try rep.representation(using:.png,properties:[:])?.write(to:dir.appendingPathComponent("ink-toolbar.png"))
        }
        func mouse(_ type:NSEvent.EventType,_ x:CGFloat,_ y:CGFloat)throws{
            guard let event=NSEvent.mouseEvent(with:type,location:CGPoint(x:x,y:y),modifierFlags:[],timestamp:timeNow(),
                windowNumber:panel.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:1) else{throw bad()}
            switch type {
            case .leftMouseDown:view.mouseDown(with:event)
            case .leftMouseDragged:view.mouseDragged(with:event)
            default:view.mouseUp(with:event)
            }
        }
        for (i,tool) in [InkTool.pen,.marker,.arrow,.ellipse,.box].enumerated() {
            ink.tool=tool
            let x=CGFloat(i)*90+40
            try mouse(.leftMouseDown,x,80)
            try mouse(.leftMouseDragged,x+40,130)
            try mouse(.leftMouseUp,x+60,180)
        }
        guard ink.strokes.count==5,ink.hasInk,ink.strokes[1].marker else{throw bad()}
        ink.tool = .eraser
        try mouse(.leftMouseDown,40,80)
        try mouse(.leftMouseUp,40,80)
        guard ink.strokes.count==4 else{throw Problem("Eraser failed.")}
        ink.undo();guard ink.strokes.count==5 else{throw bad()}
        ink.redo();guard ink.strokes.count==4 else{throw bad()}
        ink.clear();guard !ink.hasInk,ink.drawing else{throw bad()}
        ink.undo();ink.finish()
        guard !ink.drawing,ink.isClickThrough,w.isVisible,ink.hasInk,ink.toolbar==nil,
              session.homeDraft==draft else{throw Problem("Done failed to release pointer or preserve draft.")}
        session.toggleInk()
        guard let esc=NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:timeNow(),
            windowNumber:panel.windowNumber,context:nil,characters:"\u{1b}",charactersIgnoringModifiers:"\u{1b}",isARepeat:false,keyCode:53) else{throw bad()}
        NSApp.sendEvent(esc)
        guard !ink.drawing,ink.boards.isEmpty,!ink.hasInk,w.isVisible else{throw Problem("Esc left an overlay.")}
        print("INK PASS · coordinates / tools / erase / undo / clear / click-through / Esc / draft")
    }
}
