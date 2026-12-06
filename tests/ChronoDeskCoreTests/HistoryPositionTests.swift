import Foundation
import Testing
@testable import ChronoDeskCore

private let positionCalendar = LocalDayCalendar(timeZone: TimeZone(identifier: "Asia/Shanghai")!)

@Test func untouchedPositionsFollowTodayAcrossAnAttendanceBoundary() throws {
    for day in ["2026-12-19", "2026-12-20", "2027-01-01"] {
        let now = try positionCalendar.date(from: day)
        for mode in HistorySelection.Mode.allCases {
            let selection = HistoryPosition().selection(for: mode, now: now, calendar: positionCalendar, monthlyBasis: .attendance)
            #expect(selection.range.from <= day && selection.range.through >= day)
            if mode == .customRange { #expect(selection.range == DateRange(from: day, through: day)) }
            if mode == .sevenDays || mode == .thirtyDays { #expect(selection.range.through == day) }
        }
    }
}

@Test func legacySharedDatesBelongOnlyToTheirLastMode() throws {
    let suite = "ChronoDesk.HistoryPositions." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let now = try positionCalendar.date(from: "2026-11-28")
    let anchor = try positionCalendar.date(from: "2026-10-18")
    let customStart = try positionCalendar.date(from: "2026-10-01")
    let customEnd = try positionCalendar.date(from: "2026-10-05")
    defaults.set(3, forKey: "history.mode")
    defaults.set(anchor, forKey: "history.anchor")
    defaults.set("2026-10-12", forKey: "history.selectedDate")
    defaults.set(customStart, forKey: "history.customRangeStart")
    defaults.set(customEnd, forKey: "history.customRangeEnd")
    let positions = HistoryPositions(defaults: defaults, calendar: positionCalendar, settings: AppSettings(), now: now)
    #expect(positions[.thirtyDays] == HistoryPosition(anchor: anchor, selectedDate: "2026-10-12"))
    #expect(positions[.customRange] == HistoryPosition(anchor: customEnd, rangeStart: customStart))
    for mode in [HistorySelection.Mode.week, .month, .sevenDays] { #expect(positions[mode] == HistoryPosition()) }
    positions.lastMode = .week
    positions[.week] = HistoryPosition(anchor: customStart, selectedDate: "2026-10-02")
    let reopened = HistoryPositions(defaults: defaults, calendar: positionCalendar, settings: AppSettings(), now: now)
    #expect(reopened.lastMode == .week && reopened[.week] == positions[.week])
    #expect(reopened[.thirtyDays].anchor == anchor && reopened[.sevenDays] == HistoryPosition())
}

@Test func oldAutomaticRollingCutoffFollowsTodayAfterMigration() throws {
    let suite = "ChronoDesk.HistoryPositions." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let yesterday = try positionCalendar.date(from: "2026-12-31")
    let today = try positionCalendar.date(from: "2027-01-01")
    defaults.set(4, forKey: "history.mode")
    defaults.set(yesterday, forKey: "history.anchor")
    defaults.set("2026-12-31", forKey: "history.selectedDate")
    let positions = HistoryPositions(defaults: defaults, calendar: positionCalendar, settings: AppSettings(includeTodayInAverage: false), now: today)
    #expect(positions[.sevenDays] == HistoryPosition())
}
