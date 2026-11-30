import Foundation
import CSQLite
import Darwin

private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

private final class RepositoryFileLock {
    private let descriptor: Int32
    init(root: URL) throws {
        descriptor = Darwin.open(root.appendingPathComponent(".storage-lock").path, O_CREAT | O_RDWR, mode_t(0o600))
        guard descriptor >= 0 else { throw ClipError.storage }
    }
    func lock() throws {
        while flock(descriptor, LOCK_EX) != 0 {
            if errno != EINTR { throw ClipError.storage }
        }
    }
    func unlock() { _ = flock(descriptor, LOCK_UN) }
    deinit { Darwin.close(descriptor) }
}

/// SQLite and attachment work run on this actor, away from the UI thread.
public actor ContentRepository {
    private let db: OpaquePointer
    public nonisolated let root: URL
    private let payloads: URL
    private let storageLock: RepositoryFileLock
    private var minimumCaptureGeneration: UInt64 = 0

    public init(root: URL) throws {
        self.root = root
        self.payloads = root.appendingPathComponent("Images", isDirectory: true)
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try fm.createDirectory(at: payloads, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: payloads.path)
        let storageLock = try RepositoryFileLock(root: root)
        self.storageLock = storageLock
        try storageLock.lock()
        defer { storageLock.unlock() }
        var pointer: OpaquePointer?
        let path = root.appendingPathComponent("History.sqlite").path
        guard sqlite3_open_v2(path, &pointer, SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK,
              let pointer else {
            if let pointer { sqlite3_close(pointer) }
            throw ClipError.database
        }
        db = pointer
        do {
            sqlite3_busy_timeout(pointer, 3000)
            var version: OpaquePointer?
            guard sqlite3_prepare_v2(pointer, "PRAGMA user_version", -1, &version, nil) == SQLITE_OK else { throw ClipError.database }
            let schema = sqlite3_step(version) == SQLITE_ROW ? sqlite3_column_int(version, 0) : -1
            sqlite3_finalize(version)
            guard schema == 0 || schema == 1 else { throw ClipError.unavailable("Эта история создана более новой версией ClipMind. Обнови приложение.") }
            let sql = """
            PRAGMA journal_mode=WAL;
            PRAGMA synchronous=FULL;
            PRAGMA secure_delete=ON;
            PRAGMA foreign_keys=ON;
            CREATE TABLE IF NOT EXISTS items (
                id TEXT PRIMARY KEY, kind TEXT NOT NULL, content TEXT, payload TEXT,
                hash TEXT NOT NULL UNIQUE, captured REAL NOT NULL, source_bundle TEXT,
                source_name TEXT, pinned INTEGER NOT NULL DEFAULT 0,
                collection TEXT NOT NULL DEFAULT '', bytes INTEGER NOT NULL DEFAULT 0,
                search_text TEXT NOT NULL DEFAULT ''
            );
            CREATE INDEX IF NOT EXISTS items_date ON items(captured DESC);
            CREATE INDEX IF NOT EXISTS items_pinned ON items(pinned, captured DESC);
            PRAGMA user_version=1;
            """
            guard sqlite3_exec(pointer, sql, nil, nil, nil) == SQLITE_OK else { throw ClipError.database }
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
            try Self.removeOrphans(db: pointer, payloads: payloads)
        } catch { sqlite3_close(pointer); throw error }
    }

    deinit { sqlite3_close(db) }

    private static func removeOrphans(db: OpaquePointer, payloads: URL) throws {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT payload FROM items WHERE payload IS NOT NULL", -1, &stmt, nil) == SQLITE_OK,
              let stmt else { throw ClipError.database }
        defer { sqlite3_finalize(stmt) }
        var referenced = Set<String>()
        var step = sqlite3_step(stmt)
        while step == SQLITE_ROW {
            if let value = sqlite3_column_text(stmt, 0) { referenced.insert(String(cString: value)) }
            step = sqlite3_step(stmt)
        }
        // A failed query must never be treated as an empty database during cleanup.
        guard step == SQLITE_DONE else { throw ClipError.database }
        for url in try FileManager.default.contentsOfDirectory(at: payloads, includingPropertiesForKeys: nil)
            where !referenced.contains(url.lastPathComponent) {
            try FileManager.default.removeItem(at: url)
        }
    }

    private func statement(_ sql: String) throws -> OpaquePointer {
        var result: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &result, nil) == SQLITE_OK, let result else { throw ClipError.database }
        return result
    }
    private func bind(_ value: String?, _ index: Int32, _ stmt: OpaquePointer) {
        if let value { sqlite3_bind_text(stmt, index, value, Int32(value.utf8.count), sqliteTransient) }
        else { sqlite3_bind_null(stmt, index) }
    }
    private func string(_ stmt: OpaquePointer, _ column: Int32) -> String? {
        guard let bytes = sqlite3_column_text(stmt, column) else { return nil }
        return String(decoding: UnsafeBufferPointer(start: bytes, count: Int(sqlite3_column_bytes(stmt, column))), as: UTF8.self)
    }
    private func execute(_ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw ClipError.database }
    }
    private func finish(_ stmt: OpaquePointer) throws {
        guard sqlite3_step(stmt) == SQLITE_DONE else { throw ClipError.database }
    }

    public func insert(_ item: ClipItem, imageData: Data? = nil, captureGeneration: UInt64? = nil) throws {
        if let captureGeneration, captureGeneration < minimumCaptureGeneration { return }
        try storageLock.lock(); defer { storageLock.unlock() }
        // Deduplicate by content across the history, preserving pin and collection.
        if var existing = try self.item(withHash: item.contentHash) {
            if item.capturedAt >= existing.capturedAt {
                existing.capturedAt = item.capturedAt
                existing.sourceBundleID = item.sourceBundleID ?? existing.sourceBundleID
                existing.sourceName = item.sourceName ?? existing.sourceName
                let stmt = try statement("UPDATE items SET captured=?, source_bundle=?, source_name=?, search_text=? WHERE id=?")
                defer { sqlite3_finalize(stmt) }
                sqlite3_bind_double(stmt, 1, existing.capturedAt.timeIntervalSince1970)
                bind(existing.sourceBundleID, 2, stmt); bind(existing.sourceName, 3, stmt)
                bind(Self.searchText(existing), 4, stmt); bind(existing.id.uuidString, 5, stmt)
                try finish(stmt)
            }
            return
        }
        var savedURL: URL?
        var payload: String?
        if item.kind == .image {
            guard let imageData, !imageData.isEmpty else { throw ClipError.invalidInput("Пустое изображение.") }
            // A conflicting item ID must not overwrite an existing item's attachment.
            payload = UUID().uuidString + ".png"
            let url = payloads.appendingPathComponent(payload!)
            do {
                try imageData.write(to: url, options: [.atomic])
                savedURL = url
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            } catch {
                if let savedURL { try? FileManager.default.removeItem(at: savedURL) }
                throw ClipError.storage
            }
        }
        do {
            let stmt = try statement("INSERT INTO items(id,kind,content,payload,hash,captured,source_bundle,source_name,pinned,collection,bytes,search_text) VALUES(?,?,?,?,?,?,?,?,?,?,?,?)")
            defer { sqlite3_finalize(stmt) }
            bind(item.id.uuidString, 1, stmt); bind(item.kind.rawValue, 2, stmt); bind(item.text, 3, stmt)
            bind(payload, 4, stmt); bind(item.contentHash, 5, stmt)
            sqlite3_bind_double(stmt, 6, item.capturedAt.timeIntervalSince1970)
            bind(item.sourceBundleID, 7, stmt); bind(item.sourceName, 8, stmt)
            sqlite3_bind_int(stmt, 9, item.pinned ? 1 : 0); bind(item.collection, 10, stmt)
            sqlite3_bind_int64(stmt, 11, Int64(imageData?.count ?? item.byteCount))
            bind(Self.searchText(item), 12, stmt)
            try finish(stmt)
        } catch {
            if let savedURL { try? FileManager.default.removeItem(at: savedURL) }
            throw error
        }
    }

    private static func searchText(_ item: ClipItem) -> String {
        [item.text ?? "", item.sourceName ?? "", item.sourceBundleID ?? "", item.collection].joined(separator: "\n").lowercased()
    }

    public func items(_ query: HistoryQuery = HistoryQuery(), previews: Bool = false, id: UUID? = nil) throws -> [ClipItem] {
        let content = previews ? "substr(content,1,320)" : "content"
        var sql = "SELECT id,kind,\(content),payload,hash,captured,source_bundle,source_name,pinned,collection,bytes FROM items WHERE 1=1"
        var bindings: [String] = []
        if let id { sql += " AND id=?"; bindings.append(id.uuidString) }
        if !query.search.isEmpty { sql += " AND instr(search_text,?) > 0"; bindings.append(query.search.lowercased()) }
        if let kind = query.kind { sql += " AND kind=?"; bindings.append(kind.rawValue) }
        if query.pinnedOnly { sql += " AND pinned=1" }
        if let collection = query.collection { sql += " AND collection=?"; bindings.append(collection) }
        sql += " ORDER BY captured DESC, id LIMIT 10000"
        let stmt = try statement(sql); defer { sqlite3_finalize(stmt) }
        for (i, b) in bindings.enumerated() { bind(b, Int32(i + 1), stmt) }
        var result: [ClipItem] = []
        var step = sqlite3_step(stmt)
        while step == SQLITE_ROW {
            guard let id = string(stmt, 0).flatMap(UUID.init(uuidString:)), let kind = string(stmt, 1).flatMap(ClipKind.init(rawValue:)),
                  let hash = string(stmt, 4) else { throw ClipError.database }
            result.append(ClipItem(id: id, kind: kind, text: string(stmt, 2), payloadName: string(stmt, 3), contentHash: hash,
                                   capturedAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 5)), sourceBundleID: string(stmt, 6),
                                   sourceName: string(stmt, 7), pinned: sqlite3_column_int(stmt, 8) == 1,
                                   collection: string(stmt, 9) ?? "", byteCount: Int(sqlite3_column_int64(stmt, 10))))
            step = sqlite3_step(stmt)
        }
        guard step == SQLITE_DONE else { throw ClipError.database }
        return result
    }

    public func item(_ id: UUID) throws -> ClipItem? { try items(id: id).first }
    public func item(withHash hash: String) throws -> ClipItem? {
        let stmt = try statement("SELECT id FROM items WHERE hash=?"); defer { sqlite3_finalize(stmt) }
        bind(hash, 1, stmt)
        let step = sqlite3_step(stmt)
        if step == SQLITE_DONE { return nil }
        guard step == SQLITE_ROW, let id = string(stmt, 0).flatMap(UUID.init(uuidString:)) else { throw ClipError.database }
        return try item(id)
    }

    public func update(_ item: ClipItem) throws {
        try storageLock.lock(); defer { storageLock.unlock() }
        guard var full = try self.item(item.id) else { return }
        full.pinned = item.pinned; full.collection = item.collection
        let stmt = try statement("UPDATE items SET pinned=?, collection=?, search_text=? WHERE id=?")
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int(stmt, 1, item.pinned ? 1 : 0); bind(item.collection, 2, stmt)
        bind(Self.searchText(full), 3, stmt); bind(item.id.uuidString, 4, stmt)
        try finish(stmt)
    }

    public func collections() throws -> [String] {
        let stmt = try statement("SELECT DISTINCT collection FROM items WHERE collection != '' AND pinned=1 ORDER BY collection")
        defer { sqlite3_finalize(stmt) }
        var names: [String] = []
        var step = sqlite3_step(stmt)
        while step == SQLITE_ROW {
            if let name = string(stmt, 0) { names.append(name) }
            step = sqlite3_step(stmt)
        }
        guard step == SQLITE_DONE else { throw ClipError.database }
        return names
    }

    public func count() throws -> Int {
        let stmt = try statement("SELECT COUNT(*) FROM items"); defer { sqlite3_finalize(stmt) }
        guard sqlite3_step(stmt) == SQLITE_ROW else { throw ClipError.database }
        return Int(sqlite3_column_int64(stmt, 0))
    }

    public func imageData(for item: ClipItem) throws -> Data {
        guard let name = item.payloadName, name == (name as NSString).lastPathComponent,
              name.hasSuffix(".png") else { throw ClipError.corruptData }
        do { return try Data(contentsOf: payloads.appendingPathComponent(name)) }
        catch { throw ClipError.corruptData }
    }

    private func deleteMatching(_ clause: String, bindings: [String] = []) throws {
        let stmt = try statement("SELECT payload FROM items WHERE " + clause)
        for (i, b) in bindings.enumerated() { bind(b, Int32(i + 1), stmt) }
        var files: [String] = []
        var step = sqlite3_step(stmt)
        while step == SQLITE_ROW {
            if let name = string(stmt, 0) { files.append(name) }
            step = sqlite3_step(stmt)
        }
        sqlite3_finalize(stmt)
        guard step == SQLITE_DONE else { throw ClipError.database }
        let del = try statement("DELETE FROM items WHERE " + clause)
        for (i, b) in bindings.enumerated() { bind(b, Int32(i + 1), del) }
        do { try finish(del) } catch { sqlite3_finalize(del); throw error }
        let changed = sqlite3_changes(db) > 0
        sqlite3_finalize(del)
        guard changed else { return }
        for name in files where name == (name as NSString).lastPathComponent {
            let url = payloads.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
        }
        // Secure-delete clears SQLite pages; checkpoint truncates old WAL frames.
        sqlite3_wal_checkpoint_v2(db, nil, SQLITE_CHECKPOINT_TRUNCATE, nil, nil)
    }

    public func delete(_ id: UUID) throws {
        try storageLock.lock(); defer { storageLock.unlock() }
        try deleteMatching("id=?", bindings: [id.uuidString])
    }
    public func clear(since: Date? = nil, invalidatingCapturesBefore generation: UInt64? = nil) throws {
        if let generation { minimumCaptureGeneration = max(minimumCaptureGeneration, generation) }
        try storageLock.lock(); defer { storageLock.unlock() }
        if let since { try deleteMatching("captured >= ?", bindings: [String(since.timeIntervalSince1970)]) }
        else {
            try deleteMatching("1=1")
            // Also clean leftovers after an interrupted or failed attachment deletion.
            try Self.removeOrphans(db: db, payloads: payloads)
            sqlite3_wal_checkpoint_v2(db, nil, SQLITE_CHECKPOINT_TRUNCATE, nil, nil)
        }
    }
    public func prune(settings: ClipSettings, now: Date = Date()) throws {
        try storageLock.lock(); defer { storageLock.unlock() }
        let cutoff = now.addingTimeInterval(-Double(max(1, settings.retentionDays)) * 86400).timeIntervalSince1970
        try deleteMatching("pinned=0 AND (captured < ? OR id IN (SELECT id FROM items WHERE pinned=0 ORDER BY captured DESC, id LIMIT -1 OFFSET ?))",
                           bindings: [String(cutoff), String(max(1, settings.maxItems))])
    }
    public func export(_ items: [ClipItem]) throws -> Data {
        struct Export: Encodable { let version: Int; let exportedAt: Date; let items: [ClipItem] }
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]; encoder.dateEncodingStrategy = .iso8601
        let full = try items.filter { $0.kind != .image }.compactMap { try self.item($0.id) }
        return try encoder.encode(Export(version: 1, exportedAt: Date(), items: full))
    }
}
