import Foundation
import SQLite3

// One atomic catalog (key -1), one independently replaceable score snapshot per requirement.
actor ReqFlowLocal {
    static let shared = ReqFlowLocal(directory: URL.applicationSupportDirectory.appending(path: "DBoard/reqflow", directoryHint: .isDirectory))
    struct Catalog: Codable {
        let entries: [ReqFlowHistoryStore.Entry]
        let checked: Date
        let revision: String?
        /// 旧缓存只存了需求完成（XQWC）；预估口径扩到开发完成后需要整体重拉一次。
        let includesActive: Bool?
        init(entries: [ReqFlowHistoryStore.Entry], checked: Date, revision: String?, includesActive: Bool? = nil) {
            self.entries = entries
            self.checked = checked
            self.revision = revision
            self.includesActive = includesActive
        }
    }
    struct Scores: Codable {
        let rows: [ReqFlowHistoryStore.Delivery]
        let checked: Date
        let version: String
        var hasEstimateFields: Bool {
            rows.allSatisfy { $0.estimateFieldsLoaded == true }
        }
        func due(_ entry: ReqFlowHistoryStore.Entry, now: Date) -> Bool {
            if !rows.isEmpty && !hasEstimateFields { return true }
            let days = rows.isEmpty || rows.contains { $0.score == nil } ? 1 : 30
            return version != entry.version || now.timeIntervalSince(checked) >= Double(days) * 86400
        }
    }
    enum Failure: Error { case storage }
    let directory: URL
    private var db: OpaquePointer?
    init(directory: URL) { self.directory = directory }
    deinit { sqlite3_close(db) }

    private func open() throws -> OpaquePointer {
        if let db { return db }
        let fm = FileManager.default
        var folder = directory
        try fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let info = try folder.resourceValues(forKeys: [.volumeIsLocalKey, .isUbiquitousItemKey])
        guard info.volumeIsLocal == true, info.isUbiquitousItem != true,
              folder.resolvingSymlinksInPath().path == folder.standardizedFileURL.path else { throw Failure.storage }
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
        let path = folder.appendingPathComponent("history.sqlite").path
        var handle: OpaquePointer?
        let result = sqlite3_open_v2(path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOFOLLOW, nil)
        guard result == SQLITE_OK, let handle else { sqlite3_close(handle); throw Failure.storage }
        do {
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
            let schema = "PRAGMA temp_store=MEMORY; CREATE TABLE IF NOT EXISTS history(id INTEGER PRIMARY KEY, snapshot BLOB NOT NULL)"
            guard sqlite3_exec(handle, schema, nil, nil, nil) == SQLITE_OK else { throw Failure.storage }
            db = handle
            return handle
        } catch { sqlite3_close(handle); throw error }
    }

    func read() throws -> (Catalog?, [Int: Scores]) {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(try open(), "SELECT id,snapshot FROM history", -1, &stmt, nil) == SQLITE_OK else { throw Failure.storage }
        defer { sqlite3_finalize(stmt) }
        var catalog: Catalog?
        var scores = [Int: Scores]()
        let decoder = JSONDecoder()
        while true {
            let code = sqlite3_step(stmt)
            if code == SQLITE_DONE { return (catalog, scores) }
            guard code == SQLITE_ROW, let bytes = sqlite3_column_blob(stmt, 1) else { throw Failure.storage }
            let data = Data(bytes: bytes, count: Int(sqlite3_column_bytes(stmt, 1)))
            let id = Int(sqlite3_column_int64(stmt, 0))
            if id == -1 { catalog = try decoder.decode(Catalog.self, from: data) }
            else { scores[id] = try decoder.decode(Scores.self, from: data) }
        }
    }

    private func put(_ value: some Encodable, key: Int) throws {
        let data = try JSONEncoder().encode(value)
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(try open(), "INSERT OR REPLACE INTO history VALUES (?,?)", -1, &stmt, nil) == SQLITE_OK else { throw Failure.storage }
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_bind_int64(stmt, 1, Int64(key)) == SQLITE_OK,
              data.withUnsafeBytes({ sqlite3_bind_blob(stmt, 2, $0.baseAddress, Int32($0.count), unsafeBitCast(-1, to: sqlite3_destructor_type.self)) }) == SQLITE_OK,
              sqlite3_step(stmt) == SQLITE_DONE else { throw Failure.storage }
    }
    func save(_ catalog: Catalog) throws {
        try put(catalog, key: -1)
    }
    func save(_ scores: Scores, id: Int) throws {
        guard id > 0 else { throw Failure.storage }
        try put(scores, key: id)
    }
}
