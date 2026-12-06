import Foundation

public struct MonthlyTrend: Sendable {
    public let month: String
    public let anchor: Date
    public let summary: PeriodSummary
    public let isCurrentMonth: Bool
}

extension DashboardService {
    /// Loads all months in one query, and preserves the same inclusion rules as history.
    public func monthlyTrend(count: Int = 6, now: Date = Date(), includeToday: Bool,
                             basis: MonthlyBasis = .calendarMonth) throws -> [MonthlyTrend] {
        guard (1...24).contains(count) else { throw ChronoDeskError.invalidDateRange }
        let current = calendar.currentMonthlyAnchor(now: now, basis: basis)
        guard let first = calendar.calendar.date(byAdding: .month, value: -(count - 1), to: current) else {
            throw ChronoDeskError.invalidDateRange
        }
        let today = calendar.dateString(now)
        let firstRange = calendar.monthlyRange(containing: first, basis: basis)
        let stats = try range(from: firstRange.from, through: today, now: now)
        return (0..<count).compactMap { index in
            guard let anchor = calendar.calendar.date(byAdding: .month, value: index, to: first) else { return nil }
            let range = calendar.monthlyRange(containing: anchor, basis: basis)
            return MonthlyTrend(month: String(calendar.dateString(anchor).prefix(7)), anchor: anchor,
                summary: PeriodSummary(stats: stats.filter { $0.date >= range.from && $0.date <= range.to },
                                       today: today, includeToday: includeToday),
                isCurrentMonth: anchor == current)
        }
    }
}
