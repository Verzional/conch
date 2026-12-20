import Foundation
import os
import SQLite3

extension SQLiteSessionStore {

    // MARK: - Pane Scrollback Persistence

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

    // MARK: - Atomic Quit Flush (Session + Scrollbacks)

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

    // MARK: - Scrollback SQL Helpers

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
}
