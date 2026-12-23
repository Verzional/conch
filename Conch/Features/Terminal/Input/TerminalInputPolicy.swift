import CoreGraphics
import Foundation

// MARK: - Command Continuation Detector

/// Pure shell continuation detector for multi-line input (`\`, unbalanced quotes, and `<<EOF` heredocs).
nonisolated enum CommandContinuationDetector {
    private struct OpenHeredoc {
        let delimiter: String
        let stripLeadingTabs: Bool
    }

    static func needsContinuation(_ draft: String) -> Bool {
        guard !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return false
        }

        let normalized =
            draft
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.components(separatedBy: "\n")

        var openHeredocs: [OpenHeredoc] = []
        var inSingleQuote = false
        var inDoubleQuote = false
        var escaped = false

        for (lineIndex, line) in lines.enumerated() {
            let isLastLine = (lineIndex == lines.count - 1)

            if let current = openHeredocs.first {
                let candidate = current.stripLeadingTabs ? dropLeadingTabs(line) : line
                if candidate == current.delimiter {
                    openHeredocs.removeFirst()
                }
                continue
            }

            escaped = false
            var i = line.startIndex
            while i < line.endIndex {
                let ch = line[i]

                if escaped {
                    escaped = false
                    i = line.index(after: i)
                    continue
                }

                if ch == "\\" && !inSingleQuote {
                    escaped = true
                    i = line.index(after: i)
                    continue
                }

                if ch == "'" && !inDoubleQuote {
                    inSingleQuote.toggle()
                    i = line.index(after: i)
                    continue
                }

                if ch == "\"" && !inSingleQuote {
                    inDoubleQuote.toggle()
                    i = line.index(after: i)
                    continue
                }

                if ch == "<" && !inSingleQuote && !inDoubleQuote {
                    let next = line.index(after: i)
                    if next < line.endIndex, line[next] == "<" {
                        let afterSecond = line.index(after: next)
                        // Ignore `<<<` here-strings.
                        if afterSecond < line.endIndex, line[afterSecond] == "<" {
                            i = line.index(after: afterSecond)
                            continue
                        }
                        if let (heredoc, endIdx) = parseHeredocHeader(in: line, from: afterSecond) {
                            openHeredocs.append(heredoc)
                            i = endIdx
                            continue
                        }
                    }
                }

                i = line.index(after: i)
            }

            // A line continuation backslash at the end of an earlier line applies to the newline.
            if !isLastLine {
                escaped = false
            }
        }

        return !openHeredocs.isEmpty || inSingleQuote || inDoubleQuote || escaped
    }

    private static func dropLeadingTabs(_ line: String) -> String {
        var idx = line.startIndex
        while idx < line.endIndex, line[idx] == "\t" {
            idx = line.index(after: idx)
        }
        return String(line[idx...])
    }

    private static func parseHeredocHeader(
        in line: String,
        from start: String.Index
    ) -> (OpenHeredoc, String.Index)? {
        var idx = start
        var stripTabs = false
        if idx < line.endIndex, line[idx] == "-" {
            stripTabs = true
            idx = line.index(after: idx)
        }

        while idx < line.endIndex, line[idx] == " " || line[idx] == "\t" {
            idx = line.index(after: idx)
        }
        guard idx < line.endIndex else { return nil }

        var delimiter = ""
        var quote: Character?
        if line[idx] == "'" || line[idx] == "\"" {
            quote = line[idx]
            idx = line.index(after: idx)
        }

        while idx < line.endIndex {
            let ch = line[idx]
            if let q = quote {
                if ch == q {
                    idx = line.index(after: idx)
                    break
                }
                delimiter.append(ch)
            } else {
                if ch == "\\" {
                    let next = line.index(after: idx)
                    if next < line.endIndex {
                        delimiter.append(line[next])
                        idx = line.index(after: next)
                        continue
                    }
                }
                if ch.isWhitespace || ch == ";" || ch == "&" || ch == "|" || ch == ")" {
                    break
                }
                delimiter.append(ch)
            }
            idx = line.index(after: idx)
        }

        guard !delimiter.isEmpty else { return nil }
        return (OpenHeredoc(delimiter: delimiter, stripLeadingTabs: stripTabs), idx)
    }
}

// MARK: - Bar & Dock Layout

/// Pure auto-growing bar sizing helper: stays at exact 44pt for 1 line, clamps at 8 visible lines,
/// and caps at 40% of the available pane height so Ghostty always keeps at least 60% of the canvas.
nonisolated enum TerminalInputBarLayout {
    static let maxVisibleLines: Int = 8
    static let minBarHeight: CGFloat = 44
    static let maxPaneHeightFraction: CGFloat = 0.40

    static func topPadding(forLineHeight lineHeight: CGFloat) -> CGFloat {
        max(6, floor((minBarHeight - max(1, lineHeight)) / 2))
    }

    static func barHeight(
        contentHeight: CGFloat,
        lineHeight: CGFloat,
        availablePaneHeight: CGFloat? = nil
    ) -> CGFloat {
        let safeLine = max(1, ceil(lineHeight))
        let verticalChrome = max(12, minBarHeight - safeLine)
        let maxLinesHeight = max(minBarHeight, CGFloat(maxVisibleLines) * safeLine + verticalChrome)
        let maxAllowedBarHeight: CGFloat
        if let availablePaneHeight, availablePaneHeight > 0 {
            let paneCap = max(minBarHeight, floor(availablePaneHeight * maxPaneHeightFraction))
            maxAllowedBarHeight = min(maxLinesHeight, paneCap)
        } else {
            maxAllowedBarHeight = maxLinesHeight
        }

        let desiredBarHeight = max(minBarHeight, max(safeLine, ceil(contentHeight)) + verticalChrome)
        return min(desiredBarHeight, maxAllowedBarHeight)
    }

    static func editorHeight(
        contentHeight: CGFloat,
        lineHeight: CGFloat,
        availablePaneHeight: CGFloat? = nil
    ) -> CGFloat {
        let safeLine = max(1, ceil(lineHeight))
        let verticalChrome = max(12, minBarHeight - safeLine)
        let resolvedBar = barHeight(
            contentHeight: contentHeight,
            lineHeight: safeLine,
            availablePaneHeight: availablePaneHeight
        )
        return max(safeLine, resolvedBar - verticalChrome)
    }
}

/// Pure coordination rules for the single window-scoped persistent `TerminalInputBar`.
nonisolated enum TerminalInputDockLayout {
    static let restingReservedHeight: CGFloat = TerminalInputBarLayout.minBarHeight + 1

    /// Returns the bottom space a `TerminalLeafView` reserves beneath `TerminalSurfaceView`.
    /// Inactive idle tabs stay pinned at resting height so switching tabs triggers zero PTY `SIGWINCH`.
    static func reservedBottomHeight(
        shouldShowInputBar: Bool,
        isActive: Bool,
        activeBarHeight: CGFloat
    ) -> CGFloat {
        guard shouldShowInputBar else { return 0 }
        if isActive {
            return max(restingReservedHeight, activeBarHeight)
        }
        return restingReservedHeight
    }

    /// Plain-text `NSTextView` inherits `typingAttributes` across keystrokes; only re-apply
    /// font/color/insertion-point styling when the configured font or palette color actually changes.
    static func shouldReapplyStyling(fontChanged: Bool, colorChanged: Bool) -> Bool {
        fontChanged || colorChanged
    }
}

// MARK: - Command History Ring

/// Bounded per-tab command history ring with draft preservation during ↑/↓ navigation.
nonisolated struct CommandHistoryRing: Equatable, Sendable {
    let capacity: Int
    private(set) var entries: [String] = []
    private(set) var cursor: Int?
    private var stashedDraft: String = ""

    var isNavigating: Bool {
        cursor != nil
    }

    init(capacity: Int = 200) {
        self.capacity = max(1, capacity)
    }

    mutating func append(_ rawCommand: String) {
        let trimmed = rawCommand.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        if entries.last != trimmed {
            entries.append(trimmed)
            if entries.count > capacity {
                entries.removeFirst(entries.count - capacity)
            }
        }
        resetNavigation()
    }

    mutating func navigateUp(currentDraft: String) -> String? {
        guard !entries.isEmpty else { return nil }

        if let current = cursor {
            let next = max(0, current - 1)
            cursor = next
            return entries[next]
        } else {
            stashedDraft = currentDraft
            let lastIndex = entries.count - 1
            cursor = lastIndex
            return entries[lastIndex]
        }
    }

    mutating func navigateDown() -> String? {
        guard let current = cursor else { return nil }

        if current + 1 < entries.count {
            let next = current + 1
            cursor = next
            return entries[next]
        } else {
            cursor = nil
            let restored = stashedDraft
            stashedDraft = ""
            return restored
        }
    }

    mutating func resetNavigation() {
        cursor = nil
        stashedDraft = ""
    }
}

// MARK: - Execution Visibility State

/// Pure state machine governing the 150ms grace timer and automatic raw-PTY handoff
/// for active foreground commands and interactive TUIs.
nonisolated struct CommandExecutionVisibilityState: Equatable, Sendable {
    static let graceDelayMilliseconds: Int = 150

    enum Phase: Equatable, Sendable {
        case idle
        case pendingGrace
        case hiddenForRunningCommand
    }

    enum SubmitAction: Equatable, Sendable {
        case none
        case startGraceTimer
        case hideImmediately
    }

    private(set) var phase: Phase

    init(initiallyRunningCommand: Bool = false) {
        self.phase = initiallyRunningCommand ? .hiddenForRunningCommand : .idle
    }

    var isBarHidden: Bool {
        phase == .hiddenForRunningCommand
    }

    var isCommandInFlight: Bool {
        phase != .idle
    }

    mutating func beginCommand(_ rawCommand: String) -> SubmitAction {
        let trimmed = rawCommand.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .none }

        if TerminalInputBarPolicy.isInteractiveCommand(trimmed) {
            phase = .hiddenForRunningCommand
            return .hideImmediately
        } else {
            phase = .pendingGrace
            return .startGraceTimer
        }
    }

    /// Invoked when the 150ms grace timer expires without an OSC 133 completion.
    /// Returns `true` when the bar transitions to hidden and focus should hand off to the PTY.
    @discardableResult
    mutating func graceTimerFired() -> Bool {
        guard phase == .pendingGrace else { return false }
        phase = .hiddenForRunningCommand
        return true
    }

    /// Invoked on OSC 133 command completion (`lastCommandExitCode` / `lastCommandDurationNanos`).
    /// Returns `true` if the bar was hidden for a running command and should now restore focus.
    @discardableResult
    mutating func commandFinished() -> Bool {
        let wasHidden = (phase == .hiddenForRunningCommand)
        phase = .idle
        return wasHidden
    }
}

// MARK: - Input Bar Policy

/// Pure visibility, focus, interactive-TUI detection, and folder-label rules for `TerminalInputBar`.
nonisolated enum TerminalInputBarPolicy {
    private static let interactiveCommands: Set<String> = [
        "vim", "nvim", "vi", "nano", "emacs", "micro", "hx", "helix",
        "htop", "top", "btop", "glances", "fzf", "less", "more", "man",
        "tmux", "screen", "ssh", "mosh", "telnet",
        "antigravity", "agy", "claude", "codex",
        "lazygit", "lazydocker", "k9s", "tig", "ranger", "yazi", "mc",
        "watch", "gdb", "lldb",
    ]

    private static let agentCommands: Set<String> = [
        "antigravity", "agy", "claude", "codex",
    ]

    private static let wrapperCommands: Set<String> = [
        "sudo", "env", "command", "builtin", "exec", "time", "nohup",
    ]

    static func shouldShowBar(
        tabKind: TerminalTab.Kind,
        isCommandHidden: Bool,
        isMouseCaptured: Bool,
        isDockedInputEnabled: Bool = true,
        supportsShellIntegration: Bool = true
    ) -> Bool {
        _ = tabKind
        return isDockedInputEnabled && supportsShellIntegration && !isCommandHidden && !isMouseCaptured
    }

    static func shouldFocusBar(
        isActive: Bool,
        isOverlayActive: Bool,
        isBarVisible: Bool
    ) -> Bool {
        isActive && !isOverlayActive && isBarVisible
    }

    static func canAttemptFocus(
        isWindowVisible: Bool,
        isWindowKey: Bool,
        hasAttachedSheet: Bool,
        hasModalWindow: Bool,
        isHiddenOrHasHiddenAncestor: Bool
    ) -> Bool {
        isWindowVisible
            && isWindowKey
            && !hasAttachedSheet
            && !hasModalWindow
            && !isHiddenOrHasHiddenAncestor
    }

    static func shouldAllowPassiveBlockHover(
        isCommandHidden: Bool,
        isMouseCaptured: Bool
    ) -> Bool {
        !isCommandHidden && !isMouseCaptured
    }

    enum CopyTarget: Equatable, Sendable {
        case inputBar
        case terminalSelection
    }

    static func terminalAcceptsFirstResponder(isDockedInputActive: Bool) -> Bool {
        !isDockedInputActive
    }

    static func copyTarget(inputSelectionLength: Int) -> CopyTarget {
        inputSelectionLength > 0 ? .inputBar : .terminalSelection
    }

    static func sanitizedSubmission(_ rawDraft: String) -> String? {
        let filteredScalars = rawDraft.unicodeScalars.filter { scalar in
            let value = scalar.value
            if value == 0x09 || value == 0x0A {
                return true
            }
            return value > 0x1F && value != 0x7F
        }
        let sanitized = String(String.UnicodeScalarView(filteredScalars))
        let trimmed = sanitized.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    static func isInteractiveCommand(_ rawCommand: String) -> Bool {
        guard let base = resolvedExecutableName(rawCommand) else { return false }
        return interactiveCommands.contains(base)
    }

    static func isAgentCommand(_ rawCommand: String) -> Bool {
        guard let base = resolvedExecutableName(rawCommand) else { return false }
        return agentCommands.contains(base)
    }

    private static func resolvedExecutableName(_ rawCommand: String) -> String? {
        let tokens =
            rawCommand
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: \.isWhitespace)
            .map(String.init)
        guard !tokens.isEmpty else { return nil }

        var index = 0
        while index < tokens.count {
            let token = tokens[index]
            // Skip leading environment variable assignments like `FOO=1`
            if token.contains("="), !token.hasPrefix("="), !token.hasPrefix("-") {
                index += 1
                continue
            }
            let base = URL(fileURLWithPath: token).lastPathComponent.lowercased()
            if wrapperCommands.contains(base) {
                index += 1
                continue
            }
            return base
        }
        return nil
    }

    static func displayFolderName(
        liveWorkingDirectory: String?,
        fallbackWorkingDirectory: URL,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> String {
        let resolvedURL = resolveWorkingDirectoryURL(
            liveWorkingDirectory: liveWorkingDirectory,
            fallbackWorkingDirectory: fallbackWorkingDirectory
        )
        if resolvedURL.path == homeDirectory.standardizedFileURL.path {
            return "~"
        }
        let component = resolvedURL.lastPathComponent
        return component.isEmpty ? "/" : component
    }

    static func displayFullPath(
        liveWorkingDirectory: String?,
        fallbackWorkingDirectory: URL,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> String {
        let resolvedPath = resolveWorkingDirectoryURL(
            liveWorkingDirectory: liveWorkingDirectory,
            fallbackWorkingDirectory: fallbackWorkingDirectory
        ).path
        let homePath = homeDirectory.standardizedFileURL.path
        if resolvedPath == homePath {
            return "~"
        }
        let homePrefix = homePath.hasSuffix("/") ? homePath : homePath + "/"
        if resolvedPath.hasPrefix(homePrefix) {
            return "~/" + resolvedPath.dropFirst(homePrefix.count)
        }
        return resolvedPath.isEmpty ? "/" : resolvedPath
    }

    private static func resolveWorkingDirectoryURL(
        liveWorkingDirectory: String?,
        fallbackWorkingDirectory: URL
    ) -> URL {
        if let raw = liveWorkingDirectory?.trimmingCharacters(in: .whitespacesAndNewlines),
            !raw.isEmpty
        {
            if raw.lowercased().hasPrefix("file://"), let url = URL(string: raw), url.isFileURL {
                return url.standardizedFileURL
            }
            return URL(fileURLWithPath: raw, isDirectory: true).standardizedFileURL
        }
        return fallbackWorkingDirectory.standardizedFileURL
    }
}
