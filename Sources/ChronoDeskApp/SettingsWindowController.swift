import AppKit
import ChronoDeskCore
import ServiceManagement

@MainActor
final class SettingsWindowController: NSWindowController {
    let settingsViewController: SettingsViewController

    init(repository: SettingsRepository, onChanged: @escaping () -> Void = {},
         onBackup: @escaping () -> Void = {}, onRestore: @escaping () -> Void = {},
         onReminderPreview: @escaping () -> Void = {}, onOpenTrends: @escaping () -> Void = {},
         onReleaseNotes: @escaping () -> Void = {}, onGoalReminderPreview: @escaping () -> Void = {},
         manageLoginItem: Bool = !RuntimePolicy.allowsMultipleInstances()) {
        settingsViewController = SettingsViewController(repository: repository, onChanged: onChanged,
            onBackup: onBackup, onRestore: onRestore, onReminderPreview: onReminderPreview,
            onOpenTrends: onOpenTrends, onReleaseNotes: onReleaseNotes,
            onGoalReminderPreview: onGoalReminderPreview, manageLoginItem: manageLoginItem)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 760),
                              styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.title = "ChronoDesk · 设置"
        window.minSize = NSSize(width: 560, height: 560)
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.contentViewController = settingsViewController
        window.center()
        super.init(window: window)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func showWindow(_ sender: Any?) { reload(); super.showWindow(sender) }
    func reload() { settingsViewController.reload() }
}

@MainActor
private final class SettingsDocumentView: NSView {
    override var isFlipped: Bool { true }
}

@MainActor
final class SettingsViewController: NSViewController {
    private let repository: SettingsRepository
    private let onChanged: () -> Void
    private let onBackup: () -> Void
    private let onRestore: () -> Void
    private let onReminderPreview: () -> Void
    private let onOpenTrends: () -> Void
    private let onReleaseNotes: () -> Void
    private let onGoalReminderPreview: () -> Void
    private let manageLoginItem: Bool
    private let dailyGoal = AppPopUpButton(frame: .zero, pullsDown: false)
    private let weeklyGoal = AppPopUpButton(frame: .zero, pullsDown: false)
    private let dailyReminder = AppCheckbox(title: "达标提醒", target: nil, action: nil)
    private let weeklyReminder = AppCheckbox(title: "达标提醒", target: nil, action: nil)
    private let checkInReminder = AppCheckbox(title: "每天首次解锁提醒打卡", target: nil, action: nil)
    private let checkInTime = NSDatePicker()
    private let launchAtLogin = AppCheckbox(title: "登录时启动", target: nil, action: nil)
    private let status = NSTextField(wrappingLabelWithString: "")

    init(repository: SettingsRepository, onChanged: @escaping () -> Void = {},
         onBackup: @escaping () -> Void = {}, onRestore: @escaping () -> Void = {},
         onReminderPreview: @escaping () -> Void = {}, onOpenTrends: @escaping () -> Void = {},
         onReleaseNotes: @escaping () -> Void = {}, onGoalReminderPreview: @escaping () -> Void = {},
         manageLoginItem: Bool = !RuntimePolicy.allowsMultipleInstances()) {
        self.repository = repository; self.onChanged = onChanged
        self.onBackup = onBackup; self.onRestore = onRestore
        self.onReminderPreview = onReminderPreview; self.onOpenTrends = onOpenTrends
        self.onReleaseNotes = onReleaseNotes; self.onGoalReminderPreview = onGoalReminderPreview
        self.manageLoginItem = manageLoginItem
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func loadView() {
        let surface = AppSurfaceView()
        surface.identifier = NSUserInterfaceItemIdentifier("settings-content")
        view = surface
        let scroll = NSScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true
        scroll.drawsBackground = false; scroll.borderType = .noBorder
        let document = SettingsDocumentView()
        document.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = document
        surface.addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: surface.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: surface.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: surface.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: surface.bottomAnchor),
            document.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            document.trailingAnchor.constraint(equalTo: scroll.contentView.trailingAnchor),
            document.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
        ])
        let title = NSTextField(labelWithString: "设置")
        title.font = .systemFont(ofSize: 24, weight: .semibold); title.textColor = AppPalette.text
        dailyGoal.identifier = NSUserInterfaceItemIdentifier("daily-goal")
        weeklyGoal.identifier = NSUserInterfaceItemIdentifier("weekly-goal")
        weeklyGoal.toolTip = "按今天及之前 6 天滚动计算。"
        for control in [dailyGoal, weeklyGoal] {
            control.target = self; control.action = #selector(changeGoal(_:))
            control.font = .systemFont(ofSize: 12)
            control.controlSize = .small
            control.widthAnchor.constraint(equalToConstant: 156).isActive = true
        }
        dailyReminder.identifier = NSUserInterfaceItemIdentifier("daily-goal-reminder")
        weeklyReminder.identifier = NSUserInterfaceItemIdentifier("weekly-goal-reminder")
        checkInReminder.identifier = NSUserInterfaceItemIdentifier("reminder-enabled")
        for control in [dailyReminder, weeklyReminder, checkInReminder] {
            control.target = self; control.action = #selector(changeReminderSettings)
            control.font = .systemFont(ofSize: 13)
            control.contentTintColor = AppPalette.accent
        }
        checkInTime.identifier = NSUserInterfaceItemIdentifier("reminder-start-time")
        checkInTime.datePickerStyle = .textFieldAndStepper; checkInTime.datePickerElements = .hourMinute
        checkInTime.locale = Locale(identifier: "en_GB")
        checkInTime.target = self; checkInTime.action = #selector(changeReminderSettings)
        checkInTime.toolTip = "每天在此时间后的首次解锁时提醒一次，包含周末。"
        checkInReminder.toolTip = checkInTime.toolTip
        launchAtLogin.identifier = NSUserInterfaceItemIdentifier("launch-at-login")
        launchAtLogin.contentTintColor = AppPalette.accent
        launchAtLogin.target = self; launchAtLogin.action = #selector(changeLaunchAtLogin)
        status.identifier = NSUserInterfaceItemIdentifier("settings-status")
        status.font = .systemFont(ofSize: 12); status.textColor = .systemOrange
        let previewGoal = previewButton("预览达标提醒", #selector(previewGoalReminder), identifier: "goal-reminder-preview")
        let previewCheckIn = previewButton("预览打卡提醒", #selector(previewReminder), identifier: "reminder-preview")
        let trends = button("月度趋势", #selector(openTrends), identifier: "settings-monthly-trends")
        trends.image = NSImage(systemSymbolName: "chart.xyaxis.line", accessibilityDescription: nil)
        trends.appearanceRole = .text; trends.contentTintColor = AppPalette.accent
        trends.setAccessibilityLabel("查看月度趋势")
        let earliestTime = NSTextField(labelWithString: "最早提醒时间")
        earliestTime.font = .systemFont(ofSize: 12); earliestTime.textColor = AppPalette.muted
        checkInTime.setAccessibilityTitleUIElement(earliestTime)
        let backup = button("备份数据…", #selector(backup), identifier: "settings-backup")
        backup.toolTip = "包含自动记录、手动调整、删除标记和应用设置。"
        let restore = button("恢复备份…", #selector(restore), identifier: "settings-restore")
        restore.toolTip = "替换记录和设置前会先备份当前数据。"
        let version = NSTextField(labelWithString: "ChronoDesk \(AppReleaseVersion.current)")
        version.identifier = NSUserInterfaceItemIdentifier("settings-version")
        version.setAccessibilityLabel("当前版本")
        version.font = .systemFont(ofSize: 12); version.textColor = AppPalette.muted
        let notes = button("更新记录", #selector(openReleaseNotes), identifier: "settings-release-notes")
        notes.appearanceRole = .text; notes.contentTintColor = AppPalette.accent
        let quit = button("退出 ChronoDesk", #selector(quit))
        quit.appearanceRole = .text; quit.contentTintColor = AppPalette.muted
        let header = horizontal([title, NSView(), trends])
        let goals = section("工时目标", action: previewGoal, rows: [
            goalRow("每日目标", dailyGoal, dailyReminder),
            goalRow("7 天日均目标", weeklyGoal, weeklyReminder),
        ])
        let checkIn = section("打卡提醒", action: previewCheckIn, rows: [
            settingRow(checkInReminder, controls: [earliestTime, checkInTime]),
        ])
        let general = section("通用", rows: [
            settingRow(NSTextField(labelWithString: "数据"), controls: [backup, restore]),
            horizontal([launchAtLogin, NSView()]),
        ])
        let footer = horizontal([version, notes, NSView(), quit])
        let rows: [NSView] = [header, goals, checkIn, general, footer, status]
        let stack = vertical(rows, spacing: 20)
        stack.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(stack)
        let preferredWidth = stack.widthAnchor.constraint(equalToConstant: 592)
        preferredWidth.priority = .dragThatCannotResizeWindow
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: document.centerXAnchor),
            stack.widthAnchor.constraint(lessThanOrEqualTo: document.widthAnchor, constant: -48), preferredWidth,
            stack.topAnchor.constraint(equalTo: document.topAnchor, constant: 28),
            stack.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -24),
        ])
        for child in rows { child.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
        reload()
    }

    override func viewDidAppear() { super.viewDidAppear(); reload() }

    func reload() {
        _ = view
        do {
            let settings = try repository.load()
            configureGoal(dailyGoal, title: "每日目标", hours: settings.dailyGoalHours)
            configureGoal(weeklyGoal, title: "7 天日均目标", hours: settings.weeklyGoalHours)
            dailyReminder.state = settings.dailyGoalReminderEnabled ? .on : .off
            weeklyReminder.state = settings.weeklyGoalReminderEnabled ? .on : .off
            dailyReminder.isEnabled = settings.dailyGoalHours > 0
            weeklyReminder.isEnabled = settings.weeklyGoalHours > 0
            checkInReminder.state = settings.checkInReminderEnabled ? .on : .off
            checkInTime.isEnabled = settings.checkInReminderEnabled
            let minute = settings.checkInReminderStartMinute
            checkInTime.dateValue = Calendar.current.date(from: DateComponents(year: 2001, month: 1, day: 1,
                hour: minute / 60, minute: minute % 60)) ?? Date()
            checkInReminder.isEnabled = true; dailyGoal.isEnabled = true; weeklyGoal.isEnabled = true
            refreshLaunch(settings)
            status.stringValue = ""; status.isHidden = true
        } catch {
            for control in [dailyGoal, weeklyGoal, dailyReminder, weeklyReminder, checkInReminder, checkInTime, launchAtLogin] as [NSControl] { control.isEnabled = false }
            showError("读取设置失败：\(error.localizedDescription)")
        }
    }

    private func configureGoal(_ popup: NSPopUpButton, title: String, hours: Double) {
        GoalPresentation.configure(popup, title: title, hours: hours)
        for item in popup.itemArray {
            if let value = item.representedObject as? Double {
                item.title = value == 0 ? "关闭" : ([10.5, 11.0].contains(value) ? "" : "自定义 ") + DurationText.string(value * 3600)
            }
        }
    }

    private func refreshLaunch(_ settings: AppSettings) {
        launchAtLogin.isEnabled = true; launchAtLogin.title = "登录时启动"
        guard manageLoginItem else { launchAtLogin.state = settings.launchAtLogin ? .on : .off; return }
        switch SMAppService.mainApp.status {
        case .enabled: launchAtLogin.state = .on
        case .requiresApproval: launchAtLogin.state = .mixed; launchAtLogin.title = "自启等待系统批准"
        case .notFound: launchAtLogin.state = .off; launchAtLogin.isEnabled = false; launchAtLogin.title = "自启不可用"
        default: launchAtLogin.state = .off
        }
    }

    @objc private func changeGoal(_ sender: NSPopUpButton) {
        let weekly = sender === weeklyGoal
        do {
            let settings = try repository.load()
            if let value = sender.selectedItem?.representedObject as? Double { try saveGoal(value, weekly: weekly) }
            else {
                let editor = GoalEditorController(title: weekly ? "7 天日均目标" : "每日目标",
                    hours: weekly ? settings.weeklyGoalHours : settings.dailyGoalHours) { [weak self] value in
                        try self?.saveGoal(value, weekly: weekly)
                    }
                reload(); presentAsSheet(editor)
            }
        } catch { reload(); showError("目标保存失败：\(error.localizedDescription)") }
    }

    private func saveGoal(_ value: Double, weekly: Bool) throws {
        var settings = try repository.load()
        if weekly { settings.weeklyGoalHours = value } else { settings.dailyGoalHours = value }
        try repository.save(settings); reload(); onChanged()
    }

    @objc private func changeReminderSettings() {
        do {
            var settings = try repository.load()
            settings.dailyGoalReminderEnabled = dailyReminder.state == .on
            settings.weeklyGoalReminderEnabled = weeklyReminder.state == .on
            settings.checkInReminderEnabled = checkInReminder.state == .on
            let time = Calendar.current.dateComponents([.hour, .minute], from: checkInTime.dateValue)
            settings.checkInReminderStartMinute = (time.hour ?? 0) * 60 + (time.minute ?? 0)
            try repository.save(settings); reload(); onChanged()
        } catch { reload(); showError("提醒设置保存失败：\(error.localizedDescription)") }
    }

    @objc private func changeLaunchAtLogin() {
        let enabled = launchAtLogin.state == .on
        let service = SMAppService.mainApp
        let wasRegistered = service.status == .enabled || service.status == .requiresApproval
        do {
            var settings = try repository.load()
            if manageLoginItem {
                if enabled { try service.register() } else { try service.unregister() }
            }
            settings.launchAtLogin = enabled
            do { try repository.save(settings) }
            catch {
                if manageLoginItem {
                    do { if wasRegistered { try service.register() } else { try service.unregister() } }
                    catch let rollbackError { throw SQLiteStoreError.execution("设置保存失败，且无法恢复系统自启状态：\(rollbackError.localizedDescription)。请在系统登录项中核对。") }
                }
                throw error
            }
            reload(); onChanged()
        } catch { reload(); showError("无法修改开机自启：\(error.localizedDescription)") }
    }

    private func showError(_ message: String) { status.stringValue = message; status.isHidden = false }
    @objc private func previewReminder() { onReminderPreview() }
    @objc private func previewGoalReminder() { onGoalReminderPreview() }
    @objc private func openTrends() { onOpenTrends() }
    @objc private func openReleaseNotes() { onReleaseNotes() }
    @objc private func backup() { onBackup() }
    @objc private func restore() { onRestore() }
    @objc private func quit() { NSApp.terminate(nil) }

    private func button(_ title: String, _ action: Selector, identifier: String? = nil) -> AppButton {
        let control = AppButton(title: title, target: self, action: action)
        control.appearanceRole = .secondary; control.contentTintColor = AppPalette.text
        control.font = .systemFont(ofSize: 12); control.bezelStyle = .rounded
        if let identifier { control.identifier = NSUserInterfaceItemIdentifier(identifier) }; return control
    }
    private func previewButton(_ label: String, _ action: Selector, identifier: String) -> AppButton {
        let control = button("预览", action, identifier: identifier)
        control.setAccessibilityLabel(label)
        control.appearanceRole = .text; control.contentTintColor = AppPalette.accent; control.controlSize = .small
        control.image = NSImage(systemSymbolName: "play.circle", accessibilityDescription: nil)
        control.toolTip = "预览不占用当天的提醒次数。"
        return control
    }
    private func horizontal(_ children: [NSView]) -> NSStackView {
        let stack = NSStackView(views: children); stack.spacing = 10; stack.alignment = .centerY; return stack
    }
    private func goalRow(_ title: String, _ goal: NSPopUpButton, _ reminder: NSButton) -> NSStackView {
        let label = NSTextField(labelWithString: title); label.textColor = AppPalette.text
        label.font = .systemFont(ofSize: 13)
        label.setAccessibilityElement(false)
        goal.setAccessibilityLabel(title)
        reminder.setAccessibilityLabel("\(title)达成时提醒")
        reminder.toolTip = "每种目标每天提醒一次，同时达标时合并。启用时已达标不补发。"
        return settingRow(label, controls: [goal, reminder])
    }
    private func settingRow(_ label: NSView, controls: [NSView]) -> NSStackView {
        let row = horizontal([label] + controls + [NSView()])
        label.widthAnchor.constraint(equalTo: row.widthAnchor, multiplier: 0.36).isActive = true
        return row
    }
    private func section(_ title: String, action: NSButton? = nil, rows: [NSStackView]) -> NSStackView {
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 13, weight: .semibold); label.textColor = AppPalette.text
        let heading = horizontal([label, NSView()])
        if let action { heading.addArrangedSubview(action) }

        let box = NSBox()
        box.boxType = .custom; box.titlePosition = .noTitle; box.contentViewMargins = .zero
        box.fillColor = AppPalette.soft; box.borderColor = AppPalette.line; box.borderWidth = 1; box.cornerRadius = 9
        box.setAccessibilityLabel(title)
        let fields = vertical([], spacing: 0)
        for row in rows {
            if !fields.arrangedSubviews.isEmpty { fields.addArrangedSubview(separator()) }
            fields.addArrangedSubview(row)
            row.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        }
        for item in fields.arrangedSubviews { item.widthAnchor.constraint(equalTo: fields.widthAnchor).isActive = true }
        fields.translatesAutoresizingMaskIntoConstraints = false
        box.contentView?.addSubview(fields)
        let group = vertical([heading, box], spacing: 5)
        NSLayoutConstraint.activate([
            fields.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 16),
            fields.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -16),
            fields.topAnchor.constraint(equalTo: box.topAnchor, constant: 3),
            fields.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -3),
            heading.widthAnchor.constraint(equalTo: group.widthAnchor),
            box.widthAnchor.constraint(equalTo: group.widthAnchor),
        ])
        return group
    }
    private func vertical(_ children: [NSView], spacing: CGFloat) -> NSStackView {
        let stack = NSStackView(views: children); stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = spacing; return stack
    }
    private func separator() -> NSBox {
        let box = NSBox(); box.boxType = .custom; box.borderWidth = 0; box.titlePosition = .noTitle
        box.setAccessibilityElement(false)
        box.contentViewMargins = .zero; box.fillColor = AppPalette.line
        box.heightAnchor.constraint(equalToConstant: 1).isActive = true; return box
    }
}
