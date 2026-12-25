import XCTest
import DictatorCore
@testable import Dictator

final class RecoveryTests: XCTestCase {
    private final class FakeOutput: VolumeDevice {
        var device = OutputRoute(object: 17, uid: "original")
        var level: Float = 0.6
        var writable = true
        var writes = [Float]()
        func current() -> OutputRoute? { device }
        func read(_ route: OutputRoute) -> Float? { route == device ? level : nil }
        func set(_ value: Float, on route: OutputRoute) -> Bool {
            guard writable, route == device else { return false }
            writes.append(value)
            level = value
            return true
        }
    }
    func testVolumeRestorationNeverOverwritesManualOrRouteChanges() {
        let device = FakeOutput()
        let session = VolumeSession(output: device)
        session.begin()
        session.begin()
        XCTAssertEqual(device.level, 0.21, accuracy: 0.0001)
        session.end()
        session.end()
        XCTAssertEqual(device.level, 0.6)
        XCTAssertEqual(device.writes.count, 2)
        session.begin()
        device.level = 0.42
        session.end()
        XCTAssertEqual(device.level, 0.42)
        session.begin()
        device.device = OutputRoute(object: 17, uid: "new driver reused the ID")
        let count = device.writes.count
        session.end()
        XCTAssertEqual(device.writes.count, count)
        device.writable = false
        session.begin()
        session.end()
        XCTAssertEqual(device.writes.count, count)
        device.writable = true
        device.level = 0
        session.begin()
        session.end()
        XCTAssertEqual(device.level, 0)
    }

    @MainActor func testRecoveryBoundToTimeAndDestination() async throws {
        let cache = TakeRecovery()
        let take = Take(pcm: [0.2], prefix: "Hello", activation: 20, seconds: 1.2, previewMS: 10)
        func retain(_ mode: RecoveryMode, interrupted: Bool = false, lifetime: Duration = .seconds(1)) -> Bool {
            cache.store(take, id: UUID(), bundle: "mail", email: true, interrupted: interrupted,
                        mode: mode, lifetime: lifetime)
        }
        XCTAssertFalse(retain(.off, interrupted: true))
        XCTAssertFalse(retain(.interrupted))
        XCTAssertTrue(retain(.interrupted, interrupted: true))
        XCTAssertNil(try cache.reservation(in: "mail"))
        cache.toggleResume()
        XCTAssertThrowsError(try cache.reservation(in: "chat"))
        XCTAssertNotNil(cache.item)
        let firstTap = try XCTUnwrap(cache.reservation(in: "mail"))
        XCTAssertEqual(firstTap.take.prefix, take.prefix)
        XCTAssertTrue(cache.armed)
        cache.consume(nil)
        cache.consume(UUID())
        let secondTap = try XCTUnwrap(cache.reservation(in: "mail"))
        XCTAssertEqual(secondTap.id, firstTap.id)
        cache.consume(secondTap.id)
        XCTAssertNil(cache.item)
        XCTAssertTrue(retain(.latest))
        cache.toggleResume()
        XCTAssertFalse(cache.armed)
        XCTAssertTrue(retain(.latest, lifetime: .milliseconds(20)))
        try await Task.sleep(for: .milliseconds(70))
        XCTAssertNil(cache.item)
        XCTAssertNil(cache.text)
    }

    @MainActor func testRetryDoesNotExecuteSpokenCommands() async throws {
        let retry = TakeRecovery()
        let take = Take(pcm: [], prefix: "Delete that.", activation: 30, seconds: 2.1, previewMS: 1)
        XCTAssertTrue(retry.store(take, id: UUID(), bundle: "com.example", email: false,
                                  interrupted: false, mode: .latest))
        let engine = SpeechEngine(executable: URL(fileURLWithPath: "/nonexistent/DictatorASR"))
        retry.retry(engine: engine, settings: Preferences())
        for _ in 0..<100 where retry.retrying { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertEqual(retry.text, "Delete that.")
        retry.discard()
        XCTAssertNil(retry.text)
        XCTAssertNil(retry.item)
    }
}

extension RecoveryTests {
    @MainActor func testRestrictedInterruptedAudioCannotRegainPermissionByResuming() async throws {
        let bundle = "example.notes"
        let cache = TakeRecovery()
        let take = Take(pcm: [0.2], prefix: "Example", activation: 20, seconds: 1.2, previewMS: 10)
        let engine = SpeechEngine(executable: URL(fileURLWithPath: "/nonexistent/DictatorASR"))
        for field: FieldKind? in [nil, .protected, .source, .address, .search, .notes] {
            XCTAssertTrue(cache.store(take, id: UUID(), bundle: bundle, email: false, interrupted: true,
                                      mode: .interrupted, replayField: field))
            XCTAssertEqual(cache.item?.replayField, field == .notes ? .notes : nil)
            cache.toggleResume()
            let reserved = try XCTUnwrap(cache.reservation(in: bundle))
            XCTAssertEqual(reserved.take.canPersonalize, field == .notes)
            let recording = Recording(engine: engine, resuming: reserved.take)
            let finished = await recording.finish()
            XCTAssertEqual(finished.canPersonalize, field == .notes)
            cache.discard()
        }
        var restricted = take
        restricted.canPersonalize = false
        XCTAssertTrue(cache.store(restricted, id: UUID(), bundle: bundle, email: false, interrupted: true,
                                  mode: .interrupted, replayField: .notes))
        XCTAssertNil(cache.item?.replayField)
        cache.discard()
    }
}

extension RecoveryTests {
    func testRestrictedTakeProtectsItselfEvenWithDefaultRecognizerFlags() async throws {
        let engine = SpeechEngine(executable: URL(fileURLWithPath: "/nonexistent/DictatorASR"))
        let take = Take(pcm: [], prefix: "Find Jonathon.", activation: 15, seconds: 1, previewMS: 1, canPersonalize: false)
        var data = LearningLedger()
        _ = try data.add(.init(original: "Jonathon", replacement: "Jonathan"))
        let result = try await engine.recognize(take, id: UUID(), settings: .init(), email: false,
                                                personalization: PersonalizationIndex(rules: data.rules), bundle: "example.notes")
        guard case .text("Find Jonathon.") = result.action else { return XCTFail("A restricted resume was personalized") }
        XCTAssertFalse(result.learnable)
        XCTAssertTrue(result.applied.isEmpty)
    }
}
