import AppKit
import ChronoDeskCore

@MainActor
final class HistoryWindowController: NSWindowController {
    private let historyViewController: HistoryViewController

    init(dashboard: DashboardService, settingsRepository: SettingsRepository,
         onDataChanged: @escaping () -> Void, onBackup: (() -> Void)? = nil, onRestore: (() -> Void)? = nil,
         onReminderSettings: (() -> Void)? = nil, onReminderPreview: (() -> Void)? = nil,
         onGoalReminderPreview: (() -> Void)? = nil) {
        historyViewController = HistoryViewController(dashboard: dashboard, settingsRepository: settingsRepository,
                                                     onDataChanged: onDataChanged, onBackup: onBackup, onRestore: onRestore,
                                                     onReminderSettings: onReminderSettings, onReminderPreview: onReminderPreview,
                                                     onGoalReminderPreview: onGoalReminderPreview)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1150, height: 800),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.title = "ChronoDesk"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.isMovableByWindowBackground = true
        window.minSize = NSSize(width: 900, height: 660)
        window.autorecalculatesKeyViewLoop = true
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.sharingType = .readOnly
        window.contentViewController = historyViewController
        window.center()
        window.setFrameAutosaveName("ChronoDeskHistoryWindow")
        window.isReleasedWhenClosed = false
        super.init(window: window)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func refreshIfVisible(now: Date = Date()) { if window?.isVisible == true { historyViewController.refreshWorkspace(now: now) } }
    func showSettings() { historyViewController.showWorkspacePage(.settings) }
    func showTrends() { historyViewController.showWorkspacePage(.trends) }
    func showHistory() { historyViewController.showCurrentCalendar() }
    func showReleaseNotes() { historyViewController.showWorkspacePage(.releases) }
    func select(mode: HistorySelection.Mode, date: Date) { historyViewController.select(mode: mode, date: date) }
    func setRecordingWarning(_ warning: String?, affectedDate: Date? = nil) { historyViewController.setRecordingWarning(warning, affectedDate: affectedDate) }
    func didRestoreData() { historyViewController.didRestoreData() }

    func captureContent(to url: URL) throws {
        guard let contentView = window?.contentView,
              let representation = contentView.bitmapImageRepForCachingDisplay(in: contentView.bounds) else {
            throw CocoaError(.fileWriteUnknown)
        }
        contentView.layoutSubtreeIfNeeded()
        contentView.cacheDisplay(in: contentView.bounds, to: representation)
        guard let data = representation.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }
}

@MainActor
private final class HistoryBackgroundView: NSView {
    var navigateDay: ((Int) -> Void)?
    var navigatePeriod: ((Int) -> Void)?
    var openSettings: (() -> Void)?
    override var acceptsFirstResponder: Bool { true }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
        if modifiers == .command, event.charactersIgnoringModifiers == ",", let openSettings {
            openSettings()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 123: navigatePeriod?(-1)
        case 124: navigatePeriod?(1)
        case 125: navigateDay?(1)
        case 126: navigateDay?(-1)
        default: super.keyDown(with: event)
        }
    }
    override var isOpaque: Bool { true }
    override func draw(_ dirtyRect: NSRect) { AppPalette.content.setFill(); NSBezierPath(rect: dirtyRect).fill() }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); needsDisplay = true }
}

@MainActor
private final class HistoryViewController: NSViewController {
    enum Page: Hashable { case history, settings, trends, releases }
    private let dashboard: DashboardService
    private let settingsRepository: SettingsRepository
    private let onDataChanged: () -> Void
    private let onBackup: (() -> Void)?
    private let onRestore: (() -> Void)?
    private let onReminderSettings: (() -> Void)?
    private let onReminderPreview: (() -> Void)?
    private let onGoalReminderPreview: (() -> Void)?
    private let positions: HistoryPositions
    private var selection: HistorySelection
    private var state = HistoryState()
    private var stats: [DayStats] { state.snapshot?.stats ?? [] }
    private var selectedDate: String?
    private var warning: String?
    private var warningDate: Date?
    private var exportedURL: URL?
    private var deletedRecord: (String, DayRecordState)?
    private var detailsExpanded = false
    private var currentPage: Page = .history
    private let pageHost = NSView()
    private let historyPage = AppSurfaceView()
    private var pageConstraints: [NSLayoutConstraint] = []
    private var settingsController: SettingsViewController?
    private var trendsController: MonthlyTrendsViewController?
    private let trendsPage = AppSurfaceView()
    private var releasesController: ReleaseNotesViewController?
    private let sidebarToday = NSTextField(labelWithString: "—")
    private let sidebarStart = NSTextField(labelWithString: "")
    private let sidebarHealth = NSTextField(labelWithString: "自动记录正常")
    private var sidebarButtons: [Page: AppButton] = [:]
    private var lastRefreshNow = Date()

    private let modeControl = AppSegmentedControl(labels: ["周", "月", "近 7 天", "近 30 天", "自定义"], trackingMode: .selectOne, target: nil, action: nil)
    private let previousButton = AppButton()
    private let currentButton = AppButton(title: "本月", target: nil, action: nil)
    private let nextButton = AppButton()
    private let datePicker = NSDatePicker()
    private let customRangeButton = AppButton(title: "选择日期范围…", target: nil, action: nil)
    private let customRangePopover = NSPopover()
    private let periodRange = NSTextField(labelWithString: "")
    private let exportButton = AppButton(title: "导出 CSV", target: nil, action: nil)
    private let averageValue = NSTextField(labelWithString: "—")
    private let totalValue = NSTextField(labelWithString: "—")
    private let daysValue = NSTextField(labelWithString: "—")
    private let comparisonLabel = NSTextField(labelWithString: "")
    private let includeToday = AppCheckbox(title: "计入今天", target: nil, action: nil)
    private let monthlyBasisControl = AppSegmentedControl(labels: ["自然月", "考勤周期"], trackingMode: .selectOne, target: nil, action: nil)
    private let presentation = AppSegmentedControl(labels: ["日历", "工时走势", "每日时段"], trackingMode: .selectOne, target: nil, action: nil)
    private let chart = WorkBarChartView()
    private let monthCalendar = MonthCalendarView()
    private let timeLine = WorkTimeLineView()
    private let timeLineScroll = NSScrollView()
    private let plotContainer = NSView()
    private let detailContainer = NSStackView()
    private lazy var detailSurface = AppCardView(detailContainer)
    private let goalsContainer = NSStackView()
    private lazy var goalSurface: AppCardView = {
        let row = horizontal([goalsContainer, NSView(), goalHelp])
        row.heightAnchor.constraint(equalTo: goalsContainer.heightAnchor).isActive = true
        let surface = AppCardView(row, fill: AppPalette.accent.withAlphaComponent(0.055),
                                  insets: NSEdgeInsets(top: 6, left: 12, bottom: 6, right: 12))
        surface.identifier = NSUserInterfaceItemIdentifier("history-goal-surface")
        return surface
    }()
    private let detailTitle = NSTextField(labelWithString: "选择一天查看详情")
    private let detailText = NSTextField(labelWithString: "")
    private let targetText = NSTextField(labelWithString: "")
    private let editButton = AppButton(title: "调整时间…", target: nil, action: nil)
    private let actions = NSPopUpButton(frame: .zero, pullsDown: true)
    private let statusLabel = NSTextField(labelWithString: "")
    private let retryButton = AppButton(title: "重试", target: nil, action: nil)
    private let undoButton = AppButton(title: "撤销删除", target: nil, action: nil)
    private let revealButton = AppButton(title: "在 Finder 中显示", target: nil, action: nil)
    private let warningButton = AppButton(title: "", target: nil, action: nil)
    private let goalButton = NSPopUpButton(frame: .zero, pullsDown: false)
    private let weeklyGoalButton = NSPopUpButton(frame: .zero, pullsDown: false)
    private let weeklyGoalStatus = NSTextField(labelWithString: "")
    private let dailyGoalStatus = NSTextField(labelWithString: "")
    private lazy var dailyGoalRow = goalRow("每日目标", value: dailyGoalStatus)
    private lazy var weeklyGoalRow = goalRow("7 天日均目标", value: weeklyGoalStatus)
    private let statisticsHelp = InfoButton()
    private let goalHelp = InfoButton(title: "依据")
    private let settingsButton = AppButton(title: "设置…", target: nil, action: nil)
    private let settingsPopover = NSPopover()
    private let deleteButton = AppButton(title: "删除", target: nil, action: nil)
    private let restoreButton = AppButton(title: "恢复自动统计", target: nil, action: nil)
    private let detailDuration = NSTextField(labelWithString: "—")
    private let detailForecast = NSTextField(labelWithString: "")
    private let confirmWorkButton = AppButton(title: "确定工作", target: nil, action: nil)
    private let endWorkButton = AppButton(title: "结束工作", target: nil, action: nil)

    init(dashboard: DashboardService, settingsRepository: SettingsRepository, onDataChanged: @escaping () -> Void,
         onBackup: (() -> Void)?, onRestore: (() -> Void)?, onReminderSettings: (() -> Void)?,
         onReminderPreview: (() -> Void)?, onGoalReminderPreview: (() -> Void)?) {
        self.dashboard = dashboard
        self.settingsRepository = settingsRepository
        self.onDataChanged = onDataChanged
        self.onBackup = onBackup
        self.onRestore = onRestore
        self.onReminderSettings = onReminderSettings
        self.onReminderPreview = onReminderPreview
        self.onGoalReminderPreview = onGoalReminderPreview
        let settings = (try? settingsRepository.load()) ?? AppSettings()
        let now = Date()
        let positions = HistoryPositions(calendar: dashboard.calendar, settings: settings, now: now)
        self.positions = positions
        self.selection = positions[positions.lastMode].selection(for: positions.lastMode, now: now, calendar: dashboard.calendar,
                                                                monthlyBasis: settings.monthlyBasis)
        self.state = HistoryState(settings: settings)
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func loadView() {
        let background = HistoryBackgroundView()
        background.navigateDay = { [weak self] offset in if self?.currentPage == .history { self?.moveDay(offset) } }
        background.navigatePeriod = { [weak self] offset in if self?.currentPage == .history { self?.movePeriod(offset) } }
        background.openSettings = { [weak self] in self?.showSettings() }
        view = background
        configureControls(); buildLayout()
    }
    override func viewDidAppear() { super.viewDidAppear(); refresh(); focusPresentation() }
    func showCurrentCalendar() {
        _ = view
        let weekly = selection.mode == .week || selection.mode == .sevenDays
        presentation.selectedSegment = 0
        showPeriod(weekly ? .week : .month, at: HistoryPosition())
    }
    func select(mode: HistorySelection.Mode, date: Date) {
        _ = view
        let now = Date()
        let settings = (try? settingsRepository.load()) ?? state.settings
        let current = HistorySelection(mode: mode, calendar: dashboard.calendar, monthlyBasis: settings.monthlyBasis).currentAnchor(now: now)
        let anchor = mode == .month || mode == .week ? date : min(date, now)
        let position = dashboard.calendar.calendar.isDate(anchor, inSameDayAs: current) ? HistoryPosition()
            : HistoryPosition(anchor: anchor, selectedDate: mode == .month ? nil : dashboard.calendar.dateString(anchor))
        showPeriod(mode, at: position, now: now)
    }
    func setRecordingWarning(_ warning: String?, affectedDate: Date? = nil) {
        self.warningDate = affectedDate
        self.warning = warning
        if isViewLoaded { updateWarning() }
    }

    func didRestoreData() {
        deletedRecord = nil
        undoButton.isHidden = true
        exportedURL = nil
        revealButton.isHidden = true
        view.window?.undoManager?.removeAllActions()
        detailsExpanded = false
        refresh()
    }

    func refresh(now: Date = Date()) {
        lastRefreshNow = now
        refreshSidebar(now: now)
        let position = positions[selection.mode]
        selectedDate = position.selectedDate
        do {
            let settings = try settingsRepository.load()
            selection = position.selection(for: selection.mode, now: now, calendar: dashboard.calendar, monthlyBasis: settings.monthlyBasis)
            updatePeriodNavigation(now: now)
            try state.reload(selection: selection, dashboard: dashboard, settingsRepository: settingsRepository, now: now)
            guard let snapshot = state.snapshot else { return }
            includeToday.state = state.settings.includeTodayInAverage ? .on : .off
            selectGoalMenuItem()
            updateGoals(now: now)
            let summary = snapshot.summary
            averageValue.stringValue = summary.days > 0 ? DurationText.string(summary.averageDuration) : "—"
            totalValue.stringValue = DurationText.string(summary.totalDuration)
            daysValue.stringValue = "\(summary.days) 天"
            AppTypography.duration(averageValue.stringValue, in: averageValue, size: 29, unitSize: 13)
            AppTypography.duration(totalValue.stringValue, in: totalValue, size: 27, unitSize: 13)
            AppTypography.duration(daysValue.stringValue, in: daysValue, size: 27, unitSize: 13)
            let todayBasis = summary.includesToday ? "含今天，截至 \(timeText(now))" : "不含今天"
            statisticsHelp.infoText = "工时为首次解锁至最后锁屏的跨度，包含中间休息。进行中的今天计算至当前时间。\n\n日均工时\(todayBasis)；未确认周末、无记录、已删除和未来日期不计入。周末支持提前确定工作，当天可点击“结束工作”固定结束时间。\n\n↑ ↓ 选择日期，← → 切换周期。"
            if let previous = snapshot.previousSummary, summary.days > 0 && previous.days > 0 {
                let difference = summary.averageDuration - previous.averageDuration
                comparisonLabel.stringValue = abs(difference) < 60
                    ? "较上期持平"
                    : "较上期 \(difference >= 0 ? "+" : "−")\(DurationText.string(abs(difference)))"
            } else { comparisonLabel.stringValue = "" }
            chart.stats = snapshot.stats
            chart.averageDuration = summary.days > 0 ? summary.averageDuration : nil
            monthCalendar.stats = snapshot.stats
            timeLine.stats = snapshot.stats
            exportButton.isEnabled = true
            retryButton.isHidden = true
            if deletedRecord == nil && exportedURL == nil { statusLabel.stringValue = "" }
        } catch {
            state = HistoryState(settings: state.settings)
            chart.stats = []; chart.averageDuration = nil; monthCalendar.stats = []; timeLine.stats = []
            [averageValue, totalValue, daysValue].forEach { $0.stringValue = "—" }
            updatePeriodNavigation(now: now)
            comparisonLabel.stringValue = ""
            clearGoals()
            statisticsHelp.infoText = "工时数据暂时不可用，请点击重试后查看统计口径。"
            exportButton.isEnabled = false
            statusLabel.stringValue = "加载失败：\(error.localizedDescription)"
            statusLabel.toolTip = String(describing: error)
            retryButton.isHidden = false
        }
        let today = dashboard.calendar.dateString(now)
        let date = selectedDate.flatMap { saved in stats.contains(where: { $0.date == saved }) ? saved : nil }
            ?? stats.first(where: { $0.date == today })?.date
            ?? stats.last(where: { $0.date <= today && $0.workDuration > 0 })?.date
            ?? stats.first?.date
        if let date { selectDay(date) } else { updateDetail() }
        updateWarning()
    }

    private func updatePeriodNavigation(now: Date) {
        let monthly = selection.mode == .month
        let custom = selection.mode == .customRange
        let attendance = monthly && selection.monthlyBasis == .attendance
        let currentAnchor = selection.currentAnchor(now: now)
        let canConfirmAhead = monthly || selection.mode == .week
        let range = selection.range
        modeControl.selectedSegment = HistorySelection.Mode.allCases.firstIndex(of: selection.mode)!
        monthlyBasisControl.selectedSegment = selection.monthlyBasis == .calendarMonth ? 0 : 1
        [periodRange, previousButton, currentButton, nextButton, datePicker].forEach { $0.isHidden = custom }
        customRangeButton.isHidden = !custom
        monthlyBasisControl.isHidden = !monthly
        currentButton.title = monthly ? (attendance ? "本期" : "本月") : selection.mode == .week ? "本周" : "今天"
        datePicker.datePickerElements = monthly ? .yearMonth : .yearMonthDay
        datePicker.maxDate = canConfirmAhead ? nil : currentAnchor
        datePicker.dateValue = selection.anchor
        datePicker.toolTip = monthly ? "选择统计归属月份" : "选择日期，跳转到对应周期"
        datePicker.setAccessibilityLabel(monthly ? "统计归属月份" : "定位日期")
        let rangeText = "\(range.from) — \(range.through)"
        if custom {
            customRangeButton.title = rangeText.replacingOccurrences(of: "-", with: "/")
            customRangeButton.setAccessibilityLabel("自定义日期范围：\(range.from) 至 \(range.through)，点击修改")
        } else {
            periodRange.stringValue = rangeText
        }
        let currentRange = HistorySelection(mode: selection.mode, anchor: currentAnchor, calendar: dashboard.calendar, monthlyBasis: selection.monthlyBasis).range
        nextButton.isEnabled = canConfirmAhead || range.through < currentRange.through
        updatePresentation()
    }

    private func configureControls() {
        modeControl.isPeriodNavigation = true
        modeControl.setAccessibilityLabel("统计周期")
        modeControl.font = .systemFont(ofSize: 13)
        presentation.setAccessibilityLabel("工时展示方式")
        modeControl.target = self; modeControl.action = #selector(changeHistoryMode)
        customRangeButton.identifier = NSUserInterfaceItemIdentifier("custom-range-button")
        customRangeButton.image = NSImage(systemSymbolName: "calendar", accessibilityDescription: "选择日期范围")
        customRangeButton.imagePosition = .imageLeading
        customRangeButton.toolTip = "点击打开日历，选择或输入开始和结束日期"
        bind(customRangeButton, #selector(showCustomRange))
        customRangePopover.behavior = .transient
        monthlyBasisControl.target = self; monthlyBasisControl.action = #selector(changeMonthlyBasis)
        monthlyBasisControl.identifier = NSUserInterfaceItemIdentifier("monthly-basis")
        monthlyBasisControl.setAccessibilityLabel("月统计口径")
        averageValue.identifier = NSUserInterfaceItemIdentifier("period-average")
        totalValue.identifier = NSUserInterfaceItemIdentifier("period-total")
        daysValue.identifier = NSUserInterfaceItemIdentifier("period-days")
        periodRange.identifier = NSUserInterfaceItemIdentifier("period-basis")
        periodRange.setAccessibilityLabel("统计日期范围")
        configure(previousButton, symbol: "chevron.left", help: "上一周期（←）", action: #selector(previousPeriod))
        configure(nextButton, symbol: "chevron.right", help: "下一周期（→）", action: #selector(nextPeriod))
        bind(currentButton, #selector(goToCurrentPeriod)); bind(exportButton, #selector(exportCSV))
        exportButton.image = NSImage(systemSymbolName: "square.and.arrow.up", accessibilityDescription: "导出 CSV")
        exportButton.imagePosition = .imageLeading
        datePicker.datePickerStyle = .textFieldAndStepper; datePicker.datePickerElements = .yearMonthDay
        datePicker.calendar = dashboard.calendar.calendar; datePicker.timeZone = dashboard.calendar.calendar.timeZone
        datePicker.target = self; datePicker.action = #selector(changeDate)
        datePicker.toolTip = "选择日期，跳转到对应周期"
        periodRange.font = .monospacedDigitSystemFont(ofSize: 16, weight: .medium)
        periodRange.lineBreakMode = .byTruncatingMiddle
        periodRange.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        averageValue.font = .monospacedDigitSystemFont(ofSize: 34, weight: .semibold)
        [totalValue, daysValue].forEach { $0.font = .monospacedDigitSystemFont(ofSize: 14, weight: .medium) }
        [comparisonLabel, targetText, statusLabel].forEach { $0.textColor = AppPalette.muted; $0.font = .systemFont(ofSize: 12) }
        statusLabel.lineBreakMode = .byTruncatingMiddle
        statusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        bind(includeToday, #selector(toggleIncludeToday))
        includeToday.identifier = NSUserInterfaceItemIdentifier("period-include-today")
        includeToday.setAccessibilityLabel("工时汇总计入今天")
        presentation.identifier = NSUserInterfaceItemIdentifier("history-presentation")
        let savedPresentation = UserDefaults.standard.object(forKey: "history.presentation.v2") as? Int
            ?? (UserDefaults.standard.integer(forKey: "history.presentation") == 1 ? 2 : 0)
        presentation.selectedSegment = savedPresentation == 2 ? 1 : savedPresentation == 3 ? 2 : 0
        presentation.target = self; presentation.action = #selector(changePresentation)
        for plot in [chart, timeLine] as [WorkDayChartView] {
            plot.calendar = dashboard.calendar
            plot.onSelect = { [weak self] in self?.selectDay($0, reveal: true) }
            plot.navigatePeriod = { [weak self] in self?.movePeriod($0) }
        }
        monthCalendar.calendar = dashboard.calendar
        monthCalendar.onSelect = { [weak self] in self?.selectDay($0, reveal: true) }
        detailTitle.font = .systemFont(ofSize: 14, weight: .semibold)
        detailText.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        bind(editButton, #selector(editSelectedDay)); bind(retryButton, #selector(retry))
        bind(deleteButton, #selector(deleteSelectedDay)); bind(restoreButton, #selector(resetSelectedDay))
        bind(confirmWorkButton, #selector(confirmSelectedWork)); bind(endWorkButton, #selector(endSelectedWork))
        confirmWorkButton.identifier = NSUserInterfaceItemIdentifier("confirm-weekend-work")
        endWorkButton.identifier = NSUserInterfaceItemIdentifier("end-weekend-work")
        detailDuration.identifier = NSUserInterfaceItemIdentifier("day-duration")
        detailText.identifier = NSUserInterfaceItemIdentifier("day-times")
        bind(undoButton, #selector(undoDelete)); bind(revealButton, #selector(revealExport))
        [retryButton, undoButton, revealButton].forEach { $0.isHidden = true }
        actions.addItem(withTitle: "更多操作")
        addAction("删除当天记录", selector: #selector(deleteSelectedDay))
        addAction("恢复自动统计", selector: #selector(resetSelectedDay))
        actions.menu?.autoenablesItems = false
        warningButton.isBordered = false; warningButton.contentTintColor = .systemOrange
        warningButton.alignment = .left; warningButton.font = .systemFont(ofSize: 12)
        warningButton.cell?.lineBreakMode = .byTruncatingTail
        warningButton.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        bind(warningButton, #selector(inspectWarning))
        goalButton.identifier = NSUserInterfaceItemIdentifier("daily-goal")
        weeklyGoalButton.identifier = NSUserInterfaceItemIdentifier("weekly-goal")
        weeklyGoalStatus.identifier = NSUserInterfaceItemIdentifier("weekly-goal-status")
        weeklyGoalStatus.font = .systemFont(ofSize: 12, weight: .medium)
        dailyGoalStatus.font = .systemFont(ofSize: 12, weight: .medium)
        dailyGoalStatus.identifier = NSUserInterfaceItemIdentifier("daily-goal-status")
        goalHelp.setAccessibilityLabel("工时目标计算依据")
        goalsContainer.identifier = NSUserInterfaceItemIdentifier("history-goals")
        detailContainer.identifier = NSUserInterfaceItemIdentifier("day-detail")
        statisticsHelp.identifier = NSUserInterfaceItemIdentifier("statistics-help")
        goalHelp.identifier = NSUserInterfaceItemIdentifier("weekly-goal-help")
        settingsButton.identifier = NSUserInterfaceItemIdentifier("history-settings")
        bind(settingsButton, #selector(showSettings))
        goalButton.target = self; goalButton.action = #selector(changeGoal)
        weeklyGoalButton.target = self; weeklyGoalButton.action = #selector(changeWeeklyGoal)
        selectGoalMenuItem()

    }

    private func buildSettings() {
        settingsPopover.behavior = .transient
        let controller = NSViewController()
        let surface = AppSurfaceView()
        let title = NSTextField(labelWithString: "设置")
        title.font = .systemFont(ofSize: 14, weight: .semibold)
        var controls: [NSView] = [title, goalButton, weeklyGoalButton]
        if onReminderSettings != nil {
            let reminder = AppButton(title: "打卡提醒…", target: self, action: #selector(openReminderSettings))
            reminder.identifier = NSUserInterfaceItemIdentifier("history-reminder-settings")
            controls.append(reminder)
        }
        if onBackup != nil || onRestore != nil {
            let divider = NSBox(); divider.boxType = .separator
            controls.append(divider)
            if onBackup != nil { controls.append(AppButton(title: "备份数据…", target: self, action: #selector(backup))) }
            if onRestore != nil { controls.append(AppButton(title: "恢复备份…", target: self, action: #selector(restore))) }
        }
        let stack = NSStackView(views: controls)
        stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        surface.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.widthAnchor.constraint(equalToConstant: 280),
            stack.leadingAnchor.constraint(equalTo: surface.leadingAnchor, constant: 18),
            stack.trailingAnchor.constraint(equalTo: surface.trailingAnchor, constant: -18),
            stack.topAnchor.constraint(equalTo: surface.topAnchor, constant: 18),
            stack.bottomAnchor.constraint(equalTo: surface.bottomAnchor, constant: -18),
        ])
        [goalButton, weeklyGoalButton].forEach { $0.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
        controller.view = surface
        controller.preferredContentSize = surface.fittingSize
        settingsPopover.contentViewController = controller
    }

    private func buildLayout() {
        let sidebar = AppSurfaceView()
        sidebar.backgroundColor = AppPalette.sidebar
        sidebar.translatesAutoresizingMaskIntoConstraints = false
        pageHost.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(sidebar); view.addSubview(pageHost)
        NSLayoutConstraint.activate([
            sidebar.leadingAnchor.constraint(equalTo: view.leadingAnchor), sidebar.topAnchor.constraint(equalTo: view.topAnchor),
            sidebar.bottomAnchor.constraint(equalTo: view.bottomAnchor), sidebar.widthAnchor.constraint(equalToConstant: 166),
            pageHost.leadingAnchor.constraint(equalTo: sidebar.trailingAnchor), pageHost.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            pageHost.topAnchor.constraint(equalTo: view.topAnchor), pageHost.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        let font = NSFont.systemFont(ofSize: 16, weight: .semibold)
        let roundedFont = font.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: font.pointSize) }
        let wordmark = NSMutableAttributedString(string: "ChronoDesk", attributes: [
            .font: roundedFont ?? font, .foregroundColor: AppPalette.text, .kern: -0.4,
        ])
        wordmark.addAttribute(.foregroundColor, value: AppPalette.accent, range: (wordmark.string as NSString).range(of: "Desk"))
        let brand = horizontal([NSTextField(labelWithAttributedString: wordmark)])
        brand.edgeInsets = NSEdgeInsets(top: 0, left: 10, bottom: 0, right: 0)
        let records = navigationButton("工时记录", symbol: "calendar", action: #selector(openRecordsPage), page: .history)
        let trends = navigationButton("月度趋势", symbol: "chart.xyaxis.line", action: #selector(openTrendsPage), page: .trends)
        styleNavigation(settingsButton, symbol: "gearshape"); sidebarButtons[.settings] = settingsButton
        settingsButton.toolTip = "设置（⌘,）"
        sidebarToday.font = .monospacedDigitSystemFont(ofSize: 25, weight: .semibold)
        sidebarStart.font = .systemFont(ofSize: 12); sidebarStart.textColor = AppPalette.muted
        sidebarHealth.font = .systemFont(ofSize: 11, weight: .medium); sidebarHealth.textColor = AppPalette.muted
        sidebarHealth.lineBreakMode = .byTruncatingTail
        let todayCaption = NSTextField(labelWithString: "今日已记录")
        todayCaption.font = .systemFont(ofSize: 12); todayCaption.textColor = AppPalette.muted
        sidebarToday.setAccessibilityLabel("今日已记录工时")
        todayCaption.setAccessibilityElement(false)
        let today = NSStackView(views: [todayCaption, sidebarToday, sidebarStart, sidebarHealth])
        today.orientation = .vertical; today.alignment = .leading; today.spacing = 4
        today.setCustomSpacing(10, after: sidebarStart)
        let todayCard = AppCardView(today)
        let sidebarStack = NSStackView(views: [brand, records, trends, settingsButton, NSView(), todayCard])
        sidebarStack.orientation = .vertical; sidebarStack.alignment = .leading; sidebarStack.spacing = 5; sidebarStack.distribution = .fill
        sidebarStack.setCustomSpacing(20, after: brand)
        sidebarStack.translatesAutoresizingMaskIntoConstraints = false; sidebar.addSubview(sidebarStack)
        NSLayoutConstraint.activate([
            sidebarStack.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor, constant: 13), sidebarStack.trailingAnchor.constraint(equalTo: sidebar.trailingAnchor, constant: -13),
            sidebarStack.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8), sidebarStack.bottomAnchor.constraint(equalTo: sidebar.bottomAnchor, constant: -18),
        ])
        for item in [records, trends, settingsButton, todayCard] { item.widthAnchor.constraint(equalTo: sidebarStack.widthAnchor).isActive = true }

        let header = horizontal([AppTypography.pageTitle("工时记录"), NSView(), exportButton])
        let modes = horizontal([modeControl, NSView()])
        let navigation = horizontal([periodRange, customRangeButton, monthlyBasisControl, NSView(), previousButton, currentButton, nextButton, datePicker])
        let values = horizontal([
            metric(title: "日均工时", value: averageValue, note: comparisonLabel, fill: AppPalette.selection),
            metric(title: "累计工时", value: totalValue),
            metric(title: "有效记录天数", value: daysValue),
        ])
        values.distribution = .fillEqually; values.alignment = .centerY; values.spacing = 10
        let metrics = horizontal([values, includeToday])
        metrics.distribution = .fill; metrics.spacing = 12
        values.heightAnchor.constraint(equalTo: metrics.heightAnchor).isActive = true
        values.arrangedSubviews.forEach { $0.heightAnchor.constraint(equalTo: values.heightAnchor).isActive = true }
        values.setHuggingPriority(.defaultLow, for: .horizontal)
        includeToday.setContentHuggingPriority(.required, for: .horizontal)
        goalsContainer.orientation = .vertical; goalsContainer.alignment = .leading; goalsContainer.spacing = 2
        goalsContainer.distribution = .fill
        goalsContainer.setHuggingPriority(.required, for: .vertical)
        [dailyGoalRow, weeklyGoalRow].forEach { goalsContainer.addArrangedSubview($0) }
        let graphHeader = horizontal([presentation, NSView(), statisticsHelp])
        timeLineScroll.documentView = timeLine; timeLineScroll.hasVerticalScroller = true; timeLineScroll.borderType = .noBorder
        timeLineScroll.drawsBackground = false
        timeLineScroll.identifier = NSUserInterfaceItemIdentifier("history-timeline-scroll")
        timeLineScroll.autohidesScrollers = true
        timeLine.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            timeLine.leadingAnchor.constraint(equalTo: timeLineScroll.contentView.leadingAnchor),
            timeLine.topAnchor.constraint(equalTo: timeLineScroll.contentView.topAnchor),
            timeLine.widthAnchor.constraint(equalTo: timeLineScroll.contentView.widthAnchor),
            timeLine.heightAnchor.constraint(greaterThanOrEqualTo: timeLineScroll.contentView.heightAnchor),
        ])
        for child in [chart, monthCalendar, timeLineScroll] {
            child.translatesAutoresizingMaskIntoConstraints = false; plotContainer.addSubview(child)
            NSLayoutConstraint.activate([
                child.leadingAnchor.constraint(equalTo: plotContainer.leadingAnchor), child.trailingAnchor.constraint(equalTo: plotContainer.trailingAnchor),
                child.topAnchor.constraint(equalTo: plotContainer.topAnchor), child.bottomAnchor.constraint(equalTo: plotContainer.bottomAnchor),
            ])
        }
        detailTitle.font = .systemFont(ofSize: 13, weight: .semibold)
        for field in [detailTitle, detailText, targetText, detailForecast] {
            field.lineBreakMode = .byWordWrapping; field.cell?.wraps = true; field.preferredMaxLayoutWidth = 190
        }
        detailText.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        detailDuration.font = .monospacedDigitSystemFont(ofSize: 28, weight: .semibold)
        detailForecast.font = .systemFont(ofSize: 12); detailForecast.textColor = AppPalette.accent
        let closeDetail = AppButton(title: "收起", target: self, action: #selector(collapseDetail))
        closeDetail.bezelStyle = .inline; closeDetail.isBordered = false; closeDetail.font = .systemFont(ofSize: 11)
        let detailHeading = horizontal([detailTitle, NSView(), closeDetail])
        let controls = horizontal([editButton, deleteButton])
        deleteButton.contentTintColor = .systemRed
        restoreButton.bezelStyle = .inline; restoreButton.isBordered = false; restoreButton.font = .systemFont(ofSize: 11)
        detailContainer.orientation = .vertical; detailContainer.alignment = .leading; detailContainer.spacing = 8; detailContainer.distribution = .fill
        [detailHeading, detailDuration, detailText, targetText, detailForecast, confirmWorkButton, endWorkButton, controls, restoreButton, NSView()].forEach { detailContainer.addArrangedSubview($0) }
        detailSurface.widthAnchor.constraint(equalToConstant: 216).isActive = true
        for item in [detailHeading, detailText, targetText, detailForecast, controls] { item.widthAnchor.constraint(equalTo: detailContainer.widthAnchor).isActive = true }
        detailContainer.isHidden = true; detailSurface.isHidden = true
        let plotSurface = AppCardView(plotContainer, insets: NSEdgeInsets(top: 2, left: 2, bottom: 2, right: 2))
        let dataArea = horizontal([plotSurface, detailSurface]); dataArea.alignment = .top; dataArea.spacing = 12; dataArea.distribution = .fill
        plotSurface.setContentHuggingPriority(.defaultLow, for: .horizontal)
        plotSurface.heightAnchor.constraint(equalTo: dataArea.heightAnchor).isActive = true
        detailSurface.heightAnchor.constraint(equalTo: dataArea.heightAnchor).isActive = true
        let footer = horizontal([NSView(), statusLabel, retryButton, undoButton, revealButton])
        let stack = NSStackView(views: [header, modes, navigation, warningButton, metrics, goalSurface, graphHeader, dataArea, footer])
        stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 7; stack.distribution = .fill
        stack.setCustomSpacing(12, after: header)
        stack.translatesAutoresizingMaskIntoConstraints = false; historyPage.addSubview(stack)
        dataArea.setContentHuggingPriority(.defaultLow, for: .vertical)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: historyPage.leadingAnchor, constant: 22), stack.trailingAnchor.constraint(equalTo: historyPage.trailingAnchor, constant: -22),
            stack.topAnchor.constraint(equalTo: historyPage.topAnchor, constant: 16), stack.bottomAnchor.constraint(equalTo: historyPage.bottomAnchor, constant: -12),
            header.heightAnchor.constraint(equalToConstant: 32), modes.heightAnchor.constraint(equalToConstant: 30),
            navigation.heightAnchor.constraint(equalToConstant: 30), metrics.heightAnchor.constraint(equalToConstant: 84),
            graphHeader.heightAnchor.constraint(equalToConstant: 28), plotContainer.heightAnchor.constraint(greaterThanOrEqualToConstant: 240),
            footer.heightAnchor.constraint(lessThanOrEqualToConstant: 30),
        ])
        for row in stack.arrangedSubviews { row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
        updatePresentation()
        showWorkspacePage(.history)
    }
    private func goalRow(_ title: String, value: NSTextField) -> NSStackView {
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 12); label.textColor = AppPalette.muted
        label.widthAnchor.constraint(equalToConstant: 84).isActive = true
        label.setAccessibilityElement(false); value.setAccessibilityLabel(title)
        let row = horizontal([label, value])
        row.heightAnchor.constraint(equalToConstant: 20).isActive = true
        return row
    }
    private func metric(title: String, value: NSTextField, note: NSTextField? = nil, fill: NSColor? = nil) -> NSView {
        let label = NSTextField(labelWithString: title); label.font = .systemFont(ofSize: 12, weight: .medium); label.textColor = AppPalette.muted
        label.setAccessibilityElement(false)
        value.setAccessibilityLabel(title)
        value.font = .monospacedDigitSystemFont(ofSize: value === averageValue ? 32 : 27, weight: .semibold)
        let group = NSStackView(views: [label, value]); group.orientation = .vertical; group.alignment = .leading; group.spacing = 1
        if let note { group.addArrangedSubview(note) }
        group.addArrangedSubview(NSView())
        return AppCardView(group, fill: fill, insets: NSEdgeInsets(top: 7, left: 12, bottom: 7, right: 12))
    }
    private func navigationButton(_ title: String, symbol: String, action: Selector, page: Page) -> AppButton {
        let button = AppButton(title: title, target: self, action: action); styleNavigation(button, symbol: symbol); sidebarButtons[page] = button; return button
    }
    private func styleNavigation(_ button: AppButton, symbol: String) {
        button.setButtonType(.radio)
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: button.title)
        button.imagePosition = .imageLeading; button.alignment = .left; button.imageHugsTitle = true
        button.appearanceRole = .navigation
        button.isBordered = false; button.bezelStyle = .regularSquare; button.font = .systemFont(ofSize: 13, weight: .medium)
        button.heightAnchor.constraint(equalToConstant: 34).isActive = true
    }
    func showWorkspacePage(_ page: Page, now: Date = Date()) {
        _ = view
        currentPage = page
        let content: NSView
        switch page {
        case .history: content = historyPage
        case .settings:
            if settingsController == nil {
                let controller = SettingsViewController(repository: settingsRepository,
                    onChanged: { [weak self] in self?.onDataChanged(); self?.refreshSidebar(now: Date()) },
                    onBackup: { [weak self] in self?.onBackup?() }, onRestore: { [weak self] in self?.onRestore?() },
                    onReminderPreview: { [weak self] in self?.onReminderPreview?() },
                    onOpenTrends: { [weak self] in self?.showWorkspacePage(.trends) },
                    onReleaseNotes: { [weak self] in self?.showWorkspacePage(.releases) },
                    onGoalReminderPreview: { [weak self] in self?.onGoalReminderPreview?() })
                addChild(controller); settingsController = controller
            }
            settingsController?.reload(); content = settingsController!.view
        case .trends:
            if trendsController == nil {
                let controller = MonthlyTrendsViewController(dashboard: dashboard, repository: settingsRepository, embedded: true,
                    onDataChanged: { [weak self] in self?.onDataChanged() }, onMonth: { [weak self] date in self?.select(mode: .month, date: date) })
                addChild(controller); trendsController = controller
            }
            let trendsView = trendsController!.view
            if trendsView.superview !== trendsPage {
                trendsView.translatesAutoresizingMaskIntoConstraints = false; trendsPage.addSubview(trendsView)
                NSLayoutConstraint.activate([
                    trendsView.leadingAnchor.constraint(equalTo: trendsPage.leadingAnchor, constant: 22),
                    trendsView.trailingAnchor.constraint(equalTo: trendsPage.trailingAnchor, constant: -22),
                    trendsView.topAnchor.constraint(equalTo: trendsPage.topAnchor, constant: 20),
                    trendsView.bottomAnchor.constraint(equalTo: trendsPage.bottomAnchor, constant: -18),
                ])
            }
            trendsController?.refresh(); content = trendsPage
        case .releases:
            if releasesController == nil {
                let controller = ReleaseNotesViewController(); controller.onBack = { [weak self] in self?.showWorkspacePage(.settings) }
                addChild(controller); releasesController = controller
            }
            content = releasesController!.view
        }
        if content.superview !== pageHost {
            NSLayoutConstraint.deactivate(pageConstraints)
            pageHost.subviews.forEach { $0.removeFromSuperview() }
            content.translatesAutoresizingMaskIntoConstraints = false; pageHost.addSubview(content)
            pageConstraints = [content.leadingAnchor.constraint(equalTo: pageHost.leadingAnchor), content.trailingAnchor.constraint(equalTo: pageHost.trailingAnchor),
                               content.topAnchor.constraint(equalTo: pageHost.topAnchor), content.bottomAnchor.constraint(equalTo: pageHost.bottomAnchor)]
            NSLayoutConstraint.activate(pageConstraints)
        }
        updateSidebarAppearance()
        if page == .history { refresh(now: now) }
    }
    private func updateSidebarAppearance() {
        for (key, button) in sidebarButtons {
            let selected = key == currentPage || (key == .settings && currentPage == .releases)
            button.state = selected ? .on : .off
            button.contentTintColor = selected ? AppPalette.text : AppPalette.muted
            button.needsDisplay = true
        }
    }
    func refreshWorkspace(now: Date) {
        refreshSidebar(now: now)
        switch currentPage {
        case .history: refresh(now: now)
        case .settings: settingsController?.reload()
        case .trends: trendsController?.refresh()
        case .releases: break
        }
    }
    private func refreshSidebar(now: Date) {
        do {
            let today = try dashboard.today(now: now)
            sidebarToday.stringValue = today.workDuration > 0 ? DurationText.string(today.workDuration) : "—"
            AppTypography.duration(sidebarToday.stringValue, in: sidebarToday, size: 25, unitSize: 12)
            sidebarStart.stringValue = today.firstUnlock.map { timeText($0) + " 开始" } ?? "暂无记录"
            sidebarHealth.stringValue = warning == nil ? "● 自动记录正常" : "⚠ 记录待核对"
        } catch {
            sidebarToday.stringValue = "—"; sidebarStart.stringValue = "读取失败"
            sidebarHealth.stringValue = "⚠ 记录不可用"
        }
    }
    @objc private func openRecordsPage() { showWorkspacePage(.history) }
    @objc private func openTrendsPage() { showWorkspacePage(.trends) }
    private func horizontal(_ views: [NSView]) -> NSStackView {
        let stack = NSStackView(views: views); stack.orientation = .horizontal; stack.alignment = .centerY; stack.spacing = 8
        return stack
    }
    private func bind(_ button: NSButton, _ action: Selector) { button.target = self; button.action = action }
    private func configure(_ button: NSButton, symbol: String, help: String, action: Selector) {
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil); button.title = ""; button.bezelStyle = .rounded
        button.toolTip = help; button.setAccessibilityLabel(help); bind(button, action)
    }
    private func addAction(_ title: String, selector: Selector) { let item = NSMenuItem(title: title, action: selector, keyEquivalent: ""); item.target = self; actions.menu?.addItem(item) }
    private func selectDay(_ date: String, reveal: Bool = false) {
        guard stats.contains(where: { $0.date == date }) else { return }
        if reveal {
            detailsExpanded = true
            var position = positions[selection.mode]
            if position.anchor == nil && date != dashboard.calendar.dateString(lastRefreshNow) {
                position.anchor = selection.anchor
            }
            position.selectedDate = position.anchor == nil ? nil : date
            positions[selection.mode] = position
        }
        selectedDate = date
        updateDetail()
    }
    private var selectedDay: DayStats? { stats.first { $0.date == selectedDate } }
    private func updateDetail() {
        detailContainer.isHidden = !detailsExpanded || selectedDay == nil
        detailSurface.isHidden = detailContainer.isHidden
        guard let day = selectedDay else {
            detailTitle.stringValue = "选择一天查看详情"; detailText.stringValue = ""; targetText.stringValue = ""
            editButton.isEnabled = false; actions.isEnabled = false; chart.selectedDate = nil; monthCalendar.selectedDate = nil; timeLine.selectedDate = nil; return
        }
        selectedDate = day.date; chart.selectedDate = day.date; monthCalendar.selectedDate = day.date; timeLine.selectedDate = day.date
        detailDuration.stringValue = day.workDuration > 0 ? DurationText.string(day.workDuration) : "—"
        AppTypography.duration(detailDuration.stringValue, in: detailDuration, size: 30, unitSize: 12)
        detailTitle.stringValue = dateTitle(day.date) + (status(day).isEmpty ? "" : " · \(status(day))")
        detailText.stringValue = day.deleted ? "已排除统计" : day.firstUnlock == nil
            ? (day.date > dashboard.calendar.dateString(Date()) ? "" : "暂无记录")
            : "上班    \(timeText(day.firstUnlock))\n\(day.ongoing ? "截至" : "下班")    \(timeText(day.lastLock))"
        detailText.isHidden = detailText.stringValue.isEmpty
        let target = (state.settings.dailyGoalHours * 3600).rounded()
        if target > 0 && day.workDuration > 0 {
            let deltaMinutes = Int(day.workDuration / 60) - Int(target / 60)
            if deltaMinutes == 0 {
                targetText.stringValue = "已达到每日目标"
            } else {
                let difference = TimeInterval(abs(deltaMinutes) * 60)
                targetText.stringValue = deltaMinutes > 0
                    ? "超出目标时长 \(DurationText.string(difference))"
                    : "距每日目标还差 \(DurationText.string(difference))"
            }
        } else { targetText.stringValue = day.deleted ? "可恢复自动记录" : day.workConfirmation == .required ? "" : day.firstUnlock == nil && day.date <= dashboard.calendar.dateString(Date()) ? "可补充时间" : "" }
        targetText.isHidden = targetText.stringValue.isEmpty
        let past = day.date <= dashboard.calendar.dateString(Date())
        let editable = past && !day.deleted && day.workConfirmation != .required
        editButton.isEnabled = editable; actions.isEnabled = past
        deleteButton.isEnabled = editable; restoreButton.isEnabled = past && (day.edited || day.deleted)
        confirmWorkButton.isHidden = day.workConfirmation == .notRequired || day.deleted
        confirmWorkButton.title = day.workConfirmation == .confirmed ? "取消工作确认" : "确定工作"
        confirmWorkButton.toolTip = day.workConfirmation == .confirmed ? "取消后不展示时间、不计入统计，保留原始记录。" : "支持提前确定；当天按自动记录累计，工作结束后可固定结束时间。"
        endWorkButton.isHidden = day.workConfirmation != .confirmed || day.deleted || day.date != dashboard.calendar.dateString(lastRefreshNow)
            || day.workDuration <= 0 || day.overrideEnd != nil
        if day.date == dashboard.calendar.dateString(lastRefreshNow), state.settings.dailyGoalHours > 0, day.workConfirmation != .required {
            detailForecast.stringValue = GoalForecastPresentation.text(GoalForecast(today: day, requiredTodayDuration: (state.settings.dailyGoalHours * 3600).rounded(), enabled: true, now: lastRefreshNow, recordingHealthy: warning == nil, calendar: dashboard.calendar), calendar: dashboard.calendar)
        } else { detailForecast.stringValue = "" }
        detailForecast.isHidden = detailForecast.stringValue.isEmpty
        actions.item(at: 1)?.isEnabled = editable
        actions.item(at: 2)?.isEnabled = past && (day.edited || day.deleted)
    }
    private func status(_ day: DayStats) -> String {
        if day.deleted { return "已删除" }
        if day.date > dashboard.calendar.dateString(Date()) { return day.workConfirmation == .confirmed ? "已确定工作 · 未来日期" : "未来日期" }
        if day.workConfirmation == .required { return "" }
        if day.edited { return day.ongoing ? "已调整 · 进行中" : "已调整" }
        if day.ongoing { return "进行中" }
        return day.workConfirmation == .confirmed ? "已确定工作" : ""
    }
    private func dateTitle(_ text: String) -> String {
        guard let date = try? dashboard.calendar.date(from: text) else { return text }
        let formatter = DateFormatter(); formatter.locale = Locale(identifier: "zh_CN"); formatter.timeZone = dashboard.calendar.calendar.timeZone; formatter.dateFormat = "MM-dd EEEE"
        return formatter.string(from: date) + (text == dashboard.calendar.dateString(Date()) ? " · 今天" : "")
    }
    private func timeText(_ date: Date?) -> String {
        guard let date else { return "—" }
        let formatter = DateFormatter(); formatter.timeZone = dashboard.calendar.calendar.timeZone; formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }
    private func updatePresentation() {
        monthCalendar.isHidden = presentation.selectedSegment != 0
        chart.isHidden = presentation.selectedSegment != 1
        timeLineScroll.isHidden = presentation.selectedSegment != 2
    }
    private func focusPresentation() {
        guard currentPage == .history else { return }
        switch presentation.selectedSegment {
        case 1: view.window?.makeFirstResponder(chart)
        case 2: view.window?.makeFirstResponder(timeLine)
        default: view.window?.makeFirstResponder(view)
        }
    }
    private func moveDay(_ offset: Int) {
        guard !stats.isEmpty else { return }
        let current = stats.firstIndex(where: { $0.date == selectedDate }) ?? 0
        selectDay(stats[min(max(0, current + offset), stats.count - 1)].date, reveal: true)
    }
    private func updateWarning() {
        let date = dashboard.calendar.dateString(warningDate ?? Date())
        warningButton.title = warning.map { "⚠ \($0) · 点击核对 \(date)" } ?? ""
        warningButton.toolTip = warningButton.title
        warningButton.isHidden = warning == nil
    }
    @objc private func changeHistoryMode() {
        let modes = HistorySelection.Mode.allCases
        guard modes.indices.contains(modeControl.selectedSegment) else { return }
        showPeriod(modes[modeControl.selectedSegment])
    }
    private func showPeriod(_ mode: HistorySelection.Mode, at position: HistoryPosition? = nil, now: Date = Date()) {
        if let position { positions[mode] = position }
        selection.mode = mode
        positions.lastMode = mode
        detailsExpanded = false
        showWorkspacePage(.history, now: now)
    }
    @objc private func showCustomRange() {
        if customRangePopover.isShown { customRangePopover.performClose(nil); return }
        let calendar = dashboard.calendar
        customRangePopover.contentViewController = DateRangeEditorController(
            range: selection.range, calendar: calendar,
            onApply: { [weak self] range in
                guard let self, let start = try? calendar.date(from: range.from),
                      let end = try? calendar.date(from: range.through) else { return }
                self.customRangePopover.performClose(nil)
                self.showPeriod(.customRange, at: HistoryPosition(anchor: end, selectedDate: range.through, rangeStart: start))
            }, onCancel: { [weak self] in self?.customRangePopover.performClose(nil) })
        customRangePopover.show(relativeTo: customRangeButton.bounds, of: customRangeButton, preferredEdge: .maxY)
    }
    @objc private func changeMonthlyBasis() {
        detailsExpanded = false
        let basis: MonthlyBasis = monthlyBasisControl.selectedSegment == 0 ? .calendarMonth : .attendance
        do {
            try state.saveMonthlyBasis(basis, repository: settingsRepository)
            selection.monthlyBasis = basis
            refresh()
            onDataChanged()
        } catch {
            monthlyBasisControl.selectedSegment = selection.monthlyBasis == .calendarMonth ? 0 : 1
            statusLabel.stringValue = "统计口径保存失败：\(error.localizedDescription)"
        }
    }
    @objc private func changeDate() {
        let date = datePicker.dateValue
        showPeriod(selection.mode, at: HistoryPosition(anchor: date, selectedDate: dashboard.calendar.dateString(date)))
    }
    @objc private func previousPeriod() { movePeriod(-1) }
    @objc private func nextPeriod() { movePeriod(1) }
    private func movePeriod(_ by: Int) {
        guard by < 0 || nextButton.isEnabled else { return }
        var next = selection
        next.move(by: by)
        let now = Date()
        if (next.mode == .sevenDays || next.mode == .thirtyDays) && next.anchor >= dashboard.calendar.calendar.startOfDay(for: now) {
            showPeriod(next.mode, at: HistoryPosition(), now: now)
            return
        }
        if next.mode == .customRange && next.anchor > now { next.reset(to: now) }
        showPeriod(next.mode, at: HistoryPosition(anchor: next.anchor, rangeStart: next.mode == .customRange ? next.rangeStart : nil), now: now)
    }
    @objc private func goToCurrentPeriod() { showPeriod(selection.mode, at: HistoryPosition()) }
    @objc private func retry() { statusLabel.stringValue = ""; refresh() }
    @objc private func changePresentation() {
        // Keep the saved identifiers compatible with earlier versions.
        UserDefaults.standard.set(presentation.selectedSegment == 0 ? 0 : presentation.selectedSegment + 1, forKey: "history.presentation.v2")
        updatePresentation(); focusPresentation()
    }
    @objc private func collapseDetail() { detailsExpanded = false; updateDetail(); focusPresentation() }
    @objc private func showSettings() { showWorkspacePage(.settings) }
    @objc private func toggleIncludeToday() {
        do {
            try state.saveIncludeToday(includeToday.state == .on, repository: settingsRepository)
            refresh(); onDataChanged()
        }
        catch { includeToday.state = state.settings.includeTodayInAverage ? .on : .off; statusLabel.stringValue = "设置保存失败：\(error.localizedDescription)" }
    }
    private func selectGoalMenuItem() {
        GoalPresentation.configure(goalButton, title: "每日目标", hours: state.settings.dailyGoalHours)
        GoalPresentation.configure(weeklyGoalButton, title: "7 天日均目标", hours: state.settings.weeklyGoalHours)
    }
    private func clearGoals() {
        goalSurface.isHidden = true
        dailyGoalStatus.stringValue = ""; weeklyGoalStatus.stringValue = ""
        goalHelp.infoText = ""
    }
    private func updateGoals(now: Date) {
        let today = dashboard.calendar.dateString(now)
        let settings = state.settings
        let dailyEnabled = settings.dailyGoalHours > 0, weeklyEnabled = settings.weeklyGoalHours > 0
        guard dailyEnabled || weeklyEnabled, let snapshot = state.snapshot,
              snapshot.range.from <= today, snapshot.range.through >= today,
              let current = snapshot.stats.first(where: { $0.date == today }) else {
            clearGoals()
            return
        }
        goalSurface.isHidden = false
        dailyGoalRow.isHidden = !dailyEnabled; weeklyGoalRow.isHidden = !weeklyEnabled
        let target = (settings.dailyGoalHours * 3600).rounded()
        let daily = GoalForecast(today: current, requiredTodayDuration: target, enabled: dailyEnabled, now: now,
                                 recordingHealthy: warning == nil, calendar: dashboard.calendar)
        display(daily, in: dailyGoalStatus)
        var basis = dailyEnabled ? ["每日目标 \(DurationText.string(target))。"] : []
        if weeklyEnabled {
            do {
                let range = WeeklyGoalProgress.range(containing: now, calendar: dashboard.calendar)
                let stats = snapshot.range.from <= range.from && snapshot.range.through >= range.through
                    ? snapshot.stats : try dashboard.range(from: range.from, through: range.through, now: now)
                let progress = WeeklyGoalProgress(stats: stats, today: today, targetHours: settings.weeklyGoalHours, calendar: dashboard.calendar)
                let weekly = GoalForecast(today: current, requiredTodayDuration: progress.requiredTodayDuration, enabled: true,
                                          now: now, recordingHealthy: warning == nil, calendar: dashboard.calendar)
                display(weekly, in: weeklyGoalStatus, warning: GoalPresentation.warning(progress, now: now, calendar: dashboard.calendar))
                basis.append(progress.todayDeleted ? "恢复今天的记录后可计算 7 天日均目标。" : GoalPresentation.basis(progress, now: now, calendar: dashboard.calendar))
            } catch {
                weeklyGoalStatus.stringValue = "数据读取失败"; weeklyGoalStatus.textColor = AppPalette.text
                weeklyGoalStatus.toolTip = error.localizedDescription
            }
        } else { weeklyGoalStatus.stringValue = ""; weeklyGoalStatus.toolTip = nil }
        goalHelp.isHidden = basis.isEmpty
        if !basis.isEmpty { basis.append("预计时刻按当前记录持续累计估算。") }
        goalHelp.infoText = basis.joined(separator: "\n\n")
    }
    private func display(_ forecast: GoalForecast, in field: NSTextField, warning: String = "") {
        field.toolTip = nil
        guard forecast.state != .disabled else { field.stringValue = ""; return }
        let beyondDay = forecast.state == .beyondDay
        var parts = [beyondDay ? "预计跨日" : GoalForecastPresentation.text(forecast, calendar: dashboard.calendar)]
        if forecast.remainingDuration > 0 {
            parts.append("还需 \(DurationText.string(ceil(forecast.remainingDuration / 60) * 60))")
        }
        if !beyondDay && !warning.isEmpty { parts.append(warning) }
        field.stringValue = parts.joined(separator: " · ")
        field.textColor = beyondDay || !warning.isEmpty ? .systemOrange : forecast.state == .met ? AppPalette.green : AppPalette.text
    }
    @objc private func changeGoal() { applyGoalSelection(weekly: false) }
    @objc private func changeWeeklyGoal() { applyGoalSelection(weekly: true) }
    private func applyGoalSelection(weekly: Bool) {
        let button = weekly ? weeklyGoalButton : goalButton
        if let hours = button.selectedItem?.representedObject as? Double {
            do { try saveGoal(hours, weekly: weekly) }
            catch { selectGoalMenuItem(); statusLabel.stringValue = "目标保存失败：\(error.localizedDescription)" }
        } else {
            settingsPopover.performClose(nil)
            selectGoalMenuItem()
            presentAsSheet(GoalEditorController(title: weekly ? "7 天日均工时目标" : "每日工时目标",
                                                hours: weekly ? state.settings.weeklyGoalHours : state.settings.dailyGoalHours) { [weak self] hours in
                try self?.saveGoal(hours, weekly: weekly)
            })
        }
    }
    private func saveGoal(_ hours: Double, weekly: Bool) throws {
        if weekly { try state.saveWeeklyGoalHours(hours, repository: settingsRepository) }
        else { try state.saveDailyGoalHours(hours, repository: settingsRepository) }
        refresh(); onDataChanged()
    }
    @objc private func editSelectedDay() {
        guard let day = selectedDay, day.date <= dashboard.calendar.dateString(Date()), !day.deleted, day.workConfirmation != .required else { return }
        do {
            let automatic = try dashboard.automaticStats(for: day.date)
            presentAsSheet(DayEditorController(day: day, automatic: automatic, dashboard: dashboard) { [weak self] in self?.refresh(); self?.onDataChanged() })
        } catch { statusLabel.stringValue = "无法读取自动记录：\(error.localizedDescription)" }
    }
    @objc private func confirmSelectedWork() {
        guard let day = selectedDay, day.workConfirmation != .notRequired, !day.deleted else { return }
        do {
            if day.workConfirmation == .confirmed {
                try dashboard.cancelWorkConfirmation(day.date)
            } else if day.date >= dashboard.calendar.dateString(Date()) {
                try dashboard.confirmWork(day.date)
            } else {
                let draft = try dashboard.workConfirmationDraft(for: day.date)
                let automatic = try dashboard.automaticStats(for: day.date)
                presentAsSheet(DayEditorController(day: draft, automatic: automatic, dashboard: dashboard, confirmingWork: true) { [weak self] in
                    self?.refresh(); self?.onDataChanged()
                })
                return
            }
            refresh(); onDataChanged()
        } catch { statusLabel.stringValue = "工作确认失败：\(error.localizedDescription)" }
    }
    @objc private func endSelectedWork() {
        guard let day = selectedDay else { return }
        do { try dashboard.endWork(day.date); refresh(); onDataChanged() }
        catch { statusLabel.stringValue = "结束工作失败：\(error.localizedDescription)" }
    }
    @objc private func deleteSelectedDay() {
        guard let day = selectedDay, day.date <= dashboard.calendar.dateString(Date()), !day.deleted else { return }
        do {
            let original = try dashboard.recordState(for: day.date)
            try dashboard.deleteRecord(day.date)
            deletedRecord = (day.date, original); undoButton.isHidden = false
            exportedURL = nil; revealButton.isHidden = true
            statusLabel.stringValue = "已删除 \(day.date) 的记录，可撤销。"
            refresh(); onDataChanged()
        } catch { statusLabel.stringValue = "删除失败：\(error.localizedDescription)" }
    }
    @objc private func undoDelete() {
        guard let (date, original) = deletedRecord else { return }
        do { try dashboard.restoreRecordState(date, state: original); deletedRecord = nil; undoButton.isHidden = true; refresh(); statusLabel.stringValue = "已恢复 \(date) 删除前的记录。"; onDataChanged() }
        catch { statusLabel.stringValue = "撤销失败：\(error.localizedDescription)" }
    }
    @objc private func resetSelectedDay() {
        guard let day = selectedDay, let window = view.window else { return }
        let alert = NSAlert()
        alert.messageText = "恢复 \(day.date) 的自动统计？"
        alert.informativeText = "这会清除当天的手动调整和删除标记，重新使用系统采集的时间。"
        alert.addButton(withTitle: "恢复自动统计")
        alert.addButton(withTitle: "取消")
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn, let self else { return }
            do {
                try self.dashboard.restoreAutomaticStats(day.date)
                if self.deletedRecord?.0 == day.date { self.deletedRecord = nil; self.undoButton.isHidden = true }
                self.refresh(); self.onDataChanged()
            } catch { self.statusLabel.stringValue = "恢复失败：\(error.localizedDescription)" }
        }
    }
    @objc private func inspectWarning() {
        let date = warningDate ?? Date()
        select(mode: .week, date: date)
        selectDay(dashboard.calendar.dateString(date), reveal: true)
    }
    @objc private func backup() { settingsPopover.performClose(nil); onBackup?() }
    @objc private func restore() { settingsPopover.performClose(nil); onRestore?() }
    @objc private func openReminderSettings() { settingsPopover.performClose(nil); onReminderSettings?() }
    @objc private func revealExport() { if let url = exportedURL { NSWorkspace.shared.activateFileViewerSelecting([url]) } }
    @objc private func exportCSV() {
        guard let snapshot = state.snapshot, let window = view.window else { return }
        let today = dashboard.calendar.dateString(Date())
        let includeToday = state.settings.includeTodayInAverage
        let panel = NSSavePanel(); panel.nameFieldStringValue = "chronodesk-\(snapshot.range.from)_\(snapshot.range.through).csv"; panel.allowedContentTypes = [.commaSeparatedText]
        panel.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .OK, let url = panel.url else { return }
            do {
                try CSVExporter.string(from: snapshot.stats, today: today, includeToday: includeToday).write(to: url, atomically: true, encoding: .utf8)
                self.exportedURL = url; self.revealButton.isHidden = false; self.statusLabel.stringValue = "已导出 \(url.lastPathComponent)"
            } catch { self.statusLabel.stringValue = "导出失败：\(error.localizedDescription)" }
        }
    }
}
