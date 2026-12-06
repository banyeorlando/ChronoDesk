import AppKit
import ChronoDeskCore

@MainActor
final class MonthlyTrendsWindowController: NSWindowController {
    private let controller: MonthlyTrendsViewController
    init(dashboard: DashboardService, settingsRepository: SettingsRepository,
         onDataChanged: (() -> Void)? = nil, onMonth: @escaping (Date) -> Void) {
        controller = MonthlyTrendsViewController(dashboard: dashboard, repository: settingsRepository,
                                                onDataChanged: onDataChanged, onMonth: onMonth)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 540),
                              styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        window.title = "月度趋势 · ChronoDesk"
        window.minSize = NSSize(width: 550, height: 480)
        window.contentViewController = controller
        window.isReleasedWhenClosed = false
        window.center()
        window.setFrameAutosaveName("ChronoDesk.MonthlyTrends")
        super.init(window: window)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func refresh() { controller.refresh() }
}

@MainActor
final class MonthlyTrendsViewController: NSViewController {
    private let dashboard: DashboardService
    private let repository: SettingsRepository
    private let onMonth: (Date) -> Void
    private let onDataChanged: (() -> Void)?
    private let embedded: Bool
    private let rows = NSStackView()
    private let scroll = NSScrollView()
    private let document = MonthlyTrendsDocumentView()
    private let headingLabel = AppTypography.pageTitle("每月日均工时")
    private let note = NSTextField(wrappingLabelWithString: "")
    private let status = NSTextField(wrappingLabelWithString: "")
    private let range = AppSegmentedControl(labels: ["近 6 个月", "近 12 个月"], trackingMode: .selectOne, target: nil, action: nil)
    private let monthlyBasis = AppSegmentedControl(labels: ["自然月", "考勤周期"], trackingMode: .selectOne, target: nil, action: nil)
    private let statisticsHelp = InfoButton()
    private var trends: [MonthlyTrend] = []
    private var monthRows: [MonthlyTrendRow] = []
    private var loadedBasis = MonthlyBasis.calendarMonth

    init(dashboard: DashboardService, repository: SettingsRepository, embedded: Bool = false,
         onDataChanged: (() -> Void)? = nil, onMonth: @escaping (Date) -> Void) {
        self.dashboard = dashboard
        self.repository = repository
        self.embedded = embedded
        self.onDataChanged = onDataChanged
        self.onMonth = onMonth
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func loadView() {
        view = AppSurfaceView()
        view.identifier = NSUserInterfaceItemIdentifier("monthly-trends-page")
        range.selectedSegment = 0; range.target = self; range.action = #selector(reload)
        range.identifier = NSUserInterfaceItemIdentifier("monthly-trends-range")
        range.font = .systemFont(ofSize: 12); range.setAccessibilityLabel("趋势范围")
        monthlyBasis.target = self; monthlyBasis.action = #selector(changeMonthlyBasis)
        monthlyBasis.identifier = NSUserInterfaceItemIdentifier("monthly-trends-basis")
        monthlyBasis.font = .systemFont(ofSize: 12); monthlyBasis.setAccessibilityLabel("月统计口径")
        note.textColor = AppPalette.muted; note.font = .systemFont(ofSize: 12)
        status.textColor = AppPalette.muted
        statisticsHelp.contentTintColor = AppPalette.accent
        status.identifier = NSUserInterfaceItemIdentifier("monthly-trends-status")
        status.font = .systemFont(ofSize: 12)
        let retry = AppButton(title: "刷新", target: self, action: #selector(reload))
        retry.identifier = NSUserInterfaceItemIdentifier("monthly-trends-refresh")
        retry.bezelStyle = .rounded
        retry.controlSize = .small
        retry.contentTintColor = AppPalette.text
        let heading = NSStackView(views: [headingLabel, NSView(), note, retry])
        heading.alignment = .centerY; heading.spacing = 12
        let toolbar = NSStackView(views: [range, monthlyBasis, NSView(), statisticsHelp])
        toolbar.alignment = .centerY; toolbar.spacing = 12
        rows.orientation = .vertical; rows.alignment = .leading; rows.spacing = 0
        rows.translatesAutoresizingMaskIntoConstraints = false
        document.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(rows)
        scroll.documentView = document
        scroll.identifier = NSUserInterfaceItemIdentifier("monthly-trends-scroll")
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.drawsBackground = false
        NSLayoutConstraint.activate([
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            rows.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            rows.trailingAnchor.constraint(equalTo: document.trailingAnchor),
            rows.topAnchor.constraint(equalTo: document.topAnchor),
            rows.bottomAnchor.constraint(equalTo: document.bottomAnchor),
        ])
        let columns = MonthlyTrendRow.makeColumnHeader()
        let table = NSStackView(views: [columns, scroll])
        table.orientation = .vertical; table.alignment = .leading; table.spacing = 0
        columns.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor).isActive = true
        scroll.widthAnchor.constraint(equalTo: table.widthAnchor).isActive = true
        let chart = AppCardView(table, insets: NSEdgeInsets(top: 4, left: 8, bottom: 4, right: 8))
        let stack = NSStackView(views: [heading, toolbar, chart, status])
        stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 16
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        let inset: CGFloat = embedded ? 0 : 24
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: inset),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -inset),
            stack.topAnchor.constraint(equalTo: view.topAnchor, constant: inset),
            stack.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -inset),
            heading.widthAnchor.constraint(equalTo: stack.widthAnchor),
            toolbar.widthAnchor.constraint(equalTo: stack.widthAnchor),
            toolbar.heightAnchor.constraint(equalToConstant: 30),
            chart.widthAnchor.constraint(equalTo: stack.widthAnchor),
            scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 150),
            status.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])
        chart.setContentHuggingPriority(.defaultLow, for: .vertical)
        scroll.setContentHuggingPriority(.defaultLow, for: .vertical)
        status.isHidden = true
    }
    override func viewDidAppear() { super.viewDidAppear(); refresh() }
    @objc private func reload() { refresh() }

    func refresh(now: Date = Date()) {
        _ = view
        do {
            let settings = try repository.load()
            let updated = try dashboard.monthlyTrend(count: range.selectedSegment == 0 ? 6 : 12, now: now,
                                                    includeToday: settings.includeTodayInAverage, basis: settings.monthlyBasis)
            if updated.map(\.month) != trends.map(\.month) { buildRows(updated) }
            trends = updated
            let maxHours = max(8, trends.map { $0.summary.averageDuration / 3600 }.max() ?? 8)
            let attendance = settings.monthlyBasis == .attendance
            loadedBasis = settings.monthlyBasis
            monthlyBasis.selectedSegment = attendance ? 1 : 0
            headingLabel.stringValue = attendance ? "考勤日均工时" : "每月日均工时"
            range.setLabel(attendance ? "近 6 期" : "近 6 个月", forSegment: 0)
            range.setLabel(attendance ? "近 12 期" : "近 12 个月", forSegment: 1)
            let rule = attendance ? "考勤周期：上月 20 日至本月 19 日，按结束月份归属。\n" : ""
            note.stringValue = settings.includeTodayInAverage ? "含今天" : "不含今天"
            statisticsHelp.infoText = "\(rule)按有正工时的日期计算日均，排除未确认周末、已删除和未来日期。工时包含中间休息。"
            for (row, trend) in zip(monthRows, trends) {
                let period = dashboard.calendar.monthlyRange(containing: trend.anchor, basis: settings.monthlyBasis)
                row.update(trend, basis: settings.monthlyBasis, maxHours: maxHours)
                row.toolTip = "\(period.from) — \(period.to)" + (trend.isCurrentMonth ? " · 当前周期未结束" : "")
            }
            status.stringValue = trends.allSatisfy { $0.summary.days == 0 } ? "暂无记录" : ""
            status.isHidden = status.stringValue.isEmpty
        } catch {
            trends = []; buildRows([])
            note.stringValue = ""
            statisticsHelp.infoText = "趋势数据暂时不可用，请刷新后查看统计口径。"
            status.stringValue = "读取失败：\(error.localizedDescription)。可点击刷新重试。"
            status.isHidden = false
        }
    }
    private func buildRows(_ months: [MonthlyTrend]) {
        let focused = (view.window?.firstResponder as? MonthlyTrendRow)?.identifier
        rows.arrangedSubviews.forEach { rows.removeArrangedSubview($0); $0.removeFromSuperview() }
        monthRows = months.enumerated().map { index, trend in
            if index > 0 {
                let line = MonthlyTrendSeparatorView()
                rows.addArrangedSubview(line)
                line.widthAnchor.constraint(equalTo: rows.widthAnchor).isActive = true
                line.heightAnchor.constraint(equalToConstant: 1).isActive = true
            }
            let row = MonthlyTrendRow(frame: .zero)
            row.target = self; row.action = #selector(openMonth(_:)); row.tag = index
            row.identifier = NSUserInterfaceItemIdentifier("trend-month-" + trend.month)
            rows.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: rows.widthAnchor).isActive = true
            row.heightAnchor.constraint(equalToConstant: 46).isActive = true
            return row
        }
        if let focused, let row = monthRows.first(where: { $0.identifier == focused }) { view.window?.makeFirstResponder(row) }
    }
    @objc private func changeMonthlyBasis() {
        let basis: MonthlyBasis = monthlyBasis.selectedSegment == 1 ? .attendance : .calendarMonth
        do {
            var settings = try repository.load()
            settings.monthlyBasis = basis
            try repository.save(settings)
            refresh()
            onDataChanged?()
        } catch {
            monthlyBasis.selectedSegment = loadedBasis == .attendance ? 1 : 0
            status.stringValue = "统计口径保存失败：\(error.localizedDescription)"
            status.isHidden = false
        }
    }
    @objc private func openMonth(_ sender: NSButton) {
        guard trends.indices.contains(sender.tag) else { return }
        onMonth(trends[sender.tag].anchor)
    }
}

@MainActor
private final class MonthlyTrendsDocumentView: NSView {
    override var isFlipped: Bool { true }
}

@MainActor
private final class MonthlyTrendRow: NSButton {
    private static let monthWidth: CGFloat = 104
    private static let valueWidth: CGFloat = 83
    private static let daysWidth: CGFloat = 54
    private static let arrowWidth: CGFloat = 10
    private let month = NSTextField(labelWithString: "")
    private let bar = MonthlyTrendBarView()
    private let value = NSTextField(labelWithString: "")
    private let days = NSTextField(labelWithString: "")
    private var hovered = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        title = ""; isBordered = false; focusRingType = .exterior
        month.font = .monospacedDigitSystemFont(ofSize: 13, weight: .medium); month.textColor = AppPalette.text
        value.font = .monospacedDigitSystemFont(ofSize: 13, weight: .medium); value.alignment = .right
        days.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular); days.textColor = AppPalette.muted; days.alignment = .right
        let arrow = NSImageView()
        arrow.image = NSImage(systemSymbolName: "chevron.right", accessibilityDescription: nil)
        arrow.contentTintColor = AppPalette.muted
        let content = NSStackView(views: [month, bar, value, days, arrow])
        content.spacing = 12; content.alignment = .centerY; content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8), content.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            content.centerYAnchor.constraint(equalTo: centerYAnchor), month.widthAnchor.constraint(equalToConstant: Self.monthWidth),
            bar.heightAnchor.constraint(equalToConstant: 8), value.widthAnchor.constraint(equalToConstant: Self.valueWidth),
            days.widthAnchor.constraint(equalToConstant: Self.daysWidth), arrow.widthAnchor.constraint(equalToConstant: Self.arrowWidth),
        ])
        setAccessibilityChildren([])
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.inVisibleRect, .activeInKeyWindow, .mouseEnteredAndExited], owner: self))
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    static func makeColumnHeader() -> NSStackView {
        func label(_ title: String, width: CGFloat, alignment: NSTextAlignment) -> NSTextField {
            let field = NSTextField(labelWithString: title)
            field.font = .systemFont(ofSize: 12, weight: .medium); field.textColor = AppPalette.muted
            field.alignment = alignment
            field.widthAnchor.constraint(equalToConstant: width).isActive = true
            return field
        }
        let arrowSpace = NSView()
        arrowSpace.widthAnchor.constraint(equalToConstant: arrowWidth).isActive = true
        let header = NSStackView(views: [label("月份", width: monthWidth, alignment: .left), NSView(),
            label("日均工时", width: valueWidth, alignment: .right),
            label("有效天数", width: daysWidth, alignment: .right), arrowSpace])
        header.edgeInsets = NSEdgeInsets(top: 6, left: 8, bottom: 6, right: 8)
        header.spacing = 12; header.alignment = .centerY
        return header
    }

    func update(_ trend: MonthlyTrend, basis: MonthlyBasis, maxHours: Double) {
        let average = trend.summary.days > 0 ? DurationText.string(trend.summary.averageDuration) : "—"
        month.stringValue = trend.month + (trend.isCurrentMonth ? (basis == .attendance ? " · 本期" : " · 本月") : "")
        value.stringValue = average; days.stringValue = "\(trend.summary.days) 天"
        bar.proportion = trend.summary.averageDuration / 3600 / maxHours
        setAccessibilityLabel("\(month.stringValue)，日均\(trend.summary.days > 0 ? average : "无记录")，有效记录 \(days.stringValue)")
    }
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }
    override func mouseEntered(with event: NSEvent) { hovered = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { hovered = false; needsDisplay = true }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 36 { performClick(nil) } else { super.keyDown(with: event) }
    }
    override func draw(_ dirtyRect: NSRect) {
        guard hovered || isHighlighted else { return }
        (isHighlighted ? AppPalette.selection : AppPalette.soft).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()
    }
    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() { NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill() }
}

@MainActor
private final class MonthlyTrendBarView: NSView {
    var proportion: Double = 0 { didSet { needsDisplay = true } }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let track = NSRect(x: 0, y: bounds.midY - 3, width: bounds.width, height: 6)
        AppPalette.soft.setFill()
        NSBezierPath(roundedRect: track, xRadius: 3, yRadius: 3).fill()
        guard proportion.isFinite, proportion > 0 else { return }
        let fill = NSRect(x: track.minX, y: track.minY, width: track.width * CGFloat(min(1, proportion)), height: track.height)
        AppPalette.accent.withAlphaComponent(0.65).setFill()
        NSBezierPath(roundedRect: fill, xRadius: 3, yRadius: 3).fill()
    }
}

@MainActor
private final class MonthlyTrendSeparatorView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        AppPalette.line.setFill()
        NSBezierPath(rect: bounds).fill()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}
