import AVFoundation
import Foundation

/// Optional offline backend. Models live in Application Support and are installed
/// explicitly. Only a signed-bundle resource is used as the entry point. The
/// worker has no microphone, network configuration or application credentials.
@MainActor final class ExperimentalASR {
    nonisolated static let preferenceKey="voiceUseSenseVoice"
    nonisolated static var enabled:Bool {UserDefaults.standard.bool(forKey:preferenceKey)}
    private nonisolated static var root:URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/FlashDive/SenseVoice-v1",isDirectory:true)
    }
    private nonisolated static var python:URL {root.appendingPathComponent("venv/bin/python3")}
    private nonisolated static var worker:URL? {
        Bundle.main.url(forResource:"sensevoice",withExtension:"py")
    }
    nonisolated static var available:Bool {
        let fm=FileManager.default
        return worker != nil && fm.isExecutableFile(atPath:python.path) &&
            ["tokens.txt","model.int8.onnx","silero_vad.onnx"].allSatisfy {
                fm.isReadableFile(atPath:root.appendingPathComponent($0).path)
            }
    }

    fileprivate enum Failure:Error {case unavailable}
    private let process=Process()
    private let output=Pipe()
    private nonisolated let pump=AudioPump()
    private var startup:CheckedContinuation<Void,Error>?
    private var stopped=false
    private let onResult:@MainActor (String,Bool)->Void
    private let onFailure:@MainActor ()->Void

    private init(onResult:@escaping @MainActor (String,Bool)->Void,onFailure:@escaping @MainActor ()->Void) {
        self.onResult=onResult
        self.onFailure=onFailure
    }
    static func open(language:String,onResult:@escaping @MainActor (String,Bool)->Void,
                     onFailure:@escaping @MainActor ()->Void) async throws -> ExperimentalASR {
        guard available,let worker else{throw Failure.unavailable}
        let instance=ExperimentalASR(onResult:onResult,onFailure:onFailure)
        let p=instance.process
        p.executableURL=python
        p.arguments=["-I","-B","-u",worker.path,root.path,language.hasPrefix("zh") ? "zh":"en"]
        p.currentDirectoryURL=root
        p.environment=["PATH":"/usr/bin:/bin","HOME":NSHomeDirectory(),"TMPDIR":NSTemporaryDirectory(),
                       "LC_CTYPE":"UTF-8","OPENBLAS_NUM_THREADS":"1"]
        p.standardInput=instance.pump.pipe
        p.standardOutput=instance.output
        p.standardError=FileHandle.nullDevice
        try Task.checkCancellation()
        try p.run()
        do {
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    instance.startup=continuation
                    instance.readEvents()
                    DispatchQueue.main.asyncAfter(deadline:.now()+10) { [weak instance] in
                        if instance?.startup != nil {instance?.stop()}
                    }
                }
            } onCancel:{
                Task { @MainActor in instance.stop() }
            }
            try Task.checkCancellation()
            return instance
        } catch {
            instance.stop()
            throw error
        }
    }

    /// Called from AVAudioEngine's tap. Never wait on inference or a pipe here.
    nonisolated func append(_ buffer:AVAudioPCMBuffer) {
        pump.append(buffer) { [weak self] in
            DispatchQueue.main.async {self?.failed()}
        }
    }
    func stop() {
        guard !stopped else{return}
        stopped=true
        pump.close()
        if process.isRunning {process.terminate()}
        startup?.resume(throwing:Failure.unavailable)
        startup=nil
    }
    private func failed() {
        guard !stopped else{return}
        let running=startup==nil
        stop()
        if running {onFailure()}
    }
    private struct Event:Decodable {
        let ready:Bool?
        let text:String?
        let final:Bool?
    }
    private func readEvents() {
        let source=output.fileHandleForReading
        DispatchQueue.global(qos:.userInitiated).async { [weak self] in
            defer {
                try? source.close()
                DispatchQueue.main.async { [weak self] in self?.failed() }
            }
            var data=Data()
            // FileHandle.read(upToCount:) can wait for all 4096 bytes on a
            // pipe. A short POSIX read also delivers the tiny ready handshake.
            var chunk=[UInt8](repeating:0,count:4096)
            while true {
                let count=Darwin.read(source.fileDescriptor,&chunk,4096)
                if count<0,errno==EINTR {continue}
                guard count>0 else{return}
                data.append(contentsOf:chunk.prefix(count))
                guard data.count<32768 else{return}
                while let line=data.firstIndex(of:10) {
                    guard let event=try? JSONDecoder().decode(Event.self,from:data[..<line]) else{return}
                    data.removeSubrange(...line)
                    DispatchQueue.main.async { [weak self] in
                        guard let self,!self.stopped else{return}
                        if let pending=self.startup,event.ready==true {
                            self.startup=nil
                            pending.resume()
                        }else if self.startup==nil,let text=event.text,let final=event.final {
                            self.onResult(text,final)
                        }else{self.failed()}
                    }
                }
            }
        }
    }
}

/// AVAudioConverter preserves resampling state across input buffers. Both
/// conversion and delivery run on a single background queue.
final class AudioPump: @unchecked Sendable {
    let pipe=Pipe()
    private let queue=DispatchQueue(label:"FlashDive.ASR.audio",qos:.userInitiated)
    private let lock=NSLock()
    private var closed=false
    private var outstanding=0.0
    private var converter:AVAudioConverter?
    private let format:AVAudioFormat
    private let sendPCM16:((Data)throws->Void)?

    init(sendPCM16:((Data)throws->Void)?=nil) {
        self.sendPCM16=sendPCM16
        format=AVAudioFormat(commonFormat:sendPCM16==nil ? .pcmFormatFloat32:.pcmFormatInt16,
                             sampleRate:16000,channels:1,interleaved:false)!

        // An isolated worker failure must not terminate the desktop client.
        _=fcntl(pipe.fileHandleForWriting.fileDescriptor,F_SETNOSIGPIPE,1)
    }
    func append(_ buffer:AVAudioPCMBuffer,onError:@escaping ()->Void) {
        guard buffer.frameLength>0 else{return}
        let duration=Double(buffer.frameLength)/buffer.format.sampleRate
        lock.lock()
        guard !closed else{lock.unlock();return}
        guard outstanding+duration<1.5,let copy=buffer.copy() as? AVAudioPCMBuffer else{
            // Silently losing a chunk could turn a negation into an instruction.
            closed=true
            lock.unlock()
            onError()
            return
        }
        outstanding+=duration
        lock.unlock()
        queue.async { [self] in
            lock.lock()
            let cancelled=closed
            lock.unlock()
            guard !cancelled else{return}
            do {try write(copy,duration:duration)}
            catch {onError()}
            lock.lock()
            outstanding-=duration
            lock.unlock()
        }
    }
    func close() {
        lock.lock()
        closed=true
        lock.unlock()
        queue.async { [pipe] in try? pipe.fileHandleForWriting.close() }
    }
    private func write(_ input:AVAudioPCMBuffer,duration:Double)throws {
        if converter?.inputFormat != input.format {
            converter=AVAudioConverter(from:input.format,to:format)
        }
        guard let converter,
              let output=AVAudioPCMBuffer(pcmFormat:format,frameCapacity:AVAudioFrameCount(ceil(duration*16000))+64)
        else{throw ExperimentalASR.Failure.unavailable}
        var supplied=false
        var error:NSError?
        let result=converter.convert(to:output,error:&error) { _,status in
            if supplied {status.pointee = .noDataNow;return nil}
            supplied=true
            status.pointee = .haveData
            return input
        }
        guard result != .error else{throw ExperimentalASR.Failure.unavailable}
        guard output.frameLength>0 else{return}
        if let sendPCM16,let samples=output.int16ChannelData?[0] {
            // macOS arm64 and x86_64 both store signed Int16 little-endian.
            try sendPCM16(Data(bytes:samples,count:Int(output.frameLength)*2))
        }else if let samples=output.floatChannelData?[0] {
            let pcm=Data(bytes:samples,count:Int(output.frameLength)*MemoryLayout<Float>.size)
            try pipe.fileHandleForWriting.write(contentsOf:pcm)
        }else{throw ExperimentalASR.Failure.unavailable}
    }
}
