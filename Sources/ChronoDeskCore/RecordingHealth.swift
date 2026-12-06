import Foundation

/// A successful heartbeat cannot repair a previously missed lock/unlock event.
/// Keep the warning until the user has reviewed their history and acknowledged it.
public struct RecordingHealth {
    public private(set) var warning: String?
    public private(set) var firstFailureAt: Date?
    public private(set) var lastFailureAt: Date?

    public init() {}

    @discardableResult
    public mutating func attempt(source: String, now: Date = Date(), operation: () throws -> Void) -> (any Error)? {
        do {
            try operation()
            return nil
        } catch {
            warning = "\(source)失败：\(error.localizedDescription)"
            if firstFailureAt == nil { firstFailureAt = now }
            lastFailureAt = now
            return error
        }
    }

    public mutating func acknowledge() {
        warning = nil
        firstFailureAt = nil
        lastFailureAt = nil
    }
}
