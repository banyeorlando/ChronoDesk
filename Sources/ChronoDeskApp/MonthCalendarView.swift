import AppKit
import ChronoDeskCore

@MainActor
final class MonthCalendarView: NSView {
    var stats: [DayStats] = [] { didSet { rebuild() } }
    var selectedDate: String? { didSet { updateSelection() } }
    var calendar = LocalDayCalendar()
    var onSelect: ((String) -> Void)?
    private var buttons: [NSButton] = []
    private var stack: NSStackView?

    private func rebuild() {
        let focused = window?.firstResponder as? NSButton
        let focusedDate = buttons.first(where: { $0 === focused })?.identifier
        stack?.removeFromSuperview()
        buttons = []
        let weekdays = ["周一", "周二", "周三", "周四", "周五", "周六", "周日"]
        let header = NSStackView(views: weekdays.map {
            let label = NSTextField(labelWithString: $0)
            label.alignment = .center
            label.font = .systemFont(ofSize: 12, weight: .medium)
            label.textColor = AppPalette.muted
            return label
        })
        header.distribution = .fillEqually
        var rows: [NSView] = [header]
        let offset = stats.first.flatMap { try? calendar.date(from: $0.date) }.map {
            (calendar.calendar.component(.weekday, from: $0) + 5) % 7
        } ?? 0
        let crossesMonths = stats.first?.date.prefix(7) != stats.last?.date.prefix(7)
        let count = max(1, Int(ceil(Double(stats.count + offset) / 7)))
        for row in 0..<count {
            var cells: [NSView] = []
            for column in 0..<7 {
                let index = row * 7 + column - offset
                guard stats.indices.contains(index) else { cells.append(NSView()); continue }
                let day = stats[index]
                let button = NSButton(title: "", target: self, action: #selector(selectDay(_:)))
                button.identifier = NSUserInterfaceItemIdentifier(day.date)
                button.tag = column
                button.bezelStyle = .regularSquare
                button.isBordered = false
                button.focusRingType = .exterior
                button.wantsLayer = true
                button.layer?.cornerRadius = 7
                button.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .regular)
                button.cell?.wraps = true
                button.cell?.isScrollable = false
                let today = day.date == calendar.dateString(Date())
                let future = day.date > calendar.dateString(Date())
                let marker = day.deleted ? "已删除" : day.edited ? "已调整" : day.ongoing ? "进行中" : ""
                let totalMinutes = day.workDuration.isFinite ? max(0, Int(day.workDuration / 60)) : 0
                let duration = future ? "" : day.deleted || totalMinutes == 0 ? "—"
                    : String(format: "%d:%02d", totalMinutes / 60, totalMinutes % 60)
                let compactMarker = day.deleted ? "删" : day.edited ? "调" : day.ongoing ? "…" : ""
                let dateLabel = crossesMonths ? String(day.date.suffix(5)).replacingOccurrences(of: "-", with: "/") : String(Int(day.date.suffix(2)) ?? 0)
                button.title = "\(dateLabel)\(today ? " · 今" : "")\n\(duration)\(compactMarker.isEmpty ? "" : " · \(compactMarker)")"
                let fullDuration = day.workDuration.isFinite ? DurationText.string(day.workDuration) : "—"
                let fullMarker = day.edited && day.ongoing ? "已调整 · 进行中" : marker
                button.toolTip = "\(day.date)\(today ? " · 今天" : "") · \(future ? "未来日期" : fullDuration)\(fullMarker.isEmpty ? "" : " · \(fullMarker)")"
                button.setAccessibilityLabel(button.toolTip)
                buttons.append(button)
                cells.append(button)
            }
            let line = NSStackView(views: cells)
            line.distribution = .fillEqually
            line.spacing = 4
            for cell in cells { cell.heightAnchor.constraint(equalTo: line.heightAnchor).isActive = true }
            rows.append(line)
        }
        let vertical = NSStackView(views: rows)
        vertical.orientation = .vertical
        vertical.distribution = .fill
        vertical.spacing = 3
        vertical.translatesAutoresizingMaskIntoConstraints = false
        addSubview(vertical)
        NSLayoutConstraint.activate([
            vertical.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            vertical.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            vertical.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            vertical.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
        ])
        for row in rows { row.widthAnchor.constraint(equalTo: vertical.widthAnchor).isActive = true }
        header.heightAnchor.constraint(equalToConstant: 20).isActive = true
        if let firstWeek = rows.dropFirst().first {
            for week in rows.dropFirst(2) { week.heightAnchor.constraint(equalTo: firstWeek.heightAnchor).isActive = true }
        }
        stack = vertical
        updateSelection()
        if let focusedDate, let replacement = buttons.first(where: { $0.identifier == focusedDate }) {
            window?.makeFirstResponder(replacement)
        }
        needsDisplay = true
    }

    private func updateSelection() {
        let today = calendar.dateString(Date())
        for button in buttons {
            let selected = button.identifier?.rawValue == selectedDate
            let date = button.identifier?.rawValue ?? ""
            let future = date > today
            let isToday = date == today
            let fill = selected ? AppPalette.selection : button.tag >= 5 ? AppPalette.soft : .clear
            effectiveAppearance.performAsCurrentDrawingAppearance {
                button.layer?.backgroundColor = fill.cgColor
                button.layer?.borderColor = AppPalette.accent.cgColor
            }
            button.layer?.borderWidth = selected ? 1 : 0
            button.setAccessibilitySelected(selected)
            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = .center
            paragraph.lineBreakMode = .byWordWrapping
            let title = NSMutableAttributedString(string: button.title, attributes: [
                .font: button.font ?? NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .regular),
                .foregroundColor: future || button.title.hasSuffix("—") ? AppPalette.muted : AppPalette.text,
                .paragraphStyle: paragraph,
            ])
            let firstLine = (button.title as NSString).range(of: "\n")
            if firstLine.location != NSNotFound, isToday || selected {
                title.addAttributes([.foregroundColor: AppPalette.accent, .font: NSFont.systemFont(ofSize: 12, weight: .semibold)],
                                    range: NSRange(location: 0, length: firstLine.location))
            }
            button.contentTintColor = nil
            button.attributedTitle = title
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateSelection()
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let stack else { return }
        AppPalette.line.setStroke()
        for row in stack.arrangedSubviews.dropFirst() {
            let rect = convert(row.bounds, from: row)
            let separator = NSBezierPath()
            separator.move(to: NSPoint(x: 8, y: rect.maxY + 2))
            separator.line(to: NSPoint(x: bounds.maxX - 8, y: rect.maxY + 2))
            separator.lineWidth = 0.5
            separator.stroke()
        }
    }

    @objc private func selectDay(_ button: NSButton) {
        guard let date = button.identifier?.rawValue else { return }
        onSelect?(date)
    }
}
