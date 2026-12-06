import AppKit
import ChronoDeskCore
import OSLog

@MainActor
final class CheckInReminderController {
    private let repository: SettingsRepository
    private let reminder: CheckInReminder
    private let screenState: () -> (locked: Bool, active: Bool)
    private let now: () -> Date
    private let delay: Duration
    private let logger = Logger(subsystem: "com.chronodesk.app", category: "check-in-reminder")
    private var presentationTask: Task<Void, Never>?
    private var reminderWindow: CheckInReminderWindowController?

    init(settingsRepository: SettingsRepository, reminder: CheckInReminder = CheckInReminder(),
         screenState: @escaping () -> (locked: Bool, active: Bool),
         now: @escaping () -> Date = Date.init, delay: Duration = .seconds(1)) {
        self.repository = settingsRepository
        self.reminder = reminder
        self.screenState = screenState
        self.now = now
        self.delay = delay
    }

    /// Both a real unlock and the unlocked-startup fallback use the same daily gate.
    func requestReminder() {
        do {
            let screen = screenState()
            guard reminder.request(at: now(), settings: try repository.load(),
                                   screenLocked: screen.locked, sessionActive: screen.active) else { return }
            let delay = delay
            presentationTask = Task { @MainActor [weak self] in
                do { try await Task.sleep(for: delay) } catch { return }
                guard let self, !Task.isCancelled else { return }
                self.presentationTask = nil
                self.presentPendingReminder()
            }
        } catch {
            logger.error("读取打卡提醒设置失败：\(error.localizedDescription, privacy: .public)")
        }
    }

    func screenDidLock() {
        cancelPending()
        reminderWindow?.close()
    }

    func settingsDidChange() {
        cancelPending()
        if (try? repository.load().checkInReminderEnabled) != true { reminderWindow?.close() }
    }

    func preview() {
        cancelPending()
        let screen = screenState()
        guard !screen.locked, screen.active else { return }
        _ = present(preview: true, at: now())
    }

    func stop() { screenDidLock() }

    private func cancelPending() {
        presentationTask?.cancel()
        presentationTask = nil
        reminder.cancel()
    }

    private func presentPendingReminder() {
        do {
            let date = now()
            let screen = screenState()
            guard reminder.canPresent(at: date, settings: try repository.load(),
                                      screenLocked: screen.locked, sessionActive: screen.active) else { return }
            if present(preview: false, at: date) { reminder.didPresent(at: date) }
            else { reminder.cancel() }
        } catch {
            reminder.cancel()
            logger.error("显示打卡提醒失败：\(error.localizedDescription, privacy: .public)")
        }
    }

    private func present(preview: Bool, at date: Date) -> Bool {
        if reminderWindow == nil { reminderWindow = CheckInReminderWindowController() }
        return reminderWindow?.present(preview: preview, at: date) == true
    }
}

@MainActor
private final class CheckInReminderPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { close() }
}

@MainActor
private final class CheckInReminderWindowController: NSWindowController {
    private let dateLabel = NSTextField(labelWithString: "")
    private let previewLabel = NSTextField(labelWithString: "预览 · 不占用今天的提醒次数")

    init() {
        let panel = CheckInReminderPanel(contentRect: NSRect(x: 0, y: 0, width: 420, height: 240),
                                        styleMask: [.titled, .closable, .nonactivatingPanel],
                                        backing: .buffered, defer: false)
        panel.title = "ChronoDesk · 打卡提醒"
        panel.isReleasedWhenClosed = false
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.level = .floating
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        super.init(window: panel)
        let surface = AppSurfaceView()
        surface.identifier = NSUserInterfaceItemIdentifier("check-in-reminder")
        let icon = NSImageView(image: NSImage(systemSymbolName: "calendar.badge.clock", accessibilityDescription: nil) ?? NSImage())
        icon.setAccessibilityElement(false)
        icon.contentTintColor = AppPalette.accent
        icon.widthAnchor.constraint(equalToConstant: 32).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 32).isActive = true
        let title = NSTextField(labelWithString: "记得上班打卡")
        title.identifier = NSUserInterfaceItemIdentifier("check-in-reminder-title")
        title.font = .systemFont(ofSize: 21, weight: .semibold)
        dateLabel.font = .systemFont(ofSize: 12); dateLabel.textColor = AppPalette.muted
        let heading = NSStackView(views: [title, dateLabel])
        heading.orientation = .vertical; heading.alignment = .leading; heading.spacing = 4
        let badge = AppCardView(icon, fill: AppPalette.selection, insets: NSEdgeInsets(top: 8, left: 8, bottom: 8, right: 8))
        let header = NSStackView(views: [badge, heading]); header.alignment = .centerY; header.spacing = 12
        previewLabel.identifier = NSUserInterfaceItemIdentifier("check-in-reminder-preview")
        previewLabel.font = .systemFont(ofSize: 11); previewLabel.textColor = AppPalette.muted
        let dismiss = AppButton(title: "知道了", target: self, action: #selector(dismissReminder))
        dismiss.identifier = NSUserInterfaceItemIdentifier("reminder-dismiss")
        dismiss.appearanceRole = .primary
        dismiss.keyEquivalent = "\r"
        let footer = NSStackView(views: [previewLabel, NSView(), dismiss]); footer.alignment = .centerY; footer.spacing = 8
        let stack = NSStackView(views: [header, footer])
        stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 16
        stack.translatesAutoresizingMaskIntoConstraints = false
        surface.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: surface.leadingAnchor, constant: 26),
            stack.trailingAnchor.constraint(equalTo: surface.trailingAnchor, constant: -26),
            stack.topAnchor.constraint(equalTo: surface.topAnchor, constant: 24),
            stack.bottomAnchor.constraint(equalTo: surface.bottomAnchor, constant: -22),
            footer.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])
        panel.contentView = surface
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func present(preview: Bool, at date: Date) -> Bool {
        guard let window, let content = window.contentView else { return false }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy 年 M 月 d 日 EEEE"
        dateLabel.stringValue = formatter.string(from: date)
        previewLabel.isHidden = !preview
        content.layoutSubtreeIfNeeded()
        window.setContentSize(NSSize(width: 420, height: ceil(content.fittingSize.height)))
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

@MainActor
final class CheckInReminderSettingsController: NSWindowController {
    private let repository: SettingsRepository
    private let onChanged: () -> Void
    private let onPreview: () -> Void
    private let enabled = AppCheckbox(title: "每天首次解锁提醒打卡", target: nil, action: nil)
    private let timePicker = NSDatePicker()
    private let status = NSTextField(wrappingLabelWithString: "")

    init(settingsRepository: SettingsRepository, onChanged: @escaping () -> Void, onPreview: @escaping () -> Void) {
        self.repository = settingsRepository
        self.onChanged = onChanged
        self.onPreview = onPreview
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 320),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "ChronoDesk · 打卡提醒设置"
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        super.init(window: window)
        let surface = AppSurfaceView()
        surface.identifier = NSUserInterfaceItemIdentifier("check-in-reminder-settings")
        let title = NSTextField(labelWithString: "打卡提醒")
        title.font = .systemFont(ofSize: 17, weight: .semibold)
        enabled.identifier = NSUserInterfaceItemIdentifier("reminder-enabled")
        enabled.target = self; enabled.action = #selector(changeSettings)
        timePicker.identifier = NSUserInterfaceItemIdentifier("reminder-start-time")
        timePicker.datePickerStyle = .textFieldAndStepper
        timePicker.datePickerElements = .hourMinute
        timePicker.locale = Locale(identifier: "en_GB")
        timePicker.target = self; timePicker.action = #selector(changeSettings)
        let timeRow = NSStackView(views: [NSTextField(labelWithString: "最早提醒时间"), timePicker])
        timeRow.spacing = 12
        let help = NSTextField(wrappingLabelWithString: "每天在指定时间后的首次解锁时提醒，包含周末。\n00:00 表示全天；设为 06:00 可避开凌晨解锁。\n当天已提醒后，再次解锁和重启均不重复。")
        help.font = .systemFont(ofSize: 12); help.textColor = AppPalette.muted
        status.identifier = NSUserInterfaceItemIdentifier("reminder-settings-status")
        status.font = .systemFont(ofSize: 12); status.textColor = .systemOrange
        let preview = AppButton(title: "预览提醒", target: self, action: #selector(previewReminder))
        preview.identifier = NSUserInterfaceItemIdentifier("reminder-preview")
        let done = AppButton(title: "完成", target: self, action: #selector(closeSettings)); done.keyEquivalent = "\r"
        let footer = NSStackView(views: [preview, NSView(), done]); footer.spacing = 8
        let stack = NSStackView(views: [title, enabled, timeRow, help, status, footer])
        stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 16
        stack.translatesAutoresizingMaskIntoConstraints = false
        surface.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.widthAnchor.constraint(equalToConstant: 432),
            stack.leadingAnchor.constraint(equalTo: surface.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: surface.trailingAnchor, constant: -24),
            stack.topAnchor.constraint(equalTo: surface.topAnchor, constant: 22),
            stack.bottomAnchor.constraint(equalTo: surface.bottomAnchor, constant: -22),
            help.widthAnchor.constraint(equalTo: stack.widthAnchor),
            status.widthAnchor.constraint(equalTo: stack.widthAnchor),
            footer.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])
        window.contentView = surface
        surface.layoutSubtreeIfNeeded()
        window.setContentSize(NSSize(width: 480, height: surface.fittingSize.height))
        window.center()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func showWindow(_ sender: Any?) {
        reload()
        super.showWindow(sender)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func reload() {
        do {
            let settings = try repository.load()
            enabled.state = settings.checkInReminderEnabled ? .on : .off
            enabled.isEnabled = true
            timePicker.isEnabled = settings.checkInReminderEnabled
            let minute = settings.checkInReminderStartMinute
            timePicker.dateValue = Calendar.current.date(from: DateComponents(year: 2001, month: 1, day: 1,
                                                                             hour: minute / 60, minute: minute % 60)) ?? Date()
            status.stringValue = ""
        } catch {
            enabled.isEnabled = false; timePicker.isEnabled = false
            status.stringValue = "读取设置失败：\(error.localizedDescription)"
        }
    }

    @objc private func changeSettings() {
        do {
            var settings = try repository.load()
            settings.checkInReminderEnabled = enabled.state == .on
            let time = Calendar.current.dateComponents([.hour, .minute], from: timePicker.dateValue)
            settings.checkInReminderStartMinute = (time.hour ?? 0) * 60 + (time.minute ?? 0)
            try repository.save(settings)
            reload()
            onChanged()
        } catch {
            reload()
            status.stringValue = "保存设置失败：\(error.localizedDescription)"
        }
    }

    @objc private func previewReminder() { onPreview() }
    @objc private func closeSettings() { close() }
}
