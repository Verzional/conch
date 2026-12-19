import AppKit
import SwiftUI

/// Visual search navigation direction mapped onto Ghostty's bottom-to-top match ordering
/// (`navigate_search:previous` moves down toward newer output; `navigate_search:next` moves up
/// toward older scrollback).
nonisolated enum TerminalSearchDirection: Equatable, Sendable {
    case down
    case up

    var ghosttyBindingAction: String {
        switch self {
        case .down: "navigate_search:previous"
        case .up: "navigate_search:next"
        }
    }
}

/// Pure state and counter formatting for scrollback search (`⌘F` / `⌘G` / `⌘⇧G`).
///
/// Ghostty reports `selectedMatchIndex` as a 0-based index (`0` for the first match, `nil` when
/// unknown or none selected). The formatted counter presents 1-based human coordinates (`3 / 14`).
nonisolated struct TerminalSearchState: Equatable, Sendable {
    var query: String = ""
    var totalMatches: Int?
    var selectedMatchIndex: Int?

    var hasQuery: Bool {
        !query.isEmpty
    }

    var isNoMatch: Bool {
        hasQuery && totalMatches == 0
    }

    var hasNavigableMatches: Bool {
        hasQuery && totalMatches != 0
    }

    var counterLabel: String? {
        guard hasQuery, let total = totalMatches else { return nil }
        if total == 0 {
            return "0 / 0"
        }
        if let selected = selectedMatchIndex {
            let oneBased = min(total, max(1, selected + 1))
            return "\(oneBased) / \(total)"
        }
        return "- / \(total)"
    }

    mutating func updateQuery(_ rawQuery: String) {
        let sanitized = rawQuery
            .replacingOccurrences(of: "\r\n", with: "")
            .replacingOccurrences(of: "\r", with: "")
            .replacingOccurrences(of: "\n", with: "")
        guard sanitized != query else { return }
        query = sanitized
        totalMatches = nil
        selectedMatchIndex = nil
    }

    mutating func applyTotal(_ total: Int?) {
        guard hasQuery else {
            totalMatches = nil
            selectedMatchIndex = nil
            return
        }
        let normalized = total.map { max(0, $0) }
        totalMatches = normalized
        if normalized == 0 {
            selectedMatchIndex = nil
        }
    }

    mutating func applySelected(_ selected: Int?) {
        guard hasQuery else {
            selectedMatchIndex = nil
            return
        }
        selectedMatchIndex = selected.map { max(0, $0) }
    }

    mutating func reset() {
        query = ""
        totalMatches = nil
        selectedMatchIndex = nil
    }
}

/// Compact floating top-right scrollback search pill mounted over `TerminalSurfaceView`
/// with zero terminal reflow (`SIGWINCH`).
@MainActor
struct TerminalSearchBar: View {
    @Binding var query: String
    let counterLabel: String?
    let isNoMatch: Bool
    let canNavigate: Bool
    let focusRequestID: UUID
    let onPrevious: () -> Void
    let onNext: () -> Void
    let onDismiss: () -> Void

    @Environment(\.conchPalette) private var palette

    private static let barWidth: CGFloat = 296
    private static let barHeight: CGFloat = 32

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11.5, weight: .regular))
                .foregroundStyle(palette.textMuted)

            TerminalSearchTextField(
                text: $query,
                placeholder: "Find…",
                textColor: NSColor(palette.textPrimary),
                placeholderColor: NSColor(palette.textMuted),
                focusRequestID: focusRequestID,
                onPrevious: onPrevious,
                onNext: onNext,
                onDismiss: onDismiss
            )
            .frame(maxWidth: .infinity)
            .frame(height: 18)

            if let counterLabel {
                Text(counterLabel)
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(isNoMatch ? palette.errorRose : palette.textMuted)
                    .lineLimit(1)
                    .fixedSize()
            }

            palette.hairline
                .frame(width: 1, height: 12)
                .padding(.horizontal, 1)

            HStack(spacing: 2) {
                SearchPillButton(
                    symbol: "chevron.up",
                    label: "Previous Match",
                    help: "Previous Match (⌘⇧G)",
                    isDisabled: !canNavigate,
                    action: onPrevious
                )

                SearchPillButton(
                    symbol: "chevron.down",
                    label: "Next Match",
                    help: "Next Match (⌘G)",
                    isDisabled: !canNavigate,
                    action: onNext
                )

                SearchPillButton(
                    symbol: "xmark",
                    label: "Close Search",
                    help: "Close Search (Esc)",
                    isDisabled: false,
                    action: onDismiss
                )
            }
        }
        .padding(.leading, 9)
        .padding(.trailing, 5)
        .frame(width: Self.barWidth, height: Self.barHeight)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(palette.sidebar)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(palette.hairlineElevated, lineWidth: 1)
        )
        .shadow(color: .black.opacity(palette.popoverShadowOpacity), radius: 10, y: 3)
        .contentShape(Rectangle())
    }
}

@MainActor
private struct SearchPillButton: View {
    let symbol: String
    let label: String
    let help: String
    let isDisabled: Bool
    let action: () -> Void

    @State private var isHovered = false
    @Environment(\.conchPalette) private var palette

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(
                    isHovered && !isDisabled ? palette.textPrimary : palette.textSecondary
                )
                .frame(width: 22, height: 22)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(isHovered && !isDisabled ? palette.hoverRow : .clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.35 : 1)
        .help(help)
        .accessibilityLabel(label)
        .onHover { isHovered = $0 }
    }
}

/// Borderless single-line `NSTextField` using the window's shared field editor (no extra
/// persistent `NSTextView`, LP-002 safe) with `Return` / `Shift+Return` / `Esc` / select-all
/// re-focus support and smart quotes/autocorrect disabled.
@MainActor
private struct TerminalSearchTextField: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    let textColor: NSColor
    let placeholderColor: NSColor
    let focusRequestID: UUID
    let onPrevious: () -> Void
    let onNext: () -> Void
    let onDismiss: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField(frame: .zero)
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
        applyAppearance(to: field, coordinator: context.coordinator)
        field.stringValue = text
        context.coordinator.lastFocusRequestID = focusRequestID
        scheduleFocusAndSelect(field)
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.parent = self
        applyAppearance(to: field, coordinator: context.coordinator)

        if field.stringValue != text {
            field.stringValue = text
        }

        if context.coordinator.lastFocusRequestID != focusRequestID {
            context.coordinator.lastFocusRequestID = focusRequestID
            scheduleFocusAndSelect(field)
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

    private func scheduleFocusAndSelect(_ field: NSTextField) {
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
            field.selectText(nil)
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
        var parent: TerminalSearchTextField
        var lastFocusRequestID: UUID?
        var lastTextColor: NSColor?
        var lastPlaceholderColor: NSColor?
        var lastPlaceholder: String?

        init(parent: TerminalSearchTextField) {
            self.parent = parent
        }

        func controlTextDidBeginEditing(_ obj: Notification) {
            if let field = obj.object as? NSTextField,
                let editor = field.currentEditor() as? NSTextView
            {
                TerminalSearchTextField.configureFieldEditor(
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
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                let isShiftHeld =
                    NSApp.currentEvent?.modifierFlags.contains(.shift) == true
                    || NSEvent.modifierFlags.contains(.shift)
                if isShiftHeld {
                    parent.onPrevious()
                } else {
                    parent.onNext()
                }
                return true
            }
            if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                parent.onDismiss()
                return true
            }
            return false
        }
    }
}
