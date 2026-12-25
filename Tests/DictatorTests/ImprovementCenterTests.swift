import XCTest
import DictatorCore
@testable import Dictator

@MainActor final class ImprovementCenterTests: XCTestCase {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let bundle = "example.notes"
    private let sample = "Inspect the D Z R library."
    private let context = LearningContext(bundle: "example.notes")
    private func start(_ configuration: (inout Preferences) -> Void = { _ in }) -> ImprovementCenter {
        var prefs = Preferences()
        prefs.improvement.intensity = .responsive
        configuration(&prefs)
        let center = ImprovementCenter()
        center.load(directory: folder, preferences: prefs)
        return center
    }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }
    private func queue(_ center: ImprovementCenter, raw: String? = nil) {
        let text = raw ?? sample
        center.delivered(.init(raw: text, final: text, options: .init(), bundle: bundle), bundle: bundle)
    }
    private func drain(_ center: ImprovementCenter) async throws {
        let end = ContinuousClock.now + .seconds(5)
        while center.pending != 0 && ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(25)) }
        XCTAssertEqual(center.pending, 0)
    }

    func testPauseResumeAndFutureRecognition() async throws {
        let center = start()
        queue(center)
        center.setActive(true)
        queue(center, raw: "The D Z R project works.")
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(center.pending, 2)
        XCTAssertEqual(center.ledger.totals.reviewed, 0)
        center.setActive(false)
        try await drain(center)
        XCTAssertEqual(center.ledger.totals.reviewed, 2)
        let value = try await Recognition.process("Check D Z R software.", settings: Preferences(), policy: .init(),
                                                  personalization: center.selection(for: bundle), bundle: bundle)
        guard case .text("Check DZR software.") = value.action else { return XCTFail("Learned acronym didn't reach recognition") }
        XCTAssertEqual(value.applied.count, 1)
        XCTAssertGreaterThan(value.supplementalBytes, 0)
        XCTAssertTrue(value.learnable)
        center.flush()
        let restored = start()
        XCTAssertEqual(restored.ledger.rules.map(\.id), center.ledger.rules.map(\.id))
        XCTAssertNotNil(restored.selection(for: bundle))
    }

    func testCapacityAndManualPriority() async throws {
        let center = start { $0.improvement.intensity = .light }
        center.setActive(true)
        for _ in 0..<40 { queue(center) }
        XCTAssertEqual(center.pending, 4)
        center.edit(UUID(), before: "Build Cloud Kitten.", after: "Build CloudKitten.", context: context,
                    applied: [], bundle: bundle, generation: center.generation)
        XCTAssertEqual(center.pending, 4)
        center.setActive(false)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(center.ledger.totals.confirmed, 1)
        XCTAssertEqual(center.ledger.totals.reviewed, 0)
        center.discard()
        center.flush()
    }

    func testDisableCancelsPending() async throws {
        let center = start()
        queue(center)
        var config = Preferences()
        config.improvement.background = false
        center.configure(config)
        try await Task.sleep(for: .milliseconds(320))
        XCTAssertEqual(center.pending, 0)
        XCTAssertEqual(center.ledger.totals.reviewed, 0)
        center.flush()
    }

    func testExclusionAppliesBothWays() async throws {
        let center = start { $0.improvement.excluded = [bundle] }
        queue(center)
        center.edit(UUID(), before: "D Z R", after: "DZR", context: context,
                    applied: [], bundle: bundle, generation: center.generation)
        XCTAssertEqual(center.pending, 0)
        XCTAssertEqual(center.ledger.totals.deliveries, 0)
        try center.update { try $0.add(.init(original: "Jonathon", replacement: "Jonathan")) }
        XCTAssertNil(center.selection(for: bundle))
        XCTAssertNotNil(center.selection(for: "other.example"))
        center.flush()
    }

    func testOptOutUpgradeDoesNotStartBackgroundLearning() async {
        var prefs = Preferences()
        prefs.learn = false
        XCTAssertFalse(prefs.improvement.background)
        let center = ImprovementCenter()
        center.load(directory: folder, preferences: prefs)
        queue(center)
        XCTAssertEqual(center.pending, 0)
        XCTAssertEqual(center.ledger.totals.deliveries, 0)
    }

    func testManualChangesInRecognition() async throws {
        let center = start()
        for _ in 0..<2 {
            center.beganObservation(bundle: bundle, generation: center.generation)
            center.edit(UUID(), before: "Call Jonathon.", after: "Call Jonathan.", context: context,
                        applied: [], bundle: bundle, generation: center.generation)
        }
        try await drain(center)
        XCTAssertEqual(center.ledger.totals.confirmed, 2)
        XCTAssertEqual(center.ledger.totals.observable, 2)
        let result = try await Recognition.process("Meet Jonathon at lunch.", settings: .init(), policy: .init(),
                                                    personalization: center.selection(for: bundle), bundle: bundle)
        guard case .text("Meet Jonathan at lunch.") = result.action else { return XCTFail("Future recognition unchanged") }
        XCTAssertEqual(result.applied.count, 1)
        center.flush()
    }

    func testDelayedObserverCancelled() async {
        let center = start()
        let old = center.generation
        center.discard()
        center.edit(UUID(), before: "D Z R", after: "DZR", context: context, applied: [], bundle: bundle, generation: old)
        center.beganObservation(bundle: bundle, generation: old)
        XCTAssertEqual(center.pending, 0)
        XCTAssertEqual(center.ledger.totals.observable, 0)
    }

    func testNewerSchemaDisablesWrites() async throws {
        let initial = start()
        initial.flush()
        let disk = LearningFile(directory: folder)
        let version = Data(#"{"schema":1000}"#.utf8)
        try version.write(to: disk.url)
        let center = start()
        XCTAssertFalse(center.operational)
        XCTAssertFalse(center.error.isEmpty)
        queue(center)
        center.flush()
        XCTAssertEqual(try Data(contentsOf: disk.url), version)
    }

    func testLegacyMigrationReopeningInterruption() async throws {
        let entry = LearnedCorrection(original: "Jonathon", replacement: "Jonathan", count: 3, review: .pending)
        let center = start { $0.learned = [entry] }
        XCTAssertEqual(center.ledger.rules.count, 1)
        let reopened = start { $0.learned = [entry] }
        XCTAssertEqual(reopened.ledger.rules.count, 1)
        XCTAssertEqual(reopened.ledger.rules.first?.status, .pending)
    }

    func testPermissionRevocationFlushesOnlyAggregateData() async throws {
        let center = start()
        queue(center)
        center.authorize(false)
        XCTAssertFalse(center.permits(bundle))
        XCTAssertEqual(center.pending, 0)
        center.flush()
        let raw = try String(contentsOf: LearningFile(directory: folder).url, encoding: .utf8)
        XCTAssertFalse(raw.contains("Inspect"))
        XCTAssertFalse(raw.contains("library"))
        XCTAssertFalse(raw.contains(bundle))
    }

    func testRecognizedCommandsAndLiteralNeverLearn() async throws {
        for phrase in ["New line.", "Literal text email Jonathon.", "Literal scratch that.", "Delete that."] {
            let result = try await Recognition.process(phrase, settings: .init(), policy: .init())
            XCTAssertFalse(result.learnable, phrase)
        }
    }
}


extension ImprovementCenterTests {
    func testResetOnEmptyLedgerStillInvalidatesQueuedObservations() async throws {
        let center = start()
        center.setActive(true)
        let generation = center.generation
        queue(center)
        center.edit(UUID(), before: "Meet Jonathon.", after: "Meet Jonathan.", context: context,
                    applied: [], bundle: bundle, generation: generation)
        XCTAssertEqual(center.pending, 2)
        XCTAssertTrue(center.ledger.rules.isEmpty)
        try center.update({ $0.resetVocabulary() }, allowUndo: false)
        XCTAssertGreaterThan(center.generation, generation)
        center.edit(UUID(), before: "Meet Jonathon.", after: "Meet Jonathan.", context: context,
                    applied: [], bundle: bundle, generation: generation)
        center.setActive(false)
        try await drain(center)
        XCTAssertTrue(center.ledger.rules.isEmpty)
        XCTAssertEqual(center.ledger.totals.reviewed, 0)
        XCTAssertEqual(center.ledger.totals.confirmed, 0)
        center.flush()
    }

    func testReplayWithoutFieldCannotApplyCurrentOrLegacyLearning() async throws {
        let center = start()
        try center.update { try $0.add(.init(original: "Jonathon", replacement: "Jonathan")) }
        var prefs = Preferences()
        prefs.learned = [.init(original: "Kayleen", replacement: "Kaylene", count: 3, review: .approved)]
        let raw = "Meet Jonathon and Kayleen."
        for allowed in [false, true] {
            let value = try await Recognition.process(raw, settings: prefs, policy: .init(),
                personalization: center.selection(for: bundle), bundle: bundle, canPersonalize: allowed)
            guard case .text(let text) = value.action else { return XCTFail("Expected dictation text") }
            XCTAssertEqual(text, allowed ? "Meet Jonathan and Kaylene." : raw)
            XCTAssertEqual(value.learnable, allowed)
            XCTAssertEqual(value.applied.count, allowed ? 1 : 0)
        }
        center.flush()
    }
}
