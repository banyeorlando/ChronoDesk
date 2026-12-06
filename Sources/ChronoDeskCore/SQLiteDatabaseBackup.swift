import Foundation
import SQLite3

/// SQLite's backup API commits the destination only when every page was copied.
/// Finishing an incomplete backup rolls its destination transaction back.
enum SQLiteDatabaseBackup {
    static func backup(_ database: OpaquePointer, to url: URL) throws {
        try validateExternalURL(url, database: database)
        let manager = FileManager.default
        guard !manager.fileExists(atPath: url.path) else {
            throw SQLiteStoreError.execution("备份文件已存在，请选择新文件名")
        }
        let staging = url.deletingLastPathComponent()
            .appendingPathComponent(".chronodesk-backup-\(UUID().uuidString).sqlite")
        defer {
            for suffix in ["", "-wal", "-shm", "-journal"] {
                try? manager.removeItem(atPath: staging.path + suffix)
            }
        }
        let destination = try open(staging.path, flags: SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE)
        do {
            try copy(from: database, to: destination)
            // The backup copies the WAL flag in the database header. Normalize
            // the snapshot before moving it so it is a standalone file and can
            // be opened read-only without adjacent WAL/SHM files.
            guard try rows("PRAGMA journal_mode = DELETE", in: destination) == [["delete"]] else {
                throw SQLiteStoreError.execution("无法生成独立的备份数据库")
            }
            try validate(destination)
        } catch {
            sqlite3_close_v2(destination)
            throw error
        }
        sqlite3_close_v2(destination)
        // moveItem refuses to replace an existing destination, including a file
        // created while the snapshot was being prepared.
        try manager.moveItem(at: staging, to: url)
    }

    static func restore(_ database: OpaquePointer, from url: URL) throws {
        try validateExternalURL(url, database: database)
        let source = try open(url.path, flags: SQLITE_OPEN_READONLY)
        defer { sqlite3_close_v2(source) }
        let snapshot = try open(":memory:", flags: SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE)
        defer { sqlite3_close_v2(snapshot) }
        // Validate the exact immutable snapshot that will be restored, even if
        // another process changes the selected backup while we read it.
        try copy(from: source, to: snapshot)
        try validate(snapshot)
        try copy(from: snapshot, to: database)
    }

    private static func validateExternalURL(_ url: URL, database: OpaquePointer) throws {
        guard url.isFileURL else { throw SQLiteStoreError.open("请选择本地数据库文件") }
        let candidate = url.standardizedFileURL.resolvingSymlinksInPath()
        guard let filename = sqlite3_db_filename(database, "main"), !String(cString: filename).isEmpty else {
            return
        }
        let current = URL(fileURLWithPath: String(cString: filename))
            .standardizedFileURL.resolvingSymlinksInPath()
        for suffix in ["", "-wal", "-shm", "-journal"] {
            let protected = URL(fileURLWithPath: current.path + suffix)
            if candidate.path == protected.path || sameFile(candidate, protected) {
                throw SQLiteStoreError.execution("不能选择当前数据库或其日志文件")
            }
        }
    }

    private static func sameFile(_ lhs: URL, _ rhs: URL) -> Bool {
        guard let left = try? FileManager.default.attributesOfItem(atPath: lhs.path),
              let right = try? FileManager.default.attributesOfItem(atPath: rhs.path),
              let leftInode = left[.systemFileNumber] as? NSNumber,
              let rightInode = right[.systemFileNumber] as? NSNumber,
              let leftDevice = left[.systemNumber] as? NSNumber,
              let rightDevice = right[.systemNumber] as? NSNumber else { return false }
        return leftInode == rightInode && leftDevice == rightDevice
    }

    private static func open(_ path: String, flags: Int32) throws -> OpaquePointer {
        var connection: OpaquePointer?
        let result = sqlite3_open_v2(path, &connection, flags, nil)
        guard result == SQLITE_OK, let connection else {
            let message = connection.map { String(cString: sqlite3_errmsg($0)) } ?? "无法打开数据库"
            if let connection { sqlite3_close_v2(connection) }
            throw SQLiteStoreError.open(message)
        }
        sqlite3_busy_timeout(connection, 3_000)
        return connection
    }

    private static func copy(from source: OpaquePointer, to destination: OpaquePointer) throws {
        guard let operation = sqlite3_backup_init(destination, "main", source, "main") else {
            throw SQLiteStoreError.execution(String(cString: sqlite3_errmsg(destination)))
        }
        let result = sqlite3_backup_step(operation, -1)
        let finish = sqlite3_backup_finish(operation)
        guard result == SQLITE_DONE, finish == SQLITE_OK else {
            throw SQLiteStoreError.execution("数据库复制失败：\(String(cString: sqlite3_errmsg(destination)))（\(result)）")
        }
    }

    private static func rows(_ sql: String, in database: OpaquePointer) throws -> [[String]] {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw SQLiteStoreError.statement(String(cString: sqlite3_errmsg(database)))
        }
        defer { sqlite3_finalize(statement) }
        var output: [[String]] = []
        while true {
            let result = sqlite3_step(statement)
            if result == SQLITE_DONE { return output }
            guard result == SQLITE_ROW else {
                throw SQLiteStoreError.execution(String(cString: sqlite3_errmsg(database)))
            }
            output.append((0..<sqlite3_column_count(statement)).map {
                sqlite3_column_text(statement, $0).map { String(cString: $0) } ?? ""
            })
        }
    }

    private static func validate(_ database: OpaquePointer) throws {
        guard try rows("PRAGMA quick_check", in: database) == [["ok"]] else {
            throw SQLiteStoreError.execution("备份数据库完整性检查失败")
        }
        let schemas: [String: [String]] = [
            "events": ["id|INTEGER|0|1", "ts|INTEGER|1|0", "type|TEXT|1|0", "source|TEXT|1|0"],
            "meta": ["key|TEXT|0|1", "value|TEXT|1|0"],
            "day_overrides": ["date|TEXT|0|1", "start_ts|INTEGER|0|0", "end_ts|INTEGER|0|0"],
            "suppressed_days": ["date|TEXT|0|1"],
        ]
        let tables = try rows("SELECT name FROM sqlite_master WHERE type = 'table' AND name != 'sqlite_sequence' ORDER BY name", in: database).map { $0[0] }
        guard tables == schemas.keys.sorted(),
              try rows("SELECT name FROM sqlite_master WHERE type IN ('trigger', 'view')", in: database).isEmpty else {
            throw SQLiteStoreError.execution("请选择有效的 ChronoDesk 备份数据库")
        }
        for (table, expected) in schemas {
            let actual = try rows("PRAGMA table_info(\(table))", in: database).map {
                [$0[1], $0[2].uppercased(), $0[3], $0[5]].joined(separator: "|")
            }
            guard actual == expected else {
                throw SQLiteStoreError.execution("备份数据库表结构不兼容：\(table)")
            }
        }
        guard try rows("SELECT id FROM events WHERE type NOT IN ('lock', 'unlock') OR typeof(ts) != 'integer' OR typeof(source) != 'text' LIMIT 1", in: database).isEmpty else {
            throw SQLiteStoreError.execution("备份包含无效的工时事件")
        }
    }
}
