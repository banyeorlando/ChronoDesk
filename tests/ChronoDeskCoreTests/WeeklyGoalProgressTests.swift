import Foundation
import Testing
@testable import ChronoDeskCore

private let weeklyGoalCalendar = LocalDayCalendar(timeZone: TimeZone(secondsFromGMT: 8 * 3600)!)

@Test func oldSettingsAcquireWeeklyGoalDefaultInPersistedRepresentation() throws {
    let decoded = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"dailyGoalHours":7.5}"#.utf8))
    let object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(decoded)) as? [String: Any])
    #expect(object["weeklyGoalHours"] as? Double == 10.5)
    #expect(decoded.dailyGoalHours == 7.5)
}

@Test func freshAndInvalidDailyGoalsUseTenHoursThirtyMinutesWhileExplicitOldGoalsSurvive() throws {
    #expect(AppSettings().dailyGoalHours == 10.5)
    #expect(AppSettings(dailyGoalHours: -.infinity).dailyGoalHours == 10.5)
    for value in [0.0, 7.5, 8.0] {
        let settings = try JSONDecoder().decode(AppSettings.self,
                                               from: Data("{\"dailyGoalHours\":\(value)}".utf8))
        #expect(settings.dailyGoalHours == value)
    }
}

@Test func weeklyGoalSubtractsTodayFromRequiredTotalAndIncludesEditedHistory() {
    let stats = [DayStats(date: "2026-09-28", workDuration: 9 * 3600),
                 DayStats(date: "2026-09-29", workDuration: 10 * 3600, edited: true),
                 DayStats(date: "2026-09-30", workDuration: 3 * 3600, ongoing: true)]
    let progress = WeeklyGoalProgress(stats: stats, today: "2026-09-30", targetHours: 10.5,
                                      calendar: weeklyGoalCalendar)
    #expect(progress.isEnabled)
    #expect(progress.targetDuration == 10.5 * 3600)
    #expect(progress.completedDays == 2)
    #expect(progress.requiredTodayDuration == 12.5 * 3600)
    #expect(progress.remainingDuration == 9.5 * 3600)
    #expect(abs(progress.projectedAverageDuration - 22 * 3600 / 3) < 0.001)
}

@Test func weeklyGoalCountsOnlyValidPositivePastDaysFromRollingWindow() {
    let stats = [DayStats(date: "2026-09-26", workDuration: 40 * 3600),
                 DayStats(date: "2026-09-27", workDuration: 7 * 3600),
                 DayStats(date: "2026-09-28", workDuration: 5 * 3600),
                 DayStats(date: "2026-09-29", workDuration: 6 * 3600, deleted: true),
                 DayStats(date: "2026-09-30", workDuration: 0),
                 DayStats(date: "2026-10-01", workDuration: .nan),
                 DayStats(date: "2026-10-02", workDuration: .infinity),
                 DayStats(date: "2026-10-04", workDuration: 40 * 3600),
                 DayStats(date: "invalid", workDuration: 40 * 3600)]
    let progress = WeeklyGoalProgress(stats: stats, today: "2026-10-03", targetHours: 10.5,
                                      calendar: weeklyGoalCalendar)
    #expect(progress.completedDays == 2)
    #expect(progress.requiredTodayDuration == 19.5 * 3600)
    #expect(progress.remainingDuration == 19.5 * 3600)
    #expect(progress.projectedAverageDuration == 4 * 3600)
}

@Test func weeklyGoalMondayRetainsPreviousSixDaysAcrossCalendarYear() {
    let progress = WeeklyGoalProgress(
        stats: [DayStats(date: "2026-12-28", workDuration: 20 * 3600),
                DayStats(date: "2026-12-29", workDuration: 8 * 3600),
                DayStats(date: "2027-01-03", workDuration: 9 * 3600),
                DayStats(date: "2027-01-04", workDuration: 4 * 3600)],
        today: "2027-01-04", targetHours: 10.5, calendar: weeklyGoalCalendar
    )
    #expect(progress.completedDays == 2)
    #expect(progress.requiredTodayDuration == 14.5 * 3600)
    #expect(progress.remainingDuration == 10.5 * 3600)
    #expect(progress.projectedAverageDuration == 7 * 3600)
}

@Test func weeklyGoalIncludesPreviousYearDaysInRollingWindow() {
    let progress = WeeklyGoalProgress(
        stats: [DayStats(date: "2026-12-28", workDuration: 8 * 3600),
                DayStats(date: "2026-12-31", workDuration: 9 * 3600),
                DayStats(date: "2027-01-01", workDuration: 7 * 3600)],
        today: "2027-01-01", targetHours: 10.5, calendar: weeklyGoalCalendar
    )
    #expect(progress.completedDays == 2)
    #expect(progress.requiredTodayDuration == 14.5 * 3600)
    #expect(progress.remainingDuration == 7.5 * 3600)
}

@Test func weeklyGoalDropsTheOldestDateWhenTheWindowAdvancesAcrossMonths() {
    let stats = [DayStats(date: "2026-09-24", workDuration: 23 * 3600),
                 DayStats(date: "2026-09-25", workDuration: 8 * 3600),
                 DayStats(date: "2026-09-30", workDuration: 9 * 3600),
                 DayStats(date: "2026-10-01", workDuration: 3 * 3600),
                 DayStats(date: "2026-10-02", workDuration: 2 * 3600)]
    let first = WeeklyGoalProgress(stats: stats, today: "2026-10-01", targetHours: 10.5, calendar: weeklyGoalCalendar)
    #expect(first.completedDays == 2)
    #expect(first.requiredTodayDuration == 14.5 * 3600)
    #expect(first.remainingDuration == 11.5 * 3600)
    let next = WeeklyGoalProgress(stats: stats, today: "2026-10-02", targetHours: 10.5, calendar: weeklyGoalCalendar)
    #expect(next.completedDays == 2)
    #expect(next.requiredTodayDuration == 19.5 * 3600)
    #expect(next.remainingDuration == 17.5 * 3600)
}

@Test(arguments: ["2026-03-09", "2026-11-02"])
func weeklyGoalWindowUsesLocalDatesAcrossDaylightSaving(_ today: String) throws {
    let calendar = LocalDayCalendar(timeZone: TimeZone(identifier: "America/New_York")!)
    let date = try calendar.date(from: today)
    let range = WeeklyGoalProgress.range(containing: date, calendar: calendar)
    #expect(range.through == today)
    #expect(range.from == calendar.dateString(calendar.addingDays(-6, to: date)))
    #expect(try calendar.dateStrings(from: range.from, through: range.through).count == 7)
    let progress = WeeklyGoalProgress(
        stats: [DayStats(date: calendar.dateString(calendar.addingDays(-7, to: date)), workDuration: 23 * 3600),
                DayStats(date: calendar.dateString(calendar.addingDays(-6, to: date)), workDuration: 8 * 3600),
                DayStats(date: calendar.dateString(calendar.addingDays(-1, to: date)), workDuration: 9 * 3600),
                DayStats(date: today, workDuration: 4 * 3600)],
        today: today, targetHours: 10.5, calendar: calendar)
    #expect(progress.completedDays == 2)
    #expect(progress.requiredTodayDuration == 14.5 * 3600)
    #expect(progress.remainingDuration == 10.5 * 3600)
}

@Test func weeklyGoalOnSundayCountsRecordedWeekendDays() {
    let progress = WeeklyGoalProgress(
        stats: [DayStats(date: "2026-10-02", workDuration: 10 * 3600),
                DayStats(date: "2026-10-03", workDuration: 11 * 3600),
                DayStats(date: "2026-10-04", workDuration: 1 * 3600)],
        today: "2026-10-04", targetHours: 10.5, calendar: weeklyGoalCalendar
    )
    #expect(progress.completedDays == 2)
    #expect(progress.requiredTodayDuration == 10.5 * 3600)
    #expect(progress.remainingDuration == 9.5 * 3600)
}

@Test func weeklyGoalWithoutPastRecordsUsesTodayAsProspectiveFirstDay() {
    let progress = WeeklyGoalProgress(stats: [], today: "2026-09-30", targetHours: 10.5,
                                      calendar: weeklyGoalCalendar)
    #expect(progress.completedDays == 0)
    #expect(progress.remainingDuration == 10.5 * 3600)
    #expect(progress.projectedAverageDuration == 0)
}

@Test func weeklyGoalClampsMetTargetsToZeroRemaining() {
    for todayHours in [10.5, 12] {
        let progress = WeeklyGoalProgress(
            stats: [DayStats(date: "2026-09-28", workDuration: 10.5 * 3600),
                    DayStats(date: "2026-09-29", workDuration: todayHours * 3600)],
            today: "2026-09-29", targetHours: 10.5, calendar: weeklyGoalCalendar
        )
        #expect(progress.remainingDuration == 0)
        #expect(progress.projectedAverageDuration >= progress.targetDuration)
    }
    let surplus = WeeklyGoalProgress(stats: [DayStats(date: "2026-09-28", workDuration: 22 * 3600)],
                                      today: "2026-09-29", targetHours: 10.5, calendar: weeklyGoalCalendar)
    #expect(surplus.requiredTodayDuration == 0)
    #expect(surplus.remainingDuration == 0)
}

@Test func weeklyGoalPreservesRequiredWorkLongerThanOneDay() {
    let progress = WeeklyGoalProgress(
        stats: ["2026-09-28", "2026-09-29", "2026-09-30", "2026-10-01"].map {
            DayStats(date: $0, workDuration: 1 * 3600)
        }, today: "2026-10-02", targetHours: 10.5, calendar: weeklyGoalCalendar
    )
    #expect(progress.requiredTodayDuration == 48.5 * 3600)
    #expect(progress.remainingDuration == 48.5 * 3600)
}

@Test func weeklyGoalDeletedTodayRequiresRestorationAndNeverUsesItsDuration() {
    let progress = WeeklyGoalProgress(
        stats: [DayStats(date: "2026-09-28", workDuration: 8 * 3600),
                DayStats(date: "2026-09-29", workDuration: 20 * 3600, deleted: true)],
        today: "2026-09-29", targetHours: 10.5, calendar: weeklyGoalCalendar
    )
    #expect(progress.todayDeleted)
    #expect(progress.completedDays == 1)
    #expect(progress.requiredTodayDuration == 0)
    #expect(progress.remainingDuration == 0)
    #expect(progress.projectedAverageDuration == 0)
}

@Test func disabledWeeklyGoalHasNoRequiredOrRemainingDuration() {
    let progress = WeeklyGoalProgress(stats: [], today: "2026-09-30", targetHours: 0,
                                      calendar: weeklyGoalCalendar)
    #expect(!progress.isEnabled)
    #expect(progress.targetDuration == 0)
    #expect(progress.requiredTodayDuration == 0)
    #expect(progress.remainingDuration == 0)
}

@Test func weeklyGoalIgnoresInvalidTodayDuration() {
    for value in [Double.nan, .infinity, -3600] {
        let progress = WeeklyGoalProgress(stats: [DayStats(date: "2026-09-30", workDuration: value)],
                                          today: "2026-09-30", targetHours: 10.5, calendar: weeklyGoalCalendar)
        #expect(progress.remainingDuration == 10.5 * 3600)
        #expect(progress.projectedAverageDuration == 0)
    }
}

@Test func weeklyGoalSettingsNormalizeAndPersistCustomMinutes() throws {
    #expect(AppSettings(weeklyGoalHours: -.infinity).weeklyGoalHours == 10.5)
    #expect(AppSettings(weeklyGoalHours: .nan).weeklyGoalHours == 10.5)
    #expect(AppSettings(weeklyGoalHours: -1).weeklyGoalHours == 10.5)
    for value in [0.0, 10.5, 11.0, Double(9 * 60 + 17) / 60] {
        let settings = AppSettings(weeklyGoalHours: value)
        #expect(try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings)) == settings)
    }
}

@Test func weeklyGoalExactCustomMinuteTargetsDoNotLeaveFractionalSecondsRemaining() {
    for minutes in [17, 31, 33, 9 * 60 + 17] {
        let exactDuration = Double(minutes * 60)
        let progress = WeeklyGoalProgress(
            stats: [DayStats(date: "2026-09-28", workDuration: exactDuration)],
            today: "2026-09-28", targetHours: Double(minutes) / 60, calendar: weeklyGoalCalendar
        )
        #expect(progress.targetDuration == exactDuration)
        #expect(progress.remainingDuration == 0)
        #expect(progress.projectedAverageDuration >= progress.targetDuration)
    }
}

@Test func weeklyGoalExactCustomMinuteTargetsRemainMetAcrossMultipleRecordedDays() {
    let exactDuration = 31.0 * 60
    let progress = WeeklyGoalProgress(
        stats: ["2026-09-28", "2026-09-29", "2026-09-30"].map {
            DayStats(date: $0, workDuration: exactDuration)
        }, today: "2026-09-30", targetHours: 31.0 / 60, calendar: weeklyGoalCalendar
    )
    #expect(progress.completedDays == 2)
    #expect(progress.requiredTodayDuration == exactDuration)
    #expect(progress.remainingDuration == 0)
    #expect(progress.projectedAverageDuration >= progress.targetDuration)
}
