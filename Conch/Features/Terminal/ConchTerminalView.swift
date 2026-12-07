import AppKit
import GhosttyTerminal

/// Pure classification of key chords that Conch's menu bar owns and the terminal must not swallow.
nonisolated enum TerminalHostShortcuts {
    private static let commandCharacters: Set<String> = [
        "t", "w", "k", "b", ",", "1", "2", "3", "4", "5", "6", "7", "8", "9",
    ]
    private static let digitCharacters: Set<String> = [
        "1", "2", "3", "4", "5", "6", "7", "8", "9",
    ]
    /// Hardware key codes for ANSI digits 1–9 (fallback when Option translates characters to ¡™£¢∞§¶•ª.)
    private static let digitKeyCodes: Set<UInt16> = [18, 19, 20, 21, 23, 22, 26, 28, 25]

    static func isHostShortcut(
        charactersIgnoringModifiers: String?,
        keyCode: UInt16,
        modifierFlags: NSEvent.ModifierFlags
    ) -> Bool {
        let relevant: NSEvent.ModifierFlags = [.command, .option, .shift, .control]
        let mods = modifierFlags.intersection(relevant)
        let chars = charactersIgnoringModifiers?.lowercased() ?? ""

        switch mods {
        case [.command]:
            return commandCharacters.contains(chars)
        case [.command, .option]:
            return digitCharacters.contains(chars) || digitKeyCodes.contains(keyCode)
        case [.command, .shift]:
            return chars == "d"
        default:
            return false
        }
    }
}

/// Terminal surface view that lets Conch's menu-bar shortcuts through before Ghostty's own bindings.
final class ConchTerminalView: TerminalView {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.type == .keyDown else { return super.performKeyEquivalent(with: event) }
        if TerminalHostShortcuts.isHostShortcut(
            charactersIgnoringModifiers: event.charactersIgnoringModifiers,
            keyCode: event.keyCode,
            modifierFlags: event.modifierFlags
        ) {
            return false
        }
        return super.performKeyEquivalent(with: event)
    }
}
