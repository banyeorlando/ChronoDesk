import Foundation
import Testing
@testable import ChronoDeskCore

private func goalReminderObject(_ settings: AppSettings) throws -> [String: Any] {
    try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(settings)) as? [String: Any])
}

@Test func goalReminderSettingsAreOptInAndLegacyCompatible() throws {
    for settings in [AppSettings(), try JSONDecoder().decode(AppSettings.self, from: Data(#"{"dailyGoalHours":11}"#.utf8))] {
        let object = try goalReminderObject(settings)
        #expect(object["dailyGoalReminderEnabled"] as? Bool == false)
        #expect(object["weeklyGoalReminderEnabled"] as? Bool == false)
    }
}

@Test func goalReminderSettingsRepositoryRetainsNewFlagsAndExistingStatistics() throws {
    let store = try SQLiteEventStore(path: ":memory:")
    defer { store.close() }
    try store.setMetadata("settings", value: #"{"dailyGoalReminderEnabled":true,"weeklyGoalReminderEnabled":true,"dailyGoalHours":11,"weeklyGoalHours":10.75,"includeTodayInAverage":true,"monthlyBasis":"attendance"}"#)
    let repository = SettingsRepository(store: store)
    let loaded = try repository.load()
    #expect(loaded.dailyGoalHours == 11)
    #expect(loaded.weeklyGoalHours == 10.75)
    #expect(loaded.includeTodayInAverage)
    #expect(loaded.monthlyBasis == .attendance)
    try repository.save(loaded)
    let object = try goalReminderObject(repository.load())
    #expect(object["dailyGoalReminderEnabled"] as? Bool == true)
    #expect(object["weeklyGoalReminderEnabled"] as? Bool == true)
}

@Test func goalReminderSettingsDecodeTheTwoFlagsIndependently() throws {
    let settings = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"dailyGoalReminderEnabled":true}"#.utf8))
    let object = try goalReminderObject(settings)
    #expect(object["dailyGoalReminderEnabled"] as? Bool == true)
    #expect(object["weeklyGoalReminderEnabled"] as? Bool == false)
}
