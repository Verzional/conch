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

    /// Classifies a shell command or executable path (including whitespace-containing paths,
    /// login-shell `-zsh` names, trailing flags like `--noprofile`, and versioned Nix binaries
    /// like `zsh-5.9` or `bash-5.2`).
    static func classify(_ shellCommand: String) -> SupportedShell {
        let (executablePath, _) = splitExecutableAndArguments(shellCommand)
        var executableName = URL(fileURLWithPath: executablePath).lastPathComponent.lowercased()
        while executableName.hasPrefix("-") {
            executableName.removeFirst()
        }

        if matchesShellBinary(executableName, base: "zsh") {
            return .zsh
        }
        if matchesShellBinary(executableName, base: "bash") {
            return .bash
        }
        if matchesShellBinary(executableName, base: "fish") {
            return .fish
        }
        return .unsupported
    }

    /// Splits a raw shell command into its executable path and any trailing arguments while
    /// preserving spaces inside directory names (e.g. `/hm/dev/My Shells/zsh`).
    static func splitExecutableAndArguments(_ rawCommand: String) -> (
        executable: String,
        arguments: String?
    ) {
        let trimmed = rawCommand.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return ("", nil) }

        let searchStart =
            trimmed.lastIndex(of: "/").map { trimmed.index(after: $0) } ?? trimmed.startIndex
        if let spaceIndex = trimmed[searchStart...].firstIndex(where: \.isWhitespace) {
            let executable = String(trimmed[..<spaceIndex])
            let remainder = trimmed[spaceIndex...].trimmingCharacters(in: .whitespacesAndNewlines)
            return (executable, remainder.isEmpty ? nil : remainder)
        }
        return (trimmed, nil)
    }

    private static func matchesShellBinary(_ executableName: String, base: String) -> Bool {
        if executableName == base {
            return true
        }
        let versionPrefix = "\(base)-"
        guard executableName.hasPrefix(versionPrefix) else { return false }
        let suffix = executableName.dropFirst(versionPrefix.count)
        guard let firstChar = suffix.first else { return false }
        return firstChar.isASCII && firstChar.isNumber
    }
}
