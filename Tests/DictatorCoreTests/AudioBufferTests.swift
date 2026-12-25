import XCTest
@testable import DictatorCore

final class AudioBufferTests: XCTestCase {
    private let frame = 320     // 20 ms of 16 kHz mono PCM
    private let second = 16_000

    private func frames(_ count: Int, level: Float = 0) -> [Float] {
        [Float](repeating: level, count: frame * count)
    }

    func testQuietSpeechGateRejectsSteadyNoiseAndPreservesPreviewPrefix() throws {
        for mode in InputSensitivity.allCases {
            var noise = DictatorCore.AudioBuffer(sensitivity: mode, rejectSteady: true)
            noise.append(frames(200, level: 0.014))
            XCTAssertFalse(noise.hasSpeech)
            XCTAssertTrue(noise.finished().isEmpty)
        }
        let levels: [Float] = [0.0002, 0.0007, 0.00028, 0.00019, 0.00038, 0.00065, 0.00041]
        let low = (0..<70).flatMap { frames(1, level: levels[$0 % levels.count]) }
        var quiet = DictatorCore.AudioBuffer(recognitionLeadIn: true, sensitivity: .quiet, rejectSteady: true, live: true)
        quiet.append(low)
        let partial = try XCTUnwrap(quiet.preview())
        XCTAssertEqual(partial[1280], 6 * levels[0], accuracy: 0.00001)
        quiet.append(frames(130))
        XCTAssertNil(quiet.preview())
        quiet.append(low)
        XCTAssertTrue(quiet.finished().starts(with: partial))
        var standard = DictatorCore.AudioBuffer(rejectSteady: true)
        standard.append(low)
        XCTAssertFalse(standard.hasSpeech)
    }

    func testBalancedExploresFaintSpeechOnlyWithTheVoiceDetector() {
        let levels: [Float] = [0.0002, 0.0007, 0.00028, 0.00019, 0.00038, 0.00065, 0.00041]
        let low = (0..<70).flatMap { frames(1, level: levels[$0 % levels.count]) }
        for mode in InputSensitivity.allCases {
            for available in [true, false] {
                var buffer = DictatorCore.AudioBuffer(sensitivity: mode, rejectSteady: true, voiceDetector: available)
                buffer.append(frames(1000))
                buffer.append(low)
                let recovered = mode == .quiet || mode == .standard && available
                XCTAssertEqual(buffer.hasSpeech, recovered)
                XCTAssertEqual(buffer.inputScale, recovered ? 6 : 1)
                XCTAssertEqual(buffer.finished().isEmpty, !recovered)
            }
        }
        var room = DictatorCore.AudioBuffer(rejectSteady: true, voiceDetector: true)
        room.append(frames(500, level: 0.00045))
        XCTAssertFalse(room.hasSpeech)
        XCTAssertTrue(room.finished().isEmpty)
        room.append(frames(50))
        room.append(low)
        XCTAssertTrue(room.hasSpeech)
    }

    func testFaintShortTakeGetsContextWithoutExtraRecordingTime() {
        let weak = (0..<48).flatMap { frames(1, level: $0.isMultiple(of: 2) ? 0.0003 : 0.001) }
        var buffer = DictatorCore.AudioBuffer(recognitionLeadIn: true, rejectSteady: true, voiceDetector: true)
        buffer.append(weak)
        XCTAssertEqual(buffer.seconds, 0.96, accuracy: 0.0001)
        XCTAssertEqual(buffer.inputScale, 6)
        let result = buffer.finished()
        XCTAssertEqual(result.count, 1_600 + 1_280 + weak.count + 1_600)
        XCTAssertTrue(result.prefix(2_880).allSatisfy { $0 == 0 })
        XCTAssertTrue(result.suffix(1_600).allSatisfy { $0 == 0 })
        XCTAssertTrue(result.dropFirst(2_880).prefix(weak.count).elementsEqual(weak.map { $0 * 6 }))
        XCTAssertEqual(buffer.samples, weak)
    }

    func testAutomaticGainOnShortSpeechIsBoundedAndRespectsManualMode() {
        let word = (0..<45).flatMap { frames(1, level: $0.isMultiple(of: 2) ? 0.002 : 0.006) }
        var automatic = DictatorCore.AudioBuffer(recognitionLeadIn: true, rejectSteady: true, voiceDetector: true)
        automatic.append(word)
        XCTAssertEqual(automatic.inputScale, 2.5, accuracy: 0.001)
        XCTAssertEqual(automatic.finished().max() ?? 0, 0.015, accuracy: 0.0001)
        XCTAssertEqual(automatic.samples, word)
        XCTAssertEqual(automatic.seconds, 0.9, accuracy: 0.0001)
        var manual = DictatorCore.AudioBuffer(recognitionLeadIn: true, sensitivity: .quiet, rejectSteady: true)
        manual.append(word)
        XCTAssertEqual(manual.inputScale, 6)
        automatic.append(frames(10, level: 0.12))
        XCTAssertEqual(automatic.inputScale, 1)
        XCTAssertTrue(automatic.finished().suffix(frame * 10).allSatisfy { $0 == 0.12 })
    }

    func testFullVolumeAndQuietBoundaryDoNotEraseEachOther() throws {
        let low = (0..<90).flatMap { frames(1, level: $0.isMultiple(of: 2) ? 0.00015 : 0.0007) }
        let loud = (0..<80).flatMap { frames(1, level: $0.isMultiple(of: 2) ? -0.5 : 0.03) }
        for sample in [loud, low + frames(30) + loud, loud + frames(30) + low] {
            var buffer = DictatorCore.AudioBuffer(rejectSteady: true, live: true, voiceDetector: true)
            for i in stride(from: 0, to: sample.count, by: 320) {
                buffer.append(Array(sample[i..<(i + 320)]))
                _ = buffer.preview()
            }
            XCTAssertEqual(buffer.inputScale, 1)
            let final = buffer.finished()
            XCTAssertEqual(final.count, sample.count)
            XCTAssertTrue(final.elementsEqual(sample), "Switching gain lost speech at an edge")
        }
    }

    func testSilenceAndQuietBackgroundNeverRequestRecognition() {
        var buffer = DictatorCore.AudioBuffer()
        XCTAssertEqual(buffer.append([]), 0)
        XCTAssertTrue(buffer.finished().isEmpty)
        XCTAssertEqual(buffer.append(frames(1_000)), 0)
        buffer.append(frames(200, level: 0.0005))
        XCTAssertEqual(buffer.seconds, 24, accuracy: 0.0001)
        XCTAssertFalse(buffer.hasSpeech)
        XCTAssertNil(buffer.preview())
        XCTAssertTrue(buffer.finished().isEmpty)
    }

    func testThreeLoudFramesCannotTriggerDictation() {
        var buffer = DictatorCore.AudioBuffer()
        XCTAssertEqual(buffer.append(frames(3, level: 1)), 1)
        buffer.append(frames(30))
        XCTAssertFalse(buffer.hasSpeech)
        XCTAssertTrue(buffer.finished().isEmpty)
    }

    func testVeryShortUtteranceKeepsFirstSampleAndPadsOnlyAtEnd() {
        var buffer = DictatorCore.AudioBuffer()
        var speech = frames(4, level: 0.04)
        speech[0] = -0.125
        let level = buffer.append(speech)
        XCTAssertTrue((0..<1).contains(level))
        XCTAssertTrue(buffer.hasSpeech)
        let pcm = buffer.finished()
        XCTAssertEqual(pcm.count, second / 2)
        XCTAssertEqual(Array(pcm.prefix(speech.count)), speech)
        XCTAssertTrue(pcm.dropFirst(speech.count).allSatisfy { $0 == 0 })
        XCTAssertEqual(buffer.seconds, 0.08, accuracy: 0.0001)
        XCTAssertEqual(buffer.samples, speech)
    }

    func testTrimsLeadingAndTrailingSilenceButPreservesInternalPause() {
        var buffer = DictatorCore.AudioBuffer()
        let speech = frames(6, level: 0.025) + frames(75) + frames(8, level: -0.04)
        buffer.append(frames(50))
        buffer.append(speech)
        buffer.append(frames(50))
        // Keep 240 ms before the first voiced frame and 200 ms after the last.
        let expected = frames(12) + speech + frames(10)
        XCTAssertEqual(buffer.finished(), expected)
    }

    func testImmediateSpeechKeepsAllSamplesWithIdenticalDecoderLeadIn() throws {
        var buffer = DictatorCore.AudioBuffer(recognitionLeadIn: true)
        let speech = frames(16 * 50, level: 0.04)
        buffer.append(speech)
        let preview = try XCTUnwrap(buffer.preview())
        XCTAssertEqual(preview, frames(4) + speech)
        XCTAssertEqual(buffer.finished(), preview)
        XCTAssertEqual(buffer.seconds, 16)
        XCTAssertEqual(buffer.samples, speech)
    }

    func testRecognitionLeadInOnlyFillsMissingSilence() {
        let speech = frames(40, level: 0.05)
        for available in 0...12 {
            var buffer = DictatorCore.AudioBuffer(recognitionLeadIn: true)
            buffer.append(frames(available) + speech)
            XCTAssertEqual(buffer.finished(), frames(max(4, available)) + speech)
        }
    }

    func testQuietOnsetAndPartialLastFrameArePreserved() {
        var buffer = DictatorCore.AudioBuffer()
        let quiet = frames(10, level: 0.0003)
        let speech = frames(20, level: 0.05)
        let tail: [Float] = [-0.012, -0.011, -0.009]
        buffer.append(quiet)
        buffer.append(speech)
        buffer.append(tail)
        XCTAssertEqual(buffer.finished(), quiet + speech + tail)
    }

    func testIrregularCallbackBoundariesDoNotChangeVAD() {
        let samples = frames(13) + frames(17, level: -0.012) + frames(17)
        var reference = DictatorCore.AudioBuffer()
        reference.append(samples)
        var fragmented = DictatorCore.AudioBuffer()
        for offset in stride(from: 0, to: samples.count, by: 119) {
            fragmented.append(Array(samples[offset..<min(samples.count, offset + 119)]))
        }
        XCTAssertEqual(fragmented.finished(), reference.finished())
        XCTAssertEqual(fragmented.samples, samples)
    }

    func testPreviewUsesTrimmedDurationAndSharedPrefix() throws {
        var buffer = DictatorCore.AudioBuffer()
        buffer.append(frames(100))
        // First 16 seconds include the 12-frame pre-roll.
        buffer.append(frames(16 * 50 - 12 - 1, level: 0.02))
        XCTAssertNil(buffer.preview())
        buffer.append(frames(1, level: 0.02))
        let first = try XCTUnwrap(buffer.preview())
        XCTAssertEqual(first.count, 16 * second)
        XCTAssertNil(buffer.preview())
        buffer.append(frames(12 * 50 - 1, level: -0.04))
        XCTAssertNil(buffer.preview())
        buffer.append(frames(1, level: 0.04))
        let next = try XCTUnwrap(buffer.preview())
        XCTAssertEqual(next.count, 28 * second)
        XCTAssertTrue(next.starts(with: first))
        XCTAssertNil(buffer.preview())
        XCTAssertEqual(buffer.finished(), next)
    }

    func testRollingCommitFindsPauseAndCarriesConcurrentInput() throws {
        var buffer = DictatorCore.AudioBuffer()
        let before = frames(178 * 50, level: 0.04)
        let pause = frames(20)
        let after = frames(79, level: -0.04)
        buffer.append(before)
        buffer.append(pause)
        buffer.append(after)
        XCTAssertNil(buffer.segment()) // 179.98 s
        buffer.append(frames(1, level: -0.04))
        let part = try XCTUnwrap(buffer.segment())
        XCTAssertGreaterThan(part.pcm.count, before.count)
        XCTAssertLessThan(part.pcm.count, before.count + pause.count)
        let late = frames(12, level: 0.09)
        buffer.append(late)
        let uncommitted = buffer.samples
        buffer.commit(part)
        XCTAssertTrue((part.pcm + buffer.samples).elementsEqual(uncommitted))
        XCTAssertTrue(buffer.finished().suffix(late.count).elementsEqual(late))
        XCTAssertNil(buffer.preview())
        XCTAssertNil(buffer.segment())
    }

    func testUncommittedSegmentRemainsAvailableForRetry() throws {
        var buffer = DictatorCore.AudioBuffer()
        buffer.append(frames(180 * 50, level: 0.05))
        let first = try XCTUnwrap(buffer.segment())
        buffer.append(frames(10, level: -0.03))
        let retry = try XCTUnwrap(buffer.segment())
        XCTAssertTrue(retry.pcm.elementsEqual(first.pcm))
        XCTAssertTrue(buffer.finished().elementsEqual(buffer.samples))
        XCTAssertEqual(buffer.seconds, 180.2, accuracy: 0.0001)
        buffer.commit(retry)
        XCTAssertTrue(buffer.hasSpeech)
        XCTAssertEqual(buffer.samples.count + retry.pcm.count, 180 * second + 10 * frame)
    }

    func testQuietTailAfterCommitDoesNotInventAnotherUtterance() throws {
        var buffer = DictatorCore.AudioBuffer()
        buffer.append(frames(178 * 50, level: 0.04))
        buffer.append(frames(100))
        let part = try XCTUnwrap(buffer.segment())
        XCTAssertEqual(part.pcm.count, 178 * second + 10 * frame)
        buffer.commit(part)
        XCTAssertTrue(buffer.finished().isEmpty)
        XCTAssertNil(buffer.preview())
    }
}
