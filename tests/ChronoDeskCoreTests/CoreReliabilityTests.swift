import Foundation
import SQLite3
import Testing
@testable import ChronoDeskCore

private final class ReliabilityDatabase {
    let directory: URL
    let store: SQLiteEventStore
    private var connection: OpaquePointer?

    init() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("chronodesk-reliability-\(UUID().uuidString)")
        let path = directory.appendingPathComponent("events.db").path
        store = try SQLiteEventStore(path: path)
        guard sqlite3_open(path, &connection) == SQLITE_OK else {
            throw SQLiteStoreError.open("Unable to open test connection")
        }
    }

    deinit {
        sqlite3_close_v2(connection)
        store.close()
        try? FileManager.default.removeItem(at: directory)
    }

    func execute(_ sql: String) throws {
        var error: UnsafeMutablePointer<CChar>?
        guard sqlite3_exec(connection, sql, nil, nil, &error) == SQLITE_OK else {
            let message = error.map { String(cString: $0) } ?? "Test SQL failed"
            sqlite3_free(error)
            throw SQLiteStoreError.execution(message)
        }
    }
}

private let reliabilityCalendar = LocalDayCalendar(timeZone: TimeZone(secondsFromGMT: 0)!)

@Test(arguments: [true, false])
func partialOverrideCannotReverseAutomaticEndpoints(editStart: Bool) throws {
    let database = try ReliabilityDatabase()
    let day = try reliabilityCalendar.date(from: "2026-08-10")
    try database.store.append(WorkEvent(timestamp: day.addingTimeInterval(9 * 3_600), kind: .unlock, source: "test"))
    try database.store.append(WorkEvent(timestamp: day.addingTimeInterval(18 * 3_600), kind: .lock, source: "test"))
    let dashboard = DashboardService(store: database.store, calendar: reliabilityCalendar)

    #expect(throws: ChronoDeskError.invalidOverride) {
        try dashboard.setOverride(
            "2026-08-10",
            start: editStart ? day.addingTimeInterval(19 * 3_600) : nil,
            end: editStart ? nil : day.addingTimeInterval(8 * 3_600)
        )
    }
    #expect(try database.store.override(for: "2026-08-10") == nil)
}

@Test(arguments: [true, false])
func failedOverrideSavePreservesPreviousState(suppressed: Bool) throws {
    let database = try ReliabilityDatabase()
    let day = try reliabilityCalendar.date(from: "2026-08-10")
    let previous = DayOverride(start: day.addingTimeInterval(8 * 3_600), end: day.addingTimeInterval(17 * 3_600))
    if suppressed { try database.store.suppressDayAndClearOverride("2026-08-10") }
    try database.store.setOverride("2026-08-10", override: previous)
    try database.execute("""
        CREATE TRIGGER reject_override BEFORE INSERT ON day_overrides
        BEGIN SELECT RAISE(ABORT, 'injected write failure'); END;
        """)
    let dashboard = DashboardService(store: database.store, calendar: reliabilityCalendar)

    #expect(throws: (any Error).self) {
        try dashboard.setOverride("2026-08-10", start: day.addingTimeInterval(9 * 3_600), end: day.addingTimeInterval(18 * 3_600))
    }
    #expect(try database.store.override(for: "2026-08-10") == previous)
    #expect(try database.store.suppressedDays(from: "2026-08-10", through: "2026-08-10").contains("2026-08-10") == suppressed)
}

@Test(arguments: ["lastEvent", "events", "metadata", "override", "overrides", "suppressedDays"])
func sqliteReadFailuresAreReported(query: String) throws {
    let database = try ReliabilityDatabase()
    let table: String
    let projection: String
    switch query {
    case "lastEvent", "events":
        table = "events"
        projection = "1 AS id, json_extract('invalid', '$') AS ts, 'unlock' AS type, 'test' AS source"
    case "metadata":
        table = "meta"
        projection = "'settings' AS key, json_extract('invalid', '$') AS value"
    case "override", "overrides":
        table = "day_overrides"
        projection = "'2026-08-10' AS date, json_extract('invalid', '$') AS start_ts, NULL AS end_ts"
    default:
        table = "suppressed_days"
        projection = "json_extract('invalid', '$') AS date"
    }
    try database.execute("ALTER TABLE \(table) RENAME TO original_\(table); CREATE VIEW \(table) AS SELECT \(projection)")
    #expect(throws: (any Error).self) {
        switch query {
        case "lastEvent": _ = try database.store.lastEvent()
        case "events": _ = try database.store.events(from: .distantPast, through: .distantFuture)
        case "metadata": _ = try database.store.metadata("settings")
        case "override": _ = try database.store.override(for: "2026-08-10")
        case "overrides": _ = try database.store.overrides(from: "2026-08-10", through: "2026-08-10")
        default: _ = try database.store.suppressedDays(from: "2026-08-10", through: "2026-08-10")
        }
    }
}

@Test func clockRollbackKeepsTheLatestCaptureState() throws {
    let database = try ReliabilityDatabase()
    let capture = EventCaptureService(store: database.store)
    try capture.recordUnlock(source: "test", at: Date(timeIntervalSince1970: 1_000))
    try capture.recordLock(source: "test", at: Date(timeIntervalSince1970: 900))
    try capture.recordUnlock(source: "test", at: Date(timeIntervalSince1970: 950))

    #expect(try database.store.lastEvent()?.timestamp == Date(timeIntervalSince1970: 950))
    let dashboard = DashboardService(store: database.store, calendar: reliabilityCalendar)
    let duringRollback = try dashboard.today(now: Date(timeIntervalSince1970: 980))
    #expect(duringRollback.workDuration == 30)
    #expect(duringRollback.ongoing)
    let afterClockCatchesUp = try dashboard.today(now: Date(timeIntervalSince1970: 1_100))
    #expect(afterClockCatchesUp.workDuration == 150)
    #expect(afterClockCatchesUp.ongoing)
}

@Test func startupAfterClockRollbackDoesNotWriteAFutureLock() throws {
    let database = try ReliabilityDatabase()
    try database.store.append(WorkEvent(timestamp: Date(timeIntervalSince1970: 1_000), kind: .unlock, source: "test"))
    try database.store.setMetadata("lastHeartbeat", value: "1100000")
    let capture = EventCaptureService(store: database.store, now: { Date(timeIntervalSince1970: 900) })
    try capture.reconcileOnStartup(screenLocked: false)
    let events = try database.store.events(from: Date(timeIntervalSince1970: 0), through: Date(timeIntervalSince1970: 1_200))
    #expect(events.filter { $0.kind == .lock }.map(\.timestamp) == [Date(timeIntervalSince1970: 900)])
    #expect(try database.store.lastEvent()?.kind == .unlock)
    let dashboard = DashboardService(store: database.store, calendar: reliabilityCalendar)
    #expect(try dashboard.today(now: Date(timeIntervalSince1970: 950)).workDuration == 50)
}

@Test func duplicateUnlockAfterClockRollbackStartsAtTheCurrentTime() throws {
    let database = try ReliabilityDatabase()
    let capture = EventCaptureService(store: database.store)
    try capture.recordUnlock(source: "test", at: Date(timeIntervalSince1970: 1_000))
    try capture.recordUnlock(source: "test", at: Date(timeIntervalSince1970: 900))
    #expect(try database.store.lastEvent()?.timestamp == Date(timeIntervalSince1970: 900))
    let dashboard = DashboardService(store: database.store, calendar: reliabilityCalendar)
    #expect(try dashboard.today(now: Date(timeIntervalSince1970: 950)).workDuration == 50)
    #expect(try dashboard.today(now: Date(timeIntervalSince1970: 1_100)).workDuration == 200)
}

@Test func sqliteErrorsExposeTheirUnderlyingMessage() {
    #expect(SQLiteStoreError.execution("disk full").localizedDescription == "disk full")
}

@Test func crossDayRollbackDoesNotReviveTheEarlierFutureUnlock() throws {
    let database = try ReliabilityDatabase()
    let day = try reliabilityCalendar.date(from: "2026-08-10")
    let capture = EventCaptureService(store: database.store)
    try capture.recordUnlock(source: "test", at: day.addingTimeInterval(33 * 3_600))
    try capture.recordLock(source: "test", at: day.addingTimeInterval(18 * 3_600))
    try capture.recordUnlock(source: "test", at: day.addingTimeInterval(19 * 3_600))
    let dashboard = DashboardService(store: database.store, calendar: reliabilityCalendar)
    let now = day.addingTimeInterval(35 * 3_600)
    let single = try dashboard.range(from: "2026-08-11", through: "2026-08-11", now: now)[0]
    let range = try dashboard.range(from: "2026-08-10", through: "2026-08-11", now: now)
    #expect(single.workDuration == 11 * 3_600)
    #expect(single == range[1])
}

@Test func unsequencedFutureEventsDoNotCloseTheCurrentSession() throws {
    let day = try reliabilityCalendar.date(from: "2026-08-10")
    let stats = try WorkTimeCalculator(calendar: reliabilityCalendar).stats(
        events: [
            WorkEvent(timestamp: day.addingTimeInterval(18 * 3_600), kind: .lock, source: "test"),
            WorkEvent(timestamp: day.addingTimeInterval(9 * 3_600), kind: .unlock, source: "test"),
        ],
        date: "2026-08-10", now: day.addingTimeInterval(12 * 3_600)
    )
    #expect(stats.workDuration == 3 * 3_600)
    #expect(stats.ongoing)
}

@Test(arguments: [true, false])
func manualOverrideRejectsTheNextDayBoundary(editStart: Bool) throws {
    let database = try ReliabilityDatabase()
    let day = try reliabilityCalendar.date(from: "2026-08-10")
    let nextDay = day.addingTimeInterval(86_400)
    let dashboard = DashboardService(store: database.store, calendar: reliabilityCalendar)
    #expect(throws: ChronoDeskError.invalidOverride) {
        try dashboard.setOverride("2026-08-10", start: editStart ? nextDay : day, end: editStart ? nil : nextDay)
    }
}
