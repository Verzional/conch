import Foundation
import GhosttyTerminal
import Testing

@testable import Conch

@MainActor
struct AppStateWorkspaceTests {
    private func makeTempDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("conch-appstate-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func makeAppState(
        root: URL,
        loadPersistedWorkspaces: Bool = false
    ) -> (AppState, UserDefaults, String) {
        let suiteName = "conch.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName) ?? .standard
        let state = AppState(
            userDefaults: defaults,
            configURL: root.appendingPathComponent("config.toml"),
            detectFirstRun: { .none },
            dockedModeFileURL: nil,
            databaseURL: root.appendingPathComponent("conch.sqlite"),
            loadPersistedWorkspaces: loadPersistedWorkspaces,
            startWatchingWorkspaces: false
        )
        return (state, defaults, suiteName)
    }

    @Test func appStateFirstRunMaterializesDetectedAgentPresetAndPreservesExistingConfig() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let configURL = root.appendingPathComponent("config.toml")
        let defaults = UserDefaults(suiteName: "conch.tests.\(UUID().uuidString)") ?? .standard

        let first = AppState(
            userDefaults: defaults,
            configURL: configURL,
            detectFirstRun: { FirstRunDefaults(externalEditor: "zed", detectedAgentCLI: "claude") },
            dockedModeFileURL: nil,
            databaseURL: root.appendingPathComponent("conch.sqlite"),
            loadPersistedWorkspaces: false,
            startWatchingWorkspaces: false,
            persistsSession: false
        )
        #expect(first.config.externalEditor == "zed")
        #expect(first.config.presets["default"]?.map(\.name) == ["Agent", "Shell"])
        #expect(first.config.presets["default"]?.first?.cmd == "claude")

        // A second launch must not re-probe or rewrite the materialized file.
        let before = try String(contentsOf: configURL, encoding: .utf8)
        let second = AppState(
            userDefaults: defaults,
            configURL: configURL,
            detectFirstRun: { FirstRunDefaults(externalEditor: "cursor", detectedAgentCLI: "codex") },
            dockedModeFileURL: nil,
            databaseURL: root.appendingPathComponent("conch.sqlite"),
            loadPersistedWorkspaces: false,
            startWatchingWorkspaces: false,
            persistsSession: false
        )
        #expect(second.config == first.config)
        #expect(try String(contentsOf: configURL, encoding: .utf8) == before)
    }

    @Test func spawnPresetFromMenuReplacesOnlyUntouchedIdleShell() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let project = root.appendingPathComponent("repo", isDirectory: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        try """
            [[presets.default.tabs]]
            name = "Agent"
            kind = "agent"
            cmd = "claude"

            [[presets.default.tabs]]
            name = "Shell"
            kind = "shell"
            """.write(to: root.appendingPathComponent("config.toml"), atomically: true, encoding: .utf8)

        let (state, defaults, suite) = makeAppState(root: root)
        defer { defaults.removePersistentDomain(forName: suite) }
        let workspace = state.addWorkspace(url: project)
        let untouched = try #require(workspace.activeTab)

        // 1. Untouched idle shell is replaced in place.
        let replaced = state.spawnPresetFromMenu(named: "default")
        #expect(replaced.map(\.name) == ["Agent", "Shell"])
        #expect(workspace.tabs.map(\.name) == ["Agent", "Shell"])
        #expect(!workspace.tabs.contains { $0.id == untouched.id })

        // 2. Active Agent tab with a running initial command is preserved; preset is appended.
        let agent = try #require(workspace.activeTab)
        #expect(agent.initialCommand == "claude")
        state.spawnPresetFromMenu(named: nil)
        #expect(workspace.tabs.map(\.name) == ["Agent", "Shell", "Agent", "Shell"])
        #expect(workspace.tabs.first?.id == agent.id)

        // 3. Shell with user command activity is preserved; preset is appended.
        let busyShell = state.addTab(to: workspace, name: "Shell", kind: .shell)
        busyShell.hasUserCommandActivity = true
        workspace.activeTabID = busyShell.id
        let countBefore = workspace.tabs.count
        state.spawnPresetFromMenu(named: "default")
        #expect(workspace.tabs.count == countBefore + 2)
        #expect(workspace.tabs.contains { $0.id == busyShell.id })

        // 4. Unknown presets are a no-op.
        #expect(state.spawnPresetFromMenu(named: "missing").isEmpty)
        #expect(workspace.tabs.count == countBefore + 2)
    }

    @Test func addTabAlwaysDefaultsShellNameToShell() {
        let workspace = Workspace(rootURL: URL(fileURLWithPath: "/tmp", isDirectory: true))
        #expect(workspace.tabs.map(\.name) == ["Shell"])
        workspace.addTab()
        workspace.addTab()
        #expect(workspace.tabs.map(\.name) == ["Shell", "Shell", "Shell"])
        #expect(workspace.activeTab?.id == workspace.tabs.last?.id)
    }

    @Test func closeTabRefusesToCloseLastTab() {
        let workspace = Workspace(rootURL: URL(fileURLWithPath: "/tmp", isDirectory: true))
        let onlyID = workspace.tabs[0].id
        workspace.closeTab(id: onlyID)
        #expect(workspace.tabs.count == 1)

        let second = workspace.addTab()
        workspace.closeTab(id: second.id)
        #expect(workspace.tabs.count == 1)
        #expect(workspace.activeTab?.id == onlyID)
    }

    @Test func selectTabIsBoundsSafe() {
        let workspace = Workspace(rootURL: URL(fileURLWithPath: "/tmp", isDirectory: true))
        let second = workspace.addTab()
        workspace.selectTab(at: 1)
        #expect(workspace.activeTab?.id == workspace.tabs[0].id)
        workspace.selectTab(at: 9)
        workspace.selectTab(at: 0)
        workspace.selectTab(at: -3)
        #expect(workspace.activeTab?.id == workspace.tabs[0].id)
        workspace.selectTab(at: 2)
        #expect(workspace.activeTab?.id == second.id)
    }

    @Test func selectTabOffsetWrapsInBothDirections() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let (state, defaults, suite) = makeAppState(root: root)
        defer { defaults.removePersistentDomain(forName: suite) }

        let workspace = state.addWorkspace(url: root)
        let first = try #require(workspace.tabs.first)

        // No-op when only 1 tab exists.
        state.selectTabInActiveWorkspace(offset: 1)
        state.selectTabInActiveWorkspace(offset: -1)
        #expect(workspace.activeTab?.id == first.id)

        let second = state.addTab(to: workspace)
        let third = state.addTab(to: workspace)
        #expect(workspace.activeTab?.id == third.id)

        // Wrap forward from last tab to first tab.
        state.selectTabInActiveWorkspace(offset: 1)
        #expect(workspace.activeTab?.id == first.id)

        // Wrap backward from first tab to last tab.
        state.selectTabInActiveWorkspace(offset: -1)
        #expect(workspace.activeTab?.id == third.id)

        // Step backward to middle tab.
        state.selectTabInActiveWorkspace(offset: -1)
        #expect(workspace.activeTab?.id == second.id)
    }

    @Test func newWorkspaceAlwaysStartsWithSingleShellAndSpawnPresetAddsConfiguredTabs() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let project = root.appendingPathComponent("project", isDirectory: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)

        // Even if a legacy `.conch.toml` exists in the repo, adding the workspace starts with 1 Shell tab.
        try "[[tabs]]\nname = \"Legacy\"\nkind = \"server\"\ncmd = \"pnpm dev\"\n".write(
            to: project.appendingPathComponent(".conch.toml"),
            atomically: true,
            encoding: .utf8
        )

        let globalConfig = """
            font_family = "SF Mono"
            font_size = 13

            [[presets.web.tabs]]
            name = "API"
            kind = "server"
            cmd = "go run ."

            [[presets.web.tabs]]
            name = "Frontend"
            kind = "server"
            cmd = "pnpm dev"
            """
        try globalConfig.write(
            to: root.appendingPathComponent("config.toml"),
            atomically: true,
            encoding: .utf8
        )

        let (state, defaults, suite) = makeAppState(root: root)
        defer { defaults.removePersistentDomain(forName: suite) }

        let workspace = state.addWorkspace(url: project)
        #expect(workspace.tabs.count == 1)
        #expect(workspace.tabs[0].kind == .shell)
        #expect(workspace.tabs[0].initialCommand == nil)
        #expect(state.activeWorkspaceID == workspace.id)

        // Built-in default preset via `conch spawn`
        #expect(ConchSpawnCommandParser.parse("conch spawn") == .spawn(presetName: nil))
        #expect(ConchSpawnCommandParser.parse("conch spawn web") == .spawn(presetName: "web"))
        #expect(ConchSpawnCommandParser.parse("echo conch spawn") == nil)

        let defaultSpawned = state.spawnPreset(named: nil, in: workspace)
        #expect(defaultSpawned.map(\.name) == ["Shell"])
        #expect(defaultSpawned.map(\.kind) == [.shell])
        #expect(defaultSpawned.map(\.initialCommand) == [nil])
        #expect(workspace.activeTab?.id == defaultSpawned.first?.id)

        // Named global preset `web`
        let webSpawned = state.spawnPreset(named: "web", in: workspace)
        #expect(webSpawned.map(\.name) == ["API", "Frontend"])
        #expect(webSpawned.map(\.initialCommand) == ["go run .", "pnpm dev"])
        #expect(workspace.activeTab?.id == webSpawned.first?.id)
    }

    @Test func spawnPresetReloadsEditedConfigFromDiskImmediately() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let project = root.appendingPathComponent("repo", isDirectory: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)

        let configURL = root.appendingPathComponent("config.toml")
        let (state, defaults, suite) = makeAppState(root: root)
        defer { defaults.removePersistentDomain(forName: suite) }

        let workspace = state.addWorkspace(url: project)

        // Simulate external editor updating `~/.config/conch/config.toml` after launch.
        let editedTOML = """
            font_family = "SF Mono"
            font_size = 13

            [[presets.default.tabs]]
            name = "Agent"
            kind = "agent"
            cmd = "agcyolo"

            [[presets.default.tabs]]
            name = "Server"
            kind = "server"
            cmd = "pnpm dev"

            [[presets.default.tabs]]
            name = "Shell"
            kind = "shell"
            """
        try editedTOML.write(to: configURL, atomically: true, encoding: .utf8)

        let spawned = state.spawnPreset(named: nil, in: workspace)
        #expect(spawned.map(\.name) == ["Agent", "Server", "Shell"])
        #expect(spawned.map(\.initialCommand) == ["agcyolo", "pnpm dev", nil])
        #expect(state.config.resolvedPreset(named: nil)?.first?.cmd == "agcyolo")
    }

    @Test func workspaceWithoutRecipeGetsSingleShell() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let (state, defaults, suite) = makeAppState(root: root)
        defer { defaults.removePersistentDomain(forName: suite) }

        let workspace = state.addWorkspace(url: root)
        #expect(workspace.tabs.count == 1)
        #expect(workspace.tabs[0].kind == .shell)
        #expect(workspace.tabs[0].initialCommand == nil)
    }

    @Test func tabCommandsActOnActiveWorkspace() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let (state, defaults, suite) = makeAppState(root: root)
        defer { defaults.removePersistentDomain(forName: suite) }

        let workspace = state.addWorkspace(url: root)
        state.newTabInActiveWorkspace()
        #expect(workspace.tabs.count == 2)
        state.selectTabInActiveWorkspace(at: 1)
        #expect(workspace.activeTab?.id == workspace.tabs[0].id)
        state.closeActiveTab()
        #expect(workspace.tabs.count == 1)
        state.closeActiveTab()
        #expect(workspace.tabs.count == 1)
    }

    @Test func selectWorkspaceByIndexIsBoundsSafe() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let firstDir = root.appendingPathComponent("one", isDirectory: true)
        let secondDir = root.appendingPathComponent("two", isDirectory: true)
        try FileManager.default.createDirectory(at: firstDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: secondDir, withIntermediateDirectories: true)

        let (state, defaults, suite) = makeAppState(root: root)
        defer { defaults.removePersistentDomain(forName: suite) }

        let first = state.addWorkspace(url: firstDir)
        let second = state.addWorkspace(url: secondDir)

        state.selectWorkspace(at: 1)
        #expect(state.activeWorkspaceID == first.id)
        state.selectWorkspace(at: 9)
        state.selectWorkspace(at: 0)
        #expect(state.activeWorkspaceID == first.id)
        state.selectWorkspace(at: 2)
        #expect(state.activeWorkspaceID == second.id)
    }

    @Test func updateConfigClampsAndPersists() async throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let (state, defaults, suite) = makeAppState(root: root)
        defer { defaults.removePersistentDomain(forName: suite) }

        var config = state.config
        config.fontSize = 999
        config.theme = .tokyoNight
        state.updateConfig(config)

        #expect(state.config.fontSize == 32)
        #expect(state.config.theme == .tokyoNight)
    }

    @Test func workspaceReorderingPersistsOrderAcrossReload() async throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let alphaDir = root.appendingPathComponent("alpha", isDirectory: true)
        let betaDir = root.appendingPathComponent("beta", isDirectory: true)
        let gammaDir = root.appendingPathComponent("gamma", isDirectory: true)
        for dir in [alphaDir, betaDir, gammaDir] {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }

        let dbURL = root.appendingPathComponent("conch.sqlite")
        let configURL = root.appendingPathComponent("config.toml")
        let suite = "conch.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        defer { defaults.removePersistentDomain(forName: suite) }

        let state = AppState(
            userDefaults: defaults,
            configURL: configURL,
            detectFirstRun: { .none },
            dockedModeFileURL: nil,
            databaseURL: dbURL,
            loadPersistedWorkspaces: false
        )
        let alpha = state.addWorkspace(url: alphaDir)
        let beta = state.addWorkspace(url: betaDir)
        let gamma = state.addWorkspace(url: gammaDir)

        state.moveWorkspace(fromID: gamma.id, toID: alpha.id)
        #expect(state.workspaces.map(\.id) == [gamma.id, alpha.id, beta.id])

        // Moving via IndexSet (move beta from index 2 to index 1)
        state.moveWorkspaces(fromOffsets: IndexSet(integer: 2), toOffset: 1)
        #expect(state.workspaces.map(\.id) == [gamma.id, beta.id, alpha.id])

        await state.flushPersistence()

        let reloaded = AppState(
            userDefaults: defaults,
            configURL: configURL,
            detectFirstRun: { .none },
            dockedModeFileURL: nil,
            databaseURL: dbURL,
            loadPersistedWorkspaces: true
        )
        #expect(reloaded.workspaces.map(\.id) == [gamma.id, beta.id, alpha.id])
    }

    @Test func tabReorderingNudgingAndRenamePersistToSQLite() async throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let projectDir = root.appendingPathComponent("repo", isDirectory: true)
        try FileManager.default.createDirectory(at: projectDir, withIntermediateDirectories: true)

        let dbURL = root.appendingPathComponent("conch.sqlite")
        let configURL = root.appendingPathComponent("config.toml")
        let suite = "conch.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        defer { defaults.removePersistentDomain(forName: suite) }

        let state = AppState(
            userDefaults: defaults,
            configURL: configURL,
            detectFirstRun: { .none },
            dockedModeFileURL: nil,
            databaseURL: dbURL,
            loadPersistedWorkspaces: false
        )
        let workspace = state.addWorkspace(url: projectDir)
        let first = workspace.tabs[0]
        let second = state.addTab(to: workspace, name: "API", kind: .server)
        let third = state.addTab(to: workspace, name: "Worker", kind: .shell)

        // Active tab is `third` at index 2. Nudging right at right edge is a no-op.
        state.moveActiveTabInActiveWorkspace(offset: 1)
        #expect(workspace.tabs.map(\.id) == [first.id, second.id, third.id])

        // Nudge active tab left twice -> index 0; further left nudge is bounds-safe no-op.
        state.moveActiveTabInActiveWorkspace(offset: -1)
        #expect(workspace.tabs.map(\.id) == [first.id, third.id, second.id])
        state.moveActiveTabInActiveWorkspace(offset: -1)
        #expect(workspace.tabs.map(\.id) == [third.id, first.id, second.id])
        state.moveActiveTabInActiveWorkspace(offset: -1)
        #expect(workspace.tabs.map(\.id) == [third.id, first.id, second.id])

        // Reorder by ID: move `second` to `third`'s slot.
        state.moveTab(fromID: second.id, toID: third.id, in: workspace)
        #expect(workspace.tabs.map(\.id) == [second.id, third.id, first.id])

        // Rename tab trims whitespace and ignores blank names.
        state.renameTab(id: second.id, to: "   ", in: workspace)
        #expect(second.name == "API")
        state.renameTab(id: second.id, to: "  Backend  ", in: workspace)
        #expect(second.name == "Backend")

        await state.flushPersistence()

        let reloaded = AppState(
            userDefaults: defaults,
            configURL: configURL,
            detectFirstRun: { .none },
            dockedModeFileURL: nil,
            databaseURL: dbURL,
            loadPersistedWorkspaces: true
        )
        let restoredWorkspace = try #require(reloaded.workspaces.first)
        #expect(restoredWorkspace.tabs.map(\.id) == [second.id, third.id, first.id])
        #expect(restoredWorkspace.tabs.first?.name == "Backend")
    }

    @Test func renamingLiveShellTabResolvesPresetIconWithoutMutatingKind() async throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let projectDir = root.appendingPathComponent("repo", isDirectory: true)
        try FileManager.default.createDirectory(at: projectDir, withIntermediateDirectories: true)

        let configURL = root.appendingPathComponent("config.toml")
        let customConfig = """
            font_family = "SF Mono"

            [[presets.default.tabs]]
            name = "Agent"
            kind = "agent"
            cmd = "antigravity"
            icon = "wand.and.stars"

            [[presets.default.tabs]]
            name = "Server"
            kind = "server"
            cmd = "pnpm dev"
            """
        try customConfig.write(to: configURL, atomically: true, encoding: .utf8)

        let dbURL = root.appendingPathComponent("conch.sqlite")
        let suite = "conch.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        defer { defaults.removePersistentDomain(forName: suite) }

        let state = AppState(
            userDefaults: defaults,
            configURL: configURL,
            detectFirstRun: { .none },
            dockedModeFileURL: nil,
            databaseURL: dbURL,
            loadPersistedWorkspaces: false
        )
        let workspace = state.addWorkspace(url: projectDir)
        let shellTab = workspace.tabs[0]
        #expect(shellTab.kind == .shell)
        #expect(shellTab.resolvedSymbolName == "terminal")

        // Rename to "Agent": icon updates from config.toml, but `kind` stays `.shell`!
        state.renameTab(id: shellTab.id, to: "Agent", in: workspace)
        #expect(shellTab.name == "Agent")
        #expect(shellTab.kind == .shell)
        #expect(shellTab.iconSymbol == "wand.and.stars")
        #expect(shellTab.resolvedSymbolName == "wand.and.stars")

        await state.flushPersistence()

        let reloaded = AppState(
            userDefaults: defaults,
            configURL: configURL,
            detectFirstRun: { .none },
            dockedModeFileURL: nil,
            databaseURL: dbURL,
            loadPersistedWorkspaces: true
        )
        let restoredTab = try #require(reloaded.workspaces.first?.tabs.first)
        #expect(restoredTab.name == "Agent")
        #expect(restoredTab.kind == .shell)
        #expect(restoredTab.iconSymbol == "wand.and.stars")
        #expect(restoredTab.resolvedSymbolName == "wand.and.stars")

        // Rename to an arbitrary custom name: falls back to `kind.symbolName` ("terminal").
        reloaded.renameTab(id: restoredTab.id, to: "Scratch", in: reloaded.workspaces[0])
        #expect(restoredTab.iconSymbol == nil)
        #expect(restoredTab.resolvedSymbolName == "terminal")
    }

    @Test func spawnPresetReplacingTabIDReplacesInPlaceAndLeavesUnknownPresetUntouched() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let project = root.appendingPathComponent("repo", isDirectory: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)

        let fixtureConfig = """
            [[presets.default.tabs]]
            name = "Agent"
            kind = "agent"
            cmd = "agy"

            [[presets.default.tabs]]
            name = "Server"
            kind = "server"
            cmd = "pnpm dev"

            [[presets.default.tabs]]
            name = "Shell"
            kind = "shell"
            """
        try fixtureConfig.write(
            to: root.appendingPathComponent("config.toml"), atomically: true, encoding: .utf8)

        let (state, defaults, suite) = makeAppState(root: root)
        defer { defaults.removePersistentDomain(forName: suite) }

        let workspace = state.addWorkspace(url: project)
        let originalShell = workspace.tabs[0]

        // 1. Unknown preset leaves tabs untouched.
        let unknown = state.spawnPreset(
            named: "does-not-exist",
            in: workspace,
            replacingTabID: originalShell.id
        )
        #expect(unknown.isEmpty)
        #expect(workspace.tabs.map(\.id) == [originalShell.id])

        // 2. Single tab `[Shell]` replaced in place -> `[Agent, Server, Shell]`.
        let replacedSingle = state.spawnPreset(
            named: nil,
            in: workspace,
            replacingTabID: originalShell.id
        )
        #expect(replacedSingle.map(\.name) == ["Agent", "Server", "Shell"])
        #expect(workspace.tabs.map(\.name) == ["Agent", "Server", "Shell"])
        #expect(!workspace.tabs.contains { $0.id == originalShell.id })
        #expect(workspace.activeTab?.id == replacedSingle.first?.id)

        // 3. Middle tab `[A, Shell, B]` replaced in place -> `[A, Agent, Server, Shell, B]`.
        let ws2Dir = root.appendingPathComponent("repo2", isDirectory: true)
        try FileManager.default.createDirectory(at: ws2Dir, withIntermediateDirectories: true)
        let ws2 = state.addWorkspace(url: ws2Dir)
        let tabA = ws2.tabs[0]
        tabA.name = "A"
        let middleShell = state.addTab(to: ws2, name: "Shell", kind: .shell)
        let tabB = state.addTab(to: ws2, name: "B", kind: .shell)
        #expect(ws2.tabs.map(\.name) == ["A", "Shell", "B"])

        let replacedMiddle = state.spawnPreset(
            named: nil,
            in: ws2,
            replacingTabID: middleShell.id
        )
        #expect(ws2.tabs.map(\.name) == ["A", "Agent", "Server", "Shell", "B"])
        #expect(ws2.tabs.first?.id == tabA.id)
        #expect(ws2.tabs.last?.id == tabB.id)
        #expect(ws2.activeTab?.id == replacedMiddle.first?.id)
    }

    @Test func persistedAgentAndServerTabsRestoreAsIdleShellsWithoutRerunningInitialCommand()
        async throws
    {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let projectDir = root.appendingPathComponent("repo", isDirectory: true)
        let agentSubdir = projectDir.appendingPathComponent("agent-cwd", isDirectory: true)
        let serverSubdir = projectDir.appendingPathComponent("server-cwd", isDirectory: true)
        try FileManager.default.createDirectory(at: agentSubdir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: serverSubdir, withIntermediateDirectories: true)

        let configURL = root.appendingPathComponent("config.toml")
        let customConfig = """
            font_family = "SF Mono"

            [[presets.default.tabs]]
            name = "Agent"
            kind = "agent"
            cmd = "agcyolo"
            icon = "wand.and.stars"

            [[presets.default.tabs]]
            name = "Server"
            kind = "server"
            cmd = "pnpm dev"

            [[presets.default.tabs]]
            name = "Shell"
            kind = "shell"
            """
        try customConfig.write(to: configURL, atomically: true, encoding: .utf8)

        let dbURL = root.appendingPathComponent("conch.sqlite")
        let suite = "conch.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        defer { defaults.removePersistentDomain(forName: suite) }

        let state = AppState(
            userDefaults: defaults,
            configURL: configURL,
            detectFirstRun: { .none },
            dockedModeFileURL: nil,
            databaseURL: dbURL,
            loadPersistedWorkspaces: false
        )
        let workspace = state.addWorkspace(url: projectDir)
        let spawned = state.spawnPreset(
            named: nil,
            in: workspace,
            replacingTabID: workspace.tabs[0].id
        )
        #expect(spawned.map(\.initialCommand) == ["agcyolo", "pnpm dev", nil])

        state.updateTabWorkingDirectory(agentSubdir, for: spawned[0], in: workspace)
        state.updateTabWorkingDirectory(serverSubdir, for: spawned[1], in: workspace)

        // Session snapshots always strip one-shot `initialCommand` before persisting.
        let snapshot = state.makeSessionSnapshot()
        let persistedTabs = try #require(snapshot.workspaces.first?.tabs)
        #expect(persistedTabs.map(\.initialCommand) == [nil, nil, nil])

        await state.flushPersistence()

        // Also verify legacy databases containing non-null `initial_command` restore as idle shells.
        let legacySnapshot = SessionSnapshot(
            workspaces: [
                PersistedWorkspaceSnapshot(
                    id: workspace.id,
                    path: projectDir.standardizedFileURL.path,
                    sortOrder: 0,
                    activeTabID: spawned[0].id,
                    tabs: [
                        PersistedTabSnapshot(
                            id: spawned[0].id,
                            name: "Agent",
                            kind: .agent,
                            initialCommand: "agcyolo",
                            iconSymbol: "wand.and.stars",
                            lastWorkingDirectory: agentSubdir.standardizedFileURL.path,
                            sortOrder: 0
                        ),
                        PersistedTabSnapshot(
                            id: spawned[1].id,
                            name: "Server",
                            kind: .server,
                            initialCommand: "pnpm dev",
                            iconSymbol: nil,
                            lastWorkingDirectory: serverSubdir.standardizedFileURL.path,
                            sortOrder: 1
                        ),
                    ]
                )
            ],
            activeWorkspaceID: workspace.id
        )
        await state.sessionStore.saveSnapshot(legacySnapshot)

        let reloaded = AppState(
            userDefaults: defaults,
            configURL: configURL,
            detectFirstRun: { .none },
            dockedModeFileURL: nil,
            databaseURL: dbURL,
            loadPersistedWorkspaces: true
        )
        let restoredWorkspace = try #require(reloaded.workspaces.first)
        #expect(restoredWorkspace.tabs.map(\.name) == ["Agent", "Server"])
        #expect(restoredWorkspace.tabs.map(\.kind) == [.agent, .server])
        #expect(restoredWorkspace.tabs.map(\.initialCommand) == [nil, nil])
        #expect(restoredWorkspace.tabs[0].iconSymbol == "wand.and.stars")
        #expect(
            restoredWorkspace.tabs[0].lastWorkingDirectory?.standardizedFileURL
                == agentSubdir.standardizedFileURL
        )
        #expect(
            restoredWorkspace.tabs[1].lastWorkingDirectory?.standardizedFileURL
                == serverSubdir.standardizedFileURL
        )
        #expect(
            restoredWorkspace.tabs[0].terminalState.configuration.envVars["CONCH_INITIAL_COMMAND"]
                == nil
        )
        #expect(
            restoredWorkspace.tabs[1].terminalState.configuration.envVars["CONCH_INITIAL_COMMAND"]
                == nil
        )
    }

    @Test func shortcutCardIsMutuallyExclusiveWithAllOtherOverlays() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let projectDir = root.appendingPathComponent("repo", isDirectory: true)
        try FileManager.default.createDirectory(at: projectDir, withIntermediateDirectories: true)

        let (state, defaults, suite) = makeAppState(root: root)
        defer { defaults.removePersistentDomain(forName: suite) }
        state.addWorkspace(url: projectDir)

        // Opening shortcut card dismisses Quick Switcher, Unstaged Popover, and Terminal Search.
        state.isQuickSwitcherOpen = true
        state.toggleShortcutCard()
        #expect(state.isShortcutCardOpen)
        #expect(!state.isQuickSwitcherOpen)

        state.isUnstagedPopoverOpen = true
        #expect(state.isUnstagedPopoverOpen)
        #expect(!state.isShortcutCardOpen)

        state.toggleShortcutCard()
        #expect(state.isShortcutCardOpen)
        #expect(!state.isUnstagedPopoverOpen)

        state.openTerminalSearch()
        #expect(state.isTerminalSearchOpen)
        #expect(!state.isShortcutCardOpen)

        state.toggleShortcutCard()
        #expect(state.isShortcutCardOpen)
        #expect(!state.isTerminalSearchOpen)

        state.isQuickSwitcherOpen = true
        #expect(state.isQuickSwitcherOpen)
        #expect(!state.isShortcutCardOpen)

        // dismissAllOverlays closes shortcut card as well.
        state.toggleShortcutCard()
        #expect(state.isShortcutCardOpen)
        state.dismissAllOverlays()
        #expect(!state.isShortcutCardOpen)
        #expect(!state.isQuickSwitcherOpen)
        #expect(!state.isUnstagedPopoverOpen)
        #expect(!state.isTerminalSearchOpen)
    }

    @Test func recentWorkspacesRecordDeduplicateCapAtFiveAndFilterOpenAndMissingDirs() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let dirs = try (1...6).map { index -> URL in
            let url = root.appendingPathComponent("ws-\(index)", isDirectory: true)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            return url
        }

        let (state, defaults, suite) = makeAppState(root: root)
        defer { defaults.removePersistentDomain(forName: suite) }

        // Add 6 workspaces; recentWorkspaceURLs caps at 5, most-recent first.
        let added = dirs.map { state.addWorkspace(url: $0) }
        #expect(
            state.recentWorkspaceURLs == [
                dirs[5].standardizedFileURL,
                dirs[4].standardizedFileURL,
                dirs[3].standardizedFileURL,
                dirs[2].standardizedFileURL,
                dirs[1].standardizedFileURL,
            ]
        )
        // All 5 are currently open, so availableRecentWorkspaceURLs is empty.
        #expect(state.availableRecentWorkspaceURLs.isEmpty)

        // Removing ws-2 puts it at the front and makes it available.
        state.removeWorkspace(id: added[1].id)
        #expect(state.recentWorkspaceURLs.first == dirs[1].standardizedFileURL)
        #expect(state.availableRecentWorkspaceURLs == [dirs[1].standardizedFileURL])

        // Re-adding ws-5 moves it to the front without duplicating.
        state.addOrFocusWorkspace(at: dirs[4])
        #expect(
            state.recentWorkspaceURLs == [
                dirs[4].standardizedFileURL,
                dirs[1].standardizedFileURL,
                dirs[5].standardizedFileURL,
                dirs[3].standardizedFileURL,
                dirs[2].standardizedFileURL,
            ]
        )

        // Remove ws-4, then delete ws-2 on disk: available excludes open + deleted.
        state.removeWorkspace(id: added[3].id)
        try FileManager.default.removeItem(at: dirs[1])
        #expect(state.availableRecentWorkspaceURLs == [dirs[3].standardizedFileURL])

        // Secondary scratch window reads persisted recent paths without overwriting UserDefaults.
        let scratch = AppState(
            userDefaults: defaults,
            configURL: root.appendingPathComponent("config.toml"),
            detectFirstRun: { .none },
            dockedModeFileURL: nil,
            databaseURL: root.appendingPathComponent("conch.sqlite"),
            loadPersistedWorkspaces: false,
            startWatchingWorkspaces: false,
            persistsSession: false
        )
        #expect(scratch.recentWorkspaceURLs.contains(dirs[3].standardizedFileURL))
        let persistedBeforeScratchAdd = defaults.stringArray(forKey: AppState.recentWorkspacePathsKey)
        scratch.addWorkspace(url: dirs[0])
        #expect(
            defaults.stringArray(forKey: AppState.recentWorkspacePathsKey)
                == persistedBeforeScratchAdd
        )
    }
}
