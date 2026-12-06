import Foundation

public enum ChronoDeskError: Error, Equatable {
    case invalidDate(String)
    case invalidDateRange
    case invalidOverride
}

public struct LocalDayCalendar: Sendable {
    public let calendar: Calendar

    public init(timeZone: TimeZone = .current) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US_POSIX")
        calendar.timeZone = timeZone
        self.calendar = calendar
    }

    public func date(from text: String) throws -> Date {
        let fields = text.split(separator: "-", omittingEmptySubsequences: false)
        guard fields.count == 3,
              let year = Int(fields[0]),
              let month = Int(fields[1]),
              let day = Int(fields[2]) else {
            throw ChronoDeskError.invalidDate(text)
        }
        let components = DateComponents(
            calendar: calendar,
            timeZone: calendar.timeZone,
            year: year,
            month: month,
            day: day,
            hour: 0,
            minute: 0,
            second: 0
        )
        guard let value = components.date, dateString(value) == text else {
            throw ChronoDeskError.invalidDate(text)
        }
        return value
    }

    public func dateString(_ date: Date) -> String {
        let values = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", values.year!, values.month!, values.day!)
    }

    public func dayInterval(for text: String) throws -> DateInterval {
        let start = try date(from: text)
        guard let end = calendar.date(byAdding: .day, value: 1, to: start) else {
            throw ChronoDeskError.invalidDate(text)
        }
        return DateInterval(start: start, end: end)
    }

    public func addingDays(_ days: Int, to date: Date) -> Date {
        calendar.date(byAdding: .day, value: days, to: date)!
    }

    public func isWeekend(_ date: String) throws -> Bool {
        let weekday = calendar.component(.weekday, from: try self.date(from: date))
        return weekday == 1 || weekday == 7
    }

    public func dateStrings(from: String, through: String) throws -> [String] {
        var cursor = try date(from: from)
        let end = try date(from: through)
        guard cursor <= end else { throw ChronoDeskError.invalidDateRange }
        var output: [String] = []
        while cursor <= end {
            output.append(dateString(cursor))
            cursor = addingDays(1, to: cursor)
        }
        return output
    }

    public func weekRange(containing date: Date) -> (from: String, to: String) {
        let weekday = calendar.component(.weekday, from: date)
        let daysFromMonday = (weekday + 5) % 7
        let start = calendar.startOfDay(for: addingDays(-daysFromMonday, to: date))
        return (dateString(start), dateString(addingDays(6, to: start)))
    }

    public func monthRange(containing date: Date) -> (from: String, to: String) {
        let interval = calendar.dateInterval(of: .month, for: date)!
        return (dateString(interval.start), dateString(addingDays(-1, to: interval.end)))
    }

    public func addingMonths(_ months: Int, to date: Date) -> Date {
        let start = calendar.dateInterval(of: .month, for: date)!.start
        return calendar.date(byAdding: .month, value: months, to: start)!
    }

    /// The anchor identifies the ending month, regardless of its day component.
    public func monthlyRange(containing anchor: Date, basis: MonthlyBasis) -> (from: String, to: String) {
        switch basis {
        case .calendarMonth:
            return monthRange(containing: anchor)
        case .attendance:
            let monthStart = addingMonths(0, to: anchor)
            let previousMonthStart = addingMonths(-1, to: anchor)
            return (dateString(addingDays(19, to: previousMonthStart)),
                    dateString(addingDays(18, to: monthStart)))
        }
    }

    /// Finds the ending-month anchor for the period containing the current local day.
    public func currentMonthlyAnchor(now: Date, basis: MonthlyBasis) -> Date {
        let nextMonth = basis == .attendance && calendar.component(.day, from: now) >= 20
        return addingMonths(nextMonth ? 1 : 0, to: now)
    }
}
