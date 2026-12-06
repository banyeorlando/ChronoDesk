import AppKit
import ChronoDeskCore

// NSAccessibilityElement's synchronous Objective-C callbacks have no actor annotation.
private func chartUI<Value: Sendable>(_ read: @MainActor () -> Value) -> Value {
    if Thread.isMainThread { return MainActor.assumeIsolated { read() } }
    return DispatchQueue.main.sync { read() }
}

/// The drawn charts share day selection, keyboard navigation and accessible date actions.
@MainActor
class WorkDayChartView: NSView {
    var stats: [DayStats] = [] {
        didSet {
            if let days = accessibleDays, !oldValue.elementsEqual(stats, by: { $0.date == $1.date }) {
                accessibleDays = makeDays(reusing: days)
                NSAccessibility.post(element: self, notification: .layoutChanged)
            }
            updateDataPresentation()
        }
    }
    var selectedDate: String? {
        didSet {
            guard selectedDate != oldValue else { return }
            needsDisplay = true
            if accessibleDays != nil { NSAccessibility.post(element: self, notification: .selectedChildrenChanged) }
        }
    }
    var onSelect: ((String) -> Void)?
    var navigatePeriod: ((Int) -> Void)?
    var calendar = LocalDayCalendar() { didSet { updateDataPresentation() } }
    private var accessibleDays: [ChartDayElement]?
    private var toolTipDays: [NSView.ToolTipTag: Int] = [:]

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setAccessibilityElement(true); setAccessibilityRole(.group)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    var dayViewport: NSRect { visibleRect }
    func dayFrame(at index: Int) -> NSRect { preconditionFailure("A chart must provide its date geometry") }
    func dayIndex(at point: NSPoint) -> Int? { preconditionFailure("A chart must provide date hit testing") }
    func dayStatus(_ day: DayStats, today: String) -> String {
        if day.deleted { return "已删除" }
        if day.date > today { return day.workConfirmation == .confirmed ? "未来日期 · 已确定工作" : "未来日期" }
        if day.workConfirmation == .required { return "无记录" }
        if day.edited {
            if day.ongoing { return "已调整 · 进行中" }
            return day.workDuration > 0 ? "已调整" : "已调整 · 无记录"
        }
        if day.ongoing { return "进行中" }
        if day.date == today && day.workDuration > 0 { return day.workConfirmation == .confirmed ? "已确定工作 · 已锁屏" : "已锁屏" }
        if day.workConfirmation == .confirmed { return day.workDuration > 0 ? "已确定工作" : "已确定工作 · 无记录" }
        return day.workDuration > 0 ? "" : "无记录"
    }
    func dayValue(_ day: DayStats) -> String {
        let today = calendar.dateString(Date())
        let status = dayStatus(day, today: today)
        guard !day.deleted, day.date <= today, day.workConfirmation != .required, day.workDuration > 0 else { return status }
        let duration = DurationText.string(day.workDuration)
        return status.isEmpty ? duration : "\(duration)，\(status)"
    }

    func updateDataPresentation() {
        needsDisplay = true
        rebuildToolTips()
    }
    override func updateTrackingAreas() { super.updateTrackingAreas(); rebuildToolTips() }
    private func rebuildToolTips() {
        removeAllToolTips(); toolTipDays.removeAll(keepingCapacity: true)
        guard bounds.width > 0 else { return }
        for index in stats.indices {
            let rect = dayFrame(at: index)
            if !rect.isEmpty { toolTipDays[addToolTip(rect, owner: self, userData: nil)] = index }
        }
    }
    @objc func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData: UnsafeMutableRawPointer?) -> String {
        guard let index = toolTipDays[tag], stats.indices.contains(index), dayViewport.contains(point) else { return "" }
        let day = stats[index]
        return "\(day.date)：\(dayValue(day))"
    }
    fileprivate func select(_ index: Int) {
        guard stats.indices.contains(index) else { return }
        let date = stats[index].date
        if selectedDate == date { revealDay(at: index) }
        selectedDate = date
        onSelect?(date)
    }
    func revealDay(at index: Int) {
        var rect = dayFrame(at: index)
        let header = max(0, dayViewport.minY - visibleRect.minY)
        rect.origin.y -= header; rect.size.height += header
        scrollToVisible(rect)
    }
    override func mouseDown(with event: NSEvent) {
        guard let index = dayIndex(at: convert(event.locationInWindow, from: nil)) else { return }
        window?.makeFirstResponder(self); select(index)
    }
    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 123: navigatePeriod?(-1)
        case 124: navigatePeriod?(1)
        case 125, 126:
            guard !stats.isEmpty else { return }
            let index = stats.firstIndex { $0.date == selectedDate } ?? 0
            select(min(max(0, index + (event.keyCode == 125 ? 1 : -1)), stats.count - 1))
        case 36, 49:
            if let index = stats.firstIndex(where: { $0.date == selectedDate }) { select(index) }
        default: super.keyDown(with: event)
        }
    }
    private func makeDays(reusing previous: [ChartDayElement]) -> [ChartDayElement] {
        let byDate = Dictionary(uniqueKeysWithValues: previous.map { ($0.date, $0) })
        return stats.enumerated().map { index, day in
            let element = byDate[day.date] ?? ChartDayElement(chart: self, date: day.date)
            element.index = index
            return element
        }
    }
    private var dayElements: [ChartDayElement] {
        if let accessibleDays { return accessibleDays }
        let result = makeDays(reusing: [])
        accessibleDays = result
        return result
    }
    override func accessibilityChildren() -> [Any]? { dayElements }
    override func accessibilityVisibleChildren() -> [Any]? {
        dayElements.filter { dayFrame(at: $0.index).intersects(dayViewport) }
    }
    override func accessibilitySelectedChildren() -> [Any]? { dayElements.filter { $0.date == selectedDate } }
    override func accessibilityHitTest(_ point: NSPoint) -> Any? {
        let day: ChartDayElement? = chartUI {
            guard let window, let index = dayIndex(at: convert(window.convertPoint(fromScreen: point), from: nil)) else { return nil }
            return dayElements[index]
        }
        return day ?? super.accessibilityHitTest(point)
    }
}

// AppKit returns this reference from hit testing. Mutable chart state is only read or changed on the main actor.
@MainActor
private final class ChartDayElement: NSAccessibilityElement, @unchecked Sendable {
    weak var chart: WorkDayChartView?
    let date: String
    var index = 0

    init(chart: WorkDayChartView, date: String) {
        self.chart = chart; self.date = date
        super.init()
        setAccessibilityParent(chart); setAccessibilityRole(.button)
        setAccessibilityLabel(date); setAccessibilityIdentifier(date)
    }
    private var currentChart: WorkDayChartView? {
        guard let chart, chart.stats.indices.contains(index), chart.stats[index].date == date,
              !chart.isHiddenOrHasHiddenAncestor else { return nil }
        return chart
    }
    override func accessibilityValue() -> Any? {
        chartUI { () -> String? in
            guard let chart = currentChart else { return nil }
            return chart.dayValue(chart.stats[index])
        }
    }
    override func isAccessibilitySelected() -> Bool { chartUI { currentChart?.selectedDate == date } }
    override func setAccessibilityFocused(_ focused: Bool) {
        super.setAccessibilityFocused(focused)
        if focused { chartUI { currentChart?.revealDay(at: index) } }
    }
    override func accessibilityFrame() -> NSRect {
        chartUI {
            guard let chart = currentChart, let window = chart.window else { return .zero }
            let visible = chart.dayFrame(at: index).intersection(chart.dayViewport)
            return visible.isEmpty ? .zero : window.convertToScreen(chart.convert(visible, to: nil))
        }
    }
    override func accessibilityPerformPress() -> Bool {
        chartUI {
            guard let chart = currentChart else { return false }
            chart.select(index)
            return true
        }
    }
}
