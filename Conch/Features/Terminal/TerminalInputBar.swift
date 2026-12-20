import AppKit
import Observation
import QuartzCore
import SwiftUI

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
        let trimmed = rawDraft.trimmingCharacters(in: .whitespacesAndNewlines)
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
        let tokens = rawCommand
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

/// Weak bridge allowing `TerminalLeafView` to synchronously focus the docked `NSTextView`
/// and forward redirected key events from `ConchTerminalView` with zero dropped characters.
@MainActor
final class TerminalInputFocusProxy {
    fileprivate weak var textView: CommandInputTextView?

    func focusAndHandleKeyEvent(_ event: NSEvent) {
        guard let textView, textView.canAttemptFocus else { return }
        textView.setWantsFocus(true)
        if let window = textView.window, window.firstResponder !== textView {
            _ = window.makeFirstResponder(textView)
        }
        textView.keyDown(with: event)
    }

    func focusImmediately() {
        guard let textView, textView.canAttemptFocus else { return }
        textView.setWantsFocus(true)
        if let window = textView.window, window.firstResponder !== textView {
            _ = window.makeFirstResponder(textView)
        }
    }

    func focusAtEnd() {
        guard let textView, textView.canAttemptFocus else { return }
        textView.setWantsFocus(true)
        if let window = textView.window, window.firstResponder !== textView {
            _ = window.makeFirstResponder(textView)
        }
        let end = NSRange(location: (textView.string as NSString).length, length: 0)
        textView.setSelectedRange(end)
        textView.scrollRangeToVisible(end)
    }
}

/// Window-scoped coordination bridge backing strictly ONE persistent `TerminalInputBar` /
/// `CommandInputTextView` per window so tab switches and command handoffs never destroy/recreate
/// `NSTextView` or re-bootstrap `CursorUIViewService` remote views.
@Observable
@MainActor
final class ActiveTerminalInputBridge {
    var activePaneID: UUID?
    var isVisible: Bool = false
    var isOverlayActive: Bool = false
    var folderName: String = ""
    var folderFullPath: String = ""
    var draft: String = ""
    var isFocused: Bool = false
    var isAutocompleteVisible: Bool = false
    var autocompleteItems: [CompletionItem] = []
    var autocompleteSelectedIndex: Int = 0
    var isHistorySearchOpen: Bool = false
    var historySearchQuery: String = ""
    var historySearchScope: HistorySearchScope = .all
    var historySearchResults: [HistorySearchResult] = []
    var historySearchSelectedIndex: Int = 0
    var historySearchFocusRequest: HistorySearchFocusRequest = HistorySearchFocusRequest(
        selectAll: true
    )
    var barHeight: CGFloat = TerminalInputDockLayout.restingReservedHeight
    var prefixWidth: CGFloat = 0

    @ObservationIgnored
    let focusProxy = TerminalInputFocusProxy()

    @ObservationIgnored
    var onDraftChange: ((String) -> Void)?
    @ObservationIgnored
    var onUserEdit: (() -> Void)?
    @ObservationIgnored
    var onSubmit: ((String) -> Void)?
    @ObservationIgnored
    var onForwardCtrlC: (() -> Void)?
    @ObservationIgnored
    var hasTerminalSelection: (() -> Bool)?
    @ObservationIgnored
    var onCopyTerminalSelection: (() -> Void)?
    @ObservationIgnored
    var onAutocompleteTab: (() -> Void)?
    @ObservationIgnored
    var onAutocompleteMoveUp: (() -> Void)?
    @ObservationIgnored
    var onAutocompleteMoveDown: (() -> Void)?
    @ObservationIgnored
    var onAutocompleteEnter: (() -> Bool)?
    @ObservationIgnored
    var onAutocompleteEscape: (() -> Bool)?
    @ObservationIgnored
    var onDismissAutocomplete: (() -> Void)?
    @ObservationIgnored
    var onAcceptAutocompleteItem: ((CompletionItem) -> Void)?
    @ObservationIgnored
    var onHistoryUp: (() -> String?)?
    @ObservationIgnored
    var onHistoryDown: (() -> String?)?
    @ObservationIgnored
    var onResetHistoryNavigation: (() -> Void)?
    @ObservationIgnored
    var onOpenHistorySearch: (() -> Void)?
    @ObservationIgnored
    var onHistorySearchQueryChange: ((String) -> Void)?
    @ObservationIgnored
    var onHistorySearchScopeChange: ((HistorySearchScope) -> Void)?
    @ObservationIgnored
    var onHistorySearchMoveUp: (() -> Void)?
    @ObservationIgnored
    var onHistorySearchMoveDown: (() -> Void)?
    @ObservationIgnored
    var onHistorySearchStepNext: (() -> Void)?
    @ObservationIgnored
    var onHistorySearchAccept: ((HistorySearchResult) -> Void)?
    @ObservationIgnored
    var onHistorySearchAcceptSelected: (() -> Void)?
    @ObservationIgnored
    var onHistorySearchCancel: (() -> Void)?

    func clearActiveOwnerIfNeeded(paneID: UUID) {
        guard activePaneID == paneID else { return }
        clearActiveOwner()
    }

    func clearActiveOwner() {
        activePaneID = nil
        isVisible = false
        isFocused = false
        isAutocompleteVisible = false
        autocompleteItems = []
        autocompleteSelectedIndex = 0
        isHistorySearchOpen = false
        historySearchQuery = ""
        historySearchScope = .all
        historySearchResults = []
        historySearchSelectedIndex = 0
        onDraftChange = nil
        onUserEdit = nil
        onSubmit = nil
        onForwardCtrlC = nil
        hasTerminalSelection = nil
        onCopyTerminalSelection = nil
        onAutocompleteTab = nil
        onAutocompleteMoveUp = nil
        onAutocompleteMoveDown = nil
        onAutocompleteEnter = nil
        onAutocompleteEscape = nil
        onDismissAutocomplete = nil
        onAcceptAutocompleteItem = nil
        onHistoryUp = nil
        onHistoryDown = nil
        onResetHistoryNavigation = nil
        onOpenHistorySearch = nil
        onHistorySearchQueryChange = nil
        onHistorySearchScopeChange = nil
        onHistorySearchMoveUp = nil
        onHistorySearchMoveDown = nil
        onHistorySearchStepNext = nil
        onHistorySearchAccept = nil
        onHistorySearchAcceptSelected = nil
        onHistorySearchCancel = nil
    }
}

@MainActor
struct TerminalInputBar: View {
    let bridge: ActiveTerminalInputBridge
    let config: ConchConfig
    let availablePaneHeight: CGFloat?

    @State private var measuredContentHeight: CGFloat = 0
    @State private var lastReportedPrefixWidth: CGFloat = 0
    @State private var lastReportedBarHeight: CGFloat = 0
    @Environment(\.conchPalette) private var palette

    private var resolvedNSFont: NSFont {
        TerminalConfigAdapter.monospacedNSFont(for: config)
    }

    private var prefixFont: Font {
        Font(resolvedNSFont)
    }

    private var lineHeight: CGFloat {
        ceil(resolvedNSFont.ascender - resolvedNSFont.descender + resolvedNSFont.leading)
    }

    private var topPadding: CGFloat {
        TerminalInputBarLayout.topPadding(forLineHeight: lineHeight)
    }

    private var editorHeight: CGFloat {
        TerminalInputBarLayout.editorHeight(
            contentHeight: measuredContentHeight,
            lineHeight: lineHeight,
            availablePaneHeight: availablePaneHeight
        )
    }

    private var barHeight: CGFloat {
        TerminalInputBarLayout.barHeight(
            contentHeight: measuredContentHeight,
            lineHeight: lineHeight,
            availablePaneHeight: availablePaneHeight
        )
    }

    private var draftBinding: Binding<String> {
        Binding(
            get: { bridge.draft },
            set: { newValue in
                guard bridge.draft != newValue else { return }
                bridge.draft = newValue
                bridge.onDraftChange?(newValue)
            }
        )
    }

    private var focusBinding: Binding<Bool> {
        Binding(
            get: { bridge.isFocused },
            set: { newValue in
                if bridge.isFocused != newValue {
                    bridge.isFocused = newValue
                }
            }
        )
    }

    var body: some View {
        let totalBarHeight = barHeight + 1
        VStack(spacing: 0) {
            palette.hairline.frame(height: 1)

            HStack(alignment: .top, spacing: 8) {
                HStack(alignment: .center, spacing: 6) {
                    Text(bridge.folderName)
                        .font(prefixFont)
                        .foregroundStyle(palette.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(bridge.folderFullPath)

                    Text("›")
                        .font(prefixFont)
                        .foregroundStyle(palette.textPrimary.opacity(0.78))
                }
                .fixedSize(horizontal: true, vertical: false)
                .frame(height: lineHeight, alignment: .center)
                .padding(.top, topPadding)
                .background(
                    GeometryReader { proxy in
                        Color.clear
                            .onAppear {
                                reportPrefixWidthIfNeeded(proxy.size.width)
                            }
                            .onChange(of: proxy.size.width) { _, newWidth in
                                reportPrefixWidthIfNeeded(newWidth)
                            }
                    }
                )

                TerminalCommandEditor(
                    text: draftBinding,
                    font: resolvedNSFont,
                    textColor: palette.nsTextPrimary,
                    focusProxy: bridge.focusProxy,
                    isVisible: bridge.isVisible,
                    isFocused: focusBinding,
                    isAutocompleteVisible: bridge.isAutocompleteVisible,
                    onContentHeightChange: { newHeight in
                        if abs(measuredContentHeight - newHeight) > 0.5 {
                            measuredContentHeight = newHeight
                        }
                    },
                    onUserEdit: { bridge.onUserEdit?() },
                    onSubmit: submitCurrentDraft,
                    onTab: { bridge.onAutocompleteTab?() },
                    onAutocompleteMoveUp: { bridge.onAutocompleteMoveUp?() },
                    onAutocompleteMoveDown: { bridge.onAutocompleteMoveDown?() },
                    onAutocompleteEnter: { bridge.onAutocompleteEnter?() ?? false },
                    onAutocompleteEscape: { bridge.onAutocompleteEscape?() ?? false },
                    onDismissAutocomplete: { bridge.onDismissAutocomplete?() },
                    onHistoryUp: { bridge.onHistoryUp?() },
                    onHistoryDown: { bridge.onHistoryDown?() },
                    onOpenHistorySearch: { bridge.onOpenHistorySearch?() },
                    onEscape: handleEscape,
                    onCtrlC: handleCtrlC,
                    hasTerminalSelection: { bridge.hasTerminalSelection?() ?? false },
                    onCopyTerminalSelection: { bridge.onCopyTerminalSelection?() }
                )
                .frame(height: editorHeight)
                .padding(.vertical, topPadding)
            }
            .padding(.horizontal, TerminalConfigAdapter.windowPaddingX)
            .frame(height: barHeight, alignment: .top)
            .background(palette.sidebar)
        }
        .opacity(bridge.isVisible ? 1 : 0)
        .animation(nil, value: bridge.isVisible)
        .allowsHitTesting(bridge.isVisible)
        .accessibilityHidden(!bridge.isVisible)
        .contentShape(Rectangle())
        .onTapGesture {
            guard bridge.isVisible else { return }
            bridge.isFocused = true
            bridge.focusProxy.focusImmediately()
        }
        .onAppear {
            reportBarHeightIfNeeded(totalBarHeight)
        }
        .onChange(of: totalBarHeight) { _, newHeight in
            reportBarHeightIfNeeded(newHeight)
        }
        .onChange(of: bridge.activePaneID) { _, _ in
            if bridge.draft.isEmpty {
                measuredContentHeight = lineHeight
            }
        }
    }

    private func reportPrefixWidthIfNeeded(_ width: CGFloat) {
        guard abs(lastReportedPrefixWidth - width) > 0.5 else { return }
        lastReportedPrefixWidth = width
        bridge.prefixWidth = width
    }

    private func reportBarHeightIfNeeded(_ height: CGFloat) {
        guard abs(lastReportedBarHeight - height) > 0.5 else { return }
        lastReportedBarHeight = height
        bridge.barHeight = height
    }

    private func submitCurrentDraft() {
        guard let sanitized = TerminalInputBarPolicy.sanitizedSubmission(bridge.draft) else {
            if !bridge.draft.isEmpty {
                bridge.draft = ""
                bridge.onDraftChange?("")
            }
            measuredContentHeight = lineHeight
            bridge.onResetHistoryNavigation?()
            return
        }
        bridge.draft = ""
        bridge.onDraftChange?("")
        measuredContentHeight = lineHeight
        bridge.onSubmit?(sanitized)
    }

    private func handleEscape() {
        if !bridge.draft.isEmpty {
            bridge.draft = ""
            bridge.onDraftChange?("")
            measuredContentHeight = lineHeight
            bridge.onResetHistoryNavigation?()
        }
    }

    private func handleCtrlC() {
        if bridge.draft.isEmpty {
            bridge.onForwardCtrlC?()
        } else {
            bridge.draft = ""
            bridge.onDraftChange?("")
            measuredContentHeight = lineHeight
            bridge.onResetHistoryNavigation?()
        }
    }
}

/// AppKit-backed scrollable multi-line command editor (`NSScrollView` + `NSTextView`) that
/// preserves exact monospaced font resolution, disables macOS smart substitutions, supports
/// `<<EOF` heredocs and soft-wrapped scrolling up to 8 visible lines, and integrates with
/// autocomplete and command history.
@MainActor
private struct TerminalCommandEditor: NSViewRepresentable {
    @Binding var text: String
    let font: NSFont
    let textColor: NSColor
    let focusProxy: TerminalInputFocusProxy
    let isVisible: Bool
    @Binding var isFocused: Bool
    let isAutocompleteVisible: Bool
    let onContentHeightChange: (CGFloat) -> Void
    let onUserEdit: () -> Void
    let onSubmit: () -> Void
    let onTab: () -> Void
    let onAutocompleteMoveUp: () -> Void
    let onAutocompleteMoveDown: () -> Void
    let onAutocompleteEnter: () -> Bool
    let onAutocompleteEscape: () -> Bool
    let onDismissAutocomplete: () -> Void
    let onHistoryUp: () -> String?
    let onHistoryDown: () -> String?
    let onOpenHistorySearch: () -> Void
    let onEscape: () -> Void
    let onCtrlC: () -> Void
    let hasTerminalSelection: () -> Bool
    let onCopyTerminalSelection: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NonAnimatingCommandScrollView()
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasHorizontalScroller = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.isHidden = !isVisible

        let textStorage = NSTextStorage()
        let layoutManager = NSLayoutManager()
        textStorage.addLayoutManager(layoutManager)

        let textContainer = NSTextContainer(
            size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        )
        textContainer.widthTracksTextView = true
        textContainer.lineFragmentPadding = 0
        layoutManager.addTextContainer(textContainer)

        let textView = CommandInputTextView(frame: .zero, textContainer: textContainer)
        textView.delegate = context.coordinator
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.drawsBackground = false
        textView.backgroundColor = .clear
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isGrammarCheckingEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainerInset = .zero
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(
            width: CGFloat.greatestFiniteMagnitude,
            height: CGFloat.greatestFiniteMagnitude
        )
        textView.setAccessibilityLabel("Terminal command input")

        applyStyling(to: textView, font: font)
        textView.string = text
        textView.configureInsertionIndicatorIfNeeded()
        textView.setWantsFocus(isVisible && isFocused)
        context.coordinator.lastSyncedFocused = isVisible && isFocused
        wireCallbacks(on: textView, coordinator: context.coordinator)

        scrollView.documentView = textView
        context.coordinator.textView = textView
        focusProxy.textView = textView
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = scrollView.documentView as? CommandInputTextView else { return }

        focusProxy.textView = textView
        wireCallbacks(on: textView, coordinator: context.coordinator)

        if scrollView.isHidden != !isVisible {
            scrollView.isHidden = !isVisible
        }

        let textChanged = (textView.string != text)
        let fontChanged = (textView.font != font)
        let colorChanged = (textView.textColor != textColor)
        if textChanged {
            context.coordinator.isProgrammaticUpdate = true
            textView.string = text
            if TerminalInputDockLayout.shouldReapplyStyling(
                fontChanged: fontChanged,
                colorChanged: colorChanged
            ) {
                applyStyling(to: textView, font: font)
            } else {
                applyTextStorageAttributesIfNeeded(to: textView, font: font)
            }
            textView.setSelectedRange(NSRange(location: text.utf16.count, length: 0))
            context.coordinator.isProgrammaticUpdate = false
            textView.scrollRangeToVisible(textView.selectedRange())
        } else if TerminalInputDockLayout.shouldReapplyStyling(
            fontChanged: fontChanged,
            colorChanged: colorChanged
        ) {
            applyStyling(to: textView, font: font)
        }

        if textChanged || fontChanged {
            context.coordinator.reportContentHeight(of: textView)
        }

        let effectiveFocused = isVisible && isFocused
        let focusTransitioned = (context.coordinator.lastSyncedFocused != effectiveFocused)
        context.coordinator.lastSyncedFocused = effectiveFocused
        if focusTransitioned {
            textView.setWantsFocus(effectiveFocused)
            if effectiveFocused {
                textView.requestFocusIfNeeded()
            } else if let window = textView.window,
                window.firstResponder === textView
            {
                window.makeFirstResponder(nil)
            }
        }
    }

    static func dismantleNSView(_ scrollView: NSScrollView, coordinator: Coordinator) {
        guard let textView = scrollView.documentView as? CommandInputTextView else { return }
        textView.setWantsFocus(false)
        textView.onFocusChange = nil
        textView.onLayoutChange = nil
        if coordinator.parent.focusProxy.textView === textView {
            coordinator.parent.focusProxy.textView = nil
        }
    }

    private func applyStyling(to textView: NSTextView, font: NSFont) {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: textColor,
        ]
        textView.font = font
        textView.textColor = textColor
        textView.insertionPointColor = textColor
        textView.typingAttributes = attributes
        applyTextStorageAttributesIfNeeded(to: textView, font: font)
    }

    private func applyTextStorageAttributesIfNeeded(to textView: NSTextView, font: NSFont) {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: textColor,
        ]
        textView.typingAttributes = attributes
        if let storage = textView.textStorage, storage.length > 0 {
            storage.addAttributes(attributes, range: NSRange(location: 0, length: storage.length))
        }
    }

    private func wireCallbacks(on textView: CommandInputTextView, coordinator: Coordinator) {
        textView.isBarVisibleProvider = { [weak coordinator] in
            coordinator?.parent.isVisible ?? false
        }
        textView.isAutocompleteVisibleProvider = { [weak coordinator] in
            coordinator?.parent.isAutocompleteVisible ?? false
        }
        textView.onSubmit = { [weak coordinator] in
            coordinator?.parent.onSubmit()
        }
        textView.onTab = { [weak coordinator] in
            coordinator?.parent.onTab()
        }
        textView.onAutocompleteMoveUp = { [weak coordinator] in
            coordinator?.parent.onAutocompleteMoveUp()
        }
        textView.onAutocompleteMoveDown = { [weak coordinator] in
            coordinator?.parent.onAutocompleteMoveDown()
        }
        textView.onAutocompleteEnter = { [weak coordinator] in
            coordinator?.parent.onAutocompleteEnter() ?? false
        }
        textView.onAutocompleteEscape = { [weak coordinator] in
            coordinator?.parent.onAutocompleteEscape() ?? false
        }
        textView.onDismissAutocomplete = { [weak coordinator] in
            coordinator?.parent.onDismissAutocomplete()
        }
        textView.onHistoryUp = { [weak coordinator] in
            coordinator?.applyHistory(coordinator?.parent.onHistoryUp())
        }
        textView.onHistoryDown = { [weak coordinator] in
            coordinator?.applyHistory(coordinator?.parent.onHistoryDown())
        }
        textView.onOpenHistorySearch = { [weak coordinator] in
            coordinator?.parent.onOpenHistorySearch()
        }
        textView.onEscape = { [weak coordinator] in
            coordinator?.parent.onEscape()
        }
        textView.onCtrlC = { [weak coordinator] in
            coordinator?.parent.onCtrlC()
        }
        textView.hasTerminalSelectionProvider = { [weak coordinator] in
            coordinator?.parent.hasTerminalSelection() ?? false
        }
        textView.onCopyTerminalSelection = { [weak coordinator] in
            coordinator?.parent.onCopyTerminalSelection()
        }
        textView.onLayoutChange = { [weak coordinator, weak textView] in
            guard let textView else { return }
            coordinator?.reportContentHeight(of: textView)
        }
        textView.onFocusChange = { [weak coordinator] focused in
            guard let coordinator else { return }
            coordinator.lastSyncedFocused = focused
            if coordinator.parent.isFocused != focused {
                DispatchQueue.main.async { [weak coordinator] in
                    guard let coordinator, coordinator.parent.isFocused != focused else { return }
                    coordinator.parent.isFocused = focused
                }
            }
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: TerminalCommandEditor
        weak var textView: CommandInputTextView?
        var isProgrammaticUpdate = false
        var lastSyncedFocused: Bool?
        private var lastMeasuredText: String?
        private var lastMeasuredFont: NSFont?
        private var lastMeasuredWidth: CGFloat = -1
        private var lastReportedHeight: CGFloat = 0

        init(parent: TerminalCommandEditor) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard !isProgrammaticUpdate, let textView = notification.object as? CommandInputTextView
            else {
                return
            }
            let updated = textView.string
            if parent.text != updated {
                parent.text = updated
            }
            parent.onUserEdit()
            reportContentHeight(of: textView)
        }

        func applyHistory(_ entry: String?) {
            guard let entry, let textView else { return }
            isProgrammaticUpdate = true
            parent.text = entry
            textView.string = entry
            parent.applyTextStorageAttributesIfNeeded(to: textView, font: parent.font)
            textView.setSelectedRange(NSRange(location: entry.utf16.count, length: 0))
            textView.scrollRangeToVisible(textView.selectedRange())
            isProgrammaticUpdate = false
            reportContentHeight(of: textView)
        }

        func reportContentHeight(of textView: NSTextView) {
            let currentText = textView.string
            let currentFont = parent.font
            let currentWidth = textView.bounds.width

            let lineHeight = ceil(
                currentFont.ascender - currentFont.descender + currentFont.leading
            )

            // Fast-path empty draft: always 1 line, zero NSLayoutManager work during width animations.
            if currentText.isEmpty {
                lastMeasuredText = ""
                lastMeasuredFont = currentFont
                lastMeasuredWidth = currentWidth
                guard abs(lineHeight - lastReportedHeight) > 0.5 else { return }
                lastReportedHeight = lineHeight
                DispatchQueue.main.async { [weak self] in
                    self?.parent.onContentHeightChange(lineHeight)
                }
                return
            }

            let textUnchanged = (lastMeasuredText == currentText)
            let fontUnchanged = (lastMeasuredFont == currentFont)
            let widthUnchanged = abs(lastMeasuredWidth - currentWidth) <= 0.5
            guard !(textUnchanged && fontUnchanged && widthUnchanged) else { return }

            // Fast-path width-only changes on single-line text that cannot wrap.
            if textUnchanged && fontUnchanged && !currentText.contains("\n"),
                lastReportedHeight <= lineHeight + 0.5
            {
                let maxCharAdvance = max(currentFont.maximumAdvancement.width, currentFont.pointSize)
                let conservativeWidth = CGFloat(currentText.count) * maxCharAdvance
                if currentWidth >= lastMeasuredWidth || conservativeWidth < currentWidth - 4 {
                    lastMeasuredWidth = currentWidth
                    return
                }
            }

            lastMeasuredText = currentText
            lastMeasuredFont = currentFont
            lastMeasuredWidth = currentWidth

            let measured: CGFloat
            if currentWidth > 0.5,
                let layoutManager = textView.layoutManager,
                let textContainer = textView.textContainer
            {
                layoutManager.ensureLayout(for: textContainer)
                let usedHeight = ceil(layoutManager.usedRect(for: textContainer).height)
                measured = max(lineHeight, usedHeight)
            } else {
                measured = lineHeight
            }

            guard abs(measured - lastReportedHeight) > 0.5 else { return }
            lastReportedHeight = measured
            DispatchQueue.main.async { [weak self] in
                self?.parent.onContentHeightChange(measured)
            }
        }
    }
}

@MainActor
private final class NonAnimatingCommandScrollView: NSScrollView {
    override func setFrameSize(_ newSize: NSSize) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        NSAnimationContext.beginGrouping()
        NSAnimationContext.current.duration = 0
        NSAnimationContext.current.allowsImplicitAnimation = false
        super.setFrameSize(newSize)
        NSAnimationContext.endGrouping()
        CATransaction.commit()
    }

    override func setFrameOrigin(_ newOrigin: NSPoint) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        NSAnimationContext.beginGrouping()
        NSAnimationContext.current.duration = 0
        NSAnimationContext.current.allowsImplicitAnimation = false
        super.setFrameOrigin(newOrigin)
        NSAnimationContext.endGrouping()
        CATransaction.commit()
    }
}

@MainActor
private final class CommandInputTextView: NSTextView {
    private(set) var wantsFocus = false
    private var focusRequestGeneration: Int = 0
    private var failedFocusAttemptGeneration: Int = -1
    private var hasPendingFocusRequest = false
    private var hasPendingLayoutNotification = false
    var isBarVisibleProvider: (() -> Bool)?
    var isAutocompleteVisibleProvider: (() -> Bool)?
    var onSubmit: (() -> Void)?
    var onTab: (() -> Void)?
    var onAutocompleteMoveUp: (() -> Void)?
    var onAutocompleteMoveDown: (() -> Void)?
    var onAutocompleteEnter: (() -> Bool)?
    var onAutocompleteEscape: (() -> Bool)?
    var onDismissAutocomplete: (() -> Void)?
    var onHistoryUp: (() -> Void)?
    var onHistoryDown: (() -> Void)?
    var onOpenHistorySearch: (() -> Void)?
    var onEscape: (() -> Void)?
    var onCtrlC: (() -> Void)?
    var hasTerminalSelectionProvider: (() -> Bool)?
    var onCopyTerminalSelection: (() -> Void)?
    var onLayoutChange: (() -> Void)?
    var onFocusChange: ((Bool) -> Void)?

    var canAttemptFocus: Bool {
        guard let window else { return false }
        return TerminalInputBarPolicy.canAttemptFocus(
            isWindowVisible: window.isVisible,
            isWindowKey: window.isKeyWindow,
            hasAttachedSheet: window.attachedSheet != nil,
            hasModalWindow: NSApp.modalWindow != nil,
            isHiddenOrHasHiddenAncestor: isHiddenOrHasHiddenAncestor
        )
    }

    func setWantsFocus(_ value: Bool) {
        if value && !wantsFocus {
            focusRequestGeneration &+= 1
        }
        wantsFocus = value
    }

    override func didAddSubview(_ subview: NSView) {
        super.didAddSubview(subview)
        configureInsertionIndicator(subview)
    }

    func configureInsertionIndicatorIfNeeded() {
        for subview in subviews {
            configureInsertionIndicator(subview)
        }
    }

    private func configureInsertionIndicator(_ subview: NSView) {
        if #available(macOS 14.0, *), let indicator = subview as? NSTextInsertionIndicator {
            if !indicator.automaticModeOptions.isEmpty {
                indicator.automaticModeOptions = []
            }
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        configureInsertionIndicatorIfNeeded()
        if wantsFocus {
            focusRequestGeneration &+= 1
            requestFocusIfNeeded()
        }
    }

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted {
            configureInsertionIndicatorIfNeeded()
            wantsFocus = true
            failedFocusAttemptGeneration = -1
            onFocusChange?(true)
        }
        return accepted
    }

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned {
            wantsFocus = false
            onFocusChange?(false)
        }
        return resigned
    }

    override func setFrameSize(_ newSize: NSSize) {
        let widthChanged = abs(newSize.width - frame.size.width) > 0.5
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        NSAnimationContext.beginGrouping()
        NSAnimationContext.current.duration = 0
        NSAnimationContext.current.allowsImplicitAnimation = false
        super.setFrameSize(newSize)
        NSAnimationContext.endGrouping()
        CATransaction.commit()
        if widthChanged && !string.isEmpty && !hasPendingLayoutNotification {
            hasPendingLayoutNotification = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.hasPendingLayoutNotification = false
                self.onLayoutChange?()
            }
        }
    }

    override func setFrameOrigin(_ newOrigin: NSPoint) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        NSAnimationContext.beginGrouping()
        NSAnimationContext.current.duration = 0
        NSAnimationContext.current.allowsImplicitAnimation = false
        super.setFrameOrigin(newOrigin)
        NSAnimationContext.endGrouping()
        CATransaction.commit()
    }

    override func copy(_ sender: Any?) {
        switch TerminalInputBarPolicy.copyTarget(inputSelectionLength: selectedRange().length) {
        case .inputBar:
            super.copy(sender)
        case .terminalSelection:
            onCopyTerminalSelection?()
        }
    }

    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(copy(_:)), selectedRange().length == 0 {
            return hasTerminalSelectionProvider?() ?? false
        }
        return super.validateUserInterfaceItem(item)
    }

    override func paste(_ sender: Any?) {
        pasteAsPlainText(sender)
    }

    func requestFocusIfNeeded() {
        guard wantsFocus,
            window != nil,
            !hasPendingFocusRequest,
            failedFocusAttemptGeneration != focusRequestGeneration
        else {
            return
        }
        if window?.firstResponder === self { return }
        let generation = focusRequestGeneration
        hasPendingFocusRequest = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.hasPendingFocusRequest = false
            guard self.wantsFocus,
                self.canAttemptFocus,
                let currentWindow = self.window,
                currentWindow.firstResponder !== self
            else {
                return
            }
            if !currentWindow.makeFirstResponder(self) {
                self.failedFocusAttemptGeneration = generation
            }
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.type == .keyDown else { return super.performKeyEquivalent(with: event) }

        // Never swallow host menu-bar or system shortcuts (⌘T, ⌘W, ⌘N, ⌘⇧W, ⌘D, ⌘⇧D, ⌘[, ⌘], ⌘⇧[, ⌘⇧], ⌘⌥←/→/↑/↓, ⌘O, ⌘F, ⌘G, ⌘⇧G, ⌘1–9, ⌃⇧1–9, ⌃⇧↑/↓, ⌘K, ⌘B, ⌘⇧U, ⌘⇧C, ⌘,, ⌘Q).
        if TerminalHostShortcuts.isHostShortcut(
            charactersIgnoringModifiers: event.charactersIgnoringModifiers,
            keyCode: event.keyCode,
            modifierFlags: event.modifierFlags
        ) {
            return false
        }

        guard window?.firstResponder === self else {
            return super.performKeyEquivalent(with: event)
        }

        let flags = event.modifierFlags.intersection([.command, .option, .shift, .control])

        // ⌘+Enter always submits immediately, bypassing continuation detection.
        if flags == .command && (event.keyCode == 36 || event.keyCode == 76) {
            onSubmit?()
            return true
        }

        if flags == .control && event.charactersIgnoringModifiers?.lowercased() == "c" {
            onCtrlC?()
            return true
        }

        if flags == .control
            && event.charactersIgnoringModifiers?.lowercased() == "r"
            && !isHiddenOrHasHiddenAncestor
            && (isBarVisibleProvider?() ?? false)
        {
            onOpenHistorySearch?()
            return true
        }

        return super.performKeyEquivalent(with: event)
    }

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection([.command, .option, .shift, .control])
        let isReturnKey = (event.keyCode == 36 || event.keyCode == 76)

        if isReturnKey {
            if flags == .command {
                onSubmit?()
                return
            }
            if flags == .shift || flags == .option {
                onDismissAutocomplete?()
                insertNewlineIgnoringFieldEditor(nil)
                scrollRangeToVisible(selectedRange())
                return
            }
            if flags.isEmpty {
                if onAutocompleteEnter?() == true {
                    return
                }
                if CommandContinuationDetector.needsContinuation(string) {
                    onDismissAutocomplete?()
                    insertNewlineIgnoringFieldEditor(nil)
                    scrollRangeToVisible(selectedRange())
                    return
                }
                onSubmit?()
                return
            }
        }

        if flags == .control && event.charactersIgnoringModifiers?.lowercased() == "c" {
            onCtrlC?()
            return
        }

        if flags == .control
            && event.charactersIgnoringModifiers?.lowercased() == "r"
            && window?.firstResponder === self
            && !isHiddenOrHasHiddenAncestor
            && (isBarVisibleProvider?() ?? false)
        {
            onOpenHistorySearch?()
            return
        }

        super.keyDown(with: event)
    }

    override func doCommand(by selector: Selector) {
        switch selector {
        case #selector(NSResponder.insertTab(_:)),
            #selector(NSResponder.insertTabIgnoringFieldEditor(_:)):
            onTab?()

        case #selector(NSResponder.cancelOperation(_:)):
            if onAutocompleteEscape?() != true {
                onEscape?()
            }

        case #selector(NSResponder.moveUp(_:)):
            if isAutocompleteVisibleProvider?() == true {
                onAutocompleteMoveUp?()
            } else if isCaretOnFirstVisualLine() {
                onHistoryUp?()
            } else {
                super.doCommand(by: selector)
            }

        case #selector(NSResponder.moveDown(_:)):
            if isAutocompleteVisibleProvider?() == true {
                onAutocompleteMoveDown?()
            } else if isCaretOnLastVisualLine() {
                onHistoryDown?()
            } else {
                super.doCommand(by: selector)
            }

        default:
            super.doCommand(by: selector)
        }
    }

    private func isCaretOnFirstVisualLine() -> Bool {
        let length = (string as NSString).length
        guard length > 0 else { return true }
        let caret = selectedRange().location
        if caret == 0 { return true }

        guard let layoutManager, let textContainer else { return true }
        layoutManager.ensureLayout(for: textContainer)

        let totalGlyphs = layoutManager.numberOfGlyphs
        guard totalGlyphs > 0 else { return true }

        let firstLineRect = layoutManager.lineFragmentRect(forGlyphAt: 0, effectiveRange: nil)

        if caret >= length {
            if layoutManager.extraLineFragmentRect.height > 0 {
                return false
            }
            let lastGlyph = totalGlyphs - 1
            let caretLineRect = layoutManager.lineFragmentRect(
                forGlyphAt: lastGlyph,
                effectiveRange: nil
            )
            return abs(caretLineRect.minY - firstLineRect.minY) < 0.5
        }

        let glyphIndex = layoutManager.glyphIndexForCharacter(at: caret)
        guard glyphIndex < totalGlyphs else { return false }
        let caretLineRect = layoutManager.lineFragmentRect(
            forGlyphAt: glyphIndex,
            effectiveRange: nil
        )
        return abs(caretLineRect.minY - firstLineRect.minY) < 0.5
    }

    private func isCaretOnLastVisualLine() -> Bool {
        let length = (string as NSString).length
        guard length > 0 else { return true }
        let caret = selectedRange().location
        if caret >= length { return true }

        guard let layoutManager, let textContainer else { return true }
        layoutManager.ensureLayout(for: textContainer)

        let totalGlyphs = layoutManager.numberOfGlyphs
        guard totalGlyphs > 0 else { return true }

        let lastLineMinY: CGFloat
        if layoutManager.extraLineFragmentRect.height > 0 {
            lastLineMinY = layoutManager.extraLineFragmentRect.minY
        } else {
            lastLineMinY = layoutManager.lineFragmentRect(
                forGlyphAt: totalGlyphs - 1,
                effectiveRange: nil
            ).minY
        }

        let glyphIndex = layoutManager.glyphIndexForCharacter(at: caret)
        guard glyphIndex < totalGlyphs else { return true }
        let caretLineRect = layoutManager.lineFragmentRect(
            forGlyphAt: glyphIndex,
            effectiveRange: nil
        )
        return abs(caretLineRect.minY - lastLineMinY) < 0.5
    }
}
