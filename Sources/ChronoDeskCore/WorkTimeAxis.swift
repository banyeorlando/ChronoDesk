import Foundation

/// Shared local clock coordinates for every row in the selected period.
public struct WorkTimeAxis: Equatable, Sendable {
    public let startHour: Int
    public var ticks: [Int] { Array(stride(from: startHour, through: 24, by: 3)) }

    public init(stats: [DayStats], today: String, calendar: LocalDayCalendar) {
        let firstHour = stats.compactMap { day -> Int? in
            guard !day.deleted, day.workConfirmation != .required, day.date <= today,
                  day.workDuration.isFinite, day.workDuration > 0,
                  let start = day.firstUnlock, let end = day.lastLock, end > start else { return nil }
            return calendar.calendar.component(.hour, from: start)
        }.min() ?? 9
        startHour = min(9, max(0, firstHour / 3 * 3))
    }

    public func fraction(at value: Date, on date: String, calendar: LocalDayCalendar) -> Double? {
        guard let interval = try? calendar.dayInterval(for: date) else { return nil }
        if value <= interval.start { return 0 }
        if value >= interval.end { return 1 }
        let components = calendar.calendar.dateComponents([.hour, .minute, .second], from: value)
        let hours = components.hour ?? 0
        let minutes = components.minute ?? 0
        let seconds = Double(hours * 3600 + minutes * 60 + (components.second ?? 0))
        return min(1, max(0, (seconds - Double(startHour * 3600)) / Double((24 - startHour) * 3600)))
    }
}
