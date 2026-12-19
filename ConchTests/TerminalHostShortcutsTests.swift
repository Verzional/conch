import AppKit
import Testing

@testable import Conch

struct TerminalHostShortcutsTests {
    private func isHost(
        _ chars: String, keyCode: UInt16 = 0, _ flags: NSEvent.ModifierFlags
    ) -> Bool {
        TerminalHostShortcuts.isHostShortcut(
            charactersIgnoringModifiers: chars, keyCode: keyCode, modifierFlags: flags)
    }

    @Test func commandChordsAreHostShortcuts() {
        for key in ["t", "w", "n", "k", "b", "o", "f", "g", "d", "[", "]", "/", "q", "h", "m", ","] {
            #expect(isHost(key, [.command]), "⌘\(key)")
        }
        for digit in 1...9 {
            #expect(isHost("\(digit)", [.command]), "⌘\(digit)")
        }
    }

    @Test func shortcutCardChordIsHostOwnedWhileHelpSearchRemainsSystemOwned() {
        #expect(isHost("/", [.command]))
        #expect(!isHost("/", [.command, .shift]))
        #expect(!isHost("?", [.command, .shift]))
        #expect(!isHost("/", []))
        #expect(!isHost("/", [.control]))
    }

    @Test func standardAppChordsNeverReachTerminal() {
        #expect(isHost("h", [.command, .option]))
        #expect(isHost("f", [.command, .control]))
        #expect(isHost("Q", [.command, .capsLock]))
        #expect(!isHost("q", [.control]))
        #expect(!isHost("h", [.option]))
    }

    @Test func diffDrawerBlockCopyAndSearchShortcutsIgnoreCase() {
        #expect(isHost("d", [.command, .shift]))
        #expect(isHost("D", [.command, .shift]))
        #expect(isHost("u", [.command, .shift]))
        #expect(isHost("U", [.command, .shift]))
        #expect(isHost("c", [.command, .shift]))
        #expect(isHost("C", [.command, .shift]))
        #expect(isHost("g", [.command, .shift]))
        #expect(isHost("G", [.command, .shift]))
        #expect(isHost("w", [.command, .shift]))
        #expect(isHost("W", [.command, .shift]))
        #expect(!isHost("e", [.command, .shift]))
        #expect(!isHost("E", [.command, .shift]))
    }

    @Test func commandShiftBracketTabShortcutsAreHostOwned() {
        #expect(isHost("[", [.command, .shift]))
        #expect(isHost("]", [.command, .shift]))
        #expect(isHost("{", keyCode: 33, [.command, .shift]))
        #expect(isHost("}", keyCode: 30, [.command, .shift]))
        #expect(isHost("", keyCode: 33, [.command, .shift]))
        #expect(isHost("", keyCode: 30, [.command, .shift]))
        #expect(isHost("{", keyCode: 33, [.command, .shift, .capsLock]))
        #expect(isHost("}", keyCode: 30, [.command, .shift, .capsLock]))
    }

    @Test func splitPaneShortcutsAreHostOwned() {
        #expect(isHost("d", [.command]))
        #expect(isHost("D", [.command, .shift]))
        #expect(isHost("[", [.command]))
        #expect(isHost("]", [.command]))
        for arrowKeyCode: UInt16 in [123, 124, 125, 126] {
            #expect(isHost("", keyCode: arrowKeyCode, [.command, .option]))
        }
    }

    @Test func searchShortcutsPreserveFullScreenAndPlainOrControlKeys() {
        #expect(isHost("f", [.command]))
        #expect(isHost("F", [.command, .capsLock]))
        #expect(isHost("g", [.command]))
        #expect(isHost("g", [.command, .shift]))
        #expect(isHost("f", [.command, .control]))

        #expect(!isHost("f", []))
        #expect(!isHost("g", []))
        #expect(!isHost("f", [.control]))
        #expect(!isHost("g", [.control]))
        #expect(!isHost("f", [.command, .shift]))
    }

    @Test func controlShiftWorkspaceAndTabChordsAreHostShortcuts() {
        for digit in 1...9 {
            #expect(isHost("\(digit)", [.control, .shift]), "⌃⇧\(digit)")
        }
        // Shift-translated digit symbols with ANSI digit key codes (e.g. ! with keyCode 18 for 1)
        let shiftedPairs: [(String, UInt16)] = [
            ("!", 18), ("@", 19), ("#", 20), ("$", 21), ("%", 23),
            ("^", 22), ("&", 26), ("*", 28), ("(", 25),
        ]
        for (symbol, code) in shiftedPairs {
            #expect(isHost(symbol, keyCode: code, [.control, .shift]), "⌃⇧\(symbol)")
        }
        // ⌃⇧W stays host-owned for Remove Workspace.
        #expect(isHost("w", [.control, .shift]))
        #expect(isHost("W", [.control, .shift]))
        // ⌃⇧↓ / ⌃⇧↑ stay host-owned for Workspaces; ⌃⇧← / ⌃⇧→ pass through to terminal.
        for arrowKeyCode: UInt16 in [125, 126] {
            #expect(isHost("", keyCode: arrowKeyCode, [.control, .shift]))
        }
        for arrowKeyCode: UInt16 in [123, 124] {
            #expect(!isHost("", keyCode: arrowKeyCode, [.control, .shift]))
        }
    }

    @Test func capsLockDoesNotBreakHostShortcuts() {
        #expect(isHost("t", [.command, .capsLock]))
        #expect(isHost("o", [.command, .capsLock]))
        #expect(isHost("D", [.command, .shift, .capsLock]))
        #expect(isHost("", keyCode: 126, [.control, .shift, .capsLock]))
        #expect(isHost("W", [.control, .shift, .capsLock]))
        #expect(isHost("U", [.command, .shift, .capsLock]))
    }

    @Test func terminalOwnedChordsAreNotHostShortcuts() {
        #expect(!isHost("c", [.command]))
        #expect(!isHost("v", [.command]))
        #expect(!isHost("+", [.command]))
        #expect(!isHost("-", [.command]))
        #expect(!isHost("0", [.command]))
        #expect(!isHost("c", [.control]))
        #expect(!isHost("d", [.control]))
        #expect(!isHost("r", [.control]))
        #expect(!isHost("w", [.control]))
        #expect(!isHost("d", [.command, .option]))
        #expect(!isHost("t", []))
        #expect(!isHost("", keyCode: 126, []))
        #expect(!isHost("", keyCode: 126, [.option]))
        #expect(!isHost("t", [.command, .option]))
        #expect(!isHost("1", [.command, .option]))
        #expect(!isHost("¡", keyCode: 18, [.command, .option]))
        #expect(!isHost("1", [.command, .shift]))
        #expect(!isHost("!", keyCode: 18, [.command, .shift]))
        #expect(!isHost("", keyCode: 123, [.command, .shift]))
        #expect(!isHost("", keyCode: 124, [.command, .shift]))
    }

    @Test func missingCharactersAreNotHostShortcuts() {
        #expect(
            !TerminalHostShortcuts.isHostShortcut(
                charactersIgnoringModifiers: nil, keyCode: 0, modifierFlags: [.command]))
    }
}
