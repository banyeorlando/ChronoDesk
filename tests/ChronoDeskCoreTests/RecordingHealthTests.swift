import Foundation
import Testing
@testable import ChronoDeskCore

@Test func recordingFailureRemainsVisibleAfterSuccessfulHeartbeat() {
    var health = RecordingHealth()
    let failure = NSError(domain: "test", code: 1, userInfo: [NSLocalizedDescriptionKey: "磁盘写入失败"])
    let error = health.attempt(source: "锁屏记录") { throw failure }
    #expect(error != nil)
    #expect(health.warning?.contains("锁屏记录") == true)
    #expect(health.warning?.contains("磁盘写入失败") == true)
    #expect(health.attempt(source: "心跳") {} == nil)
    #expect(health.warning != nil)
    health.acknowledge()
    #expect(health.warning == nil)
}

@Test func healthyRecordingDoesNotRaiseWarning() {
    var health = RecordingHealth()
    var recorded = false
    #expect(health.attempt(source: "解锁记录") { recorded = true } == nil)
    #expect(recorded)
    #expect(health.warning == nil)
}

@Test func recordingHealthTracksTheUnacknowledgedFailureWindow() {
    var health = RecordingHealth()
    let first = Date(timeIntervalSince1970: 1_790_000_000)
    let last = first.addingTimeInterval(86_400)
    let failure = NSError(domain: "test", code: 1)
    health.attempt(source: "解锁", now: first) { throw failure }
    health.attempt(source: "心跳", now: first.addingTimeInterval(100)) {}
    #expect(health.firstFailureAt == first)
    #expect(health.lastFailureAt == first)
    health.attempt(source: "锁屏", now: last) { throw failure }
    #expect(health.firstFailureAt == first)
    #expect(health.lastFailureAt == last)
    health.acknowledge()
    #expect(health.firstFailureAt == nil)
    #expect(health.lastFailureAt == nil)
    health.attempt(source: "解锁", now: last) { throw failure }
    #expect(health.firstFailureAt == last)
}
