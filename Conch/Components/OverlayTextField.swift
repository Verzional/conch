import AppKit
import SwiftUI

/// Borderless single-line `NSTextField` subclass shared across Conch's text-input overlays
/// (Quick Switcher, Scrollback Search, and Reverse History Search).
///
/// Uses the window's shared field editor (zero extra persistent `NSTextView`, LP-002 safe),
/// disables smart quotes/autocorrect and macOS 14+ `NSTextInsertionIndicator.automaticModeOptions`,
/// and retains pending focus requests across `viewDidMoveToWindow()` so autofocus is never
/// dropped when SwiftUI invokes `makeNSView` before AppKit attaches the view to a window.
@MainActor
final class OverlayNSField: NSTextField {
    var onPerformKeyEquivalent: ((NSEvent) -> Bool)?

    private(set) var hasPendingFocusRequest = false
    private var pendingSelectAll = false
    private var pendingCaretToEnd = false

    func requestFocus(selectAll: Bool = false, caretToEnd: Bool = false) {
        hasPendingFocusRequest = true
        pendingSelectAll = selectAll
        pendingCaretToEnd = caretToEnd
        scheduleFocusAttempt()
    }

    func clearPendingFocus() {
        hasPendingFocusRequest = false
        pendingSelectAll = false
        pendingCaretToEnd = false
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil, hasPendingFocusRequest {
            scheduleFocusAttempt()
        }
    }

    private func scheduleFocusAttempt() {
        DispatchQueue.main.async { [weak self] in
            self?.attemptPendingFocusIfReady()
        }
    }

    @discardableResult
    func attemptPendingFocusIfReady() -> Bool {
        guard hasPendingFocusRequest else { return false }
        guard let window else {
            // Keep `hasPendingFocusRequest` armed so `viewDidMoveToWindow()` retries once mounted.
            return false
        }
        guard window.isVisible,
            window.isKeyWindow,
            window.attachedSheet == nil,
            NSApp.modalWindow == nil,
            !isHiddenOrHasHiddenAncestor
        else {
            clearPendingFocus()
            return false
        }

        let selectAll = pendingSelectAll
        let caretToEnd = pendingCaretToEnd
        clearPendingFocus()

        window.makeFirstResponder(self)
        if selectAll {
            selectText(nil)
        } else if caretToEnd, let editor = currentEditor() {
            let length = (stringValue as NSString).length
            editor.selectedRange = NSRange(location: length, length: 0)
        }
        if let editor = currentEditor() as? NSTextView {
            Self.configureFieldEditor(editor, insertionColor: textColor)
        }
        return true
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.type == .keyDown else {
            return super.performKeyEquivalent(with: event)
        }
        if let window,
            window.firstResponder === self || window.firstResponder === currentEditor(),
            let onPerformKeyEquivalent,
            onPerformKeyEquivalent(event)
        {
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    static func configureFieldEditor(_ editor: NSTextView, insertionColor: NSColor?) {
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
}

/// Reusable borderless single-line overlay text field backed by `OverlayNSField`.
@MainActor
struct OverlayTextField: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    var font: NSFont = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
    let textColor: NSColor
    let placeholderColor: NSColor
    var focusRequestID: UUID? = nil
    var selectAllOnFocus: Bool = false
    var caretToEndOnFocus: Bool = false
    var onMoveUp: (() -> Void)? = nil
    var onMoveDown: (() -> Void)? = nil
    var onSubmit: (() -> Void)? = nil
    var onShiftSubmit: (() -> Void)? = nil
    var onTab: (() -> Void)? = nil
    var onDismiss: (() -> Void)? = nil
    var onPerformKeyEquivalent: ((NSEvent) -> Bool)? = nil

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> OverlayNSField {
        let field = OverlayNSField(frame: .zero)
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.lineBreakMode = .byTruncatingHead
        field.usesSingleLineMode = true
        field.maximumNumberOfLines = 1
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.delegate = context.coordinator
        field.onPerformKeyEquivalent = { [weak coordinator = context.coordinator] event in
            coordinator?.parent.onPerformKeyEquivalent?(event) ?? false
        }
        applyAppearance(to: field, coordinator: context.coordinator)
        field.stringValue = text
        context.coordinator.lastFocusRequestID = focusRequestID
        if focusRequestID != nil {
            field.requestFocus(selectAll: selectAllOnFocus, caretToEnd: caretToEndOnFocus)
        }
        return field
    }

    func updateNSView(_ field: OverlayNSField, context: Context) {
        context.coordinator.parent = self
        applyAppearance(to: field, coordinator: context.coordinator)

        if field.stringValue != text {
            field.stringValue = text
        }

        if let focusRequestID, context.coordinator.lastFocusRequestID != focusRequestID {
            context.coordinator.lastFocusRequestID = focusRequestID
            field.requestFocus(selectAll: selectAllOnFocus, caretToEnd: caretToEndOnFocus)
        }
    }

    private func applyAppearance(to field: OverlayNSField, coordinator: Coordinator) {
        let fontChanged = coordinator.lastFont != font
        if fontChanged {
            coordinator.lastFont = font
            field.font = font
        }
        if coordinator.lastTextColor != textColor {
            coordinator.lastTextColor = textColor
            field.textColor = textColor
            if let editor = field.currentEditor() as? NSTextView {
                editor.insertionPointColor = textColor
            }
        }
        if fontChanged
            || coordinator.lastPlaceholderColor != placeholderColor
            || coordinator.lastPlaceholder != placeholder
        {
            coordinator.lastPlaceholderColor = placeholderColor
            coordinator.lastPlaceholder = placeholder
            let attributes: [NSAttributedString.Key: Any] = [
                .foregroundColor: placeholderColor,
                .font: font,
            ]
            field.placeholderAttributedString = NSAttributedString(
                string: placeholder,
                attributes: attributes
            )
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: OverlayTextField
        var lastFocusRequestID: UUID?
        var lastFont: NSFont?
        var lastTextColor: NSColor?
        var lastPlaceholderColor: NSColor?
        var lastPlaceholder: String?

        init(parent: OverlayTextField) {
            self.parent = parent
        }

        func controlTextDidBeginEditing(_ obj: Notification) {
            if let field = obj.object as? NSTextField,
                let editor = field.currentEditor() as? NSTextView
            {
                OverlayNSField.configureFieldEditor(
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
                guard let onMoveUp = parent.onMoveUp else { return false }
                onMoveUp()
                return true
            case #selector(NSResponder.moveDown(_:)):
                guard let onMoveDown = parent.onMoveDown else { return false }
                onMoveDown()
                return true
            case #selector(NSResponder.insertNewline(_:)):
                let isShiftHeld =
                    NSApp.currentEvent?.modifierFlags.contains(.shift) == true
                    || NSEvent.modifierFlags.contains(.shift)
                if isShiftHeld, let onShiftSubmit = parent.onShiftSubmit {
                    onShiftSubmit()
                    return true
                }
                guard let onSubmit = parent.onSubmit else { return false }
                onSubmit()
                return true
            case #selector(NSResponder.insertTab(_:)),
                #selector(NSResponder.insertTabIgnoringFieldEditor(_:)):
                guard let onTab = parent.onTab else { return false }
                onTab()
                return true
            case #selector(NSResponder.cancelOperation(_:)):
                guard let onDismiss = parent.onDismiss else { return false }
                onDismiss()
                return true
            default:
                return false
            }
        }
    }
}
