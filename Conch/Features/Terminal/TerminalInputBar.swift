import AppKit
import SwiftUI

/// Bounded per-tab command history ring with draft preservation during ↑/↓ navigation.
nonisolated struct CommandHistoryRing: Equatable, Sendable {
    let capacity: Int
    private(set) var entries: [String] = []
    private(set) var cursor: Int?
    private var stashedDraft: String = ""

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

    private(set) var phase: Phase = .idle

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

    private static let wrapperCommands: Set<String> = [
        "sudo", "env", "command", "builtin", "exec", "time", "nohup",
    ]

    static func shouldShowBar(
        tabKind: TerminalTab.Kind,
        isCommandHidden: Bool,
        isMouseCaptured: Bool
    ) -> Bool {
        tabKind == .shell && !isCommandHidden && !isMouseCaptured
    }

    static func shouldFocusBar(
        isActive: Bool,
        isOverlayActive: Bool,
        isBarVisible: Bool,
        isManualPTYFocus: Bool
    ) -> Bool {
        isActive && !isOverlayActive && isBarVisible && !isManualPTYFocus
    }

    static func isInteractiveCommand(_ rawCommand: String) -> Bool {
        let tokens = rawCommand
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: \.isWhitespace)
            .map(String.init)
        guard !tokens.isEmpty else { return false }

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
            return interactiveCommands.contains(base)
        }
        return false
    }

    static func displayFolderName(
        liveWorkingDirectory: String?,
        fallbackWorkingDirectory: URL,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> String {
        let resolvedURL: URL
        if let raw = liveWorkingDirectory?.trimmingCharacters(in: .whitespacesAndNewlines),
            !raw.isEmpty
        {
            if raw.lowercased().hasPrefix("file://"), let url = URL(string: raw), url.isFileURL {
                resolvedURL = url.standardizedFileURL
            } else {
                resolvedURL = URL(fileURLWithPath: raw, isDirectory: true).standardizedFileURL
            }
        } else {
            resolvedURL = fallbackWorkingDirectory.standardizedFileURL
        }

        if resolvedURL.path == homeDirectory.standardizedFileURL.path {
            return "~"
        }
        let component = resolvedURL.lastPathComponent
        return component.isEmpty ? "/" : component
    }
}

@MainActor
struct TerminalInputBar: View {
    let folderName: String
    let config: ConchConfig
    @Binding var draft: String
    @Binding var history: CommandHistoryRing
    @Binding var isFocused: Bool
    let onSubmit: (String) -> Void
    let onDropFocusToPTY: () -> Void
    let onForwardCtrlC: () -> Void

    private var resolvedNSFont: NSFont {
        TerminalConfigAdapter.monospacedNSFont(for: config)
    }

    private var prefixFont: Font {
        Font(resolvedNSFont)
    }

    var body: some View {
        VStack(spacing: 0) {
            ConchTheme.hairline.frame(height: 1)

            HStack(alignment: .center, spacing: 8) {
                HStack(alignment: .center, spacing: 6) {
                    Text(folderName)
                        .font(prefixFont)
                        .foregroundStyle(ConchTheme.textMuted)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Text("›")
                        .font(prefixFont)
                        .foregroundStyle(ConchTheme.textSecondary)
                }
                .fixedSize(horizontal: true, vertical: false)

                TerminalCommandField(
                    text: $draft,
                    font: resolvedNSFont,
                    isFocused: $isFocused,
                    onUserEdit: { history.resetNavigation() },
                    onSubmit: submitCurrentDraft,
                    onHistoryUp: { history.navigateUp(currentDraft: draft) },
                    onHistoryDown: { history.navigateDown() },
                    onEscape: handleEscape,
                    onCtrlC: handleCtrlC
                )
            }
            .padding(.horizontal, TerminalConfigAdapter.windowPaddingX)
            .frame(height: 44)
            .background(ConchTheme.sidebar)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            isFocused = true
        }
    }

    private func submitCurrentDraft() {
        let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            onSubmit("")
            return
        }
        history.append(trimmed)
        draft = ""
        onSubmit(trimmed)
    }

    private func handleEscape() {
        if draft.isEmpty {
            onDropFocusToPTY()
        } else {
            draft = ""
            history.resetNavigation()
        }
    }

    private func handleCtrlC() {
        if draft.isEmpty {
            onForwardCtrlC()
        } else {
            draft = ""
            history.resetNavigation()
        }
    }
}

/// AppKit-backed single-line command input field so monospaced font resolution (`SF Mono`,
/// `JetBrains Mono`, `Menlo`), field-editor `typingAttributes`, `insertionPointColor`, and
/// live Settings font updates never fall back to proportional SF Pro.
@MainActor
private struct TerminalCommandField: NSViewRepresentable {
    @Binding var text: String
    let font: NSFont
    @Binding var isFocused: Bool
    let onUserEdit: () -> Void
    let onSubmit: () -> Void
    let onHistoryUp: () -> String?
    let onHistoryDown: () -> String?
    let onEscape: () -> Void
    let onCtrlC: () -> Void

    private static let textColor = NSColor(white: 1.0, alpha: 0.92)

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> CommandInputTextField {
        let field = CommandInputTextField()
        field.delegate = context.coordinator
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.backgroundColor = .clear
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.lineBreakMode = .byTruncatingHead
        field.allowsEditingTextAttributes = false
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.setAccessibilityLabel("Terminal command input")

        field.font = font
        field.textColor = Self.textColor
        field.stringValue = text
        field.wantsFocus = isFocused
        field.onCtrlC = { [weak coordinator = context.coordinator] in
            coordinator?.parent.onCtrlC()
        }
        return field
    }

    func updateNSView(_ field: CommandInputTextField, context: Context) {
        context.coordinator.parent = self
        field.wantsFocus = isFocused
        field.onCtrlC = { [weak coordinator = context.coordinator] in
            coordinator?.parent.onCtrlC()
        }

        if field.stringValue != text {
            context.coordinator.isProgrammaticUpdate = true
            field.stringValue = text
            context.coordinator.isProgrammaticUpdate = false
            if let editor = field.currentEditor() as? NSTextView {
                let end = NSRange(location: text.utf16.count, length: 0)
                editor.selectedRange = end
            }
        }

        if field.font != font {
            field.font = font
            field.invalidateIntrinsicContentSize()
        }
        field.textColor = Self.textColor
        applyFieldEditorStyling(on: field, font: font)

        if isFocused {
            field.requestFocusIfNeeded()
        } else if let editor = field.currentEditor(),
            let window = field.window,
            window.firstResponder === editor || window.firstResponder === field
        {
            DispatchQueue.main.async {
                guard !field.wantsFocus, let currentWindow = field.window else { return }
                if currentWindow.firstResponder === field.currentEditor()
                    || currentWindow.firstResponder === field
                {
                    currentWindow.makeFirstResponder(nil)
                }
            }
        }
    }

    private func applyFieldEditorStyling(on field: NSTextField, font: NSFont) {
        guard let editor = field.currentEditor() as? NSTextView else { return }
        editor.textContainerInset = .zero
        editor.textContainer?.lineFragmentPadding = 0
        editor.font = font
        editor.textColor = Self.textColor
        editor.insertionPointColor = Self.textColor
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: Self.textColor,
        ]
        editor.typingAttributes = attributes
        if let storage = editor.textStorage, storage.length > 0 {
            storage.addAttributes(attributes, range: NSRange(location: 0, length: storage.length))
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: TerminalCommandField
        var isProgrammaticUpdate = false

        init(parent: TerminalCommandField) {
            self.parent = parent
        }

        func controlTextDidBeginEditing(_ obj: Notification) {
            if let field = obj.object as? NSTextField {
                parent.applyFieldEditorStyling(on: field, font: parent.font)
            }
            if !parent.isFocused {
                DispatchQueue.main.async { [weak self] in
                    self?.parent.isFocused = true
                }
            }
        }

        func controlTextDidEndEditing(_ obj: Notification) {
            if parent.isFocused {
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    if let field = obj.object as? NSTextField, field.currentEditor() == nil {
                        self.parent.isFocused = false
                    }
                }
            }
        }

        func controlTextDidChange(_ obj: Notification) {
            guard !isProgrammaticUpdate, let field = obj.object as? NSTextField else { return }
            parent.applyFieldEditorStyling(on: field, font: parent.font)
            let updated = field.stringValue
            if parent.text != updated {
                parent.text = updated
            }
            parent.onUserEdit()
        }

        func control(
            _ control: NSControl,
            textView: NSTextView,
            doCommandBy commandSelector: Selector
        ) -> Bool {
            switch commandSelector {
            case #selector(NSResponder.insertNewline(_:)),
                #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)):
                parent.onSubmit()
                return true

            case #selector(NSResponder.moveUp(_:)):
                if let entry = parent.onHistoryUp() {
                    applyHistory(entry, to: control, textView: textView)
                }
                return true

            case #selector(NSResponder.moveDown(_:)):
                if let entry = parent.onHistoryDown() {
                    applyHistory(entry, to: control, textView: textView)
                }
                return true

            case #selector(NSResponder.cancelOperation(_:)):
                parent.onEscape()
                return true

            default:
                return false
            }
        }

        private func applyHistory(_ entry: String, to control: NSControl, textView: NSTextView) {
            isProgrammaticUpdate = true
            parent.text = entry
            if let field = control as? NSTextField {
                field.stringValue = entry
                parent.applyFieldEditorStyling(on: field, font: parent.font)
            }
            textView.string = entry
            textView.selectedRange = NSRange(location: entry.utf16.count, length: 0)
            isProgrammaticUpdate = false
        }
    }
}

@MainActor
private final class CommandInputTextField: NSTextField {
    var wantsFocus = false
    var onCtrlC: (() -> Void)?

    override var intrinsicContentSize: NSSize {
        let lineHeight: CGFloat
        if let font {
            lineHeight = ceil(font.ascender - font.descender + font.leading)
        } else {
            lineHeight = ceil(super.intrinsicContentSize.height)
        }
        return NSSize(width: NSView.noIntrinsicMetric, height: lineHeight)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if wantsFocus {
            requestFocusIfNeeded()
        }
    }

    func requestFocusIfNeeded() {
        guard wantsFocus, let window else { return }
        if currentEditor() != nil && window.firstResponder === currentEditor() {
            return
        }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.wantsFocus, let currentWindow = self.window else { return }
            guard currentWindow.firstResponder !== self.currentEditor() else { return }
            currentWindow.makeFirstResponder(self)
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags == .control,
            event.charactersIgnoringModifiers?.lowercased() == "c",
            currentEditor() != nil
        {
            onCtrlC?()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}
