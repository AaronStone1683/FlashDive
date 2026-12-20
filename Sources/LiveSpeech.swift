import AppKit
import AVFoundation
import Accelerate
import Speech

// Audio enters on a realtime queue. Seal the stream before accepting an end
// result so that a trailing tap callback cannot append after endAudio().
final class LiveSpeechStream {
    let request=SFSpeechAudioBufferRecognitionRequest()
    private let lock=NSLock()
    private var closed=false
    init(hints:[String]){
        request.requiresOnDeviceRecognition=true
        request.shouldReportPartialResults=true
        request.taskHint = .dictation
        request.addsPunctuation=false
        request.contextualStrings=Array(hints.prefix(64))
    }
    func append(_ buffer:AVAudioPCMBuffer){
        lock.lock();defer{lock.unlock()}
        if !closed && buffer.frameLength>0 {request.append(buffer)}
    }
    func end(){
        lock.lock();defer{lock.unlock()}
        guard !closed else{return}
        closed=true
        request.endAudio()
    }
}

/// A fan can sit above the initial speech threshold indefinitely. Only
/// learn louder background levels from sustained low-variation buffers.
struct SpeechLevel {
    private(set) var floor:Float=0.001
    private var low=Float.infinity,high:Float=0
    private var span=0.0
    mutating func voiced(_ level:Float,duration:Double)->Bool {
        span+=duration
        low=min(low,level);high=max(high,level)
        if span>=0.48 {
            if low>floor,high<=low*1.65 {floor=min(0.012,low)}
            span=0;low = .infinity;high=0
        }
        if level>max(0.003,floor*3) {return true}
        floor=min(0.012,0.96*floor+0.04*level)
        return false
    }
}

/// One tap survives recognition-task boundaries. Only the current recognition
/// request receives audio. No microphone buffers cross into the decision API.
final class LiveAudio {
    private let lock=NSLock()
    private var stream:LiveSpeechStream?
    // While the old recognizer flushes its last words, the tap keeps the
    // beginning of the next utterance (bounded to the hand-off deadline).
    private var handoff=[AVAudioPCMBuffer]()
    private var draining=false
    func finishSegment(){
        lock.lock()
        let old=stream
        stream=nil;draining=true
        lock.unlock()
        old?.end()
    }
    private var strength=0.0
    var meter:Double {lock.lock();defer{lock.unlock()};return strength}
    private var lastSound=0.0
    private var onset=0.0
    var speechOnset:Double {lock.lock();defer{lock.unlock()};return onset}
    private var levels=SpeechLevel()
    var lastVoice:Double {lock.lock();defer{lock.unlock()};return lastSound}
    func replace(_ next:LiveSpeechStream?) {
        lock.lock()
        let old=stream
        if let next {for buffer in handoff {next.append(buffer)}}
        handoff.removeAll()
        draining=false
        stream=next
        lock.unlock()
        old?.end()
    }
    func append(_ buffer:AVAudioPCMBuffer) {
        guard buffer.frameLength>0 else{return}
        var level:Float=0
        if let samples=buffer.floatChannelData?[0] {
            vDSP_rmsqv(samples,1,&level,vDSP_Length(buffer.frameLength))
        }
        lock.lock()
        let power=min(1,sqrt(Double(max(0,level-levels.floor*2))*12))
        strength=0.68*strength+0.32*power
        if levels.voiced(level,duration:Double(buffer.frameLength)/buffer.format.sampleRate) {
            let now=timeNow()
            if now-lastSound>0.55 {onset=now}
            lastSound=now
        }
        if draining,handoff.count<96,let copy=buffer.copy() as? AVAudioPCMBuffer {handoff.append(copy)}
        else {stream?.append(buffer)}
        lock.unlock()
    }
}

@MainActor final class LiveSpeech:ObservableObject {
    @Published private(set) var enabled=false
    @Published private(set) var caption=""
    private weak var session:Session?
    private var engine:AVAudioEngine?
    private var audio=LiveAudio()
    var meter:Double {audio.meter}
    private var recognizer:SFSpeechRecognizer?
    private var recognition:SFSpeechRecognitionTask?
    private var renewal:Task<Void,Never>?
    private var decision:Task<Void,Never>?
    private var judging:VoiceTurn.Piece?
    private var previews=[(piece:VoiceTurn.Piece,command:SpokenCommand)]()
    private var preview:(piece:VoiceTurn.Piece,command:SpokenCommand)? {previews.last}
    private var gateSerial=0
    private var decisionAudioTime=0.0
    private var escape:Any?
    private var hints=[String]()
    private var generation=0,segment=0
    private var segmentStarted=0.0
    private var firstTranscript:Double?
    private var transcript=""
    private var turn=VoiceTurn()
    private var failures=0
    private var finishing:Double?
    private var provider=VoiceGate.jev
    private var secret=""

    func start(_ s:Session,language:String){
        guard !enabled,!s.running,s.simpleHome,s.areaPicker==nil else{return}
        guard s.homeDraft.clean.isEmpty,(s.window as? DiveWindow)?.editor?.hasMarkedText() != true else{
            s.recordIssue("Finish your draft before starting Live Voice.",source:"Voice");return
        }
        provider=s.voiceGate
        secret=provider == .jev ? s.activeJev.clean:s.activeArk.clean
        guard !secret.isEmpty else{s.recordIssue("Activate an invite or add your \(provider.rawValue) key in Settings → Developer.",source:"Voice");return}
        session=s;generation+=1;enabled=true;caption="Preparing microphone…"
        s.status(Session.prompt)
        let id=generation
        Task {
            let mic=await AVCaptureDevice.requestAccess(for:.audio)
            guard generation==id else{return}
            guard mic else{fail("Allow microphone access in System Settings.");return}
            let permission=await withCheckedContinuation{continuation in
                SFSpeechRecognizer.requestAuthorization{continuation.resume(returning:$0)}
            }
            guard generation==id else{return}
            guard permission == .authorized else{fail("Allow Speech Recognition in System Settings.");return}
            do {
                let device=AVAudioEngine()
                let input=device.inputNode
                let format=input.outputFormat(forBus:0)
                guard format.sampleRate>0,format.channelCount>0 else{throw Problem("No microphone input.")}
                try connect(language:language,hints:s.apps.compactMap(\.localizedName))
                let sink=audio
                input.installTap(onBus:0,bufferSize:1024,format:nil){buffer,_ in sink.append(buffer)}
                engine=device
                device.prepare()
                try device.start()
                escape=NSEvent.addGlobalMonitorForEvents(matching:.keyDown){[weak self] e in
                    if e.keyCode==53 {Task{@MainActor in if self?.generation==id {self?.stop()}}}
                }
                s.log(Entry(title:"Live Voice started",detail:provider.rawValue))
            } catch {fail(error.localizedDescription)}
        }
    }
    private func connect(language:String,hints:[String])throws {
        guard let service=SFSpeechRecognizer(locale:Locale(identifier:language)),
              service.supportsOnDeviceRecognition,service.isAvailable else{throw Problem("On-device speech is unavailable for this language.")}
        self.hints=VoiceRecognition.hints(language:language,apps:hints)
        recognizer=service
        caption="Listening…"
        rotate()
        startClock()
    }
    private func startClock(){
        let id=generation
        renewal=Task { [weak self] in
            while !Task.isCancelled {
                do {try await Task.sleep(for:.milliseconds(60))}catch{return}
                guard let self,self.generation==id else{return}
                self.tick()
            }
        }
    }
    private func tick(){
        let now=timeNow(),age=now-segmentStarted
        if let engine,!engine.isRunning {fail("Microphone stopped. Check your input device.");return}
        let last=audio.lastVoice
        let quiet=now-last
        if !turn.pending.isEmpty,now-turn.changed>10,decision==nil {
            dropPending("Unfinished phrase expired.")
        }
        offer(now:now,quiet:recognizer==nil ? now-turn.changed:quiet)
        guard recognizer != nil else{return}
        if let finishing {
            if now-finishing>1.25 {
                dropPending("No final transcription. Please repeat.")
                rotate()
            }
            return
        }
        if !transcript.isEmpty && (age>51 || (quiet>0.52 && now-turn.changed>0.25)) {
            finishing=now
            audio.finishSegment()
        }else if transcript.isEmpty && (age>51 || (age>43 && quiet>0.6)) {rotate()}
    }
    private func rotate(){
        guard enabled,let recognizer else{return}
        segment+=1
        let token=segment
        let old=recognition
        let input=LiveSpeechStream(hints:hints)
        finishing=nil;turn.boundary();transcript="";segmentStarted=timeNow();firstTranscript=nil
        audio.replace(input)
        old?.cancel()
        recognition=recognizer.recognitionTask(with:input.request){[weak self] result,error in
            let phrase=result?.bestTranscription.formattedString ?? ""
            // Recognition can trail the mic by several words. Locate pauses
            // on the transcription timeline, never at the last partial string.
            let words=result?.bestTranscription.segments ?? []
            let pauses=zip(words,words.dropFirst()).compactMap { a,b -> String? in
                guard b.timestamp-a.timestamp-a.duration>=0.32,
                      let range=Range(b.substringRange,in:phrase) else{return nil}
                return String(phrase[..<range.lowerBound])
            }
            let final=result?.isFinal==true
            let failure=error as NSError?
            Task { @MainActor in
                guard let self,self.enabled,self.segment==token else{return}
                if !phrase.clean.isEmpty {
                    self.failures=0
                    self.hear(final ? VoiceRecognition.finalized(phrase):phrase,final:final,pauses:pauses)
                    if final && self.segment==token {
                        if VoiceRecognition.incompleteAddress(self.turn.pending) {
                            self.dropPending("Incomplete address. Please repeat the full address.")
                            self.caption="Repeat the full address…"
                        }
                    }
                }
                guard self.enabled,self.segment==token else{return}
                if final || failure != nil {
                    if failure != nil && !final {
                        if !self.transcript.isEmpty {self.dropPending("Recognition interrupted. Please repeat.")}
                        if timeNow()-self.segmentStarted<2 {self.failures+=1}
                        if self.failures>=3 {self.fail("Speech recognition repeatedly stopped. Check the input device.");return}
                    }
                    self.rotate()
                }
            }
        }
    }
    private func cancelDecision(){
        gateSerial+=1
        decision?.cancel();decision=nil;judging=nil
    }
    private func dropPending(_ message:String){
        if let s=session,preview != nil,s.running,s.gen==previewGeneration {s.cancel(reason:message)}
        cancelDecision();previews.removeAll()
        turn.discard(transcript)
        caption="Listening…"
        session?.log(Entry(title:message,detail:"Voice"))
    }
    private func hear(_ phrase:String,final:Bool=false,pauses:[String]=[]){
        guard enabled,let s=session else{return}
        let now=timeNow()
        transcript=phrase.clean
        if firstTranscript==nil,recognizer != nil,!transcript.isEmpty {
            firstTranscript=now
            let onset=audio.speechOnset
            let detail=onset>0 && onset>=segmentStarted-1.25 && onset<=now
                ? "Speech onset · \(Int((now-onset)*1000)) ms":"Local ASR"
            s.log(Entry(title:final ? "First transcript (final)":"First partial transcript",detail:detail))
        }
        switch turn.hear(transcript,now:now,final:final,pauses:pauses){
        case .stop:
            if s.running {s.cancel(reason:"Paused by voice.")}
            dropPending("Paused by voice. Listening for the next command.")
            caption="Paused · Listening…"
            return
        case .revised:
            if s.running {s.cancel(reason:"Speech revised.")}
            dropPending("Earlier words changed. Please repeat the correction.")
            rotate()
            return
        case .corrected:
            cancelDecision()
            previews.removeAll()
            if s.running {s.cancel(reason:"Voice correction.")}
        case .unchanged,.changed:break
        }
        if let preview,!turn.contains(preview.piece) {
            if s.running && s.gen==previewGeneration {s.cancel(reason:"Speech revised.")}
            if preview.command.renderedOn != nil {s.clearGuidance()}
            previews.removeAll{!turn.contains($0.piece)}
        }
        if VoiceTurn.nonRequest(turn.pending) {
            if s.running && VoiceTurn.correction(turn.pending) {s.cancel(reason:"Voice correction.")}
            if final {dropPending("Ignored non-command speech.")}
            else {cancelDecision();caption=turn.pending}
            return
        }
        if let active=judging,!turn.contains(active) || (active.tentative && (final || turn.hasBoundary(active))) {
            cancelDecision()
        }
        if s.running && VoiceTurn.correction(turn.pending) {s.cancel(reason:"Voice correction.")}
        guard turn.pending.count<=1000 else{dropPending("Voice command too long.");return}
        caption=turn.pending.isEmpty ? "Listening…":turn.pending
        offer(now:now,quiet:0)
    }
    private var previewGeneration = -1
    private var streaming:Bool {
        #if GLIDE_LIVE_TEST
        if simulateStreaming {return true}
        #endif
        return recognizer != nil
    }

    // Single-flight decisions, coalesced ASR updates. WAIT retains the entire
    // uncommitted buffer. Only a successful handoff consumes its exact prefix.
    private func offer(now:Double,quiet:Double){
        guard enabled,decision==nil,!turn.pending.isEmpty,!VoiceTurn.nonRequest(turn.pending),let s=session,s.areaPicker==nil,
              let piece=turn.next(now:now,quiet:quiet,
                  allowProbe:s.areaSelection==nil && !s.inkPad.drawing && !s.running && previews.count<2 && (preview==nil || preview?.command.action != nil),
                  streaming:streaming,previewBase:preview?.piece.text),
              turn.contains(piece) else{return}
        if recognizer != nil {
            s.log(Entry(title:"Speech · "+piece.phase.rawValue,detail:"Since ASR update · \(Int(max(0,now-turn.changed)*1000)) ms"))
        }
        gateSerial+=1
        let id=gateSerial
        judging=piece
        decisionAudioTime=audio.lastVoice
        decision=Task { [weak self] in
            guard let self else{return}
            defer {
                if self.gateSerial==id {
                    self.decision=nil;self.judging=nil
                    // Updates that arrived while judging share one pending buffer.
                    // Drain the latest valid phrase immediately, without a FIFO of stale partials.
                    let now=timeNow()
                    self.offer(now:now,quiet:now-(self.recognizer==nil ? self.turn.changed:self.audio.lastVoice))
                }
            }
            do {
                let start=timeNow()
                let ready:Bool
                do {ready=try await self.judge(piece,previous:self.turn.previous)}
                catch let transient as URLError where [.timedOut,.networkConnectionLost,.cannotConnectToHost].contains(transient.code) {
                    guard self.current(id,piece) else{return}
                    // A preview is optional. Keep listening for the real endpoint.
                    if piece.tentative {return}
                    try await Task.sleep(for:.milliseconds(160))
                    guard self.current(id,piece) else{return}
                    s.log(Entry(title:"Retrying voice decision",detail:self.provider.rawValue))
                    ready=try await self.judge(piece,previous:self.turn.previous)
                }
                guard self.current(id,piece) else{return}
                let elapsed=Int((timeNow()-start)*1000)
                s.log(Entry(title:ready ? "Voice ready":"Waiting for more speech",detail:"\(self.provider.rawValue) · \(piece.phase.rawValue) · \(elapsed) ms"))
                guard ready else{self.turn.waited(piece);return}
                // A normal continuation waits for the current operation. Only
                // an explicit stop/correction preempts already dispatched work.
                while s.running || s.inkPad.isStroking {
                    try await Task.sleep(for:.milliseconds(50))
                    guard self.current(id,piece) else{return}
                }
                guard self.current(id,piece),s.simpleHome,s.homeDraft.clean.isEmpty,s.areaPicker==nil,
                      (s.window as? DiveWindow)?.editor?.hasMarkedText() != true else{return}
                self.submit(piece,session:s)
            }catch {
                if self.current(id,piece){self.fail(error.localizedDescription)}
            }
        }
    }
    private func current(_ id:Int,_ piece:VoiceTurn.Piece)->Bool {
        enabled && gateSerial==id && !Task.isCancelled && turn.contains(piece) &&
            (piece.phase != .settled || audio.lastVoice==decisionAudioTime)
    }
    private func judge(_ piece:VoiceTurn.Piece,previous:String)async throws->Bool {
        #if GLIDE_LIVE_TEST
        if let testGate {return try await testGate(piece.text,piece.phase)}
        #endif
        return try await provider.ready(piece.text,previous:String(previous.suffix(320)),key:secret,phase:piece.phase,selected:session?.areaSelection != nil)
    }
    private func submit(_ piece:VoiceTurn.Piece,session s:Session) {
        let now=timeNow()
        let input=piece.text
        if input.folded==turn.previous.folded,now-turn.submitted<2 {
            turn.commit(input,now:now)
            caption=turn.pending.isEmpty ? "Listening…":turn.pending
            return
        }
        guard !piece.tentative || s.areaSelection==nil else{return}
        let launch=s.areaSelection==nil && s.selected==0 && EntryIntent.parse(input)?.kind == .open &&
            AppTarget.match(input,in:s.applicationChoices)?.openOnly==true
        if piece.tentative && launch && turn.pending != input && !turn.hasBoundary(piece) {return}
        // A close request cannot use the speculative navigation executor.
        if piece.tentative,let intent=EntryIntent.parse(input),intent.kind != .open {return}
        let tentative=piece.tentative && !launch
        // Do not render a successful speculative turn a second time on ASR final.
        if !tentative,let preview,preview.piece.text.folded==input.folded,
           let surface=preview.command.renderedOn,InkRequest.front()==surface {
            turn.commit(input,now:now);previews.removeAll()
            caption=turn.pending.isEmpty ? "Listening…":turn.pending
            return
        }
        let prior=previews.last(where:{$0.command.action != nil})?.command
        let command=SpokenCommand(provisional:tentative,prior:prior,session:s)
        if tentative {
            // Keep an unpunctuated prefix until the next actual boundary.
            // The final turn receives the performed action and a new frame.
            previews.append((piece,command))
        }else{
            previews.removeAll()
            turn.commit(input,now:now)
            caption=turn.pending.isEmpty ? "Listening…":turn.pending
        }
        #if GLIDE_LIVE_TEST
        if tentative {previewReceipt?(input,command)}
        if let receipt {
            if !tentative {receipt(input)}
            if !tentative || !allowPreview {return}
        }
        #endif
        s.dispatchCommand(input,launchOnly:launch,voice:command)
        if tentative {previewGeneration=s.gen}
    }
    private func fail(_ message:String){
        let s=session
        stop()
        s?.recordIssue(message,source:"Voice")
    }
    func stop(){
        guard enabled else{return}
        enabled=false;generation+=1;segment+=1
        cancelDecision();previews.removeAll();previewGeneration = -1;finishing=nil;firstTranscript=nil
        renewal?.cancel();renewal=nil
        if let escape {NSEvent.removeMonitor(escape);self.escape=nil}
        engine?.inputNode.removeTap(onBus:0);engine?.stop();engine=nil
        audio.replace(nil);audio=LiveAudio()
        recognition?.cancel();recognition=nil;recognizer=nil
        if let s=session,s.running {s.cancel(reason:"Live Voice stopped.")}
        if let s=session {s.log(Entry(title:"Live Voice stopped",detail:provider.rawValue))}
        session=nil;secret="";hints=[];caption="";turn=VoiceTurn();transcript="";failures=0
    }
    #if GLIDE_LIVE_TEST
    var simulateStreaming=false
    var allowPreview=false
    var receipt:((String)->Void)?
    var previewReceipt:((String,SpokenCommand)->Void)?
    var testGate:((String,VoiceGate.Phase) async throws->Bool)?
    func replay(_ s:Session,key:String,withAudio:Bool=false)throws {
        provider = .jev;secret=key;session=s;enabled=true;generation+=1
        if withAudio {try connect(language:"zh-CN",hints:s.apps.compactMap(\.localizedName))}else{startClock()}
    }
    func inject(_ phrase:String){hear(phrase)}
    func injectFinal(_ phrase:String){hear(phrase,final:true);turn.boundary();transcript=""}
    func inject(_ buffer:AVAudioPCMBuffer){audio.append(buffer)}
    #endif
}
