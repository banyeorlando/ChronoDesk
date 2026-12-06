import Foundation
import SQLite3
import Testing
@testable import ChronoDeskCore

private func withBackupStore(_ body: (SQLiteEventStore, URL) throws -> Void) throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("chronodesk-backup-tests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let store = try SQLiteEventStore(path: directory.appendingPathComponent("live.sqlite").path)
    defer {
        store.close()
        try? FileManager.default.removeItem(at: directory)
    }
    try body(store, directory)
}

private func withRawDatabase(_ url: URL, body: (OpaquePointer) throws -> Void) throws {
    var database: OpaquePointer?
    guard sqlite3_open(url.path, &database) == SQLITE_OK, let database else {
        throw SQLiteStoreError.open("test database unavailable")
    }
    defer { sqlite3_close_v2(database) }
    try body(database)
}

@Test func backupRestoresAllPersistedStateAndKeepsTheLiveConnectionWritable() throws {
    try withBackupStore { store, directory in
        let timestamp = Date(timeIntervalSince1970: 1_790_000_000)
        let override = DayOverride(start: timestamp, end: timestamp.addingTimeInterval(3_600))
        try store.append(WorkEvent(timestamp: timestamp, kind: .unlock, source: "backup-test"))
        try store.setMetadata("settings", value: "original")
        try store.setOverride("2026-09-28", override: override)
        try store.suppressDayAndClearOverride("2026-09-27")
        let backup = directory.appendingPathComponent("backup.sqlite")
        try store.backup(to: backup)
        let header = try Data(contentsOf: backup)
        // SQLite header bytes 18 and 19 select rollback journal (1), not WAL (2).
        #expect(Array(header[18...19]) == [1, 1])
        #expect(!FileManager.default.fileExists(atPath: backup.path + "-wal"))
        #expect(!FileManager.default.fileExists(atPath: backup.path + "-shm"))
        try store.setMetadata("settings", value: "changed")
        try store.restoreAutomaticStats("2026-09-27")
        try store.setOverride("2026-09-28", override: nil)
        try store.append(WorkEvent(timestamp: timestamp.addingTimeInterval(1), kind: .lock, source: "later"))

        try store.restore(from: backup)
        #expect(try store.metadata("settings") == "original")
        #expect(try store.override(for: "2026-09-28") == override)
        #expect(try store.suppressedDays(from: "2026-09-01", through: "2026-09-30") == ["2026-09-27"])
        #expect(try store.lastEvent()?.source == "backup-test")
        try store.append(WorkEvent(timestamp: timestamp.addingTimeInterval(2), kind: .lock, source: "after-restore"))
        #expect(try store.lastEvent()?.sequence == 2)

        let independent = try SQLiteEventStore(path: directory.appendingPathComponent("live.sqlite").path)
        defer { independent.close() }
        #expect(try independent.lastEvent()?.source == "after-restore")
        let backupReader = try SQLiteEventStore(path: backup.path)
        defer { backupReader.close() }
        #expect(try backupReader.lastEvent()?.source == "backup-test")
    }
}

@Test func restoreRejectsCorruptAndUnrelatedDatabasesWithoutChangingLiveData() throws {
    try withBackupStore { store, directory in
        try store.setMetadata("preserved", value: "yes")
        let bad = directory.appendingPathComponent("corrupt.sqlite")
        try Data("not a database".utf8).write(to: bad)
        #expect(throws: (any Error).self) { try store.restore(from: bad) }
        let unrelated = directory.appendingPathComponent("unrelated.sqlite")
        try withRawDatabase(unrelated) { database in
            #expect(sqlite3_exec(database, "CREATE TABLE messages (body TEXT)", nil, nil, nil) == SQLITE_OK)
        }
        #expect(throws: (any Error).self) { try store.restore(from: unrelated) }
        let missing = directory.appendingPathComponent("missing.sqlite")
        #expect(throws: (any Error).self) { try store.restore(from: missing) }
        #expect(!FileManager.default.fileExists(atPath: missing.path))
        #expect(try store.metadata("preserved") == "yes")
    }
}

@Test func backupAndRestoreRejectLiveDatabaseAliasesAndSidecars() throws {
    try withBackupStore { store, directory in
        try store.setMetadata("preserved", value: "yes")
        let live = directory.appendingPathComponent("live.sqlite")
        for suffix in ["", "-wal", "-shm", "-journal"] {
            let path = URL(fileURLWithPath: live.path + suffix)
            #expect(throws: (any Error).self) { try store.backup(to: path) }
            #expect(throws: (any Error).self) { try store.restore(from: path) }
        }
        let alias = directory.appendingPathComponent("alias.sqlite")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: live)
        #expect(throws: (any Error).self) { try store.restore(from: alias) }
        #expect(try store.metadata("preserved") == "yes")
    }
}

@Test func restoreRejectsAnExistingHardlinkToTheLiveDatabase() throws {
    try withBackupStore { store, directory in
        try store.setMetadata("preserved", value: "yes")
        store.close()
        let live = directory.appendingPathComponent("live.sqlite")
        let hardlink = directory.appendingPathComponent("hardlink.sqlite")
        // Apple's SQLite reports I/O errors after live hardlink changes on this
        // filesystem. Create the alias before opening so the test isolates the
        // restore guard rather than the filesystem's open-file behavior.
        try FileManager.default.linkItem(at: live, to: hardlink)
        let reopened = try SQLiteEventStore(path: live.path)
        defer { reopened.close() }
        #expect(throws: (any Error).self) { try reopened.backup(to: hardlink) }
        #expect(throws: (any Error).self) { try reopened.restore(from: hardlink) }
        #expect(try reopened.metadata("preserved") == "yes")
    }
}

@Test func backupDoesNotOverwriteAnExistingFile() throws {
    try withBackupStore { store, directory in
        let backup = directory.appendingPathComponent("existing.sqlite")
        let content = Data("keep me".utf8)
        try content.write(to: backup)
        #expect(throws: (any Error).self) { try store.backup(to: backup) }
        #expect(try Data(contentsOf: backup) == content)
    }
}

@Test func backupValidatesItsSnapshotBeforePublishingIt() throws {
    try withBackupStore { store, directory in
        try withRawDatabase(directory.appendingPathComponent("live.sqlite")) { database in
            #expect(sqlite3_exec(database, "INSERT INTO events (ts, type, source) VALUES (1, 'invalid', 'test')", nil, nil, nil) == SQLITE_OK)
        }
        let backup = directory.appendingPathComponent("backup.sqlite")
        #expect(throws: (any Error).self) { try store.backup(to: backup) }
        #expect(!FileManager.default.fileExists(atPath: backup.path))
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).allSatisfy {
            !$0.hasPrefix(".chronodesk-backup-")
        })
    }
}

@Test func failedRestoreWithLockedDestinationPreservesCurrentData() throws {
    try withBackupStore { store, directory in
        let backup = directory.appendingPathComponent("backup.sqlite")
        try store.setMetadata("version", value: "backup")
        try store.backup(to: backup)
        try store.setMetadata("version", value: "current")
        try withRawDatabase(directory.appendingPathComponent("live.sqlite")) { database in
            #expect(sqlite3_exec(database, "BEGIN IMMEDIATE", nil, nil, nil) == SQLITE_OK)
            defer { sqlite3_exec(database, "ROLLBACK", nil, nil, nil) }
            #expect(throws: (any Error).self) { try store.restore(from: backup) }
        }
        #expect(try store.metadata("version") == "current")
    }
}

@Test func restoreRejectsIncompleteSchemaAndUnknownEventKinds() throws {
    try withBackupStore { store, directory in
        let backup = directory.appendingPathComponent("backup.sqlite")
        try store.setMetadata("version", value: "current")
        try store.backup(to: backup)
        try withRawDatabase(backup) { database in
            #expect(sqlite3_exec(database, "INSERT INTO events (ts, type, source) VALUES (1, 'unknown', 'test')", nil, nil, nil) == SQLITE_OK)
        }
        #expect(throws: (any Error).self) { try store.restore(from: backup) }
        try withRawDatabase(backup) { database in
            #expect(sqlite3_exec(database, "DELETE FROM events; DROP TABLE suppressed_days", nil, nil, nil) == SQLITE_OK)
        }
        #expect(throws: (any Error).self) { try store.restore(from: backup) }
        #expect(try store.metadata("version") == "current")
    }
}

@Test func restoreDayStateRestoresOverrideAndSuppressionTogether() throws {
    try withBackupStore { store, directory in
        let day = "2026-09-28"
        let override = DayOverride(start: Date(timeIntervalSince1970: 1_790_000_000), end: nil)
        try store.setOverride(day, override: override)
        try store.suppressDayAndClearOverride(day)
        try store.restoreDayState(day, override: override, suppressed: false)
        #expect(try store.override(for: day) == override)
        #expect(try store.suppressedDays(from: day, through: day).isEmpty)
        try store.restoreDayState(day, override: override, suppressed: true)
        #expect(try store.override(for: day) == override)
        #expect(try store.suppressedDays(from: day, through: day) == [day])

        try withRawDatabase(directory.appendingPathComponent("live.sqlite")) { database in
            #expect(sqlite3_exec(database, "CREATE TRIGGER fail_restore BEFORE DELETE ON suppressed_days BEGIN SELECT RAISE(ABORT, 'test'); END", nil, nil, nil) == SQLITE_OK)
        }
        #expect(throws: (any Error).self) { try store.restoreDayState(day, override: nil, suppressed: false) }
        #expect(try store.override(for: day) == override)
        #expect(try store.suppressedDays(from: day, through: day) == [day])
    }
}
