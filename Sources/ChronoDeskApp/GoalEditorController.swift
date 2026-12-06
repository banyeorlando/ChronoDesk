import AppKit
import ChronoDeskCore

@MainActor
enum GoalPresentation {
    static func configure(_ button: NSPopUpButton, title: String, hours: Double) {
        button.removeAllItems()
        for value in [0.0, 10.5, 11.0] {
            button.addItem(withTitle: value == 0 ? "\(title)：关闭" : "\(title)：\(DurationText.string((value * 3600).rounded()))")
            button.lastItem?.representedObject = value
        }
        if ![0.0, 10.5, 11.0].contains(hours) {
            button.addItem(withTitle: "\(title)：自定义 \(DurationText.string((hours * 3600).rounded()))")
            button.lastItem?.representedObject = hours
        }
        button.addItem(withTitle: "自定义…")
        if let item = button.itemArray.first(where: { ($0.representedObject as? Double) == hours }) {
            button.select(item)
        }
    }

    static func status(_ progress: WeeklyGoalProgress) -> String {
        if !progress.isEnabled { return "" }
        if progress.todayDeleted { return "7 天日均目标 · 今天的记录已删除" }
        if progress.todayNeedsConfirmation { return "7 天日均目标 · 暂无工作记录" }
        if progress.remainingDuration == 0 { return "7 天日均目标已达成" }
        return "7 天日均目标 · 今天还需 \(roundedUp(progress.remainingDuration))"
    }

    static func basis(_ progress: WeeklyGoalProgress, now: Date, calendar: LocalDayCalendar) -> String {
        guard progress.isEnabled, !progress.todayDeleted else { return "" }
        if progress.todayNeedsConfirmation { return "周末确定工作后，按有效记录日计算 7 天日均目标。" }
        let range = WeeklyGoalProgress.range(containing: now, calendar: calendar)
        return "今天需累计 \(roundedUp(progress.requiredTodayDuration)) · 7 天日均目标 \(DurationText.string(progress.targetDuration))\n"
            + "统计范围：\(range.from) — \(range.through)（含今天）。\n"
            + "按此前 6 天中的 \(progress.completedDays) 个有效记录日 + 今天计算；不受“计入今天”开关影响。"
    }

    static func warning(_ progress: WeeklyGoalProgress, now: Date, calendar: LocalDayCalendar) -> String {
        guard progress.isEnabled, !progress.todayDeleted, !progress.todayNeedsConfirmation,
              let end = try? calendar.dayInterval(for: calendar.dateString(now)).end,
              progress.remainingDuration > max(0, end.timeIntervalSince(now)) else { return "" }
        return "今天剩余时间不足以达标"
    }

    private static func roundedUp(_ duration: TimeInterval) -> String {
        DurationText.string(ceil(duration / 60) * 60)
    }
}

@MainActor
final class GoalEditorController: NSViewController, NSTextFieldDelegate {
    private let goalTitle: String
    private let initialHours: Double
    private let onSave: (Double) throws -> Void
    private let hours = NSTextField(string: "")
    private let minutes = NSTextField(string: "")
    private let errorLabel = NSTextField(wrappingLabelWithString: "")
    private let saveButton = AppButton(title: "保存目标", target: nil, action: nil)

    init(title: String, hours: Double, onSave: @escaping (Double) throws -> Void) {
        goalTitle = title
        initialHours = hours > 0 ? hours : 10.5
        self.onSave = onSave
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func loadView() {
        view = AppSurfaceView(frame: NSRect(x: 0, y: 0, width: 420, height: 230))
        let title = NSTextField(labelWithString: "自定义\(goalTitle)")
        title.font = .systemFont(ofSize: 18, weight: .semibold)
        let initialMinutes = Int((initialHours * 60).rounded())
        hours.stringValue = "\(initialMinutes / 60)"
        minutes.stringValue = "\(initialMinutes % 60)"
        hours.identifier = NSUserInterfaceItemIdentifier("goal-hours")
        minutes.identifier = NSUserInterfaceItemIdentifier("goal-minutes")
        for field in [hours, minutes] {
            field.delegate = self; field.target = self; field.action = #selector(changed)
            field.font = .monospacedDigitSystemFont(ofSize: 18, weight: .medium)
            field.widthAnchor.constraint(equalToConstant: 70).isActive = true
        }
        hours.setAccessibilityLabel("目标小时数")
        minutes.setAccessibilityLabel("目标分钟数")
        let fields = NSStackView(views: [hours, NSTextField(labelWithString: "小时"), minutes, NSTextField(labelWithString: "分钟")])
        fields.spacing = 10
        hours.toolTip = "小时：0–23"
        minutes.toolTip = "分钟：0–59"
        let help = InfoButton(title: "目标说明")
        help.infoText = "可设置 1 分钟至 23 小时 59 分钟。关闭目标请在设置的目标菜单中选择。"
        errorLabel.font = .systemFont(ofSize: 11); errorLabel.textColor = .systemRed
        let cancel = AppButton(title: "取消", target: self, action: #selector(cancel))
        cancel.keyEquivalent = "\u{1b}"
        saveButton.appearanceRole = .primary
        saveButton.target = self; saveButton.action = #selector(save); saveButton.keyEquivalent = "\r"
        let buttons = NSStackView(views: [NSView(), cancel, saveButton])
        let stack = NSStackView(views: [title, fields, help, errorLabel, NSView(), buttons])
        stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 12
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

    private var enteredHours: Double? {
        let h = hours.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let m = minutes.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !h.isEmpty, !m.isEmpty,
              h.allSatisfy({ $0.isASCII && $0.isNumber }), m.allSatisfy({ $0.isASCII && $0.isNumber }),
              let hour = Int(h), let minute = Int(m), (0...23).contains(hour), (0...59).contains(minute),
              hour + minute > 0 else { return nil }
        return Double(hour * 60 + minute) / 60
    }
    func controlTextDidChange(_ notification: Notification) { changed() }
    @objc private func changed() {
        saveButton.isEnabled = enteredHours != nil
        errorLabel.stringValue = enteredHours == nil ? "请输入有效时长：小时 0–23，分钟 0–59，总时长至少 1 分钟。" : ""
        errorLabel.isHidden = errorLabel.stringValue.isEmpty
    }
    @objc private func cancel() { dismiss(self) }
    @objc private func save() {
        guard let value = enteredHours else { changed(); return }
        do { try onSave(value); dismiss(self) }
        catch { errorLabel.stringValue = "目标保存失败：\(error.localizedDescription)"; errorLabel.isHidden = false }
    }
}
