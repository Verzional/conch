import Foundation

// MARK: - Key Modifiers

/// Portable modifier bitmask for Conch keybindings (Foundation-only, zero AppKit/SwiftUI deps).
nonisolated struct KeyModifierFlags: OptionSet, Hashable, Sendable {
    let rawValue: UInt8

    static let control = KeyModifierFlags(rawValue: 1 << 0)
    static let option = KeyModifierFlags(rawValue: 1 << 1)
    static let shift = KeyModifierFlags(rawValue: 1 << 2)
    static let command = KeyModifierFlags(rawValue: 1 << 3)

    /// Canonical display glyph tokens matching Conch's shortcut card and Settings pills.
    var displayTokens: [String] {
        var tokens: [String] = []
        if contains(.command) { tokens.append("⌘") }
        if contains(.control) { tokens.append("⌃") }
        if contains(.option) { tokens.append("⌥") }
        if contains(.shift) { tokens.append("⇧") }
        return tokens
    }

    /// Canonical TOML modifier token sequence (`cmd`, `ctrl`, `opt`, `shift`).
    var configTokens: [String] {
        var tokens: [String] = []
        if contains(.command) { tokens.append("cmd") }
        if contains(.control) { tokens.append("ctrl") }
        if contains(.option) { tokens.append("opt") }
        if contains(.shift) { tokens.append("shift") }
        return tokens
    }

    /// Carbon `RegisterEventHotKey` modifier bitmask (`cmdKey`, `shiftKey`, `optionKey`,
    /// `controlKey`) expressed as pure `UInt32` constants so `Core/` stays Foundation-only.
    var carbonModifierFlags: UInt32 {
        var mask: UInt32 = 0
        if contains(.command) { mask |= 1 << 8 }  // cmdKey (0x0100)
        if contains(.shift) { mask |= 1 << 9 }  // shiftKey (0x0200)
        if contains(.option) { mask |= 1 << 11 }  // optionKey (0x0800)
        if contains(.control) { mask |= 1 << 12 }  // controlKey (0x1000)
        return mask
    }

    static func parseToken(_ raw: String) -> KeyModifierFlags? {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "cmd", "command", "super":
            return .command
        case "shift":
            return .shift
        case "opt", "option", "alt":
            return .option
        case "ctrl", "control":
            return .control
        default:
            return nil
        }
    }
}

// MARK: - Key Identifier

/// Normalized non-modifier key identifier supported in `[keybindings]`.
nonisolated enum KeyIdentifier: Equatable, Hashable, Sendable {
    case letter(String)
    case digit(String)
    case leftBracket
    case rightBracket
    case slash
    case comma
    case equals
    case plus
    case minus
    case grave
    case `return`
    case left
    case right
    case up
    case down
    case tab
    case space

    static func parse(_ raw: String) -> KeyIdentifier? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return nil }

        switch trimmed {
        case "[", "leftbracket", "left_bracket":
            return .leftBracket
        case "]", "rightbracket", "right_bracket":
            return .rightBracket
        case "/", "slash":
            return .slash
        case ",", "comma":
            return .comma
        case "=", "equal", "equals":
            return .equals
        case "+", "plus":
            return .plus
        case "-":
            return .minus
        case "minus":
            return .minus
        case "`", "grave", "backtick":
            return .grave
        case "return", "enter":
            return .return
        case "left", "leftarrow", "left_arrow":
            return .left
        case "right", "rightarrow", "right_arrow":
            return .right
        case "up", "uparrow", "up_arrow":
            return .up
        case "down", "downarrow", "down_arrow":
            return .down
        case "tab":
            return .tab
        case "space":
            return .space
        default:
            guard trimmed.count == 1, let scalar = trimmed.unicodeScalars.first else {
                return nil
            }
            if scalar >= "a" && scalar <= "z" {
                return .letter(trimmed)
            }
            if scalar >= "0" && scalar <= "9" {
                return .digit(trimmed)
            }
            return nil
        }
    }

    var configToken: String {
        switch self {
        case .letter(let value): value
        case .digit(let value): value
        case .leftBracket: "["
        case .rightBracket: "]"
        case .slash: "/"
        case .comma: ","
        case .equals: "="
        case .plus: "plus"
        case .minus: "-"
        case .grave: "grave"
        case .return: "return"
        case .left: "left"
        case .right: "right"
        case .up: "up"
        case .down: "down"
        case .tab: "tab"
        case .space: "space"
        }
    }

    var displayToken: String {
        switch self {
        case .letter(let value): value.uppercased()
        case .digit(let value): value
        case .leftBracket: "["
        case .rightBracket: "]"
        case .slash: "/"
        case .comma: ","
        case .equals: "="
        case .plus: "+"
        case .minus: "-"
        case .grave: "`"
        case .return: "↩"
        case .left: "←"
        case .right: "→"
        case .up: "↑"
        case .down: "↓"
        case .tab: "⇥"
        case .space: "Space"
        }
    }

    /// ANSI hardware key codes associated with non-letter keys (used to match Shift-translated
    /// macOS events and record shortcuts cleanly without layout ambiguity).
    var ansiHardwareKeyCodes: Set<UInt16> {
        switch self {
        case .letter: []
        case .digit("0"): [29]
        case .digit("1"): [18]
        case .digit("2"): [19]
        case .digit("3"): [20]
        case .digit("4"): [21]
        case .digit("5"): [23]
        case .digit("6"): [22]
        case .digit("7"): [26]
        case .digit("8"): [28]
        case .digit("9"): [25]
        case .digit: []
        case .leftBracket: [33]
        case .rightBracket: [30]
        case .slash: [44]
        case .comma: [43]
        case .equals: [24]
        case .plus: [24, 69]
        case .minus: [27, 78]
        case .grave: [50]
        case .return: [36, 76]
        case .left: [123]
        case .right: [124]
        case .down: [125]
        case .up: [126]
        case .tab: [48]
        case .space: [49]
        }
    }

    /// Shifted US-ANSI glyph for punctuation/digit keys when `charactersIgnoringModifiers`
    /// already applied Shift.
    var shiftedCharacterAlias: String? {
        switch self {
        case .digit("1"): "!"
        case .digit("2"): "@"
        case .digit("3"): "#"
        case .digit("4"): "$"
        case .digit("5"): "%"
        case .digit("6"): "^"
        case .digit("7"): "&"
        case .digit("8"): "*"
        case .digit("9"): "("
        case .digit("0"): ")"
        case .leftBracket: "{"
        case .rightBracket: "}"
        case .slash: "?"
        case .comma: "<"
        case .equals: "+"
        case .plus: "="
        case .minus: "_"
        case .grave: "~"
        default: nil
        }
    }

    /// Standard US-ANSI virtual key code for Carbon `RegisterEventHotKey` expressed as pure
    /// `UInt32` constants so `Core/` stays Foundation-only with zero `Carbon` import.
    var carbonVirtualKeyCode: UInt32? {
        switch self {
        case .letter("a"): 0
        case .letter("s"): 1
        case .letter("d"): 2
        case .letter("f"): 3
        case .letter("h"): 4
        case .letter("g"): 5
        case .letter("z"): 6
        case .letter("x"): 7
        case .letter("c"): 8
        case .letter("v"): 9
        case .letter("b"): 11
        case .letter("q"): 12
        case .letter("w"): 13
        case .letter("e"): 14
        case .letter("r"): 15
        case .letter("y"): 16
        case .letter("t"): 17
        case .digit("1"): 18
        case .digit("2"): 19
        case .digit("3"): 20
        case .digit("4"): 21
        case .digit("6"): 22
        case .digit("5"): 23
        case .equals, .plus: 24
        case .digit("9"): 25
        case .digit("7"): 26
        case .minus: 27
        case .digit("8"): 28
        case .digit("0"): 29
        case .rightBracket: 30
        case .letter("o"): 31
        case .letter("u"): 32
        case .leftBracket: 33
        case .letter("i"): 34
        case .letter("p"): 35
        case .return: 36
        case .letter("l"): 37
        case .letter("j"): 38
        case .letter("k"): 40
        case .comma: 43
        case .slash: 44
        case .letter("n"): 45
        case .letter("m"): 46
        case .tab: 48
        case .space: 49
        case .grave: 50
        case .left: 123
        case .right: 124
        case .down: 125
        case .up: 126
        case .letter, .digit: nil
        }
    }
}

// MARK: - Key Combo

/// Normalized modifier + key chord suitable for config serialization, UI badges, and event matching.
nonisolated struct KeyCombo: Equatable, Hashable, Sendable {
    let modifiers: KeyModifierFlags
    let key: KeyIdentifier

    init(modifiers: KeyModifierFlags, key: KeyIdentifier) {
        self.modifiers = modifiers
        self.key = key
    }

    static func parse(_ raw: String) -> KeyCombo? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        var parts = trimmed.split(separator: "+", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }

        // Handle literal `+` key at the end of a combo string such as `"cmd++"` or `"cmd+shift++"`.
        if parts.count >= 3 && parts[parts.count - 1].isEmpty && parts[parts.count - 2].isEmpty {
            parts.removeLast(2)
            parts.append("+")
        }

        guard parts.count >= 2, parts.allSatisfy({ !$0.isEmpty }) else {
            return nil
        }

        guard let keyToken = parts.last, let parsedKey = KeyIdentifier.parse(keyToken) else {
            return nil
        }

        var modifiers: KeyModifierFlags = []
        for token in parts.dropLast() {
            guard let flag = KeyModifierFlags.parseToken(token) else {
                return nil
            }
            modifiers.insert(flag)
        }

        guard !modifiers.isEmpty else { return nil }
        return KeyCombo(modifiers: modifiers, key: parsedKey)
    }

    var configString: String {
        (modifiers.configTokens + [key.configToken]).joined(separator: "+")
    }

    var keycapTokens: [String] {
        modifiers.displayTokens + [key.displayToken]
    }

    /// Pure key-event matcher used by `TerminalHostShortcuts` to match AppKit keyDown events.
    func matchesEvent(
        charactersIgnoringModifiers: String?,
        keyCode: UInt16,
        modifiers eventModifiers: KeyModifierFlags
    ) -> Bool {
        let chars = charactersIgnoringModifiers?.lowercased() ?? ""

        // Special-case default `⌘+`: on US ANSI keyboards users press either unshifted `⌘=`
        // (`.command`, keyCode 24), shifted `⌘⇧=` (`.command + .shift`, keyCode 24), or numpad
        // `⌘+` (`.command`, keyCode 69).
        if modifiers == .command && key == .plus {
            if eventModifiers == .command {
                return chars == "+" || chars == "=" || keyCode == 24 || keyCode == 69
            }
            if eventModifiers == [.command, .shift] {
                return chars == "+" || chars == "=" || keyCode == 24
            }
            return false
        }

        guard eventModifiers == modifiers else { return false }

        switch key {
        case .letter(let expected):
            return chars == expected
        case .digit(let expected):
            if chars == expected { return true }
            if modifiers.contains(.shift), key.shiftedCharacterAlias == chars { return true }
            if key.ansiHardwareKeyCodes.contains(keyCode) {
                return chars.isEmpty || modifiers.contains(.shift)
            }
            return false
        case .leftBracket, .rightBracket, .slash, .comma, .equals, .plus, .minus, .grave:
            if chars == key.configToken || chars == key.displayToken { return true }
            if modifiers.contains(.shift), let shifted = key.shiftedCharacterAlias, chars == shifted {
                return true
            }
            return key.ansiHardwareKeyCodes.contains(keyCode)
        case .return:
            return chars == "\r" || chars == "\n" || key.ansiHardwareKeyCodes.contains(keyCode)
        case .left:
            return keyCode == 123 || chars == "\u{F702}"
        case .right:
            return keyCode == 124 || chars == "\u{F703}"
        case .down:
            return keyCode == 125 || chars == "\u{F701}"
        case .up:
            return keyCode == 126 || chars == "\u{F700}"
        case .tab:
            return chars == "\t" || keyCode == 48
        case .space:
            return chars == " " || keyCode == 49
        }
    }

    /// Converts raw keyDown event attributes (from Settings shortcut recording) into a normalized
    /// `KeyCombo`, returning `nil` for bare/unmodified or unsupported keys.
    static func fromRecordedEvent(
        charactersIgnoringModifiers: String?,
        keyCode: UInt16,
        modifiers: KeyModifierFlags
    ) -> KeyCombo? {
        guard !modifiers.isEmpty else { return nil }

        // Pressing `⌘⇧=` (shifted `+` on US keyboards) records as `⌘+`.
        if modifiers == [.command, .shift] && keyCode == 24 {
            return KeyCombo(modifiers: .command, key: .plus)
        }

        if let key = Self.recordedKeyIdentifier(
            charactersIgnoringModifiers: charactersIgnoringModifiers,
            keyCode: keyCode
        ) {
            return KeyCombo(modifiers: modifiers, key: key)
        }
        return nil
    }

    private static func recordedKeyIdentifier(
        charactersIgnoringModifiers: String?,
        keyCode: UInt16
    ) -> KeyIdentifier? {
        switch keyCode {
        case 36, 76: return .return
        case 123: return .left
        case 124: return .right
        case 125: return .down
        case 126: return .up
        case 48: return .tab
        case 49: return .space
        case 33: return .leftBracket
        case 30: return .rightBracket
        case 44: return .slash
        case 43: return .comma
        case 24: return .equals
        case 69: return .plus
        case 27, 78: return .minus
        case 50: return .grave
        case 29: return .digit("0")
        case 18: return .digit("1")
        case 19: return .digit("2")
        case 20: return .digit("3")
        case 21: return .digit("4")
        case 23: return .digit("5")
        case 22: return .digit("6")
        case 26: return .digit("7")
        case 28: return .digit("8")
        case 25: return .digit("9")
        default:
            break
        }

        if let raw = charactersIgnoringModifiers?.lowercased(), raw.count == 1,
            let parsed = KeyIdentifier.parse(raw)
        {
            return parsed
        }
        return nil
    }
}

// MARK: - Keybinding Action & Categories

nonisolated enum KeybindingCategory: String, CaseIterable, Identifiable, Sendable {
    case workspaces = "WORKSPACES"
    case tabs = "TABS"
    case splits = "SPLITS"
    case terminalAndApp = "TERMINAL & APP"

    var id: String { rawValue }
}

/// All user-rebindable host actions in Conch.
nonisolated enum KeybindingAction: String, CaseIterable, Identifiable, Sendable {
    // Workspaces
    case addWorkspace = "add_workspace"
    case removeWorkspace = "remove_workspace"
    case quickSwitcher = "quick_switcher"
    case toggleSidebar = "toggle_sidebar"
    case toggleUnstaged = "toggle_unstaged"
    case toggleWorktrees = "toggle_worktrees"
    case previousWorkspace = "previous_workspace"
    case nextWorkspace = "next_workspace"

    // Tabs
    case newTab = "new_tab"
    case closePaneOrTab = "close_pane_or_tab"
    case reopenClosed = "reopen_closed"
    case previousTab = "previous_tab"
    case nextTab = "next_tab"

    // Splits
    case splitRight = "split_right"
    case splitDown = "split_down"
    case previousSplit = "previous_split"
    case nextSplit = "next_split"
    case focusSplitLeft = "focus_split_left"
    case focusSplitRight = "focus_split_right"
    case focusSplitUp = "focus_split_up"
    case focusSplitDown = "focus_split_down"
    case toggleSplitZoom = "toggle_split_zoom"
    case equalizeSplits = "equalize_splits"

    // Terminal & App
    case clearScrollback = "clear_scrollback"
    case find = "find"
    case findNext = "find_next"
    case findPrevious = "find_previous"
    case copyLastBlock = "copy_last_block"
    case fontSizeIncrease = "font_size_increase"
    case fontSizeDecrease = "font_size_decrease"
    case fontSizeReset = "font_size_reset"
    case newWindow = "new_window"
    case closeWindow = "close_window"
    case reloadConfig = "reload_config"
    case showShortcuts = "show_shortcuts"

    var id: String { rawValue }

    var category: KeybindingCategory {
        switch self {
        case .addWorkspace, .removeWorkspace, .quickSwitcher, .toggleSidebar,
            .toggleUnstaged, .toggleWorktrees, .previousWorkspace, .nextWorkspace:
            .workspaces
        case .newTab, .closePaneOrTab, .reopenClosed, .previousTab, .nextTab:
            .tabs
        case .splitRight, .splitDown, .previousSplit, .nextSplit,
            .focusSplitLeft, .focusSplitRight, .focusSplitUp, .focusSplitDown,
            .toggleSplitZoom, .equalizeSplits:
            .splits
        case .clearScrollback, .find, .findNext, .findPrevious, .copyLastBlock,
            .fontSizeIncrease, .fontSizeDecrease, .fontSizeReset,
            .newWindow, .closeWindow, .reloadConfig, .showShortcuts:
            .terminalAndApp
        }
    }

    static func actions(in category: KeybindingCategory) -> [KeybindingAction] {
        allCases.filter { $0.category == category }
    }

    var displayName: String {
        switch self {
        case .addWorkspace: "Add Workspace"
        case .removeWorkspace: "Remove Workspace"
        case .quickSwitcher: "Quick Switcher"
        case .toggleSidebar: "Toggle Sidebar"
        case .toggleUnstaged: "Unstaged Changes"
        case .toggleWorktrees: "Git Worktrees"
        case .previousWorkspace: "Previous Workspace"
        case .nextWorkspace: "Next Workspace"
        case .newTab: "New Tab"
        case .closePaneOrTab: "Close Split / Tab"
        case .reopenClosed: "Reopen Closed Tab / Split"
        case .previousTab: "Previous Tab"
        case .nextTab: "Next Tab"
        case .splitRight: "Split Right"
        case .splitDown: "Split Down"
        case .previousSplit: "Previous Split"
        case .nextSplit: "Next Split"
        case .focusSplitLeft: "Focus Split Left"
        case .focusSplitRight: "Focus Split Right"
        case .focusSplitUp: "Focus Split Up"
        case .focusSplitDown: "Focus Split Down"
        case .toggleSplitZoom: "Zoom / Unzoom Split"
        case .equalizeSplits: "Equalize Splits"
        case .clearScrollback: "Clear Screen & Scrollback"
        case .find: "Find"
        case .findNext: "Find Next"
        case .findPrevious: "Find Previous"
        case .copyLastBlock: "Copy Last Block"
        case .fontSizeIncrease: "Increase Font Size"
        case .fontSizeDecrease: "Decrease Font Size"
        case .fontSizeReset: "Actual Font Size"
        case .newWindow: "New Window"
        case .closeWindow: "Close Window"
        case .reloadConfig: "Reload Configuration"
        case .showShortcuts: "Keyboard Shortcuts"
        }
    }

    var defaultCombo: KeyCombo {
        switch self {
        case .addWorkspace: KeyCombo(modifiers: .command, key: .letter("o"))
        case .removeWorkspace: KeyCombo(modifiers: [.control, .shift], key: .letter("w"))
        case .quickSwitcher: KeyCombo(modifiers: .command, key: .letter("p"))
        case .toggleSidebar: KeyCombo(modifiers: .command, key: .letter("b"))
        case .toggleUnstaged: KeyCombo(modifiers: [.command, .shift], key: .letter("u"))
        case .toggleWorktrees: KeyCombo(modifiers: [.command, .shift], key: .letter("b"))
        case .previousWorkspace: KeyCombo(modifiers: [.control, .shift], key: .up)
        case .nextWorkspace: KeyCombo(modifiers: [.control, .shift], key: .down)
        case .newTab: KeyCombo(modifiers: .command, key: .letter("t"))
        case .closePaneOrTab: KeyCombo(modifiers: .command, key: .letter("w"))
        case .reopenClosed: KeyCombo(modifiers: [.command, .shift], key: .letter("t"))
        case .previousTab: KeyCombo(modifiers: [.command, .shift], key: .leftBracket)
        case .nextTab: KeyCombo(modifiers: [.command, .shift], key: .rightBracket)
        case .splitRight: KeyCombo(modifiers: .command, key: .letter("d"))
        case .splitDown: KeyCombo(modifiers: [.command, .shift], key: .letter("d"))
        case .previousSplit: KeyCombo(modifiers: .command, key: .leftBracket)
        case .nextSplit: KeyCombo(modifiers: .command, key: .rightBracket)
        case .focusSplitLeft: KeyCombo(modifiers: [.command, .option], key: .left)
        case .focusSplitRight: KeyCombo(modifiers: [.command, .option], key: .right)
        case .focusSplitUp: KeyCombo(modifiers: [.command, .option], key: .up)
        case .focusSplitDown: KeyCombo(modifiers: [.command, .option], key: .down)
        case .toggleSplitZoom: KeyCombo(modifiers: [.command, .shift], key: .return)
        case .equalizeSplits: KeyCombo(modifiers: [.command, .control], key: .equals)
        case .clearScrollback: KeyCombo(modifiers: .command, key: .letter("k"))
        case .find: KeyCombo(modifiers: .command, key: .letter("f"))
        case .findNext: KeyCombo(modifiers: .command, key: .letter("g"))
        case .findPrevious: KeyCombo(modifiers: [.command, .shift], key: .letter("g"))
        case .copyLastBlock: KeyCombo(modifiers: [.command, .shift], key: .letter("c"))
        case .fontSizeIncrease: KeyCombo(modifiers: .command, key: .plus)
        case .fontSizeDecrease: KeyCombo(modifiers: .command, key: .minus)
        case .fontSizeReset: KeyCombo(modifiers: .command, key: .digit("0"))
        case .newWindow: KeyCombo(modifiers: .command, key: .letter("n"))
        case .closeWindow: KeyCombo(modifiers: [.command, .shift], key: .letter("w"))
        case .reloadConfig: KeyCombo(modifiers: [.command, .shift], key: .comma)
        case .showShortcuts: KeyCombo(modifiers: .command, key: .slash)
        }
    }
}

// MARK: - Keybinding Map

/// Sparse override map layering user `[keybindings]` customizations over Conch defaults.
/// A present key with a `nil` value represents an explicit `"none"` unbind.
nonisolated struct KeybindingMap: Equatable, Hashable, Sendable {
    static let `default` = KeybindingMap()

    private(set) var overrides: [KeybindingAction: KeyCombo?]

    init(overrides: [KeybindingAction: KeyCombo?] = [:]) {
        var cleaned: [KeybindingAction: KeyCombo?] = [:]
        for (action, maybeCombo) in overrides {
            if maybeCombo != action.defaultCombo {
                cleaned.updateValue(maybeCombo, forKey: action)
            }
        }
        self.overrides = cleaned
    }

    var isDefault: Bool {
        overrides.isEmpty
    }

    func isCustomized(_ action: KeybindingAction) -> Bool {
        overrides.keys.contains(action)
    }

    func combo(for action: KeybindingAction) -> KeyCombo? {
        if let entry = overrides[action] {
            return entry
        }
        return action.defaultCombo
    }

    func action(matching combo: KeyCombo) -> KeybindingAction? {
        for action in KeybindingAction.allCases {
            if self.combo(for: action) == combo {
                return action
            }
        }
        return nil
    }

    mutating func set(_ combo: KeyCombo?, for action: KeybindingAction) {
        if combo == action.defaultCombo {
            overrides.removeValue(forKey: action)
        } else {
            overrides.updateValue(combo, forKey: action)
        }
    }

    mutating func reset(_ action: KeybindingAction) {
        overrides.removeValue(forKey: action)
    }

    mutating func resetAll() {
        overrides.removeAll()
    }

    /// Rejects macOS system chords (`⌘Q`, `⌘H`, `⌘M`, `⌘⌥H`, `⌘⌃F`, `⌘C`, `⌘V`, `⌘A`, `⌘,`),
    /// terminal-owned `⌃R` (`LP-001`), and fixed numeric jump banks (`⌘1–9`, `⌃⇧1–9`).
    static func isReservedSystemOrTerminalCombo(_ combo: KeyCombo) -> Bool {
        switch (combo.modifiers, combo.key) {
        case (.command, .letter("q")),
            (.command, .letter("h")),
            (.command, .letter("m")),
            (.command, .letter("c")),
            (.command, .letter("v")),
            (.command, .letter("a")),
            (.command, .comma),
            ([.command, .option], .letter("h")),
            ([.command, .control], .letter("f")),
            (.control, .letter("r")):
            return true
        case (.command, .digit(let d)),
            ([.control, .shift], .digit(let d)):
            return d >= "1" && d <= "9"
        default:
            return false
        }
    }
}
