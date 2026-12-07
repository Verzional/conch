import AppKit
import CoreGraphics
import GhosttyTerminal
import QuartzCore

/// Pure classification of key chords that Conch's menu bar owns and the terminal must not swallow.
nonisolated enum TerminalHostShortcuts {
    private static let commandCharacters: Set<String> = [
        "t", "w", "k", "b", ",", "1", "2", "3", "4", "5", "6", "7", "8", "9",
    ]
    private static let digitCharacters: Set<String> = [
        "1", "2", "3", "4", "5", "6", "7", "8", "9",
    ]
    /// Hardware key codes for ANSI digits 1–9 (fallback when Option translates characters to ¡™£¢∞§¶•ª.)
    private static let digitKeyCodes: Set<UInt16> = [18, 19, 20, 21, 23, 22, 26, 28, 25]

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
        case [.command, .option]:
            return digitCharacters.contains(chars) || digitKeyCodes.contains(keyCode)
        case [.command, .shift]:
            return chars == "d" || chars == "c"
        default:
            return false
        }
    }
}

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

/// Terminal surface view that paints the active theme background before Metal's first frame,
/// routes Conch's menu-bar shortcuts past Ghostty, and forwards Cmd-hover / passive block-hover hooks.
@MainActor
final class ConchTerminalView: TerminalView {
    private var themeBackgroundColor: CGColor
    private var commandClickDownPoint: CGPoint?
    private var isShowingLinkCursor = false
    private var lastPassiveHoverRow: Int?
    private let linkUnderlineLayer: CALayer = {
        let layer = CALayer()
        layer.backgroundColor = NSColor.white.withAlphaComponent(0.62).cgColor
        layer.isHidden = true
        layer.zPosition = 10
        return layer
    }()

    var surfaceMetricsProvider: (() -> TerminalGridMetrics?)?
    var onWillHandleMouseUp: (() -> Void)?
    var onCommandClickFallback: ((_ surfacePoint: CGPoint, _ scale: CGFloat) -> Bool)?
    var onCommandHover: ((_ surfacePoint: CGPoint, _ scale: CGFloat) -> TerminalCommandHoverResult)?
    var onCommandHoverExit: (() -> Void)?
    var onPassiveHoverRow: ((_ row: Int, _ viewHeight: CGFloat, _ scale: CGFloat) -> Void)?
    var onPassiveHoverExit: (() -> Void)?
    var onContentInvalidated: (() -> Void)?

    init(frame: NSRect, backgroundColor: CGColor) {
        self.themeBackgroundColor = backgroundColor
        super.init(frame: frame)
        wantsLayer = true
        applyLayerBackgroundColor()
        ensureUnderlineLayerAttached()
    }

    override init(frame: NSRect) {
        self.themeBackgroundColor = TerminalConfigAdapter.backgroundCGColor(for: .default)
        super.init(frame: frame)
        wantsLayer = true
        applyLayerBackgroundColor()
        ensureUnderlineLayerAttached()
    }

    func setThemeBackgroundColor(_ color: CGColor) {
        themeBackgroundColor = color
        applyLayerBackgroundColor()
    }

    override func viewDidMoveToWindow() {
        applyLayerBackgroundColor()
        super.viewDidMoveToWindow()
        applyLayerBackgroundColor()
        ensureUnderlineLayerAttached()
    }

    override func updateLayer() {
        super.updateLayer()
        applyLayerBackgroundColor()
        ensureUnderlineLayerAttached()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        hideLinkUnderline()
        invalidatePassiveHover()
    }

    override func keyDown(with event: NSEvent) {
        super.keyDown(with: event)
        invalidatePassiveHover()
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

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.command) && event.clickCount == 1 {
            commandClickDownPoint = convert(event.locationInWindow, from: nil)
        } else {
            commandClickDownPoint = nil
        }
        super.mouseDown(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        let downPoint = commandClickDownPoint
        commandClickDownPoint = nil
        onWillHandleMouseUp?()

        super.mouseUp(with: event)

        guard let downPoint, event.modifierFlags.contains(.command) else { return }
        let upPoint = convert(event.locationInWindow, from: nil)
        guard hypot(upPoint.x - downPoint.x, upPoint.y - downPoint.y) < 4 else { return }

        let surfacePoint = CGPoint(x: upPoint.x, y: bounds.height - upPoint.y)
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
        _ = onCommandClickFallback?(surfacePoint, scale)
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        let localPoint = convert(event.locationInWindow, from: nil)

        if event.modifierFlags.contains(.command) {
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
        guard event.modifierFlags.contains(.command), let window else {
            clearCommandHover()
            return
        }
        let localPoint = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        guard bounds.contains(localPoint) else {
            clearCommandHover()
            return
        }
        lastPassiveHoverRow = nil
        evaluateCommandHover(at: localPoint)
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        clearCommandHover()
        lastPassiveHoverRow = nil
        onPassiveHoverExit?()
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

    private func invalidatePassiveHover() {
        lastPassiveHoverRow = nil
        onContentInvalidated?()
    }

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
        layer?.backgroundColor = themeBackgroundColor
    }
}
