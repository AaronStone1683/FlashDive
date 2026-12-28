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
        request.addsPunctuation=true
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
    private var cloud:DoubaoASR?
    func useDoubao(_ next:DoubaoASR?) {
        lock.lock();cloud=next;lock.unlock()
    }
    private var experimental:ExperimentalASR?
    func useExperimental(_ next:ExperimentalASR?) {
        lock.lock();experimental=next;lock.unlock()
    }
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
        let local=experimental,remote=cloud
        lock.unlock()
        local?.append(buffer)
        remote?.append(buffer)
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
    private var experimental:ExperimentalASR?
    private var useLocal=false
    private var cloud:DoubaoASR?
    private var hasAudio:Bool {cloud != nil || experimental != nil || recognizer != nil}
    private var context:(text:String,value:VoiceContext)?
    private var warmup:Task<Void,Never>?
    private var lastWarm=0.0
    private var startup:Task<Void,Never>?
    private var renewal:Task<Void,Never>?
    private var decision:Task<Void,Never>?
    private var judging:VoiceTurn.Piece?
    private var previews=[(piece:VoiceTurn.Piece,command:SpokenCommand)]()
    private var preview:(piece:VoiceTurn.Piece,command:SpokenCommand)? {previews.last}
    private var gateSerial=0
    private var decisionAudioTime=0.0
    private var escape:Any?
    private var hints=[String]()
    private var pin:VoiceNavigationPin?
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
        guard !secret.isEmpty else{s.recordIssue("Activate an invite or add your \(provider.rawValue) key in Settings → Access & API Keys.",source:"Voice");return}
        session=s;generation+=1;enabled=true;caption="Preparing microphone…"
        s.status(Session.prompt)
        let id=generation
        startup=Task {
            defer{if generation==id {startup=nil}}
            let mic=await AVCaptureDevice.requestAccess(for:.audio)
            guard generation==id else{return}
            guard mic else{fail("Allow microphone access in System Settings.");return}
            do {
                let device=AVAudioEngine()
                let input=device.inputNode
                let format=input.outputFormat(forBus:0)
                guard format.sampleRate>0,format.channelCount>0 else{throw Problem("No microphone input.")}
                let names=s.apps.compactMap(\.localizedName)+s.applicationChoices.map(\.name)
                if UserDefaults.standard.bool(forKey:DoubaoASR.preferenceKey),let key=s.storedKeys?.doubao {
                    caption="Connecting to Doubao…"
                    let remote=DoubaoASR(socket:VolcSpeechSocket(key:key))
                    do {
                        try await remote.connect(keywords:VoiceRecognition.vocabulary())
                        guard generation==id else{remote.stop();return}
                        cloud=remote
                        remote.listen(onResult:{ [weak self] text,final in
                            guard let self,self.generation==id,self.cloud != nil else{return}
                            self.streamTranscript(text,final:final)
                        },onFailure:{ [weak self] in
                            self?.cloudFailed(language:language,names:names,token:id)
                        })
                        audio.useDoubao(remote)
                        caption="Listening…";segmentStarted=timeNow();startClock()
                        s.log(Entry(title:"Doubao · Seed-ASR Realtime 2.0",detail:"Voice"))
                    }catch{
                        guard generation==id else{return}
                        s.log(Entry(title:"Doubao unavailable · check Speech key, access and network. Using local recognition.",detail:"Voice"))
                    }
                }
                if cloud==nil {
                    try await startLocal(s,language:language,names:names,id:id)
                    guard generation==id else{return}
                }
                let sink=audio
                input.installTap(onBus:0,bufferSize:1024,format:nil){buffer,_ in sink.append(buffer)}
                engine=device
                device.prepare()
                try device.start()
                escape=NSEvent.addGlobalMonitorForEvents(matching:.keyDown){[weak self] e in
                    if e.keyCode==53 {Task{@MainActor in if self?.generation==id {self?.stop()}}}
                }
                s.log(Entry(title:"Live Voice started",detail:provider.rawValue))
            } catch {if generation==id {fail(error.localizedDescription)}}
        }
    }
    private func cloudFailed(language:String,names:[String],token:Int){
        guard generation==token,let s=session,cloud != nil else{return}
        audio.useDoubao(nil);cloud?.stop();cloud=nil
        renewal?.cancel();renewal=nil
        dropPending("Doubao disconnected · switching to local recognition. Please repeat.")
        turn.boundary();transcript="";firstTranscript=nil
        caption="Preparing local recognition…"
        startup=Task {
            defer{if generation==token {startup=nil}}
            guard generation==token else{return}
            do {try await startLocal(s,language:language,names:names,id:token)}
            catch {if generation==token {fail(error.localizedDescription)}}
        }
    }
    private func startLocal(_ s:Session,language:String,names:[String],id:Int)async throws {
        if ExperimentalASR.enabled && ExperimentalASR.available {
            useLocal=true
            do {
                let local=try await ExperimentalASR.open(language:language,onResult:{ [weak self] text,final in
                    guard let self,self.generation==id,self.useLocal,self.experimental != nil else{return}
                    self.streamTranscript(text,final:final)
                },onFailure:{ [weak self] in
                    guard let self,self.generation==id,self.useLocal else{return}
                    self.useLocal=false
                    if self.experimental != nil {self.fallback(language:language,names:names,token:id)}
                })
                guard generation==id else{local.stop();return}
                if useLocal {
                    experimental=local;audio.useExperimental(local)
                    caption="Listening…";segmentStarted=timeNow();startClock()
                    s.log(Entry(title:"SenseVoice · on device",detail:"Voice"))
                }else{local.stop()}
            }catch{if generation==id {useLocal=false}}
        }
        guard generation==id else{return}
        if experimental==nil {
            if ExperimentalASR.enabled {s.log(Entry(title:"SenseVoice unavailable · using Apple Speech",detail:"Voice"))}
            try await connectApple(language:language,names:names,token:id)
            guard generation==id else{return}
        }
    }
    private func streamTranscript(_ text:String,final:Bool){
        if !text.clean.isEmpty {
            hear(final ? VoiceRecognition.finalized(text):text,final:final)
        }else if final && !transcript.isEmpty {
            dropPending("No final transcription. Please repeat.")
        }
        guard enabled,final else{return}
        if VoiceRecognition.incompleteAddress(turn.pending) {
            dropPending("Incomplete address. Please repeat the full address.")
        }
        turn.boundary();transcript="";firstTranscript=nil;segmentStarted=timeNow()
    }
    private func fallback(language:String,names:[String],token:Int){
        audio.useExperimental(nil);experimental?.stop();experimental=nil
        renewal?.cancel();renewal=nil
        dropPending("SenseVoice stopped · using Apple Speech. Please repeat.")
        turn.boundary();transcript="";firstTranscript=nil
        caption="Preparing Apple Speech…"
        Task {
            guard generation==token else{return}
            do {try await connectApple(language:language,names:names,token:token)}
            catch {if generation==token {fail(error.localizedDescription)}}
        }
    }
    private func connectApple(language:String,names:[String],token:Int)async throws {
        let permission=await withCheckedContinuation{continuation in
            SFSpeechRecognizer.requestAuthorization{continuation.resume(returning:$0)}
        }
        guard generation==token else{return}
        guard permission == .authorized else{throw Problem("Allow Speech Recognition in System Settings.")}
        try connect(language:language,hints:names)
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
        offer(now:now,quiet:hasAudio ? quiet:now-turn.changed)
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
        // These app names stay on device. Doubao still gets only explicit
        // custom terms, never window titles, OCR, history, or installed apps.
        var active=[String]()
        if let s=session {
            active=[s.target?.localizedName,s.boundTarget?.localizedName,s.followUpApp?.localizedName,
                    NSWorkspace.shared.frontmostApplication?.localizedName].compactMap{$0}
            active+=s.conversation.tasks.recent().suffix(3).reversed().map(\.app)
        }
        let input=LiveSpeechStream(hints:VoiceRecognition.prioritized(hints,active:active))
        finishing=nil;turn.boundary();transcript="";segmentStarted=timeNow();firstTranscript=nil
        audio.replace(input)
        old?.cancel()
        recognition=recognizer.recognitionTask(with:input.request){[weak self] result,error in
            let phrase=result?.bestTranscription.formattedString ?? ""
            // Recognition can trail the mic by several words. Locate pauses
            // on the transcription timeline, never at the last partial string.
            let words=result?.bestTranscription.segments ?? []
            let pauses=zip(words,words.dropFirst()).compactMap { a,b -> String? in
                let gap=b.timestamp-a.timestamp-a.duration
                guard gap>=VoiceRules.shortPause,let range=Range(b.substringRange,in:phrase),
                      VoiceRules.timedBoundary(gap:gap,tail:String(phrase[range.lowerBound...])) else{return nil}
                return String(phrase[..<range.lowerBound])
            }
            let final=result?.isFinal==true
            let failure=error as NSError?
            let acoustic=final ? VoiceContext(phrase,spans:words.map{
                VoiceContext.Span(range:$0.substringRange,confidence:$0.confidence,alternatives:$0.alternativeSubstrings)
            },alternatives:result?.transcriptions.dropFirst().prefix(4).map(\.formattedString) ?? []):nil
            Task { @MainActor in
                guard let self,self.enabled,self.segment==token else{return}
                if final && phrase.clean.isEmpty && !self.transcript.isEmpty {
                    self.dropPending("No final transcription. Please repeat.")
                }
                if !phrase.clean.isEmpty {
                    self.failures=0
                    self.hear(final ? VoiceRecognition.finalized(phrase):phrase,final:final,pauses:pauses,acoustic:acoustic)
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
    // Establish transport only. Never send speech, app names, tokens or
    // screenshots on the speculative connection.
    private func warm(_ s:Session,now:Double) {
        guard engine != nil,hasAudio,now-lastWarm>35,turn.pending.count>=2,
              !VoiceTurn.isResume(turn.pending),!VoiceTurn.correction(turn.pending) else{return}
        let gate=provider,ark=s.diveModel == .ark || gate == .ark,token=generation
        warmup?.cancel();lastWarm=now
        warmup=Task { [weak self,weak s] in
            async let planner:Bool = ark ? Ark.preconnect():false
            async let classifier:Bool = gate == .jev ? VoiceGate.connectJev():false
            _=await (planner,classifier)
            guard !Task.isCancelled,self?.generation==token else{return}
            s?.traceVoice(stage:"preconnect",ms:Int((timeNow()-now)*1000))
        }
    }
    private func dropPending(_ message:String){
        warmup?.cancel();warmup=nil;context=nil;pin=nil
        if let s=session,preview != nil,s.running,s.gen==previewGeneration {s.cancel(reason:message)}
        cancelDecision();previews.removeAll()
        turn.discard(transcript)
        caption="Listening…"
        session?.log(Entry(title:message,detail:"Voice"))
    }
    private func hear(_ phrase:String,final:Bool=false,pauses:[String]=[],acoustic:VoiceContext?=nil){
        guard enabled,let s=session else{return}
        let now=timeNow()
        let firstWords=transcript.isEmpty
        if firstWords {pin=nil}
        transcript=phrase.clean
        context=acoustic.map{(transcript,$0)}
        if firstTranscript==nil,hasAudio,!transcript.isEmpty {
            firstTranscript=now
            let onset=audio.speechOnset
            if onset>0 && onset>=segmentStarted-1.25 && onset<=now {s.traceVoice(stage:"asr",ms:Int((now-onset)*1000))}
            let detail=onset>0 && onset>=segmentStarted-1.25 && onset<=now
                ? "Speech onset · \(Int((now-onset)*1000)) ms":(cloud==nil ? "Local ASR":"Doubao ASR")
            s.log(Entry(title:final ? "First transcript (final)":"First partial transcript",detail:detail))
        }
        // At idle an isolated partial “wait” may grow into “wait until …”.
        // During a task or gate it remains an immediate interrupt.
        if !final,!s.running,decision==nil,previews.isEmpty,turn.pending.isEmpty,
           transcript.lowercased()=="wait" {pin=nil;caption=transcript;return}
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
            previews.removeAll{!turn.contains($0.piece)}
        }
        if VoiceTurn.nonRequest(turn.pending) {
            if s.running && VoiceTurn.correction(turn.pending) {s.cancel(reason:"Voice correction.")}
            if final {dropPending("Ignored non-command speech.")}
            else {cancelDecision();caption=turn.pending}
            return
        }
        // Pin before any async decision, once per recognition segment.
        // No screen reads on synthetic replay and no foreground activation.
        if firstWords {
            #if FLASHDIVE_LIVE_TEST
            if let testPin {pin=testPin()}
            else {pin=engine == nil ? nil:VoiceNavigationPin.capture(s)}
            #else
            pin=VoiceNavigationPin.capture(s)
            #endif
        }
        if VoiceNavigation.parse(turn.pending)==nil {warm(s,now:now)}
        if let active=judging,!turn.contains(active) || (active.tentative && (final || turn.hasBoundary(active) ||
            (active.launch==nil && VoiceRules.opensApp(turn.pending)))) {
            cancelDecision()
        }
        if s.running && VoiceTurn.correction(turn.pending) {s.cancel(reason:"Voice correction.")}
        guard turn.pending.count<=1000 else{dropPending("Voice command too long.");return}
        caption=turn.pending.isEmpty ? "Listening…":turn.pending
        offer(now:now,quiet:0)
    }
    private var previewGeneration = -1
    private var streaming:Bool {
        #if FLASHDIVE_LIVE_TEST
        if simulateStreaming {return true}
        #endif
        return hasAudio
    }

    private func navigate(_ action:VoiceNavigation,pin:VoiceNavigationPin,in s:Session)->Bool {
        #if FLASHDIVE_LIVE_TEST
        if let testNavigate {return testNavigate(pin,action)}
        if engine==nil {return false}
        #endif
        return pin.dispatch(action,in:s)
    }
    // Single-flight decisions, coalesced ASR updates. WAIT retains the entire
    // uncommitted buffer. Only a successful handoff consumes its exact prefix.
    private func offer(now:Double,quiet:Double){
        guard enabled,decision==nil,!turn.pending.isEmpty,!VoiceTurn.nonRequest(turn.pending),let s=session,s.areaPicker==nil,
              let piece=turn.next(now:now,quiet:quiet,
                  allowProbe:s.areaSelection==nil && !s.inkPad.drawing && !s.running && previews.count<2 && (preview==nil || preview?.command.action != nil),
                  streaming:streaming,previewBase:preview?.piece.text,
                  resolve:{ text in
                      guard s.selected==0,s.areaSelection==nil,!s.inkPad.drawing,s.secondPID==0,
                            VoiceRules.opensApp(text) else{return nil}
                      return VoiceRules.launch(text,apps:s.applicationChoices)
                  }),
              turn.contains(piece) else{return}
        if hasAudio {
            s.log(Entry(title:"Speech · "+piece.phase.rawValue,detail:"Since ASR update · \(Int(max(0,now-turn.changed)*1000)) ms"))
        }
        if previews.isEmpty,let pin,let action=turn.directNavigation(piece),
           action != .browserBack || pin.browser {
            // A final is handled in this actor turn. Never defer, retry, or
            // re-target a direct gesture when its original surface is stale.
            self.pin=nil
            // A recognizer may resend a back command on segment rollover.
            // Repeated scroll gestures are useful and deliberately allowed.
            if action == .browserBack,VoiceNavigation.parse(turn.previous)==action,now-turn.submitted<2 {
                turn.commit(piece.text,now:now);caption="Listening…";return
            }
            guard navigate(action,pin:pin,in:s) else{
                dropPending("Navigation skipped · check the active window and repeat.")
                return
            }
            let elapsed=Int(max(0,timeNow()-now)*1000)
            turn.commit(piece.text,now:now)
            caption="Listening…"
            s.saveCheckpoint(nil)
            s.traceVoice(stage:action == .browserBack ? "local-back":"local-scroll",ms:elapsed)
            s.entryStatus(action == .browserBack ? "Back requested":"Scroll requested", "Local voice · \(elapsed) ms")
            return
        }
        gateSerial+=1
        let id=gateSerial
        judging=piece
        // Pin previews before waiting on the network. If the user switches
        // windows, never transplant a command onto the newly focused window.
        let prepared=piece.tentative ? VoicePreflight(piece.launch?.command ?? piece.text,session:s):nil
        decisionAudioTime=audio.lastVoice
        decision=Task { [weak self] in
            guard let self else{return}
            defer {
                if self.gateSerial==id {
                    self.decision=nil;self.judging=nil
                    // Updates that arrived while judging share one pending buffer.
                    // Drain the latest valid phrase immediately, without a FIFO of stale partials.
                    let now=timeNow()
                    self.offer(now:now,quiet:now-(self.hasAudio ? self.audio.lastVoice:self.turn.changed))
                }
            }
            do {
                let start=timeNow()
                let ready:Bool
                do {
                    if piece.launch != nil || (piece.phase == .boundary && VoiceTurn.isResume(piece.text)) {ready=true}
                    else {ready=try await self.judge(piece,previous:self.turn.previous)}
                }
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
                s.traceVoice(stage:"decision",ms:elapsed)
                let source=piece.launch == nil ? self.provider.rawValue : (piece.tentative ? "Local pause":"Local clause")
                s.log(Entry(title:ready ? "Voice ready":"Waiting for more speech",detail:"\(source) · \(piece.phase.rawValue) · \(elapsed) ms"))
                guard ready else{self.turn.waited(piece);return}
                // A normal continuation waits for the current operation. Only
                // an explicit stop/correction preempts already dispatched work.
                while s.running || s.inkPad.isStroking {
                    try await Task.sleep(for:.milliseconds(50))
                    guard self.current(id,piece) else{return}
                }
                guard self.current(id,piece),s.simpleHome,s.homeDraft.clean.isEmpty,s.areaPicker==nil,
                      (s.window as? DiveWindow)?.editor?.hasMarkedText() != true else{return}
                if let local=piece.launch {
                    guard s.selected==0,s.areaSelection==nil,!s.inkPad.drawing,s.secondPID==0,
                          VoiceRules.launch(piece.text,apps:s.applicationChoices)==local else{return}
                }
                if let prepared,!prepared.valid(piece.launch?.command ?? piece.text,session:s) {
                    s.log(Entry(title:"Skipped preview · target changed",detail:"Voice"));return
                }
                self.submit(piece,session:s)
            }catch {
                if self.current(id,piece) {
                    if piece.tentative {s.log(Entry(title:"Skipped preview · waiting for speech endpoint",detail:"Voice"))}
                    else{self.fail(error.localizedDescription)}
                }
            }
        }
    }
    private func current(_ id:Int,_ piece:VoiceTurn.Piece)->Bool {
        enabled && gateSerial==id && !Task.isCancelled && turn.contains(piece) &&
            (!(piece.phase == .settled || (piece.launch != nil && piece.tentative)) || audio.lastVoice==decisionAudioTime)
    }
    private func judge(_ piece:VoiceTurn.Piece,previous:String)async throws->Bool {
        #if FLASHDIVE_LIVE_TEST
        if let testGate {return try await testGate(piece.text,piece.phase)}
        #endif
        return try await provider.ready(piece.text,previous:String(previous.suffix(320)),key:secret,phase:piece.phase,selected:session?.areaSelection != nil)
    }
    private func submit(_ piece:VoiceTurn.Piece,session s:Session) {
        let now=timeNow()
        let heard=piece.text
        let acoustic=(!piece.tentative && context?.text==heard) ? context?.value:nil
        let correction=s.areaSelection==nil && s.selected==0 ? acoustic?.launch(in:s.applicationChoices):nil
        let input=piece.launch?.command ?? correction ?? (heard.hasSuffix(".") ? VoiceContext.trimLaunchPeriod(heard,apps:s.applicationChoices):heard)
        if correction != nil {s.log(Entry(title:"Resolved an app name from on-device speech alternatives",detail:"Voice"))}
        if heard.folded==turn.previous.folded,now-turn.submitted<2 {
            turn.commit(heard,now:now)
            caption=turn.pending.isEmpty ? "Listening…":turn.pending
            return
        }
        // A speech prefix can still change its target, color or count. Do
        // not start a visible drawing until the phrase has been committed.
        guard !piece.tentative || (s.areaSelection==nil && InkRequest.intent(input)==nil) else{return}
        let launch=s.areaSelection==nil && s.selected==0 && EntryIntent.parse(input)?.kind == .open &&
            AppTarget.match(input,in:s.applicationChoices)?.openOnly==true
        if piece.launch != nil && !launch {return}
        if piece.tentative && launch && piece.launch==nil {return}
        // A close request cannot use the speculative navigation executor.
        if piece.tentative,let intent=EntryIntent.parse(input),intent.kind != .open {return}
        let tentative=piece.tentative && !launch
        let prior=previews.last(where:{$0.command.action != nil})?.command
        let command=SpokenCommand(provisional:tentative,prior:prior,session:s,context:acoustic)
        if tentative {
            // Keep an unpunctuated prefix until the next actual boundary.
            // The final turn receives the performed action and a new frame.
            previews.append((piece,command))
        }else{
            previews.removeAll()
            turn.commit(heard,now:now)
            caption=turn.pending.isEmpty ? "Listening…":turn.pending
        }
        #if FLASHDIVE_LIVE_TEST
        if tentative {previewReceipt?(input,command)}
        if let receipt {
            if !tentative {receipt(input)}
            if !tentative || !allowPreview {return}
        }
        #endif
        s.traceVoice(stage:"handoff",ms:Int(max(0,now-turn.changed)*1000))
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
        startup?.cancel();startup=nil
        warmup?.cancel();warmup=nil;lastWarm=0;context=nil
        cancelDecision();previews.removeAll();previewGeneration = -1;finishing=nil;firstTranscript=nil
        renewal?.cancel();renewal=nil
        if let escape {NSEvent.removeMonitor(escape);self.escape=nil}
        engine?.inputNode.removeTap(onBus:0);engine?.stop();engine=nil
        audio.useDoubao(nil);cloud?.stop();cloud=nil
        useLocal=false;audio.useExperimental(nil);experimental?.stop();experimental=nil
        audio.replace(nil);audio=LiveAudio()
        recognition?.cancel();recognition=nil;recognizer=nil
        if let s=session,s.running {s.cancel(reason:"Live Voice stopped.")}
        if let s=session {s.log(Entry(title:"Live Voice stopped",detail:provider.rawValue))}
        session=nil;secret="";pin=nil;hints=[];caption="";turn=VoiceTurn();transcript="";failures=0
    }
    #if FLASHDIVE_LIVE_TEST
    var testPin:(()->VoiceNavigationPin?)?
    var testNavigate:((VoiceNavigationPin,VoiceNavigation)->Bool)?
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
    func injectStream(_ text:String,_ final:Bool){streamTranscript(text,final:final)}
    func injectFinal(_ phrase:String){hear(phrase,final:true);turn.boundary();transcript=""}
    func inject(_ buffer:AVAudioPCMBuffer){audio.append(buffer)}
    #endif
}
