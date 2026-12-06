import Foundation
import Testing
@testable import ChronoDeskCore

private let forecastCalendar = LocalDayCalendar(timeZone: TimeZone(identifier: "Asia/Shanghai")!)

private func forecastDate(_ value: String) -> Date {
    ISO8601DateFormatter().date(from: value)!
}

private func forecastDay(now: Date = forecastDate("2026-11-13T17:24:00+08:00"),
                         duration: TimeInterval = 8 * 3600 + 18 * 60, ongoing: Bool = true,
                         overrideEnd: Date? = nil) -> DayStats {
    DayStats(date: "2026-11-13", workDuration: duration,
             firstUnlock: forecastDate("2026-11-13T09:06:00+08:00"), lastLock: now,
             ongoing: ongoing, edited: overrideEnd != nil, overrideEnd: overrideEnd)
}

@Test func goalForecastPredictsExactCompletionFromRemainingWork() {
    let now = forecastDate("2026-11-13T17:24:00+08:00")
    let forecast = GoalForecast(today: forecastDay(), requiredTodayDuration: 10.5 * 3600,
                                enabled: true, now: now, calendar: forecastCalendar)
    #expect(forecast.state == .estimated)
    #expect(forecast.remainingDuration == 2 * 3600 + 12 * 60)
    #expect(forecast.estimatedAt == forecastDate("2026-11-13T19:36:00+08:00"))
}

@Test func goalForecastPreservesSubminutePrecisionWithoutPrematureCompletion() {
    let now = forecastDate("2026-11-13T19:35:45+08:00")
    let forecast = GoalForecast(today: forecastDay(now: now, duration: 10.5 * 3600 - 15),
                                requiredTodayDuration: 10.5 * 3600, enabled: true,
                                now: now, calendar: forecastCalendar)
    #expect(forecast.state == .estimated)
    #expect(forecast.remainingDuration == 15)
    #expect(forecast.estimatedAt == forecastDate("2026-11-13T19:36:00+08:00"))
}

@Test func goalForecastCanUseTheIndependentRollingGoalRequirement() {
    let now = forecastDate("2026-11-13T17:24:00+08:00")
    let forecast = GoalForecast(today: forecastDay(), requiredTodayDuration: 13 * 3600,
                                enabled: true, now: now, calendar: forecastCalendar)
    #expect(forecast.estimatedAt == forecastDate("2026-11-13T22:06:00+08:00"))
}

@Test func goalForecastDoesNotProjectWhileTheDayIsLockedOrManuallyEnded() {
    let now = forecastDate("2026-11-13T17:24:00+08:00")
    let locked = GoalForecast(today: forecastDay(ongoing: false), requiredTodayDuration: 10.5 * 3600,
                              enabled: true, now: now, calendar: forecastCalendar)
    #expect(locked.state == .locked)
    #expect(locked.estimatedAt == nil)
    let ended = GoalForecast(today: forecastDay(ongoing: false, overrideEnd: now),
                             requiredTodayDuration: 10.5 * 3600, enabled: true,
                             now: now, calendar: forecastCalendar)
    #expect(ended.state == .ended)
    #expect(ended.remainingDuration == 2 * 3600 + 12 * 60)
    #expect(ended.estimatedAt == nil)
}

@Test func goalForecastMetTargetsRemainMetAfterLockingOrEnding() {
    let now = forecastDate("2026-11-13T20:00:00+08:00")
    for day in [forecastDay(now: now, duration: 11 * 3600, ongoing: false),
                forecastDay(now: now, duration: 11 * 3600, ongoing: false, overrideEnd: now)] {
        let forecast = GoalForecast(today: day, requiredTodayDuration: 10.5 * 3600,
                                    enabled: true, now: now, calendar: forecastCalendar)
        #expect(forecast.state == .met)
        #expect(forecast.remainingDuration == 0)
        #expect(forecast.estimatedAt == nil)
    }
}

@Test func goalForecastDisabledDeletedAndMissingRecordsHaveNoTimeEstimate() {
    let now = forecastDate("2026-11-13T17:24:00+08:00")
    let disabled = GoalForecast(today: forecastDay(), requiredTodayDuration: 0, enabled: false,
                                now: now, calendar: forecastCalendar)
    #expect(disabled.state == .disabled)
    let deleted = GoalForecast(today: DayStats(date: "2026-11-13", workDuration: 0, deleted: true),
                               requiredTodayDuration: 10.5 * 3600, enabled: true,
                               now: now, calendar: forecastCalendar)
    #expect(deleted.state == .deleted)
    let missing = GoalForecast(today: DayStats(date: "2026-11-13", workDuration: 0),
                               requiredTodayDuration: 10.5 * 3600, enabled: true,
                               now: now, calendar: forecastCalendar)
    #expect(missing.state == .notStarted)
    #expect([disabled, deleted, missing].allSatisfy { $0.estimatedAt == nil })
}

@Test func goalForecastDoesNotClaimMetOrEstimatedDuringRecordingFailures() {
    let now = forecastDate("2026-11-13T17:24:00+08:00")
    for duration in [8 * 3600.0, 12 * 3600.0] {
        let forecast = GoalForecast(today: forecastDay(duration: duration), requiredTodayDuration: 10.5 * 3600,
                                    enabled: true, now: now, recordingHealthy: false, calendar: forecastCalendar)
        #expect(forecast.state == .unavailable)
        #expect(forecast.estimatedAt == nil)
    }
}

@Test func goalForecastRejectsDifferentDatesAndNonfiniteInput() {
    let now = forecastDate("2026-11-13T17:24:00+08:00")
    let past = GoalForecast(today: DayStats(date: "2026-11-12", workDuration: 12 * 3600),
                            requiredTodayDuration: 10.5 * 3600, enabled: true,
                            now: now, calendar: forecastCalendar)
    #expect(past.state == .unavailable)
    for target in [Double.nan, Double.infinity, -1] {
        let forecast = GoalForecast(today: forecastDay(), requiredTodayDuration: target,
                                    enabled: true, now: now, calendar: forecastCalendar)
        #expect(forecast.state == .unavailable)
        #expect(forecast.estimatedAt == nil)
    }
    let invalidWork = GoalForecast(today: forecastDay(duration: .nan), requiredTodayDuration: 10.5 * 3600,
                                   enabled: true, now: now, calendar: forecastCalendar)
    #expect(invalidWork.state == .unavailable)
}

@Test func goalForecastDoesNotCrossTheLocalMidnightBoundary() {
    let now = forecastDate("2026-11-13T23:59:00+08:00")
    for remaining in [60.0, 120.0, 100 * 3600.0] {
        let forecast = GoalForecast(today: forecastDay(now: now, duration: 3600),
                                    requiredTodayDuration: 3600 + remaining,
                                    enabled: true, now: now, calendar: forecastCalendar)
        #expect(forecast.state == .beyondDay)
        #expect(forecast.estimatedAt == nil)
    }
}

@Test func goalForecastUsesActualLocalDayLengthAcrossDaylightSaving() {
    let calendar = LocalDayCalendar(timeZone: TimeZone(identifier: "America/New_York")!)
    let now = forecastDate("2026-03-08T01:30:00-05:00")
    let day = DayStats(date: "2026-03-08", workDuration: 3600,
                       firstUnlock: now.addingTimeInterval(-3600), lastLock: now, ongoing: true)
    let forecast = GoalForecast(today: day, requiredTodayDuration: 2 * 3600,
                                enabled: true, now: now, calendar: calendar)
    #expect(forecast.estimatedAt == forecastDate("2026-03-08T03:30:00-04:00"))
    let tooLate = GoalForecast(today: day, requiredTodayDuration: 23 * 3600,
                               enabled: true, now: now, calendar: calendar)
    #expect(tooLate.state == .beyondDay)
}
