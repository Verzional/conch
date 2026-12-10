import Foundation
import GhosttyTerminal
import Observation

@Observable
@MainActor
final class TerminalTab: Identifiable {
    enum Kind: String, Codable, Sendable {
        case agent
        case server
        case shell

        var symbolName: String {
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
    var hasError: Bool = false

    @ObservationIgnored
    let terminalState = TerminalViewState()

    @ObservationIgnored
    var hasConfiguredSurface = false

    @ObservationIgnored
    var hasCompletedInitialBoot = false

    @ObservationIgnored
    var lastWorkingDirectory: URL?

    init(
        id: UUID = UUID(),
        name: String,
        kind: Kind = .shell,
        initialCommand: String? = nil,
        lastWorkingDirectory: URL? = nil
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.initialCommand = initialCommand
        self.lastWorkingDirectory = lastWorkingDirectory
    }
}
