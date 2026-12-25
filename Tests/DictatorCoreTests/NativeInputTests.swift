import Foundation
import XCTest
@testable import DictatorCore

final class NativeInputTests: XCTestCase {
    private func tone(_ hz: Double, count: Int = 4800) -> [Float] {
        (0..<count).map { Float(sin(Double($0) * (2 * Double.pi * hz / 48_000))) }
    }

    private func send(_ samples: [Float], to ring: Microphone.NativeRing, stamp: UInt64?) {
        samples.withUnsafeBufferPointer { ring.write($0.baseAddress!, $0.count, host: stamp) }
    }

    func testRingWrapPreservesOrderingFirstTimestampAndResetsBetweenTakes() {
        let ring = Microphone.NativeRing()
        let samples = (0..<80_000).map { Float($0) }
        send(Array(samples.prefix(60_000)), to: ring, stamp: 10)
        XCTAssertEqual(ring.take(), Array(samples.prefix(60_000)))
        send(Array(samples[60_000..<67_000]), to: ring, stamp: 20)
        send(Array(samples[67_000...]), to: ring, stamp: 30)
        XCTAssertEqual(ring.take(), Array(samples[60_000...]))
        XCTAssertEqual(ring.firstHostTime, 10)
        XCTAssertTrue(ring.take().isEmpty)
        ring.reset()
        send([1, 2], to: ring, stamp: nil)
        XCTAssertEqual(ring.take(), [1, 2])
        XCTAssertNil(ring.firstHostTime)
    }

    func testOverrunNeverOverwritesUnreadSamples() {
        let ring = Microphone.NativeRing()
        let samples = [Float](repeating: 1, count: 65_536)
        send(samples, to: ring, stamp: 10)
        send([2], to: ring, stamp: 20)
        XCTAssertTrue(ring.invalid.load(ordering: .acquiring))
        XCTAssertEqual(ring.take(), samples)
        ring.reset()
        XCTAssertFalse(ring.invalid.load(ordering: .acquiring))
        XCTAssertTrue(ring.take().isEmpty)
    }

    func testOddCallbackLengthsMatchOnePassAndFlushTheTail() {
        let samples = tone(1750, count: 48_002)
        var whole = Microphone.Decimator()
        let reference = whole.process(samples, final: true)
        var streaming = Microphone.Decimator()
        var frames = [Float]()
        for i in stride(from: 0, to: samples.count, by: 512) {
            frames += streaming.process(Array(samples[i..<min(i + 512, samples.count)]))
        }
        frames += streaming.process([], final: true)
        XCTAssertEqual(frames.count, 16_001)
        XCTAssertEqual(frames, reference)
    }

    func testFirstAndLastSampleAreTimeAligned() {
        var input = [Float](repeating: 0, count: 481)
        input[0] = 1
        input[480] = -1
        var converter = Microphone.Decimator()
        let frames = converter.process(input, final: true)
        XCTAssertEqual(frames.count, 161)
        XCTAssertEqual(frames.first!, frames.max()!)
        XCTAssertEqual(frames.last!, frames.min()!)
        XCTAssertGreaterThan(frames.first!, 0.25)
        XCTAssertLessThan(frames.last!, -0.25)
    }

    func testPassbandAndAliasing() {
        func peak(_ hz: Double) -> Float {
            var converter = Microphone.Decimator()
            return converter.process(tone(hz), final: true).dropFirst(30).dropLast(30).map(abs).max()!
        }
        XCTAssertEqual(peak(1000), 1, accuracy: 0.001)
        XCTAssertEqual(peak(6000), 1, accuracy: 0.001)
        XCTAssertLessThan(peak(8100), 0.001)
        XCTAssertLessThan(peak(12_000), 0.001)
    }
}
