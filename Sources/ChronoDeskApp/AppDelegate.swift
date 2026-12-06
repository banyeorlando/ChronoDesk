import AppKit
import ApplicationServices
import ChronoDeskCore
import ServiceManagement
import OSLog
import UniformTypeIdentifiers

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var store: SQLiteEventStore?
    private var capture: EventCaptureService?
    private var statusController: StatusItemController?
    private var historyController: HistoryWindowController?
    private var settingsRepository: SettingsRepository?
    private var checkInReminderController: CheckInReminderController?
    private var checkInReminderSettingsController: CheckInReminderSettingsController?
    private var goalAchievementReminderController: GoalAchievementReminderController?
    private var databaseURL: URL?
    private var heartbeatTimer: Timer?
    private var recordingHealth = RecordingHealth()
    private let logger = Logger(subsystem: "com.chronodesk.app", category: "recording")
    private var observers: [NSObjectProtocol] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard claimSingleInstance() else {
            NSApplication.shared.terminate(nil)
            return
        }

        do {
            let databaseURL = DatabaseLocation.resolve()
            let store = try SQLiteEventStore(path: databaseURL.path)
            let dashboard = DashboardService(store: store)
            let settings = SettingsRepository(store: store)
            let capture = EventCaptureService(store: store)
            self.store = store
            self.capture = capture
            self.databaseURL = databaseURL
            self.settingsRepository = settings
            checkInReminderController = CheckInReminderController(
                settingsRepository: settings,
                reminder: CheckInReminder(key: "checkInReminder.shownDates." + databaseURL.standardizedFileURL.path),
                screenState: { ScreenState.reminderState }
            )
            goalAchievementReminderController = GoalAchievementReminderController(
                dashboard: dashboard, settingsRepository: settings,
                reminder: GoalAchievementReminder(key: "goalAchievementReminder.shownGoals." + databaseURL.standardizedFileURL.path),
                screenState: { ScreenState.reminderState }
            )

            try capture.reconcileOnStartup(screenLocked: ScreenState.isLocked)
            if !RuntimePolicy.allowsMultipleInstances() {
                synchronizeLaunchAtLogin(try settings.load().launchAtLogin)
            }
            historyController = HistoryWindowController(
                dashboard: dashboard,
                settingsRepository: settings,
                onDataChanged: { [weak self] in self?.userDataDidChange() },
                onBackup: { [weak self] in self?.backupDatabase() },
                onRestore: { [weak self] in self?.restoreDatabase() },
                onReminderSettings: { [weak self] in self?.openReminderSettings() },
                onReminderPreview: { [weak self] in self?.checkInReminderController?.preview() },
                onGoalReminderPreview: { [weak self] in self?.goalAchievementReminderController?.preview() }
            )
            statusController = StatusItemController(
                dashboard: dashboard,
                settingsRepository: settings,
                onOpenHistory: { [weak self] in self?.openHistory() },
                onOpenPeriod: { [weak self] mode, date in self?.openPeriod(mode, date: date) },
                onOpenTrends: { [weak self] in self?.openTrends() },
                onReminderSettings: { [weak self] in self?.openReminderSettings() },
                onOpenSettings: { [weak self] in self?.openSettings() },
                onAcknowledgeRecordingFailure: { [weak self] in
                    self?.recordingHealth.acknowledge()
                    self?.refreshAll()
                },
                onDataChanged: { [weak self] in self?.userDataDidChange() }
            )
            registerSystemObservers()
            refreshAll()
            checkInReminderController?.requestReminder()
            heartbeatTimer = Timer.scheduledTimer(
                withTimeInterval: 60,
                repeats: true
            ) { [weak self] _ in
                Task { @MainActor in
                    self?.recordHeartbeat()
                    self?.refreshAll()
                }
            }
            if RuntimePolicy.opensHistoryAtLaunch() {
                openHistory()
            }
            if let snapshotPath = RuntimePolicy.historySnapshotPath() {
                Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .milliseconds(500))
                    try? self?.historyController?.captureContent(
                        to: URL(fileURLWithPath: snapshotPath)
                    )
                }
            }
        } catch {
            presentFatalError(error)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        heartbeatTimer?.invalidate()
        checkInReminderController?.stop()
        goalAchievementReminderController?.stop()
        if let capture {
            attemptRecording(source: "退出记录") { try capture.recordLock(source: "app:terminate") }
        }
        store?.close()
    }

    private func claimSingleInstance() -> Bool {
        if RuntimePolicy.allowsMultipleInstances() { return true }
        guard let bundleIdentifier = Bundle.main.bundleIdentifier else { return true }
        let instances = NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier)
        guard instances.count > 1 else { return true }
        instances.first { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }?
            .activate(options: [.activateAllWindows])
        return false
    }

    private func registerSystemObservers() {
        let distributed = DistributedNotificationCenter.default()
        observers.append(distributed.addObserver(
            forName: Notification.Name("com.apple.screenIsLocked"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.recordLock(source: "screen:locked") }
        })
        observers.append(distributed.addObserver(
            forName: Notification.Name("com.apple.screenIsUnlocked"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.recordUnlock(source: "screen:unlocked") }
        })

        let workspace = NSWorkspace.shared.notificationCenter
        observers.append(workspace.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.recordLock(source: "workspace:sleep") }
        })
        observers.append(workspace.addObserver(
            forName: NSWorkspace.sessionDidResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.recordLock(source: "workspace:inactive") }
        })
        observers.append(workspace.addObserver(
            forName: NSWorkspace.sessionDidBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.recordUnlock(source: "workspace:active") }
        })
    }

    private func recordLock(source: String) {
        checkInReminderController?.screenDidLock()
        goalAchievementReminderController?.screenDidLock()
        if let capture {
            attemptRecording(source: "锁屏记录") { try capture.recordLock(source: source) }
        }
        refreshAll()
    }

    private func recordUnlock(source: String) {
        if let capture {
            attemptRecording(source: "解锁记录") { try capture.recordUnlock(source: source) }
        }
        refreshAll()
        checkInReminderController?.requestReminder()
    }

    private func recordHeartbeat() {
        if let capture {
            attemptRecording(source: "心跳记录") { try capture.heartbeat() }
        }
    }

    private func attemptRecording(source: String, operation: () throws -> Void) {
        if let error = recordingHealth.attempt(source: source, operation: operation) {
            logger.error("\(source, privacy: .public): \(String(describing: error), privacy: .public)")
        }
    }

    private func refreshAll() {
        let warning = recordingWarningText
        statusController?.refresh(recordingWarning: warning)
        historyController?.setRecordingWarning(warning, affectedDate: recordingHealth.firstFailureAt)
        historyController?.refreshIfVisible()
        goalAchievementReminderController?.refresh(recordingHealthy: warning == nil)
    }
    private func userDataDidChange() {
        goalAchievementReminderController?.settingsDidChange()
        checkInReminderController?.settingsDidChange()
        refreshAll()
    }

    private var recordingWarningText: String? {
        guard let warning = recordingHealth.warning else { return nil }
        let formatter = DateFormatter()
        formatter.dateFormat = "MM-dd HH:mm"
        let first = recordingHealth.firstFailureAt.map { formatter.string(from: $0) } ?? "未知"
        let last = recordingHealth.lastFailureAt.map { formatter.string(from: $0) } ?? first
        return "\(warning)\n首次失败 \(first) · 最近失败 \(last)；请核对这段时间的记录。"
    }

    private func openPeriod(_ mode: HistorySelection.Mode, date: Date) {
        historyController?.select(mode: mode, date: date)
        showWorkspace()
    }

    private func openTrends() {
        historyController?.showTrends()
        showWorkspace()
    }
    private func openSettings() {
        historyController?.showSettings()
        showWorkspace()
    }

    private func openReminderSettings() {
        guard let settingsRepository else { return }
        if checkInReminderSettingsController == nil {
            checkInReminderSettingsController = CheckInReminderSettingsController(
                settingsRepository: settingsRepository,
                onChanged: { [weak self] in
                    self?.checkInReminderController?.settingsDidChange()
                    self?.refreshAll()
                },
                onPreview: { [weak self] in self?.checkInReminderController?.preview() }
            )
        }
        checkInReminderSettingsController?.showWindow(nil)
    }

    private func backupDatabase() {
        guard let store, let window = historyController?.window else { return }
        let panel = NSSavePanel()
        panel.title = "备份 ChronoDesk 数据"
        panel.nameFieldStringValue = "ChronoDesk-\(backupTimestamp()).sqlite"
        panel.allowedContentTypes = [UTType(filenameExtension: "sqlite") ?? .data]
        panel.message = "保存全部自动记录、手动调整和应用设置。请选择新的文件名。"
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try store.backup(to: url)
                self?.showDataMessage(title: "备份已保存", message: url.path, reveal: url)
            } catch {
                self?.showDataMessage(title: "备份失败", message: error.localizedDescription)
            }
        }
    }

    private func restoreDatabase() {
        guard let window = historyController?.window else { return }
        let panel = NSOpenPanel()
        panel.title = "选择 ChronoDesk 备份"
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.message = "恢复会替换当前记录和设置；应用会先保存恢复前的完整备份。"
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url, let self else { return }
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "从此备份恢复数据？"
            alert.informativeText = "\(url.lastPathComponent)\n当前记录与设置将被替换。恢复前的数据会自动保存为独立备份。"
            alert.addButton(withTitle: "恢复数据")
            alert.addButton(withTitle: "取消")
            alert.beginSheetModal(for: window) { [weak self] result in
                guard result == .alertFirstButtonReturn else { return }
                self?.performRestore(from: url)
            }
        }
    }

    private func performRestore(from url: URL) {
        guard let store, let databaseURL else { return }
        var rollbackURL: URL?
        do {
            let directory = databaseURL.deletingLastPathComponent().appendingPathComponent("Backups", isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let rollback = directory.appendingPathComponent("before-restore-\(backupTimestamp())-\(UUID().uuidString.prefix(8)).sqlite")
            try store.backup(to: rollback)
            rollbackURL = rollback
            try store.restore(from: url)
        } catch {
            showDataMessage(title: "恢复失败", message: "\(error.localizedDescription)\(rollbackURL.map { "\n恢复前备份：\($0.path)" } ?? "")", reveal: rollbackURL)
            return
        }
        recordingHealth.acknowledge()
        if let capture {
            attemptRecording(source: "恢复后记录初始化") {
                try capture.reconcileOnStartup(screenLocked: ScreenState.isLocked)
            }
        }
        var launchWarning: String?
        if !RuntimePolicy.allowsMultipleInstances(), let settings = try? settingsRepository?.load() {
            launchWarning = synchronizeLaunchAtLogin(settings.launchAtLogin)
        }
        historyController?.didRestoreData()
        goalAchievementReminderController?.stop()
        checkInReminderController?.settingsDidChange()
        if checkInReminderSettingsController?.window?.isVisible == true { checkInReminderSettingsController?.reload() }
        refreshAll()
        let status = recordingHealth.warning == nil ? "记录和设置已载入，已重新开始记录。" : "记录和设置已载入；记录初始化失败，请查看异常提醒。"
        showDataMessage(title: "数据已恢复", message: "\(status)\(launchWarning.map { "\n开机自启：\($0)" } ?? "")\n恢复前备份：\(rollbackURL?.path ?? "")", reveal: rollbackURL)
    }

    private func backupTimestamp() -> String {
        let formatter = DateFormatter(); formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.string(from: Date())
    }

    private func showDataMessage(title: String, message: String, reveal: URL? = nil) {
        let alert = NSAlert()
        alert.messageText = title; alert.informativeText = message
        alert.addButton(withTitle: "好")
        if reveal != nil { alert.addButton(withTitle: "在 Finder 中显示") }
        guard let window = historyController?.window else { return }
        alert.beginSheetModal(for: window) { result in
            if result == .alertSecondButtonReturn, let reveal {
                NSWorkspace.shared.activateFileViewerSelecting([reveal])
            }
        }
    }

    private func openHistory() {
        historyController?.showHistory()
        showWorkspace()
    }

    private func showWorkspace() {
        historyController?.showWindow(nil)
        historyController?.window?.makeKeyAndOrderFront(nil)
        NSApplication.shared.activate(ignoringOtherApps: true)
        historyController?.refreshIfVisible()
    }

    private func presentFatalError(_ error: Error) {
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = "ChronoDesk 无法启动"
        alert.informativeText = String(describing: error)
        alert.runModal()
        NSApplication.shared.terminate(nil)
    }

    @discardableResult
    private func synchronizeLaunchAtLogin(_ enabled: Bool) -> String? {
        let service = SMAppService.mainApp
        do {
            if enabled, service.status == .notRegistered {
                try service.register()
            } else if !enabled, service.status == .enabled || service.status == .requiresApproval {
                try service.unregister()
            }
            return enabled && service.status == .requiresApproval ? "等待系统批准，请在系统设置的登录项中允许。" : nil
        } catch {
            logger.error("开机自启同步失败：\(String(describing: error), privacy: .public)")
            return error.localizedDescription
        }
    }
}

private enum ScreenState {
    static var reminderState: (locked: Bool, active: Bool) {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else { return (true, false) }
        return (session["CGSSessionScreenIsLocked"] as? Bool ?? false,
                session[kCGSessionOnConsoleKey as String] as? Bool ?? false)
    }

    static var isLocked: Bool {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else {
            return false
        }
        return session["CGSSessionScreenIsLocked"] as? Bool ?? false
    }
}
