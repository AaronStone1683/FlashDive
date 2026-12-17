import AppKit
import AVFoundation
import Speech

// The recognizer revises the whole utterance. Always apply it to the original
// selection, never to the previous partial result.
struct DictatedDraft {
    let original:String
    let range:Range<String.Index>
    private(set) var words=""
    init(_ text:String,selection:NSRange?) {
        original=text
        range=selection.flatMap{Range($0,in:text)} ?? (text.endIndex..<text.endIndex)
    }
    mutating func revise(_ phrase:String) {
        if !phrase.clean.isEmpty {words=phrase.clean}
    }
    var value:String {words.isEmpty ? original:original.replacingCharacters(in:range,with:words)}
    var caret:Int {String(original[..<range.lowerBound]).utf16.count+words.utf16.count}
}

// Audio enters on a realtime queue. Seal the stream before accepting an end
// result so that a trailing tap callback cannot append after endAudio().
final class DictationStream {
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

@MainActor final class GlideDictation:ObservableObject {
    enum Phase {case idle,preparing,listening,finishing}
    @Published private(set) var phase:Phase = .idle
    var busy:Bool {phase != .idle}
    var prompt:String {
        switch phase {
        case .preparing:return "Preparing microphone…"
        case .listening:return "Listening…"
        case .finishing:return "Finishing…"
        case .idle:return ""
        }
    }
    private weak var session:Session?
    private var engine:AVAudioEngine?
    private var stream:DictationStream?
    private var recognizer:SFSpeechRecognizer?
    private var recognition:SFSpeechRecognitionTask?
    private var timer:Task<Void,Never>?
    private var draft=DictatedDraft("",selection:nil)
    private var generation=0

    func start(_ s:Session,language:String){
        guard !busy,!s.running,let editor=(s.window as? DiveWindow)?.editor else{return}
        guard !editor.hasMarkedText() else{NSSound.beep();return}
        s.window?.makeFirstResponder(editor)
        let token=begin(s,selection:editor.selectedRange())
        Task {
            let mic=await AVCaptureDevice.requestAccess(for:.audio)
            guard token==generation else{return}
            guard mic else{complete("Enable Glide in System Settings → Privacy & Security → Microphone.");return}
            let permission=await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization {continuation.resume(returning:$0)}
            }
            guard token==generation else{return}
            guard permission == .authorized else {
                complete("Enable Glide in System Settings → Privacy & Security → Speech Recognition.")
                return
            }
            guard NSApp.isActive else{cancel();return}
            do {try listen(language:language,token:token)}
            catch {complete(error.localizedDescription)}
        }
    }
    // This object only edits a draft. Recognition callbacks cannot run tasks.
    @discardableResult func begin(_ s:Session,selection:NSRange?)->Int {
        generation+=1
        session=s
        draft=DictatedDraft(s.homeDraft,selection:selection)
        phase = .preparing
        s.status(Session.prompt)
        return generation
    }
    func connect(language:String,token:Int,hints:[String])throws->DictationStream {
        guard let service=SFSpeechRecognizer(locale:Locale(identifier:language)),
              service.supportsOnDeviceRecognition,service.isAvailable else {
            throw Problem("On-device speech is unavailable. Check the Dictation language in System Settings → Keyboard.")
        }
        let input=DictationStream(hints:hints)
        stream=input
        recognizer=service
        recognition=service.recognitionTask(with:input.request){[weak self] result,error in
            let phrase=result?.bestTranscription.formattedString ?? ""
            let final=result?.isFinal==true
            let failed=error != nil
            DispatchQueue.main.async {
                self?.receive(phrase,final:final,failed:failed,token:token)
            }
        }
        phase = .listening
        schedule(55,token:token)
        return input
    }
    private func listen(language:String,token:Int)throws {
        let device=AVAudioEngine()
        let node=device.inputNode
        let format=node.outputFormat(forBus:0)
        guard format.sampleRate>0,format.channelCount>0 else {
            throw Problem("No microphone input. Choose a device in System Settings → Sound → Input.")
        }
        let hints=NSWorkspace.shared.runningApplications.filter{$0.activationPolicy == .regular}.compactMap(\.localizedName)
        let input=try connect(language:language,token:token,hints:VoiceRecognition.hints(language:language,apps:hints))
        node.installTap(onBus:0,bufferSize:1024,format:nil){buffer,_ in input.append(buffer)}
        engine=device
        device.prepare()
        try device.start()
    }
    private func schedule(_ seconds:Int,token:Int){
        timer?.cancel()
        timer=Task { [weak self] in
            do {try await Task.sleep(for:.seconds(seconds))}catch{return}
            guard let self,self.generation==token else{return}
            if self.phase == .listening {self.finish()}else{self.complete()}
        }
    }
    private func stopInput(){
        if let engine {
            engine.inputNode.removeTap(onBus:0)
            engine.stop()
            self.engine=nil
        }
        stream?.end()
    }
    func finish(){
        if phase == .preparing {cancel();return}
        guard phase == .listening else{return}
        phase = .finishing
        stopInput()
        schedule(3,token:generation)
    }
    func receive(_ text:String,final:Bool,failed:Bool,token:Int){
        guard busy,generation==token else{return}
        draft.revise(text)
        session?.homeDraft=draft.value
        if final || failed {
            complete(failed && draft.words.isEmpty ? "Couldn’t transcribe audio. Check the microphone and Dictation language.":nil)
        }
    }
    func cancel(){
        guard busy else{return}
        session?.homeDraft=draft.original
        complete(cancelled:true)
    }
    private func complete(_ error:String?=nil,cancelled:Bool=false){
        generation+=1
        timer?.cancel();timer=nil
        stopInput()
        recognition?.cancel();recognition=nil
        recognizer=nil;stream=nil
        phase = .idle
        let id=generation
        let caret=cancelled || draft.words.isEmpty ? nil:draft.caret
        if let s=session {
            if let error {s.recordIssue(error,source:"Dictation")}
            else if !cancelled && draft.words.isEmpty {s.recordIssue("No speech detected. Check your microphone or dictation language.",source:"Dictation")}
            DispatchQueue.main.async { [weak self,weak s] in
                guard self?.generation==id,let w=s?.window as? DiveWindow,let editor=w.editor else{return}
                w.makeFirstResponder(editor)
                if let caret,caret<=editor.string.utf16.count {editor.setSelectedRange(NSRange(location:caret,length:0))}
            }
        }
        session=nil
        draft=DictatedDraft("",selection:nil)
    }
}
