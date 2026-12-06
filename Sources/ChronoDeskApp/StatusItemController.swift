import AppKit
import ChronoDeskCore

@MainActor
final class StatusItemController: NSObject {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let dashboard: DashboardService
    private let settingsRepository: SettingsRepository
    private let onOpenHistory: () -> Void
    private let onOpenPeriod: (HistorySelection.Mode, Date) -> Void
    private let onOpenSettings: () -> Void
    private let onAcknowledgeRecordingFailure: () -> Void
    private let popover = NSPopover()
    private let panel = StatusOverviewController()
    private var recordingWarning: String?

    var overviewView: NSView { panel.view }

    init(
        dashboard: DashboardService,
        settingsRepository: SettingsRepository,
        onOpenHistory: @escaping () -> Void,
        onOpenPeriod: @escaping (HistorySelection.Mode, Date) -> Void = { _, _ in },
        onOpenTrends: @escaping () -> Void = {},
        onReminderSettings: @escaping () -> Void = {},
        onOpenSettings: @escaping () -> Void = {},
        onAcknowledgeRecordingFailure: @escaping () -> Void,
        onDataChanged: @escaping () -> Void
    ) {
        self.dashboard = dashboard
        self.settingsRepository = settingsRepository
        self.onOpenHistory = onOpenHistory
        self.onOpenPeriod = onOpenPeriod
        self.onOpenSettings = onOpenSettings
        self.onAcknowledgeRecordingFailure = onAcknowledgeRecordingFailure
        super.init()
        statusItem.button?.target = self
        statusItem.button?.action = #selector(togglePopover)
        statusItem.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        statusItem.button?.toolTip = "ChronoDesk · 查看工时"
        popover.behavior = .transient
        popover.contentViewController = panel
        panel.onSevenDays = { [weak self] in self?.open(.sevenDays) }
        panel.onWeek = { [weak self] in self?.open(.week) }
        panel.onMonth = { [weak self] in self?.open(.month) }
        panel.onHistory = { [weak self] in self?.popover.performClose(nil); self?.onOpenHistory() }
        panel.onSettings = { [weak self] in self?.popover.performClose(nil); self?.onOpenSettings() }
        panel.onAcknowledge = { [weak self] in self?.onAcknowledgeRecordingFailure() }
        panel.onRetry = { [weak self] in self?.refresh(recordingWarning: self?.recordingWarning) }
    }

    func refresh(now: Date = Date(), recordingWarning: String? = nil) {
        self.recordingWarning = recordingWarning
        do {
            let settings = try settingsRepository.load()
            let calendar = dashboard.calendar
            let todayDate = calendar.dateString(now)
            let week = calendar.weekRange(containing: now)
            let monthAnchor = calendar.currentMonthlyAnchor(now: now, basis: settings.monthlyBasis)
            let month = calendar.monthlyRange(containing: monthAnchor, basis: settings.monthlyBasis)
            let goalRange = WeeklyGoalProgress.range(containing: now, calendar: calendar)
            let sevenRange = HistorySelection(mode: .sevenDays, anchor: now, calendar: calendar).range
            let from = [week.from, month.from, goalRange.from, sevenRange.from].min()!
            let stats = try dashboard.range(from: from, through: todayDate, now: now)
            guard let today = stats.last else { throw ChronoDeskError.invalidDateRange }
            let sevenSummary = PeriodSummary(stats: stats.filter { $0.date >= sevenRange.from && $0.date <= sevenRange.through },
                                             today: todayDate, includeToday: settings.includeTodayInAverage)
            let weekSummary = PeriodSummary(stats: stats.filter { $0.date >= week.from }, today: todayDate,
                                            includeToday: settings.includeTodayInAverage)
            let monthSummary = PeriodSummary(stats: stats.filter { $0.date >= month.from }, today: todayDate,
                                             includeToday: settings.includeTodayInAverage)
            let duration = today.workDuration > 0 ? DurationText.string(today.workDuration) : nil
            statusItem.button?.image = duration == nil ? AppBrand.menuBarIcon : nil
            statusItem.button?.title = [recordingWarning == nil ? nil : "⚠︎", duration].compactMap { $0 }.joined(separator: " ")
            statusItem.button?.setAccessibilityLabel(["ChronoDesk", duration ?? "今日暂无工时", recordingWarning].compactMap { $0 }.joined(separator: "，"))
            statusItem.button?.toolTip = recordingWarning ?? "ChronoDesk · 首次解锁至最后锁屏，包含中间休息"
            let goalProgress = WeeklyGoalProgress(stats: stats, today: todayDate,
                                                  targetHours: settings.weeklyGoalHours, calendar: calendar)
            let forecast = GoalForecast(today: today, requiredTodayDuration: goalProgress.requiredTodayDuration,
                                        enabled: goalProgress.isEnabled, now: now,
                                        recordingHealthy: recordingWarning == nil, calendar: calendar)
            panel.update(today: today, seven: sevenSummary, week: weekSummary, month: monthSummary,
                         settings: settings, warning: recordingWarning, now: now, sevenRange: sevenRange,
                         monthRange: DateRange(from: month.from, through: month.to), forecast: forecast,
                         calendar: calendar)
        } catch {
            statusItem.button?.image = nil
            statusItem.button?.title = " ⚠︎ --"
            statusItem.button?.setAccessibilityLabel("ChronoDesk，数据读取失败")
            statusItem.button?.toolTip = "数据读取失败：\(error.localizedDescription)"
            panel.showError(error, warning: recordingWarning)
        }
    }

    private func open(_ mode: HistorySelection.Mode) {
        popover.performClose(nil)
        let now = Date()
        if let settings = try? settingsRepository.load() {
            let selection = HistorySelection(mode: mode, anchor: now, calendar: dashboard.calendar,
                                             monthlyBasis: settings.monthlyBasis)
            onOpenPeriod(mode, selection.currentAnchor(now: now))
        } else { onOpenPeriod(mode, now) }
    }

    @objc private func togglePopover() {
        if NSApp.currentEvent?.type == .rightMouseUp {
            let menu = NSMenu()
            for (title, action) in [("打开工时记录", #selector(openHistory)), ("设置…", #selector(openSettings)),
                                    ("退出 ChronoDesk", #selector(quit))] {
                let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
                item.target = self; menu.addItem(item)
            }
            statusItem.menu = menu
            statusItem.button?.performClick(nil)
            statusItem.menu = nil
            return
        }
        if popover.isShown { popover.performClose(nil); return }
        refresh(recordingWarning: recordingWarning)
        guard let button = statusItem.button else { return }
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
    }

    @objc private func openHistory() { onOpenHistory() }
    @objc private func openSettings() { onOpenSettings() }
    @objc private func quit() { NSApp.terminate(nil) }
}

@MainActor
private final class StatusOverviewController: NSViewController {
    var onSevenDays: (() -> Void)?
    var onWeek: (() -> Void)?
    var onMonth: (() -> Void)?
    var onHistory: (() -> Void)?
    var onSettings: (() -> Void)?
    var onAcknowledge: (() -> Void)?
    var onRetry: (() -> Void)?
    private let duration = NSTextField(labelWithString: "—")
    private let state = NSTextField(wrappingLabelWithString: "")
    private let seven = NSTextField(labelWithString: "—")
    private let week = NSTextField(labelWithString: "—")
    private let month = NSTextField(labelWithString: "—")
    private let sevenButton = AppButton(title: "7 天日均", target: nil, action: nil)
    private let monthButton = AppButton(title: "本月日均", target: nil, action: nil)
    private let basis = NSTextField(labelWithString: "")
    private let warning = NSTextField(wrappingLabelWithString: "")
    private let weeklyGoalStatus = NSTextField(labelWithString: "")
    private let statisticsHelp = InfoButton(title: "口径")
    private let goalRow = NSStackView()
    private let acknowledge = AppButton(title: "已核对，清除提醒", target: nil, action: nil)
    private let retry = AppButton(title: "重新读取", target: nil, action: nil)

    override func loadView() {
        view = AppSurfaceView(frame: NSRect(x: 0, y: 0, width: 350, height: 440))
        view.identifier = NSUserInterfaceItemIdentifier("status-overview")
        let title = NSTextField(labelWithString: "今日工时")
        title.textColor = AppPalette.accent; title.font = .systemFont(ofSize: 13, weight: .semibold)
        title.setAccessibilityElement(false)
        duration.setAccessibilityLabel("今日工时")
        duration.font = .monospacedDigitSystemFont(ofSize: 43, weight: .semibold)
        duration.textColor = AppPalette.text
        state.font = .systemFont(ofSize: 13); state.textColor = AppPalette.muted
        basis.font = .systemFont(ofSize: 12); basis.textColor = AppPalette.muted
        statisticsHelp.setAccessibilityLabel("统计口径")
        weeklyGoalStatus.identifier = NSUserInterfaceItemIdentifier("weekly-goal-status")
        weeklyGoalStatus.font = .systemFont(ofSize: 13, weight: .medium)
        seven.identifier = NSUserInterfaceItemIdentifier("status-seven-day-average")
        week.identifier = NSUserInterfaceItemIdentifier("status-week-average")
        month.identifier = NSUserInterfaceItemIdentifier("status-month-average")
        warning.textColor = .systemOrange; warning.font = .systemFont(ofSize: 12)
        acknowledge.target = self; acknowledge.action = #selector(clearWarning)
        retry.target = self; retry.action = #selector(retryRead)
        let weekButton = button("本周日均", action: #selector(openWeek))
        for control in [sevenButton, weekButton, monthButton] {
            control.bezelStyle = .inline; control.isBordered = false
            control.appearanceRole = .text
            control.contentTintColor = AppPalette.accent
            control.font = .systemFont(ofSize: 13); control.alignment = .left
        }
        sevenButton.target = self; sevenButton.action = #selector(openSevenDays)
        monthButton.target = self; monthButton.action = #selector(openMonth)
        weekButton.toolTip = "查看本周"; monthButton.toolTip = "查看本月或考勤周期"
        let summary = NSStackView()
        summary.orientation = .vertical; summary.alignment = .leading; summary.spacing = 2
        for value in [seven, week, month] {
            value.font = .monospacedDigitSystemFont(ofSize: 13, weight: .medium)
            value.textColor = AppPalette.text; value.alignment = .right
        }
        for (button, value) in [(sevenButton, seven), (weekButton, week), (monthButton, month)] {
            let row = NSStackView(views: [button, NSView(), value])
            row.alignment = .centerY; row.spacing = 8
            summary.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: summary.widthAnchor).isActive = true
            row.heightAnchor.constraint(equalToConstant: 30).isActive = true
        }
        let goalTitle = NSTextField(labelWithString: "7 天日均目标")
        goalTitle.font = .systemFont(ofSize: 12); goalTitle.textColor = AppPalette.muted
        goalRow.orientation = .horizontal; goalRow.alignment = .centerY; goalRow.spacing = 8
        [goalTitle, NSView(), weeklyGoalStatus].forEach { goalRow.addArrangedSubview($0) }
        let openRecords = button("打开工时记录", action: #selector(openHistory))
        openRecords.appearanceRole = .primary
        openRecords.image = NSImage(systemSymbolName: "calendar", accessibilityDescription: nil)
        openRecords.bezelStyle = .rounded; openRecords.keyEquivalent = "\r"
        let settings = button("设置…", action: #selector(openSettings))
        settings.identifier = NSUserInterfaceItemIdentifier("status-settings")
        settings.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: nil)
        let quit = button("退出 ChronoDesk", action: #selector(quit))
        for control in [settings, quit] {
            control.isBordered = false; control.appearanceRole = .text
            control.contentTintColor = AppPalette.text
            control.alignment = .left; control.font = .systemFont(ofSize: 12)
        }
        quit.contentTintColor = AppPalette.muted
        let today = NSStackView(views: [title, duration, state])
        today.orientation = .vertical; today.alignment = .leading; today.spacing = 4
        state.widthAnchor.constraint(equalTo: today.widthAnchor).isActive = true
        let hero = AppCardView(today, fill: AppPalette.selection, insets: NSEdgeInsets(top: 14, left: 16, bottom: 14, right: 16))
        let periodHeader = NSStackView(views: [basis, NSView(), statisticsHelp])
        let periods = NSStackView(views: [summary, periodHeader])
        periods.orientation = .vertical; periods.alignment = .leading; periods.spacing = 2
        for item in [summary, periodHeader] { item.widthAnchor.constraint(equalTo: periods.widthAnchor).isActive = true }
        let periodCard = AppCardView(periods, insets: NSEdgeInsets(top: 6, left: 8, bottom: 6, right: 10))
        let footer = NSStackView(views: [settings, NSView(), quit])
        let stack = NSStackView(views: [hero, goalRow, periodCard, warning, acknowledge, retry, openRecords, footer])
        stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            stack.topAnchor.constraint(equalTo: view.topAnchor, constant: 16),
            stack.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -12),
        ])
        for child in [hero, goalRow, periodCard, warning, openRecords, footer] {
            child.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        acknowledge.isHidden = true; retry.isHidden = true; warning.isHidden = true
    }

    func update(today: DayStats, seven sevenSummary: PeriodSummary, week summary: PeriodSummary,
                month monthSummary: PeriodSummary, settings: AppSettings, warning message: String?, now: Date,
                sevenRange: DateRange, monthRange: DateRange, forecast: GoalForecast, calendar: LocalDayCalendar) {
        _ = view
        duration.stringValue = today.workDuration > 0 ? DurationText.string(today.workDuration) : "—"
        AppTypography.duration(duration.stringValue, in: duration, size: 43, unitSize: 17)
        let formatter = DateFormatter(); formatter.dateFormat = "HH:mm"; formatter.timeZone = calendar.calendar.timeZone
        let recordingState = today.deleted ? "已删除" : today.ongoing ? "进行中" : today.workDuration > 0 ? "已锁屏" : "暂无记录"
        state.stringValue = [recordingState, today.edited ? "已调整" : nil,
                             today.firstUnlock.map { "\(formatter.string(from: $0)) 开始" }].compactMap { $0 }.joined(separator: " · ")
        state.textColor = today.ongoing ? AppPalette.green : AppPalette.muted
        seven.stringValue = sevenSummary.days > 0 ? DurationText.string(sevenSummary.averageDuration) : "—"
        week.stringValue = summary.days > 0 ? DurationText.string(summary.averageDuration) : "—"
        month.stringValue = monthSummary.days > 0 ? DurationText.string(monthSummary.averageDuration) : "—"
        seven.setAccessibilityLabel("7 天日均工时")
        week.setAccessibilityLabel("本周日均工时")
        sevenButton.toolTip = "\(sevenRange.from) — \(sevenRange.through) · \(sevenSummary.days) 个有效记录日"
        let attendance = settings.monthlyBasis == .attendance
        monthButton.title = attendance ? "本期日均" : "本月日均"
        month.setAccessibilityLabel("\(monthButton.title)工时")
        monthButton.toolTip = "\(monthRange.from) — \(monthRange.through)"
        basis.stringValue = settings.includeTodayInAverage ? "日均含今天" : "日均不含今天"
        statisticsHelp.infoText = "工时为首次解锁至最后锁屏的跨度，包含中间休息。进行中的今天计算至当前时间。\n\n日均只统计有正工时的日期，排除未确认周末、已删除和未来日期。\n近 7 天：\(sevenRange.from) — \(sevenRange.through)。\n\(attendance ? "本期" : "本月")：\(monthRange.from) — \(monthRange.through)。"
        weeklyGoalStatus.stringValue = settings.weeklyGoalHours > 0 ? GoalForecastPresentation.text(forecast, calendar: calendar) : ""
        weeklyGoalStatus.textColor = forecast.state == .met ? AppPalette.green : AppPalette.text
        goalRow.isHidden = settings.weeklyGoalHours <= 0
        warning.stringValue = message ?? ""; warning.isHidden = message == nil
        acknowledge.isHidden = message == nil; retry.isHidden = true
        resize()
    }

    func showError(_ error: Error, warning message: String?) {
        _ = view
        duration.stringValue = "—"; seven.stringValue = "—"; week.stringValue = "—"; month.stringValue = "—"
        state.stringValue = "暂时无法读取工时"
        state.textColor = AppPalette.muted
        weeklyGoalStatus.stringValue = ""; goalRow.isHidden = true
        statisticsHelp.infoText = "工时数据暂时不可用，请重新读取或打开记录核对。"
        basis.stringValue = ""
        warning.stringValue = [error.localizedDescription, message].compactMap { $0 }.joined(separator: "\n")
        warning.isHidden = false; acknowledge.isHidden = true; retry.isHidden = false
        resize()
    }

    private func resize() {
        view.layoutSubtreeIfNeeded()
        preferredContentSize = NSSize(width: 350, height: view.fittingSize.height)
    }
    private func button(_ title: String, action: Selector) -> AppButton {
        let control = AppButton(title: title, target: self, action: action)
        control.font = .systemFont(ofSize: 12); return control
    }
    @objc private func openSevenDays() { onSevenDays?() }
    @objc private func openWeek() { onWeek?() }
    @objc private func openMonth() { onMonth?() }
    @objc private func openHistory() { onHistory?() }
    @objc private func openSettings() { onSettings?() }
    @objc private func clearWarning() { onAcknowledge?() }
    @objc private func retryRead() { onRetry?() }
    @objc private func quit() { NSApp.terminate(nil) }
}
