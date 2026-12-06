import Foundation
import Testing
@testable import ChronoDeskCore

private func temporaryDatabasePath() throws -> (URL, String) {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("chronodesk-swift-tests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    return (directory, directory.appendingPathComponent("chronodesk.db").path)
}

@Suite(.serialized)
struct SQLiteEventStoreTests {
@Test func sqliteStoreReadsThePrecedingEventForARequestedRange() throws {
    let (directory, path) = try temporaryDatabasePath()
    let store = try SQLiteEventStore(path: path)
    defer {
        store.close()
        try? FileManager.default.removeItem(at: directory)
    }
    let calendar = LocalDayCalendar(timeZone: TimeZone(secondsFromGMT: 8 * 3_600)!)
    let august7 = try calendar.date(from: "2026-08-07").addingTimeInterval(9 * 3_600)
    let august10 = try calendar.date(from: "2026-08-10")
    let august11 = try calendar.date(from: "2026-08-11")
    let lock = august10.addingTimeInterval(18 * 3_600)

    try store.append(WorkEvent(timestamp: august7, kind: .unlock, source: "test"))
    try store.append(WorkEvent(timestamp: lock, kind: .lock, source: "test"))

    let events = try store.events(from: august10, through: august11)

    #expect(events.map(\.timestamp) == [august7, lock])
    #expect(try store.lastEvent()?.kind == .lock)
}

@Test func sqliteStoreUsesTheExistingElectronSchemaForOverridesAndMetadata() throws {
    let (directory, path) = try temporaryDatabasePath()
    let store = try SQLiteEventStore(path: path)
    defer {
        store.close()
        try? FileManager.default.removeItem(at: directory)
    }
    let start = Date(timeIntervalSince1970: 1_786_320_000)

    try store.setMetadata("settings", value: #"{"launchAtLogin":false,"includeTodayInAverage":true}"#)
    try store.setOverride("2026-08-10", override: DayOverride(start: start, end: nil))

    #expect(try store.metadata("settings")?.contains("includeTodayInAverage") == true)
    #expect(try store.override(for: "2026-08-10") == DayOverride(start: start, end: nil))
    #expect(try store.overrides(from: "2026-08-01", through: "2026-08-31").count == 1)

    try store.setOverride("2026-08-10", override: nil)
    #expect(try store.override(for: "2026-08-10") == nil)
}

@Test func dashboardCalculatesAnUnlockThatStartedSeveralDaysEarlier() throws {
    let (directory, path) = try temporaryDatabasePath()
    let store = try SQLiteEventStore(path: path)
    defer {
        store.close()
        try? FileManager.default.removeItem(at: directory)
    }
    let calendar = LocalDayCalendar(timeZone: TimeZone(secondsFromGMT: 8 * 3_600)!)
    let unlock = try calendar.date(from: "2026-08-07").addingTimeInterval(9 * 3_600)
    let now = try calendar.date(from: "2026-08-10").addingTimeInterval(11 * 3_600)
    try store.append(WorkEvent(timestamp: unlock, kind: .unlock, source: "test"))
    let dashboard = DashboardService(store: store, calendar: calendar)

    let stats = try dashboard.range(from: "2026-08-10", through: "2026-08-10", now: now)

    #expect(stats.count == 1)
    #expect(abs(stats[0].workDuration - 11 * 3_600) < 0.001)
    #expect(stats[0].ongoing)
}

@Test func deletingARecordSuppressesItsStatsAndRestoreUsesAutomaticEvents() throws {
    let (directory, path) = try temporaryDatabasePath()
    let store = try SQLiteEventStore(path: path)
    defer {
        store.close()
        try? FileManager.default.removeItem(at: directory)
    }
    let calendar = LocalDayCalendar(timeZone: TimeZone(secondsFromGMT: 8 * 3_600)!)
    let day = try calendar.date(from: "2026-08-10")
    let dashboard = DashboardService(store: store, calendar: calendar)
    try store.append(WorkEvent(
        timestamp: day.addingTimeInterval(9 * 3_600),
        kind: .unlock,
        source: "test"
    ))
    try store.append(WorkEvent(
        timestamp: day.addingTimeInterval(18 * 3_600),
        kind: .lock,
        source: "test"
    ))
    try dashboard.setOverride(
        "2026-08-10",
        start: day.addingTimeInterval(8 * 3_600),
        end: day.addingTimeInterval(19 * 3_600)
    )

    try dashboard.deleteRecord("2026-08-10", now: day.addingTimeInterval(24 * 3_600))
    try dashboard.deleteRecord("2026-08-10", now: day.addingTimeInterval(24 * 3_600))
    #expect(try store.override(for: "2026-08-10") == nil)
    #expect(try store.suppressedDays(from: "2026-08-10", through: "2026-08-10") == ["2026-08-10"])

    try store.setOverride(
        "2026-08-10",
        override: DayOverride(
            start: day.addingTimeInterval(7 * 3_600),
            end: day.addingTimeInterval(20 * 3_600)
        )
    )
    let deleted = try dashboard.range(
        from: "2026-08-10",
        through: "2026-08-10",
        now: day.addingTimeInterval(24 * 3_600)
    )[0]
    #expect(deleted.deleted)
    #expect(deleted.workDuration == 0)
    #expect(deleted.firstUnlock == nil)
    #expect(deleted.lastLock == nil)
    #expect(!deleted.edited)
    #expect(!deleted.ongoing)

    try dashboard.restoreAutomaticStats("2026-08-10")
    try dashboard.restoreAutomaticStats("2026-08-10")
    let restored = try dashboard.range(
        from: "2026-08-10",
        through: "2026-08-10",
        now: day.addingTimeInterval(24 * 3_600)
    )[0]
    #expect(!restored.deleted)
    #expect(restored.workDuration == 9 * 3_600)
    #expect(!restored.edited)
    #expect(try store.override(for: "2026-08-10") == nil)
    #expect(try store.suppressedDays(from: "2026-08-10", through: "2026-08-10").isEmpty)
}

@Test func settingsRoundTripAndTolerateLegacyFields() throws {
    let (directory, path) = try temporaryDatabasePath()
    let store = try SQLiteEventStore(path: path)
    defer {
        store.close()
        try? FileManager.default.removeItem(at: directory)
    }
    let repository = SettingsRepository(store: store)

    #expect(try repository.load() == AppSettings(launchAtLogin: true, includeTodayInAverage: false))
    try store.setMetadata(
        "settings",
        value: #"{"launchAtLogin":false,"includeTodayInAverage":true,"trayMetric":"active"}"#
    )
    #expect(try repository.load() == AppSettings(launchAtLogin: false, includeTodayInAverage: true))

    try repository.save(AppSettings(launchAtLogin: true, includeTodayInAverage: true))
    #expect(try repository.load() == AppSettings(launchAtLogin: true, includeTodayInAverage: true))
}

@Test func csvExportMatchesTheElectronColumnContract() {
    let csv = CSVExporter.string(from: [DayStats(date: "2026-08-10", workDuration: 9.5 * 3_600)])

    #expect(csv == "date,work_hours\n2026-08-10,9.50\n")
}

@Test func csvExportKeepsDeletedDatesAsZeroHours() {
    let csv = CSVExporter.string(from: [
        DayStats(date: "2026-08-10", workDuration: 0, deleted: true),
    ])

    #expect(csv == "date,work_hours\n2026-08-10,0.00\n")
}
}
