import Foundation
import Testing
@testable import ChronoDeskCore

private let attendanceCalendar = LocalDayCalendar(timeZone: TimeZone(secondsFromGMT: 8 * 3600)!)

private func withAttendanceDatabase(
    _ operation: (SQLiteEventStore, DashboardService) throws -> Void
) throws {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("chronodesk-attendance-\(UUID().uuidString)")
    let store = try SQLiteEventStore(path: directory.appendingPathComponent("chronodesk.db").path)
    defer {
        store.close()
        try? FileManager.default.removeItem(at: directory)
    }
    try operation(store, DashboardService(store: store, calendar: attendanceCalendar))
}

private func attendanceEventDay(_ day: String, hours: Double, store: SQLiteEventStore) throws {
    let start = try attendanceCalendar.date(from: day).addingTimeInterval(9 * 3600)
    try store.append(WorkEvent(timestamp: start, kind: .unlock, source: "test"))
    try store.append(WorkEvent(timestamp: start.addingTimeInterval(hours * 3600), kind: .lock, source: "test"))
}

@Test(arguments: ["2026-09-01", "2026-09-19", "2026-09-20", "2026-09-30"])
func attendanceRangeUsesTheEndingMonthRegardlessOfAnchorDay(_ day: String) throws {
    let anchor = try attendanceCalendar.date(from: day)
    let range = attendanceCalendar.monthlyRange(containing: anchor, basis: .attendance)
    #expect(range.from == "2026-08-20")
    #expect(range.to == "2026-09-19")
}

@Test func attendanceCurrentPeriodChangesAtLocalMidnightOnTheTwentieth() throws {
    let nineteenth = try attendanceCalendar.date(from: "2026-09-19")
        .addingTimeInterval(23 * 3600 + 59 * 60 + 59)
    let twentieth = try attendanceCalendar.date(from: "2026-09-20")
    let before = attendanceCalendar.currentMonthlyAnchor(now: nineteenth, basis: .attendance)
    let after = attendanceCalendar.currentMonthlyAnchor(now: twentieth, basis: .attendance)
    #expect(attendanceCalendar.dateString(before) == "2026-09-01")
    #expect(attendanceCalendar.dateString(after) == "2026-10-01")
    let natural = attendanceCalendar.currentMonthlyAnchor(now: twentieth, basis: .calendarMonth)
    #expect(attendanceCalendar.dateString(natural) == "2026-09-01")
}

@Test func attendancePeriodsNavigateAcrossYearWithoutOmittingOrRepeatingDays() throws {
    let decemberTwentieth = try attendanceCalendar.date(from: "2025-12-20")
    let current = attendanceCalendar.currentMonthlyAnchor(now: decemberTwentieth, basis: .attendance)
    #expect(attendanceCalendar.dateString(current) == "2026-01-01")
    var selection = HistorySelection(mode: .month, anchor: current,
                                     calendar: attendanceCalendar, monthlyBasis: .attendance)
    let january = selection.range
    #expect(january == DateRange(from: "2025-12-20", through: "2026-01-19"))
    selection.move(by: -1)
    let december = selection.range
    #expect(december == DateRange(from: "2025-11-20", through: "2025-12-19"))
    let previousDates = try attendanceCalendar.dateStrings(from: december.from, through: december.through)
    let currentDates = try attendanceCalendar.dateStrings(from: january.from, through: january.through)
    let completeDates = try attendanceCalendar.dateStrings(from: december.from, through: january.through)
    #expect(previousDates + currentDates == completeDates)
    #expect(Set(previousDates).isDisjoint(with: Set(currentDates)))
    selection.move(by: 1)
    #expect(selection.range == january)
}

@Test func attendanceFebruaryLengthRespectsLeapYears() throws {
    let leapAnchor = try attendanceCalendar.date(from: "2024-03-01")
    let commonAnchor = try attendanceCalendar.date(from: "2025-03-01")
    let leap = attendanceCalendar.monthlyRange(containing: leapAnchor, basis: .attendance)
    let common = attendanceCalendar.monthlyRange(containing: commonAnchor, basis: .attendance)
    #expect(leap.from == "2024-02-20")
    #expect(leap.to == "2024-03-19")
    let leapDates = try attendanceCalendar.dateStrings(from: leap.from, through: leap.to)
    let commonDates = try attendanceCalendar.dateStrings(from: common.from, through: common.to)
    #expect(leapDates.count == 29)
    #expect(leapDates.contains("2024-02-29"))
    #expect(commonDates.count == 28)
}

@Test func attendanceDaysFollowLocalCalendarAcrossDaylightSaving() throws {
    let calendar = LocalDayCalendar(timeZone: TimeZone(identifier: "America/New_York")!)
    let anchor = try calendar.date(from: "2026-03-15")
    let range = calendar.monthlyRange(containing: anchor, basis: .attendance)
    #expect(range.from == "2026-02-20")
    #expect(range.to == "2026-03-19")
    let days = try calendar.dateStrings(from: range.from, through: range.to)
    #expect(days.count == 28)
    #expect(Set(days).count == 28)
    let dayBefore = try calendar.date(from: "2026-03-08")
    let dayAfter = try calendar.date(from: "2026-03-09")
    #expect(dayAfter.timeIntervalSince(dayBefore) == 82_800.0)
    let boundary = try calendar.date(from: "2026-03-20")
    let current = calendar.currentMonthlyAnchor(now: boundary, basis: .attendance)
    #expect(calendar.dateString(current) == "2026-04-01")
}

@Test func changingMonthlyBasisPreservesNaturalMonthAndOtherModes() throws {
    let anchor = try attendanceCalendar.date(from: "2026-09-29")
    var selection = HistorySelection(mode: .month, anchor: anchor, calendar: attendanceCalendar)
    let naturalRange = selection.range
    #expect(naturalRange == DateRange(from: "2026-09-01", through: "2026-09-30"))
    selection.monthlyBasis = .attendance
    #expect(selection.range == DateRange(from: "2026-08-20", through: "2026-09-19"))
    selection.monthlyBasis = .calendarMonth
    #expect(selection.range == naturalRange)
    selection.mode = .week
    let week = selection.range
    selection.monthlyBasis = .attendance
    #expect(selection.range == week)
    selection.mode = .thirtyDays
    let thirtyDays = selection.range
    selection.monthlyBasis = .calendarMonth
    #expect(selection.range == thirtyDays)
}

@Test func attendanceTrendEndsWithCurrentPeriodAndAssignsBoundaryDaysOnce() throws {
    try withAttendanceDatabase { store, dashboard in
        try attendanceEventDay("2025-11-19", hours: 12, store: store)
        try attendanceEventDay("2025-11-20", hours: 6, store: store)
        try attendanceEventDay("2025-12-19", hours: 8, store: store)
        try attendanceEventDay("2025-12-20", hours: 2, store: store)
        let now = try attendanceCalendar.date(from: "2025-12-20").addingTimeInterval(12 * 3600)
        try dashboard.confirmWork("2025-12-20", now: now)
        let excluded = try dashboard.monthlyTrend(count: 2, now: now, includeToday: false, basis: .attendance)
        let included = try dashboard.monthlyTrend(count: 2, now: now, includeToday: true, basis: .attendance)
        let months: [String] = included.map { $0.month }
        let days: [Int] = included.map { $0.summary.days }
        let totals: [Double] = included.map { $0.summary.totalDuration }
        let flags: [Bool] = included.map { $0.isCurrentMonth }
        let expectedMonths: [String] = ["2025-12", "2026-01"]
        let expectedDays: [Int] = [2, 1]
        let expectedTotals: [Double] = [50_400.0, 7_200.0]
        let expectedFlags: [Bool] = [false, true]
        #expect(months == expectedMonths)
        #expect(days == expectedDays)
        #expect(totals == expectedTotals)
        #expect(flags == expectedFlags)
        #expect(excluded.last?.summary.days == 0)
        #expect(excluded.last?.summary.totalDuration == 0.0)
        #expect(excluded.last?.summary.includesToday == false)
        #expect(included.last?.summary.averageDuration == 7_200.0)
        #expect(included.last?.summary.includesToday == true)
        // On the nineteenth the current period still belongs to December.
        let beforeBoundary = try attendanceCalendar.date(from: "2025-12-19").addingTimeInterval(23 * 3600)
        let before = try dashboard.monthlyTrend(count: 1, now: beforeBoundary, includeToday: true, basis: .attendance)
        #expect(before.last?.month == "2025-12")
        #expect(before.last?.summary.totalDuration == 50_400.0)
    }
}

@Test func attendanceTrendPreservesEmptyPeriodsAndDefaultsToCalendarMonths() throws {
    try withAttendanceDatabase { _, dashboard in
        let now = try attendanceCalendar.date(from: "2026-09-29")
        let trend = try dashboard.monthlyTrend(now: now, includeToday: false, basis: .attendance)
        #expect(trend.count == 6)
        #expect(trend.first?.month == "2026-05")
        #expect(trend.last?.month == "2026-10")
        #expect(trend.allSatisfy { $0.summary.days == 0 })
        let natural = try dashboard.monthlyTrend(now: now, includeToday: false)
        #expect(natural.first?.month == "2026-04")
        #expect(natural.last?.month == "2026-09")
    }
}

@Test func attendanceSummaryRetainsEditedDeletedAndTodayEligibility() throws {
    let anchor = try attendanceCalendar.date(from: "2026-09-01")
    let range = attendanceCalendar.monthlyRange(containing: anchor, basis: .attendance)
    let records = [
        DayStats(date: "2026-08-20", workDuration: 21_600.0, edited: true),
        DayStats(date: "2026-08-21", workDuration: 28_800.0, deleted: true),
        DayStats(date: "2026-09-18", workDuration: 0),
        DayStats(date: "2026-09-19", workDuration: 7_200.0, ongoing: true),
        DayStats(date: "2026-09-20", workDuration: 28_800.0),
    ]
    let period = records.filter { $0.date >= range.from && $0.date <= range.to }
    let completed = PeriodSummary(stats: period, today: "2026-09-19", includeToday: false)
    let live = PeriodSummary(stats: period, today: "2026-09-19", includeToday: true)
    #expect(completed.days == 1)
    #expect(completed.averageDuration == 21_600.0)
    #expect(live.days == 2)
    #expect(live.totalDuration == 28_800.0)
    #expect(live.averageDuration == 14_400.0)
}

@Test func settingsLoadOldMonthlyBasisAndRoundTripAttendanceChoice() throws {
    let old = Data(#"{"launchAtLogin":false,"includeTodayInAverage":true,"dailyGoalHours":7.5}"#.utf8)
    let decoded = try JSONDecoder().decode(AppSettings.self, from: old)
    #expect(decoded.monthlyBasis == .calendarMonth)
    #expect(decoded.dailyGoalHours == 7.5)
    let future = Data(#"{"monthlyBasis":"unknown"}"#.utf8)
    #expect(try JSONDecoder().decode(AppSettings.self, from: future).monthlyBasis == .calendarMonth)
    try withAttendanceDatabase { store, _ in
        let repository = SettingsRepository(store: store)
        try store.setMetadata("settings", value: String(decoding: old, as: UTF8.self))
        #expect(try repository.load() == decoded)
        var settings = decoded
        settings.monthlyBasis = .attendance
        try repository.save(settings)
        #expect(try repository.load() == settings)
        let serialized = try JSONEncoder().encode(settings)
        #expect(try JSONDecoder().decode(AppSettings.self, from: serialized) == settings)
    }
}
