import Foundation
import Testing
@testable import ChronoDeskCore

private func withDashboardDatabase(
    _ operation: (SQLiteEventStore, DashboardService, LocalDayCalendar) throws -> Void
) throws {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("chronodesk-dashboard-actions-\(UUID().uuidString)")
    let store = try SQLiteEventStore(path: directory.appendingPathComponent("chronodesk.db").path)
    defer {
        store.close()
        try? FileManager.default.removeItem(at: directory)
    }
    let calendar = LocalDayCalendar(timeZone: TimeZone(secondsFromGMT: 8 * 3600)!)
    try operation(store, DashboardService(store: store, calendar: calendar), calendar)
}

private func recordDashboardDay(
    _ date: String, hours: Int, store: SQLiteEventStore, calendar: LocalDayCalendar
) throws {
    let start = try calendar.date(from: date).addingTimeInterval(9 * 3600)
    try store.append(WorkEvent(timestamp: start, kind: .unlock, source: "test"))
    try store.append(WorkEvent(timestamp: start.addingTimeInterval(Double(hours) * 3600),
                               kind: .lock, source: "test"))
}

@Test func undoDeletionRestoresExactPartialOverrideAndOriginalEvents() throws {
    try withDashboardDatabase { store, dashboard, calendar in
        let day = "2026-09-07"
        let date = try calendar.date(from: day)
        let now = try calendar.date(from: "2026-09-08")
        try recordDashboardDay(day, hours: 8, store: store, calendar: calendar)
        try dashboard.setOverride(day, start: date.addingTimeInterval(8 * 3600), end: nil, now: now)
        let before = try dashboard.recordState(for: day)
        let statsBefore = try dashboard.range(from: day, through: day, now: now)
        let eventsBefore = try store.events(from: date, through: now)
        #expect(before.override == DayOverride(start: date.addingTimeInterval(8 * 3600), end: nil))
        #expect(!before.suppressed)

        try dashboard.deleteRecord(day, now: now)
        #expect(try dashboard.recordState(for: day) == DayRecordState(override: nil, suppressed: true))
        #expect(try dashboard.range(from: day, through: day, now: now)[0].deleted)

        try dashboard.restoreRecordState(day, state: before)
        #expect(try dashboard.recordState(for: day) == before)
        #expect(try dashboard.range(from: day, through: day, now: now) == statsBefore)
        #expect(try store.events(from: date, through: now) == eventsBefore)
    }
}

@Test func automaticStatsRemainVisibleBeneathManualEditsAndDeletion() throws {
    try withDashboardDatabase { store, dashboard, calendar in
        let day = "2026-09-07"
        let date = try calendar.date(from: day)
        let now = try calendar.date(from: "2026-09-08")
        try recordDashboardDay(day, hours: 8, store: store, calendar: calendar)
        let original = try dashboard.automaticStats(for: day, now: now)
        #expect(original.workDuration == 8 * 3600)

        try dashboard.setOverride(day, start: date.addingTimeInterval(8 * 3600),
                                  end: date.addingTimeInterval(19 * 3600), now: now)
        #expect(try dashboard.range(from: day, through: day, now: now)[0].workDuration == 11 * 3600)
        #expect(try dashboard.automaticStats(for: day, now: now) == original)
        try dashboard.deleteRecord(day, now: now)
        #expect(try dashboard.range(from: day, through: day, now: now)[0].workDuration == 0)
        #expect(try dashboard.automaticStats(for: day, now: now) == original)
        // Inspecting automatic data does not restore a suppressed day.
        #expect(try dashboard.recordState(for: day).suppressed)
    }
}

@Test func restoreRecordStateCanReapplySuppressionAfterAnEdit() throws {
    try withDashboardDatabase { store, dashboard, calendar in
        let day = "2026-09-07"
        let date = try calendar.date(from: day)
        let now = try calendar.date(from: "2026-09-08")
        try recordDashboardDay(day, hours: 8, store: store, calendar: calendar)
        try dashboard.deleteRecord(day, now: now)
        let suppressed = try dashboard.recordState(for: day)
        try dashboard.setOverride(day, start: date.addingTimeInterval(8 * 3600),
                                  end: date.addingTimeInterval(18 * 3600), now: now)
        #expect(try dashboard.range(from: day, through: day, now: now)[0].edited)
        try dashboard.restoreRecordState(day, state: suppressed)
        #expect(try dashboard.recordState(for: day) == suppressed)
        let restored = try dashboard.range(from: day, through: day, now: now)[0]
        #expect(restored.deleted)
        #expect(restored.workDuration == 0)
        #expect(!restored.edited)
    }
}

@Test func sixMonthTrendCrossesYearAndKeepsEmptyMonths() throws {
    try withDashboardDatabase { store, dashboard, calendar in
        try recordDashboardDay("2025-07-31", hours: 12, store: store, calendar: calendar)
        try recordDashboardDay("2025-08-01", hours: 6, store: store, calendar: calendar)
        try recordDashboardDay("2025-12-31", hours: 10, store: store, calendar: calendar)
        try recordDashboardDay("2026-01-02", hours: 8, store: store, calendar: calendar)
        let now = try calendar.date(from: "2026-01-15").addingTimeInterval(11 * 3600)
        let trend: [MonthlyTrend] = try dashboard.monthlyTrend(now: now, includeToday: false)
        let months: [String] = trend.map { $0.month }
        let recordedDays: [Int] = trend.map { $0.summary.days }
        let totalDurations: [Double] = trend.map { $0.summary.totalDuration }
        let currentFlags: [Bool] = trend.map { $0.isCurrentMonth }
        let anchors: [String] = trend.map { calendar.dateString($0.anchor) }
        let expectedMonths: [String] = ["2025-08", "2025-09", "2025-10", "2025-11", "2025-12", "2026-01"]
        let expectedDays: [Int] = [1, 0, 0, 0, 1, 1]
        let expectedDurations: [Double] = [21_600, 0, 0, 0, 36_000, 28_800]
        let expectedFlags: [Bool] = [false, false, false, false, false, true]
        let expectedAnchors: [String] = [
            "2025-08-01", "2025-09-01", "2025-10-01", "2025-11-01", "2025-12-01", "2026-01-01",
        ]
        #expect(months == expectedMonths)
        #expect(recordedDays == expectedDays)
        #expect(totalDurations == expectedDurations)
        #expect(currentFlags == expectedFlags)
        #expect(anchors == expectedAnchors)
    }
}

@Test func monthlyTrendAppliesTodaySettingToBothTotalAndAverage() throws {
    try withDashboardDatabase { store, dashboard, calendar in
        try recordDashboardDay("2026-01-02", hours: 8, store: store, calendar: calendar)
        let today = try calendar.date(from: "2026-01-15")
        try store.append(WorkEvent(timestamp: today.addingTimeInterval(9 * 3600), kind: .unlock, source: "test"))
        let now = today.addingTimeInterval(11 * 3600)
        let excluded = try dashboard.monthlyTrend(now: now, includeToday: false)
        let included = try dashboard.monthlyTrend(now: now, includeToday: true)
        #expect(excluded.last?.summary.totalDuration == 28_800.0)
        #expect(excluded.last?.summary.averageDuration == 28_800.0)
        #expect(excluded.last?.summary.days == 1)
        #expect(excluded.last?.summary.includesToday == false)
        #expect(included.last?.summary.totalDuration == 36_000.0)
        #expect(included.last?.summary.averageDuration == 18_000.0)
        #expect(included.last?.summary.days == 2)
        #expect(included.last?.summary.includesToday == true)
    }
}

@Test func emptyTrendIncludesAllRequestedMonthsWithoutInventingRecordedDays() throws {
    try withDashboardDatabase { _, dashboard, calendar in
        let now = try calendar.date(from: "2026-01-15")
        let trend = try dashboard.monthlyTrend(now: now, includeToday: true)
        #expect(trend.count == 6)
        #expect(trend.allSatisfy { $0.summary.days == 0 && $0.summary.totalDuration == 0
            && $0.summary.averageDuration == 0 && !$0.summary.includesToday })
        #expect(try dashboard.monthlyTrend(count: 1, now: now, includeToday: false).count == 1)
        #expect(try dashboard.monthlyTrend(count: 24, now: now, includeToday: false).count == 24)
    }
}

@Test(arguments: [-1, 0, 25, Int.max])
func monthlyTrendRejectsInvalidMonthCount(_ count: Int) throws {
    try withDashboardDatabase { _, dashboard, calendar in
        let now = try calendar.date(from: "2026-01-15")
        #expect(throws: ChronoDeskError.invalidDateRange) {
            try dashboard.monthlyTrend(count: count, now: now, includeToday: false)
        }
    }
}
