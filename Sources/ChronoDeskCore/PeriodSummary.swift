import Foundation

/// All period metrics share the same eligible days and work-duration basis.
public struct PeriodSummary: Equatable, Sendable {
    public let averageDuration: TimeInterval
    public let totalDuration: TimeInterval
    public let days: Int
    public let includesToday: Bool

    public init(stats: [DayStats], today: String, includeToday: Bool) {
        let included = stats.filter {
            Self.includes($0, today: today, includeToday: includeToday)
        }
        totalDuration = included.reduce(0) { $0 + $1.workDuration }
        days = included.count
        averageDuration = days > 0 ? totalDuration / Double(days) : 0
        includesToday = included.contains { $0.date == today }
    }

    public static func includes(_ day: DayStats, today: String, includeToday: Bool) -> Bool {
        !day.deleted && day.workConfirmation != .required && day.workDuration.isFinite && day.workDuration > 0
            && (day.date < today || (includeToday && day.date == today))
    }
}
