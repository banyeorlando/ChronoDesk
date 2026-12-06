import Foundation

public enum WorkGoalKind: String, CaseIterable, Hashable, Codable, Sendable {
    case daily
    case weekly
}

/// Describes completion under the existing first-unlock to last-lock work-time basis.
public struct GoalForecast: Equatable, Sendable {
    public enum State: Sendable {
        case disabled
        case deleted
        case unconfirmed
        case unavailable
        case notStarted
        case ended
        case locked
        case beyondDay
        case estimated
        case met
    }

    public let state: State
    public let estimatedAt: Date?
    public let remainingDuration: TimeInterval

    public init(today: DayStats, requiredTodayDuration: TimeInterval, enabled: Bool, now: Date,
                recordingHealthy: Bool = true, calendar: LocalDayCalendar = LocalDayCalendar()) {
        var result: State
        var estimate: Date?
        var remaining: TimeInterval = 0
        if !enabled {
            result = .disabled
        } else if today.deleted {
            result = .deleted
        } else if today.workConfirmation == .required {
            result = .unconfirmed
        } else if !recordingHealthy || today.date != calendar.dateString(now)
                    || !requiredTodayDuration.isFinite || requiredTodayDuration < 0
                    || !today.workDuration.isFinite || today.workDuration < 0 {
            result = .unavailable
        } else {
            remaining = max(0, requiredTodayDuration - today.workDuration)
            if remaining == 0 {
                result = .met
            } else if today.firstUnlock == nil || today.lastLock == nil {
                result = .notStarted
            } else if today.overrideEnd != nil {
                result = .ended
            } else if !today.ongoing {
                result = .locked
            } else if let day = try? calendar.dayInterval(for: today.date) {
                let candidate = now.addingTimeInterval(remaining)
                if candidate >= day.end {
                    result = .beyondDay
                } else {
                    result = .estimated
                    estimate = candidate
                }
            } else {
                result = .unavailable
            }
        }
        state = result
        estimatedAt = estimate
        remainingDuration = remaining
    }
}
