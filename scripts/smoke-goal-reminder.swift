import AppKit
import ChronoDeskCore

/// Isolated goal-reminder integration checks; does not read real work records.
@main
struct GoalControllerUICheck {
    struct Failure: Error { let message: String }
    @MainActor static func require(_ value: Bool, _ message: String) throws { if !value { throw Failure(message: message) } }
    @MainActor static func views(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(views) }
    @MainActor static func reminderContent() -> NSView? {
        NSApp.windows.filter(\.isVisible).compactMap(\.contentView).flatMap(views).first { $0.identifier?.rawValue == "goal-achievement-reminder" }
    }
    @MainActor static func verifyUnrelatedSettingsPreserveReminders() async throws {
        let calendar = LocalDayCalendar(timeZone: TimeZone(identifier: "Asia/Shanghai")!)
        let start = try calendar.date(from: "2026-11-13").addingTimeInterval(9 * 3600)
        var now = start.addingTimeInterval(20)
        let store = try SQLiteEventStore(path: ":memory:")
        defer { store.close() }
        try store.append(WorkEvent(timestamp: start, kind: .unlock, source: "signature-ui-test"))
        let repository = SettingsRepository(store: store)
        var settings = AppSettings(dailyGoalHours: 1.0 / 60, weeklyGoalHours: 1.0 / 60,
                                   dailyGoalReminderEnabled: true, weeklyGoalReminderEnabled: true)
        try repository.save(settings)
        let suite = "chronodesk-goal-signature-ui-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let controller = GoalAchievementReminderController(dashboard: DashboardService(store: store, calendar: calendar),
            settingsRepository: repository, reminder: GoalAchievementReminder(defaults: defaults),
            screenState: { (false, true) }, now: { now }, delay: .milliseconds(60))
        controller.refresh(now: now)
        now = start.addingTimeInterval(61)
        controller.refresh(now: now)
        settings.includeTodayInAverage = true
        settings.monthlyBasis = .attendance
        settings.launchAtLogin = false
        settings.checkInReminderEnabled = false
        try repository.save(settings)
        controller.settingsDidChange()
        controller.refresh(now: now)
        try await Task.sleep(for: .milliseconds(100))
        try require(reminderContent() != nil, "Include-today and monthly basis must preserve a queued goal reminder")
        settings.includeTodayInAverage = false
        try repository.save(settings)
        controller.settingsDidChange()
        try require(reminderContent() != nil, "Unrelated settings must leave an already visible reminder open")
        controller.stop()
        print("Goal reminder input-signature UI checks passed")
    }
    @MainActor static func verifyRelevantChangesRebaseReminders() async throws {
        let calendar = LocalDayCalendar(timeZone: TimeZone(identifier: "Asia/Shanghai")!)
        let start = try calendar.date(from: "2026-11-13").addingTimeInterval(9 * 3600)
        var now = start.addingTimeInterval(20)
        let store = try SQLiteEventStore(path: ":memory:")
        defer { store.close() }
        try store.append(WorkEvent(timestamp: start, kind: .unlock, source: "signature-ui-test"))
        let repository = SettingsRepository(store: store)
        let dashboard = DashboardService(store: store, calendar: calendar)
        var settings = AppSettings(dailyGoalHours: 1.0 / 60, weeklyGoalHours: 1.0 / 60,
                                   dailyGoalReminderEnabled: true, weeklyGoalReminderEnabled: true)
        try repository.save(settings)
        let suite = "chronodesk-goal-rebase-ui-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let controller = GoalAchievementReminderController(dashboard: dashboard,
            settingsRepository: repository, reminder: GoalAchievementReminder(defaults: defaults),
            screenState: { (false, true) }, now: { now }, delay: .milliseconds(60))
        controller.refresh(now: now)
        now = start.addingTimeInterval(61)
        controller.refresh(now: now)
        settings.dailyGoalHours = 2.0 / 60
        settings.weeklyGoalHours = 2.0 / 60
        try repository.save(settings)
        controller.settingsDidChange()
        controller.refresh(now: now)
        try await Task.sleep(for: .milliseconds(100))
        try require(reminderContent() == nil, "Changed goal values must invalidate the old queued crossing")
        now = start.addingTimeInterval(121)
        controller.refresh(now: now)
        try await Task.sleep(for: .milliseconds(100))
        try require(reminderContent() != nil, "A fresh crossing after rebase must still present")
        controller.stop()

        settings.dailyGoalHours = 1.0 / 60
        settings.weeklyGoalHours = 1.0 / 60
        settings.dailyGoalReminderEnabled = false
        try repository.save(settings)
        now = start.addingTimeInterval(20)
        let manualController = GoalAchievementReminderController(dashboard: dashboard,
            settingsRepository: repository, reminder: GoalAchievementReminder(defaults: defaults, key: "manual-state-reminder"),
            screenState: { (false, true) }, now: { now }, delay: .milliseconds(60))
        manualController.refresh(now: now)
        now = start.addingTimeInterval(61)
        manualController.refresh(now: now)
        let past = try calendar.date(from: "2026-11-12").addingTimeInterval(9 * 3600)
        try dashboard.setOverride("2026-11-12", start: past, end: past.addingTimeInterval(30), now: now)
        manualController.settingsDidChange()
        manualController.refresh(now: now)
        try await Task.sleep(for: .milliseconds(100))
        try require(reminderContent() == nil, "Changed rolling-window manual input must cancel the stale crossing")
        now = start.addingTimeInterval(91)
        manualController.refresh(now: now)
        try await Task.sleep(for: .milliseconds(100))
        try require(reminderContent() != nil, "The revised rolling goal must present at its new crossing")
        try dashboard.deleteRecord("2026-11-12", now: now)
        manualController.settingsDidChange()
        try require(reminderContent() == nil, "Changed suppression state must invalidate the visible goal input")
        manualController.stop()
        print("Goal reminder relevant-input rebase UI checks passed")
    }
    @MainActor static func verifyWeekendConfirmationRebasesReminders() async throws {
        let calendar = LocalDayCalendar(timeZone: TimeZone(identifier: "Asia/Shanghai")!)
        let start = try calendar.date(from: "2026-11-14").addingTimeInterval(10 * 3600)
        var now = start.addingTimeInterval(20)
        let store = try SQLiteEventStore(path: ":memory:")
        defer { store.close() }
        try store.append(WorkEvent(timestamp: start, kind: .unlock, source: "weekend-goal-test"))
        let dashboard = DashboardService(store: store, calendar: calendar)
        let repository = SettingsRepository(store: store)
        var settings = AppSettings(dailyGoalHours: 1.0 / 60, weeklyGoalHours: 1.0 / 60,
                                   dailyGoalReminderEnabled: true, weeklyGoalReminderEnabled: true)
        try repository.save(settings)
        let suite = "chronodesk-weekend-goal-ui-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let controller = GoalAchievementReminderController(dashboard: dashboard, settingsRepository: repository,
            reminder: GoalAchievementReminder(defaults: defaults), screenState: { (false, true) },
            now: { now }, delay: .milliseconds(60))
        defer { controller.stop() }
        controller.refresh(now: now)
        now = start.addingTimeInterval(61)
        controller.refresh(now: now)
        try await Task.sleep(for: .milliseconds(100))
        try require(reminderContent() == nil, "Unconfirmed weekend usage must not trigger either goal")
        try dashboard.confirmWork("2026-11-14", now: now)
        controller.settingsDidChange()
        try await Task.sleep(for: .milliseconds(100))
        try require(reminderContent() == nil, "Confirming work already above target must not backfill a reminder")
        settings.dailyGoalHours = 2.0 / 60
        settings.weeklyGoalHours = 2.0 / 60
        try repository.save(settings)
        controller.settingsDidChange()
        now = start.addingTimeInterval(121)
        controller.refresh(now: now)
        try await Task.sleep(for: .milliseconds(100))
        try require(reminderContent() != nil, "Confirmed ongoing weekend work must allow a fresh goal crossing")
        try dashboard.cancelWorkConfirmation("2026-11-14")
        controller.settingsDidChange()
        try require(reminderContent() == nil, "Cancelling work confirmation must dismiss its goal reminder")
        print("Weekend goal reminder UI checks passed: excluded, rebased, crossed and cancelled")
    }

    @MainActor static func run() async throws {
        try await verifyUnrelatedSettingsPreserveReminders()
        try await verifyRelevantChangesRebaseReminders()
        try await verifyWeekendConfirmationRebasesReminders()
        let calendar = LocalDayCalendar(timeZone: TimeZone(identifier: "Asia/Shanghai")!)
        let day = try calendar.date(from: "2026-11-13").addingTimeInterval(9 * 3600)
        var now = day.addingTimeInterval(20)
        var screen = (locked: false, active: true)
        let store = try SQLiteEventStore(path: ":memory:")
        defer { store.close() }
        try store.append(WorkEvent(timestamp: day, kind: .unlock, source: "ui-test"))
        let repository = SettingsRepository(store: store)
        var settings = AppSettings(dailyGoalHours: 1.0 / 60, weeklyGoalHours: 1.0 / 60,
                                   dailyGoalReminderEnabled: true, weeklyGoalReminderEnabled: true)
        try repository.save(settings)
        let suite = "chronodesk-goal-ui-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let reminder = GoalAchievementReminder(defaults: defaults)
        let controller = GoalAchievementReminderController(dashboard: DashboardService(store: store, calendar: calendar),
            settingsRepository: repository, reminder: reminder, screenState: { screen }, now: { now }, delay: .milliseconds(60))
        controller.refresh(now: now)
        controller.preview()
        try require(reminderContent() != nil, "Preview must be visible")
        let preview = reminderContent()!
        let marker = views(preview).first { $0.identifier?.rawValue == "goal-achievement-preview" }!
        try require(!marker.isHidden, "Preview marker must be visible")
        preview.window?.close()
        now = day.addingTimeInterval(61)
        controller.refresh(now: now)
        screen.locked = true
        controller.screenDidLock()
        try await Task.sleep(for: .milliseconds(100))
        try require(reminderContent() == nil, "Lock must cancel pending panel")
        screen.locked = false
        controller.refresh(now: now)
        try await Task.sleep(for: .milliseconds(100))
        try require(reminderContent() != nil, "Unlock must present preserved crossing")
        let actual = reminderContent()!
        try require(views(actual).first { $0.identifier?.rawValue == "goal-achievement-preview" }!.isHidden, "Real panel must hide preview marker")
        let title = views(actual).compactMap { $0 as? NSTextField }.first { $0.identifier?.rawValue == "goal-achievement-title" }!
        try require(title.stringValue == "今日工时目标已达成", "Both goals must be merged")
        try require((defaults.stringArray(forKey: "goalAchievementReminder.shownGoals") ?? []).count == 2, "Actual visible reminder must persist both goals")
        let dismiss = views(actual).compactMap { $0 as? NSButton }.first { $0.identifier?.rawValue == "goal-achievement-dismiss" }!
        dismiss.performClick(nil)
        controller.refresh(now: now)
        try await Task.sleep(for: .milliseconds(100))
        try require(reminderContent() == nil, "Repeated refresh must not show again")
        settings.dailyGoalReminderEnabled = false
        settings.weeklyGoalReminderEnabled = false
        try repository.save(settings)
        controller.settingsDidChange()
        controller.preview()
        try require(reminderContent() != nil, "Disabled reminders must still allow preview")
        controller.refresh(now: now, recordingHealthy: false)
        try require(reminderContent() == nil, "Unreliable recording must close a stale panel")
        controller.preview()
        controller.stop()
        try require(reminderContent() == nil, "Stop must close the preview")
        print("Goal reminder native UI checks passed: preview, lock cancellation/retry, merged goals, persistent dedupe, settings and stop")
    }
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Task { @MainActor in
            do { try await run(); exit(0) }
            catch { fputs("Goal reminder UI check failed: \(error)\n", stderr); exit(1) }
        }
        app.run()
    }
}
