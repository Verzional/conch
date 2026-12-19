import Foundation

/// Shells recognized by Conch for first-class prompt/OSC integration and history parsing.
nonisolated enum SupportedShell: String, Equatable, Hashable, Sendable {
    case zsh
    case bash
    case fish
    case unsupported

    var supportsIntegration: Bool {
        switch self {
        case .zsh, .bash, .fish:
            true
        case .unsupported:
            false
        }
    }
}
