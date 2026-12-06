import Foundation
import Testing
@testable import ChronoDeskCore

private final class MemoryEventStore: EventStoreProtocol, @unchecked Sendable {
    var storedEvents: [WorkEvent] = []
    var metadataValues: [String: String] = [:]

    func append(_ event: WorkEvent) throws { storedEvents.append(event) }
    func lastEvent() throws -> WorkEvent? { storedEvents.last }
    func events(from: Date, through: Date) throws -> [WorkEvent] { storedEvents }
    func metadata(_ key: String) throws -> String? { metadataValues[key] }
    func setMetadata(_ key: String, value: String) throws { metadataValues[key] = value }
    func override(for date: String) throws -> DayOverride? { nil }
    func overrides(from: String, through: String) throws -> [String: DayOverride] { [:] }
    func setOverride(_ date: String, override: DayOverride?) throws {}
    func setOverrideAndRestoreDay(_ date: String, override: DayOverride?) throws {}
    func suppressedDays(from: String, through: String) throws -> Set<String> { [] }
    func suppressDayAndClearOverride(_ date: String) throws {}
    func restoreAutomaticStats(_ date: String) throws {}
}

@Test func startupReconcilesDanglingUnlockAtLastHeartbeat() throws {
    let store = MemoryEventStore()
    let unlock = Date(timeIntervalSince1970: 100)
    let heartbeat = Date(timeIntervalSince1970: 150)
    let now = Date(timeIntervalSince1970: 200)
    store.storedEvents = [WorkEvent(timestamp: unlock, kind: .unlock, source: "test")]
    store.metadataValues["lastHeartbeat"] = "150000"
    let capture = EventCaptureService(store: store, now: { now })

    try capture.reconcileOnStartup(screenLocked: false)

    #expect(store.storedEvents.map(\.kind) == [.unlock, .lock, .unlock])
    #expect(store.storedEvents[1].timestamp == heartbeat)
    #expect(store.storedEvents[1].source == "app:reconcile")
    #expect(store.storedEvents[2].timestamp == now)
}

@Test func lockedStartupDoesNotCreateAnUnlock() throws {
    let store = MemoryEventStore()
    let capture = EventCaptureService(
        store: store,
        now: { Date(timeIntervalSince1970: 200) }
    )

    try capture.reconcileOnStartup(screenLocked: true)

    #expect(store.storedEvents.isEmpty)
}

@Test func duplicatePowerEventsAreNotPersisted() throws {
    let store = MemoryEventStore()
    let capture = EventCaptureService(
        store: store,
        now: { Date(timeIntervalSince1970: 200) }
    )

    try capture.recordUnlock(source: "screen:unlock")
    try capture.recordUnlock(source: "workspace:active")
    try capture.recordLock(source: "screen:lock")
    try capture.recordLock(source: "workspace:inactive")

    #expect(store.storedEvents.map(\.kind) == [.unlock, .lock])
}

@Test func databaseLocationPrefersTheExistingLowercaseElectronDirectory() throws {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("chronodesk-location-tests-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    let legacy = root.appendingPathComponent("chronodesk/chronodesk.db")
    try FileManager.default.createDirectory(
        at: legacy.deletingLastPathComponent(),
        withIntermediateDirectories: true
    )
    #expect(FileManager.default.createFile(atPath: legacy.path, contents: Data()))

    let resolved = DatabaseLocation.resolve(applicationSupport: root)

    #expect(resolved == legacy)
}

@Test func databaseLocationAllowsAnExplicitSmokeTestDatabase() {
    let explicit = "/tmp/chronodesk-smoke/chronodesk.db"

    let resolved = DatabaseLocation.resolve(
        environment: ["CHRONODESK_DATABASE_PATH": explicit]
    )

    #expect(resolved.path == explicit)
}

@Test func runtimePolicyOnlyAllowsMultipleInstancesForAnExplicitSmokeTest() {
    #expect(RuntimePolicy.allowsMultipleInstances(
        environment: ["CHRONODESK_ALLOW_MULTIPLE_INSTANCES": "1"]
    ))
    #expect(!RuntimePolicy.allowsMultipleInstances(environment: [:]))
}

@Test func runtimePolicyOnlyOpensHistoryForAnExplicitSmokeTest() {
    #expect(RuntimePolicy.opensHistoryAtLaunch(
        environment: ["CHRONODESK_OPEN_HISTORY": "1"]
    ))
    #expect(!RuntimePolicy.opensHistoryAtLaunch(environment: [:]))
}

@Test func runtimePolicyExposesOnlyAnExplicitSnapshotPath() {
    #expect(RuntimePolicy.historySnapshotPath(
        environment: ["CHRONODESK_HISTORY_SNAPSHOT_PATH": "/tmp/history.png"]
    ) == "/tmp/history.png")
    #expect(RuntimePolicy.historySnapshotPath(environment: [:]) == nil)
}
