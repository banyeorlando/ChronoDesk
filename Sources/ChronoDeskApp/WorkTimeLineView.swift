import AppKit
import ChronoDeskCore

/// Draws each work span against the period's shared local clock axis.
@MainActor
final class WorkTimeLineView: WorkDayChartView {
    override var selectedDate: String? {
        didSet {
            if oldValue != selectedDate, let index = stats.firstIndex(where: { $0.date == selectedDate }) { revealDay(at: index) }
        }
    }

    static let minimumReadableWidth: CGFloat = 380
    private let headerHeight: CGFloat = 40
    private let rowHeight: CGFloat = 54
    private var axis = WorkTimeAxis(stats: [], today: "", calendar: LocalDayCalendar())

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: preferredContentHeight)
    }

    var preferredContentHeight: CGFloat {
        max(240, headerHeight + CGFloat(stats.count) * rowHeight + 8)
    }

    private var plot: NSRect {
        let leading: CGFloat = bounds.width < 500 ? 86 : 96
        return NSRect(x: leading, y: headerHeight, width: max(0, bounds.width - leading - 86),
                      height: max(0, CGFloat(stats.count) * rowHeight))
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        NotificationCenter.default.removeObserver(self, name: NSView.boundsDidChangeNotification, object: nil)
        if let clip = enclosingScrollView?.contentView {
            clip.postsBoundsChangedNotifications = true
            NotificationCenter.default.addObserver(self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification, object: clip)
        }
    }

    @objc private func scrolled() { needsDisplay = true }

    override var dayViewport: NSRect {
        NSRect(x: visibleRect.minX, y: visibleRect.minY + headerHeight, width: visibleRect.width,
               height: max(0, visibleRect.height - headerHeight))
    }
    override func dayIndex(at point: NSPoint) -> Int? {
        guard dayViewport.contains(point) else { return nil }
        let index = Int((point.y - headerHeight) / rowHeight)
        return stats.indices.contains(index) ? index : nil
    }

    override func dayFrame(at index: Int) -> NSRect {
        NSRect(x: 8, y: headerHeight + CGFloat(index) * rowHeight,
               width: max(0, bounds.width - 16), height: rowHeight)
    }

    override func updateDataPresentation() {
        axis = WorkTimeAxis(stats: stats, today: calendar.dateString(Date()), calendar: calendar)
        invalidateIntrinsicContentSize()
        super.updateDataPresentation()
    }
    override func accessibilityLabel() -> String? { "每日时段" }
    override func accessibilityValue() -> Any? { stats.isEmpty ? "暂无可显示数据" : nil }

    private func timeText(_ value: Date?, day: DayStats) -> String {
        guard let value else { return "—" }
        if let interval = try? calendar.dayInterval(for: day.date), value >= interval.end { return "24:00" }
        let formatter = DateFormatter()
        formatter.timeZone = calendar.calendar.timeZone
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: value)
    }

    override func dayValue(_ day: DayStats) -> String {
        let today = calendar.dateString(Date())
        let status = dayStatus(day, today: today)
        guard !day.deleted, day.date <= today, day.workConfirmation != .required, day.workDuration > 0,
              let first = day.firstUnlock, let last = day.lastLock else { return status.isEmpty ? "无记录" : status }
        let span = "\(timeText(first, day: day)) — \(day.ongoing ? "截至 " : "")\(timeText(last, day: day))，工时 \(DurationText.string(day.workDuration))"
        return status.isEmpty ? span : "\(span)，\(status)"
    }

    private func fraction(_ value: Date, day: DayStats) -> CGFloat? {
        axis.fraction(at: value, on: day.date, calendar: calendar).map { CGFloat($0) }
    }

    private func tickX(_ hour: Int) -> CGFloat {
        plot.minX + plot.width * CGFloat(hour - axis.startHour) / CGFloat(24 - axis.startHour)
    }

    private func drawLabel(_ text: String, at point: NSPoint, font: NSFont,
                           color: NSColor? = nil, alignedRight: Bool = false, centered: Bool = false) {
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color ?? AppPalette.muted]
        let string = text as NSString
        let size = string.size(withAttributes: attributes)
        let x = point.x - (alignedRight ? size.width : centered ? size.width / 2 : 0)
        string.draw(at: NSPoint(x: x, y: point.y), withAttributes: attributes)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let labelFont = NSFont.systemFont(ofSize: 11)
        guard !stats.isEmpty, plot.width > 0 else {
            drawLabel("暂无可显示数据", at: NSPoint(x: bounds.midX, y: bounds.midY),
                      font: .systemFont(ofSize: 12), centered: true)
            return
        }

        let tickStep = plot.width / CGFloat(max(1, axis.ticks.count - 1)) < 38 ? 2 : 1
        let ticks = axis.ticks.enumerated().filter { $0.offset % tickStep == 0 || $0.element == 24 }.map(\.element)

        let today = calendar.dateString(Date())
        for (index, day) in stats.enumerated() {
            let row = dayFrame(at: index)
            guard row.intersects(dirtyRect) else { continue }
            let selected = day.date == selectedDate
            let future = day.date > today
            if (try? calendar.isWeekend(day.date)) == true {
                AppPalette.accent.withAlphaComponent(0.04).setFill()
                NSBezierPath(roundedRect: row.insetBy(dx: 0, dy: 2), xRadius: 6, yRadius: 6).fill()
            }
            if selected {
                AppPalette.selection.setFill()
                NSBezierPath(roundedRect: row.insetBy(dx: 0, dy: 2), xRadius: 6, yRadius: 6).fill()
            }
            AppPalette.line.setStroke()
            let separator = NSBezierPath()
            separator.move(to: NSPoint(x: row.minX, y: row.minY))
            separator.line(to: NSPoint(x: row.maxX, y: row.minY))
            separator.lineWidth = 0.5
            separator.stroke()

            let weekday: String
            if let date = try? calendar.date(from: day.date) {
                let values = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"]
                weekday = values[calendar.calendar.component(.weekday, from: date) - 1]
            } else { weekday = "" }
            let dateLabel = String(day.date.suffix(5)).replacingOccurrences(of: "-", with: "/") + " " + weekday
            let primaryColor = future ? AppPalette.muted.withAlphaComponent(0.6) : day.date == today ? AppPalette.accent : AppPalette.text
            let state = dayStatus(day, today: today)
            var caption = day.date == today ? "今天" : ""

            for hour in ticks {
                let x = tickX(hour)
                AppPalette.line.withAlphaComponent(0.8).setStroke()
                let grid = NSBezierPath()
                grid.move(to: NSPoint(x: x, y: row.minY + 11))
                grid.line(to: NSPoint(x: x, y: row.maxY - 10))
                grid.lineWidth = 0.5
                grid.stroke()
            }

            if !day.deleted, !future, day.workConfirmation != .required, day.workDuration.isFinite, day.workDuration > 0,
               let first = day.firstUnlock, let last = day.lastLock, last > first,
               let from = fraction(first, day: day), let through = fraction(last, day: day) {
                var badge = state
                if day.edited { badge = "已调整" } else if day.date == today && !day.ongoing { badge = "已锁屏" }
                caption = [caption, badge].filter { !$0.isEmpty }.joined(separator: " · ")
                let span = NSRect(x: plot.minX + from * plot.width, y: row.minY + 17,
                                  width: max(2, (through - from) * plot.width), height: 12)
                AppPalette.accent.withAlphaComponent(selected || day.ongoing ? 1 : 0.52).setFill()
                NSBezierPath(roundedRect: span, xRadius: 4, yRadius: 4).fill()
                if day.ongoing {
                    AppPalette.accent.setFill()
                    NSBezierPath(ovalIn: NSRect(x: span.maxX - 3, y: span.midY - 3, width: 6, height: 6)).fill()
                }
                let startText = timeText(first, day: day)
                let endText = (day.ongoing ? "截至 " : "") + timeText(last, day: day)
                let timeFont = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular)
                let labelsWidth = ((startText + "  " + endText) as NSString).size(withAttributes: [.font: timeFont]).width
                if span.width >= labelsWidth {
                    drawLabel(startText, at: NSPoint(x: span.minX, y: row.minY + 35), font: timeFont)
                    drawLabel(endText, at: NSPoint(x: span.maxX, y: row.minY + 35), font: timeFont, alignedRight: true)
                } else {
                    let text = startText + " → " + endText
                    let width = (text as NSString).size(withAttributes: [.font: timeFont]).width
                    let center = min(plot.maxX - width / 2, max(plot.minX + width / 2, span.midX))
                    drawLabel(text, at: NSPoint(x: center, y: row.minY + 35), font: timeFont, centered: true)
                }
            } else {
                drawLabel(state.isEmpty ? "无记录" : state,
                          at: NSPoint(x: plot.minX + 8, y: row.minY + 17), font: labelFont,
                          color: future ? AppPalette.muted.withAlphaComponent(0.6) : AppPalette.muted)
            }
            drawLabel(dateLabel, at: NSPoint(x: 14, y: caption.isEmpty ? row.midY - 7 : row.minY + 7),
                      font: .systemFont(ofSize: 11, weight: .medium), color: primaryColor)
            if !caption.isEmpty { drawLabel(caption, at: NSPoint(x: 14, y: row.minY + 26), font: labelFont) }
            drawLabel(!future && day.workDuration > 0 ? DurationText.string(day.workDuration) : "—",
                      at: NSPoint(x: bounds.maxX - 14, y: row.minY + 15),
                      font: .monospacedDigitSystemFont(ofSize: 12, weight: .medium),
                      color: day.deleted || future ? AppPalette.muted.withAlphaComponent(0.6) : AppPalette.text, alignedRight: true)
        }

        let header = NSRect(x: 0, y: visibleRect.minY, width: bounds.width, height: headerHeight)
        AppPalette.content.setFill()
        header.fill()
        drawLabel("日期", at: NSPoint(x: 14, y: header.minY + 12), font: labelFont)
        drawLabel("工时", at: NSPoint(x: bounds.maxX - 14, y: header.minY + 12), font: labelFont, alignedRight: true)
        for hour in ticks {
            drawLabel(String(format: "%02d:00", hour), at: NSPoint(x: tickX(hour), y: header.minY + 12), font: labelFont, centered: true)
        }
        AppPalette.line.setStroke()
        let border = NSBezierPath()
        border.move(to: NSPoint(x: 8, y: header.maxY))
        border.line(to: NSPoint(x: bounds.maxX - 8, y: header.maxY))
        border.lineWidth = 0.5
        border.stroke()
    }
}
