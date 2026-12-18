import AppKit
import SwiftUI

/// Scope filter for `⌃R` reverse fuzzy command history search.
nonisolated enum HistorySearchScope: String, Equatable, Sendable {
    case all
    case workspace
}

/// Ranked command history candidate returned by `CompletionEngine.searchHistory`.
nonisolated struct HistorySearchResult: Identifiable, Equatable, Sendable {
    var id: String { command }
    let command: String
    let isCurrentWorkspace: Bool
    let score: Int
}

/// Pure state machine for the `⌃R` reverse fuzzy history search popover.
nonisolated struct HistorySearchState: Equatable, Sendable {
    private(set) var isOpen: Bool = false
    private(set) var query: String = ""
    private(set) var scope: HistorySearchScope = .all
    private(set) var savedDraft: String = ""
    private(set) var results: [HistorySearchResult] = []
    private(set) var selectedIndex: Int = 0

    var selectedResult: HistorySearchResult? {
        guard results.indices.contains(selectedIndex) else { return nil }
        return results[selectedIndex]
    }

    mutating func open(currentDraft: String) {
        isOpen = true
        savedDraft = currentDraft
        scope = .all
        results = []
        selectedIndex = 0

        let trimmed = currentDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty && !currentDraft.contains("\n") && !currentDraft.contains("\r") {
            query = trimmed
        } else {
            query = ""
        }
    }

    mutating func updateQuery(_ rawQuery: String) {
        let sanitized = rawQuery
            .replacingOccurrences(of: "\r\n", with: "")
            .replacingOccurrences(of: "\r", with: "")
            .replacingOccurrences(of: "\n", with: "")
        guard sanitized != query else { return }
        query = sanitized
        selectedIndex = 0
    }

    mutating func setScope(_ newScope: HistorySearchScope) {
        guard scope != newScope else { return }
        scope = newScope
        selectedIndex = 0
    }

    mutating func applyResults(_ newResults: [HistorySearchResult]) {
        results = newResults
        if newResults.isEmpty {
            selectedIndex = 0
        } else {
            selectedIndex = min(selectedIndex, newResults.count - 1)
        }
    }

    mutating func moveUp() {
        guard !results.isEmpty else { return }
        selectedIndex = (selectedIndex - 1 + results.count) % results.count
    }

    mutating func moveDown() {
        guard !results.isEmpty else { return }
        selectedIndex = (selectedIndex + 1) % results.count
    }

    mutating func stepNext() {
        moveDown()
    }

    mutating func close() {
        isOpen = false
        query = ""
        savedDraft = ""
        results = []
        selectedIndex = 0
    }
}

/// Focus request token for `HistorySearchPopoverView` distinguishing initial open (select all)
/// from in-place scope toggles (preserve query and place caret at end).
nonisolated struct HistorySearchFocusRequest: Equatable, Sendable {
    let id: UUID
    let selectAll: Bool

    init(id: UUID = UUID(), selectAll: Bool) {
        self.id = id
        self.selectAll = selectAll
    }
}

/// Upward-anchored calm monochrome reverse fuzzy history search popover rendered
/// directly above `TerminalInputBar` with zero PTY reflow (`SIGWINCH`).
@MainActor
struct HistorySearchPopoverView: View {
    @Binding var query: String
    let scope: HistorySearchScope
    let results: [HistorySearchResult]
    let selectedIndex: Int
    let font: Font
    let focusRequest: HistorySearchFocusRequest
    let onScopeChange: (HistorySearchScope) -> Void
    let onMoveUp: () -> Void
    let onMoveDown: () -> Void
    let onStepNext: () -> Void
    let onAccept: (HistorySearchResult) -> Void
    let onAcceptSelected: () -> Void
    let onCancel: () -> Void

    @State private var hoveredID: String?
    @State private var hoveredScope: HistorySearchScope?
    @Namespace private var scopeNamespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.conchPalette) private var palette

    private static let rowHeight: CGFloat = 28
    private static let maxVisibleRows: Int = 7
    private static let emptyStateHeight: CGFloat = 44
    private static let containerPadding: CGFloat = 4

    private var listHeight: CGFloat {
        guard !results.isEmpty else { return Self.emptyStateHeight }
        let visibleCount = min(results.count, Self.maxVisibleRows)
        return CGFloat(visibleCount) * Self.rowHeight
    }

    var body: some View {
        VStack(spacing: 0) {
            headerRow
                .padding(.horizontal, 10)
                .frame(height: 34)

            palette.hairline
                .frame(height: 1)

            if results.isEmpty {
                Text("No matching commands")
                    .font(.system(size: 11.5, weight: .regular))
                    .foregroundStyle(palette.textMuted)
                    .frame(maxWidth: .infinity)
                    .frame(height: Self.emptyStateHeight)
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.vertical) {
                        LazyVStack(spacing: 0) {
                            ForEach(Array(results.enumerated()), id: \.element.id) {
                                index, result in
                                row(for: result, index: index)
                                    .id(result.id)
                            }
                        }
                    }
                    .scrollIndicators(.never)
                    .frame(height: listHeight)
                    .onChange(of: selectedIndex) { _, newIndex in
                        guard results.indices.contains(newIndex) else { return }
                        proxy.scrollTo(results[newIndex].id, anchor: .center)
                    }
                }
                .padding(Self.containerPadding)
            }
        }
        .frame(maxWidth: 520, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(palette.elevated)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(palette.hairlineElevated, lineWidth: 1)
        )
        .shadow(color: .black.opacity(palette.popoverShadowOpacity), radius: 12, y: 4)
        .contentShape(Rectangle())
    }

    private var headerRow: some View {
        HStack(spacing: 7) {
            Image(systemName: "clock.arrow.circlepath")
                .font(.system(size: 11.5, weight: .regular))
                .foregroundStyle(palette.textMuted)

            HistorySearchTextField(
                text: $query,
                placeholder: "Search history…",
                textColor: NSColor(palette.textPrimary),
                placeholderColor: NSColor(palette.textMuted),
                focusRequest: focusRequest,
                onMoveUp: onMoveUp,
                onMoveDown: onMoveDown,
                onStepNext: onStepNext,
                onAccept: onAcceptSelected,
                onCancel: onCancel
            )
            .frame(maxWidth: .infinity)
            .frame(height: 18)

            if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !results.isEmpty {
                Text("\(results.count)")
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(palette.textMuted)
                    .lineLimit(1)
                    .fixedSize()
            }

            scopeToggle
        }
    }

    private var scopeToggle: some View {
        HStack(spacing: 2) {
            scopeButton(title: "All", target: .all)
            scopeButton(title: "Workspace", target: .workspace)
        }
        .animation(reduceMotion ? nil : ConchTheme.tabAnimation, value: scope)
    }

    private func scopeButton(title: String, target: HistorySearchScope) -> some View {
        let isSelected = (scope == target)
        let isHovered = (hoveredScope == target)
        return Button {
            onScopeChange(target)
        } label: {
            Text(title)
                .font(.system(size: 10.5, weight: isSelected ? .medium : .regular))
                .foregroundStyle(isSelected ? palette.textPrimary : palette.textSecondary)
                .padding(.horizontal, 7)
                .frame(height: 20)
                .background {
                    if isSelected {
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(palette.activeRow)
                            .overlay(
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .strokeBorder(palette.hairlineElevated, lineWidth: 1)
                            )
                            .matchedGeometryEffect(id: "historyScopePill", in: scopeNamespace)
                    } else if isHovered {
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(palette.hoverRow)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            if hovering {
                hoveredScope = target
            } else if hoveredScope == target {
                hoveredScope = nil
            }
        }
    }

    private func row(for result: HistorySearchResult, index: Int) -> some View {
        let isSelected = index == selectedIndex
        let isHovered = hoveredID == result.id

        return HStack(spacing: 8) {
            Text(result.command)
                .font(font)
                .foregroundStyle(isSelected ? palette.textPrimary : palette.textSecondary)
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 8)

            if scope == .all && result.isCurrentWorkspace {
                Text("Workspace")
                    .font(.system(size: 10.5, weight: .regular))
                    .foregroundStyle(palette.textMuted)
                    .lineLimit(1)
                    .fixedSize()
            }

            Text("↵")
                .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                .foregroundStyle(palette.textMuted)
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(
                    RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                        .fill(palette.hoverRow)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                        .strokeBorder(palette.hairline, lineWidth: 1)
                )
                .frame(width: 20, alignment: .trailing)
                .opacity(isSelected ? 1 : 0)
        }
        .padding(.horizontal, 8)
        .frame(height: Self.rowHeight)
        .background(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(
                    isSelected
                        ? palette.activeRow
                        : (isHovered ? palette.hoverRow : .clear)
                )
        )
        .contentShape(Rectangle())
        .onHover { hovering in
            if hovering {
                hoveredID = result.id
            } else if hoveredID == result.id {
                hoveredID = nil
            }
        }
        .onTapGesture {
            onAccept(result)
        }
    }
}

/// Borderless single-line `NSTextField` using the window's shared field editor (no extra
/// persistent `NSTextView`, LP-002 safe) with `↑`/`↓`, `⌃R`, `Enter`/`Tab`, and `Esc`/`⌃G`/`⌃C`.
@MainActor
private struct HistorySearchTextField: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    let textColor: NSColor
    let placeholderColor: NSColor
    let focusRequest: HistorySearchFocusRequest
    let onMoveUp: () -> Void
    let onMoveDown: () -> Void
    let onStepNext: () -> Void
    let onAccept: () -> Void
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> HistorySearchNSField {
        let field = HistorySearchNSField(frame: .zero)
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.lineBreakMode = .byTruncatingHead
        field.usesSingleLineMode = true
        field.maximumNumberOfLines = 1
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        field.delegate = context.coordinator
        field.onStepNext = { [weak coordinator = context.coordinator] in
            coordinator?.parent.onStepNext()
        }
        field.onCancel = { [weak coordinator = context.coordinator] in
            coordinator?.parent.onCancel()
        }
        applyAppearance(to: field, coordinator: context.coordinator)
        field.stringValue = text
        context.coordinator.lastFocusRequestID = focusRequest.id
        scheduleFocus(field, selectAll: focusRequest.selectAll)
        return field
    }

    func updateNSView(_ field: HistorySearchNSField, context: Context) {
        context.coordinator.parent = self
        applyAppearance(to: field, coordinator: context.coordinator)

        if field.stringValue != text {
            field.stringValue = text
        }

        if context.coordinator.lastFocusRequestID != focusRequest.id {
            context.coordinator.lastFocusRequestID = focusRequest.id
            scheduleFocus(field, selectAll: focusRequest.selectAll)
        }
    }

    private func applyAppearance(to field: NSTextField, coordinator: Coordinator) {
        if coordinator.lastTextColor != textColor {
            coordinator.lastTextColor = textColor
            field.textColor = textColor
            if let editor = field.currentEditor() as? NSTextView {
                editor.insertionPointColor = textColor
            }
        }
        if coordinator.lastPlaceholderColor != placeholderColor
            || coordinator.lastPlaceholder != placeholder
        {
            coordinator.lastPlaceholderColor = placeholderColor
            coordinator.lastPlaceholder = placeholder
            let attributes: [NSAttributedString.Key: Any] = [
                .foregroundColor: placeholderColor,
                .font: NSFont.monospacedSystemFont(ofSize: 12, weight: .regular),
            ]
            field.placeholderAttributedString = NSAttributedString(
                string: placeholder,
                attributes: attributes
            )
        }
    }

    private func scheduleFocus(_ field: NSTextField, selectAll: Bool) {
        DispatchQueue.main.async { [weak field] in
            guard let field,
                let window = field.window,
                window.isVisible,
                window.isKeyWindow,
                window.attachedSheet == nil,
                NSApp.modalWindow == nil
            else {
                return
            }
            window.makeFirstResponder(field)
            if selectAll {
                field.selectText(nil)
            } else if let editor = field.currentEditor() {
                let length = (field.stringValue as NSString).length
                editor.selectedRange = NSRange(location: length, length: 0)
            }
            if let editor = field.currentEditor() as? NSTextView {
                Self.configureFieldEditor(editor, insertionColor: field.textColor)
            }
        }
    }

    fileprivate static func configureFieldEditor(_ editor: NSTextView, insertionColor: NSColor?) {
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.isAutomaticSpellingCorrectionEnabled = false
        editor.isContinuousSpellCheckingEnabled = false
        editor.isGrammarCheckingEnabled = false
        if let insertionColor {
            editor.insertionPointColor = insertionColor
        }
        if #available(macOS 14.0, *) {
            for subview in editor.subviews {
                if let indicator = subview as? NSTextInsertionIndicator,
                    !indicator.automaticModeOptions.isEmpty
                {
                    indicator.automaticModeOptions = []
                }
            }
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: HistorySearchTextField
        var lastFocusRequestID: UUID?
        var lastTextColor: NSColor?
        var lastPlaceholderColor: NSColor?
        var lastPlaceholder: String?

        init(parent: HistorySearchTextField) {
            self.parent = parent
        }

        func controlTextDidBeginEditing(_ obj: Notification) {
            if let field = obj.object as? NSTextField,
                let editor = field.currentEditor() as? NSTextView
            {
                HistorySearchTextField.configureFieldEditor(
                    editor,
                    insertionColor: field.textColor
                )
            }
        }

        func controlTextDidChange(_ obj: Notification) {
            guard let field = obj.object as? NSTextField else { return }
            let value = field.stringValue
            if parent.text != value {
                parent.text = value
            }
        }

        func control(
            _ control: NSControl,
            textView: NSTextView,
            doCommandBy commandSelector: Selector
        ) -> Bool {
            switch commandSelector {
            case #selector(NSResponder.moveUp(_:)):
                parent.onMoveUp()
                return true
            case #selector(NSResponder.moveDown(_:)):
                parent.onMoveDown()
                return true
            case #selector(NSResponder.insertNewline(_:)),
                #selector(NSResponder.insertTab(_:)),
                #selector(NSResponder.insertTabIgnoringFieldEditor(_:)):
                parent.onAccept()
                return true
            case #selector(NSResponder.cancelOperation(_:)):
                parent.onCancel()
                return true
            default:
                return false
            }
        }
    }
}

@MainActor
private final class HistorySearchNSField: NSTextField {
    var onStepNext: (() -> Void)?
    var onCancel: (() -> Void)?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.type == .keyDown else {
            return super.performKeyEquivalent(with: event)
        }
        guard let window,
            window.firstResponder === self || window.firstResponder === currentEditor()
        else {
            return super.performKeyEquivalent(with: event)
        }

        let flags = event.modifierFlags.intersection([.command, .option, .shift, .control])
        if flags == .control, let chars = event.charactersIgnoringModifiers?.lowercased() {
            switch chars {
            case "r":
                onStepNext?()
                return true
            case "g", "c":
                onCancel?()
                return true
            default:
                break
            }
        }

        return super.performKeyEquivalent(with: event)
    }
}
