import Foundation
import GhosttyTerminal
import Observation

nonisolated enum ScrollbackCaptureResult: Equatable, Sendable {
    case captured(String?)
    case skipped
}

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
    var initialCommand: String?
    var iconSymbol: String?
    var hasError: Bool = false

    var resolvedSymbolName: String {
        iconSymbol ?? kind.symbolName
    }

    @ObservationIgnored
    let terminalState = TerminalViewState()

    @ObservationIgnored
    var hasConfiguredSurface = false

    @ObservationIgnored
    var hasCompletedInitialBoot = false

    @ObservationIgnored
    var lastWorkingDirectory: URL?

    @ObservationIgnored
    var restoredScrollback: String?

    @ObservationIgnored
    var hasUserCommandActivity = false

    @ObservationIgnored
    var captureScrollbackForPersistence: (() -> ScrollbackCaptureResult)?

    /// Bumped whenever the tab's visible output may have changed; compared against
    /// `persistedScrollbackGeneration` so clean tabs are never re-captured at quit time.
    @ObservationIgnored
    private(set) var scrollbackGeneration: Int

    @ObservationIgnored
    private(set) var persistedScrollbackGeneration: Int = 0

    var needsScrollbackPersistence: Bool {
        scrollbackGeneration != persistedScrollbackGeneration
    }

    func markScrollbackDirty() {
        scrollbackGeneration &+= 1
    }

    func markScrollbackPersisted(generation: Int) {
        if scrollbackGeneration == generation {
            persistedScrollbackGeneration = generation
        }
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
        self.initialCommand = initialCommand
        self.iconSymbol = iconSymbol
        self.lastWorkingDirectory = lastWorkingDirectory
        self.restoredScrollback = restoredScrollback
        let hasInitialCommand =
            TerminalInputBarPolicy.sanitizedSubmission(initialCommand ?? "") != nil
        self.scrollbackGeneration = hasInitialCommand ? 1 : 0
    }
}
