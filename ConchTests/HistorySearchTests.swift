import AppKit
import Foundation
import Testing

@testable import Conch

struct HistorySearchTests {
    private func makeTempDirectory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("conch-history-search-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test func sqliteAggregatesGlobalAndActiveWorkspaceCommandFrequencies() async throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let store = SQLiteSessionStore(databaseURL: root.appendingPathComponent("conch.sqlite"))
        let wsA = UUID()
        let wsB = UUID()
        let tabA = UUID()
        let tabB = UUID()

        await store.saveSnapshot(
            SessionSnapshot(
                workspaces: [
                    PersistedWorkspaceSnapshot(
                        id: wsA,
                        path: "/tmp/ws-a",
                        sortOrder: 0,
                        activeTabID: tabA,
                        tabs: [
                            PersistedTabSnapshot(
                                id: tabA,
                                name: "Shell",
                                kind: .shell,
                                initialCommand: nil,
                                lastWorkingDirectory: "/tmp/ws-a",
                                sortOrder: 0
                            )
                        ]
                    ),
                    PersistedWorkspaceSnapshot(
                        id: wsB,
                        path: "/tmp/ws-b",
                        sortOrder: 1,
                        activeTabID: tabB,
                        tabs: [
                            PersistedTabSnapshot(
                                id: tabB,
                                name: "Shell",
                                kind: .shell,
                                initialCommand: nil,
                                lastWorkingDirectory: "/tmp/ws-b",
                                sortOrder: 0
                            )
                        ]
                    ),
                ],
                activeWorkspaceID: wsA
            )
        )

        await store.recordCommand(
            workspaceID: wsA, tabID: tabA, command: "git status", cwd: "/tmp/ws-a", createdAt: 100
        )
        await store.recordCommand(
            workspaceID: wsB, tabID: tabB, command: "git status", cwd: "/tmp/ws-b", createdAt: 200
        )
        await store.recordCommand(
            workspaceID: wsA, tabID: tabA, command: "git status", cwd: "/tmp/ws-a", createdAt: 300
        )
        await store.recordCommand(
            workspaceID: wsB, tabID: tabB, command: "cargo test", cwd: "/tmp/ws-b", createdAt: 400
        )
        await store.recordCommand(
            workspaceID: wsA, tabID: tabA, command: "./scripts/verify.sh", cwd: "/tmp/ws-a",
            createdAt: 250
        )

        let entries = await store.allCommandHistoryFrequencies(activeWorkspaceID: wsA, limit: 50)
        #expect(entries.map(\.command) == ["cargo test", "git status", "./scripts/verify.sh"])

        let cargo = try #require(entries.first { $0.command == "cargo test" })
        #expect(cargo.totalCount == 1)
        #expect(cargo.workspaceCount == 0)
        #expect(cargo.lastUsedAt == 400)

        let gitStatus = try #require(entries.first { $0.command == "git status" })
        #expect(gitStatus.totalCount == 3)
        #expect(gitStatus.workspaceCount == 2)
        #expect(gitStatus.lastUsedAt == 300)

        let verify = try #require(entries.first { $0.command == "./scripts/verify.sh" })
        #expect(verify.totalCount == 1)
        #expect(verify.workspaceCount == 1)
        #expect(verify.lastUsedAt == 250)
    }

    @Test func fuzzyHistoryScoreHandlesMultiTokenSubsequenceAndRanking() {
        let gitStatusScore = CompletionTextMatcher.fuzzyHistoryScore(
            query: "git st",
            candidate: "git status"
        )
        let reversedOrderScore = CompletionTextMatcher.fuzzyHistoryScore(
            query: "git st",
            candidate: "stash git"
        )
        let verifyScore = CompletionTextMatcher.fuzzyHistoryScore(
            query: "vrfy",
            candidate: "./scripts/verify.sh"
        )
        let pnpmTestScore = CompletionTextMatcher.fuzzyHistoryScore(
            query: "pnpm tst",
            candidate: "pnpm run test"
        )

        #expect(gitStatusScore != nil)
        #expect(reversedOrderScore != nil)
        #expect((gitStatusScore ?? 0) > (reversedOrderScore ?? 0))
        #expect(verifyScore != nil)
        #expect(pnpmTestScore != nil)

        #expect(
            CompletionTextMatcher.fuzzyHistoryScore(query: "git missing", candidate: "git status")
                == nil
        )
        #expect(
            CompletionTextMatcher.fuzzyHistoryScore(query: "echo", candidate: "echo a\necho b")
                == nil
        )
        #expect(
            CompletionTextMatcher.fuzzyHistoryScore(query: "   ", candidate: "git status") == nil
        )
    }

    @Test func searchHistoryDeduplicatesScopesAndBoostsActiveWorkspace() async throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let zshHistoryURL = root.appendingPathComponent(".zsh_history")
        let zshContent = """
            : 1700000001:0;docker compose up
            : 1700000002:0;git status
            : 1700000003:0;kubectl get pods
            : 1700000004:0;echo multi\\
            line
            """
        try zshContent.write(to: zshHistoryURL, atomically: true, encoding: .utf8)

        let engine = CompletionEngine(historyFileURL: zshHistoryURL, homeDirectoryURL: root)

        let sqlHistory = [
            GlobalCommandHistoryEntry(
                command: "pnpm test",
                totalCount: 2,
                workspaceCount: 0,
                lastUsedAt: 100
            ),
            GlobalCommandHistoryEntry(
                command: "pnpm test --watch",
                totalCount: 1,
                workspaceCount: 1,
                lastUsedAt: 110
            ),
            GlobalCommandHistoryEntry(
                command: "git status",
                totalCount: 3,
                workspaceCount: 2,
                lastUsedAt: 120
            ),
        ]

        let sessionHistory = ["  ./scripts/verify.sh  ", "git status", "bad\nmultiline"]

        // 1. All scope, empty query: deduplicated, multiline skipped, recent + workspace lift first.
        let allEmpty = await engine.searchHistory(
            query: "",
            scope: .all,
            sessionHistory: sessionHistory,
            sqlHistory: sqlHistory,
            limit: 20
        )
        let allCommands = allEmpty.map(\.command)
        let hasMultiline = allCommands.contains { $0.contains("\n") }
        #expect(allCommands.count == Set(allCommands).count)
        #expect(!hasMultiline)
        #expect(allCommands.contains("docker compose up"))
        #expect(allCommands.contains("kubectl get pods"))
        #expect(allCommands.contains("pnpm test"))
        #expect(allCommands.contains("./scripts/verify.sh"))
        #expect(allEmpty.first?.isCurrentWorkspace == true)

        let gitEntry = try #require(allEmpty.first { $0.command == "git status" })
        #expect(gitEntry.isCurrentWorkspace == true)
        let dockerEntry = try #require(allEmpty.first { $0.command == "docker compose up" })
        #expect(dockerEntry.isCurrentWorkspace == false)

        // 2. Workspace scope excludes zsh-only and other-workspace SQL commands.
        let workspaceOnly = await engine.searchHistory(
            query: "",
            scope: .workspace,
            sessionHistory: sessionHistory,
            sqlHistory: sqlHistory,
            limit: 20
        )
        let wsCommands = Set(workspaceOnly.map(\.command))
        let allInWorkspace = workspaceOnly.allSatisfy(\.isCurrentWorkspace)
        #expect(wsCommands == Set(["./scripts/verify.sh", "git status", "pnpm test --watch"]))
        #expect(allInWorkspace)

        // 3. Fuzzy query boosts current-workspace match over other-workspace match.
        let pnpmMatches = await engine.searchHistory(
            query: "pnpm tst",
            scope: .all,
            sessionHistory: [],
            sqlHistory: [
                GlobalCommandHistoryEntry(
                    command: "pnpm test-other",
                    totalCount: 1,
                    workspaceCount: 0,
                    lastUsedAt: 200
                ),
                GlobalCommandHistoryEntry(
                    command: "pnpm test-local",
                    totalCount: 1,
                    workspaceCount: 1,
                    lastUsedAt: 190
                ),
            ],
            limit: 10
        )
        #expect(pnpmMatches.first?.command == "pnpm test-local")
        #expect(pnpmMatches.first?.isCurrentWorkspace == true)
    }

    @Test func searchHistorySwitchesAcrossZshBashFishAndUnsupportedShells() async throws {
        let fakeHome = try makeTempDirectory()
        let fishDir = fakeHome.appendingPathComponent(".local/share/fish", isDirectory: true)
        try FileManager.default.createDirectory(at: fishDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: fakeHome) }

        try Data(": 1700000001:0;deploy-zsh-prod\n".utf8).write(
            to: fakeHome.appendingPathComponent(".zsh_history")
        )
        try Data("#1700000002\ndeploy-bash-prod\n".utf8).write(
            to: fakeHome.appendingPathComponent(".bash_history")
        )
        try Data("- cmd: deploy-fish-prod\n  when: 1700000003\n".utf8).write(
            to: fishDir.appendingPathComponent("fish_history")
        )

        let engine = CompletionEngine(homeDirectoryURL: fakeHome)

        let zshHits = await engine.searchHistory(
            query: "deploy",
            scope: .all,
            sessionHistory: [],
            sqlHistory: [],
            shell: .zsh
        )
        #expect(zshHits.map(\.command) == ["deploy-zsh-prod"])

        let bashHits = await engine.searchHistory(
            query: "deploy",
            scope: .all,
            sessionHistory: [],
            sqlHistory: [],
            shell: .bash
        )
        #expect(bashHits.map(\.command) == ["deploy-bash-prod"])

        let fishHits = await engine.searchHistory(
            query: "deploy",
            scope: .all,
            sessionHistory: [],
            sqlHistory: [],
            shell: .fish
        )
        #expect(fishHits.map(\.command) == ["deploy-fish-prod"])

        let unsupportedHits = await engine.searchHistory(
            query: "deploy",
            scope: .all,
            sessionHistory: [],
            sqlHistory: [],
            shell: .unsupported
        )
        #expect(unsupportedHits.isEmpty)
    }

    @Test func historySearchStateLifecycleAndWrappingNavigation() {
        var state = HistorySearchState()
        #expect(!state.isOpen)
        #expect(state.scope == .all)

        // Opening with a single-line draft pre-seeds query and saves original draft.
        state.open(currentDraft: "  git st  ")
        #expect(state.isOpen)
        #expect(state.savedDraft == "  git st  ")
        #expect(state.query == "git st")
        #expect(state.scope == .all)

        let sample = [
            HistorySearchResult(command: "git status", isCurrentWorkspace: true, score: 900),
            HistorySearchResult(command: "git stash", isCurrentWorkspace: false, score: 800),
            HistorySearchResult(command: "git stage", isCurrentWorkspace: false, score: 700),
        ]
        state.applyResults(sample)
        #expect(state.selectedIndex == 0)
        #expect(state.selectedResult?.command == "git status")

        // Down and stepNext wrap cleanly.
        state.moveDown()
        #expect(state.selectedIndex == 1)
        state.stepNext()
        #expect(state.selectedIndex == 2)
        state.stepNext()
        #expect(state.selectedIndex == 0)

        // Up wraps to the last item.
        state.moveUp()
        #expect(state.selectedIndex == 2)

        // Switching scope resets selection index.
        state.setScope(.workspace)
        #expect(state.scope == .workspace)
        #expect(state.selectedIndex == 0)

        // Query strips newlines and resets selection.
        state.moveDown()
        state.updateQuery("pnpm\ntest")
        #expect(state.query == "pnpmtest")
        #expect(state.selectedIndex == 0)

        // Close resets all fields.
        state.close()
        #expect(!state.isOpen)
        #expect(state.query.isEmpty)
        #expect(state.savedDraft.isEmpty)
        #expect(state.results.isEmpty)

        // Multiline draft does not pre-seed query, but still preserves savedDraft.
        state.open(currentDraft: "echo hello\necho world")
        #expect(state.query.isEmpty)
        #expect(state.savedDraft == "echo hello\necho world")
    }

    @Test func ctrlRRemainsTerminalOwnedInHostShortcuts() {
        #expect(
            !TerminalHostShortcuts.isHostShortcut(
                charactersIgnoringModifiers: "r",
                keyCode: 15,
                modifierFlags: .control
            )
        )
        #expect(
            !TerminalHostShortcuts.isHostShortcut(
                charactersIgnoringModifiers: "R",
                keyCode: 15,
                modifierFlags: .control
            )
        )
    }

    @Test func historySearchFocusRequestDistinguishesOpenAndScopeToggle() {
        let onOpen = HistorySearchFocusRequest(selectAll: true)
        let onScopeToggle = HistorySearchFocusRequest(selectAll: false)

        #expect(onOpen.selectAll == true)
        #expect(onScopeToggle.selectAll == false)
        #expect(onOpen.id != onScopeToggle.id)
        #expect(onOpen != onScopeToggle)
    }
}
