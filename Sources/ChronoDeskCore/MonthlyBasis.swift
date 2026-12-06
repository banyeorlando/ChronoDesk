/// Attendance periods belong to the month containing their final day.
public enum MonthlyBasis: String, Codable, Sendable {
    case calendarMonth
    case attendance
}
