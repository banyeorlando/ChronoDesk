import AppKit
import ChronoDeskCore

@MainActor
final class DayEditorController: NSViewController {
    private let day: DayStats
    private let automatic: DayStats
    private let dashboard: DashboardService
    private let onSave: () -> Void
    private let confirmingWork: Bool
    private let startCheck = AppCheckbox(title: "自定义上班", target: nil, action: nil)
    private let endCheck = AppCheckbox(title: "自定义下班", target: nil, action: nil)
    private let startPicker = NSDatePicker()
    private let endPicker = NSDatePicker()
    private let preview = NSTextField(labelWithString: "")
    private let errorLabel = NSTextField(wrappingLabelWithString: "")
    private let saveButton = AppButton(title: "保存调整", target: nil, action: nil)

    init(day: DayStats, automatic: DayStats, dashboard: DashboardService, confirmingWork: Bool = false, onSave: @escaping () -> Void) {
        self.day = day
        self.automatic = automatic
        self.dashboard = dashboard
        self.onSave = onSave
        self.confirmingWork = confirmingWork
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func loadView() {
        view = AppSurfaceView(frame: NSRect(x: 0, y: 0, width: 470, height: 300))
        let title = NSTextField(labelWithString: confirmingWork ? "确定 \(day.date) 的工作时间" : "调整 \(day.date)")
        title.font = .systemFont(ofSize: 18, weight: .semibold)
        let original = NSTextField(labelWithString: "自动记录：\(timeText(automatic.firstUnlock)) — \(timeText(automatic.lastLock))\(automatic.ongoing ? "（进行中）" : "")")
        original.textColor = AppPalette.muted
        let defaults = try? ManualEditDefaults(stats: day, calendar: dashboard.calendar)
        let interval = try? dashboard.calendar.dayInterval(for: day.date)
        for picker in [startPicker, endPicker] {
            picker.datePickerStyle = .textFieldAndStepper
            picker.datePickerElements = .hourMinute
            picker.calendar = dashboard.calendar.calendar
            picker.timeZone = dashboard.calendar.calendar.timeZone
            picker.minDate = interval?.start
            picker.maxDate = interval?.end.addingTimeInterval(-1)
            picker.target = self
            picker.action = #selector(changed)
        }
        startPicker.dateValue = defaults?.start ?? Date()
        endPicker.dateValue = defaults?.end ?? Date()
        startCheck.state = confirmingWork || day.overrideStart != nil ? .on : .off
        endCheck.state = confirmingWork || day.overrideEnd != nil ? .on : .off
        for check in [startCheck, endCheck] {
            check.target = self; check.action = #selector(changed)
            check.toolTip = "取消勾选后使用自动记录"
        }
        let grid = NSGridView(views: [[startCheck, startPicker], [endCheck, endPicker]])
        grid.rowSpacing = 12
        grid.columnSpacing = 24
        let help = InfoButton(title: "调整说明")
        help.infoText = "勾选后可手动调整对应时间；取消勾选后使用自动记录。工时为上下班之间的跨度，包含中间休息。"
        preview.font = .monospacedDigitSystemFont(ofSize: 15, weight: .semibold)
        errorLabel.textColor = .systemRed
        errorLabel.font = .systemFont(ofSize: 12)
        let cancel = AppButton(title: "取消", target: self, action: #selector(cancel))
        cancel.keyEquivalent = "\u{1b}"
        let reset = AppButton(title: "使用自动记录", target: self, action: #selector(reset))
        saveButton.appearanceRole = .primary
        saveButton.title = confirmingWork ? "确定工作" : "保存调整"
        saveButton.target = self
        saveButton.action = #selector(save)
        saveButton.keyEquivalent = "\r"
        let buttons = NSStackView(views: [reset, NSView(), cancel, saveButton])
        let stack = NSStackView(views: [title, original, grid, preview, help, errorLabel, NSView(), buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -24),
            stack.topAnchor.constraint(equalTo: view.topAnchor, constant: 24),
            stack.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -20),
            buttons.widthAnchor.constraint(equalTo: stack.widthAnchor),
            errorLabel.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])
        changed()
    }

    @objc private func changed() {
        startPicker.isEnabled = startCheck.state == .on
        endPicker.isEnabled = endCheck.state == .on
        let start = startPicker.isEnabled ? startPicker.dateValue : automatic.firstUnlock
        let end = endPicker.isEnabled ? endPicker.dateValue : automatic.lastLock
        let invalid = start != nil && end != nil && end! <= start!
        saveButton.isEnabled = !invalid
        errorLabel.stringValue = invalid ? "下班时间必须晚于上班时间。" : ""
        errorLabel.isHidden = !invalid
        let duration = start.flatMap { first in end.map { max(0, $0.timeIntervalSince(first)) } } ?? 0
        preview.stringValue = "调整后工时 \(DurationText.string(duration))"
    }

    @objc private func reset() { startCheck.state = .off; endCheck.state = .off; changed() }
    @objc private func cancel() { dismiss(self) }
    @objc private func save() {
        do {
            if confirmingWork {
                try dashboard.confirmWork(day.date, start: startCheck.state == .on ? startPicker.dateValue : automatic.firstUnlock,
                                          end: endCheck.state == .on ? endPicker.dateValue : automatic.lastLock)
            } else {
                try dashboard.setOverride(day.date, start: startCheck.state == .on ? startPicker.dateValue : nil,
                                          end: endCheck.state == .on ? endPicker.dateValue : nil)
            }
            onSave()
            dismiss(self)
        } catch {
            errorLabel.stringValue = ManualEditFailure(error: error).message
            errorLabel.isHidden = false
        }
    }
    private func timeText(_ value: Date?) -> String {
        guard let value else { return "—" }
        let formatter = DateFormatter()
        formatter.timeZone = dashboard.calendar.calendar.timeZone
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: value)
    }
}
