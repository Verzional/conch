import Foundation
import GhosttyTerminal
import Observation

/// Named terminal tab inside a workspace owning a binary split-pane tree and focused pane ID.
@Observable
@MainActor
final class TerminalTab: Identifiable {
    enum Kind: String, Codable, Sendable {
        case agent
        case server
        case shell

        nonisolated var symbolName: String {
            switch self {
            case .agent: "sparkles"
            case .server: "server.rack"
            case .shell: "terminal"
            }
        }
    }

    let id: UUID
    var name: String
    var kind: Kind
    var iconSymbol: String?
    var rootNode: TerminalSplitNode
    var focusedPaneID: UUID

    var resolvedSymbolName: String {
        iconSymbol ?? kind.symbolName
    }

    var allPanes: [TerminalPane] {
        rootNode.allPanes
    }

    var focusedPane: TerminalPane {
        rootNode.pane(id: focusedPaneID) ?? allPanes[0]
    }

    var isSplit: Bool {
        allPanes.count > 1
    }

    var hasError: Bool {
        allPanes.contains(where: \.hasError)
    }

    var hasActiveProcess: Bool {
        allPanes.contains(where: \.hasActiveProcess)
    }

    var activeProcessCount: Int {
        allPanes.filter(\.hasActiveProcess).count
    }

    // MARK: - Single-pane compatibility forwarders to `focusedPane`

    var initialCommand: String? {
        get { focusedPane.initialCommand }
        set { focusedPane.initialCommand = newValue }
    }

    var terminalState: TerminalViewState {
        focusedPane.terminalState
    }

    var hasConfiguredSurface: Bool {
        get { focusedPane.hasConfiguredSurface }
        set { focusedPane.hasConfiguredSurface = newValue }
    }

    var hasCompletedInitialBoot: Bool {
        get { focusedPane.hasCompletedInitialBoot }
        set { focusedPane.hasCompletedInitialBoot = newValue }
    }

    var lastWorkingDirectory: URL? {
        get { focusedPane.lastWorkingDirectory }
        set { focusedPane.lastWorkingDirectory = newValue }
    }

    var restoredScrollback: String? {
        get { focusedPane.restoredScrollback }
        set { focusedPane.restoredScrollback = newValue }
    }

    var hasUserCommandActivity: Bool {
        get { focusedPane.hasUserCommandActivity }
        set { focusedPane.hasUserCommandActivity = newValue }
    }

    var captureScrollbackForPersistence: (() -> ScrollbackCaptureResult)? {
        get { focusedPane.captureScrollbackForPersistence }
        set { focusedPane.captureScrollbackForPersistence = newValue }
    }

    var scrollbackGeneration: Int {
        focusedPane.scrollbackGeneration
    }

    var needsScrollbackPersistence: Bool {
        focusedPane.needsScrollbackPersistence
    }

    func markScrollbackDirty() {
        focusedPane.markScrollbackDirty()
    }

    func markScrollbackPersisted(generation: Int) {
        focusedPane.markScrollbackPersisted(generation: generation)
    }

    init(
        id: UUID = UUID(),
        name: String,
        kind: Kind = .shell,
        initialCommand: String? = nil,
        iconSymbol: String? = nil,
        lastWorkingDirectory: URL? = nil,
        restoredScrollback: String? = nil
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.iconSymbol = iconSymbol
        let rootPane = TerminalPane(
            id: id,
            kind: kind,
            initialCommand: initialCommand,
            lastWorkingDirectory: lastWorkingDirectory,
            restoredScrollback: restoredScrollback
        )
        self.rootNode = .leaf(rootPane)
        self.focusedPaneID = rootPane.id
    }

    init(
        id: UUID,
        name: String,
        kind: Kind,
        iconSymbol: String? = nil,
        rootNode: TerminalSplitNode,
        focusedPaneID: UUID? = nil
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.iconSymbol = iconSymbol
        self.rootNode = rootNode
        if let focusedPaneID, rootNode.pane(id: focusedPaneID) != nil {
            self.focusedPaneID = focusedPaneID
        } else {
            self.focusedPaneID = rootNode.allPanes[0].id
        }
    }
}
