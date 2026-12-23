import Foundation
import GhosttyTerminal
import SQLite3
import Testing

@testable import Conch

struct SQLiteSessionStoreTests {
    private func makeTempDirectory() throws -> URL {
        try TestFixtures.makeTempDirectory(prefix: "conch-sqlite")
    }

    @Test func roundTripsWorkspacesTabsOrderLastCwdAndActiveSelections() async throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let dbURL = root.appendingPathComponent("conch.sqlite")
        let store = SQLiteSessionStore(databaseURL: dbURL)

        let ws1ID = UUID()
        let ws2ID = UUID()
        let tab1ID = UUID()
        let tab2ID = UUID()
        let tab3ID = UUID()

        let snapshot = SessionSnapshot(
            workspaces: [
                PersistedWorkspaceSnapshot(
                    id: ws1ID,
                    path: "/hm/dev/alpha",
                    sortOrder: 0,
                    activeTabID: tab2ID,
                    tabs: [
                        PersistedTabSnapshot(
                            id: tab1ID,
                            name: "Agent",
                            kind: .agent,
                            initialCommand: "antigravity",
                            lastWorkingDirectory: "/hm/dev/alpha",
                            sortOrder: 0
                        ),
                        PersistedTabSnapshot(
                            id: tab2ID,
                            name: "Shell",
                            kind: .shell,
                            initialCommand: nil,
                            lastWorkingDirectory: "/hm/dev/alpha/src",
                            sortOrder: 1
                        ),
                    ]
                ),
                PersistedWorkspaceSnapshot(
                    id: ws2ID,
                    path: "/hm/dev/beta",
                    sortOrder: 1,
                    activeTabID: tab3ID,
                    tabs: [
                        PersistedTabSnapshot(
                            id: tab3ID,
                            name: "Server",
                            kind: .server,
                            initialCommand: "pnpm dev",
                            lastWorkingDirectory: nil,
                            sortOrder: 0
                        )
                    ]
                ),
            ],
            activeWorkspaceID: ws2ID
        )

        await store.saveSnapshot(snapshot)

        let loaded = await store.loadSnapshot()
        #expect(loaded == snapshot)

        let syncLoaded = SQLiteSessionStore.loadSnapshotSync(from: dbURL)
        #expect(syncLoaded == snapshot)
    }

    @Test func enforcesPrivatePosixPermissionsOnDatabaseDirectoryAndFiles() async throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let dbDir = root.appendingPathComponent("private-db", isDirectory: true)
        let dbURL = dbDir.appendingPathComponent("conch.sqlite", isDirectory: false)
        let store = SQLiteSessionStore(databaseURL: dbURL)

        let wsID = UUID()
        let tabID = UUID()
        await store.saveSnapshot(
            SessionSnapshot(
                workspaces: [
                    PersistedWorkspaceSnapshot(
                        id: wsID,
                        path: "/tmp/perm-test",
                        sortOrder: 0,
                        activeTabID: tabID,
                        tabs: [
                            PersistedTabSnapshot(
                                id: tabID,
                                name: "Shell",
                                kind: .shell,
                                initialCommand: nil,
                                lastWorkingDirectory: nil,
                                sortOrder: 0
                            )
                        ]
                    )
                ],
                activeWorkspaceID: wsID
            )
        )

        let fm = FileManager.default
        let dirAttrs = try fm.attributesOfItem(atPath: dbDir.path)
        let dirMode = (dirAttrs[.posixPermissions] as? NSNumber)?.intValue
        #expect(dirMode == 0o700)

        let dbAttrs = try fm.attributesOfItem(atPath: dbURL.path)
        let dbMode = (dbAttrs[.posixPermissions] as? NSNumber)?.intValue
        #expect(dbMode == 0o600)

        for suffix in ["-wal", "-shm"] {
            let sidecarPath = dbURL.path + suffix
            if fm.fileExists(atPath: sidecarPath) {
                let attrs = try fm.attributesOfItem(atPath: sidecarPath)
                let mode = (attrs[.posixPermissions] as? NSNumber)?.intValue
                #expect(mode == 0o600)
            }
        }
    }

    @Test func recordsTabHistoryWorkspaceFrequenciesAndPreservesHistoryAcrossSnapshotSaves()
        async throws
    {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let dbURL = root.appendingPathComponent("conch.sqlite")
        let store = SQLiteSessionStore(databaseURL: dbURL)

        let ws1ID = UUID()
        let ws2ID = UUID()
        let tab1ID = UUID()
        let tab2ID = UUID()

        let initialSnapshot = SessionSnapshot(
            workspaces: [
                PersistedWorkspaceSnapshot(
                    id: ws1ID,
                    path: "/hm/dev/one",
                    sortOrder: 0,
                    activeTabID: tab1ID,
                    tabs: [
                        PersistedTabSnapshot(
                            id: tab1ID, name: "Shell", kind: .shell,
                            initialCommand: nil, lastWorkingDirectory: nil, sortOrder: 0
                        )
                    ]
                ),
                PersistedWorkspaceSnapshot(
                    id: ws2ID,
                    path: "/hm/dev/two",
                    sortOrder: 1,
                    activeTabID: tab2ID,
                    tabs: [
                        PersistedTabSnapshot(
                            id: tab2ID, name: "Shell", kind: .shell,
                            initialCommand: nil, lastWorkingDirectory: nil, sortOrder: 0
                        )
                    ]
                ),
            ],
            activeWorkspaceID: ws1ID
        )
        await store.saveSnapshot(initialSnapshot)

        await store.recordCommand(
            workspaceID: ws1ID, tabID: tab1ID, command: "git status", cwd: "/hm/dev/one",
            createdAt: 100
        )
        await store.recordCommand(
            workspaceID: ws1ID, tabID: tab1ID, command: "pnpm test", cwd: "/hm/dev/one",
            createdAt: 101
        )
        await store.recordCommand(
            workspaceID: ws1ID, tabID: tab1ID, command: "pnpm test", cwd: "/hm/dev/one",
            createdAt: 102
        )
        await store.recordCommand(
            workspaceID: ws2ID, tabID: tab2ID, command: "cargo check", cwd: "/hm/dev/two",
            createdAt: 103
        )

        // Saving a snapshot that removes ws2 must cascade-delete ws2's history while preserving ws1's.
        let trimmedSnapshot = SessionSnapshot(
            workspaces: [initialSnapshot.workspaces[0]],
            activeWorkspaceID: ws1ID
        )
        await store.saveSnapshot(trimmedSnapshot)

        let tab1History = await store.tabHistory(tabID: tab1ID, limit: 10)
        #expect(tab1History == ["git status", "pnpm test", "pnpm test"])

        let ws1Freqs = await store.workspaceCommandFrequencies(workspaceID: ws1ID, limit: 10)
        #expect(ws1Freqs.first?.command == "pnpm test")
        #expect(ws1Freqs.first?.count == 2)

        let ws2Freqs = await store.workspaceCommandFrequencies(workspaceID: ws2ID, limit: 10)
        #expect(ws2Freqs.isEmpty)

        // CompletionEngine ranks workspace-frequent commands ahead of less frequent ones.
        let engine = CompletionEngine(
            historyFileURL: root.appendingPathComponent(".missing_history"),
            homeDirectoryURL: root
        )
        let suggestions = await engine.suggest(
            for: "pnpm ",
            workingDirectory: root,
            workspaceCommandFrequencies: ws1Freqs
        )
        let topHistory = suggestions.first { $0.kind == .history }
        #expect(topHistory?.insertText == "pnpm test")
        #expect(topHistory?.subtitle == "Workspace")
    }

    @Test @MainActor func appStateMigratesLegacyUserDefaultsAndRestoresSQLiteSession() async throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let wsA = root.appendingPathComponent("alpha", isDirectory: true)
        let wsB = root.appendingPathComponent("beta", isDirectory: true)
        let nestedA = wsA.appendingPathComponent("sub", isDirectory: true)
        try FileManager.default.createDirectory(at: nestedA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: wsB, withIntermediateDirectories: true)

        let dbURL = root.appendingPathComponent("conch.sqlite")
        let configURL = root.appendingPathComponent("config.toml")
        let (defaults, suiteName) = TestFixtures.makeIsolatedUserDefaults(prefix: "conch.migration")
        defer { defaults.removePersistentDomain(forName: suiteName) }

        defaults.set([wsA.path, wsB.path], forKey: AppState.legacyPersistedPathsKey)

        // 1. First launch migrates legacy UserDefaults paths into SQLite and clears the legacy key.
        let firstLaunch = AppState(
            userDefaults: defaults,
            configURL: configURL,
            detectFirstRun: { .none },
            dockedModeFileURL: nil,
            databaseURL: dbURL,
            loadPersistedWorkspaces: true
        )
        await firstLaunch.flushPersistence()

        #expect(
            firstLaunch.workspaces.map(\.rootURL.standardizedFileURL) == [
                wsA.standardizedFileURL, wsB.standardizedFileURL,
            ])
        #expect(defaults.stringArray(forKey: AppState.legacyPersistedPathsKey) == nil)

        // Mutate tabs, lastWorkingDirectory, and active workspace/tab, then flush to SQLite.
        let alphaWorkspace = firstLaunch.workspaces[0]
        let extraTab = firstLaunch.addTab(
            to: alphaWorkspace,
            name: "Logs",
            kind: .shell
        )
        firstLaunch.updatePaneWorkingDirectory(
            nestedA, for: extraTab.focusedPane, in: alphaWorkspace
        )
        firstLaunch.selectWorkspace(at: 2)
        await firstLaunch.flushPersistence()

        // 2. Second launch restores exact workspace order, tabs, last_cwd, and active selections.
        let secondLaunch = AppState(
            userDefaults: defaults,
            configURL: configURL,
            detectFirstRun: { .none },
            dockedModeFileURL: nil,
            databaseURL: dbURL,
            loadPersistedWorkspaces: true
        )
        #expect(secondLaunch.workspaces.count == 2)
        #expect(secondLaunch.activeWorkspaceID == firstLaunch.workspaces[1].id)
        #expect(secondLaunch.workspaces[0].tabs.map(\.name) == ["Shell", "Logs"])
        #expect(secondLaunch.workspaces[0].activeTabID == extraTab.id)
        #expect(
            secondLaunch.workspaces[0].tabs[1].focusedPane.lastWorkingDirectory?.standardizedFileURL
                == nestedA.standardizedFileURL
        )
        #expect(
            secondLaunch.workspaces[0].tabs[1].focusedPane.terminalState.configuration
                .workingDirectory
                == nestedA.standardizedFileURL.path
        )
    }

    @Test func migratesLegacyDatabaseMissingIconSymbolAndPersistsIconSymbol() async throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let dbURL = root.appendingPathComponent("legacy.sqlite")
        let wsID = UUID()
        let tabID = UUID()

        // Create a v1 database without the `icon_symbol` column on `tabs`.
        var handle: OpaquePointer?
        #expect(sqlite3_open(dbURL.path, &handle) == SQLITE_OK)
        let legacySQL = """
            CREATE TABLE app_meta (key TEXT PRIMARY KEY, value TEXT);
            CREATE TABLE workspaces (
                id TEXT PRIMARY KEY,
                path TEXT NOT NULL UNIQUE,
                sort_order INTEGER NOT NULL,
                active_tab_id TEXT
            );
            CREATE TABLE tabs (
                id TEXT PRIMARY KEY,
                workspace_id TEXT NOT NULL REFERENCES workspaces(id) ON DELETE CASCADE,
                name TEXT NOT NULL,
                kind TEXT NOT NULL,
                initial_command TEXT,
                last_cwd TEXT,
                sort_order INTEGER NOT NULL
            );
            INSERT INTO app_meta (key, value) VALUES ('schema_version', '1');
            INSERT INTO workspaces (id, path, sort_order, active_tab_id)
                VALUES ('\(wsID.uuidString)', '/tmp/legacy', 0, '\(tabID.uuidString)');
            INSERT INTO tabs (id, workspace_id, name, kind, initial_command, last_cwd, sort_order)
                VALUES ('\(tabID.uuidString)', '\(wsID.uuidString)', 'Shell', 'shell', NULL, NULL, 0);
            """
        #expect(sqlite3_exec(handle, legacySQL, nil, nil, nil) == SQLITE_OK)
        sqlite3_close(handle)

        let store = SQLiteSessionStore(databaseURL: dbURL)
        let migratedInitial = await store.loadSnapshot()
        #expect(migratedInitial.workspaces.count == 1)
        #expect(migratedInitial.workspaces[0].tabs[0].iconSymbol == nil)

        // Now save a snapshot with a custom `iconSymbol` and verify round-trip persistence.
        let updated = SessionSnapshot(
            workspaces: [
                PersistedWorkspaceSnapshot(
                    id: wsID,
                    path: "/tmp/legacy",
                    sortOrder: 0,
                    activeTabID: tabID,
                    tabs: [
                        PersistedTabSnapshot(
                            id: tabID,
                            name: "Agent",
                            kind: .shell,
                            initialCommand: nil,
                            iconSymbol: "sparkles",
                            lastWorkingDirectory: nil,
                            sortOrder: 0
                        )
                    ]
                )
            ],
            activeWorkspaceID: wsID
        )
        await store.saveSnapshot(updated)

        let reloaded = SQLiteSessionStore.loadSnapshotSync(from: dbURL)
        #expect(reloaded == updated)
        #expect(reloaded.workspaces[0].tabs[0].iconSymbol == "sparkles")
    }

    @Test func persistsScrollbackAcrossSnapshotUpdatesAndClearsWhenRemoved() async throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let dbURL = root.appendingPathComponent("scrollback.sqlite")
        let store = SQLiteSessionStore(databaseURL: dbURL)

        let wsID = UUID()
        let tabA = UUID()
        let tabB = UUID()
        let initialSnapshot = SessionSnapshot(
            workspaces: [
                PersistedWorkspaceSnapshot(
                    id: wsID,
                    path: "/tmp/scrollback-repo",
                    sortOrder: 0,
                    activeTabID: tabA,
                    tabs: [
                        PersistedTabSnapshot(
                            id: tabA,
                            name: "Shell",
                            kind: .shell,
                            initialCommand: nil,
                            lastWorkingDirectory: "/tmp/scrollback-repo",
                            sortOrder: 0
                        ),
                        PersistedTabSnapshot(
                            id: tabB,
                            name: "Server",
                            kind: .server,
                            initialCommand: nil,
                            lastWorkingDirectory: "/tmp/scrollback-repo",
                            sortOrder: 1
                        ),
                    ]
                )
            ],
            activeWorkspaceID: wsID
        )
        await store.saveSnapshot(initialSnapshot)

        let ansiA = "\u{1B}[2m❯\u{1B}[0m \u{1B}[1mls\u{1B}[0m\nREADME.md\u{1B}[0m"
        let ansiB = "Server ready on :3000\u{1B}[0m"
        await store.saveTabScrollback(ansiA, for: tabA)
        SQLiteSessionStore.saveSessionAndScrollbacksSync(
            snapshot: initialSnapshot,
            paneScrollbacks: [tabB: (tabID: tabB, content: ansiB)],
            to: dbURL
        )

        // Subsequent metadata snapshot saves must preserve persisted scrollbacks.
        await store.saveSnapshot(initialSnapshot)
        let loaded = SQLiteSessionStore.loadSnapshotSync(from: dbURL)
        #expect(loaded.workspaces.first?.tabs[0].restoredScrollback == ansiA)
        #expect(loaded.workspaces.first?.tabs[1].restoredScrollback == ansiB)

        // Saving `nil` clears scrollback (e.g., after `clear`).
        await store.saveTabScrollback(nil, for: tabA)
        let afterClear = await store.loadSnapshot()
        #expect(afterClear.workspaces.first?.tabs[0].restoredScrollback == nil)
        #expect(afterClear.workspaces.first?.tabs[1].restoredScrollback == ansiB)
    }

    @Test func workspaceHistorySpansTabsAndQueuedCommandsReplayAfterSnapshotCommit() async throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let dbURL = root.appendingPathComponent("history.sqlite")
        let store = SQLiteSessionStore(databaseURL: dbURL)

        let wsID = UUID()
        let tabA = UUID()
        let tabB = UUID()

        // Command recorded BEFORE the workspace row exists must be queued, not dropped.
        await store.recordCommand(workspaceID: wsID, tabID: tabA, command: "git status", cwd: nil)
        #expect(await store.workspaceHistory(workspaceID: wsID).isEmpty)

        let snapshot = SessionSnapshot(
            workspaces: [
                PersistedWorkspaceSnapshot(
                    id: wsID,
                    path: "/tmp/history-repo",
                    sortOrder: 0,
                    activeTabID: tabA,
                    tabs: [
                        PersistedTabSnapshot(
                            id: tabA, name: "Shell", kind: .shell, initialCommand: nil,
                            lastWorkingDirectory: nil, sortOrder: 0),
                        PersistedTabSnapshot(
                            id: tabB, name: "Shell 2", kind: .shell, initialCommand: nil,
                            lastWorkingDirectory: nil, sortOrder: 1),
                    ]
                )
            ],
            activeWorkspaceID: wsID
        )
        await store.saveSnapshot(snapshot)
        await store.recordCommand(workspaceID: wsID, tabID: tabB, command: "ls -la", cwd: nil)

        #expect(await store.workspaceHistory(workspaceID: wsID) == ["git status", "ls -la"])
        #expect(await store.tabHistory(tabID: tabA) == ["git status"])
        #expect(await store.workspaceHistory(workspaceID: wsID, limit: 1) == ["ls -la"])
    }

    @Test func atomicSessionAndScrollbackFlushPreservesUntouchedScrollbacks() async throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let dbURL = root.appendingPathComponent("atomic.sqlite")
        let store = SQLiteSessionStore(databaseURL: dbURL)

        let wsID = UUID()
        let tabKeep = UUID()
        let tabClear = UUID()
        let tabNew = UUID()
        func snapshot(cwd: String, tabs: [UUID]) -> SessionSnapshot {
            SessionSnapshot(
                workspaces: [
                    PersistedWorkspaceSnapshot(
                        id: wsID,
                        path: "/tmp/atomic-repo",
                        sortOrder: 0,
                        activeTabID: tabs.first,
                        tabs: tabs.enumerated().map { index, id in
                            PersistedTabSnapshot(
                                id: id, name: "Tab \(index)", kind: .shell, initialCommand: nil,
                                lastWorkingDirectory: cwd, sortOrder: index)
                        }
                    )
                ],
                activeWorkspaceID: wsID
            )
        }

        await store.saveSnapshot(snapshot(cwd: "/tmp/a", tabs: [tabKeep, tabClear]))
        await store.saveTabScrollback("keep-me\u{1B}[0m", for: tabKeep)
        await store.saveTabScrollback("clear-me\u{1B}[0m", for: tabClear)

        // Quit-time flush: `tabKeep` is omitted (untouched/unbooted), `tabClear` is cleared,
        // `tabNew` gets fresh content, and the session snapshot (new cwd + new tab) commits too.
        SQLiteSessionStore.saveSessionAndScrollbacksSync(
            snapshot: snapshot(cwd: "/tmp/b", tabs: [tabKeep, tabClear, tabNew]),
            scrollbacks: [tabClear: nil, tabNew: "fresh\u{1B}[0m"],
            to: dbURL
        )

        let loaded = SQLiteSessionStore.loadSnapshotSync(from: dbURL)
        let tabs = try #require(loaded.workspaces.first?.tabs)
        #expect(tabs.count == 3)
        #expect(tabs.allSatisfy { $0.lastWorkingDirectory == "/tmp/b" })
        #expect(tabs[0].restoredScrollback == "keep-me\u{1B}[0m")
        #expect(tabs[1].restoredScrollback == nil)
        #expect(tabs[2].restoredScrollback == "fresh\u{1B}[0m")
    }

    @Test func failedMidTransactionWriteRollsBackWithoutWipingExistingSession() async throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let dbURL = root.appendingPathComponent("rollback.sqlite")
        let store = SQLiteSessionStore(databaseURL: dbURL)

        let existingWS = UUID()
        let existingTab = UUID()
        let validSnapshot = SessionSnapshot(
            workspaces: [
                PersistedWorkspaceSnapshot(
                    id: existingWS,
                    path: "/tmp/valid-repo",
                    sortOrder: 0,
                    activeTabID: existingTab,
                    tabs: [
                        PersistedTabSnapshot(
                            id: existingTab, name: "Shell", kind: .shell, initialCommand: nil,
                            lastWorkingDirectory: "/tmp/valid-repo", sortOrder: 0)
                    ]
                )
            ],
            activeWorkspaceID: existingWS
        )
        await store.saveSnapshot(validSnapshot)
        await store.saveTabScrollback("saved-output\u{1B}[0m", for: existingTab)

        // Two distinct workspace IDs sharing the same UNIQUE `path` cause `INSERT INTO workspaces`
        // to fail with SQLITE_CONSTRAINT_UNIQUE *after* `DELETE FROM workspaces WHERE id NOT IN`
        // has already removed `existingWS`. Checked writes must roll back cleanly.
        let badWS1 = UUID()
        let badWS2 = UUID()
        let invalidSnapshot = SessionSnapshot(
            workspaces: [
                PersistedWorkspaceSnapshot(
                    id: badWS1, path: "/tmp/duplicate-path", sortOrder: 0, activeTabID: nil, tabs: []
                ),
                PersistedWorkspaceSnapshot(
                    id: badWS2, path: "/tmp/duplicate-path", sortOrder: 1, activeTabID: nil, tabs: []
                ),
            ],
            activeWorkspaceID: badWS1
        )

        await store.saveSnapshot(invalidSnapshot)
        let afterAsyncFailure = await store.loadSnapshot()
        #expect(afterAsyncFailure.workspaces.map(\.id) == [existingWS])
        #expect(afterAsyncFailure.workspaces.first?.tabs.first?.restoredScrollback == "saved-output\u{1B}[0m")

        store.saveSessionAndScrollbacksSync(
            snapshot: invalidSnapshot,
            scrollbacks: [existingTab: nil]
        )
        let afterSyncFailure = SQLiteSessionStore.loadSnapshotSync(from: dbURL)
        #expect(afterSyncFailure.workspaces.map(\.id) == [existingWS])
        #expect(afterSyncFailure.workspaces.first?.tabs.first?.restoredScrollback == "saved-output\u{1B}[0m")
    }

    @Test func quitSyncFlushPersistsQueuedPendingCommandsAtomically() async throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let dbURL = root.appendingPathComponent("quit-pending.sqlite")
        let store = SQLiteSessionStore(databaseURL: dbURL)

        let wsID = UUID()
        let tabID = UUID()

        // Record commands before the brand-new workspace row exists so they enter `pendingCommands`.
        await store.recordCommand(
            workspaceID: wsID, tabID: tabID, command: "git status", cwd: "/tmp/new-ws", createdAt: 10
        )
        await store.recordCommand(
            workspaceID: wsID, tabID: tabID, command: "swift test", cwd: "/tmp/new-ws", createdAt: 11
        )
        #expect(await store.workspaceHistory(workspaceID: wsID).isEmpty)

        let quitSnapshot = SessionSnapshot(
            workspaces: [
                PersistedWorkspaceSnapshot(
                    id: wsID,
                    path: "/tmp/new-ws",
                    sortOrder: 0,
                    activeTabID: tabID,
                    tabs: [
                        PersistedTabSnapshot(
                            id: tabID, name: "Shell", kind: .shell, initialCommand: nil,
                            lastWorkingDirectory: "/tmp/new-ws", sortOrder: 0)
                    ]
                )
            ],
            activeWorkspaceID: wsID
        )

        // Quit-time synchronous flush commits workspaces, queued pending commands, and scrollback together.
        store.saveSessionAndScrollbacksSync(
            snapshot: quitSnapshot,
            scrollbacks: [tabID: "❯ git status\u{1B}[0m"]
        )

        let loaded = SQLiteSessionStore.loadSnapshotSync(from: dbURL)
        #expect(loaded.workspaces.first?.tabs.first?.restoredScrollback == "❯ git status\u{1B}[0m")
        #expect(await store.workspaceHistory(workspaceID: wsID) == ["git status", "swift test"])
        #expect(await store.tabHistory(tabID: tabID) == ["git status", "swift test"])
    }

    @Test func saveTabScrollbackReportsFalseUntilParentTabRowExists() async throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let store = SQLiteSessionStore(databaseURL: root.appendingPathComponent("flag.sqlite"))
        let wsID = UUID()
        let tabID = UUID()

        #expect(await store.saveTabScrollback("early\u{1B}[0m", for: tabID) == false)

        await store.saveSnapshot(
            SessionSnapshot(
                workspaces: [
                    PersistedWorkspaceSnapshot(
                        id: wsID, path: "/tmp/flag-repo", sortOrder: 0, activeTabID: tabID,
                        tabs: [
                            PersistedTabSnapshot(
                                id: tabID, name: "Shell", kind: .shell, initialCommand: nil,
                                lastWorkingDirectory: nil, sortOrder: 0)
                        ])
                ],
                activeWorkspaceID: wsID
            )
        )

        #expect(await store.saveTabScrollback("late\u{1B}[0m", for: tabID) == true)
        #expect(await store.saveTabScrollback(nil, for: tabID) == true)
    }

    @MainActor
    @Test func scrollbackGenerationTracksDirtyAndPersistedState() {
        let clean = TerminalPane(kind: .shell)
        #expect(!clean.needsScrollbackPersistence)

        let withCommand = TerminalPane(kind: .agent, initialCommand: "agy")
        #expect(withCommand.needsScrollbackPersistence)

        clean.markScrollbackDirty()
        #expect(clean.needsScrollbackPersistence)

        let generation = clean.scrollbackGeneration
        clean.markScrollbackPersisted(generation: generation)
        #expect(!clean.needsScrollbackPersistence)

        clean.markScrollbackDirty()
        clean.markScrollbackPersisted(generation: generation)
        #expect(clean.needsScrollbackPersistence)
    }

    @Test func migratesV3DatabaseToV4PaneScrollbackAndStaysClearedAcrossReopen() async throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let dbURL = root.appendingPathComponent("v3-legacy.sqlite")
        let wsID = UUID()
        let tabID = UUID()

        // Construct an authentic schema v3 SQLite database with `tab_scrollback`.
        var handle: OpaquePointer?
        #expect(sqlite3_open(dbURL.path, &handle) == SQLITE_OK)
        let db = try #require(handle)
        let v3Schema = """
            PRAGMA foreign_keys = ON;
            CREATE TABLE app_meta (key TEXT PRIMARY KEY, value TEXT);
            CREATE TABLE workspaces (
                id TEXT PRIMARY KEY,
                path TEXT NOT NULL UNIQUE,
                sort_order INTEGER NOT NULL,
                active_tab_id TEXT
            );
            CREATE TABLE tabs (
                id TEXT PRIMARY KEY,
                workspace_id TEXT NOT NULL REFERENCES workspaces(id) ON DELETE CASCADE,
                name TEXT NOT NULL,
                kind TEXT NOT NULL,
                initial_command TEXT,
                icon_symbol TEXT,
                last_cwd TEXT,
                sort_order INTEGER NOT NULL
            );
            CREATE TABLE command_history (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                workspace_id TEXT NOT NULL REFERENCES workspaces(id) ON DELETE CASCADE,
                tab_id TEXT NOT NULL,
                command TEXT NOT NULL,
                cwd TEXT,
                created_at REAL NOT NULL
            );
            CREATE TABLE tab_scrollback (
                tab_id TEXT PRIMARY KEY REFERENCES tabs(id) ON DELETE CASCADE,
                content TEXT NOT NULL,
                updated_at REAL NOT NULL
            );
            INSERT INTO app_meta (key, value) VALUES ('schema_version', '3');
            INSERT INTO app_meta (key, value) VALUES ('active_workspace_id', '\(wsID.uuidString)');
            INSERT INTO workspaces (id, path, sort_order, active_tab_id)
                VALUES ('\(wsID.uuidString)', '/tmp/v3-repo', 0, '\(tabID.uuidString)');
            INSERT INTO tabs (id, workspace_id, name, kind, initial_command, icon_symbol, last_cwd, sort_order)
                VALUES ('\(tabID.uuidString)', '\(wsID.uuidString)', 'Shell', 'shell', NULL, NULL, '/tmp/v3-repo', 0);
            INSERT INTO tab_scrollback (tab_id, content, updated_at)
                VALUES ('\(tabID.uuidString)', 'v3-migrated-output\u{1B}[0m', 100.0);
            """
        #expect(sqlite3_exec(db, v3Schema, nil, nil, nil) == SQLITE_OK)
        sqlite3_close_v2(db)

        // Opening in v4 migrates `tab_scrollback` -> `pane_scrollback` without data loss.
        let migrated = SQLiteSessionStore.loadSnapshotSync(from: dbURL)
        #expect(migrated.hasSavedSession == true)
        #expect(migrated.workspaces.count == 1)
        #expect(migrated.workspaces[0].tabs[0].restoredScrollback == "v3-migrated-output\u{1B}[0m")
        #expect(migrated.workspaces[0].tabs[0].paneScrollbacks[tabID] == "v3-migrated-output\u{1B}[0m")

        // Clearing scrollback in v4 must stay cleared across reopen (legacy `tab_scrollback` was dropped).
        let store = SQLiteSessionStore(databaseURL: dbURL)
        #expect(await store.saveTabScrollback(nil, for: tabID) == true)

        let reopened = SQLiteSessionStore.loadSnapshotSync(from: dbURL)
        #expect(reopened.workspaces[0].tabs[0].restoredScrollback == nil)
        #expect(reopened.workspaces[0].tabs[0].paneScrollbacks.isEmpty)
    }

    @Test func persistsAndRestoresSplitLayoutFocusedPaneAndPerPaneScrollbacks() async throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let dbURL = root.appendingPathComponent("split-v4.sqlite")
        let store = SQLiteSessionStore(databaseURL: dbURL)

        let wsID = UUID()
        let tabID = UUID()
        let paneA = tabID
        let paneB = UUID()
        let splitID = UUID()
        let layout = PersistedSplitNode.split(
            id: splitID,
            axis: .horizontal,
            ratio: 0.45,
            first: .leaf(paneID: paneA, lastWorkingDirectory: "/tmp/pane-a"),
            second: .leaf(paneID: paneB, lastWorkingDirectory: "/tmp/pane-b")
        )

        let snapshot = SessionSnapshot(
            workspaces: [
                PersistedWorkspaceSnapshot(
                    id: wsID,
                    path: "/tmp/split-repo",
                    sortOrder: 0,
                    activeTabID: tabID,
                    tabs: [
                        PersistedTabSnapshot(
                            id: tabID,
                            name: "Shell",
                            kind: .shell,
                            initialCommand: nil,
                            lastWorkingDirectory: "/tmp/pane-b",
                            sortOrder: 0,
                            splitLayout: layout,
                            focusedPaneID: paneB
                        )
                    ]
                )
            ],
            activeWorkspaceID: wsID,
            hasSavedSession: true
        )

        store.saveSessionAndScrollbacksSync(
            snapshot: snapshot,
            paneScrollbacks: [
                paneA: (tabID: tabID, content: "pane-a-scrollback"),
                paneB: (tabID: tabID, content: "pane-b-scrollback"),
            ]
        )

        let loaded = SQLiteSessionStore.loadSnapshotSync(from: dbURL)
        #expect(loaded.hasSavedSession == true)
        let tab = try #require(loaded.workspaces.first?.tabs.first)
        #expect(tab.splitLayout == layout)
        #expect(tab.focusedPaneID == paneB)
        #expect(tab.paneScrollbacks[paneA] == "pane-a-scrollback")
        #expect(tab.paneScrollbacks[paneB] == "pane-b-scrollback")
    }

    @MainActor
    @Test func distinguishesBrandNewDBFromIntentionallyEmptiedSession() async throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let dbURL = root.appendingPathComponent("empty-session.sqlite")
        let configURL = root.appendingPathComponent("config.toml")
        let (defaults, suiteName) = TestFixtures.makeIsolatedUserDefaults(prefix: "conch.test")
        defer { defaults.removePersistentDomain(forName: suiteName) }

        // Brand-new DB has `hasSavedSession == false` -> seeds `$HOME`.
        #expect(SQLiteSessionStore.loadSnapshotSync(from: dbURL).hasSavedSession == false)
        let firstLaunch = AppState(
            userDefaults: defaults,
            configURL: configURL,
            detectFirstRun: { .none },
            dockedModeFileURL: nil,
            databaseURL: dbURL,
            loadPersistedWorkspaces: true,
            startWatchingWorkspaces: false
        )
        #expect(firstLaunch.workspaces.count == 1)

        // Removing the last workspace persists an intentionally empty session (`hasSavedSession == true`).
        let onlyID = try #require(firstLaunch.workspaces.first?.id)
        firstLaunch.removeWorkspace(id: onlyID)
        await firstLaunch.flushPersistence()

        let emptySnapshot = SQLiteSessionStore.loadSnapshotSync(from: dbURL)
        #expect(emptySnapshot.hasSavedSession == true)
        #expect(emptySnapshot.workspaces.isEmpty)

        // Relaunching keeps workspaces empty instead of re-seeding `$HOME`.
        let secondLaunch = AppState(
            userDefaults: defaults,
            configURL: configURL,
            detectFirstRun: { .none },
            dockedModeFileURL: nil,
            databaseURL: dbURL,
            loadPersistedWorkspaces: true,
            startWatchingWorkspaces: false
        )
        #expect(secondLaunch.workspaces.isEmpty)
        #expect(secondLaunch.activeWorkspaceID == nil)
    }

    @MainActor
    @Test func closingOriginalRootSplitPanePreservesSurvivingPaneScrollbackAndPrunesOrphanedRow()
        async throws
    {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let workspaceDir = root.appendingPathComponent("repo", isDirectory: true)
        try FileManager.default.createDirectory(at: workspaceDir, withIntermediateDirectories: true)
        let dbURL = root.appendingPathComponent("split-surviving.sqlite")
        let configURL = root.appendingPathComponent("config.toml")
        let (defaults, suiteName) = TestFixtures.makeIsolatedUserDefaults(prefix: "conch.test.surviving")
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let appState = AppState(
            userDefaults: defaults,
            configURL: configURL,
            detectFirstRun: { .none },
            dockedModeFileURL: nil,
            databaseURL: dbURL,
            loadPersistedWorkspaces: false,
            startWatchingWorkspaces: false,
            persistsSession: true,
            initialConfig: .default,
            initialWorkspaceURL: workspaceDir
        )

        let workspace = try #require(appState.activeWorkspace)
        let tab = try #require(workspace.activeTab)
        let pane1 = tab.focusedPane
        #expect(pane1.id == tab.id)

        // Split root pane P1 -> creates P2 and focuses P2.
        appState.splitFocusedPane(axis: .horizontal)
        let pane2 = tab.focusedPane
        #expect(pane2.id != pane1.id)

        // Persist scrollbacks for both P1 and P2.
        pane1.hasCompletedInitialBoot = true
        pane1.markScrollbackDirty()
        pane1.captureScrollbackForPersistence = { .captured("pane-1-scrollback") }
        pane2.hasCompletedInitialBoot = true
        pane2.markScrollbackDirty()
        pane2.captureScrollbackForPersistence = { .captured("pane-2-scrollback") }
        appState.persistSessionAndScrollbacksSync()

        let beforeClose = SQLiteSessionStore.loadSnapshotSync(from: dbURL)
        let beforeTab = try #require(beforeClose.workspaces.first?.tabs.first)
        #expect(beforeTab.paneScrollbacks[pane1.id] == "pane-1-scrollback")
        #expect(beforeTab.paneScrollbacks[pane2.id] == "pane-2-scrollback")

        // Focus and close original root pane P1, leaving P2 as the sole surviving pane.
        appState.focusPane(id: pane1.id, in: tab, workspace: workspace)
        appState.closeFocusedPane()
        #expect(!tab.isSplit)
        #expect(tab.focusedPaneID == pane2.id)
        #expect(tab.id == pane1.id)

        appState.persistSessionAndScrollbacksSync()

        // Verify persisted snapshot keeps P2's layout/scrollback and pruned P1's orphaned row.
        let afterClose = SQLiteSessionStore.loadSnapshotSync(from: dbURL)
        let afterTab = try #require(afterClose.workspaces.first?.tabs.first)
        #expect(afterTab.focusedPaneID == pane2.id)
        #expect(afterTab.splitLayout?.allPaneIDs == [pane2.id])
        #expect(afterTab.paneScrollbacks[pane2.id] == "pane-2-scrollback")
        #expect(afterTab.paneScrollbacks[pane1.id] == nil)

        // Relaunch AppState and confirm P2 restores with its preserved scrollback staged for boot.
        let relaunched = AppState(
            userDefaults: defaults,
            configURL: configURL,
            detectFirstRun: { .none },
            dockedModeFileURL: nil,
            databaseURL: dbURL,
            loadPersistedWorkspaces: true,
            startWatchingWorkspaces: false,
            persistsSession: true,
            initialConfig: .default
        )
        let restoredTab = try #require(relaunched.activeWorkspace?.activeTab)
        #expect(restoredTab.focusedPaneID == pane2.id)
        #expect(restoredTab.focusedPane.id == pane2.id)
        let stagedScrollbackURL = ConchShellIntegration.defaultScrollbackRestoreDirectory()
            .appendingPathComponent("\(pane2.id.uuidString).ansi", isDirectory: false)
        defer { try? FileManager.default.removeItem(at: stagedScrollbackURL) }
        #expect(try String(contentsOf: stagedScrollbackURL, encoding: .utf8) == "pane-2-scrollback")
    }
}
