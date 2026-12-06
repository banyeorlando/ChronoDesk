import Foundation
import Testing
@testable import ChronoDeskCore

private let axisCalendar = LocalDayCalendar(timeZone: TimeZone(identifier: "Asia/Shanghai")!)

private func axisDay(_ date: String = "2026-11-13", start: Double, deleted: Bool = false,
                     confirmation: WorkConfirmation = .notRequired) throws -> DayStats {
    let day = try axisCalendar.date(from: date)
    return DayStats(date: date, workDuration: 3600,
                    firstUnlock: day.addingTimeInterval(start * 3600), lastLock: day.addingTimeInterval((start + 1) * 3600),
                    deleted: deleted, workConfirmation: confirmation)
}

@Test func timeAxisDefaultsToNineThroughMidnightWithThreeHourTicks() throws {
    let axis = WorkTimeAxis(stats: [try axisDay(start: 10.1)], today: "2026-11-15", calendar: axisCalendar)
    #expect(axis.startHour == 9)
    #expect(axis.ticks == [9, 12, 15, 18, 21, 24])
}

@Test func timeAxisExpandsAllRowsTogetherForAnEarlyRecordedStart() throws {
    let axis = WorkTimeAxis(stats: [try axisDay(start: 7.75), try axisDay("2026-11-12", start: 10)],
                            today: "2026-11-15", calendar: axisCalendar)
    #expect(axis.startHour == 6)
    #expect(axis.ticks == [6, 9, 12, 15, 18, 21, 24])
}

@Test func timeAxisIgnoresUnconfirmedDeletedAndFutureEarlyTimes() throws {
    let axis = WorkTimeAxis(stats: [try axisDay(start: 1, deleted: true),
                                    try axisDay("2026-11-14", start: 2, confirmation: .required),
                                    try axisDay("2026-11-16", start: 3)],
                            today: "2026-11-15", calendar: axisCalendar)
    #expect(axis.startHour == 9)
}

@Test func timeAxisPositionsUseTheSharedLocalClockAndKeepMidnightAtTheEnd() throws {
    let axis = WorkTimeAxis(stats: [], today: "2026-11-15", calendar: axisCalendar)
    let day = try axisCalendar.date(from: "2026-11-13")
    let position = try #require(axis.fraction(at: day.addingTimeInterval(10.5 * 3600), on: "2026-11-13", calendar: axisCalendar))
    #expect(abs(position - 0.1) < 0.000001)
    #expect(axis.fraction(at: day.addingTimeInterval(24 * 3600), on: "2026-11-13", calendar: axisCalendar) == 1)
}
