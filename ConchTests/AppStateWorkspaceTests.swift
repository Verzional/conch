import Foundation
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
            databaseURL: root.appendingPathComponent("conch.sqlite"),
            loadPersistedWorkspaces: loadPersistedWorkspaces
        )
        return (state, defaults, suiteName)
    }

    @Test func addTabNamesShellsSequentially() {
        let workspace = Workspace(rootURL: URL(fileURLWithPath: "/tmp", isDirectory: true))
        #expect(workspace.tabs.map(\.name) == ["Shell"])
        workspace.addTab()
        workspace.addTab()
        #expect(workspace.tabs.map(\.name) == ["Shell", "Shell 2", "Shell 3"])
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
        #expect(defaultSpawned.map(\.name) == ["Agent", "Server", "Shell"])
        #expect(defaultSpawned.map(\.kind) == [.agent, .server, .shell])
        #expect(defaultSpawned.map(\.initialCommand) == ["antigravity", "pnpm dev", nil])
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
}
