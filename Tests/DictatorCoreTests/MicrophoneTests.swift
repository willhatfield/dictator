import AudioToolbox
import XCTest
@testable import DictatorCore

final class MicrophoneTests: XCTestCase {
    func testFormatMatchesRecognizer() {
        let format = Microphone.format
        XCTAssertEqual(format.mSampleRate, 16_000)
        XCTAssertEqual(format.mChannelsPerFrame, 1)
        XCTAssertEqual(format.mFormatFlags, kAudioFormatFlagsNativeFloatPacked)
        XCTAssertEqual(format.mBytesPerFrame, UInt32(MemoryLayout<Float>.stride))
        XCTAssertEqual(format.mFormatID, kAudioFormatLinearPCM)
    }

    // No real microphone is opened during unit tests, even on a trusted host.
    func testDisconnectedMicrophoneReportsErrorAndAllowsRetry() {
        let mic = Microphone()
        let done = expectation(description: "ordered shutdown after failures")
        let invalid = "nonexistent-" + UUID().uuidString
        let samples: ([Float]) -> Void = { _ in XCTFail("Unexpected samples from missing input") }
        mic.start(deviceID: invalid, samples: samples) { message in
            XCTAssertTrue(message.contains("disconnected"))
            mic.start(deviceID: invalid, samples: samples) { message in
                XCTAssertTrue(message.contains("disconnected"))
                mic.stop { done.fulfill() }
            }
        }
        wait(for: [done], timeout: 5)
    }

    func testRapidStopsAndPendingStartsHaveOrderedCompletions() {
        let mic = Microphone()
        let done = expectation(description: "all requests drained")
        let invalid = "nonexistent-" + UUID().uuidString
        var next = 0
        for index in 0..<100 {
            mic.start(deviceID: invalid, samples: { _ in XCTFail("Unexpected samples") }, failure: { _ in })
            mic.stop {
                XCTAssertEqual(index, next)
                next += 1
            }
        }
        mic.stop { done.fulfill() }
        wait(for: [done], timeout: 5)
        XCTAssertEqual(next, 100)
    }
}
