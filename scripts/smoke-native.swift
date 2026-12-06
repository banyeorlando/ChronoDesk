import AppKit
import ChronoDeskCore

/// An isolated native UI smoke run. Does not open the user's database or record system events.
@main
@MainActor
struct NativeSmoke {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Task { @MainActor in
            do { try await run(); print("Native UI smoke passed"); exit(0) }
            catch { fputs("Native UI smoke failed: \(error)\n", stderr); exit(1) }
        }
        app.run()
    }

    struct Failure: Error { let message: String }
    static func require(_ condition: Bool, _ message: String) throws {
        if !condition { throw Failure(message: message) }
    }
    static func allViews(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(allViews) }
    static func button(_ title: String, in view: NSView) throws -> NSButton {
        guard let button = allViews(view).compactMap({ $0 as? NSButton }).first(where: { $0.title == title }) else {
            throw Failure(message: "Missing button: \(title)")
        }
        return button
    }
    static func button(identifier: String, in view: NSView) throws -> NSButton {
        try allViews(view).compactMap { $0 as? NSButton }.first { $0.identifier?.rawValue == identifier }
            .unwrap("Missing button: \(identifier)")
    }
    static func pressChartDay(_ date: String, in chart: NSView, count: Int) throws -> NSAccessibilityElement {
        let days = chart.accessibilityChildren()?.compactMap { $0 as? NSAccessibilityElement } ?? []
        try require(days.count == count, "The chart must expose one actionable element per date")
        let day = try days.first { $0.accessibilityLabel() == date }.unwrap("Missing chart date \(date)")
        try require(day.accessibilityRole() == .button && day.isAccessibilitySelectorAllowed(#selector(NSAccessibilityButton.accessibilityPerformPress))
                    && !(day.accessibilityValue() as? String ?? "").isEmpty, "Each date must expose its data and press action")
        try require(day.accessibilityPerformPress() && day.isAccessibilitySelected(), "Pressing an accessible date must select it")
        chart.window?.contentView?.layoutSubtreeIfNeeded()
        let frame = day.accessibilityFrame()
        try require(!frame.isEmpty && chart.accessibilityHitTest(NSPoint(x: frame.midX, y: frame.midY)) as? NSAccessibilityElement === day,
                    "An activated date must be visible and hit-testable at its screen position")
        return day
    }
    static func settle() async throws { try await Task.sleep(for: .milliseconds(180)) }
    static func verifyExistingPalette() throws {
        let colors: [(NSColor, UInt32, UInt32)] = [
            (AppPalette.content, 0xffffff, 0x222329),
            (AppPalette.sidebar, 0xf4f5f8, 0x292a31),
            (AppPalette.text, 0x242630, 0xeeeef4),
            (AppPalette.muted, 0x7b7f8d, 0xa1a4b2),
            (AppPalette.accent, 0x5c68ce, 0xa4adff),
            (AppPalette.selection, 0xeff1ff, 0x35394e),
            (AppPalette.soft, 0xf7f8fb, 0x2b2d35),
            (AppPalette.line, 0xe9eaf0, 0x3a3c46),
            (AppPalette.green, 0x388b73, 0x7bcbb1),
        ]
        for name in [NSAppearance.Name.aqua, .darkAqua] {
            let appearance = try NSAppearance(named: name).unwrap("Missing appearance")
            for (color, light, dark) in colors {
                var components: [CGFloat] = []
                appearance.performAsCurrentDrawingAppearance {
                    if let rgb = color.usingColorSpace(.sRGB) {
                        components = [rgb.redComponent, rgb.greenComponent, rgb.blueComponent]
                    }
                }
                let value = name == .aqua ? light : dark
                let expected = [16, 8, 0].map { CGFloat((value >> $0) & 255) / 255 }
                try require(components.count == 3 && zip(components, expected).allSatisfy { abs($0 - $1) < 0.005 },
                            "Native surfaces must keep the existing palette in \(name.rawValue)")
            }
        }
    }
    static func textField(_ identifier: String, in view: NSView) throws -> NSTextField {
        try allViews(view).compactMap { $0 as? NSTextField }
            .first(where: { $0.identifier?.rawValue == identifier }).unwrap("Missing text field: \(identifier)")
    }
    static func verifySettingsForm(repository: SettingsRepository) throws {
        var actions: [String] = []
        let controller = SettingsWindowController(repository: repository, onBackup: { actions.append("backup") },
                                                  onRestore: { actions.append("restore") }, manageLoginItem: false)
        let window = try controller.window.unwrap("Missing settings window")
        controller.showWindow(nil)
        defer { controller.close() }
        let view = controller.settingsViewController.view
        let document = try (allViews(view).compactMap { $0 as? NSScrollView }.first?.documentView)
            .unwrap("Missing scrollable settings form")
        let controls = allViews(document)
        let title = try controls.compactMap { $0 as? NSTextField }.first { $0.stringValue == "设置" }.unwrap("Missing settings title")
        let trends = try button(identifier: "settings-monthly-trends", in: document)
        let notes = try button(identifier: "settings-release-notes", in: document)
        let version = try textField("settings-version", in: document)
        func frame(_ control: NSView) -> NSRect { document.convert(control.bounds, from: control) }
        for width in [1000, 560] {
            window.setContentSize(NSSize(width: width, height: 570))
            view.layoutSubtreeIfNeeded()
            try require(abs(view.bounds.width - CGFloat(width)) < 1, "The form must respect the chosen window width")
            let header = frame(title).union(frame(trends))
            try require(header.width <= 640 && abs(header.midX - document.bounds.midX) < 4,
                        "Settings must keep the form centered and readable when the window resizes")
            let buttonFrame = frame(notes), versionFrame = frame(version)
            try require(abs(buttonFrame.midY - versionFrame.midY) < 3 && (0...24).contains(buttonFrame.minX - versionFrame.maxX),
                        "Release notes must stay next to the installed version")
            for control in controls.compactMap({ $0 as? NSControl }) where !control.isHiddenOrHasHiddenAncestor {
                guard let id = control.identifier else { continue }
                let rect = frame(control)
                try require(rect.minX >= -1 && rect.maxX <= document.bounds.maxX + 1,
                            "Settings control must remain reachable without horizontal scrolling: \(id.rawValue)")
            }
        }
        try button(identifier: "settings-backup", in: document).performClick(nil)
        try button(identifier: "settings-restore", in: document).performClick(nil)
        try require(actions == ["backup", "restore"], "The data actions must reach their original callbacks")
    }
    static func chooseGoal(_ hours: Double, in popup: NSPopUpButton) throws {
        let item = try popup.itemArray.first(where: { ($0.representedObject as? Double) == hours })
            .unwrap("Missing goal option: \(hours)")
        popup.select(item)
        let action = try popup.action.unwrap("Missing goal action")
        NSApp.sendAction(action, to: popup.target, from: popup)
    }
    static func openGoalEditor(_ popup: NSPopUpButton, window: NSWindow) async throws -> NSWindow {
        let item = try popup.itemArray.first(where: { $0.title.contains("自定义…") })
            .unwrap("Missing custom goal option")
        popup.select(item)
        let action = try popup.action.unwrap("Missing custom goal action")
        NSApp.sendAction(action, to: popup.target, from: popup)
        try await settle()
        return try window.attachedSheet.unwrap("Custom goal editor must be a sheet")
    }
    static func setGoalFields(_ view: NSView, hours: String, minutes: String) throws {
        for (identifier, value) in [("goal-hours", hours), ("goal-minutes", minutes)] {
            let field = try textField(identifier, in: view)
            field.stringValue = value
            NotificationCenter.default.post(name: NSControl.textDidChangeNotification, object: field)
            if let action = field.action { NSApp.sendAction(action, to: field.target, from: field) }
        }
    }
    static func verifyGoalLayout(in content: NSView) throws {
        content.layoutSubtreeIfNeeded()
        let chart = try allViews(content).compactMap { $0 as? WorkBarChartView }.first.unwrap("Missing chart")
        let calendar = try allViews(content).compactMap { $0 as? MonthCalendarView }.first.unwrap("Missing calendar")
        let timelineScroll = try allViews(content).compactMap { $0 as? NSScrollView }
            .first { $0.identifier?.rawValue == "history-timeline-scroll" }.unwrap("Missing timeline scroll")
        let visible = [chart, calendar, timelineScroll].filter { !$0.isHiddenOrHasHiddenAncestor }
        if let card = allViews(content).first(where: { $0.identifier?.rawValue == "history-goal-surface" }),
           !card.isHiddenOrHasHiddenAncestor {
            try require(card.bounds.height <= 70, "The goal card must fit its goal rows")
        }
        try require(visible.count == 1, "Exactly one data presentation must be visible")
        for control in visible + [try textField("period-average", in: content)] {
            let rect = content.convert(control.bounds, from: control)
            try require(rect.width > 0 && rect.height >= 20 && content.bounds.insetBy(dx: -1, dy: -1).contains(rect),
                        "Data must remain inside the history window: \(rect)")
        }
        try require(visible[0].bounds.height >= 240, "Compact history must retain room for its primary data")
        if content.bounds.height >= 730 {
            if visible[0].bounds.height <= 300 {
                for item in allViews(content) where item.frame.height > 70 {
                    print("Layout \(type(of: item)) id=\(item.identifier?.rawValue ?? "-") frame=\(item.frame) bounds=\(item.bounds) hidden=\(item.isHiddenOrHasHiddenAncestor)")
                }
                if let window = content.window {
                    let directory = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "/tmp/chronodesk-native-smoke")
                    try capture(window, name: "layout-failure", directory: directory)
                }
            }
            try require(visible[0].bounds.height > 300, "The primary data must use available space: data=\(visible[0].bounds.height), goals=\(allViews(content).first { $0.identifier?.rawValue == "history-goals" }?.bounds.height ?? -1), surface=\(allViews(content).first { $0.identifier?.rawValue == "history-goal-surface" }?.bounds.height ?? -1), content=\(content.bounds.height)")
        }
        if let goals = allViews(content).first(where: { $0.identifier?.rawValue == "history-goals" }), !goals.isHidden {
            try require(goals.bounds.height <= 88, "Goal labels must not absorb the data area's available height")
        }
        try require(!allViews(content).compactMap { $0 as? NSPopUpButton }.contains { $0.identifier?.rawValue == "daily-goal" },
                    "Goal controls must stay in settings")
    }
    static func verifyIndependentPeriods(dashboard: DashboardService, settings: SettingsRepository,
                                         calendar: LocalDayCalendar, now: Date) throws {
        let controller = HistoryWindowController(dashboard: dashboard, settingsRepository: settings, onDataChanged: {})
        controller.showHistory()
        let today = calendar.dateString(now)
        let periods: [HistorySelection.Mode] = [.week, .month, .sevenDays, .thirtyDays, .customRange]
        var bookmarks: [(dates: [String], picker: String, day: String)] = []
        func controls(_ window: HistoryWindowController) throws -> (NSSegmentedControl, NSDatePicker, WorkBarChartView) {
            let views = allViews(try (window.window?.contentView).unwrap("Missing history content"))
            return (try views.compactMap { $0 as? NSSegmentedControl }.first { $0.label(forSegment: 0) == "周" }.unwrap("Missing periods"),
                    try views.compactMap { $0 as? NSDatePicker }.first.unwrap("Missing date picker"),
                    try views.compactMap { $0 as? WorkBarChartView }.first.unwrap("Missing period chart"))
        }
        func choose(_ index: Int, _ control: NSSegmentedControl) {
            control.selectedSegment = index
            NSApp.sendAction(control.action!, to: control.target, from: control)
        }
        let (mode, picker, chart) = try controls(controller)
        let content = try (controller.window?.contentView).unwrap("Missing history content")
        content.layoutSubtreeIfNeeded()
        var nextEdge = mode.bounds.minX
        for index in 0..<mode.segmentCount {
            mode.selectedSegment = index
            let frame = mode.focusRingMaskBounds
            try require(abs(frame.minX - nextEdge) < 0.01 && frame.width > 0 && frame.height == mode.bounds.height,
                        "Each focus ring must cover the full selectable segment")
            nextEdge = frame.maxX
            let pixels = try mode.bitmapImageRepForCachingDisplay(in: mode.bounds).unwrap("Missing period control pixels")
            mode.cacheDisplay(in: mode.bounds, to: pixels)
            let scaleX = CGFloat(pixels.pixelsWide) / mode.bounds.width
            let scaleY = CGFloat(pixels.pixelsHigh) / mode.bounds.height
            func color(at point: NSPoint) throws -> NSColor {
                try (pixels.colorAt(x: Int(point.x * scaleX), y: Int(point.y * scaleY))?.usingColorSpace(.sRGB)).unwrap("Missing sample")
            }
            let selectedFill = try color(at: NSPoint(x: frame.minX + 5, y: frame.midY))
            let neighborX = index == mode.segmentCount - 1 ? frame.minX - 5 : frame.maxX + 5
            let unselectedFill = try color(at: NSPoint(x: neighborX, y: frame.midY))
            try require(abs(selectedFill.redComponent - unselectedFill.redComponent) > 0.024
                        || abs(selectedFill.greenComponent - unselectedFill.greenComponent) > 0.024,
                        "The selected period must have a distinct background")
            for point in [NSPoint(x: frame.maxX - 2, y: frame.midY), NSPoint(x: frame.midX, y: frame.minY + 2)] {
                let edge = try color(at: point)
                try require(abs(edge.redComponent - selectedFill.redComponent) < 0.018
                            && abs(edge.greenComponent - selectedFill.greenComponent) < 0.018,
                            "The background of period \(index) must reach the edges of its focus ring")
            }
        }
        try require(abs(nextEdge - mode.bounds.maxX) < 0.01, "Period segments must fill the whole control")
        for (index, period) in periods.enumerated() {
            choose(index, mode)
            let current = HistorySelection(mode: period, anchor: now, calendar: calendar)
            try require(chart.stats.first?.date == current.range.from && chart.stats.last?.date == current.range.through
                        && chart.selectedDate == today, "First visit to \(period) must locate today independently")
            if period != .customRange {
                let readout = try textField("period-basis", in: content)
                try require(!readout.isHiddenOrHasHiddenAncestor
                            && readout.stringValue == "\(current.range.from) — \(current.range.through)",
                            "The navigation range must match the days being shown")
                let anchor = calendar.addingDays(-45 - index * 35, to: now)
                picker.dateValue = anchor
                NSApp.sendAction(picker.action!, to: picker.target, from: picker)
                let expected = HistorySelection(mode: period, anchor: anchor, calendar: calendar).range
                try require(chart.stats.first?.date == expected.from && chart.stats.last?.date == expected.through,
                            "Date picker must navigate the active period")
                chart.onSelect?(chart.stats[1].date)
            }
            bookmarks.append((chart.stats.map(\.date), calendar.dateString(picker.dateValue),
                              try chart.selectedDate.unwrap("Missing highlighted day")))
        }
        let reopened = HistoryWindowController(dashboard: dashboard, settingsRepository: settings, onDataChanged: {})
        for window in [controller, reopened] {
            let (control, picker, chart) = try controls(window)
            for index in [2, 0, 4, 3, 1] {
                choose(index, control)
                let saved = bookmarks[index]
                try require(chart.stats.map(\.date) == saved.dates && calendar.dateString(picker.dateValue) == saved.picker
                            && chart.selectedDate == saved.day, "Returning to \(periods[index]) must restore its own range, picker and highlight")
            }
        }
    }
    static func verifyRollingToday(controller: HistoryWindowController, content: NSView,
                                   settings: SettingsRepository, calendar: LocalDayCalendar, now: Date) throws {
        let toggle = try button("计入今天", in: content)
        let chart = try allViews(content).compactMap { $0 as? WorkBarChartView }.first.unwrap("Missing rolling chart")
        let next = try allViews(content).compactMap { $0 as? NSButton }
            .first(where: { $0.toolTip == "下一周期（→）" }).unwrap("Missing next-period button")
        let previous = try allViews(content).compactMap { $0 as? NSButton }
            .first(where: { $0.toolTip == "上一周期（←）" }).unwrap("Missing previous-period button")
        for (mode, days) in [(HistorySelection.Mode.sevenDays, 7), (.thirtyDays, 30)] {
            controller.select(mode: mode, date: now)
            for included in [false, true, false] {
                if (toggle.state == .on) != included { toggle.performClick(nil) }
                let expected = try calendar.dateStrings(
                    from: calendar.dateString(calendar.addingDays(1 - days, to: now)),
                    through: calendar.dateString(now))
                let summary = PeriodSummary(stats: chart.stats, today: calendar.dateString(now), includeToday: included)
                try require(chart.stats.map(\.date) == expected && chart.selectedDate == calendar.dateString(now),
                            "Rolling \(days)-day range must keep today visible and selected with either summary setting")
                try require(try textField("period-total", in: content).stringValue == DurationText.string(summary.totalDuration),
                            "The today setting must control the rolling summary")
                try require(!next.isEnabled && (try settings.load().includeTodayInAverage) == included,
                            "Rolling latest boundary and persisted today preference must agree")
                previous.performClick(nil)
                try require(chart.stats.last?.date == calendar.dateString(calendar.addingDays(-days, to: now)),
                            "Rolling previous period must be adjacent at either today setting")
                next.performClick(nil)
                try require(chart.stats.map(\.date) == expected, "Rolling forward navigation must restore the latest full range")
            }
            controller.select(mode: mode, date: calendar.addingDays(-40, to: now))
            let historicalDates = chart.stats.map(\.date)
            toggle.performClick(nil)
            try require(chart.stats.map(\.date) == historicalDates, "Enabling today must preserve a selected historical cutoff")
            toggle.performClick(nil)
            try require(chart.stats.map(\.date) == historicalDates, "Disabling today must preserve a selected historical cutoff")
            controller.select(mode: mode, date: calendar.addingDays(-1, to: now))
            next.performClick(nil)
            let latest = HistoryPositions(calendar: calendar, settings: try settings.load())[mode]
            try require(latest.anchor == nil && chart.selectedDate == calendar.dateString(now) && !next.isEnabled,
                        "Stepping past today must return to the current rolling range without saving a future cutoff")
        }
        controller.select(mode: .month, date: now)
    }
    static func verifyOpenRecords(controller: HistoryWindowController, content: NSView, openRecords: NSButton,
                                  calendar: LocalDayCalendar, now: Date) throws {
        let calendarView = try allViews(content).compactMap { $0 as? MonthCalendarView }.first.unwrap("Missing history calendar")
        let presentation = try allViews(content).compactMap { $0 as? NSSegmentedControl }
            .first { $0.identifier?.rawValue == "history-presentation" }.unwrap("Missing presentation control")
        let includeToday = try button("计入今天", in: content)
        let total = try textField("period-total", in: content)
        let historical = calendar.addingDays(-50, to: now)
        let today = calendar.dateString(now)
        let week = calendar.weekRange(containing: now)
        let month = calendar.monthRange(containing: now)
        for (mode, range, previousPresentation) in [
            (HistorySelection.Mode.sevenDays, week, 1),
            (.thirtyDays, month, 2),
            (.week, week, 0),
            (.month, month, 0),
        ] {
            controller.select(mode: mode, date: historical)
            presentation.selectedSegment = previousPresentation
            NSApp.sendAction(presentation.action!, to: presentation.target, from: presentation)
            controller.showSettings()
            openRecords.performClick(nil)
            let dates = try calendar.dateStrings(from: range.from, through: range.to)
            try require(calendarView.stats.map(\.date) == dates,
                        "Open Work Records from \(mode) must display \(range.from) through \(range.to). Got \(calendarView.stats.first?.date ?? "no start") to \(calendarView.stats.last?.date ?? "no end").")
            let todayCell = try allViews(calendarView).compactMap { $0 as? NSButton }
                .first { $0.identifier?.rawValue == today }.unwrap("Missing today's calendar cell")
            try require(!todayCell.isHiddenOrHasHiddenAncestor && calendarView.selectedDate == today && todayCell.title.contains(" · 今"),
                        "Open Work Records must show the calendar with today highlighted")
            let summary = PeriodSummary(stats: calendarView.stats, today: today, includeToday: false)
            try require(includeToday.state == .off && total.stringValue == DurationText.string(summary.totalDuration),
                        "Showing today in the calendar must honor the excluded-today setting for totals")
        }
        controller.select(mode: .month, date: now)
    }
    static func openRangeEditor(_ rangeButton: NSButton) async throws -> NSView {
        rangeButton.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        try await settle()
        rangeButton.window?.contentView?.layoutSubtreeIfNeeded()
        // A synthetic click can arrive while the preceding transient popover is dismissing.
        for _ in 0..<2 {
            rangeButton.window?.makeKeyAndOrderFront(nil)
            rangeButton.window?.orderFrontRegardless()
            NSApp.unhide(nil)
            try await settle()
            rangeButton.performClick(nil)
            for _ in 0..<12 {
                try await settle()
                if let editor = NSApp.windows.filter(\.isVisible).compactMap(\.contentView).flatMap(allViews)
                    .first(where: { $0.identifier?.rawValue == "date-range-editor" }) { return editor }
            }
        }
        print("Range button frame: \(rangeButton.frame), hidden: \(rangeButton.isHiddenOrHasHiddenAncestor), window visible: \(rangeButton.window?.isVisible == true)")
        for window in NSApp.windows {
            let identifiers = window.contentView.map { allViews($0).compactMap { $0.identifier?.rawValue } } ?? []
            print("Range window: \(window.title), visible: \(window.isVisible), identifiers: \(identifiers)")
        }
        throw Failure(message: "Missing range editor popover")
    }
    static func setRangeText(_ editor: NSView, start: String, end: String) throws {
        for (identifier, text) in [("range-start-text", start), ("range-end-text", end)] {
            let field = try textField(identifier, in: editor)
            field.stringValue = text
            NotificationCenter.default.post(name: NSControl.textDidChangeNotification, object: field)
            if let action = field.action { NSApp.sendAction(action, to: field.target, from: field) }
        }
    }
    static func verifyCustomRange(controller: HistoryWindowController, content: NSView,
                                  dashboard: DashboardService, settings: SettingsRepository,
                                  calendar: LocalDayCalendar, now: Date, directory: URL, openRecords: NSButton) async throws {
        let mode = try allViews(content).compactMap { $0 as? NSSegmentedControl }
            .first(where: { $0.label(forSegment: 0) == "周" }).unwrap("Missing range modes")
        try require(mode.segmentCount == 5 && mode.label(forSegment: 4) == "自定义", "History must offer a custom range")
        mode.selectedSegment = 4
        NSApp.sendAction(mode.action!, to: mode.target, from: mode)
        let rangeButton = try allViews(content).compactMap { $0 as? NSButton }
            .first(where: { $0.identifier?.rawValue == "custom-range-button" }).unwrap("Missing custom range button")
        let duplicateRange = allViews(content).contains { $0.identifier?.rawValue == "period-basis" && !$0.isHiddenOrHasHiddenAncestor }
        try require(!rangeButton.isHiddenOrHasHiddenAncestor && !duplicateRange,
                    "The editable custom range must be the only visible range readout")
        let chart = try allViews(content).compactMap { $0 as? WorkBarChartView }.first.unwrap("Missing custom chart")
        let originalDates = chart.stats.map(\.date)
        let editor = try await openRangeEditor(rangeButton)
        let days = allViews(editor).compactMap { $0 as? NSButton }.filter { $0.identifier?.rawValue.hasPrefix("range-day-") == true }
        try require(days.count >= 56, "Range editor must display two months")
        editor.layoutSubtreeIfNeeded()
        for control in days + [try button("应用", in: editor), try button("取消", in: editor)] {
            let rect = editor.convert(control.bounds, from: control)
            try require(rect.width > 0 && rect.height > 0 && editor.bounds.insetBy(dx: -1, dy: -1).contains(rect),
                        "Range editor controls must remain inside the popover")
        }
        let calendarStart = calendar.dateString(calendar.addingDays(-10, to: now))
        let calendarEnd = calendar.dateString(calendar.addingDays(-3, to: now))
        for (index, date) in [calendarStart, calendarEnd].enumerated() {
            let day = try days.first(where: { $0.identifier?.rawValue == "range-day-" + date }).unwrap("Missing selectable range day")
            day.performClick(nil)
            try require(chart.stats.map(\.date) == originalDates, "Calendar editing must not change applied statistics")
            try require(try button("应用", in: editor).isEnabled == (index == 1), "Calendar range needs both endpoints before applying")
            if index == 0 {
                try require(try textField("range-end-text", in: editor).placeholderString == "选择结束日期",
                            "The unfinished endpoint must be identified at its field")
            } else {
                try require(try textField("range-day-count", in: editor).stringValue == "共 8 天",
                            "A completed range must show its inclusive length")
            }
        }
        let nextMonth = try allViews(editor).compactMap { $0 as? NSButton }
            .first(where: { $0.identifier?.rawValue == "range-month-next" }).unwrap("Missing next month action")
        let previousMonth = try allViews(editor).compactMap { $0 as? NSButton }
            .first(where: { $0.identifier?.rawValue == "range-month-previous" }).unwrap("Missing previous month action")
        nextMonth.performClick(nil)
        let visibleDays = allViews(editor).compactMap { $0 as? NSButton }
            .filter { $0.identifier?.rawValue.hasPrefix("range-day-") == true }
        for day in visibleDays where String(day.identifier!.rawValue.dropFirst("range-day-".count)) > calendar.dateString(now) {
            try require(!day.isEnabled, "Future calendar dates must remain disabled")
        }
        previousMonth.performClick(nil)
        try require(try textField("range-start-text", in: editor).stringValue == calendarStart
                    && textField("range-end-text", in: editor).stringValue == calendarEnd,
                    "Browsing months must preserve the draft dates")
        try capture(editor.window!, name: "range-editor", directory: directory)
        editor.window?.appearance = NSAppearance(named: .darkAqua)
        try await settle()
        try capture(editor.window!, name: "range-editor-dark", directory: directory)
        editor.window?.appearance = NSAppearance(named: .aqua)
        try button("应用", in: editor).performClick(nil)
        let clickedDates = try calendar.dateStrings(from: calendarStart, through: calendarEnd)
        try require(chart.stats.map(\.date) == clickedDates, "Apply must commit both clicked dates together")
        let typedEditor = try await openRangeEditor(rangeButton)
        let from = calendar.dateString(calendar.addingDays(-19, to: now))
        let through = calendar.dateString(calendar.addingDays(-3, to: now))
        let reversedStart = calendar.dateString(calendar.addingDays(-2, to: now))
        try setRangeText(typedEditor, start: reversedStart, end: through)
        try require(try !button("应用", in: typedEditor).isEnabled
                    && textField("range-start-text", in: typedEditor).stringValue == reversedStart,
                    "Invalid dates must disable apply and preserve the typed text")
        try require(try textField("range-validation", in: typedEditor).stringValue.contains("开始日期不能晚于结束日期"),
                    "Reversed dates must explain the validation failure")
        func verifyInlineError(_ fieldID: String) throws {
            typedEditor.layoutSubtreeIfNeeded()
            let field = try textField(fieldID, in: typedEditor), error = try textField("range-validation", in: typedEditor)
            let inputRect = typedEditor.convert(field.bounds, from: field), errorRect = typedEditor.convert(error.bounds, from: error)
            try require(!error.isHiddenOrHasHiddenAncestor && abs(inputRect.minX - errorRect.minX) < 3
                        && abs(inputRect.midY - errorRect.midY) < 28 && field.accessibilityHelp() == error.stringValue,
                        "Validation must appear beside the affected input and be readable from it")
        }
        try verifyInlineError("range-start-text")
        let future = calendar.dateString(calendar.addingDays(1, to: now))
        try setRangeText(typedEditor, start: from, end: future)
        try require(try !button("应用", in: typedEditor).isEnabled, "Future dates must disable apply")
        try verifyInlineError("range-end-text")
        let insideDay = try button(identifier: "range-day-" + through, in: typedEditor)
        try require(insideDay.accessibilityValue() as? String != "范围内", "An invalid draft must not paint a completed range")
        try setRangeText(typedEditor, start: from, end: through)
        try require(chart.stats.map(\.date) == clickedDates, "Typed dates must remain a draft until applied")
        try button("应用", in: typedEditor).performClick(nil)
        let expected = try calendar.dateStrings(from: from, through: through)
        try require(chart.stats.map(\.date) == expected, "Apply must support directly typed dates")
        let valid = chart.stats.filter { !$0.deleted && $0.workDuration > 0 }
        let average = valid.reduce(0) { $0 + $1.workDuration } / Double(valid.count)
        try require(try textField("period-average", in: content).stringValue == DurationText.string(average)
                    && chart.averageDuration == average, "Custom average must use only valid days inside the applied range")
        let cancelled = try await openRangeEditor(rangeButton)
        try setRangeText(cancelled, start: from, end: calendar.dateString(now))
        try button("取消", in: cancelled).performClick(nil)
        try require(chart.stats.map(\.date) == expected, "Cancel must preserve the applied statistics")
        controller.select(mode: .week, date: now)
        let reopened = HistoryWindowController(dashboard: dashboard, settingsRepository: settings, onDataChanged: {})
        reopened.showWindow(nil)
        try await settle()
        let reopenedView = try (reopened.window?.contentView).unwrap("Missing reopened history")
        let restoredMode = try allViews(reopenedView).compactMap { $0 as? NSSegmentedControl }
            .first(where: { $0.label(forSegment: 0) == "周" }).unwrap("Missing restored mode")
        restoredMode.selectedSegment = 4
        NSApp.sendAction(restoredMode.action!, to: restoredMode.target, from: restoredMode)
        let restoredChart = try allViews(reopenedView).compactMap { $0 as? WorkBarChartView }.first.unwrap("Missing restored chart")
        try require(restoredChart.stats.map(\.date) == expected,
                    "Custom range must survive switching modes and reopening the window")
        reopened.close()
        mode.selectedSegment = 4
        NSApp.sendAction(mode.action!, to: mode.target, from: mode)
        try require(chart.stats.map(\.date) == expected, "Switching back must restore the last applied custom dates")
        let includingToday = try await openRangeEditor(rangeButton)
        try setRangeText(includingToday, start: from, end: calendar.dateString(now))
        try button("应用", in: includingToday).performClick(nil)
        let toggle = try button("计入今天", in: content)
        toggle.performClick(nil)
        let included = PeriodSummary(stats: chart.stats, today: calendar.dateString(now), includeToday: true)
        try require(chart.stats.first?.date == from && chart.stats.last?.date == calendar.dateString(now),
                    "Today preference must preserve explicitly applied dates")
        try require(try textField("period-average", in: content).stringValue == DurationText.string(included.averageDuration),
                    "Custom average must include today's duration when enabled")
        toggle.performClick(nil)
        let singleDayEditor = try await openRangeEditor(rangeButton)
        try setRangeText(singleDayEditor, start: calendarStart, end: calendarStart)
        try button("应用", in: singleDayEditor).performClick(nil)
        try require(chart.stats.count == 1 && chart.stats.first?.date == calendarStart, "Custom range must allow a single day")
        let picker = try allViews(content).compactMap { $0 as? NSDatePicker }.first.unwrap("Missing period date picker")
        for (index, period) in [HistorySelection.Mode.week, .month, .sevenDays, .thirtyDays].enumerated() {
            controller.select(mode: period, date: calendar.addingDays(-44 - index * 13, to: now))
            let savedDates = chart.stats.map(\.date), savedPicker = picker.dateValue, savedDay = chart.selectedDate
            mode.selectedSegment = 4
            NSApp.sendAction(mode.action!, to: mode.target, from: mode)
            try require(chart.stats.map(\.date) == [calendarStart], "Custom must keep its applied dates")
            mode.selectedSegment = index
            NSApp.sendAction(mode.action!, to: mode.target, from: mode)
            try require(chart.stats.map(\.date) == savedDates && picker.dateValue == savedPicker && chart.selectedDate == savedDay,
                        "Leaving Custom for \(period) must restore that period's own dates")
        }
        mode.selectedSegment = 4
        NSApp.sendAction(mode.action!, to: mode.target, from: mode)
        let finalEditor = try await openRangeEditor(rangeButton)
        try setRangeText(finalEditor, start: from, end: through)
        try button("应用", in: finalEditor).performClick(nil)
        controller.window?.setContentSize(NSSize(width: 900, height: 638))
        try await settle()
        try verifyGoalLayout(in: content)
        try capture(controller.window!, name: "custom-range-small", directory: directory)
        openRecords.performClick(nil)
        let month = calendar.monthRange(containing: now)
        try require(mode.selectedSegment == 1 && chart.stats.first?.date == month.from && chart.stats.last?.date == month.to,
                    "Open Work Records from a custom range must open the current month")
        mode.selectedSegment = 4
        NSApp.sendAction(mode.action!, to: mode.target, from: mode)
        try require(chart.stats.map(\.date) == expected, "Returning to Custom must restore the saved dates after opening the current month")
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: "history.positions.v2")
        defaults.removeObject(forKey: "history.customRangeStart")
        defaults.removeObject(forKey: "history.customRangeEnd")
        defaults.set(try calendar.date(from: from), forKey: "history.rangeStart")
        defaults.set(try calendar.date(from: through), forKey: "history.anchor")
        let legacy = HistoryWindowController(dashboard: dashboard, settingsRepository: settings, onDataChanged: {})
        legacy.showHistory()
        let migrated = HistoryPositions(calendar: calendar, settings: try settings.load())[.customRange]
        try require(migrated.rangeStart == calendar.date(from: from) && migrated.anchor == calendar.date(from: through),
                    "Opening the current month must retain custom dates stored by older versions")
        controller.select(mode: .month, date: now)
    }
    static func verifyGoals(daily: NSPopUpButton, weekly: NSPopUpButton, window: NSWindow,
                            controller: HistoryWindowController, settings: SettingsRepository,
                            calendar: LocalDayCalendar, now: Date, directory: URL) async throws {
        let content = try window.contentView.unwrap("Missing goal content")
        let oldGoalItems = daily.itemArray.filter { ($0.representedObject as? Double) == 8 }
        try require(oldGoalItems.count == 1 && oldGoalItems[0].title.contains("自定义"), "Existing 8-hour goal must be retained as one custom value")
        for popup in [daily, weekly] {
            for item in popup.itemArray {
                if let hours = item.representedObject as? Double {
                    try require([0, 10.5, 11].contains(hours) || item.title.contains("自定义"), "Removed presets must not appear as shortcuts")
                }
            }
        }
        try chooseGoal(10.5, in: daily)
        try require(try settings.load().dailyGoalHours == 10.5, "Daily 10h30 must persist")
        try chooseGoal(11, in: daily)
        try require(try settings.load().dailyGoalHours == 11, "Daily 11h must persist")
        try chooseGoal(0, in: daily)
        let sheet = try await openGoalEditor(daily, window: window)
        let sheetView = try sheet.contentView.unwrap("Missing goal editor content")
        try require(try textField("goal-hours", in: sheetView).stringValue == "10" && textField("goal-minutes", in: sheetView).stringValue == "30", "Disabled goal editor must default to 10h30")
        for (hours, minutes) in [("", "30"), ("abc", "30"), ("10", ""), ("10", "abc"), ("10", "60"), ("-1", "30"), ("24", "0"), ("0", "0")] {
            try setGoalFields(sheetView, hours: hours, minutes: minutes)
            try require(try !button("保存目标", in: sheetView).isEnabled, "Invalid goal \(hours):\(minutes) must disable save")
        }
        for (hours, minutes) in [("0", "1"), ("23", "59"), ("10", "45")] {
            try setGoalFields(sheetView, hours: hours, minutes: minutes)
            try require(try button("保存目标", in: sheetView).isEnabled, "Valid goal \(hours):\(minutes) must enable save")
        }
        try capture(sheet, name: "goal-editor", directory: directory)
        try button("保存目标", in: sheetView).performClick(nil)
        try await settle()
        try require(try settings.load().dailyGoalHours == 10.75, "Custom daily goal must persist exact minutes")
        try require(window.attachedSheet == nil, "Saved custom goal must dismiss sheet")
        try require(daily.selectedItem?.title.contains("自定义") == true, "Custom daily goal must refresh selected menu value")
        let cancelSheet = try await openGoalEditor(daily, window: window)
        let cancelView = try cancelSheet.contentView.unwrap("Missing cancel goal content")
        try setGoalFields(cancelView, hours: "12", minutes: "15")
        try button("取消", in: cancelView).performClick(nil)
        try await settle()
        try require(try settings.load().dailyGoalHours == 10.75, "Cancelling custom daily goal must preserve settings")
        try chooseGoal(10.5, in: daily)
        try chooseGoal(11, in: weekly)
        try require(try settings.load().weeklyGoalHours == 11, "Weekly 11h must persist independently")
        try chooseGoal(0, in: weekly)
        try require(try settings.load().weeklyGoalHours == 0, "Disabling weekly goal must persist")
        controller.showHistory()
        try require(try textField("weekly-goal-status", in: content).stringValue.isEmpty, "Disabled weekly goal must clear the previous gap")
        content.layoutSubtreeIfNeeded()
        let dailyOnlyCard = try allViews(content).first { $0.identifier?.rawValue == "history-goal-surface" }.unwrap("Missing goal card")
        let dailyOnlyHelp = try allViews(content).compactMap { $0 as? InfoButton }
            .first { $0.identifier?.rawValue == "weekly-goal-help" }.unwrap("Missing goal details")
        try require(dailyOnlyCard.bounds.height <= 40 && !dailyOnlyHelp.isHiddenOrHasHiddenAncestor
                    && dailyOnlyHelp.infoText.contains("每日目标"), "A single daily goal must keep one row and its calculation details")
        controller.showSettings()
        let weeklySheet = try await openGoalEditor(weekly, window: window)
        let weeklyView = try weeklySheet.contentView.unwrap("Missing weekly editor content")
        try setGoalFields(weeklyView, hours: "10", minutes: "45")
        try button("保存目标", in: weeklyView).performClick(nil)
        try await settle()
        try require(try settings.load().weeklyGoalHours == 10.75, "Custom weekly goal must persist exact minutes")
        try require(try settings.load().dailyGoalHours == 10.5, "Weekly editing must preserve daily goal")
        try chooseGoal(10.5, in: weekly)
        controller.showHistory()
        let goalStatus = try textField("weekly-goal-status", in: content)
        let goalHelp = try allViews(content).compactMap { $0 as? InfoButton }
            .first(where: { $0.identifier?.rawValue == "weekly-goal-help" }).unwrap("Missing weekly goal details")
        let goalRange = WeeklyGoalProgress.range(containing: now, calendar: calendar)
        try require(!goalStatus.stringValue.isEmpty && goalHelp.infoText.contains("此前 6 天")
                    && goalHelp.infoText.contains(goalRange.from) && goalHelp.infoText.contains(goalRange.through),
                    "Goal details must state the complete rolling seven-day window")
        let originalStatus = goalStatus.stringValue
        let includeToday = try button("计入今天", in: content)
        includeToday.performClick(nil)
        try require(goalStatus.stringValue == originalStatus, "Average include-today switch must not change weekly goal gap")
        includeToday.performClick(nil)
        controller.select(mode: .month, date: calendar.addingDays(-50, to: now))
        try require(goalStatus.stringValue.isEmpty && goalHelp.infoText.isEmpty, "Historical month must hide the current rolling goal")
        controller.select(mode: .week, date: calendar.addingDays(-50, to: now))
        try require(goalStatus.stringValue.isEmpty && goalHelp.infoText.isEmpty, "Historical week must hide the current rolling goal")
        controller.select(mode: .month, date: now)
    }
    static func verifyRollingGoalFetch(controller: HistoryWindowController, content: NSView,
                                       status: StatusItemController, panel: NSView, dashboard: DashboardService,
                                       settings: SettingsRepository, calendar: LocalDayCalendar, now: Date) throws {
        let fixtureDay = try calendar.date(from: "2026-08-03")
        let fixtureNow = fixtureDay.addingTimeInterval(20 * 3600)
        let originalSettings = try settings.load()
        var originalRecords: [(String, DayRecordState)] = []
        var newlyConfirmedWeekends: [String] = []
        defer {
            for (date, state) in originalRecords { try? dashboard.restoreRecordState(date, state: state) }
            for date in newlyConfirmedWeekends { try? dashboard.cancelWorkConfirmation(date) }
            try? settings.save(originalSettings)
            controller.select(mode: .month, date: now)
            status.refresh(now: now)
        }
        for offset in -7...0 {
            let day = calendar.addingDays(offset, to: fixtureDay)
            let date = calendar.dateString(day)
            originalRecords.append((date, try dashboard.recordState(for: date)))
            let hours = offset == -7 ? 15.0 : offset == 0 ? 4.0 : 10.0
            let start = day.addingTimeInterval(8 * 3600)
            try dashboard.setOverride(date, start: start, end: start.addingTimeInterval(hours * 3600))
            if try calendar.isWeekend(date) {
                newlyConfirmedWeekends.append(date)
                try dashboard.confirmWork(date, now: fixtureNow)
            }
        }
        var goalSettings = originalSettings
        goalSettings.monthlyBasis = .calendarMonth
        goalSettings.weeklyGoalHours = 10.5
        goalSettings.includeTodayInAverage = false
        try settings.save(goalSettings)
        status.refresh(now: fixtureNow)
        try require(try textField("status-seven-day-average", in: panel).stringValue == DurationText.string(10 * 3600),
                    "Menu seven-day average must exclude today from the same seven displayed dates")
        try require(try textField("weekly-goal-status", in: panel).stringValue.contains("已手动结束"),
                    "A manual end must stop the menu forecast")
        for mode in [HistorySelection.Mode.week, .month] {
            controller.select(mode: mode, date: fixtureDay)
            controller.refreshIfVisible(now: fixtureNow)
            try require(try textField("weekly-goal-status", in: content).stringValue.contains("已手动结束"),
                        "History forecast must respect the manual end")
            try require(try textField("weekly-goal-status", in: content).stringValue.contains("今天剩余时间不足以达标"),
                        "An independent time-shortage warning must remain on the affected goal row")
            let help = try allViews(content).compactMap { $0 as? InfoButton }
                .first(where: { $0.identifier?.rawValue == "weekly-goal-help" }).unwrap("Missing rolling goal details")
            try require(help.infoText.contains("2026-07-28") && help.infoText.contains("2026-08-03")
                        && help.infoText.contains("6 个有效记录日 + 今天") && help.infoText.contains("13h 30m"),
                        "Goal explanation must show the actual dates and recorded-day denominator")
        }
        goalSettings.includeTodayInAverage = true
        try settings.save(goalSettings)
        controller.refreshIfVisible(now: fixtureNow)
        status.refresh(now: fixtureNow)
        try require(try textField("weekly-goal-status", in: content).stringValue.contains("已手动结束")
                    && textField("status-seven-day-average", in: panel).stringValue == DurationText.string(64 * 3600 / 7),
                    "Menu rolling average must use today preference while the goal remains independent")
        goalSettings.weeklyGoalHours = 9
        try settings.save(goalSettings)
        status.refresh(now: fixtureNow)
        try require(try textField("weekly-goal-status", in: panel).stringValue == "已达标",
                    "The menu goal must include all six preceding dates, not only the current week")
    }
    static func capture(_ window: NSWindow, name: String, directory: URL) throws {
        guard let view = window.contentView else { throw Failure(message: "Missing content view") }
        view.layoutSubtreeIfNeeded()
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw Failure(message: "Missing bitmap") }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        guard let png = bitmap.representation(using: .png, properties: [:]) else { throw Failure(message: "Missing PNG") }
        try png.write(to: directory.appendingPathComponent(name + ".png"))
    }

    static func reminderContent() -> NSView? {
        NSApp.windows.filter(\.isVisible).compactMap(\.contentView).first {
            $0.identifier?.rawValue == "check-in-reminder"
        }
    }

    static func verifyReleaseNotes(directory: URL) throws {
        let source = directory.appendingPathComponent("release-notes-\(UUID().uuidString).md")
        let older = "## 1.2.2 — 较早版本\n- 历史说明"
        let notes = "## 开发中 — 下一版\n- 待发布改动\n## 1.2.3 — 本次更新\n- 本次说明\n" + older
        try notes.write(to: source, atomically: true, encoding: .utf8)
        let controller = ReleaseNotesViewController(changelogURL: source, version: "1.2.3")
        let view = controller.view
        func visibleCopy() -> [String] {
            allViews(view).filter { !$0.isHiddenOrHasHiddenAncestor }.compactMap {
                ($0 as? NSTextField)?.stringValue ?? ($0 as? NSButton)?.title
            }
        }
        let currentID = "release-note-1.2.3"
        try require(visibleCopy().filter { $0.contains("1.2.3") }.count == 1, "The installed version must only appear on its matching row")
        try require(visibleCopy().filter { $0.contains("开发中") }.count == 1, "The development entry must identify itself only once")
        let current = try button(identifier: currentID, in: view)
        try require(current.title.contains("当前版本") && current.isAccessibilityExpanded() && visibleCopy().contains("•  本次说明"),
                    "The current release must be identified and expanded by default")
        current.performClick(nil)
        let collapsed = try button(identifier: currentID, in: view)
        try require(!collapsed.isAccessibilityExpanded() && !visibleCopy().contains("•  本次说明"), "A version must collapse with its disclosure action")
        collapsed.performClick(nil)
        try require(visibleCopy().contains("•  本次说明"), "A version must reopen with its notes intact")

        try older.write(to: source, atomically: true, encoding: .utf8)
        controller.reload()
        let status = try textField("release-notes-status", in: view)
        try require(!status.isHidden && status.stringValue.contains("1.2.3"), "An unmatched installed version must still be identifiable")
        try "".write(to: source, atomically: true, encoding: .utf8)
        controller.reload()
        let retry = try button(identifier: "release-notes-refresh", in: view)
        try require(status.stringValue.contains("1.2.3") && status.stringValue.contains("无法读取") && !retry.isHidden,
                    "An unreadable changelog must retain the installed version and recovery action")
        try notes.write(to: source, atomically: true, encoding: .utf8)
        retry.performClick(nil)
        try require(status.isHidden && retry.isHidden && visibleCopy().filter { $0.contains("1.2.3") }.count == 1,
                    "A successful retry must remove fallback text once the current row is available")
    }

    static func verifyCheckInReminders(directory: URL) async throws {
        let store = try SQLiteEventStore(path: directory.appendingPathComponent("reminder-\(UUID().uuidString).sqlite").path)
        defer { store.close() }
        let repository = SettingsRepository(store: store)
        let suite = "chronodesk-native-reminder-" + UUID().uuidString
        let defaults = try UserDefaults(suiteName: suite).unwrap("Missing isolated reminder defaults")
        defer { defaults.removePersistentDomain(forName: suite) }
        let calendar = LocalDayCalendar()
        var now = try calendar.date(from: "2026-10-29").addingTimeInterval(9 * 3600)
        var screen = (locked: false, active: true)
        let controller = CheckInReminderController(settingsRepository: repository,
            reminder: CheckInReminder(defaults: defaults), screenState: { screen }, now: { now }, delay: .milliseconds(45))
        let settings = CheckInReminderSettingsController(settingsRepository: repository,
            onChanged: { controller.settingsDidChange() }, onPreview: { controller.preview() })
        defer { controller.stop(); settings.close() }
        settings.showWindow(nil)
        try await settle()
        let settingsWindow = try settings.window.unwrap("Missing reminder settings window")
        let content = try settingsWindow.contentView.unwrap("Missing reminder settings content")
        let toggle = try button("每天首次解锁提醒打卡", in: content)
        let picker = try allViews(content).compactMap { $0 as? NSDatePicker }
            .first(where: { $0.identifier?.rawValue == "reminder-start-time" }).unwrap("Missing earliest reminder time")
        try require(toggle.state == .on && picker.isEnabled, "Reminder must be enabled for legacy and fresh settings")
        try require(try repository.load().checkInReminderStartMinute == 0, "First unlock must default to the whole local day")
        picker.dateValue = Calendar.current.date(from: DateComponents(year: 2001, month: 1, day: 1, hour: 6, minute: 30))!
        NSApp.sendAction(picker.action!, to: picker.target, from: picker)
        try require(try repository.load().checkInReminderStartMinute == 390, "Reminder time must save exact local minutes")
        toggle.performClick(nil)
        try require(try !repository.load().checkInReminderEnabled && !picker.isEnabled, "Disabling reminder must persist and disable the time field")
        try capture(settings.window!, name: "reminder-settings-disabled", directory: directory)
        try button("预览提醒", in: content).performClick(nil)
        try await settle()
        let preview = try reminderContent().unwrap("Preview must be available while the reminder is disabled")
        let checkInTexts = allViews(preview).compactMap { $0 as? NSTextField }.filter { !$0.isHiddenOrHasHiddenAncestor }
            .map(\.stringValue).filter { $0.contains("打卡") }
        try require(checkInTexts == ["记得上班打卡"], "The check-in reminder must give its instruction only once")
        try require(try !textField("check-in-reminder-preview", in: preview).isHidden, "Preview must explain that it does not consume today")
        try require(preview.window?.level == .floating && preview.window?.hidesOnDeactivate == false,
                    "Reminder must remain visible without blocking other apps")
        preview.layoutSubtreeIfNeeded()
        for view in allViews(preview).filter({ $0 is NSButton || $0 is NSTextField }) where !view.isHiddenOrHasHiddenAncestor {
            let rect = preview.convert(view.bounds, from: view)
            try require(preview.bounds.insetBy(dx: -1, dy: -1).contains(rect), "Reminder labels and actions must fit inside the window")
        }
        try capture(preview.window!, name: "check-in-reminder-preview", directory: directory)
        preview.window?.appearance = NSAppearance(named: .darkAqua)
        try await settle()
        try capture(preview.window!, name: "check-in-reminder-dark", directory: directory)
        preview.window?.appearance = NSAppearance(named: .aqua)
        try button("知道了", in: preview).performClick(nil)
        try require(reminderContent() == nil, "Acknowledging the reminder must close it")
        toggle.performClick(nil)
        try capture(settings.window!, name: "reminder-settings", directory: directory)
        controller.requestReminder()
        controller.requestReminder()
        try require(reminderContent() == nil, "Unlock reminder must wait before presenting")
        try await settle()
        let actual = try reminderContent().unwrap("First unlock must present even after a preview")
        try require(try textField("check-in-reminder-preview", in: actual).isHidden, "Actual reminders must not be labeled as previews")
        try capture(actual.window!, name: "check-in-reminder", directory: directory)
        try button("知道了", in: actual).performClick(nil)
        let restarted = CheckInReminderController(settingsRepository: repository,
            reminder: CheckInReminder(defaults: defaults), screenState: { screen }, now: { now }, delay: .milliseconds(45))
        defer { restarted.stop() }
        restarted.requestReminder()
        controller.requestReminder()
        try await settle()
        try require(reminderContent() == nil, "Repeated unlocks and app restarts must share the persisted daily gate")
        now = calendar.addingDays(1, to: now)
        controller.requestReminder()
        screen.locked = true
        controller.screenDidLock()
        try await settle()
        try require(reminderContent() == nil, "Locking during the delay must cancel presentation")
        screen = (locked: false, active: false)
        controller.requestReminder()
        try await settle()
        try require(reminderContent() == nil, "Inactive sessions must not show the reminder")
        screen.active = true
        controller.requestReminder()
        screen.locked = true
        try await settle()
        try require(reminderContent() == nil, "Presentation must recheck the current lock state")
        screen.locked = false
        controller.requestReminder()
        try await settle()
        let delayed = try reminderContent().unwrap("A cancelled reminder must be retried at the next unlock")
        delayed.window?.cancelOperation(nil)
        try require(reminderContent() == nil, "Escape must dismiss the reminder")
        now = calendar.addingDays(1, to: now)
        controller.requestReminder()
        now = calendar.addingDays(1, to: now)
        try await settle()
        try require(reminderContent() == nil, "A delayed request must not carry over to another local date")
        controller.requestReminder()
        toggle.performClick(nil)
        try await settle()
        try require(reminderContent() == nil, "Disabling the reminder must cancel pending tasks")
        toggle.performClick(nil)
        controller.requestReminder()
        try await settle()
        let nextDay = try reminderContent().unwrap("An unlocked startup on a fresh day must provide the fallback reminder")
        nextDay.window?.performClose(nil)
        controller.requestReminder()
        try await settle()
        try require(reminderContent() == nil, "Closing the window must also count as today's reminder")
        try require(try store.events(from: .distantPast, through: .distantFuture).isEmpty,
                    "Reminder confirmation must never create work-time events")
        store.close()
        settings.reload()
        try require(!toggle.isEnabled && !picker.isEnabled, "Unreadable settings must disable editing")
        try require(try textField("reminder-settings-status", in: content).stringValue.contains("读取设置失败"),
                    "Reminder settings errors must be visible")
        print("Daily check-in reminder UI checks passed: preview, persistence, lock, date and settings boundaries")
    }

    static func verifyWeekendWork(directory: URL) async throws {
        let store = try SQLiteEventStore(path: directory.appendingPathComponent("weekend-\(UUID().uuidString).sqlite").path)
        defer { store.close() }
        let calendar = LocalDayCalendar()
        let now = Date()
        var saturday = calendar.calendar.startOfDay(for: now)
        while calendar.calendar.component(.weekday, from: saturday) != 7 { saturday = calendar.addingDays(-1, to: saturday) }
        let completed = calendar.addingDays(-7, to: saturday)
        let completedKey = calendar.dateString(completed)
        try store.append(WorkEvent(timestamp: completed.addingTimeInterval(10 * 3600), kind: .unlock, source: "weekend-smoke"))
        try store.append(WorkEvent(timestamp: completed.addingTimeInterval(22 * 3600), kind: .lock, source: "weekend-smoke"))
        for offset in [2, 3, 4] {
            let day = calendar.addingDays(offset, to: completed)
            try store.append(WorkEvent(timestamp: day.addingTimeInterval(10 * 3600 + 10 * 60), kind: .unlock, source: "weekend-smoke"))
            try store.append(WorkEvent(timestamp: day.addingTimeInterval(21 * 3600 + 11 * 60), kind: .lock, source: "weekend-smoke"))
        }
        let dashboard = DashboardService(store: store, calendar: calendar)
        let controller = HistoryWindowController(dashboard: dashboard, settingsRepository: SettingsRepository(store: store),
                                                onDataChanged: {}, onBackup: nil, onRestore: nil,
                                                onReminderSettings: nil, onReminderPreview: nil, onGoalReminderPreview: nil)
        controller.select(mode: .month, date: completed)
        controller.showWindow(nil)
        defer { controller.close() }
        try await settle()
        let window = try controller.window.unwrap("Missing weekend window")
        let content = try window.contentView.unwrap("Missing weekend content")
        let calendarView = try allViews(content).compactMap { $0 as? MonthCalendarView }.first.unwrap("Missing weekend calendar")
        calendarView.onSelect?(completedKey)
        try await settle()
        let confirm = try button("确定工作", in: content)
        try require(confirm.isEnabled && !confirm.isHiddenOrHasHiddenAncestor, "An unconfirmed weekend needs a work action")
        try require(try textField("day-duration", in: content).stringValue == "—", "Unconfirmed weekend duration must look unrecorded")
        try require(try textField("day-times", in: content).stringValue == "暂无记录", "Unconfirmed weekend must not expose start or end")
        try capture(window, name: "weekend-unconfirmed", directory: directory)
        confirm.performClick(nil)
        try await settle()
        let sheet = try window.attachedSheet.unwrap("A completed weekend must allow reviewing its work times")
        try button("确定工作", in: sheet.contentView!).performClick(nil)
        try await settle()
        try require(try dashboard.range(from: completedKey, through: completedKey, now: now)[0].workDuration == 12 * 3600,
                    "Saving confirmation must include the completed work span")
        let presentation = try allViews(content).compactMap { $0 as? NSSegmentedControl }
            .first { $0.identifier?.rawValue == "history-presentation" }.unwrap("Missing weekend presentations")
        presentation.selectedSegment = 2
        NSApp.sendAction(presentation.action!, to: presentation.target, from: presentation)
        try await settle()
        try capture(window, name: "weekend-timeline", directory: directory)
        let timeline = try allViews(content).compactMap { $0 as? WorkTimeLineView }.first.unwrap("Missing weekend timeline")
        timeline.scrollToVisible(NSRect(x: 0, y: 600, width: 1, height: 300))
        try await settle()
        try capture(window, name: "weekend-timeline-scrolled", directory: directory)
        presentation.selectedSegment = 0
        NSApp.sendAction(presentation.action!, to: presentation.target, from: presentation)
        try button("取消工作确认", in: content).performClick(nil)
        try await settle()
        try require(try textField("day-duration", in: content).stringValue == "—", "Cancellation must hide duration again")

        let future = calendar.addingDays(35, to: saturday)
        let futureKey = calendar.dateString(future)
        controller.select(mode: .month, date: future)
        calendarView.onSelect?(futureKey)
        let ahead = try button("确定工作", in: content)
        try require(ahead.isEnabled && !ahead.isHiddenOrHasHiddenAncestor, "Future weekends must allow confirmation")
        ahead.performClick(nil)
        try await settle()
        try require(window.attachedSheet == nil, "Early confirmation must not invent fixed work times")
        let approved = try dashboard.range(from: futureKey, through: futureKey, now: now)[0]
        try require(approved.workConfirmation == .confirmed && approved.workDuration == 0 && approved.firstUnlock == nil,
                    "Early confirmation must persist without creating a work record")
        try capture(window, name: "weekend-confirmed-ahead", directory: directory)
        try button("取消工作确认", in: content).performClick(nil)

        if try calendar.isWeekend(calendar.dateString(now)) {
            let today = calendar.dateString(now)
            let start = max(calendar.calendar.startOfDay(for: now), now.addingTimeInterval(-3600))
            try store.append(WorkEvent(timestamp: start, kind: .unlock, source: "weekend-smoke"))
            controller.select(mode: .month, date: now)
            calendarView.onSelect?(today)
            try button("确定工作", in: content).performClick(nil)
            try await settle()
            try require(window.attachedSheet == nil && dashboard.today(now: now).ongoing, "Today must keep accumulating after confirmation")
            try button("结束工作", in: content).performClick(nil)
            try await settle()
            let ended = try dashboard.today(now: Date())
            try require(!ended.ongoing && ended.overrideEnd != nil, "Ending work must fix its end time")
            try capture(window, name: "weekend-ended", directory: directory)
        }
        print("Weekend work UI checks passed: hidden, reviewed, confirmed ahead, cancelled and ended")
    }

    static func run() async throws {
        try verifyExistingPalette()
        let directory = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "/tmp/chronodesk-native-smoke", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if ProcessInfo.processInfo.environment["CHRONODESK_SMOKE_WEEKEND_ONLY"] == "1" {
            try await verifyWeekendWork(directory: directory)
            return
        }
        if ProcessInfo.processInfo.environment["CHRONODESK_SMOKE_REMINDER_ONLY"] == "1" {
            try await verifyCheckInReminders(directory: directory)
            print("Screenshots: \(directory.path)")
            return
        }
        let database = directory.appendingPathComponent("fixture-\(UUID().uuidString).sqlite")
        try verifyReleaseNotes(directory: directory)
        let store = try SQLiteEventStore(path: database.path)
        defer { store.close() }
        try verifySettingsForm(repository: SettingsRepository(store: store))
        let calendar = LocalDayCalendar()
        let minuteGoal = NSPopUpButton(frame: .zero, pullsDown: false)
        GoalPresentation.configure(minuteGoal, title: "每日目标", hours: 65.0 / 60)
        try require(minuteGoal.selectedItem?.title.contains("1h 05m") == true,
                    "Custom 65-minute goal must display 1h 05m without floating-point truncation")
        let precisionDay = "2026-09-30"
        let precisionNow = try calendar.date(from: precisionDay).addingTimeInterval(12 * 3600)
        let exactGoal = WeeklyGoalProgress(stats: [DayStats(date: precisionDay, workDuration: 31 * 60)],
                                           today: precisionDay, targetHours: 31.0 / 60, calendar: calendar)
        try require(GoalPresentation.status(exactGoal).contains("已达成"), "Exact 31-minute weekly goal must display reached")
        let oneSecondGoal = WeeklyGoalProgress(stats: [DayStats(date: precisionDay, workDuration: 31 * 60 - 1)],
                                               today: precisionDay, targetHours: 31.0 / 60, calendar: calendar)
        try require(GoalPresentation.status(oneSecondGoal).contains("0h 01m"), "One-second weekly gap must round up to one displayed minute")
        try require(GoalPresentation.basis(oneSecondGoal, now: precisionNow, calendar: calendar).contains("目标 0h 31m"),
                    "Weekly target basis must preserve a 31-minute goal")
        let preferenceKeys = ["history.positions.v2", "history.mode", "history.anchor", "history.rangeStart", "history.customRangeStart", "history.customRangeEnd",
                              "history.selectedDate", "history.presentation", "history.presentation.v2"]
        let originalPreferences = preferenceKeys.map { ($0, UserDefaults.standard.object(forKey: $0)) }
        defer {
            for (key, value) in originalPreferences {
                if let value { UserDefaults.standard.set(value, forKey: key) }
                else { UserDefaults.standard.removeObject(forKey: key) }
            }
        }
        for key in preferenceKeys { UserDefaults.standard.removeObject(forKey: key) }
        try verifyIndependentPeriods(dashboard: DashboardService(store: store, calendar: calendar),
                                     settings: SettingsRepository(store: store), calendar: calendar, now: Date())
        for key in preferenceKeys { UserDefaults.standard.removeObject(forKey: key) }
        try await verifyWeekendWork(directory: directory)
        for key in preferenceKeys { UserDefaults.standard.removeObject(forKey: key) }
        let now = Date()
        for offset in -160 ... -1 {
            let start = calendar.calendar.startOfDay(for: calendar.addingDays(offset, to: now))
            let weekday = calendar.calendar.component(.weekday, from: start)
            guard weekday != 1 && weekday != 7 else { continue }
            let hours = 8 + Double(abs(offset) % 5) / 4
            try store.append(WorkEvent(timestamp: start.addingTimeInterval(9 * 3600), kind: .unlock, source: "smoke"))
            try store.append(WorkEvent(timestamp: start.addingTimeInterval((9 + hours) * 3600), kind: .lock, source: "smoke"))
        }
        let todayStart = calendar.calendar.startOfDay(for: now)
        try store.append(WorkEvent(timestamp: max(todayStart, now.addingTimeInterval(-6 * 3600)), kind: .unlock, source: "smoke"))
        let dashboard = DashboardService(store: store, calendar: calendar)
        if try calendar.isWeekend(calendar.dateString(now)) { try dashboard.confirmWork(calendar.dateString(now), now: now) }
        let settings = SettingsRepository(store: store)
        let originalSettings = try settings.load()
        try require(originalSettings.monthlyBasis == .calendarMonth, "Fresh settings must default to calendar month")
        var fixtureSettings = originalSettings
        fixtureSettings.launchAtLogin = false
        fixtureSettings.includeTodayInAverage = false
        fixtureSettings.monthlyBasis = .calendarMonth
        fixtureSettings.dailyGoalHours = 8
        try settings.save(fixtureSettings)
        let yesterday = calendar.dateString(calendar.addingDays(-1, to: now))
        let editedStart = try calendar.date(from: yesterday).addingTimeInterval(9 * 3600)
        try dashboard.setOverride(yesterday, start: editedStart, end: editedStart.addingTimeInterval(9.5 * 3600))
        if try calendar.isWeekend(yesterday) { try dashboard.confirmWork(yesterday, now: now) }
        var openedReminderSettings = 0
        var openedSettings = 0
        var previewedGoalReminder = 0
        let controller = HistoryWindowController(dashboard: dashboard, settingsRepository: settings,
                                                onDataChanged: {}, onBackup: {}, onRestore: {},
                                                onReminderSettings: { openedReminderSettings += 1 },
                                                onReminderPreview: { openedReminderSettings += 1 },
                                                onGoalReminderPreview: { previewedGoalReminder += 1 })
        controller.select(mode: .month, date: now)
        controller.showWindow(nil)
        guard let window = controller.window, let content = window.contentView else { throw Failure(message: "Missing history") }
        var openedPeriod: (HistorySelection.Mode, Date)?
        let status = StatusItemController(dashboard: dashboard, settingsRepository: settings, onOpenHistory: { controller.showHistory() },
                                          onOpenPeriod: { openedPeriod = ($0, $1) },
                                          onReminderSettings: { openedReminderSettings += 1 },
                                          onOpenSettings: { openedSettings += 1; controller.showSettings() },
                                          onAcknowledgeRecordingFailure: {}, onDataChanged: {})
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        let statusButton = try NSApp.windows.compactMap(\.contentView).flatMap(allViews)
            .compactMap { $0 as? NSStatusBarButton }.first { $0.target === status }.unwrap("Missing menu bar button")
        let emptyDay = calendar.addingDays(-365, to: now)
        status.refresh(now: emptyDay)
        let idleIcon = try statusButton.image.unwrap("Missing menu bar hourglass on an empty day")
        try require(idleIcon.isTemplate, "The empty-day menu bar icon must adapt to the system menu bar tint")
        try require(statusButton.title.isEmpty, "An empty day must show only the hourglass")
        let menuIcon = try NSImage(contentsOfFile: "Resources/menu-bar-hourglass.svg").unwrap("Missing menu bar artwork")
        let expectedMenu = try menuIcon.tiffRepresentation.unwrap("Cannot render the menu bar artwork")
        try require(idleIcon.size == menuIcon.size && idleIcon.tiffRepresentation == expectedMenu, "The menu bar must use the separate hourglass drawing")
        try await settle()
        try capture(try statusButton.window.unwrap("Missing menu bar window"), name: "menu-bar-idle", directory: directory)
        status.refresh(now: emptyDay, recordingWarning: "记录待核对")
        try require(statusButton.image != nil && statusButton.title.contains("⚠︎"), "The hourglass must retain recording warnings")
        status.refresh(now: now)
        try require(statusButton.image == nil && statusButton.title.contains("h"), "Recorded time must replace the hourglass")
        try require(window.titleVisibility == .hidden && window.styleMask.contains(.fullSizeContentView),
                    "The workspace must fill the former window title area")
        let wordmark = try allViews(content).compactMap { $0 as? NSTextField }.first { $0.stringValue == "ChronoDesk" }
            .unwrap("Missing sidebar wordmark")
        try require(!allViews(content).contains { $0.identifier?.rawValue == "sidebar-app-icon" },
                    "The sidebar wordmark must appear without the application icon")
        let recordsButton = try button("工时记录", in: content)
        let calendarIconX = content.convert(recordsButton.bounds, from: recordsButton).minX + 10
        let wordmarkX = content.convert(wordmark.bounds, from: wordmark).minX
        try require(abs(wordmarkX - calendarIconX) <= 3, "The sidebar wordmark must align with the calendar icon")
        let zoom = try window.standardWindowButton(.zoomButton).unwrap("Missing window controls")
        try require(content.convert(zoom.bounds, from: zoom).minY >= content.convert(wordmark.bounds, from: wordmark).maxY,
                    "Window controls must stay above the sidebar wordmark")
        let initialStatusContent = status.overviewView
        let statusSnapshotWindow = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 350, height: max(440, initialStatusContent.fittingSize.height)),
                                            styleMask: [.titled], backing: .buffered, defer: false)
        statusSnapshotWindow.contentView = initialStatusContent
        statusSnapshotWindow.makeKeyAndOrderFront(nil)
        try await settle()
        _ = try textField("status-seven-day-average", in: initialStatusContent)
        try require(!allViews(initialStatusContent).compactMap { $0 as? NSButton }.contains { $0.title == "登录时启动" || $0.title == "打卡提醒…" || $0.title == "月度趋势…" },
                    "Menu overview must consolidate application preferences in settings")
        let openRecords = try button("打开工时记录", in: initialStatusContent)
        try verifyOpenRecords(controller: controller, content: content, openRecords: openRecords, calendar: calendar, now: now)
        try verifyRollingGoalFetch(controller: controller, content: content, status: status, panel: initialStatusContent,
                                   dashboard: dashboard, settings: settings, calendar: calendar, now: now)
        print("Rolling seven-day goal UI checks passed across week and month boundaries")
        window.makeKeyAndOrderFront(nil)
        try await settle()
        try verifyRollingToday(controller: controller, content: content, settings: settings, calendar: calendar, now: now)
        try await verifyCustomRange(controller: controller, content: content, dashboard: dashboard, settings: settings,
                                    calendar: calendar, now: now, directory: directory, openRecords: openRecords)
        let historyMode = try allViews(content).compactMap { $0 as? NSSegmentedControl }
            .first(where: { $0.label(forSegment: 0) == "周" }).unwrap("Missing history mode switch")
        try require(historyMode.segmentCount == 5 && historyMode.label(forSegment: 2) == "近 7 天",
                    "History must offer a last-seven-days mode alongside week, month and 30 days")
        window.setContentSize(NSSize(width: 1050, height: 738))
        window.makeKeyAndOrderFront(nil)
        try await settle()
        let workspaceSize = content.bounds.size
        let settingsShortcut = try NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
            timestamp: 0, windowNumber: window.windowNumber, context: nil,
            characters: ",", charactersIgnoringModifiers: ",", isARepeat: false, keyCode: 43)
            .unwrap("Cannot create the standard Settings shortcut")
        try require(content.performKeyEquivalent(with: settingsShortcut), "Command–Comma must open Settings from the workbench")
        try await settle()
        try require(content.bounds.size == workspaceSize, "Opening settings must preserve the workspace size")
        let settingsView = try allViews(content).first { $0.identifier?.rawValue == "settings-content" }.unwrap("Settings page must expose goal controls")
        try capture(window, name: "settings", directory: directory)
        let dailyGoal = try allViews(settingsView).compactMap { $0 as? NSPopUpButton }
            .first(where: { $0.identifier?.rawValue == "daily-goal" }).unwrap("Missing daily goal popup")
        let weeklyGoal = try allViews(settingsView).compactMap { $0 as? NSPopUpButton }
            .first(where: { $0.identifier?.rawValue == "weekly-goal" }).unwrap("Missing weekly goal popup")
        try require(dailyGoal !== weeklyGoal, "Daily and weekly goals must be independently configurable")
        for (popup, title, id) in [(dailyGoal, "每日目标", "daily-goal-reminder"), (weeklyGoal, "7 天日均目标", "weekly-goal-reminder")] {
            let reminder = try allViews(settingsView).compactMap { $0 as? NSButton }.first {
                $0.identifier?.rawValue == id
            }.unwrap("Missing reminder for " + title)
            let goalFrame = settingsView.convert(popup.bounds, from: popup)
            let reminderFrame = settingsView.convert(reminder.bounds, from: reminder)
            try require(abs(goalFrame.midY - reminderFrame.midY) < 2 && goalFrame.maxX <= reminderFrame.minX,
                        "Each goal must share a row with its own reminder")
            try require(popup.accessibilityLabel() == title && reminder.accessibilityLabel()?.contains(title) == true,
                        "Goal controls must name their target for assistive clients")
            var expected = try settings.load()
            if popup === dailyGoal { expected.dailyGoalReminderEnabled.toggle() } else { expected.weeklyGoalReminderEnabled.toggle() }
            reminder.performClick(nil)
            try require(try settings.load() == expected, "Toggling a goal reminder must change only its own setting")
            reminder.performClick(nil)
        }
        try await verifyGoals(daily: dailyGoal, weekly: weeklyGoal, window: window, controller: controller,
                              settings: settings, calendar: calendar, now: now, directory: directory)
        controller.showSettings()
        let checkInPreview = try button(identifier: "reminder-preview", in: settingsView)
        let goalPreview = try button(identifier: "goal-reminder-preview", in: settingsView)
        try require(checkInPreview.accessibilityLabel() == "预览打卡提醒" && goalPreview.accessibilityLabel() == "预览达标提醒",
                    "The two preview actions must identify their reminders to assistive clients")
        checkInPreview.performClick(nil)
        try require(openedReminderSettings == 1, "Settings must keep reminder preview accessible")
        goalPreview.performClick(nil)
        try require(previewedGoalReminder == 1, "Goal reminder preview must be accessible")
        controller.showReleaseNotes()
        try await settle()
        try require(allViews(content).contains { $0.identifier?.rawValue == "release-notes-content" }, "Release notes must appear inside the workbench")
        let releaseID = "release-note-" + AppReleaseVersion.current
        let versionButton = try button(identifier: releaseID, in: content)
        window.makeFirstResponder(versionButton)
        let hadFocus = window.firstResponder === versionButton
        versionButton.performClick(nil)
        let collapsedVersion = try button(identifier: releaseID, in: content)
        try require(!collapsedVersion.isAccessibilityExpanded() && (!hadFocus || window.firstResponder === collapsedVersion),
                    "Collapsing a release must retain the keyboard target and report its state")
        collapsedVersion.performClick(nil)
        try capture(window, name: "release-notes", directory: directory)
        controller.showHistory()
        try capture(window, name: "month", directory: directory)
        window.appearance = NSAppearance(named: .darkAqua)
        try await settle()
        try capture(window, name: "month-dark", directory: directory)
        window.appearance = NSAppearance(named: .aqua)
        let calendarView = try allViews(content).compactMap { $0 as? MonthCalendarView }.first.unwrap("Missing calendar")
        let detail = try allViews(content).first { $0.identifier?.rawValue == "day-detail" }.unwrap("Missing detail panel")
        try require(detail.isHidden, "Day details must be collapsed until a day is selected")
        calendarView.onSelect?(yesterday)
        try require(!detail.isHidden, "Calendar selection must reveal day details")
        let viewMode = try allViews(content).compactMap { $0 as? NSSegmentedControl }
            .first { $0.identifier?.rawValue == "history-presentation" }.unwrap("Missing presentation control")
        try require((0..<viewMode.segmentCount).compactMap { viewMode.label(forSegment: $0) } == ["日历", "工时走势", "每日时段"],
                    "History must offer only the three named presentations")
        try require(!allViews(content).contains { $0 is NSTableView }, "History must not retain the removed detail table")
        for index in [1, 2, 0] {
            viewMode.selectedSegment = index
            NSApp.sendAction(viewMode.action!, to: viewMode.target, from: viewMode)
            try verifyGoalLayout(in: content)
        }
        viewMode.selectedSegment = 2
        NSApp.sendAction(viewMode.action!, to: viewMode.target, from: viewMode)
        let timeline = try allViews(content).compactMap { $0 as? WorkTimeLineView }.first.unwrap("Missing work-time timeline")
        try require(timeline.stats.map(\.date) == calendarView.stats.map(\.date), "Timeline must use the same period snapshot")
        timeline.scrollToVisible(NSRect(x: 0, y: 0, width: 1, height: 1))
        _ = try pressChartDay(yesterday, in: timeline, count: timeline.stats.count)
        try require(timeline.selectedDate == yesterday && calendarView.selectedDate == yesterday && !detail.isHidden,
                    "Timeline selection must synchronize details")
        try capture(window, name: "timeline", directory: directory)
        window.appearance = NSAppearance(named: .darkAqua)
        try await settle()
        try capture(window, name: "timeline-dark", directory: directory)
        window.appearance = NSAppearance(named: .aqua)
        viewMode.selectedSegment = 0
        NSApp.sendAction(viewMode.action!, to: viewMode.target, from: viewMode)
        try button("收起", in: content).performClick(nil)
        try require(detail.isHidden, "Day details must be collapsible")
        let help = try allViews(content).compactMap { $0 as? InfoButton }
            .first { $0.identifier?.rawValue == "statistics-help" }.unwrap("Missing statistics help")
        help.performClick(nil)
        try await settle()
        try require(NSApp.windows.compactMap(\.contentView).contains { root in
            allViews(root).compactMap { $0 as? NSTextField }.contains { $0.stringValue.contains("包含中间休息") }
        }, "Statistics rules must be readable on demand")
        help.performClick(nil)
        calendarView.onSelect?(yesterday)
        try button("收起", in: content).performClick(nil)
        calendarView.onSelect?(yesterday)
        try require(!detail.isHidden, "Clicking the already-selected calendar day must reopen its details")
        let monthlyBasis = try allViews(content).compactMap { $0 as? NSSegmentedControl }
            .first(where: { $0.identifier?.rawValue == "monthly-basis" }).unwrap("Missing monthly basis switch")
        try require(monthlyBasis.selectedSegment == 0, "Initial monthly UI must use persisted calendar basis")
        let naturalDates = calendarView.stats.map(\.date)
        let summaryLabel = try allViews(content).compactMap { $0 as? NSTextField }
            .first(where: { $0.identifier?.rawValue == "period-average" }).unwrap("Missing average")
        let rangeLabel = try allViews(content).compactMap { $0 as? NSTextField }
            .first(where: { $0.identifier?.rawValue == "period-basis" }).unwrap("Missing range basis")
        func midY(_ control: NSView) -> CGFloat { content.convert(control.bounds, from: control).midY }
        let summaryToggle = try button("计入今天", in: content)
        try require(abs(midY(monthlyBasis) - midY(rangeLabel)) < 3, "Month basis and range must share the navigation row")
        try require(abs(midY(summaryToggle) - midY(summaryLabel)) < abs(midY(summaryToggle) - midY(viewMode)),
                    "Include today must sit with the summary it controls")
        for (id, title) in [("period-average", "日均工时"), ("period-total", "累计工时"), ("period-days", "有效记录天数")] {
            let field = try textField(id, in: content)
            try require(field.accessibilityLabel() == title && field.accessibilityValue() == field.stringValue,
                        "Each summary value must expose its metric name and value together")
        }
        let naturalAverage = summaryLabel.stringValue
        monthlyBasis.selectedSegment = 1
        NSApp.sendAction(monthlyBasis.action!, to: monthlyBasis.target, from: monthlyBasis)
        try await settle()
        try require(try settings.load().monthlyBasis == .attendance, "Monthly basis switch must persist")
        let monthStart = calendar.calendar.dateInterval(of: .month, for: now)!.start
        let previousMonthStart = calendar.calendar.date(byAdding: .month, value: -1, to: monthStart)!
        let expectedFrom = calendar.dateString(calendar.addingDays(19, to: previousMonthStart))
        let expectedThrough = calendar.dateString(calendar.addingDays(18, to: monthStart))
        let expectedDates = try calendar.dateStrings(from: expectedFrom, through: expectedThrough)
        try require(calendarView.stats.map(\.date) == expectedDates, "Attendance period must retain attribution month and use previous 20th through 19th")
        try require(timeline.stats.map(\.date) == expectedDates, "Attendance timeline must match its date range")
        try require(rangeLabel.stringValue.contains(expectedFrom) && rangeLabel.stringValue.contains(expectedThrough), "Attendance summary must state its full date range")
        let included = calendarView.stats.filter { !$0.deleted && $0.workDuration > 0 && $0.date < calendar.dateString(now) }
        let expectedAverage = included.isEmpty ? "—" : DurationText.string(included.reduce(0) { $0 + $1.workDuration } / Double(included.count))
        try require(summaryLabel.stringValue == expectedAverage, "Displayed average must use attendance range rows")
        for boundary in [expectedFrom, expectedThrough] {
            let dayButton = try allViews(calendarView).compactMap { $0 as? NSButton }
                .first(where: { $0.identifier?.rawValue == boundary }).unwrap("Missing attendance boundary cell")
            let dayLabel = String(boundary.suffix(5)).replacingOccurrences(of: "-", with: "/")
            try require(dayButton.title.hasPrefix(dayLabel), "Cross-month calendar cells must show month/day")
        }
        let firstAttendanceButton = try allViews(calendarView).compactMap { $0 as? NSButton }
            .first(where: { $0.identifier?.rawValue == expectedFrom }).unwrap("Missing first attendance date")
        let firstRow = try (firstAttendanceButton.superview as? NSStackView).unwrap("Missing attendance week row")
        let weekdayOffset = (calendar.calendar.component(.weekday, from: try calendar.date(from: expectedFrom)) + 5) % 7
        try require(firstRow.arrangedSubviews.firstIndex(where: { $0 === firstAttendanceButton }) == weekdayOffset,
                    "Cross-month calendar must align its first date to the correct weekday")
        try capture(window, name: "attendance", directory: directory)
        monthlyBasis.selectedSegment = 0
        NSApp.sendAction(monthlyBasis.action!, to: monthlyBasis.target, from: monthlyBasis)
        try await settle()
        try require(try settings.load().monthlyBasis == .calendarMonth, "Switching back must persist calendar basis")
        try require(calendarView.stats.map(\.date) == naturalDates && summaryLabel.stringValue == naturalAverage,
                    "Switching back must restore original natural-month range and average")
        monthlyBasis.selectedSegment = 1
        NSApp.sendAction(monthlyBasis.action!, to: monthlyBasis.target, from: monthlyBasis)
        try button("本期", in: content).performClick(nil)
        try await settle()
        let currentAttendanceAnchor = calendar.currentMonthlyAnchor(now: now, basis: .attendance)
        let currentAttendanceRange = calendar.monthlyRange(containing: currentAttendanceAnchor, basis: .attendance)
        try require(calendarView.stats.first?.date == currentAttendanceRange.from && calendarView.stats.last?.date == currentAttendanceRange.to,
                    "Current attendance action must include today even when its attribution month is next month")
        let next = try allViews(content).compactMap { $0 as? NSButton }
            .first(where: { $0.toolTip == "下一周期（→）" }).unwrap("Missing next-period button")
        try require(next.isEnabled, "Attendance navigation must allow confirming work in future periods")
        controller.select(mode: .month, date: currentAttendanceAnchor)
        try require(calendarView.stats.last?.date == currentAttendanceRange.to, "Explicit next-month attendance anchor must not be truncated to today")
        let restoredController = HistoryWindowController(dashboard: dashboard, settingsRepository: settings, onDataChanged: {})
        restoredController.showWindow(nil)
        try await settle()
        let restoredView = try (restoredController.window?.contentView).unwrap("Missing reopened history")
        let restoredCalendar = try allViews(restoredView).compactMap { $0 as? MonthCalendarView }.first.unwrap("Missing reopened calendar")
        try require(restoredCalendar.stats.last?.date == currentAttendanceRange.to, "Reopened window must retain next-month attendance anchor")
        restoredController.close()
        if currentAttendanceAnchor > now {
            controller.select(mode: .week, date: now)
            controller.select(mode: .thirtyDays, date: now)
            controller.select(mode: .month, date: currentAttendanceAnchor)
            let historyMode = try allViews(content).compactMap { $0 as? NSSegmentedControl }
                .first(where: { $0.segmentCount == 5 && $0.label(forSegment: 0) == "周" }).unwrap("Missing history mode switch")
            let periodChart = try allViews(content).compactMap { $0 as? WorkBarChartView }.first.unwrap("Missing period chart")
            historyMode.selectedSegment = 0
            NSApp.sendAction(historyMode.action!, to: historyMode.target, from: historyMode)
            let currentWeek = calendar.weekRange(containing: now)
            try require(periodChart.stats.first?.date == currentWeek.from && periodChart.stats.last?.date == currentWeek.to,
                        "Switching from a future attribution month to week must show current week")
            try require(periodChart.selectedDate == calendar.dateString(now), "Clamping future week anchor must select today")
            controller.select(mode: .month, date: currentAttendanceAnchor)
            historyMode.selectedSegment = 3
            NSApp.sendAction(historyMode.action!, to: historyMode.target, from: historyMode)
            try require(periodChart.stats.last?.date == calendar.dateString(now) && periodChart.selectedDate == calendar.dateString(now),
                        "The current rolling view must keep today selected when leaving attendance")
            controller.select(mode: .month, date: currentAttendanceAnchor)
        }
        monthlyBasis.selectedSegment = 0
        NSApp.sendAction(monthlyBasis.action!, to: monthlyBasis.target, from: monthlyBasis)
        controller.select(mode: .month, date: now)
        calendarView.onSelect?(yesterday)
        try require(calendarView.selectedDate == yesterday && !detail.isHidden, "Calendar selection must update day details")
        let before = try dashboard.recordState(for: yesterday)
        try button("删除", in: content).performClick(nil)
        try require(try dashboard.recordState(for: yesterday).suppressed, "Delete must suppress day")
        try button("撤销删除", in: content).performClick(nil)
        try require(try dashboard.recordState(for: yesterday) == before, "Undo must restore exact manual state")
        let includeToday = try button("计入今天", in: content)
        includeToday.performClick(nil)
        try require(try settings.load().includeTodayInAverage, "Include today must persist")
        includeToday.performClick(nil)
        try button("调整时间…", in: content).performClick(nil)
        try await settle()
        let sheet = try window.attachedSheet.unwrap("Editor must be a sheet")
        try capture(sheet, name: "editor", directory: directory)
        let sheetView = try sheet.contentView.unwrap("Missing editor content")
        let pickers = allViews(sheetView).compactMap { $0 as? NSDatePicker }
        try require(pickers.count == 2, "Editor must expose two time pickers")
        pickers[1].dateValue = editedStart.addingTimeInterval(-3600)
        NSApp.sendAction(pickers[1].action!, to: pickers[1].target, from: pickers[1])
        try require(try !button("保存调整", in: sheetView).isEnabled, "Invalid end must disable save")
        try capture(sheet, name: "editor-invalid", directory: directory)
        pickers[1].dateValue = editedStart.addingTimeInterval(10 * 3600)
        NSApp.sendAction(pickers[1].action!, to: pickers[1].target, from: pickers[1])
        try button("保存调整", in: sheetView).performClick(nil)
        try require(try dashboard.recordState(for: yesterday).override?.end == pickers[1].dateValue, "Editor save must persist")
        try await settle()
        let savedRecord = try dashboard.recordState(for: yesterday)
        try button("恢复自动统计", in: content).performClick(nil)
        try await settle()
        let confirmation = try window.attachedSheet.unwrap("Reset must request confirmation")
        try require(try dashboard.recordState(for: yesterday) == savedRecord, "Reset must preserve edits before confirmation")
        window.endSheet(confirmation, returnCode: .alertSecondButtonReturn)
        try await settle()
        try require(try dashboard.recordState(for: yesterday) == savedRecord, "Cancelled reset must preserve edits")
        controller.select(mode: .week, date: now)
        try await settle()
        try capture(window, name: "week", directory: directory)
        let chart = try allViews(content).compactMap { $0 as? WorkBarChartView }.first.unwrap("Missing chart")
        let originalMode = viewMode.selectedSegment
        viewMode.selectedSegment = 1
        NSApp.sendAction(viewMode.action!, to: viewMode.target, from: viewMode)
        content.layoutSubtreeIfNeeded()
        let date = try (chart.stats.first?.date).unwrap("Missing date for chart interaction")
        let barDay = try pressChartDay(date, in: chart, count: chart.stats.count)
        try require(chart.selectedDate == date && calendarView.selectedDate == date && !detail.isHidden,
                    "Pressing a bar must open the same day details as the calendar")
        try button("收起", in: content).performClick(nil)
        try require(detail.isHidden && window.firstResponder === chart, "Closing detail must return keyboard focus to the visible chart")
        let space = try NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                         windowNumber: window.windowNumber, context: nil, characters: " ",
                                         charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49).unwrap("Missing space event")
        window.sendEvent(space)
        try require(chart.selectedDate == date && !detail.isHidden, "Space must reopen the same day selected through accessibility")
        controller.refreshIfVisible(now: now)
        try require(chart.accessibilityChildren()?.contains { ($0 as? NSAccessibilityElement) === barDay } == true,
                    "Refreshing today's hours must preserve date elements")
        viewMode.selectedSegment = originalMode
        NSApp.sendAction(viewMode.action!, to: viewMode.target, from: viewMode)
        historyMode.selectedSegment = 2
        NSApp.sendAction(historyMode.action!, to: historyMode.target, from: historyMode)
        try button("今天", in: content).performClick(nil)
        let today = calendar.dateString(now)
        let sevenDaysFrom = calendar.dateString(calendar.addingDays(-6, to: now))
        let sevenDayDates = try calendar.dateStrings(from: sevenDaysFrom, through: today)
        try require(calendarView.stats.map(\.date) == sevenDayDates && chart.stats.map(\.date) == sevenDayDates,
                    "Seven-day calendar and chart must show the same seven dates ending today")
        try require(timeline.stats.count == 7 && monthlyBasis.isHidden && !next.isEnabled,
                    "Seven-day mode must show seven dates, hide monthly basis and stop at today")
        try require(rangeLabel.stringValue.contains(sevenDaysFrom) && rangeLabel.stringValue.contains(today),
                    "Seven-day summary must state the selected rolling range")
        let sevenDaySummary = PeriodSummary(stats: calendarView.stats, today: today, includeToday: false)
        try require(summaryLabel.stringValue == DurationText.string(sevenDaySummary.averageDuration)
                    && chart.averageDuration == sevenDaySummary.averageDuration,
                    "Seven-day summary and average line must use the selected rows")
        let previous = try allViews(content).compactMap { $0 as? NSButton }
            .first(where: { $0.toolTip == "上一周期（←）" }).unwrap("Missing previous-period button")
        previous.performClick(nil)
        let previousSevenDates = try calendar.dateStrings(
            from: calendar.dateString(calendar.addingDays(-13, to: now)),
            through: calendar.dateString(calendar.addingDays(-7, to: now)))
        try require(chart.stats.map(\.date) == previousSevenDates && next.isEnabled,
                    "Previous seven-day block must be adjacent and allow navigating forward")
        next.performClick(nil)
        try require(chart.stats.map(\.date) == sevenDayDates, "Next seven-day block must return to the original range")
        let rangePicker = try allViews(content).compactMap { $0 as? NSDatePicker }.first.unwrap("Missing range picker")
        let historicalEnd = calendar.addingDays(-40, to: now)
        rangePicker.dateValue = historicalEnd
        NSApp.sendAction(rangePicker.action!, to: rangePicker.target, from: rangePicker)
        try require(chart.stats.first?.date == calendar.dateString(calendar.addingDays(-46, to: now))
                    && chart.stats.last?.date == calendar.dateString(historicalEnd),
                    "Date picker must select a seven-day range ending on the selected date")
        let reopenedSeven = HistoryWindowController(dashboard: dashboard, settingsRepository: settings, onDataChanged: {})
        reopenedSeven.showWindow(nil)
        try await settle()
        let reopenedSevenView = try (reopenedSeven.window?.contentView).unwrap("Missing reopened seven-day history")
        let reopenedSevenMode = try allViews(reopenedSevenView).compactMap { $0 as? NSSegmentedControl }
            .first(where: { $0.label(forSegment: 0) == "周" }).unwrap("Missing restored period control")
        let reopenedSevenChart = try allViews(reopenedSevenView).compactMap { $0 as? WorkBarChartView }.first.unwrap("Missing restored chart")
        try require(reopenedSevenMode.selectedSegment == 2 && reopenedSevenChart.stats.map(\.date) == chart.stats.map(\.date),
                    "Reopening history must preserve the seven-day mode and its selected date")
        reopenedSeven.close()
        try button("今天", in: content).performClick(nil)
        try require(chart.stats.map(\.date) == sevenDayDates && !next.isEnabled,
                    "Today action must reset the rolling range to the latest seven dates")
        window.setContentSize(NSSize(width: 900, height: 638))
        try await settle()
        try verifyGoalLayout(in: content)
        try capture(window, name: "seven-days-small", directory: directory)
        viewMode.selectedSegment = 1
        NSApp.sendAction(viewMode.action!, to: viewMode.target, from: viewMode)
        try await settle()
        try capture(window, name: "seven-days-trend-small", directory: directory)
        viewMode.selectedSegment = 0
        NSApp.sendAction(viewMode.action!, to: viewMode.target, from: viewMode)
        controller.select(mode: .thirtyDays, date: calendar.addingDays(-40, to: now))
        window.setContentSize(NSSize(width: 900, height: 638))
        try await settle()
        try verifyGoalLayout(in: content)
        try capture(window, name: "thirty-days-small", directory: directory)
        controller.setRecordingWarning("模拟采集失败\n首次失败与最近失败：昨日", affectedDate: calendar.addingDays(-1, to: now))
        try await settle()
        try capture(window, name: "warning-small", directory: directory)
        let warningAction = try allViews(content).compactMap { $0 as? NSButton }
            .first { $0.title.contains("模拟采集失败") }.unwrap("Missing recording warning action")
        warningAction.performClick(nil)
        try require(!detail.isHidden && calendarView.selectedDate == yesterday, "Warning must reveal the affected day's details")
        controller.setRecordingWarning(nil)
        controller.didRestoreData()
        controller.select(mode: .month, date: try calendar.date(from: "2026-08-01"))
        try await settle()
        try capture(window, name: "six-week-month-small", directory: directory)
        try verifyGoalLayout(in: content)
        controller.select(mode: .month, date: now)
        calendarView.onSelect?(yesterday)
        try await settle()
        try verifyGoalLayout(in: content)
        try capture(window, name: "selected-day-small", directory: directory)
        var openedMonth: Date?
        let trend = MonthlyTrendsWindowController(dashboard: dashboard, settingsRepository: settings, onMonth: { openedMonth = $0 })
        trend.showWindow(nil); trend.refresh()
        try await settle()
        let trendContent = try (trend.window?.contentView).unwrap("Missing monthly trends")
        let monthRow = try allViews(trendContent).compactMap { $0 as? NSButton }
            .first { $0.identifier?.rawValue.hasPrefix("trend-month-") == true }.unwrap("Missing month action")
        let rowDocument = try (monthRow.enclosingScrollView?.documentView).unwrap("Missing months list")
        try require(monthRow.bounds.width >= rowDocument.bounds.width - 2, "The full month row must open records")
        for fraction in [0.1, 0.5, 0.92] {
            let point = NSPoint(x: monthRow.bounds.width * fraction, y: monthRow.bounds.midY)
            try require(monthRow.hitTest(monthRow.convert(point, to: monthRow.superview)) === monthRow,
                        "The month, bar and numeric cells must share the same action")
        }
        try require(monthRow.accessibilityLabel()?.contains("日均") == true && monthRow.accessibilityLabel()?.contains("有效记录") == true,
                    "The month action must include its average and day count")
        monthRow.performClick(nil)
        try require(openedMonth.map { "trend-month-" + calendar.dateString($0).prefix(7) } == monthRow.identifier?.rawValue,
                    "Pressing a row must open its corresponding month")
        trend.refresh()
        try require(monthRow.window === trend.window, "Refreshing a month list must keep its existing action and keyboard focus target")
        try capture(trend.window!, name: "monthly-trends", directory: directory)
        if let segments = allViews(trend.window!.contentView!).compactMap({ $0 as? NSSegmentedControl }).first {
            segments.selectedSegment = 1
            NSApp.sendAction(segments.action!, to: segments.target, from: segments)
            try await settle()
            try capture(trend.window!, name: "twelve-month-trends", directory: directory)
        }
        status.refresh()
        let statusPanel = statusSnapshotWindow
        statusPanel.makeKeyAndOrderFront(nil)
        try await settle()
        do {
            let panel = statusPanel
            try capture(panel, name: "status-popover", directory: directory)
            let panelContent = try panel.contentView.unwrap("Missing status content")
            var attendanceSettings = try settings.load()
            attendanceSettings.monthlyBasis = .attendance
            try settings.save(attendanceSettings)
            status.refresh(now: now)
            trend.refresh()
            try await settle()
            let weeklyStatus = try textField("weekly-goal-status", in: panelContent)
            try require(!weeklyStatus.stringValue.contains("今天还需"), "Status popover must display the rolling seven-day goal")
            let labels = allViews(panelContent).compactMap { $0 as? NSTextField }.map(\.stringValue) + allViews(panelContent).compactMap { $0 as? NSButton }.map(\.title)
            try require(labels.contains("本期日均"), "Status average must identify attendance basis")
            let statusHelp = try allViews(panelContent).compactMap { $0 as? InfoButton }.first { $0.title == "口径" }
                .unwrap("Missing status statistics help")
            try require(statusHelp.infoText.contains(currentAttendanceRange.from) && statusHelp.infoText.contains(currentAttendanceRange.to),
                        "Status details must state the current attendance range")
            try require(!allViews(panelContent).compactMap { $0 as? NSButton }.contains { $0.title == "查看今天" || $0.title == "历史记录…" },
                        "Status must consolidate its record entry")
            let statusSettings = try allViews(panelContent).compactMap { $0 as? NSButton }
                .first { $0.identifier?.rawValue == "status-settings" }.unwrap("Missing unified status settings entry")
            try require(!allViews(panelContent).compactMap { $0 as? NSButton }.contains { ["月度趋势…", "打卡提醒…", "登录时启动"].contains($0.title) }, "Menu must keep preferences in the settings page")
            statusSettings.performClick(nil)
            try require(openedSettings == 1, "Menu settings must open the unified settings page")
            let trendsShortcut = try allViews(content).compactMap { $0 as? NSButton }
                .first { $0.identifier?.rawValue == "settings-monthly-trends" }.unwrap("Settings must expose monthly trends")
            trendsShortcut.performClick(nil)
            try require(allViews(content).contains { $0.identifier?.rawValue == "monthly-trends-page" && !$0.isHiddenOrHasHiddenAncestor },
                        "The settings shortcut must open monthly trends in the workspace")
            controller.showHistory()
            let periodStats = try dashboard.range(from: currentAttendanceRange.from, through: currentAttendanceRange.to, now: now)
            let periodSummary = PeriodSummary(stats: periodStats, today: calendar.dateString(now), includeToday: attendanceSettings.includeTodayInAverage)
            let periodAverage = periodSummary.days > 0 ? DurationText.string(periodSummary.averageDuration) : "—"
            try require(labels.contains(periodAverage), "Status must use current attendance average")
            try capture(panel, name: "attendance-status", directory: directory)
            try capture(trend.window!, name: "attendance-trends", directory: directory)
            try button("本期日均", in: panelContent).performClick(nil)
            try require(openedPeriod?.0 == .month && openedPeriod?.1 == currentAttendanceAnchor,
                        "Status must open the current attendance ending month")
            controller.select(mode: .month, date: calendar.addingMonths(-2, to: now))
            openRecords.performClick(nil)
            try require(calendarView.stats.first?.date == currentAttendanceRange.from
                        && calendarView.stats.last?.date == currentAttendanceRange.to && calendarView.selectedDate == today,
                        "Open Work Records must show the current attendance period and select today")
        }
        controller.select(mode: .month, date: try calendar.date(from: "2020-01-01"))
        try await settle()
        try capture(window, name: "empty-month", directory: directory)
        try await verifyCheckInReminders(directory: directory)
        status.refresh(now: emptyDay)
        store.close()
        controller.refreshIfVisible()
        status.refresh(now: now)
        try require(statusButton.image == nil && statusButton.title.contains("⚠︎"), "Read errors must replace the idle hourglass")
        try require(try !button("导出 CSV", in: content).isEnabled, "Failed read must disable export")
        try require(try !button("重试", in: content).isHidden, "Failed read must expose retry")
        let failedWeeklyStatus = try textField("weekly-goal-status", in: content)
        let failedGoalHelp = try allViews(content).compactMap { $0 as? InfoButton }
            .first { $0.identifier?.rawValue == "weekly-goal-help" }.unwrap("Missing goal basis")
        try require(failedWeeklyStatus.stringValue.isEmpty || failedWeeklyStatus.stringValue == "—" || failedWeeklyStatus.isHidden || failedWeeklyStatus.stringValue.contains("不可用"),
                    "Failed history read must clear stale weekly goal gap")
        try require(failedGoalHelp.infoText.isEmpty,
                    "Failed history read must clear stale weekly goal basis")
        let failedStatusContent = try statusPanel.contentView.unwrap("Missing failed status content")
        let failedStatusGoal = try textField("weekly-goal-status", in: failedStatusContent)
        try require(failedStatusGoal.stringValue.isEmpty || failedStatusGoal.stringValue == "—" || failedStatusGoal.isHidden || failedStatusGoal.stringValue.contains("不可用"),
                    "Failed status read must clear stale weekly goal gap")
        try require(FileManager.default.fileExists(atPath: directory.appendingPathComponent("month.png").path), "Screenshot missing")
        print("Screenshots: \(directory.path)")
    }
}

private extension Optional {
    func unwrap(_ message: String) throws -> Wrapped {
        guard let value = self else { throw NativeSmoke.Failure(message: message) }
        return value
    }
}
