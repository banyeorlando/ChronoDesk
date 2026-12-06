import Foundation
import SQLite3

public protocol EventStoreProtocol: AnyObject {
    func append(_ event: WorkEvent) throws
    func lastEvent() throws -> WorkEvent?
    func events(from: Date, through: Date) throws -> [WorkEvent]
    func metadata(_ key: String) throws -> String?
    func setMetadata(_ key: String, value: String) throws
    func override(for date: String) throws -> DayOverride?
    func overrides(from: String, through: String) throws -> [String: DayOverride]
    func setOverride(_ date: String, override: DayOverride?) throws
    func setOverrideAndRestoreDay(_ date: String, override: DayOverride?) throws
    func suppressedDays(from: String, through: String) throws -> Set<String>
    func suppressDayAndClearOverride(_ date: String) throws
    func restoreAutomaticStats(_ date: String) throws
    func restoreDayState(_ date: String, override: DayOverride?, suppressed: Bool) throws
    func setWorkConfirmation(_ date: String, confirmed: Bool, override: DayOverride?) throws
}

public extension EventStoreProtocol {
    func setWorkConfirmation(_ date: String, confirmed: Bool, override: DayOverride?) throws {
        if let override { try setOverride(date, override: override) }
        try setMetadata(WorkConfirmation.metadataKey(for: date), value: confirmed ? "true" : "false")
    }

    func restoreDayState(_ date: String, override: DayOverride?, suppressed: Bool) throws {
        if suppressed {
            try suppressDayAndClearOverride(date)
            try setOverride(date, override: override)
        } else {
            try setOverrideAndRestoreDay(date, override: override)
        }
    }
}

public enum SQLiteStoreError: Error, LocalizedError, CustomStringConvertible {
    case open(String)
    case statement(String)
    case execution(String)
    case invalidEventType(String)

    public var description: String {
        switch self {
        case .open(let message), .statement(let message), .execution(let message): return message
        case .invalidEventType(let value): return "Invalid event type: \(value)"
        }
    }

    public var errorDescription: String? { description }
}

public final class SQLiteEventStore: EventStoreProtocol, @unchecked Sendable {
    private var database: OpaquePointer?
    private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    public init(path: String) throws {
        let directory = URL(fileURLWithPath: path).deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        guard sqlite3_open(path, &database) == SQLITE_OK else {
            throw SQLiteStoreError.open("Unable to open database at \(path)")
        }
        try execute("PRAGMA journal_mode = WAL")
        try execute("""
            CREATE TABLE IF NOT EXISTS events (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              ts INTEGER NOT NULL,
              type TEXT NOT NULL,
              source TEXT NOT NULL
            );
            CREATE INDEX IF NOT EXISTS idx_events_ts ON events(ts);
            CREATE TABLE IF NOT EXISTS meta (
              key TEXT PRIMARY KEY,
              value TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS day_overrides (
              date TEXT PRIMARY KEY,
              start_ts INTEGER,
              end_ts INTEGER
            );
            CREATE TABLE IF NOT EXISTS suppressed_days (
              date TEXT PRIMARY KEY
            );
            """)
    }

    deinit {
        close()
    }

    public func close() {
        guard let database else { return }
        sqlite3_close_v2(database)
        self.database = nil
    }

    /// Creates a consistent snapshot, including committed changes still in the WAL.
    /// The destination must be a new file so an earlier backup is never overwritten.
    public func backup(to url: URL) throws {
        guard let database else { throw SQLiteStoreError.open("数据库已关闭") }
        try SQLiteDatabaseBackup.backup(database, to: url)
    }

    /// Validates a private snapshot before atomically restoring the open connection.
    public func restore(from url: URL) throws {
        guard let database else { throw SQLiteStoreError.open("数据库已关闭") }
        try SQLiteDatabaseBackup.restore(database, from: url)
    }

    public func append(_ event: WorkEvent) throws {
        let statement = try prepare("INSERT INTO events (ts, type, source) VALUES (?, ?, ?)")
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_int64(statement, 1, milliseconds(event.timestamp))
        bind(event.kind.rawValue, to: statement, at: 2)
        bind(event.source, to: statement, at: 3)
        try stepDone(statement)
    }

    public func lastEvent() throws -> WorkEvent? {
        let statement = try prepare(
            "SELECT ts, type, source, id FROM events ORDER BY id DESC LIMIT 1"
        )
        defer { sqlite3_finalize(statement) }
        guard try stepRow(statement) else { return nil }
        return try readEvent(statement)
    }

    public func events(from: Date, through: Date) throws -> [WorkEvent] {
        guard from <= through else { return [] }
        // Include intervening sequence entries even when a clock adjustment put
        // their timestamps outside the window. They still close earlier sessions.
        let statement = try prepare("""
            WITH bounds AS (
              SELECT
                (SELECT MIN(id) FROM events WHERE ts >= ? AND ts <= ?) AS first_id,
                (SELECT MAX(id) FROM events WHERE ts <= ?) AS last_id
            ), context AS (
              SELECT CASE WHEN first_id IS NOT NULL THEN
                (SELECT MAX(id) FROM events WHERE id < bounds.first_id)
              ELSE
                (SELECT MAX(id) FROM events WHERE ts < ? AND ts <= ?)
              END AS context_id FROM bounds
            )
            SELECT ts, type, source, id FROM events, bounds, context
            WHERE id BETWEEN COALESCE(context_id, first_id) AND COALESCE(last_id, context_id)
            ORDER BY id ASC
            """)
        defer { sqlite3_finalize(statement) }
        let lower = milliseconds(from)
        sqlite3_bind_int64(statement, 1, lower)
        sqlite3_bind_int64(statement, 2, milliseconds(through))
        sqlite3_bind_int64(statement, 3, milliseconds(through))
        sqlite3_bind_int64(statement, 4, lower)
        sqlite3_bind_int64(statement, 5, milliseconds(through))
        var output: [WorkEvent] = []
        while try stepRow(statement) {
            output.append(try readEvent(statement))
        }
        return output
    }

    public func metadata(_ key: String) throws -> String? {
        let statement = try prepare("SELECT value FROM meta WHERE key = ?")
        defer { sqlite3_finalize(statement) }
        bind(key, to: statement, at: 1)
        guard try stepRow(statement) else { return nil }
        return String(cString: sqlite3_column_text(statement, 0))
    }

    public func setMetadata(_ key: String, value: String) throws {
        let statement = try prepare("""
            INSERT INTO meta (key, value) VALUES (?, ?)
            ON CONFLICT(key) DO UPDATE SET value = excluded.value
            """)
        defer { sqlite3_finalize(statement) }
        bind(key, to: statement, at: 1)
        bind(value, to: statement, at: 2)
        try stepDone(statement)
    }

    public func override(for date: String) throws -> DayOverride? {
        let statement = try prepare(
            "SELECT start_ts, end_ts FROM day_overrides WHERE date = ?"
        )
        defer { sqlite3_finalize(statement) }
        bind(date, to: statement, at: 1)
        guard try stepRow(statement) else { return nil }
        return DayOverride(
            start: optionalDate(statement, column: 0),
            end: optionalDate(statement, column: 1)
        )
    }

    public func overrides(from: String, through: String) throws -> [String: DayOverride] {
        let statement = try prepare("""
            SELECT date, start_ts, end_ts FROM day_overrides
            WHERE date >= ? AND date <= ? ORDER BY date ASC
            """)
        defer { sqlite3_finalize(statement) }
        bind(from, to: statement, at: 1)
        bind(through, to: statement, at: 2)
        var output: [String: DayOverride] = [:]
        while try stepRow(statement) {
            let date = String(cString: sqlite3_column_text(statement, 0))
            output[date] = DayOverride(
                start: optionalDate(statement, column: 1),
                end: optionalDate(statement, column: 2)
            )
        }
        return output
    }

    public func setOverride(_ date: String, override: DayOverride?) throws {
        guard let override, override.start != nil || override.end != nil else {
            let statement = try prepare("DELETE FROM day_overrides WHERE date = ?")
            defer { sqlite3_finalize(statement) }
            bind(date, to: statement, at: 1)
            try stepDone(statement)
            return
        }
        let statement = try prepare("""
            INSERT INTO day_overrides (date, start_ts, end_ts) VALUES (?, ?, ?)
            ON CONFLICT(date) DO UPDATE SET
              start_ts = excluded.start_ts,
              end_ts = excluded.end_ts
            """)
        defer { sqlite3_finalize(statement) }
        bind(date, to: statement, at: 1)
        bind(override.start, to: statement, at: 2)
        bind(override.end, to: statement, at: 3)
        try stepDone(statement)
    }

    public func suppressedDays(from: String, through: String) throws -> Set<String> {
        let statement = try prepare("""
            SELECT date FROM suppressed_days
            WHERE date >= ? AND date <= ? ORDER BY date ASC
            """)
        defer { sqlite3_finalize(statement) }
        bind(from, to: statement, at: 1)
        bind(through, to: statement, at: 2)
        var output = Set<String>()
        while try stepRow(statement) {
            output.insert(String(cString: sqlite3_column_text(statement, 0)))
        }
        return output
    }

    public func setOverrideAndRestoreDay(_ date: String, override: DayOverride?) throws {
        try transaction {
            try setOverride(date, override: override)
            let statement = try prepare("DELETE FROM suppressed_days WHERE date = ?")
            defer { sqlite3_finalize(statement) }
            bind(date, to: statement, at: 1)
            try stepDone(statement)
        }
    }

    public func suppressDayAndClearOverride(_ date: String) throws {
        try transaction {
            try deleteOverride(date)
            let statement = try prepare("INSERT OR IGNORE INTO suppressed_days (date) VALUES (?)")
            defer { sqlite3_finalize(statement) }
            bind(date, to: statement, at: 1)
            try stepDone(statement)
        }
    }

    public func restoreAutomaticStats(_ date: String) throws {
        try transaction {
            try deleteOverride(date)
            let statement = try prepare("DELETE FROM suppressed_days WHERE date = ?")
            defer { sqlite3_finalize(statement) }
            bind(date, to: statement, at: 1)
            try stepDone(statement)
        }
    }

    public func restoreDayState(_ date: String, override: DayOverride?, suppressed: Bool) throws {
        try transaction {
            try setOverride(date, override: override)
            let statement = try prepare(suppressed
                ? "INSERT OR IGNORE INTO suppressed_days (date) VALUES (?)"
                : "DELETE FROM suppressed_days WHERE date = ?")
            defer { sqlite3_finalize(statement) }
            bind(date, to: statement, at: 1)
            try stepDone(statement)
        }
    }

    public func setWorkConfirmation(_ date: String, confirmed: Bool, override: DayOverride?) throws {
        try transaction {
            if let override { try setOverride(date, override: override) }
            try setMetadata(WorkConfirmation.metadataKey(for: date), value: confirmed ? "true" : "false")
        }
    }

    private func deleteOverride(_ date: String) throws {
        let statement = try prepare("DELETE FROM day_overrides WHERE date = ?")
        defer { sqlite3_finalize(statement) }
        bind(date, to: statement, at: 1)
        try stepDone(statement)
    }

    private func transaction(_ body: () throws -> Void) throws {
        try execute("BEGIN IMMEDIATE")
        do {
            try body()
            try execute("COMMIT")
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    private func execute(_ sql: String) throws {
        var error: UnsafeMutablePointer<CChar>?
        guard sqlite3_exec(database, sql, nil, nil, &error) == SQLITE_OK else {
            let message = error.map { String(cString: $0) } ?? "Unknown SQLite error"
            sqlite3_free(error)
            throw SQLiteStoreError.execution(message)
        }
    }

    private func prepare(_ sql: String) throws -> OpaquePointer {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK,
              let statement else {
            throw SQLiteStoreError.statement(errorMessage)
        }
        return statement
    }

    private func stepDone(_ statement: OpaquePointer) throws {
        guard sqlite3_step(statement) == SQLITE_DONE else {
            throw SQLiteStoreError.execution(errorMessage)
        }
    }

    private func stepRow(_ statement: OpaquePointer) throws -> Bool {
        switch sqlite3_step(statement) {
        case SQLITE_ROW: return true
        case SQLITE_DONE: return false
        default: throw SQLiteStoreError.execution(errorMessage)
        }
    }

    private func readEvent(_ statement: OpaquePointer) throws -> WorkEvent {
        let rawKind = String(cString: sqlite3_column_text(statement, 1))
        guard let kind = WorkEvent.Kind(rawValue: rawKind) else {
            throw SQLiteStoreError.invalidEventType(rawKind)
        }
        return WorkEvent(
            timestamp: date(milliseconds: sqlite3_column_int64(statement, 0)),
            kind: kind,
            source: String(cString: sqlite3_column_text(statement, 2)),
            sequence: sqlite3_column_int64(statement, 3)
        )
    }

    private func bind(_ value: String, to statement: OpaquePointer, at index: Int32) {
        sqlite3_bind_text(statement, index, value, -1, transient)
    }

    private func bind(_ value: Date?, to statement: OpaquePointer, at index: Int32) {
        if let value {
            sqlite3_bind_int64(statement, index, milliseconds(value))
        } else {
            sqlite3_bind_null(statement, index)
        }
    }

    private func optionalDate(_ statement: OpaquePointer, column: Int32) -> Date? {
        guard sqlite3_column_type(statement, column) != SQLITE_NULL else { return nil }
        return date(milliseconds: sqlite3_column_int64(statement, column))
    }

    private func milliseconds(_ date: Date) -> Int64 {
        Int64((date.timeIntervalSince1970 * 1_000).rounded())
    }

    private func date(milliseconds: Int64) -> Date {
        Date(timeIntervalSince1970: Double(milliseconds) / 1_000)
    }

    private var errorMessage: String {
        database.map { String(cString: sqlite3_errmsg($0)) } ?? "Unknown SQLite error"
    }
}
