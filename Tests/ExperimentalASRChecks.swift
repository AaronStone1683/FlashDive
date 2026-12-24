import AVFoundation
import Foundation

/// Exercises the same worker transport used by Live Voice without starting a
/// microphone, authorizing Speech or issuing any desktop or provider commands.
@main struct ASRChecks {
    private enum TestFailure:Error {case unavailable,transport,unexpectedSpeech,missingSpeech}
    @MainActor static func main() async {
        do {try await check()}
        catch {
            print("SENSEVOICE FAIL ·",error)
            exit(1)
        }
    }
    @MainActor static func check() async throws {
        let args=Array(CommandLine.arguments.dropFirst())
        if args==["missing"] {
            guard !ExperimentalASR.available else{throw TestFailure.transport}
            print("SENSEVOICE PASS · missing bundle worker disables the engine")
            return
        }
        guard ExperimentalASR.available else{throw TestFailure.unavailable}
        var partials=0,finals=[String]()
        var failed=false
        let backend=try await ExperimentalASR.open(language:args.first ?? "zh",onResult:{ text,final in
            if final {finals.append(text)}else{partials+=1}
        },onFailure:{failed=true})
        defer{backend.stop()}
        let format=AVAudioFormat(standardFormatWithSampleRate:48000,channels:2)!
        let silence=AVAudioPCMBuffer(pcmFormat:format,frameCapacity:4800)!
        silence.frameLength=4800
        for index in 0..<2 {
            silence.floatChannelData![index].initialize(repeating:0,count:4800)
        }
        for _ in 0..<9 {
            backend.append(silence)
            try await Task.sleep(for:.milliseconds(20))
        }
        guard partials==0,finals.isEmpty else{throw TestFailure.unexpectedSpeech}
        if args.first=="fault" {
            try await Task.sleep(for:.milliseconds(300))
            guard failed else{throw TestFailure.transport}
            print("SENSEVOICE PASS · worker interruption signalled")
            return
        }
        if args.count>1 {
            let input=try AVAudioFile(forReading:URL(fileURLWithPath:args[1]))
            let chunk=AVAudioFrameCount(input.processingFormat.sampleRate/16)
            let buffer=AVAudioPCMBuffer(pcmFormat:input.processingFormat,frameCapacity:chunk)!
            while input.framePosition<input.length {
                try input.read(into:buffer)
                backend.append(buffer)
                try await Task.sleep(for:.milliseconds(60))
            }
            for _ in 0..<10 {
                backend.append(silence)
                try await Task.sleep(for:.milliseconds(45))
            }
            for _ in 0..<30 where finals.isEmpty {
                try await Task.sleep(for:.milliseconds(50))
            }
            guard partials>0,finals.count==1,!finals[0].isEmpty else{throw TestFailure.missingSpeech}
            if args.count>2,!finals[0].localizedCaseInsensitiveContains(args[2]) {throw TestFailure.missingSpeech}
        }
        guard !failed else{throw TestFailure.transport}
        backend.stop()
        backend.append(silence)
        try await Task.sleep(for:.milliseconds(120))
        guard !failed else{throw TestFailure.transport}
        print("SENSEVOICE PASS · silence / stop / partials \(partials) / finals \(finals.count)")
    }
}
