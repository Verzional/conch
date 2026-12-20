import Foundation
import SQLite3

extension SQLiteSessionStore {
    private static let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    private static let currentSchemaVersion = "4"
    private static let currentSchemaVersionNumber = 4

    // MARK: - Connection & WAL Setup

    func ensureOpen() -> OpaquePointer? {
        if let db { return db }
        let opened = Self.openDatabase(at: databaseURL)
        self.db = opened
        return opened
    }

    nonisolated static func openDatabase(
        at url: URL,
        busyTimeoutMilliseconds: Int = 5000
    ) -> OpaquePointer? {
        let parentDir = url.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(
                at: parentDir,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
        } catch {
            return nil
        }
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: parentDir.path)

        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX
        guard sqlite3_open_v2(url.path, &handle, flags, nil) == SQLITE_OK, let handle else {
            if let handle { sqlite3_close_v2(handle) }
            return nil
        }

        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)

        _ = exec("PRAGMA journal_mode = WAL;", on: handle)
        enforceDatabaseFilePermissions(at: url)
        _ = exec("PRAGMA synchronous = NORMAL;", on: handle)
        _ = exec("PRAGMA foreign_keys = ON;", on: handle)
        _ = exec("PRAGMA busy_timeout = \(max(0, busyTimeoutMilliseconds));", on: handle)

        let schemaSQL = """
            CREATE TABLE IF NOT EXISTS app_meta (
                key TEXT PRIMARY KEY,
                value TEXT
            );
            CREATE TABLE IF NOT EXISTS workspaces (
                id TEXT PRIMARY KEY,
                path TEXT NOT NULL UNIQUE,
                sort_order INTEGER NOT NULL,
                active_tab_id TEXT
            );
            CREATE TABLE IF NOT EXISTS tabs (
                id TEXT PRIMARY KEY,
                workspace_id TEXT NOT NULL REFERENCES workspaces(id) ON DELETE CASCADE,
                name TEXT NOT NULL,
                kind TEXT NOT NULL,
                initial_command TEXT,
                icon_symbol TEXT,
                last_cwd TEXT,
                sort_order INTEGER NOT NULL,
                split_layout TEXT,
                focused_pane_id TEXT
            );
            CREATE TABLE IF NOT EXISTS command_history (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                workspace_id TEXT NOT NULL REFERENCES workspaces(id) ON DELETE CASCADE,
                tab_id TEXT NOT NULL,
                command TEXT NOT NULL,
                cwd TEXT,
                created_at REAL NOT NULL
            );
            CREATE TABLE IF NOT EXISTS pane_scrollback (
                pane_id TEXT PRIMARY KEY,
                tab_id TEXT NOT NULL REFERENCES tabs(id) ON DELETE CASCADE,
                content TEXT NOT NULL,
                updated_at REAL NOT NULL
            );
            CREATE INDEX IF NOT EXISTS idx_tabs_workspace_order
                ON tabs (workspace_id, sort_order);
            CREATE INDEX IF NOT EXISTS idx_history_tab_id
                ON command_history (tab_id, id DESC);
            CREATE INDEX IF NOT EXISTS idx_history_workspace_cmd
                ON command_history (workspace_id, command);
            CREATE INDEX IF NOT EXISTS idx_pane_scrollback_tab_id
                ON pane_scrollback (tab_id);
            """
        guard exec(schemaSQL, on: handle) else {
            sqlite3_close_v2(handle)
            return nil
        }

        let existingSchemaVersion = readSchemaVersion(on: handle)

        if !tableHasColumn("icon_symbol", table: "tabs", on: handle) {
            _ = exec("ALTER TABLE tabs ADD COLUMN icon_symbol TEXT;", on: handle)
        }
        if !tableHasColumn("split_layout", table: "tabs", on: handle) {
            _ = exec("ALTER TABLE tabs ADD COLUMN split_layout TEXT;", on: handle)
        }
        if !tableHasColumn("focused_pane_id", table: "tabs", on: handle) {
            _ = exec("ALTER TABLE tabs ADD COLUMN focused_pane_id TEXT;", on: handle)
        }

        if existingSchemaVersion < currentSchemaVersionNumber {
            guard migrateToSchemaV4(on: handle) else {
                sqlite3_close_v2(handle)
                return nil
            }
        }

        enforceDatabaseFilePermissions(at: url)
        return handle
    }

    private nonisolated static func enforceDatabaseFilePermissions(at url: URL) {
        let fm = FileManager.default
        let paths = [url.path, url.path + "-wal", url.path + "-shm"]
        for path in paths where fm.fileExists(atPath: path) {
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
        }
    }

    // MARK: - Schema Migrations

    private nonisolated static func readSchemaVersion(on handle: OpaquePointer) -> Int {
        var stmt: OpaquePointer?
        guard
            sqlite3_prepare_v2(
                handle,
                "SELECT value FROM app_meta WHERE key = 'schema_version';",
                -1,
                &stmt,
                nil
            ) == SQLITE_OK,
            let stmt
        else {
            return 0
        }
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_step(stmt) == SQLITE_ROW,
            let raw = columnText(at: 0, in: stmt),
            let parsed = Int(raw)
        else {
            return 0
        }
        return parsed
    }

    private nonisolated static func tableExists(_ tableName: String, on handle: OpaquePointer) -> Bool {
        var stmt: OpaquePointer?
        guard
            sqlite3_prepare_v2(
                handle,
                "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ? LIMIT 1;",
                -1,
                &stmt,
                nil
            ) == SQLITE_OK,
            let stmt
        else {
            return false
        }
        defer { sqlite3_finalize(stmt) }
        bindText(tableName, at: 1, in: stmt)
        return sqlite3_step(stmt) == SQLITE_ROW
    }

    private nonisolated static func migrateToSchemaV4(on handle: OpaquePointer) -> Bool {
        guard exec("BEGIN IMMEDIATE;", on: handle) else { return false }
        var didCommit = false
        defer {
            if !didCommit {
                _ = exec("ROLLBACK;", on: handle)
            }
        }

        if tableExists("tab_scrollback", on: handle) {
            let copySQL = """
                INSERT OR IGNORE INTO pane_scrollback (pane_id, tab_id, content, updated_at)
                SELECT tab_id, tab_id, content, updated_at FROM tab_scrollback;
                """
            guard exec(copySQL, on: handle) else { return false }
            guard exec("DROP TABLE tab_scrollback;", on: handle) else { return false }
        }

        guard
            exec(
                "INSERT OR REPLACE INTO app_meta (key, value) VALUES ('schema_version', '\(currentSchemaVersion)');",
                on: handle
            )
        else {
            return false
        }

        if exec("COMMIT;", on: handle) {
            didCommit = true
        }
        return didCommit
    }

    private nonisolated static func tableHasColumn(
        _ columnName: String,
        table: String,
        on handle: OpaquePointer
    ) -> Bool {
        var stmt: OpaquePointer?
        guard
            sqlite3_prepare_v2(
                handle,
                "SELECT 1 FROM pragma_table_info(?) WHERE name = ? LIMIT 1;",
                -1,
                &stmt,
                nil
            ) == SQLITE_OK,
            let stmt
        else {
            return false
        }
        defer { sqlite3_finalize(stmt) }
        bindText(table, at: 1, in: stmt)
        bindText(columnName, at: 2, in: stmt)
        return sqlite3_step(stmt) == SQLITE_ROW
    }

    // MARK: - C-SQLite Statement Helpers

    nonisolated static func exec(_ sql: String, on handle: OpaquePointer) -> Bool {
        sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK
    }

    nonisolated static func bindText(
        _ value: String,
        at index: Int32,
        in stmt: OpaquePointer
    ) {
        sqlite3_bind_text(stmt, index, value, -1, sqliteTransient)
    }

    nonisolated static func bindOptionalText(
        _ value: String?,
        at index: Int32,
        in stmt: OpaquePointer
    ) {
        if let value {
            sqlite3_bind_text(stmt, index, value, -1, sqliteTransient)
        } else {
            sqlite3_bind_null(stmt, index)
        }
    }

    nonisolated static func columnText(at index: Int32, in stmt: OpaquePointer) -> String? {
        guard sqlite3_column_type(stmt, index) != SQLITE_NULL,
            let cStr = sqlite3_column_text(stmt, index)
        else {
            return nil
        }
        return String(cString: cStr)
    }
}
