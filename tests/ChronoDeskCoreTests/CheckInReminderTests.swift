import Foundation
import Testing
@testable import ChronoDeskCore

private func reminderSettingsObject(_ settings: AppSettings) throws -> [String: Any] {
    try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(settings)) as? [String: Any])
}

@Test func checkInReminderDefaultsPreserveFirstUnlockOfTheLocalDay() throws {
    let object = try reminderSettingsObject(AppSettings())
    #expect(object["checkInReminderEnabled"] as? Bool == true)
    #expect(object["checkInReminderStartMinute"] as? Int == 0)
}

@Test func checkInReminderSettingsDecodeLegacyData() throws {
    let settings = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"dailyGoalHours":11}"#.utf8))
    let object = try reminderSettingsObject(settings)
    #expect(object["checkInReminderEnabled"] as? Bool == true)
    #expect(object["checkInReminderStartMinute"] as? Int == 0)
    #expect(settings.dailyGoalHours == 11)
}

@Test func checkInReminderSettingsPersistWithoutChangingWorkGoals() throws {
    let store = try SQLiteEventStore(path: ":memory:")
    defer { store.close() }
    let repository = SettingsRepository(store: store)
    try store.setMetadata("settings", value: #"{"checkInReminderEnabled":false,"checkInReminderStartMinute":390,"dailyGoalHours":11,"weeklyGoalHours":10.75}"#)
    let loaded = try repository.load()
    try repository.save(loaded)
    let object = try reminderSettingsObject(repository.load())
    #expect(object["checkInReminderEnabled"] as? Bool == false)
    #expect(object["checkInReminderStartMinute"] as? Int == 390)
    #expect(loaded.dailyGoalHours == 11)
    #expect(loaded.weeklyGoalHours == 10.75)
}

@Test(arguments: [-1, 1440, Int.max])
func checkInReminderInvalidStartTimeUsesMidnight(value: Int) throws {
    let settings = try JSONDecoder().decode(AppSettings.self, from: Data("{\"checkInReminderStartMinute\":\(value)}".utf8))
    #expect(try reminderSettingsObject(settings)["checkInReminderStartMinute"] as? Int == 0)
}

private let reminderCalendar = LocalDayCalendar(timeZone: TimeZone(identifier: "Asia/Shanghai")!)

private final class ReminderFixture {
    let suite = "chronodesk-reminder-tests-" + UUID().uuidString
    let defaults: UserDefaults
    let reminder: CheckInReminder
    let morning: Date

    init() throws {
        defaults = try #require(UserDefaults(suiteName: suite))
        reminder = CheckInReminder(defaults: defaults)
        morning = try reminderCalendar.date(from: "2026-10-29").addingTimeInterval(9 * 3600)
    }

    deinit { defaults.removePersistentDomain(forName: suite) }

    func request(_ date: Date? = nil, settings: AppSettings = AppSettings(), locked: Bool = false,
                 active: Bool = true, using reminder: CheckInReminder? = nil) -> Bool {
        (reminder ?? self.reminder).request(at: date ?? morning, settings: settings, screenLocked: locked,
                                            sessionActive: active, calendar: reminderCalendar)
    }

    func canPresent(_ date: Date? = nil, settings: AppSettings = AppSettings(), locked: Bool = false,
                    active: Bool = true) -> Bool {
        reminder.canPresent(at: date ?? morning, settings: settings, screenLocked: locked,
                            sessionActive: active, calendar: reminderCalendar)
    }
}

@Test func checkInReminderMergesDuplicateUnlockEvents() throws {
    let fixture = try ReminderFixture()
    #expect(fixture.request())
    #expect(!fixture.request())
    #expect(fixture.canPresent())
    fixture.reminder.didPresent(at: fixture.morning, calendar: reminderCalendar)
    #expect(!fixture.request(fixture.morning.addingTimeInterval(3600)))
}

@Test func checkInReminderOnlyConsumesTheDayAfterPresentation() throws {
    let fixture = try ReminderFixture()
    #expect(fixture.request())
    fixture.reminder.cancel()
    #expect(fixture.request())
    let restarted = CheckInReminder(defaults: fixture.defaults)
    #expect(fixture.request(using: restarted))
    restarted.didPresent(at: fixture.morning, calendar: reminderCalendar)
    #expect(!fixture.request(using: CheckInReminder(defaults: fixture.defaults)))
}

@Test(arguments: [true, false])
func checkInReminderWaitsUntilAnUnlockedActiveSession(locked: Bool) throws {
    let fixture = try ReminderFixture()
    #expect(!fixture.request(locked: locked, active: locked))
    #expect(fixture.request())
    #expect(!fixture.canPresent(locked: locked, active: locked))
    #expect(fixture.request())
    #expect(fixture.canPresent())
}

@Test func checkInReminderHonorsTheEarliestTimeAtTheMinuteBoundary() throws {
    let fixture = try ReminderFixture()
    let settings = AppSettings(checkInReminderStartMinute: 6 * 60 + 30)
    let start = try reminderCalendar.date(from: "2026-10-29").addingTimeInterval(6.5 * 3600)
    #expect(!fixture.request(start.addingTimeInterval(-1), settings: settings))
    #expect(fixture.request(start, settings: settings))
    #expect(!fixture.canPresent(start.addingTimeInterval(-1), settings: settings))
    #expect(fixture.request(start.addingTimeInterval(1), settings: settings))
    #expect(fixture.canPresent(start.addingTimeInterval(2), settings: settings))
}

@Test func checkInReminderDisablingCancelsAnUpcomingPresentation() throws {
    let fixture = try ReminderFixture()
    let disabled = AppSettings(checkInReminderEnabled: false)
    #expect(!fixture.request(settings: disabled))
    #expect(fixture.request())
    #expect(!fixture.canPresent(settings: disabled))
    #expect(fixture.request())
}

@Test func checkInReminderCrossingMidnightRequiresANewUnlockRequest() throws {
    let fixture = try ReminderFixture()
    let nextDay = reminderCalendar.addingDays(1, to: fixture.morning)
    #expect(fixture.request())
    #expect(!fixture.canPresent(nextDay))
    #expect(fixture.reminder.pendingDate == nil)
    #expect(fixture.request(nextDay))
    #expect(fixture.canPresent(nextDay))
    fixture.reminder.didPresent(at: nextDay, calendar: reminderCalendar)
    #expect(!fixture.request(nextDay))
}

@Test func checkInReminderIncludesWeekendsAndRemembersDatesAfterClockRollback() throws {
    let fixture = try ReminderFixture()
    let saturday = try reminderCalendar.date(from: "2026-10-31").addingTimeInterval(3600)
    let sunday = reminderCalendar.addingDays(1, to: saturday)
    for date in [saturday, sunday] {
        #expect(fixture.request(date))
        #expect(fixture.canPresent(date))
        fixture.reminder.didPresent(at: date, calendar: reminderCalendar)
    }
    #expect(!fixture.request(saturday))
}

@Test func checkInReminderUsesLocalDatesAcrossDaylightSaving() throws {
    let fixture = try ReminderFixture()
    let calendar = LocalDayCalendar(timeZone: TimeZone(identifier: "America/New_York")!)
    let day = try calendar.date(from: "2026-11-01")
    for (index, date) in [day.addingTimeInterval(1.5 * 3600), day.addingTimeInterval(2.5 * 3600)].enumerated() {
        let requested = fixture.reminder.request(at: date, settings: AppSettings(), screenLocked: false,
                                                 sessionActive: true, calendar: calendar)
        #expect(requested == (index == 0))
        if requested {
            #expect(fixture.reminder.canPresent(at: date, settings: AppSettings(), screenLocked: false,
                                               sessionActive: true, calendar: calendar))
            fixture.reminder.didPresent(at: date, calendar: calendar)
        } else {
            #expect(calendar.dateString(date) == "2026-11-01")
        }
        #expect(!fixture.reminder.request(at: date, settings: AppSettings(), screenLocked: false,
                                         sessionActive: true, calendar: calendar))
    }
}
