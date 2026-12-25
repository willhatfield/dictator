// Isolate incremental foreground cost on the same public FLEURS audio.
// No editor, accessibility, devices, menus, pasteboard or persisted settings.
import Foundation
import AVFoundation
import DictatorCore

@main @MainActor struct ScoringCost {
    struct Arm {
        let label: String
        let index: PersonalizationIndex?
        var asr = [Double]()
        var cleanup = [Double]()
        var ready = [Double]()
        var votes = 0
        var changed = 0
    }
    static func metric(_ samples: [Double]) -> String {
        let sorted = samples.sorted()
        return [0.5, 0.95].map { String(format: "%.3f", sorted[Int(ceil($0 * Double(sorted.count))) - 1]) }.joined(separator: "/")
    }

    static func main() async {
        do { try await run() }
        catch { print("Scoring measurement failed. \(error)"); exit(1) }
    }

    static func run() async throws {
        guard CommandLine.arguments.count == 3, let trials = Int(CommandLine.arguments[2]), (5...80).contains(trials)
        else { throw AppError("Expected an app and a number of trials between 5 and 80.") }
        let contents = URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("Contents")
        let folder = ".build/checkouts/FluidAudio/Tests/FluidAudioTests/ASR/Parakeet/SlidingWindow/Fixtures/Vocabulary/"
        let file = try AVAudioFile(forReading: URL(fileURLWithPath: folder + "solanki.wav"))
        guard file.processingFormat.channelCount == 1, file.processingFormat.sampleRate == 16_000,
              (1...240_000).contains(file.length),
              let data = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))
        else { throw AppError("Expected pinned test speech.") }
        try file.read(into: data)
        let pcm = Array(UnsafeBufferPointer(start: data.floatChannelData![0], count: Int(data.frameLength)))
        let speaker = SpeechEngine(executable: contents.appendingPathComponent("MacOS/DictatorASR"))
        let model = SpellingEngine(binary: contents.appendingPathComponent("MacOS/DictatorSpelling"),
                                   assets: contents.appendingPathComponent("Resources/Spelling"))
        guard model.available else { throw AppError("The signed model is missing.") }
        defer { speaker.shutdown(); model.suspend(permanently: true) }
        _ = try await speaker.prepare(.int8, .ane)
        Cleanup.prewarm()
        let before = "Shandra Shankar Salawski", after = "Chandra Shekhar Solanki"
        let bundle = "example.fleurs"
        let context = LearningContext(bundle: bundle)
        let preferences = Preferences()
        var ledger = LearningLedger()
        for i in 0..<255 {
            let digits = Array("abcdefghijklmnopqrstuvwxyz")
            let part = String([digits[i / 26], digits[i % 26]])
            _ = try ledger.add(.init(original: "River " + part, replacement: "River" + part.uppercased()))
        }
        for phrase in ["Talk to", "Check with"] {
            ledger.edited(UUID(), inserted: "\(phrase) \(before).", edited: "\(phrase) \(after).", context: context)
        }
        guard ledger.rules.last?.status == .conditional else { throw AppError("No conditional rule.") }
        let cold = PersonalizationIndex(rules: ledger.rules, model: false)
        let active = PersonalizationIndex(rules: ledger.rules, model: true)
        ledger.edited(UUID(), inserted: "Ask \(before).", edited: "Ask \(after).", context: context)
        guard ledger.rules.last?.status == .active else { throw AppError("The established rule is missing.") }
        let established = PersonalizationIndex(rules: ledger.rules, model: true)
        var arms = [Arm(label: "Base", index: nil), Arm(label: "No model", index: cold),
                    Arm(label: "Conditional", index: active), Arm(label: "Established", index: established)]
        model.prepare()
        let deadline = ContinuousClock.now + .seconds(15)
        while !model.isReady && .now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        guard model.isReady else { throw AppError("No model after 15 seconds.") }
        var reference: String?
        var highWater = 0.0
        for pass in 0...trials {
            for slot in arms.indices {
                let i = (pass + slot) % arms.count
                let recording = Recording(engine: speaker)
                for k in stride(from: 0, to: pcm.count, by: 640) {
                    recording.push(Array(pcm[k..<min(pcm.count, k+640)]), level: { _ in }, limit: {})
                }
                let release = uptime()
                let result = try await speaker.recognize(await recording.finish(), id: recording.id,
                    settings: preferences, email: false, options: preferences.options(bundle: bundle),
                    personalization: arms[i].index, bundle: bundle, scorer: arms[i].index?.hasConditional == true ? model : nil)
                guard case .text(let value) = result.action else { throw AppError("No text.") }
                let prepared = Insertion.prepareForEditor(value, left: nil, right: nil, sentenceSpacing: true)
                let time = (uptime() - release) * 1000
                if reference == nil { reference = result.raw }
                let changed = i == 3 || result.score?.prefersReplacement == true
                let expected = changed ? result.raw.replacingOccurrences(of: before, with: after) : result.raw
                guard result.raw == reference, result.raw.contains(before),
                      prepared == expected + " ", result.applied.count == (changed ? 1 : 0),
                      i == 2 || result.score == nil else { throw AppError("Unexpected speech or formatting. \(value)") }
                if pass == 0 { continue }
                arms[i].ready.append(time)
                arms[i].asr.append(result.inferenceMS)
                arms[i].cleanup.append(result.cleanupMS)
                if result.score != nil { arms[i].votes += 1 }
                if changed { arms[i].changed += 1 }
                let memory = Usage().megabytes + Usage(pid: speaker.pid).megabytes + Usage(pid: model.pid).megabytes
                highWater = max(highWater, memory)
            }
        }
        print("FLEURS \(Double(pcm.count)/16_000) seconds. Rotated on each pass, one untimed warmup per variant. Median/p95 in ms.")
        for arm in arms {
            print("\(arm.label) n=\(arm.ready.count) speech \(metric(arm.asr)) cleanup \(metric(arm.cleanup)) prepared \(metric(arm.ready)) votes \(arm.votes) corrected \(arm.changed)")
        }
        guard arms[2].votes > 0, arms[3].changed == trials else { throw AppError("No valid comparison.") }
        print(String(format: "Sampled peak %.2f MiB for the runner plus both resident workers. No UI or editor.", highWater))
    }
}
