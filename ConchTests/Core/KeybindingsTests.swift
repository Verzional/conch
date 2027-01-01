import Foundation
import Testing

@testable import Conch

struct KeybindingsTests {
    @Test func parsesModifierAliasesSpecialKeysAndRejectsBareKeys() {
        #expect(
            KeyCombo.parse("cmd+shift+t")
                == KeyCombo(modifiers: [.command, .shift], key: .letter("t"))
        )
        #expect(
            KeyCombo.parse("SUPER + SHIFT + T")
                == KeyCombo(modifiers: [.command, .shift], key: .letter("t"))
        )
        #expect(
            KeyCombo.parse("command+option+left")
                == KeyCombo(modifiers: [.command, .option], key: .left)
        )
        #expect(
            KeyCombo.parse("alt+ctrl+enter")
                == KeyCombo(modifiers: [.control, .option], key: .return)
        )
        #expect(
            KeyCombo.parse("control+shift+up")
                == KeyCombo(modifiers: [.control, .shift], key: .up)
        )
        #expect(
            KeyCombo.parse("cmd+opt+right")
                == KeyCombo(modifiers: [.command, .option], key: .right)
        )
        #expect(
            KeyCombo.parse("cmd+opt+down")
                == KeyCombo(modifiers: [.command, .option], key: .down)
        )
        #expect(
            KeyCombo.parse("cmd+shift+[")
                == KeyCombo(modifiers: [.command, .shift], key: .leftBracket)
        )
        #expect(
            KeyCombo.parse("cmd+shift+]")
                == KeyCombo(modifiers: [.command, .shift], key: .rightBracket)
        )
        #expect(
            KeyCombo.parse("cmd+/") == KeyCombo(modifiers: .command, key: .slash)
        )
        #expect(
            KeyCombo.parse("cmd+shift+,") == KeyCombo(modifiers: [.command, .shift], key: .comma)
        )
        #expect(
            KeyCombo.parse("cmd+ctrl+=") == KeyCombo(modifiers: [.command, .control], key: .equals)
        )
        #expect(
            KeyCombo.parse("cmd++") == KeyCombo(modifiers: .command, key: .plus)
        )
        #expect(
            KeyCombo.parse("cmd+plus") == KeyCombo(modifiers: .command, key: .plus)
        )
        #expect(
            KeyCombo.parse("cmd+-") == KeyCombo(modifiers: .command, key: .minus)
        )
        #expect(
            KeyCombo.parse("cmd+0") == KeyCombo(modifiers: .command, key: .digit("0"))
        )
        #expect(
            KeyCombo.parse("ctrl+tab") == KeyCombo(modifiers: .control, key: .tab)
        )
        #expect(
            KeyCombo.parse("cmd+space") == KeyCombo(modifiers: .command, key: .space)
        )

        // Bare keys and malformed strings must be rejected.
        #expect(KeyCombo.parse("") == nil)
        #expect(KeyCombo.parse("t") == nil)
        #expect(KeyCombo.parse("return") == nil)
        #expect(KeyCombo.parse("left") == nil)
        #expect(KeyCombo.parse("5") == nil)
        #expect(KeyCombo.parse("cmd+") == nil)
        #expect(KeyCombo.parse("cmd+unknown_key") == nil)
        #expect(KeyCombo.parse("hyper+t") == nil)
        #expect(KeyCombo.parse("cmd+++t") == nil)
    }

    @Test func configStringAndKeycapTokensRoundTripCleanly() throws {
        let reopen = try #require(KeyCombo.parse("shift+command+T"))
        #expect(reopen.configString == "cmd+shift+t")
        #expect(reopen.keycapTokens == ["⌘", "⇧", "T"])
        #expect(KeyCombo.parse(reopen.configString) == reopen)

        let focusLeft = try #require(KeyCombo.parse("alt+super+left"))
        #expect(focusLeft.configString == "cmd+opt+left")
        #expect(focusLeft.keycapTokens == ["⌘", "⌥", "←"])
        #expect(KeyCombo.parse(focusLeft.configString) == focusLeft)

        let zoom = try #require(KeyCombo.parse("cmd+shift+enter"))
        #expect(zoom.configString == "cmd+shift+return")
        #expect(zoom.keycapTokens == ["⌘", "⇧", "↩"])
        #expect(KeyCombo.parse(zoom.configString) == zoom)

        let prevWorkspace = try #require(KeyCombo.parse("shift+control+up"))
        #expect(prevWorkspace.configString == "ctrl+shift+up")
        #expect(prevWorkspace.keycapTokens == ["⌃", "⇧", "↑"])
        #expect(KeyCombo.parse(prevWorkspace.configString) == prevWorkspace)

        // Every default action combo round-trips through `configString`.
        for action in KeybindingAction.allCases {
            let combo = action.defaultCombo
            #expect(KeyCombo.parse(combo.configString) == combo)
        }

        // All default combos are unique across all actions.
        let defaultCombos = KeybindingAction.allCases.map(\.defaultCombo)
        #expect(Set(defaultCombos).count == defaultCombos.count)
    }

    @Test func keybindingMapOverridesUnbindingLookupAndReset() throws {
        var map = KeybindingMap.default
        #expect(map.isDefault)
        #expect(!map.isCustomized(.newTab))
        #expect(map.combo(for: .reopenClosed) == KeyCombo(modifiers: [.command, .shift], key: .letter("t")))
        #expect(
            map.combo(for: .toggleWorktrees)
                == KeyCombo(modifiers: [.command, .shift], key: .letter("b"))
        )
        #expect(
            map.action(matching: KeyCombo(modifiers: [.command, .shift], key: .letter("b"))) == .toggleWorktrees)
        #expect(map.action(matching: KeyCombo(modifiers: .command, key: .letter("t"))) == .newTab)

        let customCombo = try #require(KeyCombo.parse("cmd+j"))
        map.set(customCombo, for: .newTab)
        #expect(!map.isDefault)
        #expect(map.isCustomized(.newTab))
        #expect(map.combo(for: .newTab) == customCombo)
        #expect(map.action(matching: customCombo) == .newTab)
        #expect(map.action(matching: KeyCombo(modifiers: .command, key: .letter("t"))) == nil)

        // Explicit `"none"` unbinding stores `nil` in overrides.
        map.set(nil, for: .clearScrollback)
        #expect(map.isCustomized(.clearScrollback))
        #expect(map.combo(for: .clearScrollback) == nil)
        #expect(map.action(matching: KeyCombo(modifiers: .command, key: .letter("k"))) == nil)

        // Setting back to default removes the override entry.
        map.set(KeybindingAction.newTab.defaultCombo, for: .newTab)
        #expect(!map.isCustomized(.newTab))
        #expect(map.overrides.count == 1)

        map.reset(.clearScrollback)
        #expect(map.isDefault)
        #expect(map.combo(for: .clearScrollback) == KeybindingAction.clearScrollback.defaultCombo)
    }

    @Test func reservedSystemAndTerminalChordsAreRejected() throws {
        let reservedStrings = [
            "cmd+q", "cmd+h", "cmd+m", "cmd+opt+h", "cmd+ctrl+f",
            "cmd+c", "cmd+v", "cmd+a", "cmd+,",
            "ctrl+r",
            "cmd+1", "cmd+5", "cmd+9",
            "ctrl+shift+1", "ctrl+shift+9",
        ]
        for raw in reservedStrings {
            let combo = try #require(KeyCombo.parse(raw))
            #expect(
                KeybindingMap.isReservedSystemOrTerminalCombo(combo),
                "Expected '\(raw)' to be reserved"
            )
        }

        let allowedStrings = [
            "cmd+shift+t", "cmd+j", "cmd+0", "ctrl+opt+k", "cmd+shift+,", "cmd+/",
        ]
        for raw in allowedStrings {
            let combo = try #require(KeyCombo.parse(raw))
            #expect(
                !KeybindingMap.isReservedSystemOrTerminalCombo(combo),
                "Expected '\(raw)' to be allowed"
            )
        }
    }

    @Test func recordedEventNormalizesShiftedSymbolsAndRejectsUnmodifiedKeys() {
        #expect(
            KeyCombo.fromRecordedEvent(
                charactersIgnoringModifiers: "t", keyCode: 17, modifiers: []
            ) == nil
        )
        #expect(
            KeyCombo.fromRecordedEvent(
                charactersIgnoringModifiers: "+", keyCode: 24, modifiers: [.command, .shift]
            ) == KeyCombo(modifiers: .command, key: .plus)
        )
        #expect(
            KeyCombo.fromRecordedEvent(
                charactersIgnoringModifiers: "=", keyCode: 24, modifiers: .command
            ) == KeyCombo(modifiers: .command, key: .equals)
        )
        #expect(
            KeyCombo.fromRecordedEvent(
                charactersIgnoringModifiers: "{", keyCode: 33, modifiers: [.command, .shift]
            ) == KeyCombo(modifiers: [.command, .shift], key: .leftBracket)
        )
        #expect(
            KeyCombo.fromRecordedEvent(
                charactersIgnoringModifiers: "\r", keyCode: 76, modifiers: [.command, .shift]
            ) == KeyCombo(modifiers: [.command, .shift], key: .return)
        )
        #expect(
            KeyCombo.fromRecordedEvent(
                charactersIgnoringModifiers: "`", keyCode: 50, modifiers: .control
            ) == KeyCombo(modifiers: .control, key: .grave)
        )
    }

    @Test func graveKeySupportsAliasesCarbonMappingAndEventMatching() throws {
        let backtick = try #require(KeyCombo.parse("ctrl+`"))
        let grave = try #require(KeyCombo.parse("ctrl+grave"))
        let word = try #require(KeyCombo.parse("ctrl+backtick"))
        #expect(backtick == grave)
        #expect(grave == word)
        #expect(grave.configString == "ctrl+grave")
        #expect(grave.keycapTokens == ["⌃", "`"])
        #expect(KeyIdentifier.grave.ansiHardwareKeyCodes == [50])
        #expect(KeyIdentifier.grave.carbonVirtualKeyCode == 50)
        #expect(KeyModifierFlags.control.carbonModifierFlags == (1 << 12))
        #expect(
            grave.matchesEvent(
                charactersIgnoringModifiers: "`", keyCode: 50, modifiers: .control
            )
        )
        let shifted = KeyCombo(modifiers: [.control, .shift], key: .grave)
        #expect(
            shifted.matchesEvent(
                charactersIgnoringModifiers: "~", keyCode: 50, modifiers: [.control, .shift]
            )
        )
    }
}
