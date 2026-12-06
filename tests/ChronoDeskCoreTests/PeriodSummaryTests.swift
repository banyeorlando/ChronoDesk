import Foundation
import Testing
@testable import ChronoDeskCore

@Test func periodSummaryUsesOnlyEligibleRecordedDatesForEveryMetric() {
    let days = [
        DayStats(date: "2026-09-05", workDuration: 6 * 3600, workConfirmation: .confirmed),
        DayStats(date: "2026-09-06", workDuration: 10 * 3600, edited: true, workConfirmation: .confirmed),
        DayStats(date: "2026-09-07", workDuration: 0),
        DayStats(date: "2026-09-08", workDuration: 8 * 3600, deleted: true),
        DayStats(date: "2026-09-09", workDuration: 2 * 3600, ongoing: true),
        DayStats(date: "2026-09-10", workDuration: 8 * 3600),
    ]
    let completed = PeriodSummary(stats: days, today: "2026-09-09", includeToday: false)
    #expect(completed.totalDuration == 16 * 3600)
    #expect(completed.averageDuration == 8 * 3600)
    #expect(completed.days == 2)
    #expect(!completed.includesToday)
    let live = PeriodSummary(stats: days, today: "2026-09-09", includeToday: true)
    #expect(live.totalDuration == 18 * 3600)
    #expect(live.averageDuration == 6 * 3600)
    #expect(live.days == 3)
    #expect(live.includesToday)
}

@Test func emptyPeriodHasNoDenominatorAndNoInvalidAverage() {
    let summary = PeriodSummary(stats: [
        DayStats(date: "2026-09-01", workDuration: .nan),
        DayStats(date: "2026-09-02", workDuration: -3600),
    ], today: "2026-09-09", includeToday: true)
    #expect(summary.days == 0)
    #expect(summary.averageDuration == 0)
    #expect(summary.totalDuration == 0)
    #expect(!summary.includesToday)
}

@Test func extendedCSVIncludesUTCEventsEligibilityAndDistinctStatuses() throws {
    let calendar = LocalDayCalendar(timeZone: TimeZone(secondsFromGMT: 8 * 3600)!)
    let start = try calendar.date(from: "2026-09-07").addingTimeInterval(9 * 3600)
    let stats = [
        DayStats(date: "2026-09-07", workDuration: 8 * 3600, firstUnlock: start,
                 lastLock: start.addingTimeInterval(8 * 3600), edited: true),
        DayStats(date: "2026-09-08", workDuration: 0, deleted: true),
        DayStats(date: "2026-09-09", workDuration: 2 * 3600, ongoing: true),
        DayStats(date: "2026-09-10", workDuration: 0),
    ]
    let csv = CSVExporter.string(from: stats, today: "2026-09-09", includeToday: false)
    #expect(csv.hasPrefix("date,weekday,first_start,last_end,work_hours,status,included_in_average,calculation_basis\n"))
    #expect(csv.contains("2026-09-07,Monday,2026-09-07T01:00:00Z,2026-09-07T09:00:00Z,8.00,edited,true,"))
    #expect(csv.contains("2026-09-08,Tuesday,,,0.00,deleted,false,"))
    #expect(csv.contains("2026-09-09,Wednesday,,,2.00,ongoing,false,"))
    #expect(csv.contains("2026-09-10,Thursday,,,0.00,no_record,false,"))
    #expect(csv.contains("timestamps=UTC;date=recorded_local_day"))
    #expect(CSVExporter.string(from: stats, today: "2026-09-09", includeToday: true)
        .contains("2026-09-09,Wednesday,,,2.00,ongoing,true,"))
}

@Test func oldCodableSettingsGainDefaultDailyGoalWithoutLosingValues() throws {
    let old = Data(#"{"launchAtLogin":false,"includeTodayInAverage":true}"#.utf8)
    let settings = try JSONDecoder().decode(AppSettings.self, from: old)
    #expect(settings == AppSettings(launchAtLogin: false, includeTodayInAverage: true, dailyGoalHours: 10.5))
    let disabled = AppSettings(dailyGoalHours: 0)
    #expect(try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(disabled)) == disabled)
    #expect(AppSettings(dailyGoalHours: -.infinity).dailyGoalHours == 10.5)
}
