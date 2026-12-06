import Foundation
import Testing
@testable import ChronoDeskCore

private final class HistoryTestStore: EventStoreProtocol {
    var eventsValue: [WorkEvent] = []
    var metadataValue: String?
    var confirmedWorkDates: Set<String> = []
    var failRead = false
    var failWrite = false
    var eventReadCount = 0
    func append(_ event: WorkEvent) throws { eventsValue.append(event) }
    func lastEvent() throws -> WorkEvent? { eventsValue.last }
    func events(from: Date, through: Date) throws -> [WorkEvent] {
        eventReadCount += 1
        if failRead { throw SQLiteStoreError.execution("read failed") }
        return eventsValue
    }
    func metadata(_ key: String) throws -> String? {
        if key.hasPrefix("workConfirmation.") { return confirmedWorkDates.contains(String(key.suffix(10))) ? "true" : nil }
        return metadataValue
    }
    func setMetadata(_ key: String, value: String) throws {
        if failWrite { throw SQLiteStoreError.execution("disk full") }
        metadataValue = value
    }
    func override(for date: String) throws -> DayOverride? { nil }
    func overrides(from: String, through: String) throws -> [String: DayOverride] { [:] }
    func setOverride(_ date: String, override: DayOverride?) throws {}
    func setOverrideAndRestoreDay(_ date: String, override: DayOverride?) throws { try setOverride(date, override: override) }
    func suppressedDays(from: String, through: String) throws -> Set<String> { [] }
    func suppressDayAndClearOverride(_ date: String) throws {}
    func restoreAutomaticStats(_ date: String) throws {}
}

@Test func historyFailedPeriodLoadCannotExportPreviousPeriod() throws {
    let store = HistoryTestStore()
    let calendar = LocalDayCalendar(timeZone: TimeZone(secondsFromGMT: 0)!)
    let now = try calendar.date(from: "2026-08-12")
    let dashboard = DashboardService(store: store, calendar: calendar)
    let repository = SettingsRepository(store: store)
    var selection = HistorySelection(anchor: now, calendar: calendar)
    var state = HistoryState()
    try state.reload(selection: selection, dashboard: dashboard, settingsRepository: repository, now: now)
    #expect(state.snapshot?.range == selection.range)
    selection.move(by: -1)
    store.failRead = true
    #expect(throws: (any Error).self) {
        try state.reload(selection: selection, dashboard: dashboard, settingsRepository: repository, now: now)
    }
    #expect(state.snapshot == nil)
    store.failRead = false
    try state.reload(selection: selection, dashboard: dashboard, settingsRepository: repository, now: now)
    #expect(state.snapshot?.range == selection.range)
    #expect(state.snapshot?.stats.first?.date == selection.range.from)
}

@Test func historyFailedSettingsSavePreservesDisplayedAndPersistedValue() throws {
    let store = HistoryTestStore()
    let repository = SettingsRepository(store: store)
    let original = AppSettings(launchAtLogin: false, includeTodayInAverage: false)
    try repository.save(original)
    var state = HistoryState(settings: original)
    store.failWrite = true
    #expect(throws: (any Error).self) {
        try state.saveIncludeToday(true, repository: repository)
    }
    #expect(state.settings == original)
    #expect(try repository.load() == original)
    store.failWrite = false
    try state.saveIncludeToday(true, repository: repository)
    #expect(state.settings.includeTodayInAverage)
    #expect(try repository.load() == state.settings)
    #expect(!state.settings.launchAtLogin)
}

@Test func historyWeekAverageReusesLoadedPeriod() throws {
    let store = HistoryTestStore()
    let calendar = LocalDayCalendar(timeZone: TimeZone(secondsFromGMT: 0)!)
    let day = try calendar.date(from: "2026-08-10")
    store.eventsValue = [
        WorkEvent(timestamp: day.addingTimeInterval(9 * 3600), kind: .unlock, source: "test"),
        WorkEvent(timestamp: day.addingTimeInterval(17 * 3600), kind: .lock, source: "test"),
    ]
    let now = day.addingTimeInterval(2 * 86400)
    var state = HistoryState()
    try state.reload(
        selection: HistorySelection(anchor: now, calendar: calendar),
        dashboard: DashboardService(store: store, calendar: calendar),
        settingsRepository: SettingsRepository(store: store), now: now
    )
    #expect(store.eventReadCount == 1)
    #expect(state.snapshot?.average.averageDuration == 28_800.0)
    #expect(state.snapshot?.average.days == 1)
}

@Test func historicalThirtyDaysUsesSelectedPeriodAverage() throws {
    let store = HistoryTestStore()
    let calendar = LocalDayCalendar(timeZone: TimeZone(secondsFromGMT: 0)!)
    let day = try calendar.date(from: "2026-08-10")
    store.eventsValue = [
        WorkEvent(timestamp: try calendar.date(from: "2026-07-08").addingTimeInterval(9 * 3600), kind: .unlock, source: "test"),
        WorkEvent(timestamp: try calendar.date(from: "2026-07-08").addingTimeInterval(15 * 3600), kind: .lock, source: "test"),
        WorkEvent(timestamp: day.addingTimeInterval(9 * 3600), kind: .unlock, source: "test"),
        WorkEvent(timestamp: day.addingTimeInterval(17 * 3600), kind: .lock, source: "test"),
    ]
    let now = day.addingTimeInterval(2 * 86400)
    var selection = HistorySelection(mode: .thirtyDays, anchor: now, calendar: calendar)
    selection.move(by: -1)
    var state = HistoryState()
    try state.reload(selection: selection, dashboard: DashboardService(store: store, calendar: calendar),
                     settingsRepository: SettingsRepository(store: store), now: now)
    #expect(state.snapshot?.average.averageDuration == 21_600.0)
    #expect(state.snapshot?.summary.totalDuration == 21_600.0)
    #expect(state.snapshot?.summary.days == 1)
    #expect(store.eventReadCount == 1)
}

@Test(arguments: [false, true])
func sevenDayHistoryUsesRollingRangeForSummaryComparisonAndExport(_ includeToday: Bool) throws {
    let store = HistoryTestStore()
    store.confirmedWorkDates = ["2026-09-19", "2026-09-20", "2026-09-26", "2026-09-27", "2026-10-03", "2026-10-04"]
    let calendar = LocalDayCalendar(timeZone: TimeZone(secondsFromGMT: 8 * 3600)!)
    for (date, hours) in [("2026-09-19", 12), ("2026-09-20", 4), ("2026-09-26", 6),
                          ("2026-09-27", 8), ("2026-10-01", 10), ("2026-10-03", 2), ("2026-10-04", 12)] {
        let start = try calendar.date(from: date).addingTimeInterval(8 * 3600)
        store.eventsValue += [WorkEvent(timestamp: start, kind: .unlock, source: "test"),
                              WorkEvent(timestamp: start.addingTimeInterval(Double(hours) * 3600), kind: .lock, source: "test")]
    }
    let now = try calendar.date(from: "2026-10-03").addingTimeInterval(20 * 3600)
    let repository = SettingsRepository(store: store)
    try repository.save(AppSettings(includeTodayInAverage: includeToday))
    var state = HistoryState()
    try state.reload(selection: HistorySelection(mode: .sevenDays, anchor: now, calendar: calendar),
                     dashboard: DashboardService(store: store, calendar: calendar),
                     settingsRepository: repository, now: now)
    let snapshot = try #require(state.snapshot)
    #expect(snapshot.range == DateRange(from: "2026-09-27", through: "2026-10-03"))
    #expect(snapshot.stats.count == 7)
    #expect(snapshot.summary.totalDuration == (includeToday ? 20.0 : 18.0) * 3600)
    #expect(snapshot.summary.averageDuration == (includeToday ? 20.0 / 3 : 9.0) * 3600)
    #expect(snapshot.summary.days == (includeToday ? 3 : 2))
    #expect(snapshot.summary.includesToday == includeToday)
    #expect(snapshot.average.averageDuration == snapshot.summary.averageDuration)
    #expect(snapshot.previousSummary?.totalDuration == 10.0 * 3600)
    #expect(snapshot.previousSummary?.days == 2)
    #expect(store.eventReadCount == 1)
    let csv = CSVExporter.string(from: snapshot.stats, today: "2026-10-03", includeToday: includeToday)
    #expect(csv.split(separator: "\n").count == 8)
    #expect(csv.contains("2026-09-27,"))
    #expect(csv.contains("2026-10-03,"))
    #expect(!csv.contains("2026-09-26,"))
    #expect(!csv.contains("2026-10-04,"))
}

@Test func monthlyHistoryUsesPreviousNaturalMonthForComparison() throws {
    let store = HistoryTestStore()
    store.confirmedWorkDates = ["2026-08-01"]
    let calendar = LocalDayCalendar(timeZone: TimeZone(secondsFromGMT: 0)!)
    for (date, hours) in [("2026-07-01", 6), ("2026-07-31", 10), ("2026-08-01", 9)] {
        let day = try calendar.date(from: date)
        store.eventsValue += [
            WorkEvent(timestamp: day.addingTimeInterval(9 * 3600), kind: .unlock, source: "test"),
            WorkEvent(timestamp: day.addingTimeInterval(Double(9 + hours) * 3600), kind: .lock, source: "test"),
        ]
    }
    let now = try calendar.date(from: "2026-08-10")
    var state = HistoryState()
    try state.reload(selection: HistorySelection(mode: .month, anchor: now, calendar: calendar),
                     dashboard: DashboardService(store: store, calendar: calendar),
                     settingsRepository: SettingsRepository(store: store), now: now)
    #expect(state.snapshot?.summary.totalDuration == 32_400.0)
    #expect(state.snapshot?.previousSummary?.averageDuration == 28_800.0)
    #expect(state.snapshot?.previousSummary?.days == 2)
    #expect(state.snapshot?.stats.count == 31)
    #expect(store.eventReadCount == 1)
}

@Test(arguments: [false, true])
func customRangeAverageAndExportUseOnlySelectedDates(_ includeToday: Bool) throws {
    let store = HistoryTestStore()
    store.confirmedWorkDates = ["2026-09-27", "2026-10-03", "2026-10-04"]
    let calendar = LocalDayCalendar(timeZone: TimeZone(secondsFromGMT: 8 * 3600)!)
    for (date, hours) in [("2026-09-22", 4), ("2026-09-27", 12), ("2026-09-28", 6),
                          ("2026-10-01", 10), ("2026-10-03", 2), ("2026-10-04", 12)] {
        let start = try calendar.date(from: date).addingTimeInterval(8 * 3600)
        store.eventsValue += [WorkEvent(timestamp: start, kind: .unlock, source: "test"),
                              WorkEvent(timestamp: start.addingTimeInterval(Double(hours) * 3600), kind: .lock, source: "test")]
    }
    let now = try calendar.date(from: "2026-10-03").addingTimeInterval(20 * 3600)
    let repository = SettingsRepository(store: store)
    try repository.save(AppSettings(includeTodayInAverage: includeToday))
    var selection = HistorySelection(calendar: calendar)
    try selection.setCustomRange(from: calendar.date(from: "2026-09-28"), through: now)
    var state = HistoryState()
    try state.reload(selection: selection, dashboard: DashboardService(store: store, calendar: calendar),
                     settingsRepository: repository, now: now)
    let snapshot = try #require(state.snapshot)
    #expect(snapshot.range == DateRange(from: "2026-09-28", through: "2026-10-03"))
    #expect(snapshot.stats.count == 6)
    #expect(snapshot.summary.totalDuration == (includeToday ? 18.0 : 16.0) * 3600)
    #expect(snapshot.summary.averageDuration == (includeToday ? 6.0 : 8.0) * 3600)
    #expect(snapshot.summary.days == (includeToday ? 3 : 2))
    #expect(snapshot.previousSummary?.totalDuration == 16.0 * 3600)
    let csv = CSVExporter.string(from: snapshot.stats, today: "2026-10-03", includeToday: includeToday)
    #expect(csv.split(separator: "\n").count == 7)
    #expect(csv.contains("2026-09-28,"))
    #expect(csv.contains("2026-10-03,"))
    #expect(!csv.contains("2026-09-27,"))
    #expect(!csv.contains("2026-10-04,"))
}

@Test func dailyGoalSavePreservesOtherSettingsAndDoesNotCommitFailedWrite() throws {
    let store = HistoryTestStore()
    let repository = SettingsRepository(store: store)
    let original = AppSettings(launchAtLogin: false, includeTodayInAverage: true, dailyGoalHours: 7.5)
    try repository.save(original)
    var state = HistoryState(settings: original)
    store.failWrite = true
    #expect(throws: (any Error).self) { try state.saveDailyGoalHours(0, repository: repository) }
    #expect(state.settings == original)
    store.failWrite = false
    try state.saveDailyGoalHours(0, repository: repository)
    #expect(state.settings == AppSettings(launchAtLogin: false, includeTodayInAverage: true, dailyGoalHours: 0))
    #expect(try repository.load() == state.settings)
}

@Test func settingsRepositoryMigratesOldGoalAndPersistsDisabledGoal() throws {
    let store = HistoryTestStore()
    store.metadataValue = #"{"launchAtLogin":false,"includeTodayInAverage":true}"#
    let repository = SettingsRepository(store: store)
    #expect(try repository.load() == AppSettings(launchAtLogin: false, includeTodayInAverage: true, dailyGoalHours: 10.5))
    try repository.save(AppSettings(launchAtLogin: false, includeTodayInAverage: true, dailyGoalHours: 0))
    #expect(try repository.load().dailyGoalHours == 0)
    store.metadataValue = #"{"dailyGoalHours":-5}"#
    #expect(try repository.load().dailyGoalHours == 10.5)
}

@Test func manualEditErrorsDistinguishValidationFromStorageFailure() {
    let invalid = ManualEditFailure(error: ChronoDeskError.invalidOverride)
    #expect(invalid.title == "时间范围无效")
    let storage = ManualEditFailure(error: SQLiteStoreError.execution("disk full"))
    #expect(storage.title == "保存失败")
    #expect(storage.message.contains("disk full"))
}

@Test func attendanceHistoryUsesSelectedCycleForSummaryComparisonAndExport() throws {
    let store = HistoryTestStore()
    store.confirmedWorkDates = ["2026-09-19", "2026-09-20"]
    let calendar = LocalDayCalendar(timeZone: TimeZone(secondsFromGMT: 0)!)
    for (date, hours) in [("2026-07-20", 4), ("2026-08-19", 6), ("2026-08-20", 8), ("2026-09-19", 10), ("2026-09-20", 12)] {
        let start = try calendar.date(from: date).addingTimeInterval(8 * 3600)
        store.eventsValue += [WorkEvent(timestamp: start, kind: .unlock, source: "test"),
                              WorkEvent(timestamp: start.addingTimeInterval(Double(hours) * 3600), kind: .lock, source: "test")]
    }
    let now = try calendar.date(from: "2026-09-29")
    let repository = SettingsRepository(store: store)
    try repository.save(AppSettings(monthlyBasis: .attendance))
    var selection = HistorySelection(mode: .month, anchor: now, calendar: calendar, monthlyBasis: .attendance)
    var state = HistoryState()
    let dashboard = DashboardService(store: store, calendar: calendar)
    try state.reload(selection: selection, dashboard: dashboard, settingsRepository: repository, now: now)
    let snapshot = try #require(state.snapshot)
    #expect(snapshot.range == DateRange(from: "2026-08-20", through: "2026-09-19"))
    #expect(snapshot.summary.totalDuration == 64_800.0)
    #expect(snapshot.summary.averageDuration == 32_400.0)
    #expect(snapshot.summary.days == 2)
    #expect(snapshot.previousSummary?.averageDuration == 18_000.0)
    #expect(snapshot.stats.count == 31)
    #expect(store.eventReadCount == 1)
    let csv = CSVExporter.string(from: snapshot.stats, today: "2026-09-29")
    #expect(csv.contains("2026-08-20,"))
    #expect(csv.contains("2026-09-19,"))
    #expect(!csv.contains("2026-08-19,"))
    #expect(!csv.contains("2026-09-20,"))
    selection.monthlyBasis = .calendarMonth
    try state.reload(selection: selection, dashboard: dashboard, settingsRepository: repository, now: now)
    #expect(state.snapshot?.range == DateRange(from: "2026-09-01", through: "2026-09-30"))
    #expect(state.snapshot?.summary.averageDuration == 39_600.0)
}

@Test func monthlyBasisSavePreservesOtherSettingsAndRollsBackOnFailure() throws {
    let store = HistoryTestStore()
    let repository = SettingsRepository(store: store)
    let original = AppSettings(launchAtLogin: false, includeTodayInAverage: true, dailyGoalHours: 7.5)
    try repository.save(original)
    var state = HistoryState(settings: original)
    store.failWrite = true
    #expect(throws: (any Error).self) { try state.saveMonthlyBasis(.attendance, repository: repository) }
    #expect(state.settings == original)
    #expect(try repository.load() == original)
    store.failWrite = false
    try state.saveMonthlyBasis(.attendance, repository: repository)
    #expect(state.settings == AppSettings(launchAtLogin: false, includeTodayInAverage: true,
                                         dailyGoalHours: 7.5, monthlyBasis: .attendance))
    #expect(try repository.load() == state.settings)
}

@Test func weeklyGoalSavePreservesOtherSettingsAndRollsBackOnFailure() throws {
    let store = HistoryTestStore()
    let repository = SettingsRepository(store: store)
    let original = AppSettings(launchAtLogin: false, includeTodayInAverage: true,
                               dailyGoalHours: 7.5, monthlyBasis: .attendance, weeklyGoalHours: 11)
    try repository.save(original)
    var state = HistoryState(settings: original)
    store.failWrite = true
    #expect(throws: (any Error).self) { try state.saveWeeklyGoalHours(0, repository: repository) }
    #expect(state.settings == original)
    #expect(try repository.load() == original)
    store.failWrite = false
    try state.saveWeeklyGoalHours(0, repository: repository)
    #expect(state.settings == AppSettings(launchAtLogin: false, includeTodayInAverage: true,
                                         dailyGoalHours: 7.5, monthlyBasis: .attendance, weeklyGoalHours: 0))
    #expect(try repository.load() == state.settings)
    try state.saveWeeklyGoalHours(-1, repository: repository)
    #expect(state.settings.weeklyGoalHours == 10.5)
}

@Test func settingsRepositoryMigratesWeeklyGoalAndPreservesExplicitDailyGoal() throws {
    let store = HistoryTestStore()
    let repository = SettingsRepository(store: store)
    store.metadataValue = #"{"dailyGoalHours":8}"#
    #expect(try repository.load().dailyGoalHours == 8)
    #expect(try repository.load().weeklyGoalHours == 10.5)
    store.metadataValue = #"{"weeklyGoalHours":-5}"#
    #expect(try repository.load().weeklyGoalHours == 10.5)
    try repository.save(AppSettings(weeklyGoalHours: 9 + 17.0 / 60))
    #expect(try repository.load().weeklyGoalHours == 9 + 17.0 / 60)
}
