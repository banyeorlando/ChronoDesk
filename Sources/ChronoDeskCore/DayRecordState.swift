import Foundation

/// Only user choices are restored by undo; automatic events remain intact.
public struct DayRecordState: Equatable, Sendable {
    public let override: DayOverride?
    public let suppressed: Bool

    public init(override: DayOverride?, suppressed: Bool) {
        self.override = override
        self.suppressed = suppressed
    }
}
