import Foundation

/// A complete period is published together, so export never combines old rows with a new range.
public struct HistorySnapshot: Sendable {
    public let range: DateRange
    public let stats: [DayStats]
    public let average: WeekAverage
    public let summary: PeriodSummary
    public let previousSummary: PeriodSummary?
}

public struct HistoryState: Sendable {
    public private(set) var snapshot: HistorySnapshot?
    public private(set) var settings: AppSettings

    public init(settings: AppSettings = AppSettings()) {
        self.settings = settings
    }

    public mutating func reload(
        selection: HistorySelection,
        dashboard: DashboardService,
        settingsRepository: SettingsRepository,
        now: Date = Date()
    ) throws {
        // Invalidate export immediately, including when any part of the next load fails.
        snapshot = nil
        let loadedSettings = try settingsRepository.load()
        let range = selection.range
        var previousSelection = selection
        previousSelection.move(by: -1)
        let previousRange = previousSelection.range
        let combined = try dashboard.range(from: previousRange.from, through: range.through, now: now)
        let stats = combined.filter { $0.date >= range.from && $0.date <= range.through }
        let today = dashboard.calendar.dateString(now)
        let summary = PeriodSummary(stats: stats, today: today,
                                    includeToday: loadedSettings.includeTodayInAverage)
        let previous = PeriodSummary(
            stats: combined.filter { $0.date >= previousRange.from && $0.date <= previousRange.through },
            today: today, includeToday: loadedSettings.includeTodayInAverage
        )
        let average = WeekAverage(averageDuration: summary.averageDuration,
                                  days: summary.days, includesToday: summary.includesToday)
        settings = loadedSettings
        snapshot = HistorySnapshot(range: range, stats: stats, average: average,
                                   summary: summary, previousSummary: previous.days > 0 ? previous : nil)
    }

    public mutating func saveIncludeToday(_ value: Bool, repository: SettingsRepository) throws {
        var candidate = try repository.load()
        candidate.includeTodayInAverage = value
        try repository.save(candidate)
        settings = candidate
    }

    public mutating func saveDailyGoalHours(_ value: Double, repository: SettingsRepository) throws {
        var candidate = try repository.load()
        candidate.dailyGoalHours = AppSettings.normalizedDailyGoalHours(value)
        try repository.save(candidate)
        settings = candidate
    }

    public mutating func saveMonthlyBasis(_ value: MonthlyBasis, repository: SettingsRepository) throws {
        var candidate = try repository.load()
        candidate.monthlyBasis = value
        try repository.save(candidate)
        settings = candidate
    }

    public mutating func saveWeeklyGoalHours(_ value: Double, repository: SettingsRepository) throws {
        var candidate = try repository.load()
        candidate.weeklyGoalHours = AppSettings.normalizedWeeklyGoalHours(value)
        try repository.save(candidate)
        settings = candidate
    }
}

public struct ManualEditFailure: Sendable {
    public let title: String
    public let message: String

    public init(error: any Error) {
        if let validationError = error as? ChronoDeskError, validationError == .invalidOverride {
            title = "时间范围无效"
            message = "下班时间必须晚于上班时间，并且都在所选日期内。"
        } else {
            title = "保存失败"
            message = "未能保存调整，请重试。\n\(String(describing: error))"
        }
    }
}
