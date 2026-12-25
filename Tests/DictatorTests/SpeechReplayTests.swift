import AVFoundation
import XCTest
@testable import Dictator
@testable import DictatorCore

/// Exercises the real detector, decoder and formatter using a public fixture.
/// No microphone, clipboard, journal or global shortcut access is required.
final class SpeechReplayTests: XCTestCase {
    @MainActor
    func testSuccessiveTakesThroughDirectInputAndRecognizer() async throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let contents = ProcessInfo.processInfo.environment["DICTATOR_TEST_CONTENTS"]
        let worker = contents.map { URL(fileURLWithPath: $0).appendingPathComponent("MacOS/DictatorASR") } ??
            Bundle(for: Self.self).bundleURL.deletingLastPathComponent().appendingPathComponent("DictatorASR")
        if contents != nil { XCTAssertTrue(FileManager.default.isExecutableFile(atPath: worker.path)) }
        let fixture = root.appendingPathComponent(".build/checkouts/FluidAudio/Tests/FluidAudioTests/ASR/Parakeet/SlidingWindow/Fixtures/Vocabulary/quilter-possessive.wav")
        let installed = supportFolder.appendingPathComponent("Parakeet/Decoder.mlmodelc/coremldata.bin")
        let files = FileManager.default
        guard files.isExecutableFile(atPath: worker.path), files.fileExists(atPath: fixture.path),
              files.fileExists(atPath: installed.path) else {
            throw XCTSkip("Run ./install.sh first to provide the pinned worker, weights and speech fixture.")
        }
        let file = try AVAudioFile(forReading: fixture)
        let pcm = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: pcm)
        let samples = Array(UnsafeBufferPointer(start: pcm.floatChannelData![0], count: Int(pcm.frameLength)))
        let engine = SpeechEngine(executable: worker)
        defer { engine.shutdown() }
        _ = try await engine.prepare(.int8, .ane)
        let pid = engine.pid
        if files.fileExists(atPath: supportFolder.appendingPathComponent("VoiceActivity/silero-vad-unified-256ms-v6.2.1.mlmodelc/coremldata.bin").path) {
            XCTAssertTrue(engine.hasVoiceDetector)
            let silence = [Float](repeating: 0, count: 16_000)
            let quietRoom = try await engine.decode(silence, speechThreshold: InputSensitivity.standard.speechThreshold)
            XCTAssertTrue(quietRoom.rejectedNoise)
            XCTAssertTrue(quietRoom.text.isEmpty)
            let bypass = try await engine.decode(silence)
            XCTAssertFalse(bypass.rejectedNoise)
            let short = try await engine.decode(Array(samples.prefix(12_000)),
                                                speechThreshold: InputSensitivity.standard.speechThreshold)
            XCTAssertFalse(short.rejectedNoise, "Detector rejected initial speech in a short press.")
        }
        var destination = ""
        // Full recording, immediate onset and a 50 ms clip after onset.
        for offsetMS in [0, 240, 290] {
            let recording = Recording(engine: engine)
            var converter = Microphone.Decimator()
            // Model a 48 kHz input as a zero-order hold of the original speech.
            let input = samples.dropFirst(offsetMS * 16).flatMap { [$0, $0, $0] }
            for start in stride(from: 0, to: input.count, by: 512) {
                let end = min(input.count, start + 512)
                let packet = converter.process(Array(input[start..<end]), final: end == input.count)
                recording.push(packet, level: { _ in }, limit: { XCTFail("Unexpected duration limit") })
            }
            let take = await recording.finish()
            XCTAssertEqual(take.seconds, Double(input.count) / 48_000, accuracy: 0.0001)
            let reply = try await engine.recognize(take, id: recording.id, settings: Preferences(), email: false)
            guard case let .text(text) = reply.action else { return XCTFail("Expected a sentence") }
            XCTAssertTrue(text.lowercased().hasPrefix("nor is "), "Lost first word at \(offsetMS) ms")
            XCTAssertTrue(text.hasSuffix("matter."))
            XCTAssertGreaterThan(reply.cues.count, 6)
            for cue in reply.cues {
                XCTAssertTrue((0...1).contains(cue.confidence))
                XCTAssertLessThanOrEqual(cue.offset + cue.length, reply.raw.utf16.count)
            }
            destination += Insertion.prepareForEditor(text, left: destination.last, right: nil, sentenceSpacing: true)
            XCTAssertEqual(engine.pid, pid)
        }
        XCTAssertTrue(destination.hasSuffix(". "))
        XCTAssertEqual(destination.components(separatedBy: ". Nor ").count, 3)
        XCTAssertFalse(destination.contains("  "))

        // Real speech attenuated 40 dB relative to the source. This tests the
        // quiet gate and fixed input gain, not a claim about acoustic whispering.
        let attenuated = samples.map { $0 * 0.01 }
        let quiet = Recording(engine: engine, sensitivity: .quiet)
        quiet.push(attenuated, level: { _ in }, limit: { XCTFail() })
        let low = await quiet.finish()
        XCTAssertFalse(low.pcm.isEmpty)
        let recognized = try await engine.recognize(low, id: quiet.id, settings: Preferences(), email: false)
        XCTAssertTrue(recognized.raw.lowercased().hasPrefix("nor is "), recognized.raw)

        let shown = expectation(description: "Live partial comes from the real worker")
        let live = Recording(engine: engine, liveText: { _, words in
            if !words.isEmpty { shown.fulfill() }
        })
        live.push(samples, level: { _ in }, limit: { XCTFail() })
        await fulfillment(of: [shown], timeout: 5)
        let partial = await live.finish()
        engine.forget(UUID())  // Cancellation of an unrelated session must not clear the cache.
        let final = try await engine.recognize(partial, id: live.id, settings: Preferences(), email: false)
        XCTAssertFalse(final.raw.isEmpty)
        let resumed = Recording(engine: engine, resuming: partial)
        resumed.push(Array(repeating: 0, count: 32_000), level: { _ in }, limit: { XCTFail() })
        resumed.push(samples, level: { _ in }, limit: { XCTFail() })
        let combined = await resumed.finish()
        let twice = try await engine.recognize(combined, id: resumed.id, settings: Preferences(), email: false)
        XCTAssertEqual(twice.raw.lowercased().components(separatedBy: "nor is").count, 3, twice.raw)
        XCTAssertTrue(twice.cues.contains(where: { $0.pauseMS > 1_000 }), "Acoustic gap missing")
        XCTAssertEqual(engine.pid, pid)
    }
}
