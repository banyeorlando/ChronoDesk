import AppKit
import ChronoDeskCore
import OSLog

@MainActor
final class GoalAchievementReminderController {
    private struct InputSignature: Equatable {
        let day: String
        let dailyGoalHours: Double
        let weeklyGoalHours: Double
        let dailyReminderEnabled: Bool
        let weeklyReminderEnabled: Bool
        let manualRecords: [String: DayRecordState]
        let confirmedWorkDates: Set<String>
    }

    private struct Observation {
        let settings: AppSettings
        let forecasts: [WorkGoalKind: GoalForecast]
        let enabled: Set<WorkGoalKind>
        let inputs: InputSignature
    }

    private let dashboard: DashboardService
    private let repository: SettingsRepository
    private let reminder: GoalAchievementReminder
    private let screenState: () -> (locked: Bool, active: Bool)
    private let now: () -> Date
    private let delay: Duration
    private let logger = Logger(subsystem: "com.chronodesk.app", category: "goal-achievement-reminder")
    private var presentationTask: Task<Void, Never>?
    private var reminderWindow: GoalAchievementReminderWindowController?
    private var queuedGoals: Set<WorkGoalKind> = []
    private var queuedDate: String?
    private var presentationGeneration = 0
    private var recordingHealthy = true
    private var observedInputs: InputSignature?

    init(dashboard: DashboardService, settingsRepository: SettingsRepository,
         reminder: GoalAchievementReminder = GoalAchievementReminder(),
         screenState: @escaping () -> (locked: Bool, active: Bool),
         now: @escaping () -> Date = Date.init, delay: Duration = .seconds(1)) {
        self.dashboard = dashboard
        repository = settingsRepository
        self.reminder = reminder
        self.screenState = screenState
        self.now = now
        self.delay = delay
    }

    func refresh(now date: Date = Date(), recordingHealthy: Bool = true) {
        self.recordingHealthy = recordingHealthy
        do {
            let observation = try loadObservation(at: date)
            rebaseIfNeeded(observation, at: date)
            let screen = screenState()
            let canPresent = recordingHealthy && !screen.locked && screen.active
            if queuedDate != nil && queuedDate != dashboard.calendar.dateString(date) { cancelTask() }
            let newlyReady = reminder.observe(at: date, forecasts: observation.forecasts,
                                               enabled: observation.enabled, canPresent: canPresent,
                                               calendar: dashboard.calendar)
            guard canPresent else {
                cancelTask()
                reminderWindow?.close()
                return
            }
            queuedGoals.formUnion(newlyReady)
            queuedGoals = eligible(queuedGoals, in: observation)
            guard !queuedGoals.isEmpty else { cancelTask(); return }
            queuedDate = dashboard.calendar.dateString(date)
            schedulePresentation()
        } catch {
            cancelTask()
            reminder.resetObservation()
            observedInputs = nil
            reminderWindow?.close()
            logger.error("读取达标提醒数据失败：\(error.localizedDescription, privacy: .public)")
        }
    }

    func settingsDidChange() {
        do {
            let date = now()
            rebaseIfNeeded(try loadObservation(at: date), at: date)
        } catch {
            cancelTask()
            reminder.resetObservation()
            observedInputs = nil
            reminderWindow?.close()
            logger.error("读取达标提醒设置变更失败：\(error.localizedDescription, privacy: .public)")
        }
    }

    func screenDidLock() {
        cancelTask()
        returnUnshownGoals(at: now())
        reminderWindow?.close()
    }

    /// A preview never changes observation, reservation or daily presentation history.
    func preview() {
        let screen = screenState()
        guard !screen.locked, screen.active else { return }
        let settings = (try? repository.load()) ?? AppSettings()
        _ = present(goals: [.daily, .weekly], preview: true, settings: settings, at: now())
    }

    func stop() {
        cancelTask()
        reminder.resetObservation()
        observedInputs = nil
        reminderWindow?.close()
    }

    private func loadObservation(at date: Date) throws -> Observation {
        let settings = try repository.load()
        let calendar = dashboard.calendar
        let range = WeeklyGoalProgress.range(containing: date, calendar: calendar)
        let stats = try dashboard.range(from: range.from, through: range.through, now: date)
        guard let today = stats.first(where: { $0.date == range.through }) else {
            throw ChronoDeskError.invalidDateRange
        }
        let rolling = WeeklyGoalProgress(stats: stats, today: range.through,
                                         targetHours: settings.weeklyGoalHours, calendar: calendar)
        let forecasts: [WorkGoalKind: GoalForecast] = [
            .daily: GoalForecast(today: today,
                                 requiredTodayDuration: (settings.dailyGoalHours * 3600).rounded(),
                                 enabled: settings.dailyGoalHours > 0, now: date,
                                 recordingHealthy: recordingHealthy, calendar: calendar),
            .weekly: GoalForecast(today: today, requiredTodayDuration: rolling.requiredTodayDuration,
                                  enabled: rolling.isEnabled, now: date,
                                  recordingHealthy: recordingHealthy, calendar: calendar),
        ]
        var enabled: Set<WorkGoalKind> = []
        if settings.dailyGoalReminderEnabled && settings.dailyGoalHours > 0 { enabled.insert(.daily) }
        if settings.weeklyGoalReminderEnabled && rolling.isEnabled { enabled.insert(.weekly) }
        var manualRecords: [String: DayRecordState] = [:]
        for day in try calendar.dateStrings(from: range.from, through: range.through) {
            manualRecords[day] = try dashboard.recordState(for: day)
        }
        let inputs = InputSignature(day: range.through, dailyGoalHours: settings.dailyGoalHours,
                                    weeklyGoalHours: settings.weeklyGoalHours,
                                    dailyReminderEnabled: settings.dailyGoalReminderEnabled,
                                    weeklyReminderEnabled: settings.weeklyGoalReminderEnabled,
                                    manualRecords: manualRecords,
                                    confirmedWorkDates: Set(stats.filter { $0.workConfirmation == .confirmed }.map(\.date)))
        return Observation(settings: settings, forecasts: forecasts, enabled: enabled, inputs: inputs)
    }

    /// Only goal configuration and explicit record edits invalidate a genuine crossing.
    @discardableResult
    private func rebaseIfNeeded(_ observation: Observation, at date: Date) -> Bool {
        guard observedInputs != observation.inputs else { return false }
        cancelTask()
        reminder.resetObservation()
        reminderWindow?.close()
        observedInputs = observation.inputs
        _ = reminder.observe(at: date, forecasts: observation.forecasts, enabled: observation.enabled,
                              canPresent: false, calendar: dashboard.calendar)
        return true
    }

    private func eligible(_ goals: Set<WorkGoalKind>, in observation: Observation) -> Set<WorkGoalKind> {
        goals.intersection(observation.enabled).filter { observation.forecasts[$0]?.state == .met }
    }

    private func schedulePresentation() {
        guard presentationTask == nil else { return }
        let generation = presentationGeneration
        let delay = delay
        presentationTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: delay) } catch { return }
            guard let self, !Task.isCancelled, generation == self.presentationGeneration else { return }
            self.presentationTask = nil
            self.presentPendingGoals()
        }
    }

    private func presentPendingGoals() {
        let date = now()
        let day = dashboard.calendar.dateString(date)
        guard queuedDate == day else {
            cancelTask()
            refresh(now: date, recordingHealthy: recordingHealthy)
            return
        }
        do {
            let observation = try loadObservation(at: date)
            guard !rebaseIfNeeded(observation, at: date) else { return }
            let screen = screenState()
            let canPresent = recordingHealthy && !screen.locked && screen.active
            let newlyReady = reminder.observe(at: date, forecasts: observation.forecasts,
                                               enabled: observation.enabled, canPresent: canPresent,
                                               calendar: dashboard.calendar)
            guard canPresent else {
                cancelTask()
                reminderWindow?.close()
                return
            }
            let goals = eligible(queuedGoals.union(newlyReady), in: observation)
            queuedGoals = []
            queuedDate = nil
            guard !goals.isEmpty else { return }
            if present(goals: goals, preview: false, settings: observation.settings, at: date) {
                reminder.didPresent(goals, at: date, calendar: dashboard.calendar)
            } else {
                returnUnshownGoals(at: date)
            }
        } catch {
            cancelTask()
            reminder.resetObservation()
            observedInputs = nil
            reminderWindow?.close()
            logger.error("显示达标提醒失败：\(error.localizedDescription, privacy: .public)")
        }
    }

    private func returnUnshownGoals(at date: Date) {
        do {
            let observation = try loadObservation(at: date)
            rebaseIfNeeded(observation, at: date)
            _ = reminder.observe(at: date, forecasts: observation.forecasts, enabled: observation.enabled,
                                  canPresent: false, calendar: dashboard.calendar)
        } catch {
            reminder.resetObservation()
            observedInputs = nil
        }
    }

    private func cancelTask() {
        presentationGeneration += 1
        presentationTask?.cancel()
        presentationTask = nil
        queuedGoals = []
        queuedDate = nil
    }

    private func present(goals: Set<WorkGoalKind>, preview: Bool, settings: AppSettings, at date: Date) -> Bool {
        let screen = screenState()
        guard !screen.locked, screen.active, preview || recordingHealthy else { return false }
        if reminderWindow == nil { reminderWindow = GoalAchievementReminderWindowController() }
        return reminderWindow?.present(goals: goals, preview: preview, settings: settings,
                                       at: date, calendar: dashboard.calendar) == true
    }
}

@MainActor
private final class GoalAchievementReminderPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { close() }
}

@MainActor
private final class GoalAchievementReminderWindowController: NSWindowController {
    private let titleLabel = NSTextField(labelWithString: "今日工时目标已达成")
    private let dateLabel = NSTextField(labelWithString: "")
    private let messageLabel = NSTextField(wrappingLabelWithString: "")
    private let previewLabel = NSTextField(labelWithString: "预览 · 不占用当天提醒次数")

    init() {
        let panel = GoalAchievementReminderPanel(contentRect: NSRect(x: 0, y: 0, width: 440, height: 250),
                                                 styleMask: [.titled, .closable, .nonactivatingPanel],
                                                 backing: .buffered, defer: false)
        panel.title = "ChronoDesk · 目标达成"
        panel.isReleasedWhenClosed = false
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.level = .floating
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        super.init(window: panel)
        let surface = AppSurfaceView()
        surface.identifier = NSUserInterfaceItemIdentifier("goal-achievement-reminder")
        let icon = NSImageView(image: NSImage(systemSymbolName: "checkmark.circle", accessibilityDescription: "目标达成") ?? NSImage())
        icon.contentTintColor = AppPalette.green
        icon.setAccessibilityElement(false)
        icon.widthAnchor.constraint(equalToConstant: 30).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 30).isActive = true
        titleLabel.identifier = NSUserInterfaceItemIdentifier("goal-achievement-title")
        titleLabel.font = .systemFont(ofSize: 19, weight: .semibold)
        let badge = AppCardView(icon, fill: AppPalette.selection, insets: NSEdgeInsets(top: 8, left: 8, bottom: 8, right: 8))
        let header = NSStackView(views: [badge, titleLabel]); header.spacing = 12; header.alignment = .centerY
        dateLabel.font = .systemFont(ofSize: 12); dateLabel.textColor = AppPalette.muted
        messageLabel.identifier = NSUserInterfaceItemIdentifier("goal-achievement-message")
        messageLabel.font = .systemFont(ofSize: 14)
        previewLabel.identifier = NSUserInterfaceItemIdentifier("goal-achievement-preview")
        previewLabel.font = .systemFont(ofSize: 11); previewLabel.textColor = AppPalette.muted
        let dismiss = AppButton(title: "知道了", target: self, action: #selector(dismissReminder))
        dismiss.identifier = NSUserInterfaceItemIdentifier("goal-achievement-dismiss")
        dismiss.appearanceRole = .primary
        dismiss.keyEquivalent = "\r"
        let footer = NSStackView(views: [NSView(), dismiss]); footer.spacing = 8
        let stack = NSStackView(views: [header, dateLabel, messageLabel, previewLabel, footer])
        stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        surface.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: surface.leadingAnchor, constant: 26),
            stack.trailingAnchor.constraint(equalTo: surface.trailingAnchor, constant: -26),
            stack.topAnchor.constraint(equalTo: surface.topAnchor, constant: 24),
            stack.bottomAnchor.constraint(equalTo: surface.bottomAnchor, constant: -22),
            messageLabel.widthAnchor.constraint(equalTo: stack.widthAnchor),
            footer.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])
        panel.contentView = surface
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func present(goals: Set<WorkGoalKind>, preview: Bool, settings: AppSettings, at date: Date,
                 calendar: LocalDayCalendar) -> Bool {
        guard !goals.isEmpty, let window else { return false }
        titleLabel.stringValue = goals.count > 1 ? "今日工时目标已达成"
            : goals.contains(.daily) ? "每日工时目标已达成" : "7 天日均目标已达成"
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.timeZone = calendar.calendar.timeZone
        formatter.dateFormat = "yyyy 年 M 月 d 日 EEEE"
        dateLabel.stringValue = formatter.string(from: date)
        var messages: [String] = []
        if goals.contains(.daily) {
            messages.append("每日目标：\(DurationText.string((settings.dailyGoalHours * 3600).rounded()))")
        }
        if goals.contains(.weekly) {
            messages.append("7 天日均目标：\(DurationText.string((settings.weeklyGoalHours * 3600).rounded()))")
        }
        messageLabel.stringValue = messages.joined(separator: "\n")
        previewLabel.isHidden = !preview
        window.contentView?.layoutSubtreeIfNeeded()
        window.setContentSize(NSSize(width: 440, height: max(220, window.contentView?.fittingSize.height ?? 250)))
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        if let frame = screen?.visibleFrame {
            window.setFrameOrigin(NSPoint(x: frame.midX - window.frame.width / 2,
                                          y: frame.midY - window.frame.height / 2))
        }
        showWindow(nil)
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
        return window.isVisible
    }

    @objc private func dismissReminder() { close() }
}
