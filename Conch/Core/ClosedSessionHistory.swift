import CoreGraphics
import Foundation

// MARK: - Closed Session Snapshots

/// Ephemeral snapshot of a closed split pane for `⌘⇧T` restoration without tearing down sibling PTYs.
nonisolated struct ClosedPaneSnapshot: Equatable, Sendable {
    let id: UUID
    let workspaceID: UUID
    let tabID: UUID
    let siblingPaneID: UUID
    let axis: SplitAxis
    let ratio: CGFloat
    let wasFirstChild: Bool
    let kind: TerminalTab.Kind
    let workingDirectory: URL?
    let initialCommand: String?
    var restoredScrollback: String?
    let commandHistory: [String]

    init(
        id: UUID = UUID(),
        workspaceID: UUID,
        tabID: UUID,
        siblingPaneID: UUID,
        axis: SplitAxis,
        ratio: CGFloat,
        wasFirstChild: Bool,
        kind: TerminalTab.Kind,
        workingDirectory: URL?,
        initialCommand: String?,
        restoredScrollback: String?,
        commandHistory: [String] = []
    ) {
        self.id = id
        self.workspaceID = workspaceID
        self.tabID = tabID
        self.siblingPaneID = siblingPaneID
        self.axis = axis
        self.ratio = ratio
        self.wasFirstChild = wasFirstChild
        self.kind = kind
        self.workingDirectory = workingDirectory
        self.initialCommand = initialCommand
        self.restoredScrollback = restoredScrollback
        self.commandHistory = commandHistory
    }
}

/// Ephemeral snapshot of a closed tab (including its split layout and per-pane CWDs) for `⌘⇧T` undo.
nonisolated struct ClosedTabSnapshot: Equatable, Sendable {
    let id: UUID
    let workspaceID: UUID
    let insertionIndex: Int
    let name: String
    let kind: TerminalTab.Kind
    let iconSymbol: String?
    let splitLayout: PersistedSplitNode
    let focusedPaneID: UUID?
    let paneWorkingDirectories: [UUID: URL]
    var paneScrollbacks: [UUID: String]
    let paneCommandHistories: [UUID: [String]]

    init(
        id: UUID = UUID(),
        workspaceID: UUID,
        insertionIndex: Int,
        name: String,
        kind: TerminalTab.Kind,
        iconSymbol: String?,
        splitLayout: PersistedSplitNode,
        focusedPaneID: UUID?,
        paneWorkingDirectories: [UUID: URL],
        paneScrollbacks: [UUID: String],
        paneCommandHistories: [UUID: [String]] = [:]
    ) {
        self.id = id
        self.workspaceID = workspaceID
        self.insertionIndex = insertionIndex
        self.name = name
        self.kind = kind
        self.iconSymbol = iconSymbol
        self.splitLayout = splitLayout
        self.focusedPaneID = focusedPaneID
        self.paneWorkingDirectories = paneWorkingDirectories
        self.paneScrollbacks = paneScrollbacks
        self.paneCommandHistories = paneCommandHistories
    }
}

nonisolated enum ClosedSessionEntry: Equatable, Sendable {
    case pane(ClosedPaneSnapshot)
    case tab(ClosedTabSnapshot)

    var entryID: UUID {
        switch self {
        case .pane(let snapshot): snapshot.id
        case .tab(let snapshot): snapshot.id
        }
    }

    var workspaceID: UUID {
        switch self {
        case .pane(let snapshot): snapshot.workspaceID
        case .tab(let snapshot): snapshot.workspaceID
        }
    }
}

// MARK: - Bounded Undo Stack

/// Bounded in-memory LIFO undo stack for closed tabs and split panes (per window, never persisted).
nonisolated struct ClosedSessionStack: Equatable, Sendable {
    static let defaultCapacity = 10

    let capacity: Int
    private var entries: [ClosedSessionEntry] = []

    init(capacity: Int = ClosedSessionStack.defaultCapacity) {
        self.capacity = max(1, capacity)
    }

    var isEmpty: Bool { entries.isEmpty }
    var count: Int { entries.count }

    mutating func push(_ entry: ClosedSessionEntry) {
        entries.append(entry)
        if entries.count > capacity {
            entries.removeFirst(entries.count - capacity)
        }
    }

    @discardableResult
    mutating func pop() -> ClosedSessionEntry? {
        entries.popLast()
    }

    /// Patches the scrollback of a still-queued closed pane entry by ID.
    @discardableResult
    mutating func updatePaneScrollback(_ scrollback: String?, forEntryID entryID: UUID) -> Bool {
        guard let index = entries.firstIndex(where: { $0.entryID == entryID }),
            case .pane(var snapshot) = entries[index]
        else {
            return false
        }
        snapshot.restoredScrollback = (scrollback?.isEmpty == false) ? scrollback : nil
        entries[index] = .pane(snapshot)
        return true
    }

    /// Patches the scrollback for one pane inside a still-queued closed tab entry by ID.
    @discardableResult
    mutating func updateTabPaneScrollback(
        _ scrollback: String?,
        paneID: UUID,
        forEntryID entryID: UUID
    ) -> Bool {
        guard let index = entries.firstIndex(where: { $0.entryID == entryID }),
            case .tab(var snapshot) = entries[index]
        else {
            return false
        }
        if let scrollback, !scrollback.isEmpty {
            snapshot.paneScrollbacks[paneID] = scrollback
        } else {
            snapshot.paneScrollbacks.removeValue(forKey: paneID)
        }
        entries[index] = .tab(snapshot)
        return true
    }

    mutating func removeAll(forWorkspaceID workspaceID: UUID) {
        entries.removeAll { $0.workspaceID == workspaceID }
    }
}
