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
        for key in [
            "t", "w", "n", "k", "p", "b", "o", "f", "g", "d", "[", "]", "/", "q", "h", "m", ",",
            "=", "+", "-", "0",
        ] {
            #expect(isHost(key, [.command]), "⌘\(key)")
        }
        for digit in 1...9 {
            #expect(isHost("\(digit)", [.command]), "⌘\(digit)")
        }
    }

    @Test func sprintAShortcutsAreHostOwned() {
        // Quick Switcher (⌘P) & Clear Screen & Scrollback (⌘K)
        #expect(isHost("p", [.command]))
        #expect(isHost("P", [.command, .capsLock]))
        #expect(isHost("k", [.command]))

        // Live Font Size Zoom (⌘=, ⌘+, ⌘-, ⌘0 — characters and ANSI hardware key codes)
        #expect(isHost("=", [.command]))
        #expect(isHost("+", [.command]))
        #expect(isHost("=", keyCode: 24, [.command]))
        #expect(isHost("", keyCode: 24, [.command]))
        #expect(isHost("+", keyCode: 24, [.command, .shift]))
        #expect(isHost("=", keyCode: 24, [.command, .shift]))
        #expect(isHost("", keyCode: 24, [.command, .shift]))
        #expect(isHost("-", [.command]))
        #expect(isHost("", keyCode: 27, [.command]))
        #expect(isHost("0", [.command]))
        #expect(isHost("", keyCode: 29, [.command]))

        // Split-Pane Zoom (⌘⇧↩ — ANSI Return 36 & Numpad Enter 76) & Equalize Splits (⌘⌃=)
        #expect(isHost("\r", keyCode: 36, [.command, .shift]))
        #expect(isHost("", keyCode: 36, [.command, .shift]))
        #expect(isHost("\r", keyCode: 76, [.command, .shift]))
        #expect(isHost("", keyCode: 76, [.command, .shift]))
        #expect(!isHost("", keyCode: 36, [.command]))
        #expect(!isHost("", keyCode: 76, [.command]))
        #expect(!isHost("", keyCode: 36, [.command, .shift, .option]))
        #expect(!isHost("", keyCode: 36, [.command, .shift, .control]))

        #expect(isHost("=", keyCode: 24, [.command, .control]))
        #expect(isHost("", keyCode: 24, [.command, .control]))
        #expect(!isHost("=", keyCode: 24, [.command, .control, .shift]))
        #expect(!isHost("=", keyCode: 24, [.command, .control, .option]))

        // Reload Configuration (⌘⇧, — raw comma, shifted `<`, and ANSI keyCode 43)
        #expect(isHost(",", [.command, .shift]))
        #expect(isHost("<", [.command, .shift]))
        #expect(isHost("<", keyCode: 43, [.command, .shift]))
        #expect(isHost("", keyCode: 43, [.command, .shift]))
        #expect(!isHost(",", [.command, .option]))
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
        #expect(isHost("b", [.command, .shift]))
        #expect(isHost("B", [.command, .shift]))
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
        #expect(!isHost("c", [.control]))
        #expect(!isHost("d", [.control]))
        #expect(!isHost("r", [.control]))
        #expect(!isHost("w", [.control]))
        #expect(!isHost("d", [.command, .option]))
        #expect(!isHost("t", []))
        #expect(!isHost("", keyCode: 126, []))
        #expect(!isHost("", keyCode: 126, [.option]))
        #expect(!isHost("", keyCode: 126, [.command]))
        #expect(!isHost("", keyCode: 125, [.command]))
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

    @Test func unshiftedFontZoomMatcherMatchesCmdEqualsOnly() throws {
        let cmdEquals = try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [.command],
                timestamp: 0, windowNumber: 0, context: nil,
                characters: "=", charactersIgnoringModifiers: "=", isARepeat: false, keyCode: 24
            )
        )
        let cmdShiftEquals = try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [.command, .shift],
                timestamp: 0, windowNumber: 0, context: nil,
                characters: "+", charactersIgnoringModifiers: "+", isARepeat: false, keyCode: 24
            )
        )
        let cmdCtrlEquals = try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [.command, .control],
                timestamp: 0, windowNumber: 0, context: nil,
                characters: "=", charactersIgnoringModifiers: "=", isARepeat: false, keyCode: 24
            )
        )
        let cmdNumpadPlus = try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [.command],
                timestamp: 0, windowNumber: 0, context: nil,
                characters: "+", charactersIgnoringModifiers: "+", isARepeat: false, keyCode: 69
            )
        )

        #expect(ConchAppDelegate.isUnshiftedIncreaseFontSizeEvent(cmdEquals))
        #expect(!ConchAppDelegate.isUnshiftedIncreaseFontSizeEvent(cmdShiftEquals))
        #expect(!ConchAppDelegate.isUnshiftedIncreaseFontSizeEvent(cmdCtrlEquals))
        #expect(!ConchAppDelegate.isUnshiftedIncreaseFontSizeEvent(cmdNumpadPlus))

        // Rebinding `font_size_increase` releases unshifted `⌘=`.
        var rebound = KeybindingMap.default
        rebound.set(KeyCombo(modifiers: [.command, .option], key: .equals), for: .fontSizeIncrease)
        #expect(!ConchAppDelegate.isUnshiftedIncreaseFontSizeEvent(cmdEquals, keybindings: rebound))
    }

    @Test func dynamicKeybindingsRebindUnbindAndProtectCtrlR() throws {
        // Default `⌘⇧T` (`reopen_closed`) is host-owned.
        #expect(isHost("t", [.command, .shift]))
        #expect(isHost("T", [.command, .shift]))

        // Rebinding `new_tab` from `⌘T` to `⌘J` intercepts `⌘J` and releases `⌘T` to the terminal.
        var custom = KeybindingMap.default
        let cmdJ = try #require(KeyCombo.parse("cmd+j"))
        custom.set(cmdJ, for: .newTab)
        #expect(
            TerminalHostShortcuts.isHostShortcut(
                charactersIgnoringModifiers: "j",
                keyCode: 38,
                modifierFlags: [.command],
                keybindings: custom
            )
        )
        #expect(
            !TerminalHostShortcuts.isHostShortcut(
                charactersIgnoringModifiers: "t",
                keyCode: 17,
                modifierFlags: [.command],
                keybindings: custom
            )
        )

        // Unbinding `clear_scrollback` (`"none"`) releases `⌘K` back to the terminal.
        custom.set(nil, for: .clearScrollback)
        #expect(
            !TerminalHostShortcuts.isHostShortcut(
                charactersIgnoringModifiers: "k",
                keyCode: 40,
                modifierFlags: [.command],
                keybindings: custom
            )
        )

        // Rebinding and unbinding `toggle_worktrees` (`⌘⇧B`) routes dynamically.
        let cmdShiftY = try #require(KeyCombo.parse("cmd+shift+y"))
        custom.set(cmdShiftY, for: .toggleWorktrees)
        #expect(
            TerminalHostShortcuts.isHostShortcut(
                charactersIgnoringModifiers: "y",
                keyCode: 16,
                modifierFlags: [.command, .shift],
                keybindings: custom
            )
        )
        #expect(
            !TerminalHostShortcuts.isHostShortcut(
                charactersIgnoringModifiers: "b",
                keyCode: 11,
                modifierFlags: [.command, .shift],
                keybindings: custom
            )
        )
        custom.set(nil, for: .toggleWorktrees)
        #expect(
            !TerminalHostShortcuts.isHostShortcut(
                charactersIgnoringModifiers: "y",
                keyCode: 16,
                modifierFlags: [.command, .shift],
                keybindings: custom
            )
        )

        // `⌃R` remains unconditionally terminal-owned even if forced into a custom map (LP-001).
        custom.set(KeyCombo(modifiers: .control, key: .letter("r")), for: .find)
        #expect(
            !TerminalHostShortcuts.isHostShortcut(
                charactersIgnoringModifiers: "r",
                keyCode: 15,
                modifierFlags: [.control],
                keybindings: custom
            )
        )
    }
}
