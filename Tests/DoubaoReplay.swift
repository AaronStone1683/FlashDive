import AVFoundation

@MainActor private final class SpeechFixture:SpeechSocket {
    var sent=[[String:Any]]()
    var closed=false
    var outbox=[Data]()
    var waiting:CheckedContinuation<Data,Error>?
    func send(_ text:String) async throws {
        let message=try JSONSerialization.jsonObject(with:Data(text.utf8)) as! [String:Any]
        sent.append(message)
        if message["type"] as? String=="session.close" {push("session.closed")}
    }
    func receive() async throws -> Data {
        if closed {throw CancellationError()}
        if !outbox.isEmpty {return outbox.removeFirst()}
        return try await withCheckedThrowingContinuation{waiting=$0}
    }
    func push(_ type:String,_ id:String="",_ text:String=""){
        let data=try! JSONSerialization.data(withJSONObject:["type":type,"item_id":id,
                    type.hasSuffix("partial") ? "partial_transcript":"transcript":text])
        if let current=waiting {waiting=nil;current.resume(returning:data)}
        else{outbox.append(data)}
    }
    func close(){closed=true;waiting?.resume(throwing:CancellationError());waiting=nil}
}

@MainActor func checkDoubao(_ s:Session) async throws {
    let old=try JSONDecoder().decode(ProviderKeys.self,from:Data(#"{"ark":"one","jev":"two","secondArk":"three"}"#.utf8))
    var saved=old
    saved.doubao="four"
    let read=try JSONDecoder().decode(ProviderKeys.self,from:JSONEncoder().encode(saved))
    guard old.valid,old.doubao==nil,saved.valid,read==saved,VoiceRecognition.vocabulary("  Atlas，ATLAS, 测试 ")==["Atlas","测试"] else{throw Problem("Credential or vocabulary regression")}
    let timeout=SpeechFixture()
    do {
        try await DoubaoASR(socket:timeout).connect(keywords:[],timeout:.milliseconds(35))
        throw Problem("Speech handshake timeout missing")
    }catch DoubaoASR.Failure.timeout{}
    guard timeout.closed else{throw Problem("Timed out socket still live")}
    let denied=SpeechFixture()
    denied.push("session.failed")
    do {
        try await DoubaoASR(socket:denied).connect(keywords:[])
        throw Problem("Accepted rejected speech credentials")
    }catch DoubaoASR.Failure.rejected{}
    let fixture=SpeechFixture()
    fixture.push("session.created")
    let asr=DoubaoASR(socket:fixture)
    try await asr.connect(keywords:["Atlas"])
    let cfg=fixture.sent.first?["session"] as? [String:Any]
    let input=(cfg?["audio"] as? [String:Any])?["input"] as? [String:Any]
    let model=input?["transcription"] as? [String:Any]
    guard fixture.sent.count==1,model?["keywords"] as? [String]==["Atlas"],
          model?["model"] as? String=="seed-asr-realtime-2.0" else{throw Problem("Invalid cloud session")}
    let v=s.liveSpeech,prior=v.receipt
    try v.replay(s,key:"fixture")
    var delivered=[String](),finals=[String](),failures=0
    v.receipt={delivered.append($0)}
    v.testGate={_,_ in true};v.simulateStreaming=true
    defer {v.stop();v.receipt=prior;v.testGate=nil;v.simulateStreaming=false;asr.stop()}
    asr.listen(onResult:{text,final in
        if final {finals.append(text)}
        v.injectStream(text,final)
    },onFailure:{failures+=1})
    let format=AVAudioFormat(standardFormatWithSampleRate:48000,channels:2)!
    let silence=AVAudioPCMBuffer(pcmFormat:format,frameCapacity:4800)!
    silence.frameLength=4800
    for c in 0..<2 {silence.floatChannelData![c].initialize(repeating:0,count:4800)}
    asr.append(silence)
    let partial="conversation.item.input_audio_transcription.partial"
    let final="conversation.item.input_audio_transcription.completed"
    fixture.push("input_audio_buffer.speech_started","a")
    fixture.push(partial,"a","Flash.")
    try await Task.sleep(for:.milliseconds(540))
    guard delivered.isEmpty,fixture.sent.count==2,let packet=fixture.sent.last?["audio"] as? String,
          Data(base64Encoded:packet)?.count==1920 else{throw Problem("Premature dispatch or invalid audio")}
    fixture.push(partial,"a","然后搜索明天")
    fixture.push("conversation.item.done","a")
    fixture.push("input_audio_buffer.speech_started","b")
    fixture.push(partial,"b","查看")
    fixture.push(final,"b","查看结果")
    try await Task.sleep(for:.milliseconds(60))
    guard finals.isEmpty else{throw Problem("Out-of-order ASR final")}
    fixture.push(final,"a","然后搜索明天上海的天气")
    fixture.push(final,"a","duplicate")
    fixture.push(partial,"b","late")
    try await Task.sleep(for:.milliseconds(350))
    guard finals==["然后搜索明天上海的天气","查看结果"],delivered.count==2,
          delivered.first?.contains("明天上海的天气")==true,delivered.last=="查看结果" else{throw Problem("Unexpected cloud dispatch \(delivered)")}
    fixture.push(final,"c","")
    try await Task.sleep(for:.milliseconds(60))
    asr.stop()
    fixture.push(final,"d","late")
    try await Task.sleep(for:.milliseconds(100))
    guard failures==0,fixture.closed,finals.last=="",finals.count==3,delivered.count==2,
          fixture.sent.last?["type"] as? String=="session.close" else{throw Problem("Late result after stop")}
    let broken=SpeechFixture()
    broken.push("session.created")
    let other=DoubaoASR(socket:broken)
    try await other.connect(keywords:[])
    other.listen(onResult:{_,_ in failures+=100},onFailure:{failures+=1})
    broken.push("error");broken.push(final,"e","late")
    try await Task.sleep(for:.milliseconds(100))
    guard failures==1,broken.closed else{throw Problem("Socket failure not contained")}
    print("DOUBAO PASS · session / PCM / revisions / ordered turns / handoff / timeout / disconnect / stop")
}
