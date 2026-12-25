import Foundation
import SQLite3
import XCTest
@testable import DictatorCore

final class HistoryExpansionTests: XCTestCase {
    private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }
    private func sample(_ text: String, raw: String? = nil, daysAgo: Int = 0,
                        app: String = "com.example.one", speech: Double = 100, cleanup: Double = 3) -> Entry {
        Entry(date: Date().addingTimeInterval(-Double(daysAgo) * 86400), text: text, seconds: 2.5,
              activationMS: 33, recognitionMS: speech, cleanupMS: cleanup, insertionMS: 130, delivered: true,
              application: app, raw: raw,
              cues: [SpeechCue(offset: 0, length: 2, confidence: 0.33), SpeechCue(offset: 3, length: 5, pauseMS: 730)])
    }
    func testRetentionOffAndSingleDeleteKeepNoTranscriptDetails() throws {
        let url = try directory()
        let item = sample("UniqueFreshPhrase", raw: "Uh raw phrase 991162")
        do {
            let journal = try Journal(directory: url)
            try journal.append(item)
            try journal.append(sample("OlderPhrase", raw: "Uh raw details older", daysAgo: 8))
            try journal.setRetention(.week)
            let loaded = try XCTUnwrap(journal.history().first)
            XCTAssertEqual(try journal.history().count, 1)
            XCTAssertEqual(loaded.raw, item.raw)
            XCTAssertEqual(loaded.cues, item.cues)
            XCTAssertEqual(loaded.uncertainRanges, [NSRange(location: 0, length: 2)])
            try journal.remove(item.id)
            XCTAssertTrue(try journal.history().isEmpty)
            try journal.setRetention(.off)
            try journal.append(sample("UniqueTransientPhrase", raw: "Transient raw details"))
            XCTAssertTrue(try journal.history().isEmpty)
            XCTAssertEqual(try journal.stats().count, 3)
            try journal.setRetention(.month)
            try journal.append(sample("Latest"))
            XCTAssertEqual(try journal.history().map(\.text), ["Latest"])
        }
        let bytes = try Data(contentsOf: url.appendingPathComponent("Journal.sqlite"))
        for forbidden in ["UniqueFreshPhrase","OlderPhrase","UniqueTransientPhrase","raw details","raw phrase 991162"] {
            XCTAssertNil(bytes.range(of: Data(forbidden.utf8)))
        }
    }

    func testFirstSampleClockIsOptionalPrivateAndExpiresWithItsEntry() throws {
        let url = try directory()
        let journal = try Journal(directory: url)
        func timed(_ stamp: Double) -> Entry {
            Entry(text: "Timing", seconds: 2, activationMS: 49.7, recognitionMS: 57,
                  cleanupMS: 1, insertionMS: 69, delivered: true, firstSampleMS: stamp)
        }
        for invalid in [-0.001, 50, .infinity, .nan] { XCTAssertNil(timed(invalid).firstSampleMS) }
        let first = timed(32.1)
        try journal.append(first)
        try journal.append(sample("No hardware timestamp"))
        XCTAssertEqual(try journal.history().compactMap(\.firstSampleMS), [32.1])
        XCTAssertEqual(try Journal.timings(directory: url).compactMap(\.firstSampleMS), [32.1])
        try journal.remove(first.id)
        try journal.append(first) // A stale auxiliary row would violate the unique key.
        try journal.setRetention(.off)
        try journal.setRetention(.day)
        try journal.append(first)
        XCTAssertEqual(try Journal.timings(directory: url).count, 1)
    }

    func testEditorReceiptsAreOptionalValidatedAndRemovedWithHistory() throws {
        let url = try directory()
        let journal = try Journal(directory: url)
        func sample(_ receipt: Double?, delivered: Bool = true, hardware: Double? = nil) -> Entry {
            Entry(text: "Receipt", seconds: 2.7, activationMS: 45, recognitionMS: 80, cleanupMS: 2,
                  insertionMS: 84, delivered: delivered, firstSampleMS: hardware, confirmedMS: receipt)
        }
        for invalid in [83.9, -1, Double.nan, .infinity] { XCTAssertNil(sample(invalid).confirmedMS) }
        XCTAssertNil(sample(92.1, delivered: false).confirmedMS)
        let a = sample(99.2)
        let b = sample(108.7, hardware: 32.4)
        for entry in [a, b, sample(nil, hardware: 32.2), sample(nil)] { try journal.append(entry) }
        XCTAssertEqual(try journal.history().compactMap(\.confirmedMS).sorted(), [99.2, 108.7])
        XCTAssertEqual(try Journal.timings(directory: url).compactMap(\.confirmedMS).sorted(), [99.2, 108.7])
        XCTAssertEqual(try Journal.timings(directory: url).compactMap(\.firstSampleMS).sorted(), [32.2, 32.4])
        try journal.remove(a.id)
        try journal.append(a)
        try journal.setRetention(.off)
        try journal.setRetention(.week)
        try journal.append(b)
        XCTAssertEqual(try Journal.timings(directory: url).compactMap(\.confirmedMS), [108.7])
    }

    func testMonthlyUsageAndAppPrivacy() throws {
        let url = try directory()
        let journal = try Journal(directory: url)
        try journal.append(sample("A phrase", raw: "Um a phrase"))
        try journal.append(sample("Another short phrase", app: "com.example.two", speech: 200, cleanup: 7))
        let stats = try journal.stats()
        XCTAssertEqual(stats.applications.map(\.words), [3,2])
        XCTAssertEqual(stats.applications.map(\.count), [1,1])
        XCTAssertEqual(stats.recognitionMS, 150)
        XCTAssertEqual(stats.cleanupMS, 5)
        XCTAssertEqual(stats.month, 5)
        XCTAssertEqual(stats.monthly, [0,0,0,0,0,5])
        try journal.removeRaw()
        XCTAssertTrue(try journal.history().allSatisfy { $0.raw == nil && $0.cues.isEmpty })
        try journal.clearApplicationNames()
        XCTAssertTrue(try journal.history().allSatisfy { $0.application.isEmpty })
        XCTAssertEqual(try journal.stats().words, 5)
        XCTAssertEqual(try journal.stats().recognitionMS, 150)
        XCTAssertEqual(try journal.stats().cleanupMS, 5)
        XCTAssertTrue(try journal.stats().applications.isEmpty)
        let reopened = try Journal(directory: url)
        try reopened.append(sample("Reopened", speech: 300, cleanup: 8))
        XCTAssertEqual(try reopened.stats().recognitionMS, 200)
        XCTAssertEqual(try reopened.stats().cleanupMS, 6)
    }

    func testExistingSchemaMigratesOnceWithoutLosingEntries() throws {
        let url = try directory()
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open_v2(url.appendingPathComponent("Journal.sqlite").path, &db,
                                       SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil), SQLITE_OK)
        let legacy = """
        CREATE TABLE history (id TEXT PRIMARY KEY, created REAL NOT NULL, body TEXT NOT NULL,
            seconds REAL NOT NULL, activation REAL NOT NULL, recognition REAL NOT NULL,
            cleanup REAL NOT NULL, insertion REAL NOT NULL, delivered INTEGER NOT NULL);
        INSERT INTO history VALUES ('\(UUID().uuidString)',\(Date().timeIntervalSince1970),'Earlier entry',2,35,40,2,55,1);
        """
        XCTAssertEqual(sqlite3_exec(db, legacy, nil, nil, nil), SQLITE_OK)
        sqlite3_close_v2(db)
        let original = try Journal.timings(directory: url)
        XCTAssertEqual(original.count, 1)
        XCTAssertNil(original.first?.firstSampleMS)
        do {
            let journal = try Journal(directory: url)
            let old = try XCTUnwrap(journal.history().first)
            XCTAssertEqual(old.text, "Earlier entry")
            XCTAssertNil(old.raw)
            XCTAssertEqual(old.application, "")
            try journal.append(sample("New entry", speech: 60))
        }
        for _ in 0..<2 {
            let journal = try Journal(directory: url)
            XCTAssertEqual(try journal.history().count, 2)
            XCTAssertEqual(try journal.stats().recognitionMS, 50)
            XCTAssertEqual(try journal.stats().cleanupMS, 2.5)
        }
    }

    func testBogusUncertaintyCannotSplitASurrogateOrOverflow() {
        let value = Entry(text: "hello", seconds: 1, activationMS: 1, recognitionMS: 1, cleanupMS: 1,
                          insertionMS: 1, delivered: true, raw: "🧪 hi", cues: [
                            .init(offset: 1, length: 1, confidence: 0),
                            .init(offset: Int.max, length: 3, confidence: 0),
                            .init(offset: 0, length: Int.max, confidence: 0),
                            .init(offset: 3, length: 2, confidence: 0.35)])
        XCTAssertEqual(value.uncertainRanges, [NSRange(location: 3, length: 2)])
    }
}
