import AppKit
import CoreGraphics
import GhosttyTerminal
import QuartzCore

// MARK: - Host Shortcut Classification

/// Pure classification of key chords that Conch's menu bar owns and the terminal must not swallow.
nonisolated enum TerminalHostShortcuts {
    private static let commandCharacters: Set<String> = [
        "t", "w", "n", "k", "p", "b", "o", "f", "g", "d", "[", "]", "/", "q", "h", "m", ",",
        "=", "+", "-", "0", "1", "2", "3", "4", "5", "6", "7", "8", "9",
    ]
    private static let digitCharacters: Set<String> = [
        "1", "2", "3", "4", "5", "6", "7", "8", "9",
    ]
    /// Hardware key codes for ANSI digits 1–9 (fallback when Shift translates characters to !@#$%^&*().)
    private static let digitKeyCodes: Set<UInt16> = [18, 19, 20, 21, 23, 22, 26, 28, 25]
    /// Hardware key codes for Left, Right, Down, and Up arrows.
    private static let arrowKeyCodes: Set<UInt16> = [123, 124, 125, 126]
    /// Hardware key codes for Down and Up arrows (⌃⇧↑/↓ workspace switching).
    private static let verticalArrowKeyCodes: Set<UInt16> = [125, 126]
    /// Hardware key codes for `[`/`{` (33) and `]`/`}` (30) (⌘⇧[/] tab switching).
    private static let bracketKeyCodes: Set<UInt16> = [33, 30]
    /// Hardware key code for ANSI `=` / `+` (⌘=, ⌘+, ⌘⌃=).
    private static let plusEqualsKeyCode: UInt16 = 24
    /// Hardware key code for ANSI `-` / `_` (⌘-).
    private static let minusKeyCode: UInt16 = 27
    /// Hardware key code for ANSI `0` / `)` (⌘0).
    private static let zeroKeyCode: UInt16 = 29
    /// Hardware key codes for ANSI Return (36) and Numpad Enter (76) (`⌘⇧↩` split zoom).
    private static let returnKeyCodes: Set<UInt16> = [36, 76]
    /// Hardware key code for ANSI `,` / `<` (⌘⇧, reload config).
    private static let commaKeyCode: UInt16 = 43

    static func isHostShortcut(
        charactersIgnoringModifiers: String?,
        keyCode: UInt16,
        modifierFlags: NSEvent.ModifierFlags
    ) -> Bool {
        let relevant: NSEvent.ModifierFlags = [.command, .option, .shift, .control]
        let mods = modifierFlags.intersection(relevant)
        let chars = charactersIgnoringModifiers?.lowercased() ?? ""

        switch mods {
        case [.command]:
            return commandCharacters.contains(chars)
                || keyCode == plusEqualsKeyCode
                || keyCode == minusKeyCode
                || keyCode == zeroKeyCode
        case [.command, .shift]:
            return chars == "d" || chars == "u" || chars == "c" || chars == "g" || chars == "w"
                || chars == "[" || chars == "]" || chars == "{" || chars == "}"
                || chars == "+" || chars == "=" || chars == "," || chars == "<" || chars == "\r"
                || bracketKeyCodes.contains(keyCode)
                || keyCode == plusEqualsKeyCode
                || returnKeyCodes.contains(keyCode)
                || keyCode == commaKeyCode
        case [.command, .option]:
            return chars == "h" || arrowKeyCodes.contains(keyCode)
        case [.command, .control]:
            return chars == "f" || chars == "=" || keyCode == plusEqualsKeyCode
        case [.control, .shift]:
            return chars == "w"
                || digitCharacters.contains(chars)
                || digitKeyCodes.contains(keyCode)
                || verticalArrowKeyCodes.contains(keyCode)
        default:
            return false
        }
    }
}

// MARK: - Link & Block Hover Geometry

nonisolated struct TerminalLinkSpan: Equatable, Sendable {
    let row: Int
    let columnRange: Range<Int>
}

nonisolated struct HoveredBlockTarget: Equatable, Sendable {
    let block: IndexedCommandBlock
    let anchorY: CGFloat
}

nonisolated enum TerminalCommandHoverResult: Equatable, Sendable {
    case none
    case nativeLink
    case localFile(TerminalLinkSpan)

    var hasLink: Bool {
        switch self {
        case .none: false
        case .nativeLink, .localFile: true
        }
    }
}

/// Pure grid-to-view geometry helpers for `⌘`-hover underlines and per-block hover pill anchoring.
nonisolated enum TerminalLinkUnderlineLayout {
    static func underlineRect(
        for span: TerminalLinkSpan,
        metrics: TerminalGridMetrics,
        viewHeight: CGFloat,
        scale: CGFloat,
        paddingX: CGFloat = TerminalConfigAdapter.windowPaddingX,
        paddingY: CGFloat = TerminalConfigAdapter.windowPaddingY,
        underlineHeight: CGFloat = 1,
        baselineOffset: CGFloat = 1
    ) -> CGRect? {
        let totalColumns = Int(metrics.columns)
        let totalRows = Int(metrics.rows)
        guard totalColumns > 0, totalRows > 0,
            metrics.cellWidthPixels > 0, metrics.cellHeightPixels > 0,
            scale > 0, viewHeight > 0
        else {
            return nil
        }

        guard span.row >= 0, span.row < totalRows else { return nil }
        let startCol = max(0, min(span.columnRange.lowerBound, totalColumns))
        let endCol = max(0, min(span.columnRange.upperBound, totalColumns))
        guard startCol < endCol else { return nil }

        let cellWidth = CGFloat(metrics.cellWidthPixels) / scale
        let cellHeight = CGFloat(metrics.cellHeightPixels) / scale

        let x = paddingX + CGFloat(startCol) * cellWidth
        let width = CGFloat(endCol - startCol) * cellWidth

        // Ghostty rows are top-down (row 0 at top); AppKit NSView / CALayer coordinates are bottom-up.
        let cellBottomFromTop = paddingY + CGFloat(span.row + 1) * cellHeight
        let rawY = viewHeight - cellBottomFromTop + baselineOffset
        let clampedY = max(0, min(rawY, max(0, viewHeight - underlineHeight)))

        return CGRect(x: x, y: clampedY, width: width, height: underlineHeight)
    }

    static func viewportRow(
        atSurfaceY surfaceY: CGFloat,
        metrics: TerminalGridMetrics,
        scale: CGFloat,
        paddingY: CGFloat = TerminalConfigAdapter.windowPaddingY
    ) -> Int? {
        let totalRows = Int(metrics.rows)
        guard totalRows > 0, metrics.cellHeightPixels > 0, scale > 0 else { return nil }
        let cellHeight = CGFloat(metrics.cellHeightPixels) / scale
        let row = Int(floor((surfaceY - paddingY) / cellHeight))
        guard row >= 0, row < totalRows else { return nil }
        return row
    }

    static func blockAnchorY(
        for block: IndexedCommandBlock,
        metrics: TerminalGridMetrics,
        viewHeight: CGFloat,
        scale: CGFloat,
        paddingY: CGFloat = TerminalConfigAdapter.windowPaddingY,
        pillHeight: CGFloat = 28,
        inset: CGFloat = 10
    ) -> CGFloat? {
        let totalRows = Int(metrics.rows)
        guard totalRows > 0, metrics.cellHeightPixels > 0, scale > 0, viewHeight > 0 else {
            return nil
        }
        guard block.promptStartRow >= 0, block.promptStartRow < totalRows else { return nil }
        let cellHeight = CGFloat(metrics.cellHeightPixels) / scale
        let rawY = paddingY + CGFloat(block.promptStartRow) * cellHeight
        let maxY = max(inset, viewHeight - pillHeight - inset)
        return max(inset, min(rawY, maxY))
    }
}

// MARK: - Conch Terminal View

/// Terminal surface view that paints the active theme background before Metal's first frame,
/// routes Conch's menu-bar shortcuts past Ghostty, and forwards Cmd-hover / passive block-hover hooks.
@MainActor
final class ConchTerminalView: TerminalView {
    private var themeBackgroundColor: CGColor
    private var backgroundOpacity: Double = ConchConfig.fallbackBackgroundOpacity
    private var commandClickDownPoint: CGPoint?
    private weak var commandClickPriorResponder: NSResponder?
    private var plainMouseDownPoint: CGPoint?
    private var isShowingLinkCursor = false
    private var lastPassiveHoverRow: Int?
    private var hoverTrackingArea: NSTrackingArea?
    var hasHoverTrackingArea: Bool { hoverTrackingArea != nil }
    private var hasReportedNonZeroLayout = false
    private var hasPendingContentInvalidation = false
    private nonisolated(unsafe) var flagsChangedMonitor: Any?
    private let linkUnderlineLayer: CALayer = {
        let layer = CALayer()
        layer.backgroundColor = ConchPalette.conchAbyss.nsLinkUnderlineColor.cgColor
        layer.isHidden = true
        layer.zPosition = 10
        return layer
    }()

    var isInteractionEnabled: Bool = false {
        didSet {
            guard isInteractionEnabled != oldValue else { return }
            if isInteractionEnabled {
                installFlagsChangedMonitorIfNeeded()
                updateHoverTrackingArea()
            } else {
                removeFlagsChangedMonitor()
                removeHoverTrackingArea()
                clearCommandHover()
                lastPassiveHoverRow = nil
            }
        }
    }

    var isDockedInputActive: Bool = false
    var surfaceMetricsProvider: (() -> TerminalGridMetrics?)?
    var isMouseCapturedProvider: (() -> Bool)?
    var contextMenuStateProvider: (() -> TerminalContextMenuState)?
    var onContextMenuAction: ((TerminalContextMenuAction) -> Void)?
    var onWillHandleMouseUp: (() -> Void)?
    var onCommandClickResolve: ((_ surfacePoint: CGPoint, _ scale: CGFloat) -> Bool)?
    var onCommandHover: ((_ surfacePoint: CGPoint, _ scale: CGFloat) -> TerminalCommandHoverResult)?
    var onCommandHoverExit: (() -> Void)?
    var onPassiveHoverRow: ((_ row: Int, _ viewHeight: CGFloat, _ scale: CGFloat) -> Void)?
    var onPassiveHoverExit: (() -> Void)?
    var onContentInvalidated: (() -> Void)?
    var onMouseDownFocus: (() -> Void)?
    var onEnsureInputBarFocused: (() -> Void)?
    var onPlainClickFocusInputBar: (() -> Void)?
    var onRedirectTypingToInputBar: ((NSEvent) -> Void)?
    var onRestoreFocusAfterCommandClick: (() -> Void)?
    var onNonZeroLayout: (() -> Void)?
    var onRawPTYInput: (() -> Void)?

    init(
        frame: NSRect,
        backgroundColor: CGColor,
        backgroundOpacity: Double = ConchConfig.fallbackBackgroundOpacity,
        linkUnderlineColor: CGColor = ConchPalette.conchAbyss.nsLinkUnderlineColor.cgColor,
        isDockedInputActive: Bool = false
    ) {
        self.themeBackgroundColor = backgroundColor
        self.backgroundOpacity = ConchConfig.clampedBackgroundOpacity(backgroundOpacity)
        self.isDockedInputActive = isDockedInputActive
        super.init(frame: frame)
        linkUnderlineLayer.backgroundColor = linkUnderlineColor
        wantsLayer = true
        applyLayerBackgroundColor()
        ensureUnderlineLayerAttached()
    }

    override init(frame: NSRect) {
        let defaultTheme = ConchConfig.default.theme
        self.themeBackgroundColor = TerminalConfigAdapter.backgroundCGColor(for: .default)
        super.init(frame: frame)
        linkUnderlineLayer.backgroundColor =
            ConchTheme.palette(for: defaultTheme).nsLinkUnderlineColor.cgColor
        wantsLayer = true
        applyLayerBackgroundColor()
        ensureUnderlineLayerAttached()
    }

    deinit {
        if let monitor = flagsChangedMonitor {
            NSEvent.removeMonitor(monitor)
        }
    }

    // MARK: Lifecycle & Layout

    func setThemeBackgroundColor(_ color: CGColor, opacity: Double? = nil) {
        themeBackgroundColor = color
        if let opacity {
            backgroundOpacity = ConchConfig.clampedBackgroundOpacity(opacity)
        }
        applyLayerBackgroundColor()
    }

    func updateLinkUnderlineColor(_ color: CGColor) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        linkUnderlineLayer.backgroundColor = color
        CATransaction.commit()
    }

    /// Forces Ghostty's surface grid and Metal layer metrics to resync with the view's live bounds.
    /// Needed when an occluded tab becomes visible or its container height changes, because
    /// `TerminalSurfaceCoordinator.setDisplayVisible(true)` does not re-run `synchronizeMetrics()`.
    func syncSurfaceGeometry() {
        guard window != nil, bounds.width > 0, bounds.height > 0 else { return }
        fitToSize()
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil {
            removeFlagsChangedMonitor()
            removeHoverTrackingArea()
        }
        super.viewWillMove(toWindow: newWindow)
    }

    override func viewDidMoveToWindow() {
        applyLayerBackgroundColor()
        super.viewDidMoveToWindow()
        applyLayerBackgroundColor()
        ensureUnderlineLayerAttached()
        if let window {
            window.acceptsMouseMovedEvents = true
            updateHoverTrackingArea()
            installFlagsChangedMonitorIfNeeded()
            notifyNonZeroLayoutIfNeeded()
        } else {
            removeFlagsChangedMonitor()
            removeHoverTrackingArea()
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        updateHoverTrackingArea()
    }

    private func updateHoverTrackingArea() {
        removeHoverTrackingArea()
        guard isInteractionEnabled, window != nil else { return }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        hoverTrackingArea = area
    }

    private func removeHoverTrackingArea() {
        if let hoverTrackingArea {
            removeTrackingArea(hoverTrackingArea)
            self.hoverTrackingArea = nil
        }
    }

    private func notifyNonZeroLayoutIfNeeded() {
        guard !hasReportedNonZeroLayout,
            onNonZeroLayout != nil,
            bounds.width > 0,
            bounds.height > 0
        else {
            return
        }
        hasReportedNonZeroLayout = true
        DispatchQueue.main.async { [weak self] in
            self?.onNonZeroLayout?()
        }
    }

    override func updateLayer() {
        super.updateLayer()
        applyLayerBackgroundColor()
        ensureUnderlineLayerAttached()
    }

    override func setFrameSize(_ newSize: NSSize) {
        let sizeChanged =
            abs(newSize.width - frame.size.width) > 0.5
            || abs(newSize.height - frame.size.height) > 0.5
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        super.setFrameSize(newSize)
        applyLayerBackgroundColor()
        CATransaction.commit()
        if sizeChanged {
            hideLinkUnderline()
            invalidatePassiveHover(deferred: true)
        }
        if newSize.width > 0 && newSize.height > 0 {
            notifyNonZeroLayoutIfNeeded()
        }
    }

    // MARK: Responder & Keyboard Input

    override var acceptsFirstResponder: Bool {
        TerminalInputBarPolicy.terminalAcceptsFirstResponder(
            isDockedInputActive: isDockedInputActive
        ) && super.acceptsFirstResponder
    }

    override func becomeFirstResponder() -> Bool {
        guard
            TerminalInputBarPolicy.terminalAcceptsFirstResponder(
                isDockedInputActive: isDockedInputActive
            )
        else {
            return false
        }
        return super.becomeFirstResponder()
    }

    override func keyDown(with event: NSEvent) {
        if isDockedInputActive {
            invalidatePassiveHover()
            onRedirectTypingToInputBar?(event)
            return
        }
        super.keyDown(with: event)
        onRawPTYInput?()
        invalidatePassiveHover()
    }

    override func keyUp(with event: NSEvent) {
        if isDockedInputActive {
            return
        }
        super.keyUp(with: event)
    }

    override func insertText(_ string: Any, replacementRange: NSRange) {
        if isDockedInputActive {
            return
        }
        super.insertText(string, replacementRange: replacementRange)
    }

    override func doCommand(by selector: Selector) {
        if isDockedInputActive {
            return
        }
        super.doCommand(by: selector)
    }

    override func scrollWheel(with event: NSEvent) {
        super.scrollWheel(with: event)
        invalidatePassiveHover()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.type == .keyDown else { return super.performKeyEquivalent(with: event) }
        if TerminalHostShortcuts.isHostShortcut(
            charactersIgnoringModifiers: event.charactersIgnoringModifiers,
            keyCode: event.keyCode,
            modifierFlags: event.modifierFlags
        ) {
            return false
        }
        return super.performKeyEquivalent(with: event)
    }

    // MARK: Mouse, Command-Hover & Block Hover

    override func mouseDown(with event: NSEvent) {
        let isCommandClick = event.modifierFlags.contains(.command) && event.clickCount == 1
        if isCommandClick {
            commandClickDownPoint = convert(event.locationInWindow, from: nil)
            commandClickPriorResponder = window?.firstResponder
            plainMouseDownPoint = nil
        } else {
            commandClickDownPoint = nil
            commandClickPriorResponder = nil
            plainMouseDownPoint = convert(event.locationInWindow, from: nil)
            if isDockedInputActive {
                onEnsureInputBarFocused?()
            } else {
                onMouseDownFocus?()
            }
        }
        super.mouseDown(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        let downPoint = commandClickDownPoint
        let plainDownPoint = plainMouseDownPoint
        let priorResponder = commandClickPriorResponder
        commandClickDownPoint = nil
        plainMouseDownPoint = nil
        commandClickPriorResponder = nil
        onWillHandleMouseUp?()

        super.mouseUp(with: event)

        let upPoint = convert(event.locationInWindow, from: nil)

        if let downPoint {
            let isCommandHeld =
                event.modifierFlags.contains(.command) || NSEvent.modifierFlags.contains(.command)

            guard isCommandHeld, hypot(upPoint.x - downPoint.x, upPoint.y - downPoint.y) < 4 else {
                if isDockedInputActive {
                    onPlainClickFocusInputBar?()
                } else {
                    onMouseDownFocus?()
                }
                return
            }

            let surfacePoint = CGPoint(x: upPoint.x, y: bounds.height - upPoint.y)
            let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
            let openedLink = onCommandClickResolve?(surfacePoint, scale) ?? false

            if openedLink {
                if isDockedInputActive || (priorResponder != nil && priorResponder !== self) {
                    onRestoreFocusAfterCommandClick?()
                }
            } else if isDockedInputActive {
                onPlainClickFocusInputBar?()
            } else {
                onMouseDownFocus?()
            }
            return
        }

        if isDockedInputActive,
            let plainDownPoint,
            event.clickCount == 1,
            hypot(upPoint.x - plainDownPoint.x, upPoint.y - plainDownPoint.y) < 4
        {
            onPlainClickFocusInputBar?()
        }
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        guard isInteractionEnabled else { return }
        let localPoint = convert(event.locationInWindow, from: nil)
        let isCommandHeld =
            event.modifierFlags.contains(.command) || NSEvent.modifierFlags.contains(.command)

        if isCommandHeld {
            lastPassiveHoverRow = nil
            evaluateCommandHover(at: localPoint)
            return
        }

        if isShowingLinkCursor || !linkUnderlineLayer.isHidden {
            clearCommandHover()
        }

        evaluatePassiveHover(at: localPoint)
    }

    override func flagsChanged(with event: NSEvent) {
        super.flagsChanged(with: event)
        handleWindowFlagsChanged(event)
    }

    private func installFlagsChangedMonitorIfNeeded() {
        guard flagsChangedMonitor == nil, window != nil, isInteractionEnabled else { return }
        flagsChangedMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) {
            [weak self] event in
            MainActor.assumeIsolated {
                self?.handleWindowFlagsChanged(event)
            }
            return event
        }
    }

    private func removeFlagsChangedMonitor() {
        if let monitor = flagsChangedMonitor {
            NSEvent.removeMonitor(monitor)
            flagsChangedMonitor = nil
        }
    }

    private func handleWindowFlagsChanged(_ event: NSEvent) {
        guard isInteractionEnabled,
            let window,
            window.isKeyWindow,
            event.window == nil || event.window === window
        else {
            return
        }

        let localPoint = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        guard bounds.contains(localPoint) else {
            if isShowingLinkCursor || !linkUnderlineLayer.isHidden {
                clearCommandHover()
            }
            return
        }

        let isCommandHeld =
            event.modifierFlags.contains(.command) || NSEvent.modifierFlags.contains(.command)
        if isCommandHeld {
            lastPassiveHoverRow = nil
            evaluateCommandHover(at: localPoint)
        } else {
            clearCommandHover()
            evaluatePassiveHover(at: localPoint)
        }
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        clearCommandHover()
        lastPassiveHoverRow = nil
        onPassiveHoverExit?()
    }

    // MARK: Native Right-Click Context Menu

    override func rightMouseDown(with event: NSEvent) {
        let isMouseCaptured = isMouseCapturedProvider?() ?? false
        let isShiftHeld = event.modifierFlags.contains(.shift)
        guard
            TerminalContextMenuBuilder.shouldPresentContextMenu(
                isMouseCaptured: isMouseCaptured,
                isShiftHeld: isShiftHeld
            )
        else {
            super.rightMouseDown(with: event)
            return
        }

        guard let contextMenu = menu(for: event) else {
            super.rightMouseDown(with: event)
            return
        }
        NSMenu.popUpContextMenu(contextMenu, with: event, for: self)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let isMouseCaptured = isMouseCapturedProvider?() ?? false
        let isShiftHeld = event.modifierFlags.contains(.shift)
        guard
            TerminalContextMenuBuilder.shouldPresentContextMenu(
                isMouseCaptured: isMouseCaptured,
                isShiftHeld: isShiftHeld
            )
        else {
            return nil
        }

        onMouseDownFocus?()

        let state =
            contextMenuStateProvider?()
            ?? TerminalContextMenuState(
                hasSelection: selectionRegion != nil,
                hasPasteboardText: Self.hasPasteboardText(),
                isSplit: false
            )
        return buildContextMenu(for: state)
    }

    static func hasPasteboardText(from pasteboard: NSPasteboard = .general) -> Bool {
        guard let text = pasteboard.string(forType: .string) else { return false }
        return !text.isEmpty
    }

    private func buildContextMenu(for state: TerminalContextMenuState) -> NSMenu {
        let menu = NSMenu(title: "Terminal")
        menu.autoenablesItems = false
        for item in TerminalContextMenuBuilder.items(for: state) {
            switch item {
            case .separator:
                menu.addItem(.separator())
            case .action(let title, let action, let isEnabled):
                let menuItem = NSMenuItem(
                    title: title,
                    action: #selector(handleContextMenuItem(_:)),
                    keyEquivalent: ""
                )
                menuItem.target = self
                menuItem.isEnabled = isEnabled
                menuItem.representedObject = action
                menu.addItem(menuItem)
            }
        }
        return menu
    }

    @objc private func handleContextMenuItem(_ sender: NSMenuItem) {
        guard let action = sender.representedObject as? TerminalContextMenuAction else { return }
        onContextMenuAction?(action)
    }

    private func evaluatePassiveHover(at localPoint: CGPoint) {
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
        let surfaceY = bounds.height - localPoint.y
        let row = surfaceMetricsProvider?().flatMap {
            TerminalLinkUnderlineLayout.viewportRow(
                atSurfaceY: surfaceY,
                metrics: $0,
                scale: scale
            )
        }

        guard row != lastPassiveHoverRow else { return }
        lastPassiveHoverRow = row

        if let row {
            onPassiveHoverRow?(row, bounds.height, scale)
        } else {
            onPassiveHoverExit?()
        }
    }

    private func invalidatePassiveHover(deferred: Bool = false) {
        lastPassiveHoverRow = nil
        if deferred {
            guard !hasPendingContentInvalidation else { return }
            hasPendingContentInvalidation = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.hasPendingContentInvalidation = false
                self.onContentInvalidated?()
            }
        } else {
            onContentInvalidated?()
        }
    }

    // MARK: Link Underline & Layer Backing

    private func evaluateCommandHover(at localPoint: CGPoint) {
        let surfacePoint = CGPoint(x: localPoint.x, y: bounds.height - localPoint.y)
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
        let result = onCommandHover?(surfacePoint, scale) ?? .none

        switch result {
        case .none:
            updateLinkCursor(active: false)
            hideLinkUnderline()
        case .nativeLink:
            updateLinkCursor(active: true)
            hideLinkUnderline()
        case .localFile(let span):
            updateLinkCursor(active: true)
            showLinkUnderline(for: span, scale: scale)
        }
    }

    private func showLinkUnderline(for span: TerminalLinkSpan, scale: CGFloat) {
        guard let metrics = surfaceMetricsProvider?(),
            let rect = TerminalLinkUnderlineLayout.underlineRect(
                for: span,
                metrics: metrics,
                viewHeight: bounds.height,
                scale: scale
            )
        else {
            hideLinkUnderline()
            return
        }

        ensureUnderlineLayerAttached()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        linkUnderlineLayer.frame = rect
        linkUnderlineLayer.isHidden = false
        CATransaction.commit()
    }

    private func hideLinkUnderline() {
        guard !linkUnderlineLayer.isHidden else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        linkUnderlineLayer.isHidden = true
        CATransaction.commit()
    }

    private func ensureUnderlineLayerAttached() {
        guard let rootLayer = layer, linkUnderlineLayer.superlayer !== rootLayer else { return }
        rootLayer.addSublayer(linkUnderlineLayer)
    }

    private func updateLinkCursor(active: Bool) {
        guard active != isShowingLinkCursor else { return }
        isShowingLinkCursor = active
        if active {
            NSCursor.pointingHand.set()
        } else {
            NSCursor.iBeam.set()
        }
    }

    private func clearCommandHover() {
        onCommandHoverExit?()
        hideLinkUnderline()
        updateLinkCursor(active: false)
    }

    private func applyLayerBackgroundColor() {
        let clampedOpacity = ConchConfig.clampedBackgroundOpacity(backgroundOpacity)
        let isOpaque = clampedOpacity >= 0.999
        let resolvedBackgroundColor: CGColor =
            isOpaque
            ? themeBackgroundColor
            : (themeBackgroundColor.copy(alpha: clampedOpacity) ?? NSColor.clear.cgColor)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let rootLayer = layer {
            rootLayer.isOpaque = isOpaque
            rootLayer.backgroundColor = resolvedBackgroundColor
            if let sublayers = rootLayer.sublayers {
                for sublayer in sublayers where sublayer is CAMetalLayer {
                    sublayer.isOpaque = isOpaque
                    sublayer.backgroundColor = resolvedBackgroundColor
                }
            }
        }
        CATransaction.commit()
    }
}
