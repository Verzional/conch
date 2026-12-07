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
        for key in ["t", "w", "k", "b", ","] {
            #expect(isHost(key, [.command]), "⌘\(key)")
        }
        for digit in 1...9 {
            #expect(isHost("\(digit)", [.command]), "⌘\(digit)")
        }
    }

    @Test func diffDrawerAndBlockCopyShortcutsIgnoreCase() {
        #expect(isHost("d", [.command, .shift]))
        #expect(isHost("D", [.command, .shift]))
        #expect(isHost("c", [.command, .shift]))
        #expect(isHost("C", [.command, .shift]))
    }

    @Test func workspaceNumberChordsAreHostShortcuts() {
        for digit in 1...9 {
            #expect(isHost("\(digit)", [.command, .option]), "⌘⌥\(digit)")
        }
        // Option-translated symbols with ANSI digit key codes (e.g. ¡ with keyCode 18 for 1)
        #expect(isHost("¡", keyCode: 18, [.command, .option]))
        #expect(isHost("™", keyCode: 19, [.command, .option]))
    }

    @Test func capsLockDoesNotBreakHostShortcuts() {
        #expect(isHost("t", [.command, .capsLock]))
        #expect(isHost("D", [.command, .shift, .capsLock]))
    }

    @Test func terminalOwnedChordsAreNotHostShortcuts() {
        #expect(!isHost("c", [.command]))
        #expect(!isHost("v", [.command]))
        #expect(!isHost("+", [.command]))
        #expect(!isHost("-", [.command]))
        #expect(!isHost("0", [.command]))
        #expect(!isHost("c", [.control]))
        #expect(!isHost("d", [.control]))
        #expect(!isHost("t", []))
        #expect(!isHost("", keyCode: 126, []))
        #expect(!isHost("", keyCode: 126, [.option]))
        #expect(!isHost("t", [.command, .option]))
        #expect(!isHost("1", [.command, .shift]))
        #expect(!isHost("!", keyCode: 18, [.command, .shift]))
    }

    @Test func missingCharactersAreNotHostShortcuts() {
        #expect(
            !TerminalHostShortcuts.isHostShortcut(
                charactersIgnoringModifiers: nil, keyCode: 0, modifierFlags: [.command]))
    }
}
