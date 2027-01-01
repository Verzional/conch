import AppKit
import SwiftUI

// MARK: - Drop Preview Target

nonisolated struct PaneDropPreviewTarget: Equatable, Sendable {
    let paneID: UUID
    let zone: PaneDropZone
    let previewRect: CGRect
}

// MARK: - Hover-Only Pane Drag Handle

/// Zero-height-reserving top-edge hover reveal sensor + centered grab pill for a split pane.
///
/// The full-width top `28pt` sensor is strictly passive (`hitTest` returns `nil`) so row-0 clicks,
/// text selection, and the terminal's I-beam cursor pass straight through; entering the top edge
/// reveals the centered `40×14pt` monochrome grab pill (`64×18pt` hit target) with a `250ms`
/// hide-grace timer so sweeping toward the pill never flickers out.
@MainActor
struct PaneDragHandleView: View {
    let source: PaneDragSource
    let paneWidth: CGFloat
    let dragLabel: String
    let isSourceDragging: Bool
    let onBeginDrag: (PaneDragSource) -> Void
    let onEndDrag: (PaneDragSource) -> Void

    @State private var isTopEdgeHovered = false
    @State private var isPillHovered = false
    @State private var isRevealed = false
    @State private var hideGraceTask: Task<Void, Never>? = nil
    @Environment(\.conchPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let revealStripHeight: CGFloat = 28
    static let revealHorizontalInset: CGFloat = 12
    static let hitSize = CGSize(width: 64, height: 18)
    static let pillSize = CGSize(width: 40, height: 14)
    static let pillTopOffset: CGFloat = 2
    static let hideGraceMilliseconds: Int = 250

    private var showsPill: Bool {
        isRevealed && !isSourceDragging
    }

    var body: some View {
        let sensorWidth = max(0, paneWidth - Self.revealHorizontalInset * 2)

        ZStack(alignment: .top) {
            PaneTopEdgeRevealSensor { hovering in
                handleTopEdgeHoverChange(hovering)
            }
            .frame(width: sensorWidth, height: Self.revealStripHeight)

            ZStack {
                gripPill
                    .opacity(showsPill ? 1 : 0)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: showsPill)
                    .allowsHitTesting(false)

                PaneDragHandleRepresentable(
                    source: source,
                    dragLabel: dragLabel,
                    palette: palette,
                    isInteractionEnabled: showsPill,
                    onHoverChange: { hovering in
                        handlePillHoverChange(hovering)
                    },
                    onBeginDrag: { dragSource in
                        resetHoverStateImmediately()
                        onBeginDrag(dragSource)
                    },
                    onEndDrag: onEndDrag
                )
            }
            .frame(width: Self.hitSize.width, height: Self.hitSize.height)
            .padding(.top, Self.pillTopOffset)
        }
        .frame(width: paneWidth, height: Self.revealStripHeight, alignment: .top)
        .onChange(of: isSourceDragging) { _, dragging in
            if dragging {
                resetHoverStateImmediately()
            }
        }
        .onDisappear {
            resetHoverStateImmediately()
        }
    }

    private var gripPill: some View {
        RoundedRectangle(cornerRadius: 7, style: .continuous)
            .fill(palette.elevated.opacity(0.92))
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(palette.hairlineElevated, lineWidth: 1)
            )
            .overlay {
                VStack(spacing: 2) {
                    gripRow
                    gripRow
                }
            }
            .frame(width: Self.pillSize.width, height: Self.pillSize.height)
    }

    private var gripRow: some View {
        HStack(spacing: 2.5) {
            ForEach(0..<3, id: \.self) { _ in
                Circle()
                    .fill(isPillHovered ? palette.textSecondary : palette.textMuted)
                    .frame(width: 2, height: 2)
            }
        }
    }

    private func handleTopEdgeHoverChange(_ hovering: Bool) {
        guard isTopEdgeHovered != hovering else { return }
        isTopEdgeHovered = hovering
        reconcileRevealState()
    }

    private func handlePillHoverChange(_ hovering: Bool) {
        guard isPillHovered != hovering else { return }
        isPillHovered = hovering
        reconcileRevealState()
    }

    private func reconcileRevealState() {
        if isTopEdgeHovered || isPillHovered {
            hideGraceTask?.cancel()
            hideGraceTask = nil
            if !isRevealed {
                isRevealed = true
            }
            return
        }

        guard isRevealed, hideGraceTask == nil else { return }
        hideGraceTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(Self.hideGraceMilliseconds))
            guard !Task.isCancelled else { return }
            hideGraceTask = nil
            if !isTopEdgeHovered && !isPillHovered {
                isRevealed = false
            }
        }
    }

    private func resetHoverStateImmediately() {
        hideGraceTask?.cancel()
        hideGraceTask = nil
        if isTopEdgeHovered { isTopEdgeHovered = false }
        if isPillHovered { isPillHovered = false }
        if isRevealed { isRevealed = false }
    }
}

/// Strictly passive top-edge hover sensor (`hitTest` always returns `nil`) so row-0 terminal
/// clicks, text selection, and I-beam cursor behavior remain completely unaffected.
@MainActor
private struct PaneTopEdgeRevealSensor: NSViewRepresentable {
    let onHoverChange: (Bool) -> Void

    func makeNSView(context: Context) -> PassiveRevealNSView {
        let view = PassiveRevealNSView()
        view.onHoverChange = onHoverChange
        return view
    }

    func updateNSView(_ nsView: PassiveRevealNSView, context: Context) {
        nsView.onHoverChange = onHoverChange
    }

    static func dismantleNSView(_ nsView: PassiveRevealNSView, coordinator: ()) {
        nsView.teardownTracking()
    }

    @MainActor
    final class PassiveRevealNSView: NSView {
        var onHoverChange: (Bool) -> Void = { _ in }
        private var trackingArea: NSTrackingArea?

        override func hitTest(_ point: NSPoint) -> NSView? {
            nil
        }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let trackingArea {
                removeTrackingArea(trackingArea)
            }
            guard window != nil else { return }
            let area = NSTrackingArea(
                rect: .zero,
                options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                owner: self,
                userInfo: nil
            )
            addTrackingArea(area)
            trackingArea = area
        }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if newWindow == nil {
                removeTrackingAreaIfNeeded()
                let callback = onHoverChange
                DispatchQueue.main.async {
                    callback(false)
                }
            }
            super.viewWillMove(toWindow: newWindow)
        }

        override func mouseEntered(with event: NSEvent) {
            onHoverChange(true)
        }

        override func mouseExited(with event: NSEvent) {
            onHoverChange(false)
        }

        func teardownTracking() {
            removeTrackingAreaIfNeeded()
            onHoverChange = { _ in }
        }

        private func removeTrackingAreaIfNeeded() {
            if let trackingArea {
                removeTrackingArea(trackingArea)
                self.trackingArea = nil
            }
        }
    }
}

@MainActor
private struct PaneDragHandleRepresentable: NSViewRepresentable {
    let source: PaneDragSource
    let dragLabel: String
    let palette: ConchPalette
    let isInteractionEnabled: Bool
    let onHoverChange: (Bool) -> Void
    let onBeginDrag: (PaneDragSource) -> Void
    let onEndDrag: (PaneDragSource) -> Void

    func makeNSView(context: Context) -> HandleNSView {
        let view = HandleNSView()
        sync(view)
        return view
    }

    func updateNSView(_ nsView: HandleNSView, context: Context) {
        sync(nsView)
    }

    static func dismantleNSView(_ nsView: HandleNSView, coordinator: ()) {
        nsView.teardown()
    }

    private func sync(_ view: HandleNSView) {
        view.source = source
        view.dragLabel = dragLabel
        view.palette = palette
        view.isInteractionEnabled = isInteractionEnabled
        view.onHoverChange = onHoverChange
        view.onBeginDrag = onBeginDrag
        view.onEndDrag = onEndDrag
    }

    @MainActor
    final class HandleNSView: NSView {
        var source: PaneDragSource?
        var dragLabel: String = "Shell"
        var palette: ConchPalette = .conchAbyss
        var isInteractionEnabled: Bool = false {
            didSet {
                guard isInteractionEnabled != oldValue else { return }
                if isInteractionEnabled {
                    syncHoverIfPointerInside()
                } else {
                    popHandCursorIfNeeded()
                }
            }
        }
        var onHoverChange: (Bool) -> Void = { _ in }
        var onBeginDrag: (PaneDragSource) -> Void = { _ in }
        var onEndDrag: (PaneDragSource) -> Void = { _ in }

        private var trackingArea: NSTrackingArea?
        private var hasPushedHandCursor = false
        private var mouseDownEvent: NSEvent?
        private var mouseDownPoint: NSPoint?
        private var didStartDrag = false

        override var mouseDownCanMoveWindow: Bool { false }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
            isInteractionEnabled
        }

        override func hitTest(_ point: NSPoint) -> NSView? {
            isInteractionEnabled ? super.hitTest(point) : nil
        }

        deinit {
            if hasPushedHandCursor {
                NSCursor.pop()
            }
        }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            removeTrackingAreaIfNeeded()
            guard window != nil else { return }
            let area = NSTrackingArea(
                rect: .zero,
                options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                owner: self,
                userInfo: nil
            )
            addTrackingArea(area)
            trackingArea = area
        }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if newWindow == nil {
                removeTrackingAreaIfNeeded()
                popHandCursorIfNeeded()
                let callback = onHoverChange
                DispatchQueue.main.async {
                    callback(false)
                }
            }
            super.viewWillMove(toWindow: newWindow)
        }

        override func mouseEntered(with event: NSEvent) {
            guard isInteractionEnabled else { return }
            pushHandCursorIfNeeded()
            onHoverChange(true)
        }

        override func mouseExited(with event: NSEvent) {
            popHandCursorIfNeeded()
            onHoverChange(false)
        }

        override func mouseDown(with event: NSEvent) {
            guard isInteractionEnabled else { return }
            mouseDownEvent = event
            mouseDownPoint = convert(event.locationInWindow, from: nil)
            didStartDrag = false
        }

        override func mouseDragged(with event: NSEvent) {
            guard !didStartDrag,
                let source,
                let downPoint = mouseDownPoint,
                let startEvent = mouseDownEvent
            else {
                return
            }
            let current = convert(event.locationInWindow, from: nil)
            guard hypot(current.x - downPoint.x, current.y - downPoint.y) >= 3 else {
                return
            }
            didStartDrag = true
            popHandCursorIfNeeded()
            onHoverChange(false)

            let pasteboardItem = PaneDragPasteboard.makePasteboardItem(for: source)
            let draggingItem = NSDraggingItem(pasteboardWriter: pasteboardItem)
            let previewImage = Self.makeDragPreviewImage(label: dragLabel, palette: palette)
            let previewOrigin = NSPoint(
                x: current.x - previewImage.size.width / 2,
                y: current.y - previewImage.size.height / 2
            )
            draggingItem.setDraggingFrame(
                NSRect(origin: previewOrigin, size: previewImage.size),
                contents: previewImage
            )

            let dragSource = PaneDragSessionSource(source: source, onEnd: onEndDrag)
            onBeginDrag(source)
            beginDraggingSession(with: [draggingItem], event: startEvent, source: dragSource)
        }

        override func mouseUp(with event: NSEvent) {
            mouseDownEvent = nil
            mouseDownPoint = nil
            didStartDrag = false
        }

        func teardown() {
            removeTrackingAreaIfNeeded()
            popHandCursorIfNeeded()
            onHoverChange = { _ in }
        }

        private func removeTrackingAreaIfNeeded() {
            if let trackingArea {
                removeTrackingArea(trackingArea)
                self.trackingArea = nil
            }
        }

        private func pushHandCursorIfNeeded() {
            guard !hasPushedHandCursor else { return }
            NSCursor.openHand.push()
            hasPushedHandCursor = true
        }

        private func syncHoverIfPointerInside() {
            guard let window, window.isKeyWindow else { return }
            let localPoint = convert(window.mouseLocationOutsideOfEventStream, from: nil)
            guard bounds.contains(localPoint) else { return }
            pushHandCursorIfNeeded()
            onHoverChange(true)
        }

        private func popHandCursorIfNeeded() {
            guard hasPushedHandCursor else { return }
            NSCursor.pop()
            hasPushedHandCursor = false
        }

        private static func makeDragPreviewImage(label: String, palette: ConchPalette) -> NSImage {
            let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
            let displayText = trimmed.isEmpty ? "Shell" : trimmed
            let font = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .medium)
            let paragraphStyle = NSMutableParagraphStyle()
            paragraphStyle.lineBreakMode = .byTruncatingMiddle
            paragraphStyle.alignment = .left
            let attributes: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: palette.nsTextPrimary,
                .paragraphStyle: paragraphStyle,
            ]
            let paddingX: CGFloat = 10
            let maxWidth: CGFloat = 220
            let maxTextWidth = maxWidth - paddingX * 2
            let rawTextSize = (displayText as NSString).size(withAttributes: attributes)
            let textWidth = min(ceil(rawTextSize.width), maxTextWidth)
            let textHeight = ceil(rawTextSize.height)
            let height: CGFloat = 26
            let width = textWidth + paddingX * 2
            let size = NSSize(width: width, height: height)

            let fillColor = NSColor(palette.elevated).withAlphaComponent(0.95)
            let borderColor = NSColor(palette.hairlineElevated)

            return NSImage(size: size, flipped: false) { rect in
                let pillRect = rect.insetBy(dx: 0.5, dy: 0.5)
                let path = NSBezierPath(roundedRect: pillRect, xRadius: 7, yRadius: 7)
                fillColor.setFill()
                path.fill()
                borderColor.setStroke()
                path.lineWidth = 1
                path.stroke()

                let drawRect = NSRect(
                    x: paddingX,
                    y: floor((rect.height - textHeight) / 2),
                    width: textWidth,
                    height: textHeight
                )
                (displayText as NSString).draw(in: drawRect, withAttributes: attributes)
                return true
            }
        }
    }
}

/// Self-retained `NSDraggingSource` guaranteeing `onEnd` fires on drop, external drop, or `Esc`
/// cancellation even if the originating drag-handle view is dismantled mid-transfer.
@MainActor
private final class PaneDragSessionSource: NSObject, NSDraggingSource {
    private static var activeSources: [ObjectIdentifier: PaneDragSessionSource] = [:]

    private let source: PaneDragSource
    private let onEnd: (PaneDragSource) -> Void

    init(source: PaneDragSource, onEnd: @escaping (PaneDragSource) -> Void) {
        self.source = source
        self.onEnd = onEnd
        super.init()
        Self.activeSources[ObjectIdentifier(self)] = self
    }

    func draggingSession(
        _ session: NSDraggingSession,
        sourceOperationMaskFor context: NSDraggingContext
    ) -> NSDragOperation {
        context == .withinApplication ? .move : []
    }

    func draggingSession(
        _ session: NSDraggingSession,
        endedAt screenPoint: NSPoint,
        operation: NSDragOperation
    ) {
        Self.activeSources.removeValue(forKey: ObjectIdentifier(self))
        onEnd(source)
    }
}

// MARK: - Canvas 5-Zone Drop Destination & Preview

/// Mounted strictly while `activePaneDrag != nil` on active tabs of regular windows.
/// Registers ONLY `com.Verzional.Conch.pane-drag` so external `.fileURL` drops pass untouched.
@MainActor
struct PaneDropDestinationView: NSViewRepresentable {
    let paneFrames: [UUID: CGRect]
    let activePaneDrag: PaneDragSource?
    let onPreviewChange: (PaneDropPreviewTarget?) -> Void
    let onPerformDrop: (PaneDragSource, UUID, PaneDropZone) -> Bool

    func makeNSView(context: Context) -> DropDestinationNSView {
        let view = DropDestinationNSView()
        sync(view)
        return view
    }

    func updateNSView(_ nsView: DropDestinationNSView, context: Context) {
        sync(nsView)
    }

    private func sync(_ view: DropDestinationNSView) {
        view.paneFrames = paneFrames
        view.activePaneDrag = activePaneDrag
        view.onPreviewChange = onPreviewChange
        view.onPerformDrop = onPerformDrop
    }

    @MainActor
    final class DropDestinationNSView: NSView {
        var paneFrames: [UUID: CGRect] = [:]
        var activePaneDrag: PaneDragSource?
        var onPreviewChange: (PaneDropPreviewTarget?) -> Void = { _ in }
        var onPerformDrop: (PaneDragSource, UUID, PaneDropZone) -> Bool = { _, _, _ in false }

        private var lastPreview: PaneDropPreviewTarget?

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            registerForDraggedTypes([PaneDragPasteboard.pasteboardType])
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
            updatePreview(for: sender)
        }

        override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
            updatePreview(for: sender)
        }

        override func draggingExited(_ sender: (any NSDraggingInfo)?) {
            clearPreview()
        }

        override func draggingEnded(_ sender: any NSDraggingInfo) {
            clearPreview()
        }

        override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
            defer { clearPreview() }
            guard let source = resolveSource(from: sender),
                let target = hitTestTarget(for: sender, excludingPaneID: source.paneID)
            else {
                return false
            }
            return onPerformDrop(source, target.paneID, target.zone)
        }

        private func updatePreview(for sender: any NSDraggingInfo) -> NSDragOperation {
            guard let source = resolveSource(from: sender) else {
                clearPreview()
                return []
            }
            let target = hitTestTarget(for: sender, excludingPaneID: source.paneID)
            if target != lastPreview {
                lastPreview = target
                onPreviewChange(target)
            }
            return target != nil ? .move : []
        }

        private func clearPreview() {
            guard lastPreview != nil else { return }
            lastPreview = nil
            onPreviewChange(nil)
        }

        private func resolveSource(from sender: any NSDraggingInfo) -> PaneDragSource? {
            PaneDragPasteboard.readSource(from: sender.draggingPasteboard) ?? activePaneDrag
        }

        private func hitTestTarget(
            for sender: any NSDraggingInfo,
            excludingPaneID: UUID
        ) -> PaneDropPreviewTarget? {
            let localBottomUp = convert(sender.draggingLocation, from: nil)
            let topDownPoint = CGPoint(x: localBottomUp.x, y: bounds.height - localBottomUp.y)
            guard
                let hit = SplitPaneDropGeometry.hitTest(
                    point: topDownPoint,
                    paneFrames: paneFrames,
                    excludingPaneID: excludingPaneID
                )
            else {
                return nil
            }
            return PaneDropPreviewTarget(
                paneID: hit.paneID,
                zone: hit.zone,
                previewRect: hit.previewRect
            )
        }
    }
}

/// Calm Monochrome translucent drop preview highlight rendered over the destination split zone.
@MainActor
struct PaneDropPreviewOverlay: View {
    let target: PaneDropPreviewTarget

    @Environment(\.conchPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let insetRect = target.previewRect.insetBy(dx: 4, dy: 4)
        let width = max(0, insetRect.width)
        let height = max(0, insetRect.height)

        ZStack {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(palette.textPrimary.opacity(0.08))
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(palette.textSecondary.opacity(0.55), lineWidth: 1.5)
                )

            if target.zone == .center {
                Text("Swap")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(palette.textPrimary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(palette.elevated.opacity(0.94))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(palette.hairlineElevated, lineWidth: 1)
                    )
            }
        }
        .frame(width: width, height: height)
        .offset(x: insetRect.minX, y: insetRect.minY)
        .allowsHitTesting(false)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: target)
    }
}
