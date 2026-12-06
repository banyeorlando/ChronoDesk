import Foundation

public struct WorkEvent: Equatable, Sendable {
    public enum Kind: String, Sendable {
        case unlock
        case lock
    }

    public let timestamp: Date
    public let kind: Kind
    public let source: String
    /// Persisted insertion order, independent of adjustments to the system clock.
    public let sequence: Int64?

    public init(timestamp: Date, kind: Kind, source: String, sequence: Int64? = nil) {
        self.timestamp = timestamp
        self.kind = kind
        self.source = source
        self.sequence = sequence
    }
}

public struct DayOverride: Equatable, Sendable {
    public let start: Date?
    public let end: Date?

    public init(start: Date?, end: Date?) {
        self.start = start
        self.end = end
    }
}

public enum WorkConfirmation: Equatable, Sendable {
    case notRequired
    case required
    case confirmed

    static func metadataKey(for date: String) -> String { "workConfirmation.\(date)" }
}

public struct DayStats: Equatable, Sendable {
    public let date: String
    public let workDuration: TimeInterval
    public let firstUnlock: Date?
    public let lastLock: Date?
    public let ongoing: Bool
    public let edited: Bool
    public let deleted: Bool
    public let overrideStart: Date?
    public let overrideEnd: Date?
    public let workConfirmation: WorkConfirmation

    public init(
        date: String,
        workDuration: TimeInterval,
        firstUnlock: Date? = nil,
        lastLock: Date? = nil,
        ongoing: Bool = false,
        edited: Bool = false,
        deleted: Bool = false,
        overrideStart: Date? = nil,
        overrideEnd: Date? = nil,
        workConfirmation: WorkConfirmation = .notRequired
    ) {
        self.date = date
        self.workDuration = workDuration
        self.firstUnlock = firstUnlock
        self.lastLock = lastLock
        self.ongoing = ongoing
        self.edited = edited
        self.deleted = deleted
        self.overrideStart = overrideStart
        self.overrideEnd = overrideEnd
        self.workConfirmation = workConfirmation
    }
}

public struct WeekAverage: Equatable, Sendable {
    public let averageDuration: TimeInterval
    public let days: Int
    public let includesToday: Bool
}
