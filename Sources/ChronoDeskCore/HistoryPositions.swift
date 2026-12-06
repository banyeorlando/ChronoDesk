import Foundation

/// An unset anchor follows the current local day. Only explicit navigation pins a date.
public struct HistoryPosition: Equatable, Sendable {
    public var anchor: Date?
    public var selectedDate: String?
    public var rangeStart: Date?

    public init(anchor: Date? = nil, selectedDate: String? = nil, rangeStart: Date? = nil) {
        self.anchor = anchor
        self.selectedDate = selectedDate
        self.rangeStart = rangeStart
    }

    fileprivate var propertyList: [String: Any] {
        let fields: [String: Any?] = ["anchor": anchor, "day": selectedDate, "start": rangeStart]
        return fields.compactMapValues { $0 }
    }

    public func selection(for mode: HistorySelection.Mode, now: Date, calendar: LocalDayCalendar,
                          monthlyBasis: MonthlyBasis) -> HistorySelection {
        var selection = HistorySelection(mode: mode, anchor: now, calendar: calendar, monthlyBasis: monthlyBasis)
        let date = anchor ?? selection.currentAnchor(now: now)
        switch mode {
        case .week, .month:
            selection.reset(to: date)
        case .sevenDays, .thirtyDays:
            selection.reset(to: min(date, now))
        case .customRange:
            let end = min(date, now)
            try? selection.setCustomRange(from: min(rangeStart ?? end, end), through: end)
        }
        return selection
    }
}

public struct HistoryPositions {
    private let defaults: UserDefaults
    private let key = "history.positions.v2"

    public var lastMode: HistorySelection.Mode {
        get { HistorySelection.Mode(rawValue: defaults.integer(forKey: "history.mode")) ?? .month }
        nonmutating set { defaults.set(newValue.rawValue, forKey: "history.mode") }
    }

    public subscript(mode: HistorySelection.Mode) -> HistoryPosition {
        get {
            let item = defaults.dictionary(forKey: key)?[String(mode.rawValue)] as? [String: Any]
            return HistoryPosition(anchor: item?["anchor"] as? Date, selectedDate: item?["day"] as? String,
                                   rangeStart: item?["start"] as? Date)
        }
        nonmutating set {
            var locations = defaults.dictionary(forKey: key) ?? [:]
            locations[String(mode.rawValue)] = newValue.propertyList
            defaults.set(locations, forKey: key)
        }
    }

    public init(defaults: UserDefaults = .standard, calendar: LocalDayCalendar, settings: AppSettings, now: Date = Date()) {
        self.defaults = defaults
        guard defaults.object(forKey: key) == nil else { return }

        // The old shared anchor and highlighted day belong only to the last active mode.
        let mode = lastMode
        let anchor = defaults.object(forKey: "history.anchor") as? Date
        let day = defaults.string(forKey: "history.selectedDate")
        var migrated: [String: [String: Any]] = [:]
        let customKey = String(HistorySelection.Mode.customRange.rawValue)
        if let start = defaults.object(forKey: "history.customRangeStart") as? Date,
           let end = defaults.object(forKey: "history.customRangeEnd") as? Date, start <= end {
            migrated[customKey] = HistoryPosition(anchor: end, selectedDate: mode == .customRange ? day : nil, rangeStart: start).propertyList
        } else if mode == .customRange, let anchor {
            let start = defaults.object(forKey: "history.rangeStart") as? Date ?? anchor
            migrated[customKey] = HistoryPosition(anchor: anchor, selectedDate: day, rangeStart: min(start, anchor)).propertyList
        }
        if mode != .customRange, let anchor {
            let current = HistorySelection(mode: mode, calendar: calendar, monthlyBasis: settings.monthlyBasis).currentAnchor(now: now)
            let rolling = mode == .sevenDays || mode == .thirtyDays
            let oldCurrent = rolling && !settings.includeTodayInAverage ? calendar.addingDays(-1, to: now) : current
            let defaultDay = calendar.dateString(mode == .month ? now : oldCurrent)
            let matchesCurrent = calendar.calendar.isDate(anchor, equalTo: oldCurrent, toGranularity: mode == .month ? .month : .day)
            if !matchesCurrent || (day != nil && day != defaultDay) {
                migrated[String(mode.rawValue)] = HistoryPosition(anchor: anchor, selectedDate: day).propertyList
            }
        }
        defaults.set(migrated, forKey: key)
    }
}
