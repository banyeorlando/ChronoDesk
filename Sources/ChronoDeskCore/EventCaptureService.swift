import Foundation

public final class EventCaptureService: @unchecked Sendable {
    private let store: EventStoreProtocol
    private let now: @Sendable () -> Date

    public init(
        store: EventStoreProtocol,
        now: @escaping @Sendable () -> Date = Date.init
    ) {
        self.store = store
        self.now = now
    }

    public func reconcileOnStartup(screenLocked: Bool) throws {
        let current = now()
        if let last = try store.lastEvent(), last.kind == .unlock {
            let heartbeat = try store.metadata("lastHeartbeat")
                .flatMap(Int64.init)
                .map { Date(timeIntervalSince1970: Double($0) / 1_000) }
            let closeAt = min(current, max(heartbeat ?? last.timestamp, last.timestamp))
            try append(.lock, at: closeAt, source: "app:reconcile", deduplicate: false)
        }
        guard !screenLocked else { return }
        try recordUnlock(source: "app:startup", at: current)
    }

    public func recordUnlock(source: String, at timestamp: Date? = nil) throws {
        try append(.unlock, at: timestamp ?? now(), source: source)
    }

    public func recordLock(source: String, at timestamp: Date? = nil) throws {
        try append(.lock, at: timestamp ?? now(), source: source)
    }

    public func heartbeat() throws {
        try touch(now())
    }

    private func append(
        _ kind: WorkEvent.Kind,
        at timestamp: Date,
        source: String,
        deduplicate: Bool = true
    ) throws {
        if deduplicate, let last = try store.lastEvent(), last.kind == kind,
           timestamp >= last.timestamp {
            try touch(timestamp)
            return
        }
        try store.append(WorkEvent(timestamp: timestamp, kind: kind, source: source))
        try touch(timestamp)
    }

    private func touch(_ timestamp: Date) throws {
        let milliseconds = Int64((timestamp.timeIntervalSince1970 * 1_000).rounded())
        try store.setMetadata("lastHeartbeat", value: String(milliseconds))
    }
}
