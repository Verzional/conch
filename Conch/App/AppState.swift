import Foundation
import Observation

@Observable
@MainActor
final class AppState {
    private static let persistedPathsKey = "conch.workspacePaths"

    var workspaces: [Workspace] = []
    var activeWorkspaceID: UUID?
    var isSidebarVisible: Bool = true
    var isDiffDrawerOpen: Bool = false

    var activeWorkspace: Workspace? {
        workspaces.first { $0.id == activeWorkspaceID } ?? workspaces.first
    }

    init() {
        restoreWorkspaces()
    }

    @discardableResult
    func addWorkspace(url: URL) -> Workspace {
        let standardized = url.standardizedFileURL
        if let existing = workspaces.first(where: { $0.rootURL.standardizedFileURL == standardized }
        ) {
            activeWorkspaceID = existing.id
            return existing
        }

        let workspace = Workspace(rootURL: standardized)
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

    private func restoreWorkspaces() {
        let paths = UserDefaults.standard.stringArray(forKey: Self.persistedPathsKey) ?? []
        let validURLs =
            paths
            .map { URL(fileURLWithPath: $0, isDirectory: true) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }

        if validURLs.isEmpty {
            let home = FileManager.default.homeDirectoryForCurrentUser
            let fallback = Workspace(rootURL: home)
            workspaces = [fallback]
            activeWorkspaceID = fallback.id
        } else {
            workspaces = validURLs.map { Workspace(rootURL: $0) }
            activeWorkspaceID = workspaces.first?.id
        }
    }

    private func persistWorkspaces() {
        let paths = workspaces.map { $0.rootURL.path }
        UserDefaults.standard.set(paths, forKey: Self.persistedPathsKey)
    }
}
