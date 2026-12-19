import Foundation
import os
import SQLite3

nonisolated struct PersistedTabSnapshot: Equatable, Sendable {
    let id: UUID
    let name: String
    let kind: TerminalTab.Kind
    let initialCommand: String?
    let iconSymbol: String?
    let lastWorkingDirectory: String?
    let sortOrder: Int
    let restoredScrollback: String?
    let splitLayout: PersistedSplitNode?
    let focusedPaneID: UUID?
    let paneScrollbacks: [UUID: String]

    init(
        id: UUID,
        name: String,
        kind: TerminalTab.Kind,
        initialCommand: String?,
        iconSymbol: String? = nil,
        lastWorkingDirectory: String?,
        sortOrder: Int,
        restoredScrollback: String? = nil,
        splitLayout: PersistedSplitNode? = nil,
        focusedPaneID: UUID? = nil,
        paneScrollbacks: [UUID: String] = [:]
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.initialCommand = initialCommand
        self.iconSymbol = iconSymbol
        self.lastWorkingDirectory = lastWorkingDirectory
        self.sortOrder = sortOrder
        self.splitLayout = splitLayout
        self.focusedPaneID = focusedPaneID
        var resolvedScrollbacks = paneScrollbacks
        if let restoredScrollback, resolvedScrollbacks[id] == nil {
            resolvedScrollbacks[id] = restoredScrollback
        }
        self.paneScrollbacks = resolvedScrollbacks
        self.restoredScrollback = restoredScrollback ?? resolvedScrollbacks[id]
    }
}

nonisolated struct PersistedWorkspaceSnapshot: Equatable, Sendable {
    let id: UUID
    let path: String
    let sortOrder: Int
    let activeTabID: UUID?
    let tabs: [PersistedTabSnapshot]
}

nonisolated struct SessionSnapshot: Equatable, Sendable {
    let workspaces: [PersistedWorkspaceSnapshot]
    let activeWorkspaceID: UUID?
    let hasSavedSession: Bool

    init(
        workspaces: [PersistedWorkspaceSnapshot],
        activeWorkspaceID: UUID?,
        hasSavedSession: Bool? = nil
    ) {
        self.workspaces = workspaces
        self.activeWorkspaceID = activeWorkspaceID
        self.hasSavedSession = hasSavedSession ?? !workspaces.isEmpty
    }

    static let empty = SessionSnapshot(
        workspaces: [],
        activeWorkspaceID: nil,
        hasSavedSession: false
    )
}

nonisolated struct CommandFrequency: Equatable, Sendable {
    let command: String
    let count: Int
    let lastUsedAt: TimeInterval
}

nonisolated struct GlobalCommandHistoryEntry: Equatable, Sendable {
    let command: String
    let totalCount: Int
    let workspaceCount: Int
    let lastUsedAt: TimeInterval
}

/// Off-`@MainActor` SQLite store for workspace/tab layout persistence and per-tab/workspace
/// command history, backed by macOS's built-in `SQLite3` in WAL mode.
actor SQLiteSessionStore {
    static var defaultDatabaseURL: URL {
        let appSupport =
            FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport
            .appendingPathComponent("Conch", isDirectory: true)
            .appendingPathComponent("conch.sqlite", isDirectory: false)
    }

    private static let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    private static let currentSchemaVersion = "4"
    private static let currentSchemaVersionNumber = 4
    private static let maxPendingCommands = 200

    let databaseURL: URL
    private nonisolated(unsafe) var db: OpaquePointer?
    private let pendingCommandsLock = OSAllocatedUnfairLock<[PendingCommand]>(initialState: [])

    nonisolated var pendingCommandCount: Int {
        pendingCommandsLock.withLock(\.count)
    }

    init(databaseURL: URL = SQLiteSessionStore.defaultDatabaseURL) {
        self.databaseURL = databaseURL
    }

    deinit {
        if let db {
            sqlite3_close_v2(db)
        }
    }

    /// Synchronous snapshot loader used once during `AppState.init` so persisted workspaces
    /// and tabs are ready at frame 0 without flashing a fallback workspace.
    nonisolated static func loadSnapshotSync(from databaseURL: URL) -> SessionSnapshot {
        guard FileManager.default.fileExists(atPath: databaseURL.path) else {
            return .empty
        }
        guard let handle = openDatabase(at: databaseURL) else {
            return .empty
        }
        defer { sqlite3_close_v2(handle) }
        return readSnapshot(from: handle)
    }

    func loadSnapshot() -> SessionSnapshot {
        guard let handle = ensureOpen() else { return .empty }
        return Self.readSnapshot(from: handle)
    }

    func saveSnapshot(_ snapshot: SessionSnapshot) {
        guard let handle = ensureOpen() else { return }

        guard Self.exec("BEGIN IMMEDIATE;", on: handle) else { return }
        var didCommit = false
        var drainedPending: [PendingCommand] = []
        var remainingPending: [PendingCommand] = []
        defer {
            if !didCommit {
                _ = Self.exec("ROLLBACK;", on: handle)
                if !drainedPending.isEmpty {
                    restorePendingCommands(drainedPending)
                }
            } else if !remainingPending.isEmpty {
                restorePendingCommands(remainingPending)
            }
        }

        guard Self.writeSnapshot(snapshot, on: handle) else { return }

        drainedPending = drainPendingCommands()
        remainingPending = Self.insertPendingCommands(drainedPending, on: handle)

        if Self.exec("COMMIT;", on: handle) {
            didCommit = true
        }
    }

    /// Atomically commits the workspace/tab session snapshot, any queued `pendingCommands`, and
    /// per-pane scrollbacks in a single WAL transaction (used once during `applicationWillTerminate`).
    nonisolated func saveSessionAndScrollbacksSync(
        snapshot: SessionSnapshot,
        paneScrollbacks: [UUID: (tabID: UUID, content: String?)],
        updatedAt: TimeInterval = Date().timeIntervalSince1970
    ) {
        Self.saveSessionAndScrollbacksSync(
            snapshot: snapshot,
            paneScrollbacks: paneScrollbacks,
            pendingCommandsLock: pendingCommandsLock,
            to: databaseURL,
            updatedAt: updatedAt
        )
    }

    /// Single-pane compatibility overload mapping each `tabID` to `(paneID: tabID, tabID: tabID)`.
    nonisolated func saveSessionAndScrollbacksSync(
        snapshot: SessionSnapshot,
        scrollbacks: [UUID: String?],
        updatedAt: TimeInterval = Date().timeIntervalSince1970
    ) {
        let mapped = Dictionary(
            uniqueKeysWithValues: scrollbacks.map { tabID, content in
                (tabID, (tabID: tabID, content: content))
            }
        )
        saveSessionAndScrollbacksSync(
            snapshot: snapshot,
            paneScrollbacks: mapped,
            updatedAt: updatedAt
        )
    }

    /// Atomically commits the workspace/tab session snapshot together with per-pane scrollbacks in a
    /// single WAL transaction.
    nonisolated static func saveSessionAndScrollbacksSync(
        snapshot: SessionSnapshot,
        paneScrollbacks: [UUID: (tabID: UUID, content: String?)],
        to databaseURL: URL,
        updatedAt: TimeInterval = Date().timeIntervalSince1970
    ) {
        saveSessionAndScrollbacksSync(
            snapshot: snapshot,
            paneScrollbacks: paneScrollbacks,
            pendingCommandsLock: nil,
            to: databaseURL,
            updatedAt: updatedAt
        )
    }

    /// Single-pane compatibility overload mapping each `tabID` to `(paneID: tabID, tabID: tabID)`.
    nonisolated static func saveSessionAndScrollbacksSync(
        snapshot: SessionSnapshot,
        scrollbacks: [UUID: String?],
        to databaseURL: URL,
        updatedAt: TimeInterval = Date().timeIntervalSince1970
    ) {
        let mapped = Dictionary(
            uniqueKeysWithValues: scrollbacks.map { tabID, content in
                (tabID, (tabID: tabID, content: content))
            }
        )
        saveSessionAndScrollbacksSync(
            snapshot: snapshot,
            paneScrollbacks: mapped,
            pendingCommandsLock: nil,
            to: databaseURL,
            updatedAt: updatedAt
        )
    }

    private nonisolated static func saveSessionAndScrollbacksSync(
        snapshot: SessionSnapshot,
        paneScrollbacks: [UUID: (tabID: UUID, content: String?)],
        pendingCommandsLock: OSAllocatedUnfairLock<[PendingCommand]>?,
        to databaseURL: URL,
        updatedAt: TimeInterval
    ) {
        // Quit-time flush must never block the main thread for seconds on a contended lock.
        guard let handle = openDatabase(at: databaseURL, busyTimeoutMilliseconds: 500) else {
            return
        }
        defer { sqlite3_close_v2(handle) }

        guard exec("BEGIN IMMEDIATE;", on: handle) else { return }
        var didCommit = false
        var drainedPending: [PendingCommand] = []
        var remainingPending: [PendingCommand] = []
        defer {
            if !didCommit {
                _ = exec("ROLLBACK;", on: handle)
                if let pendingCommandsLock, !drainedPending.isEmpty {
                    restorePendingCommands(drainedPending, into: pendingCommandsLock)
                }
            } else if let pendingCommandsLock, !remainingPending.isEmpty {
                restorePendingCommands(remainingPending, into: pendingCommandsLock)
            }
        }

        guard writeSnapshot(snapshot, on: handle) else { return }

        if let pendingCommandsLock {
            drainedPending = drainPendingCommands(from: pendingCommandsLock)
            remainingPending = insertPendingCommands(drainedPending, on: handle)
        }

        guard writeScrollbackRows(paneScrollbacks, updatedAt: updatedAt, on: handle) else {
            return
        }

        if exec("COMMIT;", on: handle) {
            didCommit = true
        }
    }

    @discardableResult
    private nonisolated static func writeSnapshot(
        _ snapshot: SessionSnapshot,
        on handle: OpaquePointer
    ) -> Bool {
        // Delete only removed workspaces so `command_history` for surviving workspaces is preserved.
        let workspaceIDs = snapshot.workspaces.map { $0.id.uuidString }
        if workspaceIDs.isEmpty {
            guard exec("DELETE FROM workspaces;", on: handle) else { return false }
        } else {
            let placeholders = Array(repeating: "?", count: workspaceIDs.count).joined(separator: ",")
            var stmt: OpaquePointer?
            guard
                sqlite3_prepare_v2(
                    handle,
                    "DELETE FROM workspaces WHERE id NOT IN (\(placeholders));",
                    -1,
                    &stmt,
                    nil
                ) == SQLITE_OK,
                let stmt
            else {
                return false
            }
            defer { sqlite3_finalize(stmt) }
            for (index, id) in workspaceIDs.enumerated() {
                bindText(id, at: Int32(index + 1), in: stmt)
            }
            guard sqlite3_step(stmt) == SQLITE_DONE else { return false }
        }

        // Upsert workspaces.
        var wsStmt: OpaquePointer?
        let upsertWorkspaceSQL = """
            INSERT INTO workspaces (id, path, sort_order, active_tab_id)
            VALUES (?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
                path = excluded.path,
                sort_order = excluded.sort_order,
                active_tab_id = excluded.active_tab_id;
            """
        guard sqlite3_prepare_v2(handle, upsertWorkspaceSQL, -1, &wsStmt, nil) == SQLITE_OK,
            let wsStmt
        else {
            return false
        }
        defer { sqlite3_finalize(wsStmt) }
        for workspace in snapshot.workspaces {
            sqlite3_reset(wsStmt)
            sqlite3_clear_bindings(wsStmt)
            bindText(workspace.id.uuidString, at: 1, in: wsStmt)
            bindText(workspace.path, at: 2, in: wsStmt)
            sqlite3_bind_int(wsStmt, 3, Int32(workspace.sortOrder))
            bindOptionalText(workspace.activeTabID?.uuidString, at: 4, in: wsStmt)
            guard sqlite3_step(wsStmt) == SQLITE_DONE else { return false }
        }

        // Sync tabs per workspace.
        var tabUpsertStmt: OpaquePointer?
        let upsertTabSQL = """
            INSERT INTO tabs (id, workspace_id, name, kind, initial_command, icon_symbol, last_cwd, sort_order, split_layout, focused_pane_id)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
                workspace_id = excluded.workspace_id,
                name = excluded.name,
                kind = excluded.kind,
                initial_command = excluded.initial_command,
                icon_symbol = excluded.icon_symbol,
                last_cwd = excluded.last_cwd,
                sort_order = excluded.sort_order,
                split_layout = excluded.split_layout,
                focused_pane_id = excluded.focused_pane_id;
            """
        guard sqlite3_prepare_v2(handle, upsertTabSQL, -1, &tabUpsertStmt, nil) == SQLITE_OK,
            let tabUpsertStmt
        else {
            return false
        }
        defer { sqlite3_finalize(tabUpsertStmt) }
        let encoder = JSONEncoder()
        for workspace in snapshot.workspaces {
            let tabIDs = workspace.tabs.map { $0.id.uuidString }
            if tabIDs.isEmpty {
                var delStmt: OpaquePointer?
                guard
                    sqlite3_prepare_v2(
                        handle,
                        "DELETE FROM tabs WHERE workspace_id = ?;",
                        -1,
                        &delStmt,
                        nil
                    ) == SQLITE_OK,
                    let delStmt
                else {
                    return false
                }
                defer { sqlite3_finalize(delStmt) }
                bindText(workspace.id.uuidString, at: 1, in: delStmt)
                guard sqlite3_step(delStmt) == SQLITE_DONE else { return false }
            } else {
                let placeholders = Array(repeating: "?", count: tabIDs.count).joined(
                    separator: ",")
                var delStmt: OpaquePointer?
                guard
                    sqlite3_prepare_v2(
                        handle,
                        "DELETE FROM tabs WHERE workspace_id = ? AND id NOT IN (\(placeholders));",
                        -1,
                        &delStmt,
                        nil
                    ) == SQLITE_OK,
                    let delStmt
                else {
                    return false
                }
                defer { sqlite3_finalize(delStmt) }
                bindText(workspace.id.uuidString, at: 1, in: delStmt)
                for (index, tabID) in tabIDs.enumerated() {
                    bindText(tabID, at: Int32(index + 2), in: delStmt)
                }
                guard sqlite3_step(delStmt) == SQLITE_DONE else { return false }
            }

            for tab in workspace.tabs {
                let splitLayoutJSON: String?
                if let layout = tab.splitLayout,
                    let data = try? encoder.encode(layout)
                {
                    splitLayoutJSON = String(data: data, encoding: .utf8)
                } else {
                    splitLayoutJSON = nil
                }

                sqlite3_reset(tabUpsertStmt)
                sqlite3_clear_bindings(tabUpsertStmt)
                bindText(tab.id.uuidString, at: 1, in: tabUpsertStmt)
                bindText(workspace.id.uuidString, at: 2, in: tabUpsertStmt)
                bindText(tab.name, at: 3, in: tabUpsertStmt)
                bindText(tab.kind.rawValue, at: 4, in: tabUpsertStmt)
                bindOptionalText(tab.initialCommand, at: 5, in: tabUpsertStmt)
                bindOptionalText(tab.iconSymbol, at: 6, in: tabUpsertStmt)
                bindOptionalText(tab.lastWorkingDirectory, at: 7, in: tabUpsertStmt)
                sqlite3_bind_int(tabUpsertStmt, 8, Int32(tab.sortOrder))
                bindOptionalText(splitLayoutJSON, at: 9, in: tabUpsertStmt)
                bindOptionalText(tab.focusedPaneID?.uuidString, at: 10, in: tabUpsertStmt)
                guard sqlite3_step(tabUpsertStmt) == SQLITE_DONE else { return false }
            }
        }

        // Persist active workspace ID in app_meta.
        var metaStmt: OpaquePointer?
        guard
            sqlite3_prepare_v2(
                handle,
                "INSERT INTO app_meta (key, value) VALUES ('active_workspace_id', ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value;",
                -1,
                &metaStmt,
                nil
            ) == SQLITE_OK,
            let metaStmt
        else {
            return false
        }
        defer { sqlite3_finalize(metaStmt) }
        bindOptionalText(snapshot.activeWorkspaceID?.uuidString, at: 1, in: metaStmt)
        guard sqlite3_step(metaStmt) == SQLITE_DONE else { return false }

        guard
            exec(
                "INSERT OR REPLACE INTO app_meta (key, value) VALUES ('has_saved_session', '1');",
                on: handle
            )
        else {
            return false
        }

        return true
    }

    private nonisolated struct PendingCommand: Sendable {
        let workspaceID: UUID
        let tabID: UUID
        let command: String
        let cwd: String?
        let createdAt: TimeInterval
    }

    func recordCommand(
        workspaceID: UUID,
        tabID: UUID,
        command: String,
        cwd: String?,
        createdAt: TimeInterval = Date().timeIntervalSince1970
    ) {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let handle = ensureOpen() else { return }

        let pending = PendingCommand(
            workspaceID: workspaceID,
            tabID: tabID,
            command: trimmed,
            cwd: cwd,
            createdAt: createdAt
        )
        // The parent workspace row may not be persisted yet (brand-new workspace); queue the
        // command and replay it right after the next successful snapshot commit instead of
        // silently dropping it on a foreign-key failure.
        if !Self.insertCommand(pending, on: handle) {
            pendingCommandsLock.withLock { queue in
                queue.append(pending)
                if queue.count > Self.maxPendingCommands {
                    queue = Array(queue.suffix(Self.maxPendingCommands))
                }
            }
        }
    }

    private nonisolated func drainPendingCommands() -> [PendingCommand] {
        Self.drainPendingCommands(from: pendingCommandsLock)
    }

    private nonisolated func restorePendingCommands(_ commands: [PendingCommand]) {
        Self.restorePendingCommands(commands, into: pendingCommandsLock)
    }

    private nonisolated static func drainPendingCommands(
        from lock: OSAllocatedUnfairLock<[PendingCommand]>
    ) -> [PendingCommand] {
        lock.withLock { queue in
            let drained = queue
            queue.removeAll()
            return drained
        }
    }

    private nonisolated static func restorePendingCommands(
        _ commands: [PendingCommand],
        into lock: OSAllocatedUnfairLock<[PendingCommand]>
    ) {
        guard !commands.isEmpty else { return }
        lock.withLock { queue in
            let merged = commands + queue
            queue = Array(merged.suffix(maxPendingCommands))
        }
    }

    private nonisolated static func insertPendingCommands(
        _ commands: [PendingCommand],
        on handle: OpaquePointer
    ) -> [PendingCommand] {
        guard !commands.isEmpty else { return [] }
        var remaining: [PendingCommand] = []
        for pending in commands where !insertCommand(pending, on: handle) {
            remaining.append(pending)
        }
        return Array(remaining.suffix(maxPendingCommands))
    }

    private nonisolated static func insertCommand(
        _ pending: PendingCommand,
        on handle: OpaquePointer
    ) -> Bool {
        var stmt: OpaquePointer?
        let sql = """
            INSERT INTO command_history (workspace_id, tab_id, command, cwd, created_at)
            VALUES (?, ?, ?, ?, ?);
            """
        guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            return false
        }
        defer { sqlite3_finalize(stmt) }

        bindText(pending.workspaceID.uuidString, at: 1, in: stmt)
        bindText(pending.tabID.uuidString, at: 2, in: stmt)
        bindText(pending.command, at: 3, in: stmt)
        bindOptionalText(pending.cwd, at: 4, in: stmt)
        sqlite3_bind_double(stmt, 5, pending.createdAt)
        return sqlite3_step(stmt) == SQLITE_DONE
    }

    /// Returns chronological (oldest -> newest) command history for a workspace, capped at `limit`.
    func workspaceHistory(workspaceID: UUID, limit: Int = 200) -> [String] {
        guard limit > 0, let handle = ensureOpen() else { return [] }

        var stmt: OpaquePointer?
        let sql = """
            SELECT command FROM (
                SELECT id, command FROM command_history
                WHERE workspace_id = ?
                ORDER BY id DESC
                LIMIT ?
            ) ORDER BY id ASC;
            """
        guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            return []
        }
        defer { sqlite3_finalize(stmt) }

        Self.bindText(workspaceID.uuidString, at: 1, in: stmt)
        sqlite3_bind_int(stmt, 2, Int32(limit))

        var commands: [String] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let text = Self.columnText(at: 0, in: stmt) {
                commands.append(text)
            }
        }
        return commands
    }

    /// Returns chronological (oldest -> newest) command history for a tab, capped at `limit`.
    func tabHistory(tabID: UUID, limit: Int = 200) -> [String] {
        guard limit > 0, let handle = ensureOpen() else { return [] }

        var stmt: OpaquePointer?
        let sql = """
            SELECT command FROM (
                SELECT id, command FROM command_history
                WHERE tab_id = ?
                ORDER BY id DESC
                LIMIT ?
            ) ORDER BY id ASC;
            """
        guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            return []
        }
        defer { sqlite3_finalize(stmt) }

        Self.bindText(tabID.uuidString, at: 1, in: stmt)
        sqlite3_bind_int(stmt, 2, Int32(limit))

        var commands: [String] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let text = Self.columnText(at: 0, in: stmt) {
                commands.append(text)
            }
        }
        return commands
    }

    func workspaceCommandFrequencies(
        workspaceID: UUID,
        limit: Int = 100
    ) -> [CommandFrequency] {
        guard limit > 0, let handle = ensureOpen() else { return [] }

        var stmt: OpaquePointer?
        let sql = """
            SELECT command, COUNT(*) AS freq, MAX(created_at) AS last_used
            FROM command_history
            WHERE workspace_id = ?
            GROUP BY command
            ORDER BY freq DESC, last_used DESC
            LIMIT ?;
            """
        guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            return []
        }
        defer { sqlite3_finalize(stmt) }

        Self.bindText(workspaceID.uuidString, at: 1, in: stmt)
        sqlite3_bind_int(stmt, 2, Int32(limit))

        var frequencies: [CommandFrequency] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let command = Self.columnText(at: 0, in: stmt) else { continue }
            let count = Int(sqlite3_column_int(stmt, 1))
            let lastUsed = sqlite3_column_double(stmt, 2)
            frequencies.append(
                CommandFrequency(command: command, count: count, lastUsedAt: lastUsed)
            )
        }
        return frequencies
    }

    func allCommandHistoryFrequencies(
        activeWorkspaceID: UUID,
        limit: Int = 500
    ) -> [GlobalCommandHistoryEntry] {
        guard limit > 0, let handle = ensureOpen() else { return [] }

        var stmt: OpaquePointer?
        let sql = """
            SELECT
                command,
                COUNT(*) AS total_count,
                SUM(CASE WHEN workspace_id = ? THEN 1 ELSE 0 END) AS workspace_count,
                MAX(created_at) AS last_used
            FROM command_history
            GROUP BY command
            ORDER BY last_used DESC
            LIMIT ?;
            """
        guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            return []
        }
        defer { sqlite3_finalize(stmt) }

        Self.bindText(activeWorkspaceID.uuidString, at: 1, in: stmt)
        sqlite3_bind_int(stmt, 2, Int32(limit))

        var entries: [GlobalCommandHistoryEntry] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let command = Self.columnText(at: 0, in: stmt) else { continue }
            let totalCount = Int(sqlite3_column_int(stmt, 1))
            let workspaceCount = Int(sqlite3_column_int(stmt, 2))
            let lastUsed = sqlite3_column_double(stmt, 3)
            entries.append(
                GlobalCommandHistoryEntry(
                    command: command,
                    totalCount: totalCount,
                    workspaceCount: workspaceCount,
                    lastUsedAt: lastUsed
                )
            )
        }
        return entries
    }

    /// Returns `true` only when the write actually landed: a non-empty content upsert whose
    /// parent `tabs` row does not exist yet changes zero rows and reports `false` so the caller
    /// keeps the pane dirty for the quit-time atomic flush.
    @discardableResult
    func savePaneScrollback(
        _ content: String?,
        paneID: UUID,
        tabID: UUID,
        updatedAt: TimeInterval = Date().timeIntervalSince1970
    ) -> Bool {
        guard let handle = ensureOpen() else { return false }
        return Self.writeScrollbacks(
            [paneID: (tabID: tabID, content: content)],
            updatedAt: updatedAt,
            on: handle,
            requireRowChanges: true
        )
    }

    /// Single-pane compatibility wrapper mapping `tabID` to `(paneID: tabID, tabID: tabID)`.
    @discardableResult
    func saveTabScrollback(
        _ content: String?,
        for tabID: UUID,
        updatedAt: TimeInterval = Date().timeIntervalSince1970
    ) -> Bool {
        savePaneScrollback(content, paneID: tabID, tabID: tabID, updatedAt: updatedAt)
    }

    /// Synchronous batch scrollback flush used once during `applicationWillTerminate`
    /// so every live pane's latest output is committed before the process exits.
    nonisolated static func saveScrollbacksSync(
        _ scrollbacks: [UUID: String?],
        to databaseURL: URL,
        updatedAt: TimeInterval = Date().timeIntervalSince1970
    ) {
        guard !scrollbacks.isEmpty else { return }
        guard let handle = openDatabase(at: databaseURL) else { return }
        defer { sqlite3_close_v2(handle) }
        let mapped = Dictionary(
            uniqueKeysWithValues: scrollbacks.map { tabID, content in
                (tabID, (tabID: tabID, content: content))
            }
        )
        writeScrollbacks(mapped, updatedAt: updatedAt, on: handle)
    }

    // MARK: - Connection & Schema Helpers

    private func ensureOpen() -> OpaquePointer? {
        if let db { return db }
        let opened = Self.openDatabase(at: databaseURL)
        self.db = opened
        return opened
    }

    private nonisolated static func openDatabase(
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

    private nonisolated static func readSnapshot(from handle: OpaquePointer) -> SessionSnapshot {
        var activeWorkspaceID: UUID?
        var hasSavedSessionMeta = false
        var metaStmt: OpaquePointer?
        if sqlite3_prepare_v2(
            handle,
            "SELECT key, value FROM app_meta WHERE key IN ('active_workspace_id', 'has_saved_session');",
            -1,
            &metaStmt,
            nil
        ) == SQLITE_OK, let metaStmt {
            defer { sqlite3_finalize(metaStmt) }
            while sqlite3_step(metaStmt) == SQLITE_ROW {
                guard let key = columnText(at: 0, in: metaStmt) else { continue }
                let value = columnText(at: 1, in: metaStmt)
                switch key {
                case "active_workspace_id":
                    activeWorkspaceID = value.flatMap(UUID.init(uuidString:))
                case "has_saved_session":
                    hasSavedSessionMeta = (value == "1")
                default:
                    break
                }
            }
        }

        // Read all pane scrollbacks grouped by tab ID.
        var paneScrollbacksByTab: [UUID: [UUID: String]] = [:]
        var scrollbackStmt: OpaquePointer?
        let scrollbackSQL = "SELECT pane_id, tab_id, content FROM pane_scrollback;"
        if sqlite3_prepare_v2(handle, scrollbackSQL, -1, &scrollbackStmt, nil) == SQLITE_OK,
            let scrollbackStmt
        {
            defer { sqlite3_finalize(scrollbackStmt) }
            while sqlite3_step(scrollbackStmt) == SQLITE_ROW {
                guard let paneIDRaw = columnText(at: 0, in: scrollbackStmt),
                    let paneID = UUID(uuidString: paneIDRaw),
                    let tabIDRaw = columnText(at: 1, in: scrollbackStmt),
                    let tabID = UUID(uuidString: tabIDRaw),
                    let content = columnText(at: 2, in: scrollbackStmt)
                else {
                    continue
                }
                paneScrollbacksByTab[tabID, default: [:]][paneID] = content
            }
        }

        // Read all tabs grouped by workspace ID.
        var tabsByWorkspace: [UUID: [PersistedTabSnapshot]] = [:]
        var tabStmt: OpaquePointer?
        let tabSQL = """
            SELECT
                id,
                workspace_id,
                name,
                kind,
                initial_command,
                icon_symbol,
                last_cwd,
                sort_order,
                split_layout,
                focused_pane_id
            FROM tabs
            ORDER BY sort_order ASC;
            """
        let decoder = JSONDecoder()
        if sqlite3_prepare_v2(handle, tabSQL, -1, &tabStmt, nil) == SQLITE_OK, let tabStmt {
            defer { sqlite3_finalize(tabStmt) }
            while sqlite3_step(tabStmt) == SQLITE_ROW {
                guard let idRaw = columnText(at: 0, in: tabStmt),
                    let id = UUID(uuidString: idRaw),
                    let wsIDRaw = columnText(at: 1, in: tabStmt),
                    let wsID = UUID(uuidString: wsIDRaw),
                    let name = columnText(at: 2, in: tabStmt),
                    let kindRaw = columnText(at: 3, in: tabStmt)
                else {
                    continue
                }
                let kind = TerminalTab.Kind(rawValue: kindRaw) ?? .shell
                let initialCommand = columnText(at: 4, in: tabStmt)
                let iconSymbol = columnText(at: 5, in: tabStmt)
                let lastCWD = columnText(at: 6, in: tabStmt)
                let sortOrder = Int(sqlite3_column_int(tabStmt, 7))
                let splitLayout: PersistedSplitNode? = columnText(at: 8, in: tabStmt)
                    .flatMap { $0.data(using: .utf8) }
                    .flatMap { try? decoder.decode(PersistedSplitNode.self, from: $0) }
                let focusedPaneID = columnText(at: 9, in: tabStmt).flatMap(UUID.init(uuidString:))
                let paneScrollbacks = paneScrollbacksByTab[id] ?? [:]

                let tab = PersistedTabSnapshot(
                    id: id,
                    name: name,
                    kind: kind,
                    initialCommand: initialCommand,
                    iconSymbol: iconSymbol,
                    lastWorkingDirectory: lastCWD,
                    sortOrder: sortOrder,
                    restoredScrollback: paneScrollbacks[id],
                    splitLayout: splitLayout,
                    focusedPaneID: focusedPaneID,
                    paneScrollbacks: paneScrollbacks
                )
                tabsByWorkspace[wsID, default: []].append(tab)
            }
        }

        // Read workspaces in sort_order.
        var workspaces: [PersistedWorkspaceSnapshot] = []
        var wsStmt: OpaquePointer?
        let wsSQL = """
            SELECT id, path, sort_order, active_tab_id
            FROM workspaces
            ORDER BY sort_order ASC;
            """
        if sqlite3_prepare_v2(handle, wsSQL, -1, &wsStmt, nil) == SQLITE_OK, let wsStmt {
            defer { sqlite3_finalize(wsStmt) }
            while sqlite3_step(wsStmt) == SQLITE_ROW {
                guard let idRaw = columnText(at: 0, in: wsStmt),
                    let id = UUID(uuidString: idRaw),
                    let path = columnText(at: 1, in: wsStmt)
                else {
                    continue
                }
                let sortOrder = Int(sqlite3_column_int(wsStmt, 2))
                let activeTabID = columnText(at: 3, in: wsStmt).flatMap(UUID.init(uuidString:))
                let tabs = tabsByWorkspace[id] ?? []
                workspaces.append(
                    PersistedWorkspaceSnapshot(
                        id: id,
                        path: path,
                        sortOrder: sortOrder,
                        activeTabID: activeTabID,
                        tabs: tabs
                    )
                )
            }
        }

        let hasSavedSession = hasSavedSessionMeta || !workspaces.isEmpty
        return SessionSnapshot(
            workspaces: workspaces,
            activeWorkspaceID: activeWorkspaceID,
            hasSavedSession: hasSavedSession
        )
    }

    @discardableResult
    private nonisolated static func writeScrollbacks(
        _ paneScrollbacks: [UUID: (tabID: UUID, content: String?)],
        updatedAt: TimeInterval,
        on handle: OpaquePointer,
        requireRowChanges: Bool = false
    ) -> Bool {
        guard !paneScrollbacks.isEmpty, exec("BEGIN IMMEDIATE;", on: handle) else { return false }
        var didCommit = false
        defer {
            if !didCommit {
                _ = exec("ROLLBACK;", on: handle)
            }
        }

        let changesBefore = sqlite3_total_changes(handle)
        guard writeScrollbackRows(paneScrollbacks, updatedAt: updatedAt, on: handle) else {
            return false
        }

        let hasNonEmptyContent = paneScrollbacks.values.contains {
            ($0.content ?? "").isEmpty == false
        }
        if requireRowChanges, hasNonEmptyContent, sqlite3_total_changes(handle) == changesBefore {
            return false
        }

        if exec("COMMIT;", on: handle) {
            didCommit = true
        }
        return didCommit
    }

    /// Writes scrollback rows without managing a transaction (caller owns `BEGIN`/`COMMIT`).
    @discardableResult
    private nonisolated static func writeScrollbackRows(
        _ paneScrollbacks: [UUID: (tabID: UUID, content: String?)],
        updatedAt: TimeInterval,
        on handle: OpaquePointer
    ) -> Bool {
        guard !paneScrollbacks.isEmpty else { return true }

        var upsertStmt: OpaquePointer?
        let upsertSQL = """
            INSERT INTO pane_scrollback (pane_id, tab_id, content, updated_at)
            SELECT ?, id, ?, ? FROM tabs WHERE id = ?
            ON CONFLICT(pane_id) DO UPDATE SET
                tab_id = excluded.tab_id,
                content = excluded.content,
                updated_at = excluded.updated_at;
            """
        var deleteStmt: OpaquePointer?
        let deleteSQL = "DELETE FROM pane_scrollback WHERE pane_id = ?;"

        guard sqlite3_prepare_v2(handle, upsertSQL, -1, &upsertStmt, nil) == SQLITE_OK,
            let upsertStmt
        else {
            return false
        }
        defer { sqlite3_finalize(upsertStmt) }

        guard sqlite3_prepare_v2(handle, deleteSQL, -1, &deleteStmt, nil) == SQLITE_OK,
            let deleteStmt
        else {
            return false
        }
        defer { sqlite3_finalize(deleteStmt) }

        for (paneID, entry) in paneScrollbacks {
            if let content = entry.content, !content.isEmpty {
                sqlite3_reset(upsertStmt)
                sqlite3_clear_bindings(upsertStmt)
                bindText(paneID.uuidString, at: 1, in: upsertStmt)
                bindText(content, at: 2, in: upsertStmt)
                sqlite3_bind_double(upsertStmt, 3, updatedAt)
                bindText(entry.tabID.uuidString, at: 4, in: upsertStmt)
                guard sqlite3_step(upsertStmt) == SQLITE_DONE else { return false }
            } else {
                sqlite3_reset(deleteStmt)
                sqlite3_clear_bindings(deleteStmt)
                bindText(paneID.uuidString, at: 1, in: deleteStmt)
                guard sqlite3_step(deleteStmt) == SQLITE_DONE else { return false }
            }
        }
        return true
    }

    private nonisolated static func exec(_ sql: String, on handle: OpaquePointer) -> Bool {
        sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK
    }

    private nonisolated static func bindText(
        _ value: String,
        at index: Int32,
        in stmt: OpaquePointer
    ) {
        sqlite3_bind_text(stmt, index, value, -1, sqliteTransient)
    }

    private nonisolated static func bindOptionalText(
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

    private nonisolated static func columnText(at index: Int32, in stmt: OpaquePointer) -> String? {
        guard sqlite3_column_type(stmt, index) != SQLITE_NULL,
            let cStr = sqlite3_column_text(stmt, index)
        else {
            return nil
        }
        return String(cString: cStr)
    }
}
