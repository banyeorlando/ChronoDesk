import Foundation

/// Predicts today's work needed to reach the rolling seven-day average over recorded days plus today.
public struct WeeklyGoalProgress: Equatable, Sendable {
    public let targetDuration: TimeInterval
    public let requiredTodayDuration: TimeInterval
    public let remainingDuration: TimeInterval
    public let projectedAverageDuration: TimeInterval
    public let completedDays: Int
    public let todayDeleted: Bool
    public let todayNeedsConfirmation: Bool
    public let isEnabled: Bool

    public static func range(containing date: Date, calendar: LocalDayCalendar = LocalDayCalendar()) -> DateRange {
        DateRange(from: calendar.dateString(calendar.addingDays(-6, to: date)), through: calendar.dateString(date))
    }

    public init(stats: [DayStats], today: String, targetHours: Double,
                calendar: LocalDayCalendar = LocalDayCalendar()) {
        // Goals are configured in minutes; use whole seconds so exact targets stay met.
        targetDuration = (AppSettings.normalizedWeeklyGoalHours(targetHours) * 3600).rounded()
        isEnabled = targetDuration > 0
        let todayStats = stats.first { $0.date == today }
        todayDeleted = todayStats?.deleted ?? false
        todayNeedsConfirmation = todayStats?.workConfirmation == .required
        let range = (try? calendar.date(from: today)).map { Self.range(containing: $0, calendar: calendar) }
        let completed = stats.filter { day in
            guard let range else { return false }
            return day.date >= range.from && day.date < today
                && (try? calendar.date(from: day.date)) != nil
                && !day.deleted && day.workConfirmation != .required && day.workDuration.isFinite && day.workDuration > 0
        }
        completedDays = completed.count
        guard isEnabled, !todayDeleted, range != nil else {
            requiredTodayDuration = 0
            remainingDuration = 0
            projectedAverageDuration = 0
            return
        }
        let pastTotal = completed.reduce(0) { $0 + $1.workDuration }
        if todayNeedsConfirmation {
            requiredTodayDuration = 0
            remainingDuration = 0
            projectedAverageDuration = completedDays > 0 ? pastTotal / Double(completedDays) : 0
            return
        }
        let recordedTodayDuration = todayStats?.workDuration ?? 0
        let todayDuration = recordedTodayDuration.isFinite && recordedTodayDuration > 0 ? recordedTodayDuration : 0
        let prospectiveDays = Double(completedDays + 1)
        requiredTodayDuration = max(0, targetDuration * prospectiveDays - pastTotal)
        remainingDuration = max(0, requiredTodayDuration - todayDuration)
        projectedAverageDuration = (pastTotal + todayDuration) / prospectiveDays
    }
}
