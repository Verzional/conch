import Foundation
import Observation

@Observable
@MainActor
final class AppState {
    private static let persistedPathsKey = "conch.workspacePaths"

    struct BlockCopyRequest: Equatable, Sendable {
        let id: UUID
        let mode: BlockCopyMode
    }

    var workspaces: [Workspace] = []
    var activeWorkspaceID: UUID?
    var isSidebarVisible: Bool = true
    var isDiffDrawerOpen: Bool = false
    var isQuickSwitcherOpen: Bool = false
    var blockCopyRequest: BlockCopyRequest?
    var config: ConchConfig

    @ObservationIgnored private let userDefaults: UserDefaults
    @ObservationIgnored private let configURL: URL
    @ObservationIgnored private var configSaveTask: Task<Void, Never>?

    var activeWorkspace: Workspace? {
        workspaces.first { $0.id == activeWorkspaceID } ?? workspaces.first
    }

    init(
        userDefaults: UserDefaults = .standard,
        configURL: URL = ConchConfig.defaultURL,
        loadPersistedWorkspaces: Bool = true
    ) {
        self.userDefaults = userDefaults
        self.configURL = configURL
        self.config = ConchConfig.load(from: configURL)
        if loadPersistedWorkspaces {
            restoreWorkspaces()
        }
    }

    @discardableResult
    func addWorkspace(url: URL) -> Workspace {
        let standardized = url.standardizedFileURL
        if let existing = workspaces.first(where: { $0.rootURL.standardizedFileURL == standardized }
        ) {
            activeWorkspaceID = existing.id
            return existing
        }

        let workspace = makeWorkspace(rootURL: standardized, isActiveWorkspace: true)
        workspaces.append(workspace)
        activeWorkspaceID = workspace.id
        persistWorkspaces()
        return workspace
    }

    func removeWorkspace(id: UUID) {
        guard let index = workspaces.firstIndex(where: { $0.id == id }) else { return }
        workspaces.remove(at: index)
        if activeWorkspaceID == id {
            let nextIndex = min(index, workspaces.count - 1)
            activeWorkspaceID =
                workspaces.indices.contains(nextIndex) ? workspaces[nextIndex].id : nil
        }
        persistWorkspaces()
    }

    func selectWorkspace(offset: Int) {
        guard !workspaces.isEmpty,
            let currentID = activeWorkspaceID,
            let currentIndex = workspaces.firstIndex(where: { $0.id == currentID })
        else {
            activeWorkspaceID = workspaces.first?.id
            return
        }
        let nextIndex = (currentIndex + offset + workspaces.count) % workspaces.count
        activeWorkspaceID = workspaces[nextIndex].id
    }

    func selectWorkspace(at oneBasedIndex: Int) {
        let index = oneBasedIndex - 1
        guard workspaces.indices.contains(index) else { return }
        activeWorkspaceID = workspaces[index].id
    }

    func updateConfig(_ newConfig: ConchConfig) {
        var sanitized = newConfig
        sanitized.fontSize = ConchConfig.clampedFontSize(newConfig.fontSize)
        guard sanitized != config else { return }
        config = sanitized

        let url = configURL
        let previous = configSaveTask
        configSaveTask = Task.detached(priority: .utility) {
            await previous?.value
            try? sanitized.save(to: url)
        }
    }

    func toggleQuickSwitcher() {
        isQuickSwitcherOpen.toggle()
    }

    func requestBlockCopy(mode: BlockCopyMode = .output) {
        blockCopyRequest = BlockCopyRequest(id: UUID(), mode: mode)
    }

    @discardableResult
    func addTab(
        to workspace: Workspace,
        name: String? = nil,
        kind: TerminalTab.Kind = .shell,
        command: String? = nil
    ) -> TerminalTab {
        let tab = workspace.addTab(name: name, kind: kind, command: command)
        TerminalSurfaceBootstrapper.configureIfNeeded(
            tab: tab,
            workingDirectory: workspace.rootURL,
            config: config,
            isActive: workspace.id == activeWorkspace?.id
        )
        return tab
    }

    func newTabInActiveWorkspace() {
        guard let workspace = activeWorkspace else { return }
        addTab(to: workspace)
    }

    func closeActiveTab() {
        guard let workspace = activeWorkspace, let tabID = workspace.activeTab?.id else { return }
        workspace.closeTab(id: tabID)
    }

    func selectTabInActiveWorkspace(at oneBasedIndex: Int) {
        activeWorkspace?.selectTab(at: oneBasedIndex)
    }

    private func makeWorkspace(rootURL: URL, isActiveWorkspace: Bool) -> Workspace {
        let workspace: Workspace
        if let recipe = WorkspaceRecipe.load(forWorkspaceAt: rootURL) {
            workspace = Workspace(rootURL: rootURL, tabs: recipe.makeTabs())
        } else {
            workspace = Workspace(rootURL: rootURL)
        }
        let activeTabID = workspace.activeTab?.id
        for tab in workspace.tabs {
            TerminalSurfaceBootstrapper.configureIfNeeded(
                tab: tab,
                workingDirectory: workspace.rootURL,
                config: config,
                isActive: isActiveWorkspace && tab.id == activeTabID
            )
        }
        return workspace
    }

    private func restoreWorkspaces() {
        let paths = userDefaults.stringArray(forKey: Self.persistedPathsKey) ?? []
        let validURLs =
            paths
            .map { URL(fileURLWithPath: $0, isDirectory: true) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }

        if validURLs.isEmpty {
            let home = FileManager.default.homeDirectoryForCurrentUser
            let fallback = makeWorkspace(rootURL: home, isActiveWorkspace: true)
            workspaces = [fallback]
            activeWorkspaceID = fallback.id
        } else {
            workspaces = validURLs.enumerated().map { index, url in
                makeWorkspace(rootURL: url, isActiveWorkspace: index == 0)
            }
            activeWorkspaceID = workspaces.first?.id
        }
    }

    private func persistWorkspaces() {
        let paths = workspaces.map { $0.rootURL.path }
        userDefaults.set(paths, forKey: Self.persistedPathsKey)
    }
}
