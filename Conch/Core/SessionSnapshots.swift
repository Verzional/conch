import Foundation

// MARK: - Session Persistence Snapshots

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

// MARK: - Command History Aggregates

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
