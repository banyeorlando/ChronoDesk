import Foundation
import Testing
@testable import ChronoDeskCore

private let achievementCalendar = LocalDayCalendar(timeZone: TimeZone(identifier: "Asia/Shanghai")!)

private final class AchievementFixture {
    let suite = "chronodesk-goal-reminder-tests-" + UUID().uuidString
    let defaults: UserDefaults
    let reminder: GoalAchievementReminder
    let now: Date

    init() throws {
        defaults = try #require(UserDefaults(suiteName: suite))
        reminder = GoalAchievementReminder(defaults: defaults)
        now = try achievementCalendar.date(from: "2026-11-13").addingTimeInterval(19 * 3600)
    }

    deinit { defaults.removePersistentDomain(forName: suite) }

    func forecasts(met: Set<WorkGoalKind>, at date: Date? = nil, healthy: Bool = true) -> [WorkGoalKind: GoalForecast] {
        let date = date ?? now
        return Dictionary(uniqueKeysWithValues: WorkGoalKind.allCases.map { kind in
            let day = DayStats(date: achievementCalendar.dateString(date), workDuration: met.contains(kind) ? 11 * 3600 : 10 * 3600,
                               firstUnlock: date.addingTimeInterval(-11 * 3600), lastLock: date, ongoing: true)
            return (kind, GoalForecast(today: day, requiredTodayDuration: 10.5 * 3600, enabled: true,
                                       now: date, recordingHealthy: healthy, calendar: achievementCalendar))
        })
    }

    func observe(met: Set<WorkGoalKind>, enabled: Set<WorkGoalKind> = [.daily, .weekly],
                 canPresent: Bool = true, at date: Date? = nil, using other: GoalAchievementReminder? = nil,
                 healthy: Bool = true) -> Set<WorkGoalKind> {
        let date = date ?? now
        return (other ?? reminder).observe(at: date, forecasts: forecasts(met: met, at: date, healthy: healthy),
                                           enabled: enabled, canPresent: canPresent, calendar: achievementCalendar)
    }
}

@Test func goalAchievementReminderDoesNotReplayAlreadyMetGoalsOnFirstObservation() throws {
    let f = try AchievementFixture()
    #expect(f.observe(met: [.daily, .weekly]).isEmpty)
    #expect(f.observe(met: [.daily, .weekly]).isEmpty)
}

@Test func goalAchievementReminderCombinesSimultaneousCrossingsAndReservesOnlyOnce() throws {
    let f = try AchievementFixture()
    #expect(f.observe(met: []).isEmpty)
    #expect(f.observe(met: [.daily, .weekly]) == [.daily, .weekly])
    #expect(f.observe(met: [.daily, .weekly]).isEmpty)
    f.reminder.didPresent([.daily, .weekly], at: f.now, calendar: achievementCalendar)
    #expect(f.observe(met: []).isEmpty)
    #expect(f.observe(met: [.daily, .weekly]).isEmpty)
}

@Test func goalAchievementReminderCanPresentEachGoalAtItsOwnCrossing() throws {
    let f = try AchievementFixture()
    #expect(f.observe(met: []).isEmpty)
    #expect(f.observe(met: [.daily]) == [.daily])
    f.reminder.didPresent([.daily], at: f.now, calendar: achievementCalendar)
    #expect(f.observe(met: [.daily, .weekly]) == [.weekly])
}

@Test func goalAchievementReminderEnablingAMetGoalDoesNotBackfill() throws {
    let f = try AchievementFixture()
    #expect(f.observe(met: [], enabled: []).isEmpty)
    #expect(f.observe(met: [.daily], enabled: []).isEmpty)
    #expect(f.observe(met: [.daily], enabled: [.daily]).isEmpty)
    #expect(f.observe(met: [.daily], enabled: [.daily]).isEmpty)
}

@Test func goalAchievementReminderWaitsForAnActiveSessionWithoutLosingTheCrossing() throws {
    let f = try AchievementFixture()
    #expect(f.observe(met: []).isEmpty)
    #expect(f.observe(met: [.daily], canPresent: false).isEmpty)
    #expect(f.observe(met: [.daily], canPresent: false).isEmpty)
    #expect(f.observe(met: [.daily], canPresent: true) == [.daily])
    #expect(f.observe(met: [.daily], canPresent: true).isEmpty)
}

@Test func goalAchievementReminderOnlyPersistsAVisiblePresentation() throws {
    let f = try AchievementFixture()
    #expect(f.observe(met: []).isEmpty)
    #expect(f.observe(met: [.daily]) == [.daily])
    let restarted = GoalAchievementReminder(defaults: f.defaults)
    #expect(f.observe(met: [], using: restarted).isEmpty)
    #expect(f.observe(met: [.daily], using: restarted) == [.daily])
    restarted.didPresent([.daily], at: f.now, calendar: achievementCalendar)
    let again = GoalAchievementReminder(defaults: f.defaults)
    #expect(f.observe(met: [], using: again).isEmpty)
    #expect(f.observe(met: [.daily], using: again).isEmpty)
}

@Test func goalAchievementReminderRequeuesAnUnshownBatchWhenTheSessionLocks() throws {
    let f = try AchievementFixture()
    #expect(f.observe(met: []).isEmpty)
    #expect(f.observe(met: [.daily]) == [.daily])
    #expect(f.observe(met: [.daily], canPresent: false).isEmpty)
    #expect(f.observe(met: [.daily], canPresent: true) == [.daily])
    #expect(f.observe(met: [.daily], canPresent: true).isEmpty)
    f.reminder.didPresent([.daily], at: f.now, calendar: achievementCalendar)
    #expect(f.observe(met: [.daily], canPresent: false).isEmpty)
    #expect(f.observe(met: [.daily], canPresent: true).isEmpty)
}

@Test func goalAchievementReminderResettingObservationDoesNotResetDailyDeduplication() throws {
    let f = try AchievementFixture()
    #expect(f.observe(met: []).isEmpty)
    #expect(f.observe(met: [.daily]) == [.daily])
    f.reminder.didPresent([.daily], at: f.now, calendar: achievementCalendar)
    f.reminder.resetObservation()
    #expect(f.observe(met: [.daily, .weekly]).isEmpty)
    #expect(f.observe(met: []).isEmpty)
    #expect(f.observe(met: [.daily, .weekly]) == [.weekly])
}

@Test func goalAchievementReminderDisablingCancelsAnUnpresentedCrossing() throws {
    let f = try AchievementFixture()
    #expect(f.observe(met: []).isEmpty)
    #expect(f.observe(met: [.daily], canPresent: false).isEmpty)
    #expect(f.observe(met: [.daily], enabled: []).isEmpty)
    #expect(f.observe(met: [.daily], enabled: [.daily]).isEmpty)
}

@Test func goalAchievementReminderDoesNotInferACrossingAcrossUnreliableData() throws {
    let f = try AchievementFixture()
    #expect(f.observe(met: []).isEmpty)
    #expect(f.observe(met: [.daily], healthy: false).isEmpty)
    #expect(f.observe(met: [.daily], healthy: true).isEmpty)
}

@Test func goalAchievementReminderUsesLocalDayAndRetainsPastDaysAfterClockRollback() throws {
    let f = try AchievementFixture()
    for date in [f.now, achievementCalendar.addingDays(1, to: f.now)] {
        #expect(f.observe(met: [], at: date).isEmpty)
        #expect(f.observe(met: [.daily], at: date) == [.daily])
        f.reminder.didPresent([.daily], at: date, calendar: achievementCalendar)
    }
    #expect(f.observe(met: [], at: f.now).isEmpty)
    #expect(f.observe(met: [.daily], at: f.now).isEmpty)
}

@Test func goalAchievementReminderDropsPendingGoalsAtMidnight() throws {
    let f = try AchievementFixture()
    #expect(f.observe(met: []).isEmpty)
    #expect(f.observe(met: [.daily], canPresent: false).isEmpty)
    let tomorrow = achievementCalendar.addingDays(1, to: f.now)
    #expect(f.observe(met: [.daily], at: tomorrow).isEmpty)
    #expect(f.observe(met: [], at: tomorrow).isEmpty)
    #expect(f.observe(met: [.daily], at: tomorrow) == [.daily])
}

@Test func goalAchievementReminderTreatsBothRepeatedDSTHoursAsOneLocalDay() throws {
    let f = try AchievementFixture()
    let calendar = LocalDayCalendar(timeZone: TimeZone(identifier: "America/New_York")!)
    let first = ISO8601DateFormatter().date(from: "2026-11-01T01:30:00-04:00")!
    let repeated = ISO8601DateFormatter().date(from: "2026-11-01T01:30:00-05:00")!
    func forecasts(_ met: Bool, _ now: Date) -> [WorkGoalKind: GoalForecast] {
        let day = DayStats(date: calendar.dateString(now), workDuration: met ? 2 * 3600 : 3600,
                           firstUnlock: now.addingTimeInterval(-3600), lastLock: now, ongoing: true)
        return [.daily: GoalForecast(today: day, requiredTodayDuration: 1.5 * 3600, enabled: true,
                                     now: now, calendar: calendar)]
    }
    #expect(f.reminder.observe(at: first, forecasts: forecasts(false, first), enabled: [.daily], canPresent: true, calendar: calendar).isEmpty)
    #expect(f.reminder.observe(at: first, forecasts: forecasts(true, first), enabled: [.daily], canPresent: true, calendar: calendar) == [.daily])
    f.reminder.didPresent([.daily], at: first, calendar: calendar)
    #expect(f.reminder.observe(at: repeated, forecasts: forecasts(false, repeated), enabled: [.daily], canPresent: true, calendar: calendar).isEmpty)
    #expect(f.reminder.observe(at: repeated, forecasts: forecasts(true, repeated), enabled: [.daily], canPresent: true, calendar: calendar).isEmpty)
}
