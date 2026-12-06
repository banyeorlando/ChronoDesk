import AppKit
import ChronoDeskCore

@MainActor
final class DateRangeEditorController: NSViewController, NSTextFieldDelegate {
    private let calendar: LocalDayCalendar
    private let onApply: (DateRange) -> Void
    private let onCancel: () -> Void
    private var draft: DateRangeDraft
    private var month: Date
    private let startField = NSTextField(string: "")
    private let endField = NSTextField(string: "")
    private let startColumn = NSStackView()
    private let endColumn = NSStackView()
    private let endCaption = NSTextField(labelWithString: "结束日期")
    private let status = NSTextField(labelWithString: "")
    private let dayCount = NSTextField(labelWithString: "")
    private let applyButton = AppButton(title: "应用", target: nil, action: nil)
    private let nextButton = NSButton()
    private let months = [RangeMonthView(), RangeMonthView()]

    init(range: DateRange, calendar: LocalDayCalendar, onApply: @escaping (DateRange) -> Void,
         onCancel: @escaping () -> Void) {
        self.calendar = calendar
        self.onApply = onApply
        self.onCancel = onCancel
        draft = DateRangeDraft(range: range, calendar: calendar)
        let start = (try? calendar.date(from: range.from)) ?? Date()
        month = min(calendar.addingMonths(0, to: start), calendar.addingMonths(-1, to: Date()))
        super.init(nibName: nil, bundle: nil)
        preferredContentSize = NSSize(width: 560, height: 412)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func loadView() {
        view = AppSurfaceView(frame: NSRect(origin: .zero, size: preferredContentSize))
        view.identifier = NSUserInterfaceItemIdentifier("date-range-editor")
        let title = NSTextField(labelWithString: "选择日期范围")
        title.font = .systemFont(ofSize: 16, weight: .semibold)
        let previous = NSButton(image: NSImage(systemSymbolName: "chevron.left", accessibilityDescription: "上个月")!,
                                target: self, action: #selector(previousMonth))
        previous.identifier = NSUserInterfaceItemIdentifier("range-month-previous")
        previous.toolTip = "上个月"
        nextButton.image = NSImage(systemSymbolName: "chevron.right", accessibilityDescription: "下个月")
        nextButton.target = self; nextButton.action = #selector(nextMonth)
        nextButton.identifier = NSUserInterfaceItemIdentifier("range-month-next")
        nextButton.toolTip = "下个月"
        let heading = NSStackView(views: [title, NSView(), previous, nextButton])
        heading.alignment = .centerY; heading.spacing = 8
        startField.stringValue = draft.startText; endField.stringValue = draft.endText
        let startCaption = NSTextField(labelWithString: "开始日期")
        for (column, caption, field, identifier) in [(startColumn, startCaption, startField, "range-start-text"),
                                                       (endColumn, endCaption, endField, "range-end-text")] {
            let label = caption.stringValue
            caption.font = .systemFont(ofSize: 12, weight: .medium); caption.textColor = AppPalette.muted
            field.identifier = NSUserInterfaceItemIdentifier(identifier)
            field.placeholderString = "yyyy-MM-dd"
            field.toolTip = "\(label)，格式：2026-10-01"
            field.setAccessibilityLabel(label)
            field.font = .monospacedDigitSystemFont(ofSize: 13, weight: .regular)
            field.bezelStyle = .roundedBezel
            field.delegate = self; field.target = self; field.action = #selector(textChanged)
            column.orientation = .vertical; column.alignment = .leading; column.spacing = 3
            column.addArrangedSubview(caption); column.addArrangedSubview(field)
            field.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        }
        let fields = NSStackView(views: [startColumn, endColumn])
        fields.distribution = .fillEqually; fields.alignment = .top; fields.spacing = 16
        for monthView in months {
            monthView.calendar = calendar
            monthView.onSelect = { [weak self] date in self?.select(date) }
        }
        let calendars = NSStackView(views: months)
        calendars.distribution = .fillEqually; calendars.spacing = 16
        status.identifier = NSUserInterfaceItemIdentifier("range-validation")
        status.font = .systemFont(ofSize: 11); status.textColor = .systemRed
        dayCount.identifier = NSUserInterfaceItemIdentifier("range-day-count")
        dayCount.font = .systemFont(ofSize: 12); dayCount.textColor = AppPalette.muted
        let cancel = AppButton(title: "取消", target: self, action: #selector(cancel))
        cancel.keyEquivalent = "\u{1b}"
        applyButton.identifier = NSUserInterfaceItemIdentifier("range-apply")
        applyButton.appearanceRole = .primary
        applyButton.target = self; applyButton.action = #selector(apply); applyButton.keyEquivalent = "\r"
        let buttons = NSStackView(views: [dayCount, NSView(), cancel, applyButton])
        buttons.spacing = 8
        let stack = NSStackView(views: [heading, fields, calendars, buttons])
        stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
            stack.topAnchor.constraint(equalTo: view.topAnchor, constant: 18),
            stack.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -18),
            heading.heightAnchor.constraint(equalToConstant: 26), fields.heightAnchor.constraint(equalToConstant: 58),
            calendars.heightAnchor.constraint(equalToConstant: 234), buttons.heightAnchor.constraint(equalToConstant: 28),
        ])
        for row in [heading, fields, calendars, buttons] {
            row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        updateMonths()
    }

    func controlTextDidChange(_ notification: Notification) { textChanged() }
    @objc private func textChanged() {
        guard startField.stringValue != draft.startText || endField.stringValue != draft.endText else { return }
        draft.updateText(start: startField.stringValue, end: endField.stringValue)
        updateDraftPresentation()
    }
    private func select(_ date: Date) {
        let wasEditing = startField.currentEditor() != nil || endField.currentEditor() != nil
        if wasEditing { view.window?.makeFirstResponder(nil) }
        draft.select(date)
        startField.stringValue = draft.startText; endField.stringValue = draft.endText
        updateDraftPresentation()
        if wasEditing && draft.awaitingEnd { view.window?.makeFirstResponder(endField) }
    }
    private func updateMonths() {
        for (index, monthView) in months.enumerated() {
            monthView.show(month: calendar.addingMonths(index, to: month))
        }
        nextButton.isEnabled = month < calendar.addingMonths(0, to: Date())
        updateDraftPresentation()
    }
    private func showSelection(through end: String) {
        for monthView in months { monthView.select(from: draft.startText, through: end) }
    }
    private func updateDraftPresentation() {
        endField.placeholderString = draft.awaitingEnd ? "选择结束日期" : "yyyy-MM-dd"
        endCaption.textColor = draft.awaitingEnd ? AppPalette.accent : AppPalette.muted
        startField.setAccessibilityHelp(startField.toolTip)
        endField.setAccessibilityHelp(draft.awaitingEnd ? "请选择或输入结束日期。" : endField.toolTip)
        do {
            let range = try draft.validatedRange(today: calendar.dateString(Date()))
            let start = try calendar.date(from: range.from), end = try calendar.date(from: range.through)
            let days = calendar.calendar.dateComponents([.day], from: start, to: end).day! + 1
            showSelection(through: range.through)
            dayCount.stringValue = "共 \(days) 天"
            status.isHidden = true
            applyButton.isEnabled = true
        } catch {
            showSelection(through: "")
            dayCount.stringValue = ""
            applyButton.isEnabled = false
            if draft.awaitingEnd { status.isHidden = true; return }
            let column: NSStackView
            switch error as? DateRangeDraft.ValidationError {
            case .invalidStart: column = startColumn; status.stringValue = "请输入有效日期，格式为 yyyy-MM-dd。"
            case .invalidEnd: column = endColumn; status.stringValue = "请输入有效日期，格式为 yyyy-MM-dd。"
            case .reversed: column = startColumn; status.stringValue = "开始日期不能晚于结束日期。"
            case .future: column = endColumn; status.stringValue = "结束日期不能晚于今天。"
            default: column = endColumn; status.stringValue = "请选择有效的日期范围。"
            }
            if !column.arrangedSubviews.contains(status) {
                for oldColumn in [startColumn, endColumn] where oldColumn.arrangedSubviews.contains(status) {
                    oldColumn.removeArrangedSubview(status)
                }
                status.removeFromSuperview()
                column.addArrangedSubview(status)
            }
            status.isHidden = false
            (column === startColumn ? startField : endField).setAccessibilityHelp(status.stringValue)
        }
    }
    @objc private func previousMonth() { month = calendar.addingMonths(-1, to: month); updateMonths() }
    @objc private func nextMonth() {
        guard nextButton.isEnabled else { return }
        month = calendar.addingMonths(1, to: month); updateMonths()
    }
    @objc private func cancel() { onCancel() }
    @objc private func apply() {
        draft.updateText(start: startField.stringValue, end: endField.stringValue)
        guard let range = try? draft.validatedRange(today: calendar.dateString(Date())) else { updateDraftPresentation(); return }
        onApply(range)
    }
}

@MainActor
private final class RangeMonthView: NSView {
    var calendar = LocalDayCalendar()
    var onSelect: ((Date) -> Void)?
    private var buttons: [NSButton] = []
    private var start = ""
    private var end = ""
    private var stack: NSStackView?

    func show(month: Date) {
        stack?.removeFromSuperview(); buttons = []
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy 年 M 月"; formatter.timeZone = calendar.calendar.timeZone
        let title = NSTextField(labelWithString: formatter.string(from: month))
        title.font = .systemFont(ofSize: 13, weight: .semibold); title.alignment = .center
        let weekdays = NSStackView(views: ["一", "二", "三", "四", "五", "六", "日"].map {
            let label = NSTextField(labelWithString: $0)
            label.alignment = .center; label.font = .systemFont(ofSize: 11); label.textColor = AppPalette.muted
            return label
        })
        weekdays.distribution = .fillEqually; weekdays.spacing = 3
        let first = calendar.addingMonths(0, to: month)
        let count = calendar.calendar.range(of: .day, in: .month, for: first)!.count
        let offset = (calendar.calendar.component(.weekday, from: first) + 5) % 7
        let today = calendar.dateString(Date())
        var rows: [NSView] = [title, weekdays]
        for row in 0..<6 {
            let cells: [NSView] = (0..<7).map { column in
                let day = row * 7 + column - offset + 1
                guard (1...count).contains(day) else { return NSView() }
                let date = calendar.dateString(calendar.addingDays(day - 1, to: first))
                let button = AppButton(title: "\(day)", target: self, action: #selector(selectDate(_:)))
                button.identifier = NSUserInterfaceItemIdentifier("range-day-" + date)
                button.toolTip = date + (date == today ? " · 今天" : date > today ? " · 未来日期不可选择" : "")
                button.setAccessibilityLabel(button.toolTip)
                button.font = .monospacedDigitSystemFont(ofSize: 12, weight: date == today ? .semibold : .regular)
                button.isBordered = false; button.bezelStyle = .regularSquare
                button.isEnabled = date <= today
                button.wantsLayer = true; button.layer?.cornerRadius = 5
                buttons.append(button)
                return button
            }
            let line = NSStackView(views: cells)
            line.distribution = .fillEqually; line.spacing = 3
            line.heightAnchor.constraint(equalToConstant: 28).isActive = true
            for cell in cells { cell.heightAnchor.constraint(equalTo: line.heightAnchor).isActive = true }
            rows.append(line)
        }
        let vertical = NSStackView(views: rows)
        vertical.orientation = .vertical; vertical.alignment = .leading; vertical.spacing = 4
        vertical.translatesAutoresizingMaskIntoConstraints = false
        addSubview(vertical)
        NSLayoutConstraint.activate([
            vertical.leadingAnchor.constraint(equalTo: leadingAnchor), vertical.trailingAnchor.constraint(equalTo: trailingAnchor),
            vertical.topAnchor.constraint(equalTo: topAnchor), vertical.bottomAnchor.constraint(equalTo: bottomAnchor),
            title.heightAnchor.constraint(equalToConstant: 20), weekdays.heightAnchor.constraint(equalToConstant: 18),
        ])
        for row in rows { row.widthAnchor.constraint(equalTo: vertical.widthAnchor).isActive = true }
        stack = vertical
        updateSelection()
    }

    func select(from start: String, through end: String) {
        self.start = start.trimmingCharacters(in: .whitespacesAndNewlines)
        self.end = end.trimmingCharacters(in: .whitespacesAndNewlines)
        updateSelection()
    }
    private func updateSelection() {
        for button in buttons {
            let date = String((button.identifier?.rawValue ?? "").dropFirst("range-day-".count))
            let endpoint = button.isEnabled && (date == start || date == end)
            let inside = button.isEnabled && !end.isEmpty && date >= start && date <= end
            effectiveAppearance.performAsCurrentDrawingAppearance {
                button.layer?.backgroundColor = (endpoint ? AppPalette.accent
                    : inside ? AppPalette.selection : NSColor.clear).cgColor
            }
            button.contentTintColor = endpoint ? AppPalette.content : button.isEnabled ? AppPalette.text : AppPalette.muted.withAlphaComponent(0.6)
            let marker = start == end ? "开始和结束日期" : date == start ? "开始日期" : "结束日期"
            button.setAccessibilityValue(endpoint ? marker : inside ? "范围内" : "")
        }
    }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); updateSelection() }
    @objc private func selectDate(_ button: NSButton) {
        guard button.isEnabled, let identifier = button.identifier?.rawValue,
              let date = try? calendar.date(from: String(identifier.dropFirst("range-day-".count))) else { return }
        onSelect?(date)
    }
}
