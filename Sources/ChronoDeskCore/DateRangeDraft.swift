import Foundation

/// Unapplied dates stay separate from the history selection until the user confirms them.
public struct DateRangeDraft: Sendable {
    public enum ValidationError: Error, Equatable {
        case invalidStart
        case invalidEnd
        case reversed
        case future
    }

    public private(set) var startText: String
    public private(set) var endText: String
    public private(set) var awaitingEnd = false
    private let calendar: LocalDayCalendar

    public init(range: DateRange, calendar: LocalDayCalendar) {
        startText = range.from
        endText = range.through
        self.calendar = calendar
    }

    public mutating func updateText(start: String, end: String) {
        startText = start
        endText = end
        awaitingEnd = false
    }

    public mutating func select(_ date: Date) {
        let date = calendar.dateString(date)
        if awaitingEnd {
            endText = max(startText, date)
            startText = min(startText, date)
            awaitingEnd = false
        } else {
            startText = date
            endText = ""
            awaitingEnd = true
        }
    }

    public func validatedRange(today: String) throws -> DateRange {
        let start = startText.trimmingCharacters(in: .whitespacesAndNewlines)
        let end = endText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (try? calendar.date(from: start)) != nil else { throw ValidationError.invalidStart }
        guard (try? calendar.date(from: end)) != nil else { throw ValidationError.invalidEnd }
        guard start <= end else { throw ValidationError.reversed }
        guard end <= today else { throw ValidationError.future }
        return DateRange(from: start, through: end)
    }
}
