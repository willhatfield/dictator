import Foundation
import XCTest
@testable import DictatorCore

final class JournalTests: XCTestCase {
    private func temporaryDirectoryURL() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func entry(_ text: String, date: Date = Date(), ms: Double = 100, delivered: Bool = true) -> Entry {
        Entry(date: date, text: text, seconds: 1.25, activationMS: 24.5, recognitionMS: 42.5,
              cleanupMS: 1.5, insertionMS: ms, delivered: delivered)
    }

    func testEmptyAndOnlyUndelivered() throws {
        let journal = try Journal(directory: temporaryDirectoryURL())
        let empty = try journal.stats()
        XCTAssertEqual(empty.words, 0)
        XCTAssertEqual(empty.daily, Array(repeating: 0, count: 7))
        XCTAssertEqual(empty.weekly, Array(repeating: 0, count: 8))
        try journal.append(entry("Recover this.", delivered: false))
        let stats = try journal.stats()
        XCTAssertEqual(stats.count, 1)
        XCTAssertEqual(stats.words, 2)
        XCTAssertEqual(stats.meanMS, 0)
        XCTAssertEqual(stats.medianMS, 0)
        XCTAssertEqual(stats.p95MS, 0)
        XCTAssertFalse(try XCTUnwrap(journal.history().first).delivered)
    }

    func testReadOnlyTimingReportNeverCreatesOrModifiesJournal() throws {
        let dir = temporaryDirectoryURL()
        XCTAssertThrowsError(try Journal.timings(directory: dir))
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.path))
        let journal = try Journal(directory: dir)
        try journal.append(entry("Old", date: Date().addingTimeInterval(-31 * 86400), ms: 199))
        let checkpoint = Date().addingTimeInterval(-15)
        try journal.append(entry("First", date: checkpoint.addingTimeInterval(-5), ms: 100))
        try journal.append(entry("Second", date: checkpoint.addingTimeInterval(5), ms: 200, delivered: false))
        let file = dir.appendingPathComponent("Journal.sqlite")
        let before = try Data(contentsOf: file)
        XCTAssertEqual(try Journal.timings(directory: dir).map(\.insertionMS), [200, 100])
        XCTAssertEqual(try Journal.timings(directory: dir, last: 1).map(\.delivered), [false])
        XCTAssertEqual(try Journal.timings(directory: dir, since: checkpoint).map(\.insertionMS), [200])
        XCTAssertTrue(try Journal.timings(directory: dir, since: .distantFuture).isEmpty)
        XCTAssertEqual(try Data(contentsOf: file), before)
    }

    func testReopenOrderPrivacyAndLiteralText() throws {
        let dir = temporaryDirectoryURL()
        let message = entry("🧪 U+0394 ΔT '); DROP TABLE history; -- \u{0} kg/m³")
        do {
            let journal = try Journal(directory: dir)
            try journal.append(message)
            try journal.append(entry("Earlier", date: message.date.addingTimeInterval(-10)))
        }
        let journal = try Journal(directory: dir)
        let history = try journal.history()
        XCTAssertEqual(history.map(\.text), [message.text, "Earlier"])
        let first = try XCTUnwrap(history.first)
        XCTAssertEqual(first.id, message.id)
        XCTAssertEqual(first.date.timeIntervalSince1970, message.date.timeIntervalSince1970, accuracy: 0.0001)
        XCTAssertEqual(first.seconds, message.seconds)
        XCTAssertEqual(first.activationMS, message.activationMS)
        XCTAssertEqual(first.recognitionMS, message.recognitionMS)
        XCTAssertEqual(first.cleanupMS, message.cleanupMS)
        XCTAssertEqual(first.insertionMS, message.insertionMS)
        XCTAssertTrue(first.delivered)
        let attrs = try FileManager.default.attributesOfItem(atPath: dir.appendingPathComponent("Journal.sqlite").path)
        XCTAssertEqual(attrs[.posixPermissions] as? Int, 0o600)
    }

    func testAutomaticRetentionAndClearingRetainOnlyAggregates() throws {
        let dir = temporaryDirectoryURL()
        let now = Date()
        let old = "Expiring-unique-transcript-164813"
        let fresh = "Recent-unique-transcript-752463"
        do {
            let journal = try Journal(directory: dir)
            try journal.append(entry(old, date: now.addingTimeInterval(-30 * 86400), ms: 100))
            try journal.append(entry(fresh, date: now.addingTimeInterval(-29 * 86400), ms: 250))
            try journal.purge(now: now)
            XCTAssertEqual(try journal.history().map(\.text), [fresh])
            try journal.clearHistory()
        }
        let journal = try Journal(directory: dir)
        XCTAssertTrue(try journal.history().isEmpty)
        let stats = try journal.stats()
        XCTAssertEqual(stats.count, 2)
        XCTAssertEqual(stats.words, 2)
        XCTAssertEqual(stats.meanMS, 175)
        XCTAssertEqual(stats.medianMS, 175)
        XCTAssertEqual(stats.p95MS, 250)
        for url in try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
            let bytes = try Data(contentsOf: url)
            XCTAssertNil(bytes.range(of: Data(old.utf8)))
            XCTAssertNil(bytes.range(of: Data(fresh.utf8)))
        }
    }

    func testFailedAppendIsAtomicAndHistogramIgnoresUndelivered() throws {
        let journal = try Journal(directory: temporaryDirectoryURL())
        let duplicate = entry("one", ms: 20)
        try journal.append(duplicate)
        XCTAssertThrowsError(try journal.append(duplicate))
        for i in 1...19 { try journal.append(entry("two", ms: Double(i))) }
        try journal.append(entry("focus changed", ms: 950, delivered: false))
        let totals = try journal.stats()
        XCTAssertEqual(totals.count, 21)
        XCTAssertEqual(totals.seconds, 26.25)
        XCTAssertEqual(totals.meanMS, 10.5)
        XCTAssertEqual(totals.medianMS, 10.5)
        XCTAssertEqual(totals.p95MS, 19)
        try journal.append(entry("three", ms: 5))
        let odd = try journal.stats()
        XCTAssertEqual(odd.medianMS, 10)
        XCTAssertEqual(odd.p95MS, 19)
    }

    func testDailyAndWeeklyTotals() throws {
        let journal = try Journal(directory: temporaryDirectoryURL())
        let calendar = Calendar.current
        let now = Date()
        let previousWeek = try XCTUnwrap(calendar.date(byAdding: .day, value: -7, to: now))
        let previousDay = try XCTUnwrap(calendar.date(byAdding: .day, value: -1, to: now))
        try journal.append(entry("one two\nthree", date: now))
        try journal.append(entry("four", date: previousDay))
        try journal.append(entry("five six", date: previousWeek))
        let stats = try journal.stats()
        XCTAssertEqual(stats.today, 3)
        XCTAssertEqual(stats.words, 6)
        XCTAssertEqual(stats.daily, [0, 0, 0, 0, 0, 1, 3])
        let sameWeek = calendar.isDate(previousDay, equalTo: now, toGranularity: .weekOfYear)
        XCTAssertEqual(stats.week, sameWeek ? 4 : 3)
        XCTAssertEqual(stats.weekly, [0, 0, 0, 0, 0, 0, sameWeek ? 2 : 3, sameWeek ? 4 : 3])
    }
}

extension JournalTests {
    func testReplayScopeOnlyWhenEligibleAndRemovedWithSource() throws {
        func replay(_ field: FieldKind? = .notes, app: String = "example.notes",
                    raw: String? = "Check Jonathon.", snippet: Bool = false) -> Entry {
            Entry(text: "Check Jonathan.", seconds: 2, activationMS: 25, recognitionMS: 35,
                  cleanupMS: 2, insertionMS: 50, delivered: true, application: app, raw: raw,
                  snippet: snippet, replayField: field)
        }
        XCTAssertNil(replay(nil).replayField)
        XCTAssertNil(replay(.protected).replayField)
        XCTAssertNil(replay(.address).replayField)
        XCTAssertNil(replay(.source).replayField)
        XCTAssertNil(replay(app: "").replayField)
        XCTAssertNil(replay(app: "com.apple.Passwords").replayField)
        XCTAssertNil(replay(raw: nil).replayField)
        XCTAssertNil(replay(snippet: true).replayField)
        XCTAssertNil(replay().withoutRaw.replayField)

        let directory = temporaryDirectoryURL()
        let item = replay(.request)
        do {
            let first = try Journal(directory: directory)
            try first.append(item)
            try first.append(replay(nil))
        }
        let reopened = try Journal(directory: directory)
        let stored = try reopened.history()
        XCTAssertEqual(stored.count, 2)
        XCTAssertEqual(stored.first { $0.id == item.id }?.replayField, .request)
        XCTAssertNil(stored.first { $0.id != item.id }?.replayField)
        try reopened.removeRaw()
        XCTAssertTrue(try reopened.history().allSatisfy { $0.replayField == nil && $0.raw == nil })
        try reopened.append(replay())
        try reopened.clearApplicationNames()
        XCTAssertTrue(try reopened.history().allSatisfy { $0.replayField == nil && $0.application.isEmpty })
        try reopened.remove(item.id)
        try reopened.append(item)
        try reopened.purge(now: Date().addingTimeInterval(31 * 86_400))
        XCTAssertTrue(try reopened.history().isEmpty)
        // A stale replay row for this ID would make the new transaction fail.
        try reopened.append(item)
        XCTAssertEqual(try reopened.history().first?.replayField, .request)
    }
}
