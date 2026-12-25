import Foundation
import SQLite3

public enum HistoryRetention: Int, CaseIterable, Codable, Sendable {
    case off = 0, day = 1, week = 7, fortnight = 14, month = 30
    public var title: String { self == .off ? "Off" : rawValue == 1 ? "1 day" : "\(rawValue) days" }
    public func cutoff(now: Date) -> Date { now.addingTimeInterval(-Double(rawValue) * 86_400) }
}

public struct AppUsage: Sendable, Identifiable {
    public let id: String
    public let words, count: Int
    public let seconds: Double
}

public struct Entry: Identifiable, Sendable {
    public let id: UUID
    public let date: Date
    public let text: String
    public let seconds, activationMS, recognitionMS, cleanupMS, insertionMS: Double
    public let delivered: Bool
    public let firstSampleMS: Double?
    public let confirmedMS: Double?
    public let application: String
    public let snippet: Bool
    public let email: Bool
    /// Closed, optional field category only. Absence means a replay cannot
    /// establish the conditions under which learned inputs were permitted.
    public private(set) var replayField: FieldKind?
    public private(set) var raw: String?
    public private(set) var cues: [SpeechCue]

    public var withoutRaw: Self {
        var copy = self
        copy.raw = nil
        copy.replayField = nil
        copy.cues = []
        return copy
    }

    public var uncertainRanges: [NSRange] {
        guard let raw else { return [] }
        let source = raw as NSString
        let count = source.length
        return cues.compactMap { cue in
            guard cue.confidence >= 0, cue.confidence < 0.5, cue.length > 0,
                  cue.offset >= 0, cue.offset < count, cue.length <= count - cue.offset else { return nil }
            let range = NSRange(location: cue.offset, length: cue.length)
            guard source.rangeOfComposedCharacterSequence(at: cue.offset).location == cue.offset,
                  source.rangeOfComposedCharacterSequence(at: range.upperBound - 1).upperBound == range.upperBound
            else { return nil }
            return range
        }
    }

    public init(id: UUID = UUID(), date: Date = Date(), text: String, seconds: Double,
                activationMS: Double, recognitionMS: Double, cleanupMS: Double,
                insertionMS: Double, delivered: Bool, application: String = "", raw: String? = nil,
                cues: [SpeechCue] = [], snippet: Bool = false, email: Bool = false,
                firstSampleMS: Double? = nil, confirmedMS: Double? = nil,
                replayField: FieldKind? = nil) {
        if let replayField, replayField.allowsLearning, !application.isEmpty, raw != nil, !snippet,
           LearningContext(bundle: application, field: replayField).eligible {
            self.replayField = replayField
        }
        self.confirmedMS = confirmedMS.flatMap { delivered && $0.isFinite && $0 >= insertionMS ? $0 : nil }
        self.firstSampleMS = firstSampleMS.flatMap { $0.isFinite && $0 >= 0 && $0 <= activationMS ? $0 : nil }
        self.application = application
        self.raw = raw
        self.cues = raw == nil ? [] : cues
        self.snippet = snippet
        self.email = email
        self.id = id
        self.date = date
        self.text = text
        self.seconds = seconds
        self.activationMS = activationMS
        self.recognitionMS = recognitionMS
        self.cleanupMS = cleanupMS
        self.insertionMS = insertionMS
        self.delivered = delivered
    }
}

public struct Totals: Sendable {
    public fileprivate(set) var words = 0, count = 0
    public fileprivate(set) var seconds = 0.0, meanMS = 0.0, medianMS = 0.0, p95MS = 0.0
    public fileprivate(set) var daily = [Int](repeating: 0, count: 7)
    public fileprivate(set) var weekly = [Int](repeating: 0, count: 8)
    public fileprivate(set) var monthly = [Int](repeating: 0, count: 6)
    public fileprivate(set) var applications = [AppUsage]()
    public fileprivate(set) var recognitionMS = 0.0, cleanupMS = 0.0
    public var month: Int { monthly[5] }
    public var today: Int { daily[6] }
    public var week: Int { weekly[7] }
    public init() {}
}

/// The transcript, daily totals and anonymous latency histogram commit together.
/// The latter two contain no text, entry IDs or precise event timestamps.
public final class Journal: @unchecked Sendable {
    private let db: OpaquePointer
    private let lock = NSLock()
    private var retention: HistoryRetention

    private struct Failure: LocalizedError {
        let code: Int32
        var errorDescription: String? {
            "Local dictation history is unavailable (\(String(cString: sqlite3_errstr(code))))."
        }
    }

    public convenience init(directory: URL, retention: HistoryRetention = .month) throws {
        try self.init(directory: directory, readOnly: false, retention: retention)
    }

    private init(directory: URL, readOnly: Bool, retention: HistoryRetention = .month) throws {
        self.retention = retention
        let files = FileManager.default
        if !readOnly {
            try files.createDirectory(at: directory, withIntermediateDirectories: true,
                                      attributes: [.posixPermissions: 0o700])
        }
        // macOS uses symlinks for /var and /tmp. Resolve the parent so SQLite
        // can reject a symlink at the database itself with SQLITE_OPEN_NOFOLLOW.
        guard let parent = realpath(directory.path, nil) else { throw Failure(code: SQLITE_CANTOPEN) }
        defer { free(parent) }
        let path = String(cString: parent) + "/Journal.sqlite"
        var connection: OpaquePointer?
        let mode = readOnly ? SQLITE_OPEN_READONLY : (SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE)
        let flags = mode | SQLITE_OPEN_FULLMUTEX | SQLITE_OPEN_NOFOLLOW
        let status = sqlite3_open_v2(path, &connection, flags, nil)
        guard status == SQLITE_OK, let connection else {
            sqlite3_close_v2(connection)
            throw Failure(code: status)
        }
        db = connection
        sqlite3_busy_timeout(db, 1000)
        guard !readOnly else { return }
        try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
        try execute("""
            PRAGMA journal_mode = DELETE;
            PRAGMA secure_delete = ON;
            PRAGMA temp_store = MEMORY;
            CREATE TABLE IF NOT EXISTS history (
                id TEXT PRIMARY KEY, created REAL NOT NULL, body TEXT NOT NULL,
                seconds REAL NOT NULL, activation REAL NOT NULL, recognition REAL NOT NULL,
                cleanup REAL NOT NULL, insertion REAL NOT NULL, delivered INTEGER NOT NULL
            );
            CREATE INDEX IF NOT EXISTS history_created ON history(created);
            CREATE TABLE IF NOT EXISTS activity (
                day INTEGER PRIMARY KEY, words INTEGER NOT NULL, seconds REAL NOT NULL, total INTEGER NOT NULL
            );
            CREATE TABLE IF NOT EXISTS latency (
                ms REAL PRIMARY KEY, frequency INTEGER NOT NULL
            ) WITHOUT ROWID;
            BEGIN IMMEDIATE;
            CREATE TABLE IF NOT EXISTS details (
                id TEXT PRIMARY KEY, app TEXT NOT NULL, raw TEXT NOT NULL, cues TEXT NOT NULL,
                snippet INTEGER NOT NULL, email INTEGER NOT NULL
            ) WITHOUT ROWID;
            CREATE TRIGGER IF NOT EXISTS delete_details AFTER DELETE ON history BEGIN
                DELETE FROM details WHERE id=OLD.id;
            END;
            CREATE TABLE IF NOT EXISTS replay_scope (
                id TEXT PRIMARY KEY, field TEXT NOT NULL
            ) WITHOUT ROWID;
            CREATE TRIGGER IF NOT EXISTS delete_replay_scope AFTER DELETE ON history BEGIN
                DELETE FROM replay_scope WHERE id=OLD.id;
            END;
            CREATE TRIGGER IF NOT EXISTS remove_replay_scope AFTER UPDATE OF app,raw ON details
            WHEN NEW.app='' OR NEW.raw='' BEGIN
                DELETE FROM replay_scope WHERE id=OLD.id;
            END;
            CREATE TABLE IF NOT EXISTS event_timing (
                id TEXT PRIMARY KEY, sample_ms REAL, confirmed_ms REAL
            ) WITHOUT ROWID;
            CREATE TRIGGER IF NOT EXISTS delete_event_timing AFTER DELETE ON history BEGIN
                DELETE FROM event_timing WHERE id=OLD.id;
            END;
            CREATE TABLE IF NOT EXISTS performance (
                app TEXT PRIMARY KEY, words INTEGER NOT NULL, seconds REAL NOT NULL, total INTEGER NOT NULL,
                recognition REAL NOT NULL, cleanup REAL NOT NULL
            ) WITHOUT ROWID;
            INSERT OR IGNORE INTO performance
                SELECT '', 0, 0, COUNT(*), COALESCE(SUM(recognition),0), COALESCE(SUM(cleanup),0) FROM history;
            COMMIT;
            """)
        try purge()
    }

    deinit { sqlite3_close_v2(db) }

    /// The benchmark cannot access transcripts through this projection or
    /// change permissions, prune history or migrate the database.
    public struct Timing: Sendable {
        public let seconds, activationMS, recognitionMS, cleanupMS, insertionMS: Double
        public let delivered: Bool
        public let firstSampleMS: Double?
        public let confirmedMS: Double?
    }

    public static func timings(directory: URL, last: Int? = nil, since: Date? = nil) throws -> [Timing] {
        let reader = try Journal(directory: directory, readOnly: true)
        let lowerBound = max(Date().timeIntervalSince1970 - 30 * 86400, since?.timeIntervalSince1970 ?? 0)
        // Read older journals without modifying them or inventing old timestamps.
        var hasTiming = false
        try reader.statement("SELECT 1 FROM sqlite_master WHERE type='table' AND name='event_timing'") { _ in
            hasTiming = true
        }
        let join = hasTiming ? "LEFT JOIN event_timing t ON t.id=h.id" : ""
        let sample = hasTiming ? "t.sample_ms, t.confirmed_ms" : "NULL, NULL"
        var rows = [Timing]()
        try reader.statement("""
            SELECT seconds, activation, recognition, cleanup, insertion, delivered, \(sample)
            FROM history h \(join) WHERE created > ? ORDER BY created DESC, h.rowid DESC LIMIT ?
            """, [.number(lowerBound), .integer(last ?? -1)]) { row in
            rows.append(Timing(seconds: sqlite3_column_double(row, 0), activationMS: sqlite3_column_double(row, 1),
                               recognitionMS: sqlite3_column_double(row, 2), cleanupMS: sqlite3_column_double(row, 3),
                               insertionMS: sqlite3_column_double(row, 4), delivered: sqlite3_column_int(row, 5) == 1,
                               firstSampleMS: sqlite3_column_type(row, 6) == SQLITE_NULL ? nil : sqlite3_column_double(row, 6),
                               confirmedMS: sqlite3_column_type(row, 7) == SQLITE_NULL ? nil : sqlite3_column_double(row, 7)))
        }
        return rows
    }

    public func append(_ item: Entry) throws {
        let words = item.text.split(whereSeparator: \.isWhitespace).count
        let day = Self.dayKey(item.date)
        try lock.withLock {
            try execute("BEGIN IMMEDIATE")
            do {
                if retention != .off {
                    try statement("INSERT INTO history VALUES(?,?,?,?,?,?,?,?,?)", [
                        .text(item.id.uuidString), .number(item.date.timeIntervalSince1970), .text(item.text),
                        .number(item.seconds), .number(item.activationMS), .number(item.recognitionMS),
                        .number(item.cleanupMS), .number(item.insertionMS), .integer(item.delivered ? 1 : 0)
                    ])
                    if item.firstSampleMS != nil || item.confirmedMS != nil {
                        try statement("INSERT INTO event_timing VALUES(?,?,?)", [
                            .text(item.id.uuidString), item.firstSampleMS.map(Value.number) ?? .null,
                            item.confirmedMS.map(Value.number) ?? .null
                        ])
                    }
                    if let replayField = item.replayField {
                        try statement("INSERT INTO replay_scope VALUES(?,?)", [
                            .text(item.id.uuidString), .text(replayField.rawValue)
                        ])
                    }
                    let retained = item.cues.filter { $0.pauseMS >= 650 || $0.confidence < 0.5 }
                    let cues = retained.isEmpty ? "" : String(decoding: try JSONEncoder().encode(retained), as: UTF8.self)
                    try statement("INSERT INTO details VALUES(?,?,?,?,?,?)", [
                        .text(item.id.uuidString), .text(item.application), .text(item.raw ?? ""), .text(cues),
                        .integer(item.snippet ? 1 : 0), .integer(item.email ? 1 : 0)
                    ])
                }
                try statement("""
                    INSERT INTO performance VALUES(?,?,?,1,?,?)
                    ON CONFLICT(app) DO UPDATE SET
                    words=words+excluded.words, seconds=seconds+excluded.seconds, total=total+1,
                    recognition=recognition+excluded.recognition, cleanup=cleanup+excluded.cleanup
                    """, [.text(item.application), .integer(words), .number(item.seconds),
                          .number(item.recognitionMS), .number(item.cleanupMS)])
                try statement("""
                    INSERT INTO activity VALUES(?,?,?,1)
                    ON CONFLICT(day) DO UPDATE SET
                    words=words+excluded.words, seconds=seconds+excluded.seconds, total=total+1
                    """, [.integer(day), .integer(words), .number(item.seconds)])
                if item.delivered {
                    try statement("""
                        INSERT INTO latency VALUES(?,1)
                        ON CONFLICT(ms) DO UPDATE SET frequency=frequency+1
                        """, [.number(item.insertionMS)])
                }
                try execute("COMMIT")
            } catch {
                try? execute("ROLLBACK")
                throw error
            }
        }
    }

    public func setRetention(_ value: HistoryRetention, now: Date = Date()) throws {
        try lock.withLock {
            try purgeLocked(value, now: now)
            retention = value
        }
    }

    private func purgeLocked(_ policy: HistoryRetention, now: Date) throws {
        if policy == .off { try execute("DELETE FROM history") }
        else {
            try statement("DELETE FROM history WHERE created <= ?", [.number(policy.cutoff(now: now).timeIntervalSince1970)])
        }
    }

    public func purge(now: Date = Date()) throws {
        try lock.withLock { try purgeLocked(retention, now: now) }
    }

    public func remove(_ id: UUID) throws {
        try lock.withLock { try statement("DELETE FROM history WHERE id=?", [.text(id.uuidString)]) }
    }

    public func removeRaw() throws {
        try lock.withLock { try execute("UPDATE details SET raw='', cues='' WHERE raw<>'' OR cues<>''") }
    }

    public func clearApplicationNames() throws {
        try lock.withLock {
            try execute("BEGIN IMMEDIATE")
            do {
                try execute("""
                    UPDATE details SET app='' WHERE app<>'';
                    UPDATE performance SET
                      recognition=(SELECT COALESCE(SUM(recognition),0) FROM performance),
                      cleanup=(SELECT COALESCE(SUM(cleanup),0) FROM performance),
                      total=(SELECT COALESCE(SUM(total),0) FROM performance) WHERE app='';
                    DELETE FROM performance WHERE app<>'';
                    COMMIT;
                    """)
            } catch { try? execute("ROLLBACK"); throw error }
        }
    }

    public func clearHistory() throws {
        try lock.withLock { try execute("DELETE FROM history") }
    }

    public func history() throws -> [Entry] {
        try purge()
        return try lock.withLock {
            var entries: [Entry] = []
            try statement("""
                SELECT h.id,h.created,h.body,h.seconds,h.activation,h.recognition,h.cleanup,h.insertion,h.delivered,
                       COALESCE(d.app,''),COALESCE(d.raw,''),COALESCE(d.cues,''),d.snippet,d.email,t.sample_ms,t.confirmed_ms,COALESCE(s.field,'')
                FROM history h LEFT JOIN details d ON h.id=d.id
                LEFT JOIN replay_scope s ON s.id=h.id
                LEFT JOIN event_timing t ON t.id=h.id ORDER BY h.created DESC, h.rowid DESC
                """) { row in
                guard let id = UUID(uuidString: Self.string(row, 0)) else { throw Failure(code: SQLITE_CORRUPT) }
                let raw = Self.string(row, 10)
                let cueJSON = Self.string(row, 11)
                let cues = cueJSON.isEmpty ? [] : (try? JSONDecoder().decode([SpeechCue].self, from: Data(cueJSON.utf8))) ?? []
                entries.append(Entry(id: id, date: Date(timeIntervalSince1970: sqlite3_column_double(row, 1)),
                                     text: Self.string(row, 2), seconds: sqlite3_column_double(row, 3),
                                     activationMS: sqlite3_column_double(row, 4), recognitionMS: sqlite3_column_double(row, 5),
                                     cleanupMS: sqlite3_column_double(row, 6), insertionMS: sqlite3_column_double(row, 7),
                                     delivered: sqlite3_column_int(row, 8) == 1, application: Self.string(row, 9),
                                     raw: raw.isEmpty ? nil : raw, cues: cues,
                                     snippet: sqlite3_column_int(row, 12) == 1, email: sqlite3_column_int(row, 13) == 1,
                                     firstSampleMS: sqlite3_column_type(row, 14) == SQLITE_NULL ? nil : sqlite3_column_double(row, 14),
                                     confirmedMS: sqlite3_column_type(row, 15) == SQLITE_NULL ? nil : sqlite3_column_double(row, 15),
                                     replayField: FieldKind(rawValue: Self.string(row, 16))))
            }
            return entries
        }
    }

    public func stats() throws -> Totals {
        try lock.withLock {
            var result = Totals()
            var days: [Int: Int] = [:]
            try statement("SELECT day,words,seconds,total FROM activity") { row in
                let words = Int(sqlite3_column_int64(row, 1))
                days[Int(sqlite3_column_int64(row, 0))] = words
                result.words += words
                result.seconds += sqlite3_column_double(row, 2)
                result.count += Int(sqlite3_column_int64(row, 3))
            }
            let calendar = Calendar.current
            let today = calendar.startOfDay(for: Date())
            let start = calendar.dateInterval(of: .weekOfYear, for: today)?.start ?? today
            func words(_ delta: Int, from anchor: Date) -> Int {
                guard let date = calendar.date(byAdding: .day, value: delta, to: anchor) else { return 0 }
                return days[Self.dayKey(date)] ?? 0
            }
            result.daily = (-6...0).map { words($0, from: today) }
            result.weekly = (-7...0).map { week in
                (0..<7).reduce(0) { $0 + words(week * 7 + $1, from: start) }
            }

            let first = calendar.dateInterval(of: .month, for: today)?.start ?? today
            var months: [Int: Int] = [:]
            for (day, total) in days { months[day / 100, default: 0] += total }
            result.monthly = (-5...0).map { offset in
                guard let month = calendar.date(byAdding: .month, value: offset, to: first) else { return 0 }
                return months[Self.dayKey(month) / 100] ?? 0
            }
            var samples = 0
            try statement("SELECT app,words,seconds,total,recognition,cleanup FROM performance ORDER BY words DESC,app") { row in
                let id = Self.string(row, 0)
                let total = Int(sqlite3_column_int64(row, 3))
                samples += total
                result.recognitionMS += sqlite3_column_double(row, 4)
                result.cleanupMS += sqlite3_column_double(row, 5)
                if !id.isEmpty {
                    result.applications.append(AppUsage(id: id, words: Int(sqlite3_column_int64(row, 1)),
                                                        count: total, seconds: sqlite3_column_double(row, 2)))
                }
            }
            if samples > 0 {
                result.recognitionMS /= Double(samples)
                result.cleanupMS /= Double(samples)
            }
            var n = 0
            try statement("SELECT SUM(frequency),SUM(frequency*ms) FROM latency") { row in
                n = Int(sqlite3_column_int64(row, 0))
                if n > 0 { result.meanMS = sqlite3_column_double(row, 1) / Double(n) }
            }
            guard n > 0 else { return result }
            let low = (n - 1) / 2, high = n / 2, p95 = Int(ceil(Double(n) * 0.95)) - 1
            var index = 0
            try statement("SELECT ms,frequency FROM latency ORDER BY ms") { row in
                let ms = sqlite3_column_double(row, 0)
                let next = index + Int(sqlite3_column_int64(row, 1))
                if (index..<next).contains(low) { result.medianMS += ms / 2 }
                if (index..<next).contains(high) { result.medianMS += ms / 2 }
                if (index..<next).contains(p95) { result.p95MS = ms }
                index = next
            }
            return result
        }
    }

    // A local civil date key avoids dividing by 86400 on a daylight-saving boundary.
    private static func dayKey(_ date: Date) -> Int {
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
        return (parts.year ?? 0) * 10000 + (parts.month ?? 0) * 100 + (parts.day ?? 0)
    }

    private static func string(_ row: OpaquePointer, _ index: Int32) -> String {
        let bytes = sqlite3_column_text(row, index)
        let count = Int(sqlite3_column_bytes(row, index))
        return String(decoding: UnsafeBufferPointer(start: bytes, count: count), as: UTF8.self)
    }

    private enum Value {
        case text(String), number(Double), integer(Int), null
    }

    private func execute(_ sql: String) throws {
        let status = sqlite3_exec(db, sql, nil, nil, nil)
        if status != SQLITE_OK { throw Failure(code: status) }
    }

    private func statement(_ sql: String, _ values: [Value] = [],
                           read: (OpaquePointer) throws -> Void = { _ in }) throws {
        var prepared: OpaquePointer?
        let status = sqlite3_prepare_v2(db, sql, -1, &prepared, nil)
        guard status == SQLITE_OK, let prepared else { throw Failure(code: status) }
        defer { sqlite3_finalize(prepared) }
        for (offset, value) in values.enumerated() {
            let index = Int32(offset + 1)
            let code: Int32
            switch value {
            case .null:
                code = sqlite3_bind_null(prepared, index)
            case .text(let text):
                guard let count = Int32(exactly: text.utf8.count) else { throw Failure(code: SQLITE_TOOBIG) }
                let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
                code = sqlite3_bind_text(prepared, index, text, count, transient)
            case .number(let number):
                code = sqlite3_bind_double(prepared, index, number)
            case .integer(let integer):
                code = sqlite3_bind_int64(prepared, index, Int64(integer))
            }
            guard code == SQLITE_OK else { throw Failure(code: code) }
        }
        while true {
            let code = sqlite3_step(prepared)
            switch code {
            case SQLITE_ROW: try read(prepared)
            case SQLITE_DONE: return
            default: throw Failure(code: code)
            }
        }
    }
}
