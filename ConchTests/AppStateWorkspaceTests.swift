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

    private func makeAppState(root: URL) -> (AppState, UserDefaults, String) {
        let suiteName = "conch.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName) ?? .standard
        let state = AppState(
            userDefaults: defaults,
            configURL: root.appendingPathComponent("config.toml"),
            loadPersistedWorkspaces: false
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

    @Test func workspaceWithRecipeSpawnsConfiguredTabs() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let project = root.appendingPathComponent("project", isDirectory: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        let toml = """
            [[tabs]]
            name = "Agent"
            kind = "agent"
            cmd = "antigravity"

            [[tabs]]
            name = "Server"
            kind = "server"
            cmd = "pnpm dev"

            [[tabs]]
            name = "Shell"
            kind = "shell"
            """
        try toml.write(
            to: project.appendingPathComponent(".conch.toml"), atomically: true, encoding: .utf8)

        let (state, defaults, suite) = makeAppState(root: root)
        defer { defaults.removePersistentDomain(forName: suite) }

        let workspace = state.addWorkspace(url: project)
        #expect(workspace.tabs.map(\.name) == ["Agent", "Server", "Shell"])
        #expect(workspace.tabs.map(\.kind) == [.agent, .server, .shell])
        #expect(workspace.tabs.map(\.initialCommand) == ["antigravity", "pnpm dev", nil])
        #expect(state.activeWorkspaceID == workspace.id)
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
