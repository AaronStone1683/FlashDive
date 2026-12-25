import AVFoundation
import Foundation

// Only the speech credential is used here. A new socket owns one mic session.
@MainActor protocol SpeechSocket:AnyObject {
    func send(_ text:String) async throws
    func receive() async throws -> Data
    func close()
}

private final class SpeechRedirectPolicy:NSObject,URLSessionTaskDelegate {
    func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,
                    newRequest request:URLRequest,completionHandler:@escaping (URLRequest?)->Void) {
        completionHandler(nil)
    }
}

@MainActor final class VolcSpeechSocket:SpeechSocket {
    private let session:URLSession
    private let task:URLSessionWebSocketTask
    init(key:String) {
        var request=URLRequest(url:URL(string:"wss://openspeech.bytedance.com/api/v3/speech-to-text/realtime")!)
        request.setValue(key,forHTTPHeaderField:"X-Api-Key")
        let config=URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies=false
        config.urlCredentialStorage=nil
        config.urlCache=nil
        session=URLSession(configuration:config,delegate:SpeechRedirectPolicy(),delegateQueue:nil)
        task=session.webSocketTask(with:request)
        task.maximumMessageSize=512*1024
        task.resume()
    }
    func send(_ text:String) async throws {try await task.send(.string(text))}
    func receive() async throws -> Data {
        switch try await task.receive() {
        case .data(let data):return data
        case .string(let text):return Data(text.utf8)
        @unknown default:throw DoubaoASR.Failure.invalid
        }
    }
    func close(){task.cancel(with:.goingAway,reason:nil);session.invalidateAndCancel()}
}

// One utterance may start before the previous final arrives. Keep revisions
// separate and emit them in speech order, never appending a partial as a delta.
struct DoubaoTurns {
    struct Event:Decodable {
        let type:String
        let item_id:String?
        let partial_transcript:String?
        let transcript:String?
    }
    struct Result:Equatable {let text:String;let final:Bool}
    private var order=[String]()
    private var pending=[String:Result]()
    private var finished=[String]()
    mutating func accept(_ event:Event)throws->[Result] {
        let final=event.type=="conversation.item.input_audio_transcription.completed"
        let start=event.type=="input_audio_buffer.speech_started"
        guard final || start || event.type=="conversation.item.input_audio_transcription.partial" else{return []}
        guard let id=event.item_id,!id.isEmpty else{throw DoubaoASR.Failure.invalid}
        if finished.contains(id) || pending[id]?.final==true {return []}
        if !order.contains(id) {
            guard order.count<8 else{throw DoubaoASR.Failure.invalid}
            order.append(id)
        }
        if start {return []}
        guard let text=final ? event.transcript:event.partial_transcript else{throw DoubaoASR.Failure.invalid}
        pending[id]=Result(text:text,final:final)
        var results=[Result]()
        while let first=order.first,let result=pending.removeValue(forKey:first) {
            results.append(result)
            guard result.final else{break}
            finished.append(order.removeFirst())
            if finished.count>64 {finished.removeFirst()}
        }
        return results
    }
}

@MainActor final class DoubaoASR {
    nonisolated static let preferenceKey="voiceUseDoubao"
    enum Failure:Error {case invalid,overrun,rejected,timeout}
    private let socket:SpeechSocket
    private nonisolated let pump:AudioPump
    private let packets:AsyncStream<Data>
    private let continuation:AsyncStream<Data>.Continuation
    private var sender:Task<Void,Never>?
    private var reader:Task<Void,Never>?
    private var closed=false
    private var ready=false
    private var onFailure:(()->Void)?
    private var turns=DoubaoTurns()

    init(socket:SpeechSocket) {
        self.socket=socket
        let (stream,pipe)=AsyncStream<Data>.makeStream(bufferingPolicy:.bufferingOldest(25))
        packets=stream;continuation=pipe
        // This closure is confined to AudioPump's serial conversion queue.
        var bytes=Data()
        pump=AudioPump { data in
            bytes.append(data)
            while bytes.count>=1920 { // 60 ms at 16 kHz
                guard case .enqueued=pipe.yield(Data(bytes.prefix(1920))) else{throw Failure.overrun}
                bytes.removeFirst(1920)
            }
        }
    }
    private static func message(_ type:String,_ body:[String:Any]=[:])throws->String {
        var json=body
        json["type"]=type;json["event_id"]=UUID().uuidString
        return String(decoding:try JSONSerialization.data(withJSONObject:json),as:UTF8.self)
    }
    private static func decode(_ data:Data)throws->DoubaoTurns.Event {
        let event=try JSONDecoder().decode(DoubaoTurns.Event.self,from:data)
        if event.type=="error" || event.type.hasSuffix(".failed") {throw Failure.rejected}
        return event
    }
    func connect(keywords:[String],timeout:Duration = .seconds(6)) async throws {
        var transcription:[String:Any]=["model":"seed-asr-realtime-2.0","delay":"high"]
        if !keywords.isEmpty {transcription["keywords"]=keywords}
        let input:[String:Any]=["format":["type":"pcm","rate":16000],"transcription":transcription,
                               "turn_detection":["type":"server_vad","silence_duration_ms":650]]
        let session:[String:Any]=["type":"transcription","audio":["input":input]]
        let deadline=Task { [weak self] in
            try await Task.sleep(for:timeout)
            self?.stop()
        }
        defer{deadline.cancel()}
        do {
            try await withTaskCancellationHandler {
                try Task.checkCancellation()
                try await socket.send(Self.message("session.create",["session":session]))
                let event=try Self.decode(await socket.receive())
                try Task.checkCancellation()
                guard !closed,event.type=="session.created" else{throw Failure.invalid}
                ready=true
            } onCancel:{Task { @MainActor in self.stop() }}
        }catch{
            let expired=closed
            stop()
            throw expired ? Failure.timeout:error
        }
    }
    func listen(onResult:@escaping (String,Bool)->Void,onFailure:@escaping ()->Void) {
        guard ready,!closed,reader==nil else{return}
        self.onFailure=onFailure
        sender=Task { [weak self,packets,socket] in
            do {
                for await data in packets {
                    guard !Task.isCancelled,self?.closed==false else{return}
                    try await socket.send(Self.message("input_audio_buffer.append",["audio":data.base64EncodedString()]))
                }
            }catch{self?.failed()}
        }
        reader=Task { [weak self,socket] in
            do {
                while true {
                    let event=try Self.decode(await socket.receive())
                    if event.type=="session.closed" {break}
                    guard let self,!self.closed else{continue}
                    for result in try self.turns.accept(event) where !self.closed {onResult(result.text,result.final)}
                }
            }catch{}
            if self?.closed==false {self?.failed()}
        }
    }
    nonisolated func append(_ buffer:AVAudioPCMBuffer) {
        pump.append(buffer){[weak self] in Task { @MainActor in self?.failed() }}
    }
    private func failed(){
        guard !closed else{return}
        let callback=onFailure
        stop()
        callback?()
    }
    func stop(){
        guard !closed else{return}
        closed=true;onFailure=nil
        pump.close();continuation.finish();sender?.cancel()
        guard ready else{socket.close();return}
        // Stop publishing results immediately. Drain only the close handshake.
        let deadline=Task { [socket] in
            try await Task.sleep(for:.seconds(1))
            socket.close()
        }
        Task { [reader,socket] in
            defer{deadline.cancel();socket.close()}
            try? await socket.send(Self.message("session.close"))
            if let reader {await reader.value}
        }
    }
}
