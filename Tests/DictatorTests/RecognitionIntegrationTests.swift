import AVFoundation
import XCTest
@testable import Dictator
@testable import DictatorCore

/// Uses only the public, pinned package fixtures and an isolated worker.
/// No preferences, system input or history are opened during these checks.
final class RecognitionIntegrationTests: XCTestCase {
    private var root: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    private var fixtures: URL {
        root.appendingPathComponent(
                ".build/checkouts/FluidAudio/Tests/FluidAudioTests/ASR/Parakeet/SlidingWindow/Fixtures")
    }

    private func worker() throws -> SpeechEngine {
        let contents = ProcessInfo.processInfo.environment["DICTATOR_TEST_CONTENTS"]
        let executable = contents.map { URL(fileURLWithPath: $0).appendingPathComponent("MacOS/DictatorASR") } ??
            Bundle(for: Self.self).bundleURL.deletingLastPathComponent().appendingPathComponent("DictatorASR")
        if contents != nil { XCTAssertTrue(FileManager.default.isExecutableFile(atPath: executable.path)) }
        let files = FileManager.default
        guard files.isExecutableFile(atPath: executable.path),
              files.fileExists(atPath: supportFolder.appendingPathComponent("Parakeet/Decoder.mlmodelc/coremldata.bin").path)
        else { throw XCTSkip("Install the pinned offline weights and build DictatorASR before integration testing.") }
        return SpeechEngine(executable: executable)
    }

    private func audio(_ name: String) throws -> [Float] {
        try samples(fixtures.appendingPathComponent(name + ".wav"))
    }

    private func samples(_ url: URL) throws -> [Float] {
        let file = try AVAudioFile(forReading: url)
        XCTAssertEqual(file.processingFormat.sampleRate, 16_000)
        XCTAssertEqual(file.processingFormat.channelCount, 1)
        let buf = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: buf)
        return Array(UnsafeBufferPointer(start: buf.floatChannelData![0], count: Int(buf.frameLength)))
    }

    private func recognize(_ input: [Float], engine: SpeechEngine, settings: Preferences, bundle: String) async throws -> Recognition {
        let session = Recording(engine: engine)
        for i in stride(from: 0, to: input.count, by: 640) {
            session.push(Array(input[i..<min(i + 640, input.count)]), level: { _ in }, limit: { XCTFail() })
        }
        let captured = await session.finish()
        return try await engine.recognize(captured, id: session.id, settings: settings, email: false,
                                          options: settings.options(bundle: bundle))
    }

    private func take(_ input: [Float], engine: SpeechEngine, settings: Preferences = Preferences(),
                      bundle: String = "com.openai.codex") async throws -> (String, String) {
        let result = try await recognize(input, engine: engine, settings: settings, bundle: bundle)
        guard case let .text(text) = result.action else { throw AppError("Expected text after recognition.") }
        XCTAssertFalse(result.cues.isEmpty)
        XCTAssertGreaterThan(result.inferenceMS, 0)
        XCTAssertGreaterThan(result.cleanupMS, 0)
        return (result.raw, text)
    }

    private func words(_ text: String) -> String {
        text.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).joined(separator: " ")
    }

    /// A revision starts in the already committed prefix. Its replacement
    /// comes exclusively from the real audio decoded on release.
    func testRevisionAtCommittedBoundaryUsesDecodedTailAndPreservesEarlierSentence() async throws {
        let engine = try worker()
        defer { engine.shutdown() }
        _ = try await engine.prepare(.int8, .ane)
        let prefix = "Keep the introduction. Cancel the reservation scratch that"
        let pcm = try audio("Vocabulary/quilter")
        let take = Take(pcm: pcm, prefix: prefix, activation: 0, seconds: Double(pcm.count) / 16_000,
                        previewMS: 10)
        let result = try await engine.recognize(take, id: UUID(), settings: Preferences(), email: false)
        print("Public speech at a revision boundary. Raw \(result.raw)")
        XCTAssertTrue(result.raw.hasPrefix(prefix + " "))
        XCTAssertFalse(result.cues.isEmpty)
        XCTAssertTrue(result.cues.allSatisfy { $0.offset > prefix.utf16.count })
        guard case .text(let delivered) = result.action else { return XCTFail("Expected a revision within this take") }
        XCTAssertEqual(words(delivered), "keep the introduction mister quilter is the apostle of the middle classes and we are glad to welcome his gospel")
    }

    /// A real FLEURS recognition error. Feed the public audio to a fresh
    /// speech worker after two small controlled corrections in other sentences.
    /// There is no AX observation or microphone recording in this test.
    @MainActor func testRealAudioPersonalizationAfterRestartAndReversal() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let bundle = "example.fleurs"
        let input = try audio("Vocabulary/solanki")
        let settings = Preferences()
        let source = try worker()
        _ = try await source.prepare(.int8, .ane)
        let (raw, baseline) = try await take(input, engine: source, bundle: bundle)
        source.shutdown()
        print("FLEURS public raw/initial: \(raw) | \(baseline)")
        let heard = "Shandra Shankar Salawski"
        let preferred = "Chandra Shekhar Solanki"
        XCTAssertTrue(baseline.contains(heard))
        let context = LearningContext(bundle: bundle)
        let learning = ImprovementCenter(scorer: nil)
        learning.load(directory: folder, preferences: settings)
        for original in ["I spoke to \(heard) yesterday.", "Is \(heard) the new superintendent?"] {
            learning.edit(UUID(), before: original, after: original.replacingOccurrences(of: heard, with: preferred),
                          context: context, applied: [], bundle: bundle, generation: learning.generation)
        }
        func drain(_ center: ImprovementCenter) async throws {
            let end = ContinuousClock.now + .seconds(5)
            while center.pending > 0 && ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(10)) }
            XCTAssertEqual(center.pending, 0)
        }
        try await drain(learning)
        let key = try XCTUnwrap(learning.ledger.rules.first?.id)
        XCTAssertEqual(learning.ledger.rules.first?.status, .conditional)
        learning.flush()
        let model = try SpellingInferenceTests.worker()
        defer { model.suspend(permanently: true) }
        let restored = ImprovementCenter(scorer: model)
        restored.load(directory: folder, preferences: settings)
        try await SpellingInferenceTests.waitForModel(model)
        let engine = try worker()
        defer { engine.shutdown() }
        _ = try await engine.prepare(.int8, .ane)
        func replay() async throws -> Recognition {
            let session = Recording(engine: engine)
            for i in stride(from: 0, to: input.count, by: 640) {
                session.push(Array(input[i..<min(i + 640, input.count)]), level: { _ in }, limit: { XCTFail() })
            }
            return try await engine.recognize(await session.finish(), id: session.id, settings: settings, email: false,
                options: settings.options(bundle: bundle), personalization: restored.selection(for: bundle), bundle: bundle,
                scorer: restored.scorer(for: bundle))
        }
        let d = try XCTUnwrap(restored.ledger.rules.first?.definition)
        let neutral = try XCTUnwrap(SpellingRequest(id: key, definition: d, text: raw, guided: false))
        let comparison = await model.evaluate(neutral, limitMS: 500)
        let previous = try XCTUnwrap(comparison)
        let first = try await replay()
        guard case let .text(initial) = first.action else { return XCTFail("No speech output") }
        let score = try XCTUnwrap(first.score)
        print("FLEURS neutral/guided margins \(previous.margin)/\(score.margin), supplement \(score.tokens), total \(score.total) tokens")
        XCTAssertEqual(first.raw, raw)
        XCTAssertEqual(first.scored, key)
        XCTAssertEqual(initial, score.prefersReplacement ? baseline.replacingOccurrences(of: heard, with: preferred) : baseline)
        // If Qwen declines a spelling, do not weaken its threshold. Demonstrate
        // that a further verified correction has priority over the model.
        var result = first
        if !score.prefersReplacement {
            let attempt = UUID()
            restored.delivered(.init(id: attempt, raw: raw, final: initial, options: first.options, bundle: bundle,
                cues: first.cues, applied: first.applied, considered: first.considered, supplementalBytes: first.supplementalBytes),
                bundle: bundle, scored: first.scored, score: score)
            restored.edit(attempt, before: initial, after: baseline.replacingOccurrences(of: heard, with: preferred),
                          context: context, applied: first.applied, bundle: bundle, generation: restored.generation)
            try await drain(restored)
            XCTAssertEqual(restored.ledger.rules.first?.status, .active)
            result = try await replay()
            XCTAssertNil(result.scored)
        }
        guard case let .text(value) = result.action else { return XCTFail("No speech output") }
        print("FLEURS public with learning: \(value)")
        XCTAssertEqual(result.raw, raw)
        XCTAssertEqual(value, baseline.replacingOccurrences(of: heard, with: preferred))
        XCTAssertEqual(result.applied, [key])
        let id = UUID()
        restored.delivered(.init(id: id, raw: result.raw, final: value, options: result.options, bundle: bundle,
            cues: result.cues, applied: result.applied, considered: result.considered, supplementalBytes: result.supplementalBytes),
            bundle: bundle, scored: result.scored, score: result.score)
        restored.edit(id, before: value, after: baseline, context: context, applied: result.applied,
                      bundle: bundle, generation: restored.generation)
        try await drain(restored)
        XCTAssertEqual(restored.ledger.rules.first?.status, .reverted)
        let next = try await replay()
        guard case .text(baseline) = next.action else { return XCTFail("Reversal did not restore original") }
        XCTAssertEqual(restored.ledger.totals.reviewed, score.prefersReplacement ? 1 : 2)
        XCTAssertEqual(restored.ledger.totals.modelChecks, 1)
        XCTAssertEqual(restored.ledger.totals.uses, 1)
        XCTAssertEqual(restored.ledger.totals.reverted, 1)
        restored.flush()
    }

    func testSpokenCommandsAndOrdinaryRepliesThroughRecognition() async throws {
        let folder = root.appendingPathComponent(".bench/public-words")
        guard FileManager.default.fileExists(atPath: folder.appendingPathComponent("comma.wav").path)
        else { throw XCTSkip("Run Scripts/command-fixtures.sh for the public voice command fixtures.") }
        let engine = try worker()
        defer { engine.shutdown() }
        _ = try await engine.prepare(.int8, .ane)
        let expected: [(String, SpokenCommand?)] = [
            ("comma", .literal(",")), ("period", .literal(".")), ("colon", .literal(":")),
            ("new line", .literal("\n")), ("new paragraph", .literal("\n\n")), ("continue", .continueText),
            ("question mark", .literal("?")), ("bullet point", .literal("• ")),
            ("delete that", .deleteThat), ("scratch that", .deleteThat),
            ("thanks", nil), ("line", nil), ("point", nil), ("hello", nil)
        ]
        for (phrase, command) in expected {
            let audio = try phrase.split(separator: " ").flatMap { try samples(folder.appendingPathComponent(String($0) + ".wav")) }
            let result = try await recognize(audio, engine: engine, settings: Preferences(), bundle: "com.apple.TextEdit")
            switch (command, result.action) {
            case let (.some(wanted), .command(actual)): XCTAssertEqual(actual, wanted, phrase)
            case let (.none, .text(value)): XCTAssertEqual(words(value), phrase)
            default: XCTFail("\(phrase) misclassified. Received \(result.raw.debugDescription)")
            }
            if phrase == "continue" {
                let (_, literal) = try await take(audio, engine: engine, bundle: "com.openai.codex")
                XCTAssertEqual(words(literal), phrase)
            }
        }
    }

    func testSpanishThenEnglishSurviveTheRealStreamingPipeline() async throws {
        let engine = try worker()
        defer { engine.shutdown() }
        _ = try await engine.prepare(.int8, .ane)
        let spanish = try audio("dral-es-002-3.34-3s-16k-mono")
        let english = try audio("03-diff-explanation-16.9s")
        let lead = Array(repeating: Float.zero, count: 16_000)
        guard engine.hasVoiceDetector else { throw XCTSkip("Run Scripts/models.sh to install the local voice detector.") }
        for samples in [spanish, lead + spanish + english, spanish + spanish] {
            let (raw, text) = try await take(samples, engine: engine)
            for result in [raw, text] {
                let transcript = words(result)
                XCTAssertTrue(transcript.contains("lo estoy interpretando como yo quiero"), transcript)
                XCTAssertTrue(transcript.contains("como yo pienso"), transcript)
                if samples.count > 2 * spanish.count {
                    XCTAssertTrue(transcript.hasSuffix("in that difference"), transcript)
                } else if samples.count == 2 * spanish.count {
                    XCTAssertEqual(transcript.components(separatedBy: "como yo pienso").count, 3, transcript)
                }
            }
        }
    }

    func testEnglishThenQuieterSpanishTail() async throws {
        let engine = try worker()
        defer { engine.shutdown() }
        _ = try await engine.prepare(.int8, .ane)
        guard engine.hasVoiceDetector else { throw XCTSkip("Run Scripts/models.sh to install the local voice detector.") }
        let spanish = try audio("dral-es-002-3.34-3s-16k-mono")
        let english = try audio("03-diff-explanation-16.9s")
        let silence = Array(repeating: Float.zero, count: 16_000)
        let (raw, text) = try await take(english + silence + spanish, engine: engine)
        for output in [raw, text] {
            let normalized = words(output)
            XCTAssertTrue(normalized.contains("in that difference"), normalized)
            XCTAssertTrue(normalized.contains("lo estoy interpretando"), normalized)
            XCTAssertTrue(normalized.hasSuffix("como yo pienso"), normalized)
            XCTAssertEqual(normalized.components(separatedBy: "in that difference").count, 2)
        }
    }

    func testBalancedRecoversQuietTakesAndChangesOfVolume() async throws {
        let engine = try worker()
        defer { engine.shutdown() }
        _ = try await engine.prepare(.int8, .ane)
        guard engine.hasVoiceDetector else { throw XCTSkip("Install the local detector to test quiet recovery.") }
        let short = try audio("Vocabulary/quilter-possessive")
        let other = try audio("Vocabulary/sort-of-shell")
        let silence = [Float](repeating: 0, count: 16_000)
        let quiet = short.map { $0 * 0.005 }
        for (index, input) in [quiet, quiet + silence + other, other + silence + quiet].enumerated() {
            let (raw, final) = try await take(input, engine: engine)
            for speech in [raw, final] {
                let value = words(speech)
                XCTAssertEqual(value.components(separatedBy: "nor is").count, 2, value)
                XCTAssertTrue(value.contains("matter"), value)
                if input.count > quiet.count {
                    XCTAssertTrue(value.contains("shell"), value)
                    XCTAssertEqual(value.hasPrefix("nor is"), index == 1, value)
                }
            }
        }
    }

    func testLongerPromptTailsAndCancellationBetweenPresses() async throws {
        let engine = try worker()
        defer { engine.shutdown() }
        _ = try await engine.prepare(.int8, .ane)
        let initial = engine.pid
        let clips = [("01-validation-request-21.4s", "help them out"),
                     ("02-release-readiness-19.8s", "cutting a release"),
                     ("03-diff-explanation-16.9s", "in that difference")]
        for (name, suffix) in clips {
            let samples = try audio(name)
            let cancelled = Recording(engine: engine)
            cancelled.push(samples, level: { _ in }, limit: { XCTFail() })
            cancelled.cancel()
            let empty = await cancelled.finish()
            XCTAssertTrue(empty.pcm.isEmpty)
            XCTAssertTrue(empty.prefix.isEmpty)
            let (raw, text) = try await take(samples, engine: engine)
            XCTAssertTrue(words(raw).hasSuffix(suffix), raw)
            XCTAssertTrue(words(text).hasSuffix(suffix), text)
            XCTAssertEqual(initial, engine.pid)
        }
    }

    func testLocalPrecisionSwitchAndPerAppPronunciation() async throws {
        let engine = try worker()
        defer { engine.shutdown() }
        let input = try audio("Vocabulary/quilter-possessive")
        var prefs = Preferences()
        var custom = WritingProfile(name: "Test editor")
        custom.instructions = "Spell Quilter as QUILTER"
        prefs.writing.profiles.append(custom)
        prefs.writing.assignments["local.example.test"] = custom.id
        var last: pid_t = 0
        for precision in [DictatorCore.Encoder.int8, .int4, .int8] {
            _ = try await engine.prepare(precision, .ane)
            let current = engine.pid
            XCTAssertNotEqual(last, current)
            _ = try await engine.prepare(precision, .ane)
            XCTAssertEqual(engine.pid, current)
            let (raw, customText) = try await take(input, engine: engine, settings: prefs, bundle: "local.example.test")
            let (_, ordinary) = try await take(input, engine: engine, settings: prefs)
            XCTAssertTrue(raw.localizedCaseInsensitiveContains("quilter"), raw)
            XCTAssertTrue(customText.contains("QUILTER"), customText)
            XCTAssertFalse(ordinary.contains("QUILTER"), ordinary)
            XCTAssertEqual(engine.pid, current)
            last = current
        }
    }
}
