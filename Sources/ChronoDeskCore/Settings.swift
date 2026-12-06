import Foundation

public struct AppSettings: Codable, Equatable, Sendable {
    public var launchAtLogin: Bool
    public var includeTodayInAverage: Bool
    public var dailyGoalHours: Double
    public var monthlyBasis: MonthlyBasis
    public var weeklyGoalHours: Double
    public var checkInReminderEnabled: Bool
    public var checkInReminderStartMinute: Int
    public var dailyGoalReminderEnabled: Bool
    public var weeklyGoalReminderEnabled: Bool

    public init(launchAtLogin: Bool = true, includeTodayInAverage: Bool = false, dailyGoalHours: Double = 10.5,
                monthlyBasis: MonthlyBasis = .calendarMonth, weeklyGoalHours: Double = 10.5,
                checkInReminderEnabled: Bool = true, checkInReminderStartMinute: Int = 0,
                dailyGoalReminderEnabled: Bool = false, weeklyGoalReminderEnabled: Bool = false) {
        self.launchAtLogin = launchAtLogin
        self.includeTodayInAverage = includeTodayInAverage
        self.dailyGoalHours = Self.normalizedDailyGoalHours(dailyGoalHours)
        self.monthlyBasis = monthlyBasis
        self.weeklyGoalHours = Self.normalizedWeeklyGoalHours(weeklyGoalHours)
        self.checkInReminderEnabled = checkInReminderEnabled
        self.checkInReminderStartMinute = (0..<1440).contains(checkInReminderStartMinute) ? checkInReminderStartMinute : 0
        self.dailyGoalReminderEnabled = dailyGoalReminderEnabled
        self.weeklyGoalReminderEnabled = weeklyGoalReminderEnabled
    }

    static func normalizedDailyGoalHours(_ value: Double) -> Double {
        value.isFinite && value >= 0 ? value : 10.5
    }

    static func normalizedWeeklyGoalHours(_ value: Double) -> Double {
        value.isFinite && value >= 0 ? value : 10.5
    }

    private enum CodingKeys: String, CodingKey {
        case launchAtLogin, includeTodayInAverage, dailyGoalHours, monthlyBasis, weeklyGoalHours
        case checkInReminderEnabled, checkInReminderStartMinute
        case dailyGoalReminderEnabled, weeklyGoalReminderEnabled
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            launchAtLogin: try container.decodeIfPresent(Bool.self, forKey: .launchAtLogin) ?? true,
            includeTodayInAverage: try container.decodeIfPresent(Bool.self, forKey: .includeTodayInAverage) ?? false,
            dailyGoalHours: try container.decodeIfPresent(Double.self, forKey: .dailyGoalHours) ?? 10.5,
            monthlyBasis: (try? container.decode(MonthlyBasis.self, forKey: .monthlyBasis)) ?? .calendarMonth,
            weeklyGoalHours: try container.decodeIfPresent(Double.self, forKey: .weeklyGoalHours) ?? 10.5,
            checkInReminderEnabled: try container.decodeIfPresent(Bool.self, forKey: .checkInReminderEnabled) ?? true,
            checkInReminderStartMinute: try container.decodeIfPresent(Int.self, forKey: .checkInReminderStartMinute) ?? 0,
            dailyGoalReminderEnabled: try container.decodeIfPresent(Bool.self, forKey: .dailyGoalReminderEnabled) ?? false,
            weeklyGoalReminderEnabled: try container.decodeIfPresent(Bool.self, forKey: .weeklyGoalReminderEnabled) ?? false
        )
    }
}

public final class SettingsRepository: @unchecked Sendable {
    private let store: EventStoreProtocol
    private let key = "settings"

    public init(store: EventStoreProtocol) {
        self.store = store
    }

    public func load() throws -> AppSettings {
        guard let raw = try store.metadata(key),
              let data = raw.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return AppSettings()
        }
        return AppSettings(
            launchAtLogin: object["launchAtLogin"] as? Bool ?? true,
            includeTodayInAverage: object["includeTodayInAverage"] as? Bool ?? false,
            dailyGoalHours: object["dailyGoalHours"] as? Double ?? 10.5,
            monthlyBasis: (object["monthlyBasis"] as? String).flatMap(MonthlyBasis.init(rawValue:)) ?? .calendarMonth,
            weeklyGoalHours: object["weeklyGoalHours"] as? Double ?? 10.5,
            checkInReminderEnabled: object["checkInReminderEnabled"] as? Bool ?? true,
            checkInReminderStartMinute: object["checkInReminderStartMinute"] as? Int ?? 0,
            dailyGoalReminderEnabled: object["dailyGoalReminderEnabled"] as? Bool ?? false,
            weeklyGoalReminderEnabled: object["weeklyGoalReminderEnabled"] as? Bool ?? false
        )
    }

    public func save(_ settings: AppSettings) throws {
        let data = try JSONEncoder().encode(settings)
        try store.setMetadata(key, value: String(decoding: data, as: UTF8.self))
    }
}

public enum CSVExporter {
    public static func string(from stats: [DayStats]) -> String {
        var lines = ["date,work_hours"]
        lines += stats.map {
            "\($0.date),\(String(format: "%.2f", $0.workDuration / 3_600))"
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Event timestamps use ISO 8601 UTC (Z); weekday follows the recorded local date.
    public static func string(
        from stats: [DayStats], today: String, includeToday: Bool = false
    ) -> String {
        let timestamps = ISO8601DateFormatter()
        timestamps.timeZone = TimeZone(secondsFromGMT: 0)
        timestamps.formatOptions = [.withInternetDateTime]
        let dates = LocalDayCalendar(timeZone: TimeZone(secondsFromGMT: 0)!)
        let weekdayNames = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
        var lines = ["date,weekday,first_start,last_end,work_hours,status,included_in_average,calculation_basis"]
        lines += stats.map { day in
            let weekday = (try? dates.date(from: day.date)).map {
                weekdayNames[dates.calendar.component(.weekday, from: $0) - 1]
            } ?? ""
            var states: [String] = []
            if day.deleted { states.append("deleted") }
            if day.edited { states.append("edited") }
            if day.ongoing { states.append("ongoing") }
            if states.isEmpty { states = [day.workDuration > 0 ? "recorded" : "no_record"] }
            let included = PeriodSummary.includes(day, today: today, includeToday: includeToday)
            let hours = String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), day.workDuration / 3_600)
            return [day.date, weekday,
                    day.firstUnlock.map(timestamps.string(from:)) ?? "",
                    day.lastLock.map(timestamps.string(from:)) ?? "",
                    hours, states.joined(separator: ";"), included ? "true" : "false",
                    "first_start_to_last_end_including_breaks;timestamps=UTC;date=recorded_local_day"]
                .map(escape).joined(separator: ",")
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private static func escape(_ value: String) -> String {
        if value.contains(",") || value.contains("\"") || value.contains("\n") || value.contains("\r") {
            return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return value
    }
}
