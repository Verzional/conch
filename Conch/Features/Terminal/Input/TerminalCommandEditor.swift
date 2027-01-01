import AppKit
import QuartzCore
import SwiftUI

// MARK: - Input Focus Proxy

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

    func focusAndPaste() {
        guard let textView, textView.canAttemptFocus else { return }
        textView.setWantsFocus(true)
        if let window = textView.window, window.firstResponder !== textView {
            _ = window.makeFirstResponder(textView)
        }
        textView.paste(nil)
    }
}

// MARK: - Terminal Command Editor

/// AppKit-backed scrollable multi-line command editor (`NSScrollView` + `NSTextView`) that
/// preserves exact monospaced font resolution, disables macOS smart substitutions, supports
/// `<<EOF` heredocs and soft-wrapped scrolling up to 8 visible lines, and integrates with
/// autocomplete and command history.
@MainActor
struct TerminalCommandEditor: NSViewRepresentable {
    @Binding var text: String
    let font: NSFont
    let textColor: NSColor
    var keybindings: KeybindingMap = .default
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
        textView.keybindings = keybindings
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
        textView.keybindings = keybindings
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

    // MARK: Styling & Callback Wiring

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

    // MARK: Coordinator

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: TerminalCommandEditor
        fileprivate weak var textView: CommandInputTextView?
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

// MARK: - Non-Animating Command Scroll View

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

// MARK: - Command Input Text View

@MainActor
private final class CommandInputTextView: NSTextView {
    private(set) var wantsFocus = false
    private var focusRequestGeneration: Int = 0
    private var failedFocusAttemptGeneration: Int = -1
    private var hasPendingFocusRequest = false
    private var hasPendingLayoutNotification = false
    var keybindings: KeybindingMap = .default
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

    // MARK: Focus & Insertion Indicator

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

    // MARK: Frame & Clipboard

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

    // MARK: Keyboard Handling

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.type == .keyDown else { return super.performKeyEquivalent(with: event) }

        // Never swallow host menu-bar or system shortcuts (⌘T, ⌘W, ⌘N, ⌘⇧W, ⌘D, ⌘⇧D, ⌘[, ⌘], ⌘⇧[, ⌘⇧], ⌘⌥←/→/↑/↓, ⌘⇧↩, ⌘⌃=, ⌘O, ⌘P, ⌘K, ⌘+, ⌘-, ⌘0, ⌘F, ⌘G, ⌘⇧G, ⌘1–9, ⌃⇧1–9, ⌃⇧↑/↓, ⌘B, ⌘⇧U, ⌘⇧C, ⌘,, ⌘⇧,, ⌘Q).
        if TerminalHostShortcuts.isHostShortcut(
            charactersIgnoringModifiers: event.charactersIgnoringModifiers,
            keyCode: event.keyCode,
            modifierFlags: event.modifierFlags,
            keybindings: keybindings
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

    // MARK: Visual Line Detection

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
            lastLineMinY =
                layoutManager.lineFragmentRect(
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
