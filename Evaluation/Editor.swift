// Replay public speech through the actual Recording, SpeechEngine, Recognition
// and Insertion.prepareForEditor paths. Use only a test-owned AppKit view.
// The optional hardware check measures callbacks, never transcribes the mic.
import AppKit
import AVFoundation
import DictatorCore

@main @MainActor struct EditorTrials {
    static func startup(_ microphone: Microphone) async throws -> Microphone.Startup {
        let events = AsyncThrowingStream<Microphone.Startup, Error>.makeStream(bufferingPolicy: .bufferingOldest(1))
        microphone.measureStartup(deviceID: nil) {
            events.continuation.yield($0)
            events.continuation.finish()
        } failure: { events.continuation.finish(throwing: AppError($0)) }
        let deadline = Task {
            do { try await Task.sleep(for: .seconds(7)) } catch { return }
            events.continuation.finish(throwing: AppError("Startup timeout"))
        }
        defer { deadline.cancel() }
        for try await value in events.stream { return value }
        throw CancellationError()
    }

    static func main() async {
        do { try await run() }
        catch { print("Editor trial failed: \(error)"); exit(1) }
    }

    static func run() async throws {
        guard CommandLine.arguments.count >= 5, let count = Int(CommandLine.arguments[3]), (1...100).contains(count)
        else { throw AppError("Expected worker, public fixture, trial count, label.") }
        let worker = URL(fileURLWithPath: CommandLine.arguments[1])
        let fixture = URL(fileURLWithPath: CommandLine.arguments[2])
        let tag = CommandLine.arguments[4]
        let input = try AVAudioFile(forReading: fixture)
        guard input.processingFormat.sampleRate == 16000, input.processingFormat.channelCount == 1,
              (1...160000).contains(input.length),
              let data = AVAudioPCMBuffer(pcmFormat: input.processingFormat, frameCapacity: AVAudioFrameCount(input.length)) else {
            throw AppError("Expected the 16 kHz public fixture.")
        }
        try input.read(into: data)
        let pcm = Array(UnsafeBufferPointer(start: data.floatChannelData![0], count: Int(data.frameLength)))
        let engine = SpeechEngine(executable: worker)
        defer { engine.shutdown() }
        let loadMS = try await engine.prepare(.int8, .ane)
        Cleanup.prewarm()
        _ = NSApplication.shared
        let view = NSTextView(frame: NSRect(x: 0, y: 0, width: 600, height: 340))
        view.isRichText = false
        view.isAutomaticSpellingCorrectionEnabled = false
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        let microphone: Microphone?
        if CommandLine.arguments.contains("--microphone") {
            if AVCaptureDevice.authorizationStatus(for: .audio) == .authorized {
                microphone = Microphone()
                microphone?.prepare(deviceID: nil)
            } else {
                microphone = nil
                print("Hardware check unavailable for the benchmark process. No permission requested.")
            }
        } else { microphone = nil }
        defer { microphone?.suspend() }
        let prefs = Preferences()
        #if !ORIGINAL
        var ledger = LearningLedger()
        if CommandLine.arguments.contains("--personalized") {
            for input in ["Try the Z Q F library.", "The Z Q F project is live."] {
                let sample = ReviewInput(raw: input, final: input, options: .init())
                if let observation = AutonomousReview.evaluate(sample, rules: ledger.rules) { ledger.reviewed(observation) }
            }
            for index in 0..<255 {
                let keys = Array("abcdefghijklmnopqrstuvwxyz")
                let suffix = String([keys[index / 26],keys[index % 26]])
                try ledger.add(RuleDefinition(original: "Zephyr " + suffix, replacement: "Zephyr" + suffix))
            }
        }
        let personalization = PersonalizationIndex(rules: ledger.rules)
        print("Personalization active \(personalization.activeCount)")
        #endif
        let initial = Usage(pid: engine.pid)
        print("Label \(tag), warm \(loadMS) ms, idle speech RSS \(initial.megabytes) MiB, detector \(engine.hasVoiceDetector)")
        var prior = ""
        for i in 0...count {
            let packet: Microphone.Startup?
            if let microphone, i > 0 { packet = try await startup(microphone) }
            else { packet = nil }
            let recording = Recording(engine: engine)
            recording.push(pcm, level: { _ in }, limit: {})
            let release = uptime()
            if let microphone, packet != nil {
                await withCheckedContinuation { end in microphone.stop { end.resume() } }
            }
            let take = await recording.finish()
            let finished = uptime()
            #if ORIGINAL
            let result = try await engine.recognize(take, id: recording.id, settings: prefs, email: false)
            #else
            let result = try await engine.recognize(take, id: recording.id, settings: prefs, email: false,
                personalization: personalization.isEmpty ? nil : personalization, bundle: "example.editor")
            #endif
            guard case let .text(text) = result.action, text.lowercased().hasPrefix("nor is "),
                  text.lowercased().contains("quilter"), text.hasSuffix("matter.") else {
                throw AppError("Reference speech or first word was missing")
            }
            let ready = uptime()
            let prepared = Insertion.prepareForEditor(text, left: prior.last, right: nil, sentenceSpacing: true)
            view.insertText(prepared, replacementRange: view.selectedRange())
            let expected = prior + prepared
            guard view.string == expected, view.selectedRange() == NSRange(location: expected.utf16.count, length: 0),
                  expected.hasSuffix(". "), !expected.contains("  ") else { throw AppError("Editor receipt or spacing failed") }
            let verified = uptime()
            prior = expected
            if CommandLine.arguments.contains("--trace") {
                let rest = (ready-finished)*1000 - result.inferenceMS - result.cleanupMS
                print("TRACE \(tag) \(i) finalization \((finished-release)*1000) routing+IPC \(rest)")
            }
            if let flag = CommandLine.arguments.firstIndex(of: "--gap-ms"),
               let gap = Int(CommandLine.arguments[flag+1]), gap > 0 {
                try await Task.sleep(for: .milliseconds(gap))
            }
            // Wait for editor initialization after the warmup receipt. No
            // delay is subtracted from any timed invocation.
            if i == 0 {
                if !CommandLine.arguments.contains("--back-to-back") { try await Task.sleep(for: .milliseconds(150)) }
                continue
            }
            let memory = Usage().megabytes + Usage(pid: engine.pid).megabytes
            let values: [Double] = [packet?.firstSampleMS ?? -1, packet?.firstBufferMS ?? -1, result.inferenceMS,
                          result.cleanupMS, (ready-release)*1000, (verified-ready)*1000, (verified-release)*1000, memory]
            print("RECEIPT \(tag) " + values.map { String(format: "%.4f",$0) }.joined(separator: " "))
            if packet != nil { try await Task.sleep(for: .milliseconds(350)) }
        }
    }
}
