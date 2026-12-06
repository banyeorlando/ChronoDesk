import Foundation
import Testing
@testable import ChronoDeskCore

@Test func historyWeekUsesMondayThroughSundayAndNavigatesBySevenDays() throws {
    let calendar = LocalDayCalendar(timeZone: TimeZone(secondsFromGMT: 8 * 3_600)!)
    let now = try calendar.date(from: "2026-08-10").addingTimeInterval(12 * 3_600)
    var selection = HistorySelection(mode: .week, anchor: now, calendar: calendar)

    #expect(selection.range == DateRange(from: "2026-08-10", through: "2026-08-16"))
    selection.move(by: -1)
    #expect(selection.range == DateRange(from: "2026-08-03", through: "2026-08-09"))
}

@Test func historyThirtyDayModeNavigatesInThirtyDayBlocks() throws {
    let calendar = LocalDayCalendar(timeZone: TimeZone(secondsFromGMT: 8 * 3_600)!)
    let now = try calendar.date(from: "2026-08-10")
    var selection = HistorySelection(mode: .thirtyDays, anchor: now, calendar: calendar)

    #expect(selection.range == DateRange(from: "2026-07-12", through: "2026-08-10"))
    selection.move(by: -1)
    #expect(selection.range == DateRange(from: "2026-06-12", through: "2026-07-11"))
}

@Test func historySevenDaysIncludesAnchorAndNavigatesAcrossYearBoundary() throws {
    let calendar = LocalDayCalendar(timeZone: TimeZone(secondsFromGMT: 8 * 3600)!)
    let anchor = try calendar.date(from: "2026-01-03").addingTimeInterval(12 * 3600)
    var selection = HistorySelection(mode: .sevenDays, anchor: anchor, calendar: calendar)

    #expect(selection.range == DateRange(from: "2025-12-28", through: "2026-01-03"))
    #expect(try calendar.dateStrings(from: selection.range.from, through: selection.range.through).count == 7)
    selection.move(by: -1)
    #expect(selection.range == DateRange(from: "2025-12-21", through: "2025-12-27"))
    selection.move(by: 2)
    #expect(selection.range == DateRange(from: "2026-01-04", through: "2026-01-10"))
    selection.reset(to: anchor)
    selection.monthlyBasis = .attendance
    #expect(selection.range == DateRange(from: "2025-12-28", through: "2026-01-03"))
}

@Test(arguments: ["2026-03-10", "2026-11-03"])
func historySevenDaysPreservesLocalDatesAcrossDaylightSaving(_ date: String) throws {
    let calendar = LocalDayCalendar(timeZone: TimeZone(identifier: "America/New_York")!)
    let anchor = try calendar.date(from: date)
    var selection = HistorySelection(mode: .sevenDays, anchor: anchor, calendar: calendar)
    let original = selection.range

    #expect(original.through == date)
    #expect(try calendar.dateStrings(from: original.from, through: original.through).count == 7)
    selection.move(by: -1)
    #expect(selection.range.through == calendar.dateString(calendar.addingDays(-7, to: anchor)))
    #expect(try calendar.dateStrings(from: selection.range.from, through: selection.range.through).count == 7)
    selection.move(by: 1)
    #expect(selection.range == original)
}

@Test func durationTextUsesZeroPaddedMinutes() {
    #expect(DurationText.string(8 * 3_600 + 5 * 60) == "8h 05m")
    #expect(DurationText.string(42 * 60) == "0h 42m")
}

@Test(arguments: [HistorySelection.Mode.sevenDays, .thirtyDays], [false, true])
func currentRollingRangeEndsTodayWithEitherSummaryPreference(_ mode: HistorySelection.Mode, _ includeToday: Bool) throws {
    let calendar = LocalDayCalendar(timeZone: TimeZone(identifier: "America/New_York")!)
    let now = try calendar.date(from: "2026-03-09").addingTimeInterval(12 * 3600)
    var selection = HistorySelection(mode: mode, anchor: now, calendar: calendar)
    selection.reset(to: selection.currentAnchor(now: now, includeToday: includeToday))
    let days = mode == .sevenDays ? 7 : 30
    #expect(selection.range.through == "2026-03-09")
    #expect(try calendar.dateStrings(from: selection.range.from, through: selection.range.through).count == days)
    let firstDate = try calendar.date(from: selection.range.from)
    selection.move(by: -1)
    #expect(selection.range.through == calendar.dateString(calendar.addingDays(-1, to: firstDate)))
}

@Test func customRangeIncludesBothEndpointsAndComparesAnAdjacentEqualLengthPeriod() throws {
    let calendar = LocalDayCalendar(timeZone: TimeZone(identifier: "America/New_York")!)
    var selection = HistorySelection(calendar: calendar)
    try selection.setCustomRange(from: calendar.date(from: "2026-03-07"), through: calendar.date(from: "2026-03-10"))
    #expect(selection.mode == .customRange)
    #expect(selection.range == DateRange(from: "2026-03-07", through: "2026-03-10"))
    selection.move(by: -1)
    #expect(selection.range == DateRange(from: "2026-03-03", through: "2026-03-06"))
    selection.move(by: 2)
    #expect(selection.range == DateRange(from: "2026-03-11", through: "2026-03-14"))
    selection.reset(to: try calendar.date(from: "2026-03-10"))
    #expect(selection.range == DateRange(from: "2026-03-07", through: "2026-03-10"))
}

@Test func customRangeAllowsOneDayAndRejectsReversedDatesWithoutChangingSelection() throws {
    let calendar = LocalDayCalendar(timeZone: TimeZone(secondsFromGMT: 8 * 3600)!)
    let day = try calendar.date(from: "2026-10-23")
    var selection = HistorySelection(calendar: calendar)
    try selection.setCustomRange(from: day, through: day)
    #expect(selection.range == DateRange(from: "2026-10-23", through: "2026-10-23"))
    #expect(throws: ChronoDeskError.invalidDateRange) {
        try selection.setCustomRange(from: calendar.addingDays(1, to: day), through: day)
    }
    #expect(selection.range == DateRange(from: "2026-10-23", through: "2026-10-23"))
}

@Test func naturalMonthNavigationHandlesLeapYearAndMonthEnds() throws {
    let calendar = LocalDayCalendar(timeZone: TimeZone(secondsFromGMT: 8 * 3600)!)
    var selection = HistorySelection(mode: .month, anchor: try calendar.date(from: "2024-01-31"), calendar: calendar)
    #expect(selection.range == DateRange(from: "2024-01-01", through: "2024-01-31"))
    selection.move(by: 1)
    #expect(selection.range == DateRange(from: "2024-02-01", through: "2024-02-29"))
    selection.move(by: 1)
    #expect(selection.range == DateRange(from: "2024-03-01", through: "2024-03-31"))
    selection.move(by: -3)
    #expect(selection.range == DateRange(from: "2023-12-01", through: "2023-12-31"))
}

@Test func monthlyDateRangePreservesLocalDaysAcrossDaylightSaving() throws {
    let calendar = LocalDayCalendar(timeZone: TimeZone(identifier: "America/New_York")!)
    let range = calendar.monthRange(containing: try calendar.date(from: "2026-03-20"))
    #expect(range.from == "2026-03-01")
    #expect(range.to == "2026-03-31")
    #expect(try calendar.dateStrings(from: range.from, through: range.to).count == 31)
}

@Test func manualEndMustBeLaterThanManualStart() throws {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("chronodesk-override-tests-\(UUID().uuidString)")
    let store = try SQLiteEventStore(path: root.appendingPathComponent("chronodesk.db").path)
    defer {
        store.close()
        try? FileManager.default.removeItem(at: root)
    }
    let calendar = LocalDayCalendar(timeZone: TimeZone(secondsFromGMT: 8 * 3_600)!)
    let dashboard = DashboardService(store: store, calendar: calendar)
    let day = try calendar.date(from: "2026-08-10")

    #expect(throws: ChronoDeskError.invalidOverride) {
        try dashboard.setOverride(
            "2026-08-10",
            start: day.addingTimeInterval(18 * 3_600),
            end: day.addingTimeInterval(9 * 3_600)
        )
    }
}

@Test func emptyHistoricalDayUsesEditableTimesOnThatDay() throws {
    let calendar = LocalDayCalendar(timeZone: TimeZone(secondsFromGMT: 8 * 3_600)!)
    let stats = DayStats(date: "2026-08-03", workDuration: 0)

    let defaults = try ManualEditDefaults(stats: stats, calendar: calendar)

    #expect(calendar.dateString(defaults.start) == "2026-08-03")
    #expect(calendar.calendar.component(.hour, from: defaults.start) == 9)
    #expect(calendar.dateString(defaults.end) == "2026-08-03")
    #expect(calendar.calendar.component(.hour, from: defaults.end) == 18)
}
