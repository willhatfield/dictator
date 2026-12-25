import Foundation
import CoreAudio
import XCTest
@testable import DictatorCore

/// Exercise the real queue scheduling with an inert in-memory device. The fake
/// takes no microphone permission and never reads the user's hardware.
final class MicrophoneLifecycleTests: XCTestCase {
    private final class Trace {
        private let lock = NSLock()
        private var stored: [String] = []
        var events: [String] { lock.withLock { stored } }
        func record(_ event: String) { lock.withLock { stored.append(event) } }
    }

    private final class Device: Microphone.Input {
        private let id: String
        private let trace: Trace
        private let delivery: DispatchQueue
        var failStart = false
        var canReuse = true
        private var current: Microphone.Capture?

        init(_ id: String, _ delivery: DispatchQueue, _ log: Trace) {
            self.id = id
            self.delivery = delivery
            self.trace = log
            trace.record("prepare " + id)
        }

        func start(_ next: Microphone.Capture) throws {
            trace.record("start " + id)
            if failStart { throw CocoaError(.fileReadUnknown) }
            current = next
            delivery.async { next.samples([1]) }
        }

        func stop() -> Bool {
            trace.record("stop " + id)
            if let previous = current { delivery.async { previous.samples([2]) } }
            current = nil
            return canReuse
        }

        func close() {
            trace.record("close " + id)
            current = nil
        }
    }

    private func drain(_ mic: Microphone) {
        let done = expectation(description: "control and delivery drained")
        mic.stop { done.fulfill() }
        wait(for: [done], timeout: 2)
    }

    private func press(_ mic: Microphone, _ id: String, trace: Trace? = nil) {
        let started = expectation(description: "first buffer")
        mic.start(deviceID: id, samples: { values in
            if values == [1] { started.fulfill() }
            if values == [2] { trace?.record("tail " + id) }
        }, failure: { XCTFail($0) })
        wait(for: [started], timeout: 2)
    }

    func testInputReportsOnlyFirstBufferAndRejectsInvalidHostTimes() {
        for bad in [nil, UInt64(0), UInt64.max] {
            let listener = Microphone.Capture(samples: { _ in }, failure: { XCTFail($0) })
            var seen = [Microphone.Startup]()
            listener.observeStartup { seen.append($0) }
            listener.packetTime(bad, "device")
            listener.packetTime(AudioGetCurrentHostTime(), "later")
            XCTAssertEqual(seen.count, 1)
            XCTAssertEqual(seen.first?.source, "device")
            XCTAssertNil(seen.first?.firstSampleMS)
        }
        let listener = Microphone.Capture(samples: { _ in }, failure: { XCTFail($0) })
        var seen = [Microphone.Startup]()
        listener.observeStartup { seen.append($0) }
        listener.packetTime(AudioGetCurrentHostTime(), "device")
        listener.packetTime(nil, "later")
        XCTAssertEqual(seen.count, 1)
        XCTAssertGreaterThanOrEqual(seen.first?.firstSampleMS ?? -1, 0)
        XCTAssertLessThanOrEqual(seen.first?.firstSampleMS ?? .infinity, seen.first?.firstBufferMS ?? 0)
    }

    func testOptionalFallbackPreparesDefaultAndReturnsToPreference() {
        let trace = Trace()
        var connected = false
        let mic = Microphone(available: { _ in connected }) { Device($0, $1, trace) }
        mic.configureFallback(true)
        mic.prepare(deviceID: "headset")
        drain(mic)
        press(mic, "headset")
        drain(mic)
        XCTAssertEqual(trace.events, ["prepare ", "start ", "stop "])
        mic.suspend()
        drain(mic)
        connected = true
        mic.prepare(deviceID: "headset")
        press(mic, "headset")
        drain(mic)
        XCTAssertTrue(trace.events.suffix(3).elementsEqual(["prepare headset", "start headset", "stop headset"]))
    }

    func testPreparationOnlyAllocatesAndRepeatedStartsReuseStoppedInput() {
        let trace = Trace()
        let mic = Microphone { Device($0, $1, trace) }
        mic.prepare(deviceID: "built-in")
        mic.prepare(deviceID: "built-in")
        drain(mic)
        XCTAssertEqual(trace.events, ["prepare built-in"])
        for _ in 0..<3 {
            press(mic, "built-in", trace: trace)
            drain(mic)
            trace.record("done")
        }
        mic.suspend()
        drain(mic)
        let cycle = ["start built-in", "stop built-in", "tail built-in", "done"]
        XCTAssertEqual(trace.events, ["prepare built-in"] + cycle + cycle + cycle + ["close built-in"])
    }

    func testSwitchingDeviceDefersReconfigurationUntilRelease() {
        let trace = Trace()
        let mic = Microphone { Device($0, $1, trace) }
        mic.prepare(deviceID: "A")
        press(mic, "A")
        mic.prepare(deviceID: "B")
        drain(mic)
        press(mic, "B")
        drain(mic)
        XCTAssertEqual(trace.events, ["prepare A", "start A", "stop A", "close A", "prepare B", "start B", "stop B"])
    }

    func testStalePreparedDeviceRebuildsOnSamePress() {
        let trace = Trace()
        let mic = Microphone { id, queue in
            let first = trace.events.isEmpty
            let device = Device(id, queue, trace)
            device.failStart = first
            return device
        }
        mic.prepare(deviceID: "route")
        press(mic, "route")
        drain(mic)
        XCTAssertEqual(trace.events, ["prepare route", "start route", "close route", "prepare route", "start route", "stop route"])
    }

    func testFailedRearmingReplacesTheQueue() {
        let trace = Trace()
        let mic = Microphone { id, queue in
            let device = Device(id, queue, trace)
            device.canReuse = false
            return device
        }
        press(mic, "headset")
        drain(mic)
        press(mic, "headset")
        mic.suspend()
        drain(mic)
        XCTAssertEqual(trace.events, ["prepare headset", "start headset", "stop headset", "close headset",
                                      "prepare headset", "start headset", "close headset"])
    }

    func testSuspendStopsActiveInputAndWakePreparesButDoesNotStart() {
        let trace = Trace()
        let mic = Microphone { Device($0, $1, trace) }
        press(mic, "")
        mic.suspend()
        mic.prepare(deviceID: nil)
        drain(mic)
        XCTAssertEqual(trace.events, ["prepare ", "start ", "close ", "prepare "])
    }

    func testCancelDuringPreparationPreventsLateStart() {
        let trace = Trace()
        let waiting = expectation(description: "route opening")
        let unblock = DispatchSemaphore(value: 0)
        let mic = Microphone { id, queue in
            waiting.fulfill()
            _ = unblock.wait(timeout: .now() + 2)
            return Device(id, queue, trace)
        }
        mic.start(deviceID: "slow", samples: { _ in XCTFail("Stale samples") }, failure: { XCTFail($0) })
        wait(for: [waiting], timeout: 1)
        mic.suspend()
        unblock.signal()
        drain(mic)
        XCTAssertEqual(trace.events, ["prepare slow", "close slow"])
    }

    func testStalledDeviceReportsErrorWithoutWaitingForTheDriver() {
        let trace = Trace()
        let timeout = expectation(description: "startup deadline")
        let unblock = DispatchSemaphore(value: 0)
        let mic = Microphone(startupTimeout: 0.08) { id, queue in
            _ = unblock.wait(timeout: .now() + 2)
            return Device(id, queue, trace)
        }
        mic.start(deviceID: "slow", samples: { _ in XCTFail("Late capture") }) { message in
            XCTAssertTrue(message.contains("too long"))
            timeout.fulfill()
        }
        wait(for: [timeout], timeout: 1)
        mic.suspend()
        unblock.signal()
        drain(mic)
        XCTAssertEqual(trace.events, ["prepare slow", "close slow"])
    }
}
