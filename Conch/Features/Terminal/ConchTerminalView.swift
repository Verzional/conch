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

/// Terminal surface view that paints the active theme background before Metal's first frame
/// and lets Conch's menu-bar shortcuts through before Ghostty's own bindings.
@MainActor
final class ConchTerminalView: TerminalView {
    private var themeBackgroundColor: CGColor

    init(frame: NSRect, backgroundColor: CGColor) {
        self.themeBackgroundColor = backgroundColor
        super.init(frame: frame)
        wantsLayer = true
        applyLayerBackgroundColor()
    }

    override init(frame: NSRect) {
        self.themeBackgroundColor = TerminalConfigAdapter.backgroundCGColor(for: .default)
        super.init(frame: frame)
        wantsLayer = true
        applyLayerBackgroundColor()
    }

    func setThemeBackgroundColor(_ color: CGColor) {
        themeBackgroundColor = color
        applyLayerBackgroundColor()
    }

    override func viewDidMoveToWindow() {
        applyLayerBackgroundColor()
        super.viewDidMoveToWindow()
        applyLayerBackgroundColor()
    }

    override func updateLayer() {
        super.updateLayer()
        applyLayerBackgroundColor()
    }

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

    private func applyLayerBackgroundColor() {
        layer?.backgroundColor = themeBackgroundColor
    }
}
