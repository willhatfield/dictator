// Three separate, headless processes. Only the production rule store passes
// from one to the next. Edits and verified destinations are controlled inputs.
// The two LibriSpeech recordings are independent utterances by one speaker.
import Foundation
import AVFoundation
import DictatorCore

@main @MainActor struct Restart {
    static func main() async {
        do { try await run() }
        catch { print("Restart test failed. \(error)"); exit(1) }
    }

    static func run() async throws {
        guard CommandLine.arguments.count == 4 else { throw AppError("Expected phase, test folder, and bundle.") }
        let phase = CommandLine.arguments[1]
        let directory = URL(fileURLWithPath: CommandLine.arguments[2])
        let contents = URL(fileURLWithPath: CommandLine.arguments[3]).appendingPathComponent("Contents")
        let bundle = "example.research"
        var settings = Preferences()
        settings.improvement.intensity = .responsive
        let field = LearningContext(bundle: bundle)
        let model = SpellingEngine(binary: contents.appendingPathComponent("MacOS/DictatorSpelling"),
                                   assets: contents.appendingPathComponent("Resources/Spelling"))
        let speech = SpeechEngine(executable: contents.appendingPathComponent("MacOS/DictatorASR"))
        defer { speech.shutdown(); model.suspend(permanently: true) }
        let center = ImprovementCenter(scorer: model)
        center.load(directory: directory, preferences: settings)
        guard center.operational, center.error.isEmpty, model.available else { throw AppError("Test store or spelling worker unavailable.") }
        _ = try await speech.prepare(.int8, .ane)
        Cleanup.prewarm()
        let policy = settings.options(bundle: bundle)
        func require(_ success: Bool, _ reason: String) throws {
            if !success { throw AppError(reason) }
        }
        func waitUntil(_ ready: () -> Bool) async throws {
            let deadline = ContinuousClock.now + .seconds(12)
            while !ready() {
                try require(ContinuousClock.now < deadline, "A local worker did not finish.")
                try await Task.sleep(for: .milliseconds(20))
            }
        }
        func transcribe(_ name: String) async throws -> Recognition {
            let base = ".build/checkouts/FluidAudio/Tests/FluidAudioTests/ASR/Parakeet/SlidingWindow/Fixtures/Vocabulary/"
            let file = try AVAudioFile(forReading: URL(fileURLWithPath: base + name + ".wav"))
            guard file.processingFormat.sampleRate == 16_000, file.processingFormat.channelCount == 1,
                  (1...250_000).contains(file.length),
                  let samples = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))
            else { throw AppError("Bad public test fixture.") }
            try file.read(into: samples)
            guard let pcm = samples.floatChannelData?[0] else { throw AppError("Missing PCM.") }
            let recording = Recording(engine: speech)
            for i in stride(from: 0, to: Int(samples.frameLength), by: 640) {
                let block = UnsafeBufferPointer(start: pcm + i, count: min(640, Int(samples.frameLength) - i))
                recording.push(Array(block), level: { _ in }, limit: {})
            }
            return try await speech.recognize(await recording.finish(), id: recording.id, settings: settings, email: false,
                options: policy, personalization: center.selection(for: bundle), bundle: bundle, scorer: center.scorer(for: bundle))
        }
        func dictation(_ raw: String) async throws -> Recognition {
            try await Recognition.process(raw, settings: settings, policy: policy,
                personalization: center.selection(for: bundle), bundle: bundle, scorer: center.scorer(for: bundle))
        }
        func value(_ result: Recognition) throws -> String {
            guard case .text(let text) = result.action else { throw AppError("Expected text.") }
            return text
        }
        func verified(_ result: Recognition, corrected: String? = nil) async throws {
            let id = UUID()
            let text = try value(result)
            center.setActive(true)
            center.delivered(.init(id: id, raw: result.raw, final: text, options: result.options, bundle: bundle,
                                   cues: result.cues, applied: result.applied, considered: result.considered,
                                   supplementalBytes: result.supplementalBytes),
                             bundle: bundle, scored: result.scored, score: result.score)
            if let corrected {
                center.beganObservation(bundle: bundle, generation: center.generation)
                center.edit(id, before: text, after: corrected, context: field, applied: result.applied,
                            bundle: bundle, generation: center.generation)
            }
            center.setActive(false)
            try await waitUntil { center.pending == 0 }
        }
        print("Restart phase \(phase), prior rules \(center.ledger.rules.count).")
        switch phase {
        case "teach":
            try require(center.ledger.rules.isEmpty, "Expected a new, isolated store.")
            let first = try await transcribe("quilter")
            let output = try value(first)
            try require(output.contains("Quilter") && !output.contains("Quillter"), "Unexpected raw name. " + output)
            print("LibriSpeech 0000. \(output)")
            // Deliberately harmful spelling. The reference really is Quilter.
            try await verified(first, corrected: output.replacingOccurrences(of: "Quilter", with: "Quillter"))
            try await verified(dictation("Please call Quilter."), corrected: "Please call Quillter.")
            for raw in ["Load the D Z R library.", "The D Z R server is online."] {
                let example = try await dictation(raw)
                try require(try value(example) == raw, "No spaced observation.")
                try await verified(example)
            }
            try require(center.ledger.rules.count == 2 && center.activeCount == 2, "Learning did not activate both rules.")
            try require(center.ledger.totals.reviewed == 4 && center.ledger.totals.confirmed == 2, "Unexpected accounting.")
        case "challenge":
            try require(center.activeCount == 2, "Fresh owner did not reload the learned pair.")
            let test = try await transcribe("quilter-possessive")
            let output = try value(test)
            let plain = try await Recognition.process(test.raw, settings: settings, policy: policy, canPersonalize: false)
            let baseline = try value(plain)
            print("LibriSpeech 0001 without rule. \(baseline)")
            print("LibriSpeech 0001 with deliberate error. \(output)")
            try require(baseline.contains("Quilter") && output == baseline.replacingOccurrences(of: "Quilter", with: "Quillter")
                        && test.applied.count == 1, "The adverse rule did not generalize to an independent recording.")
            try await waitUntil { model.isReady }
            let newSentence = try await dictation("Build the D ZR engine.")
            try require(try value(newSentence) == "Build the DZR engine." && newSentence.score?.prefersReplacement == true,
                        "The independent acronym did not reach the model.")
            print("Unrelated autonomous guidance. \(try value(newSentence)) Vote \(newSentence.score!.margin).")
            try await verified(newSentence)
            let control = try await dictation("Initials D ZR appear on the envelope.")
            try require(control.scored == nil && control.applied.isEmpty, "Unexpected use in an unrelated context.")
            let previous = center.ledger.rules.first { $0.definition.original == "Quilter" }?.confidence ?? 0
            try await verified(test, corrected: baseline)
            guard let inactive = center.ledger.rules.first(where: { $0.definition.original == "Quilter" }) else {
                throw AppError("Missing adverse rule.")
            }
            try require(inactive.status == .reverted && inactive.confidence < previous, "No automatic rollback.")
            print("Controlled reversal lowered confidence \(previous) → \(inactive.confidence).")
        case "verify":
            try require(center.ledger.rules.count == 2 && center.activeCount == 1 && center.ledger.totals.reverted == 1,
                        "Rollback or unaffected rule did not survive a second restart.")
            for name in ["quilter", "quilter-possessive"] {
                let result = try await transcribe(name)
                let restored = try value(result)
                let baseline = try await Recognition.process(result.raw, settings: settings, policy: policy, canPersonalize: false)
                try require(restored.contains("Quilter") && restored == (try value(baseline)) && result.applied.isEmpty,
                            "Reference not restored for \(name).")
                print("Restored \(name). \(restored)")
            }
            let independent = try await dictation("Add D Z R to this package.")
            try require(try value(independent) == "Add DZR to this package." && independent.applied.count == 1,
                        "Unrelated improvement was lost.")
            try require(center.ledger.totals.modelChecks == 1 && center.ledger.totals.uses == 2, "Incorrect retained metrics.")
            print("Unrelated improvement retained. \(try value(independent))")
        default: throw AppError("Unexpected phase.")
        }
        center.flush()
        try require(center.error.isEmpty, "Failed to save the temporary ledger.")
        let bytes = try Data(contentsOf: LearningFile(directory: directory).url)
        let data = String(decoding: bytes, as: UTF8.self)
        for phrase in ["apostle", "Nor is", "colleagues", "Build the", "Please call", "Initials", "server is online"] {
            try require(!data.contains(phrase), "A source sentence leaked into the ledger.")
        }
        print("Saved \(bytes.count) bytes. Reviews \(center.ledger.totals.reviewed). Reversions \(center.ledger.totals.reverted).")
    }
}
