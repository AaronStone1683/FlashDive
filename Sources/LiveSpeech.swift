import AppKit
import AVFoundation
import Accelerate
import Speech

/// One tap survives recognition-task boundaries. Only the current recognition
/// request receives audio. No microphone buffers cross into the decision API.
final class LiveAudio {
    private let lock=NSLock()
    private var stream:DictationStream?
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
    private var lastSound=0.0
    private var floor:Float=0.001
    var lastVoice:Double {lock.lock();defer{lock.unlock()};return lastSound}
    func replace(_ next:DictationStream?) {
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
        if level>max(0.003,floor*3) {lastSound=timeNow()}
        else {floor=min(0.012,0.96*floor+0.04*level)}
        if draining,handoff.count<96,let copy=buffer.copy() as? AVAudioPCMBuffer {handoff.append(copy)}
        else {stream?.append(buffer)}
        lock.unlock()
    }
}

/// Tracks committed prefixes of Apple's revisable, cumulative transcription.
/// A new recognition task starts with an empty prefix, not an empty dialogue.
struct VoiceTurn {
    private(set) var consumed=""
    private(set) var pending=""
    private var carry=""
    private(set) var continuation=""
    private(set) var previous=""
    private(set) var changed=0.0
    private(set) var revision=0
    private(set) var submitted=0.0
    static func control(_ phrase:String)->Bool {
        let command=phrase.folded.trimmingCharacters(in:.punctuationCharacters)
        return ["暂停","停下","停一下","停止","等一下","等一等","等下","先停一下","取消","别动","pause","stop","holdon","wait"].contains(command)
    }
    static func suffix(_ words:String,after prefix:String)->String? {
        if prefix.isEmpty {return words.clean}
        var rest=words[...]
        for c in prefix.folded {
            while rest.first?.isWhitespace==true {rest=rest.dropFirst()}
            guard let first=rest.first,first.lowercased()==String(c) else{return nil}
            rest=rest.dropFirst()
        }
        return String(rest).trimmingCharacters(in:.whitespacesAndNewlines.union(CharacterSet(charactersIn:",，。!！")))
    }
    enum Update {case unchanged,changed,stop,revised}
    static func leadingLaunch(_ words:String,in apps:[AppTarget])->String? {
        guard let boundary=words.range(of:#"(?:然后|接着|并且|再帮我|[，,]|\s+and\s+)"#,options:[.regularExpression,.caseInsensitive]) else{return nil}
        let head=String(words[..<boundary.lowerBound]).clean
        guard EntryIntent.parse(head)?.kind == .open,AppTarget.match(head,in:apps)?.openOnly==true else{return nil}
        return head
    }
    mutating func hear(_ words:String,now:Double,apps:[AppTarget]=[])->Update {
        guard let tail=Self.suffix(words,after:consumed) else{return .revised}
        if Self.control(tail) {return .stop}
        let joined=[carry,tail].filter{!$0.isEmpty}.joined(separator:" ")
        let new=Self.leadingLaunch(joined,in:apps) ?? joined
        // Further words do not invalidate a still-identical launch decision.
        continuation=String(joined.dropFirst(new.count))
        if Self.control(continuation.clean) {return .stop}
        if pending==new {return .unchanged}
        changed=now;revision+=1;pending=new
        return .changed
    }
    mutating func boundary(){
        carry=pending+continuation
        consumed=""
    }
    mutating func commit(_ words:String,now:Double){
        previous=pending
        if !continuation.isEmpty && words.hasSuffix(continuation) {
            consumed=String(words.dropLast(continuation.count))
            carry=""
        }else{
            consumed=words;carry=continuation
        }
        pending="";continuation="";revision+=1;submitted=now
    }
    mutating func discard(_ words:String) {
        consumed=words;carry="";pending="";continuation="";revision+=1
    }
}

@MainActor final class LiveSpeech:ObservableObject {
    @Published private(set) var enabled=false
    @Published private(set) var caption=""
    private weak var session:Session?
    private var engine:AVAudioEngine?
    private var audio=LiveAudio()
    private var recognizer:SFSpeechRecognizer?
    private var recognition:SFSpeechRecognitionTask?
    private var renewal:Task<Void,Never>?
    private var decision:Task<Void,Never>?
    private let preparation=VoicePreparation()
    private var escape:Any?
    private var hints=[String]()
    private var generation=0,segment=0
    private var segmentStarted=0.0
    private var transcript=""
    private var turn=VoiceTurn()
    private var failures=0
    private var finishing:Double?
    private var finalizedRevision:Int?
    private var provider=VoiceGate.jev
    private var secret=""

    func start(_ s:Session,language:String){
        guard !enabled,!s.running,!s.dictation.busy,s.simpleHome else{return}
        guard s.homeDraft.clean.isEmpty,(s.window as? DiveWindow)?.editor?.hasMarkedText() != true else{
            s.recordIssue("Finish your draft before starting Live Voice.",source:"Voice");return
        }
        provider=s.voiceGate
        secret=provider == .jev ? s.jevKey.clean:s.key.clean
        guard !secret.isEmpty else{s.recordIssue("Set the \(provider.rawValue) key in Settings.",source:"Voice");return}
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
        let id=generation
        renewal=Task { [weak self] in
            while !Task.isCancelled {
                do {try await Task.sleep(for:.milliseconds(200))}catch{return}
                guard let self,self.generation==id else{return}
                self.tick()
            }
        }
    }
    private func tick(){
        let now=timeNow(),age=now-segmentStarted
        if let engine,!engine.isRunning {fail("Microphone stopped. Check your input device.");return}
        if !turn.pending.isEmpty,now-turn.changed>8 {
            preparation.reset()
            decision?.cancel()
            turn.discard(transcript)
            caption="Listening…"
        }
        if let finishing {
            if now-finishing>1.25 {
                dropPending("No final transcription. Please repeat.")
                rotate()
            }
            return
        }
        let quiet=now-audio.lastVoice
        if !transcript.isEmpty && (age>51 || (quiet>0.62 && now-turn.changed>0.25)) {
            finishing=now
            audio.finishSegment()
        }else if transcript.isEmpty && (age>51 || (age>43 && quiet>0.6)) {rotate()}
    }
    private func rotate(){
        guard enabled,let recognizer else{return}
        segment+=1
        let token=segment
        let old=recognition
        let input=DictationStream(hints:hints)
        finishing=nil;turn.boundary();transcript="";segmentStarted=timeNow()
        audio.replace(input)
        old?.cancel()
        recognition=recognizer.recognitionTask(with:input.request){[weak self] result,error in
            let phrase=result?.bestTranscription.formattedString ?? ""
            let final=result?.isFinal==true
            let failure=error as NSError?
            Task { @MainActor in
                guard let self,self.enabled,self.segment==token else{return}
                if !phrase.clean.isEmpty {
                    self.failures=0
                    self.hear(final ? VoiceRecognition.finalized(phrase):phrase)
                    if final && self.segment==token {
                        self.finalizedRevision=self.turn.revision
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
    private func dropPending(_ message:String){
        preparation.reset()
        decision?.cancel()
        turn.discard(transcript)
        caption="Listening…"
        session?.log(Entry(title:message,detail:"Voice"))
    }
    private func hear(_ phrase:String){
        guard enabled,let s=session else{return}
        transcript=phrase.clean
        let apps=s.selected==0 ? s.applicationChoices:[]
        switch turn.hear(transcript,now:timeNow(),apps:apps){
        case .unchanged:
            if !turn.continuation.isEmpty {caption=turn.pending+turn.continuation}
            return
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
        case .changed:break
        }
        finalizedRevision=nil
        decision?.cancel()
        let input=turn.pending
        guard !input.isEmpty else{preparation.reset();caption="Listening…";return}
        guard input.count<=1000 else{dropPending("Voice command too long.");return}
        caption=input+turn.continuation
        // Stop an in-flight visual decision as soon as new words arrive, before
        // waiting for any network response. A pure app launch can finish.
        if s.running && !s.launchOnly {s.cancel(reason:"New speech. Rechecking the task.")}
        let rev=turn.revision,id=generation
        let launch=EntryIntent.parse(input)?.kind == .open && AppTarget.match(input,in:apps)?.openOnly==true
        if launch {preparation.reset()}
        else if recognizer != nil {
            #if GLIDE_LIVE_TEST
            if allowPreparation {preparation.update(input,session:s,gate:provider,key:secret)}
            #else
            preparation.update(input,session:s,gate:provider,key:secret)
            #endif
        }
        if VoiceRecognition.incompleteAddress(input) {return}
        decision=Task { [weak self] in
            do {
                try await Task.sleep(for:.milliseconds(launch ? 150:130))
                guard let self,self.current(id,rev) else{return}
                // Avoid repeatedly cancelling network requests on every partial.
                while !launch && self.recognizer != nil && self.finalizedRevision != rev {
                    try await Task.sleep(for:.milliseconds(60))
                    guard self.current(id,rev) else{return}
                }
                let began=timeNow()
                let ready=try await self.judge(input,previous:self.turn.previous)
                guard self.current(id,rev) else{return}
                let elapsed=Int((timeNow()-began)*1000)
                s.log(Entry(title:ready ? "Voice ready":"Waiting for more speech",detail:"\(self.provider.rawValue) · \(elapsed) ms"))
                guard ready else{return}
                // Only an explicit local launch can run during speech. Keep
                // every other action pending until both audio and text settle.
                while self.current(id,rev) {
                    let now=timeNow()
                    guard now-self.turn.changed<5 else{self.dropPending("Voice decision expired.");return}
                    if !s.running && (launch || (now-self.audio.lastVoice>=0.72 && now-self.turn.changed>=0.56)) {
                        self.submit(input,launch:launch,now:now);return
                    }
                    try await Task.sleep(for:.milliseconds(50))
                }
            }catch{
                guard let self,self.current(id,rev) else{return}
                self.fail(error.localizedDescription)
            }
        }
    }
    private func current(_ id:Int,_ rev:Int)->Bool {
        enabled && id==generation && rev==turn.revision && !Task.isCancelled
    }
    private func judge(_ input:String,previous:String)async throws->Bool {
        #if GLIDE_LIVE_TEST
        if let testGate {return try await testGate(input)}
        #endif
        return try await provider.ready(input,previous:String(previous.suffix(320)),key:secret)
    }
    private func submit(_ input:String,launch:Bool,now:Double) {
        guard let s=session,s.simpleHome,!s.running,s.homeDraft.isEmpty else{stop();return}
        if input.folded==turn.previous.folded,now-turn.submitted<2 {
            dropPending("Duplicate voice result ignored.");return
        }
        let prepared=preparation.result
        preparation.reset()
        let more = !turn.continuation.isEmpty
        turn.commit(transcript,now:now)
        defer{if more && enabled {
            let finalized=finalizedRevision != nil
            hear(transcript)
            if finalized {finalizedRevision=turn.revision}
        }}
        caption="Listening…"
        #if GLIDE_LIVE_TEST
        if let receipt {receipt(input);return}
        #endif
        s.dispatchCommand(input,launchOnly:launch,prepared:prepared)
    }
    private func fail(_ message:String){
        let s=session
        stop()
        s?.recordIssue(message,source:"Voice")
    }
    func stop(){
        guard enabled else{return}
        enabled=false;generation+=1;segment+=1
        preparation.reset()
        finishing=nil;finalizedRevision=nil
        decision?.cancel();decision=nil;renewal?.cancel();renewal=nil
        if let escape {NSEvent.removeMonitor(escape);self.escape=nil}
        engine?.inputNode.removeTap(onBus:0);engine?.stop();engine=nil
        audio.replace(nil);audio=LiveAudio()
        recognition?.cancel();recognition=nil;recognizer=nil
        if let s=session,s.running {s.cancel(reason:"Live Voice stopped.")}
        if let s=session {s.log(Entry(title:"Live Voice stopped",detail:provider.rawValue))}
        session=nil;secret="";hints=[];caption="";turn=VoiceTurn();transcript="";failures=0
    }
    #if GLIDE_LIVE_TEST
    var allowPreparation=false
    var receipt:((String)->Void)?
    var testGate:((String) async throws->Bool)?
    func replay(_ s:Session,key:String,withAudio:Bool=false)throws {
        provider = .jev;secret=key;session=s;enabled=true;generation+=1
        if withAudio {try connect(language:"zh-CN",hints:s.apps.compactMap(\.localizedName))}
    }
    func inject(_ phrase:String){hear(phrase)}
    func inject(_ buffer:AVAudioPCMBuffer){audio.append(buffer)}
    #endif
}
