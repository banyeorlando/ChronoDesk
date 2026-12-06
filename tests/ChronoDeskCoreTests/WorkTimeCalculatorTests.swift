import Foundation
import Testing
@testable import ChronoDeskCore

private let zone = TimeZone(secondsFromGMT: 8 * 3_600)!

private var localCalendar: LocalDayCalendar {
    LocalDayCalendar(timeZone: zone)
}

private func date(_ text: String, _ hour: Int = 0, _ minute: Int = 0) -> Date {
    let parts = text.split(separator: "-").compactMap { Int($0) }
    var components = DateComponents()
    components.calendar = localCalendar.calendar
    components.timeZone = zone
    components.year = parts[0]
    components.month = parts[1]
    components.day = parts[2]
    components.hour = hour
    components.minute = minute
    return components.date!
}

private func event(_ day: String, _ hour: Int, _ kind: WorkEvent.Kind) -> WorkEvent {
    WorkEvent(timestamp: date(day, hour), kind: kind, source: "test")
}

@Test func workTimeSpansFromFirstUnlockToLastLock() throws {
    let calculator = WorkTimeCalculator(calendar: localCalendar)
    let events = [
        event("2026-08-10", 9, .unlock),
        event("2026-08-10", 12, .lock),
        event("2026-08-10", 13, .unlock),
        event("2026-08-10", 18, .lock),
    ]

    let stats = try calculator.stats(
        events: events,
        date: "2026-08-10",
        now: date("2026-08-11")
    )

    #expect(abs(stats.workDuration - 9 * 3_600) < 0.001)
    #expect(stats.firstUnlock == date("2026-08-10", 9))
    #expect(stats.lastLock == date("2026-08-10", 18))
    #expect(!stats.ongoing)
    #expect(!stats.edited)
}

@Test func openSessionIsClippedToTheSelectedDay() throws {
    let calculator = WorkTimeCalculator(calendar: localCalendar)
    let events = [event("2026-08-09", 23, .unlock)]

    let stats = try calculator.stats(
        events: events,
        date: "2026-08-10",
        now: date("2026-08-10", 11)
    )

    #expect(abs(stats.workDuration - 11 * 3_600) < 0.001)
    #expect(stats.firstUnlock == date("2026-08-10"))
    #expect(stats.ongoing)
}

@Test func manualEndpointsOverrideAutomaticValues() throws {
    let calculator = WorkTimeCalculator(calendar: localCalendar)
    let stats = try calculator.stats(
        events: [
            event("2026-08-10", 9, .unlock),
            event("2026-08-10", 17, .lock),
        ],
        date: "2026-08-10",
        now: date("2026-08-11"),
        override: DayOverride(
            start: date("2026-08-10", 8),
            end: date("2026-08-10", 18)
        )
    )

    #expect(abs(stats.workDuration - 10 * 3_600) < 0.001)
    #expect(stats.edited)
    #expect(!stats.ongoing)
}

@Test func suppressedDayHidesEventsAndManualOverrides() throws {
    let calculator = WorkTimeCalculator(calendar: localCalendar)
    let stats = try calculator.stats(
        events: [
            event("2026-08-10", 9, .unlock),
            event("2026-08-10", 18, .lock),
        ],
        date: "2026-08-10",
        now: date("2026-08-11"),
        override: DayOverride(
            start: date("2026-08-10", 8),
            end: date("2026-08-10", 19)
        ),
        suppressed: true
    )

    #expect(stats.deleted)
    #expect(stats.workDuration == 0)
    #expect(stats.firstUnlock == nil)
    #expect(stats.lastLock == nil)
    #expect(!stats.ongoing)
    #expect(!stats.edited)
}

@Test func weeklyAverageExcludesTodayUnlessEnabled() {
    let calculator = WorkTimeCalculator(calendar: localCalendar)
    let stats = [
        DayStats(date: "2026-08-03", workDuration: 8 * 3_600),
        DayStats(date: "2026-08-04", workDuration: 10 * 3_600),
        DayStats(date: "2026-08-05", workDuration: 4 * 3_600),
    ]

    let excluded = calculator.weekAverage(
        stats: stats,
        today: "2026-08-05",
        includeToday: false
    )
    let included = calculator.weekAverage(
        stats: stats,
        today: "2026-08-05",
        includeToday: true
    )

    #expect(abs(excluded.averageDuration - 9 * 3_600) < 0.001)
    #expect(excluded.days == 2)
    #expect(!excluded.includesToday)
    #expect(abs(included.averageDuration - 22 * 3_600 / 3) < 0.001)
    #expect(included.days == 3)
    #expect(included.includesToday)
}

@Test func invalidDateIsRejectedInsteadOfNormalizing() {
    let calculator = WorkTimeCalculator(calendar: localCalendar)

    #expect(throws: (any Error).self) {
        try calculator.stats(events: [], date: "2026-02-31", now: date("2026-03-01"))
    }
}
