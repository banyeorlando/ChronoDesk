import Foundation
import Testing
import SQLite3
@testable import ChronoDeskCore

private let weekendCalendar = LocalDayCalendar(timeZone: TimeZone(identifier: "Asia/Shanghai")!)

private func withWeekendDatabase(_ operation: (SQLiteEventStore, DashboardService, URL) throws -> Void) throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("chronodesk-weekend-\(UUID().uuidString)")
    let store = try SQLiteEventStore(path: directory.appendingPathComponent("chronodesk.db").path)
    defer { store.close(); try? FileManager.default.removeItem(at: directory) }
    try operation(store, DashboardService(store: store, calendar: weekendCalendar), directory)
}

private func weekendDate(_ day: String, hour: Double = 0) throws -> Date {
    try weekendCalendar.date(from: day).addingTimeInterval(hour * 3600)
}

private func recordWeekend(_ store: SQLiteEventStore, day: String = "2026-11-14", end: Double = 22) throws {
    try store.append(WorkEvent(timestamp: weekendDate(day, hour: 10), kind: .unlock, source: "test"))
    try store.append(WorkEvent(timestamp: weekendDate(day, hour: end), kind: .lock, source: "test"))
}

@Test func unconfirmedWeekendHidesTimesAndStaysOutOfSummary() throws {
    try withWeekendDatabase { store, dashboard, _ in
        try recordWeekend(store)
        let now = try weekendDate("2026-11-16")
        let stats = try dashboard.range(from: "2026-11-14", through: "2026-11-15", now: now)
        #expect(stats.allSatisfy { $0.workDuration == 0 && $0.firstUnlock == nil && $0.lastLock == nil
            && !$0.ongoing && !$0.edited && !$0.deleted })
        let summary = PeriodSummary(stats: stats, today: "2026-11-16", includeToday: true)
        #expect(summary.days == 0)
        #expect(summary.totalDuration == 0)
        #expect(try dashboard.automaticStats(for: "2026-11-14", now: now).workDuration == 12 * 3600)
    }
}

@Test func unconfirmedWeekendCSVDoesNotRevealAutomaticOrManuallyAdjustedTimes() throws {
    try withWeekendDatabase { store, dashboard, _ in
        try recordWeekend(store)
        try dashboard.setOverride("2026-11-14", start: weekendDate("2026-11-14", hour: 14),
                                  end: weekendDate("2026-11-14", hour: 18))
        let stats = try dashboard.range(from: "2026-11-14", through: "2026-11-14", now: weekendDate("2026-11-16"))
        let csv = CSVExporter.string(from: stats, today: "2026-11-16", includeToday: true)
        #expect(csv.contains("2026-11-14,Saturday,,,0.00,no_record,false,"))
        #expect(!csv.contains("T06:00:00Z"))
        #expect(!csv.contains("T10:00:00Z"))
    }
}

@Test func weekendCanBeConfirmedAheadOfItsFirstRecordAndSurvivesReopening() throws {
    try withWeekendDatabase { store, dashboard, directory in
        try dashboard.confirmWork("2026-11-14", now: weekendDate("2026-11-13", hour: 18))
        let future = try dashboard.range(from: "2026-11-14", through: "2026-11-14", now: weekendDate("2026-11-13", hour: 18))[0]
        #expect(future.workConfirmation == .confirmed)
        #expect(future.workDuration == 0 && future.firstUnlock == nil)
        let reopened = try SQLiteEventStore(path: directory.appendingPathComponent("chronodesk.db").path)
        defer { reopened.close() }
        let restoredDashboard = DashboardService(store: reopened, calendar: weekendCalendar)
        try store.append(WorkEvent(timestamp: weekendDate("2026-11-14", hour: 10), kind: .unlock, source: "test"))
        let today = try restoredDashboard.today(now: weekendDate("2026-11-14", hour: 12))
        #expect(today.workConfirmation == .confirmed)
        #expect(today.workDuration == 2 * 3600 && today.ongoing)
        #expect(today.overrideEnd == nil)
    }
}

@Test func weekendCanBeConfirmedBeforeWorkStartsOnTheSameDay() throws {
    try withWeekendDatabase { store, dashboard, _ in
        try dashboard.confirmWork("2026-11-14", now: weekendDate("2026-11-14", hour: 8))
        #expect(try dashboard.today(now: weekendDate("2026-11-14", hour: 8)).workDuration == 0)
        try store.append(WorkEvent(timestamp: weekendDate("2026-11-14", hour: 10), kind: .unlock, source: "test"))
        #expect(try dashboard.today(now: weekendDate("2026-11-14", hour: 13)).workDuration == 3 * 3600)
    }
}

@Test func confirmingOngoingWeekendContinuesUntilWorkIsExplicitlyEnded() throws {
    try withWeekendDatabase { store, dashboard, _ in
        try store.append(WorkEvent(timestamp: weekendDate("2026-11-14", hour: 10), kind: .unlock, source: "test"))
        try dashboard.confirmWork("2026-11-14", now: weekendDate("2026-11-14", hour: 12))
        #expect(try dashboard.today(now: weekendDate("2026-11-14", hour: 15)).workDuration == 5 * 3600)
        try dashboard.setOverride("2026-11-14", start: weekendDate("2026-11-14", hour: 14), end: nil,
                                  now: weekendDate("2026-11-14", hour: 15))
        try dashboard.endWork("2026-11-14", now: weekendDate("2026-11-14", hour: 18))
        try store.append(WorkEvent(timestamp: weekendDate("2026-11-14", hour: 22), kind: .lock, source: "test"))
        let ended = try dashboard.today(now: weekendDate("2026-11-14", hour: 23))
        #expect(ended.workDuration == 4 * 3600)
        #expect(ended.lastLock == (try weekendDate("2026-11-14", hour: 18)))
        #expect(!ended.ongoing && ended.overrideEnd != nil)
        #expect(try dashboard.automaticStats(for: "2026-11-14", now: weekendDate("2026-11-14", hour: 23)).workDuration == 12 * 3600)
    }
}

@Test func confirmingCompletedWeekendFreezesItsEffectiveTimes() throws {
    try withWeekendDatabase { store, dashboard, _ in
        try recordWeekend(store, end: 18)
        let now = try weekendDate("2026-11-16")
        try dashboard.confirmWork("2026-11-14", now: now)
        try store.append(WorkEvent(timestamp: weekendDate("2026-11-14", hour: 20), kind: .unlock, source: "late"))
        try store.append(WorkEvent(timestamp: weekendDate("2026-11-14", hour: 22), kind: .lock, source: "late"))
        try dashboard.confirmWork("2026-11-14", now: now)
        let day = try dashboard.range(from: "2026-11-14", through: "2026-11-14", now: now)[0]
        #expect(day.workDuration == 8 * 3600)
        #expect(day.workConfirmation == .confirmed && day.overrideEnd != nil)
    }
}

@Test func cancellingWeekendConfirmationHidesTimesWithoutDeletingEventsOrEdits() throws {
    try withWeekendDatabase { store, dashboard, _ in
        try recordWeekend(store)
        let now = try weekendDate("2026-11-16")
        try dashboard.confirmWork("2026-11-14", now: now)
        try dashboard.setOverride("2026-11-14", start: weekendDate("2026-11-14", hour: 14),
                                  end: weekendDate("2026-11-14", hour: 18), now: now)
        let before = try dashboard.recordState(for: "2026-11-14")
        try dashboard.cancelWorkConfirmation("2026-11-14")
        let day = try dashboard.range(from: "2026-11-14", through: "2026-11-14", now: now)[0]
        #expect(day.workConfirmation == .required && day.workDuration == 0 && day.firstUnlock == nil)
        #expect(try dashboard.recordState(for: "2026-11-14") == before)
        #expect(try dashboard.automaticStats(for: "2026-11-14", now: now).workDuration == 12 * 3600)
        try dashboard.confirmWork("2026-11-14", now: now)
        #expect(try dashboard.range(from: "2026-11-14", through: "2026-11-14", now: now)[0].workDuration == 4 * 3600)
    }
}

@Test func weekendConfirmationIsIncludedInBackupAndRestoringOlderBackupClearsIt() throws {
    try withWeekendDatabase { store, dashboard, directory in
        try recordWeekend(store, end: 18)
        let old = directory.appendingPathComponent("old.sqlite")
        let confirmed = directory.appendingPathComponent("confirmed.sqlite")
        try store.backup(to: old)
        let now = try weekendDate("2026-11-16")
        try dashboard.confirmWork("2026-11-14", now: now)
        try store.backup(to: confirmed)
        try store.restore(from: old)
        #expect(try dashboard.range(from: "2026-11-14", through: "2026-11-14", now: now)[0].workDuration == 0)
        try store.restore(from: confirmed)
        #expect(try dashboard.range(from: "2026-11-14", through: "2026-11-14", now: now)[0].workDuration == 8 * 3600)
    }
}

@Test func unconfirmedWeekendDoesNotCreateATargetOrReportAZeroRequirementAsMet() throws {
    try withWeekendDatabase { store, dashboard, _ in
        try recordWeekend(store, day: "2026-11-13", end: 22)
        try store.append(WorkEvent(timestamp: weekendDate("2026-11-14", hour: 10), kind: .unlock, source: "test"))
        let now = try weekendDate("2026-11-14", hour: 12)
        let stats = try dashboard.range(from: "2026-11-09", through: "2026-11-14", now: now)
        let progress = WeeklyGoalProgress(stats: stats, today: "2026-11-14", targetHours: 10.5, calendar: weekendCalendar)
        #expect(progress.requiredTodayDuration == 0 && progress.remainingDuration == 0)
        #expect(progress.projectedAverageDuration == 12 * 3600)
        let today = try #require(stats.last)
        let forecast = GoalForecast(today: today, requiredTodayDuration: 0, enabled: true, now: now, calendar: weekendCalendar)
        #expect(forecast.state != .met && forecast.estimatedAt == nil)
    }
}

@Test func legacyWeekAverageUsesTheSameConfirmationAndDeletionRulesAsSummary() {
    let days = [DayStats(date: "2026-11-13", workDuration: 10 * 3600),
                DayStats(date: "2026-11-14", workDuration: 4 * 3600, workConfirmation: .confirmed),
                DayStats(date: "2026-11-15", workDuration: 12 * 3600, workConfirmation: .required),
                DayStats(date: "2026-11-12", workDuration: 8 * 3600, deleted: true)]
    let average = WorkTimeCalculator(calendar: weekendCalendar).weekAverage(stats: days, today: "2026-11-16", includeToday: true)
    #expect(average.days == 2)
    #expect(average.averageDuration == 7 * 3600)
}

@Test func failedConfirmationRollsBackItsFixedTimes() throws {
    try withWeekendDatabase { store, dashboard, directory in
        try recordWeekend(store, end: 18)
        var connection: OpaquePointer?
        #expect(sqlite3_open(directory.appendingPathComponent("chronodesk.db").path, &connection) == SQLITE_OK)
        defer { sqlite3_close(connection) }
        let trigger = "CREATE TRIGGER fail_confirmation BEFORE INSERT ON meta WHEN NEW.key LIKE 'workConfirmation.%' BEGIN SELECT RAISE(ABORT, 'confirmation write failed'); END"
        #expect(sqlite3_exec(connection, trigger, nil, nil, nil) == SQLITE_OK)
        #expect(throws: (any Error).self) {
            try dashboard.confirmWork("2026-11-14", start: weekendDate("2026-11-14", hour: 14),
                                      end: weekendDate("2026-11-14", hour: 18), now: weekendDate("2026-11-16"))
        }
        #expect(try dashboard.recordState(for: "2026-11-14").override == nil)
        #expect(try dashboard.range(from: "2026-11-14", through: "2026-11-14", now: weekendDate("2026-11-16"))[0].workDuration == 0)
    }
}

@Test func explicitWeekendConfirmationOnlyIncludesChosenWorkTimes() throws {
    try withWeekendDatabase { store, dashboard, _ in
        try recordWeekend(store)
        let now = try weekendDate("2026-11-16")
        try dashboard.confirmWork("2026-11-14", start: weekendDate("2026-11-14", hour: 14),
                                  end: weekendDate("2026-11-14", hour: 18), now: now)
        let day = try dashboard.range(from: "2026-11-14", through: "2026-11-14", now: now)[0]
        #expect(day.workDuration == 4 * 3600)
        #expect(day.workConfirmation == .confirmed)
    }
}
