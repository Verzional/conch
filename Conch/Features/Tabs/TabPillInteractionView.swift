import AppKit
import SwiftUI

// MARK: - Tab Pill Interaction View

@MainActor
struct TabPillInteractionView: NSViewRepresentable {
    let isRenaming: Bool
    let showsClose: Bool
    let canClose: Bool
    let canReorder: Bool
    let onSelect: () -> Void
    let onDoubleClick: () -> Void
    let onClose: () -> Void
    let onHoverChange: (Bool) -> Void
    let onDragStart: () -> Void
    let onDragChanged: (CGFloat) -> Void
    let onDragEnded: () -> Void
    let onDragCancelled: () -> Void

    func makeNSView(context: Context) -> InteractionNSView {
        let view = InteractionNSView()
        sync(view)
        return view
    }

    func updateNSView(_ nsView: InteractionNSView, context: Context) {
        sync(nsView)
    }

    private func sync(_ view: InteractionNSView) {
        view.isRenaming = isRenaming
        view.showsClose = showsClose
        view.canClose = canClose
        view.canReorder = canReorder
        view.onSelect = onSelect
        view.onDoubleClick = onDoubleClick
        view.onClose = onClose
        view.onHoverChange = onHoverChange
        view.onDragStart = onDragStart
        view.onDragChanged = onDragChanged
        view.onDragEnded = onDragEnded
        view.onDragCancelled = onDragCancelled
    }

    // MARK: AppKit Interaction View

    @MainActor
    final class InteractionNSView: NSView {
        var isRenaming = false
        var showsClose = false
        var canClose = false
        var canReorder = false
        var onSelect: () -> Void = {}
        var onDoubleClick: () -> Void = {}
        var onClose: () -> Void = {}
        var onHoverChange: (Bool) -> Void = { _ in }
        var onDragStart: () -> Void = {}
        var onDragChanged: (CGFloat) -> Void = { _ in }
        var onDragEnded: () -> Void = {}
        var onDragCancelled: () -> Void = {}

        private var trackingArea: NSTrackingArea?
        private var dragStartScreenX: CGFloat?
        private var isDragging = false
        private var hasPushedDragCursor = false
        private var lastReportedHover = false
        private var hasScheduledHoverSync = false
        private nonisolated(unsafe) var mouseUpMonitor: Any?
        private nonisolated(unsafe) var resignObservers: [NSObjectProtocol] = []

        deinit {
            if let monitor = mouseUpMonitor {
                NSEvent.removeMonitor(monitor)
            }
            for observer in resignObservers {
                NotificationCenter.default.removeObserver(observer)
            }
        }

        override var mouseDownCanMoveWindow: Bool { false }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
            true
        }

        override func hitTest(_ point: NSPoint) -> NSView? {
            guard !isRenaming else { return nil }
            let localPoint = convert(point, from: superview)
            guard bounds.contains(localPoint) else { return nil }
            if showsClose && localPoint.x >= bounds.width - 28 {
                return nil
            }
            return self
        }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let trackingArea {
                removeTrackingArea(trackingArea)
            }
            let area = NSTrackingArea(
                rect: .zero,
                options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                owner: self,
                userInfo: nil
            )
            addTrackingArea(area)
            trackingArea = area
            scheduleSyncHoverStateWithCurrentMouseLocation()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            scheduleSyncHoverStateWithCurrentMouseLocation()
        }

        override func mouseEntered(with event: NSEvent) {
            reportHover(true)
        }

        override func mouseExited(with event: NSEvent) {
            reportHover(false)
        }

        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 {
                cancelDragIfNeeded()
                onDoubleClick()
                return
            }
            if event.clickCount == 1 {
                dragStartScreenX = NSEvent.mouseLocation.x
                isDragging = false
                installDragLifecycleMonitors()
                onSelect()
            }
        }

        override func mouseDragged(with event: NSEvent) {
            guard canReorder, let startX = dragStartScreenX else { return }
            let deltaX = NSEvent.mouseLocation.x - startX
            if !isDragging && abs(deltaX) >= 4 {
                isDragging = true
                pushDragCursorIfNeeded()
                onDragStart()
            }
            if isDragging {
                onDragChanged(deltaX)
            }
        }

        override func mouseUp(with event: NSEvent) {
            endDragIfNeeded()
        }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if newWindow == nil {
                if lastReportedHover {
                    lastReportedHover = false
                    let callback = onHoverChange
                    DispatchQueue.main.async {
                        callback(false)
                    }
                }
                cancelDragIfNeeded()
            }
            super.viewWillMove(toWindow: newWindow)
        }

        private func scheduleSyncHoverStateWithCurrentMouseLocation() {
            guard !hasScheduledHoverSync else { return }
            hasScheduledHoverSync = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.hasScheduledHoverSync = false
                guard let window = self.window else {
                    self.reportHover(false)
                    return
                }
                let localPoint = self.convert(window.mouseLocationOutsideOfEventStream, from: nil)
                self.reportHover(self.bounds.contains(localPoint))
            }
        }

        private func reportHover(_ hovering: Bool) {
            guard hovering != lastReportedHover else { return }
            lastReportedHover = hovering
            onHoverChange(hovering)
        }

        override func menu(for event: NSEvent) -> NSMenu? {
            let menu = NSMenu()
            menu.autoenablesItems = false

            let renameItem = NSMenuItem(
                title: "Rename Tab",
                action: #selector(handleRenameTab),
                keyEquivalent: ""
            )
            renameItem.target = self
            menu.addItem(renameItem)

            menu.addItem(.separator())

            let closeItem = NSMenuItem(
                title: "Close Tab",
                action: #selector(handleCloseTab),
                keyEquivalent: ""
            )
            closeItem.target = self
            closeItem.isEnabled = canClose
            menu.addItem(closeItem)

            return menu
        }

        @objc private func handleRenameTab() {
            onDoubleClick()
        }

        @objc private func handleCloseTab() {
            guard canClose else { return }
            onClose()
        }

        private func pushDragCursorIfNeeded() {
            guard !hasPushedDragCursor else { return }
            NSCursor.closedHand.push()
            hasPushedDragCursor = true
        }

        private func popDragCursorIfNeeded() {
            guard hasPushedDragCursor else { return }
            NSCursor.pop()
            hasPushedDragCursor = false
        }

        private func installDragLifecycleMonitors() {
            removeDragLifecycleMonitors()

            mouseUpMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseUp) {
                [weak self] event in
                self?.endDragIfNeeded()
                return event
            }

            let center = NotificationCenter.default
            if let window {
                let resignKey = center.addObserver(
                    forName: NSWindow.didResignKeyNotification,
                    object: window,
                    queue: .main
                ) { [weak self] _ in
                    MainActor.assumeIsolated {
                        self?.cancelDragIfNeeded()
                    }
                }
                resignObservers.append(resignKey)
            }

            let resignApp = center.addObserver(
                forName: NSApplication.didResignActiveNotification,
                object: NSApp,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.cancelDragIfNeeded()
                }
            }
            resignObservers.append(resignApp)
        }

        private func removeDragLifecycleMonitors() {
            if let monitor = mouseUpMonitor {
                NSEvent.removeMonitor(monitor)
                mouseUpMonitor = nil
            }
            if !resignObservers.isEmpty {
                for observer in resignObservers {
                    NotificationCenter.default.removeObserver(observer)
                }
                resignObservers.removeAll()
            }
        }

        private func endDragIfNeeded() {
            removeDragLifecycleMonitors()
            dragStartScreenX = nil
            popDragCursorIfNeeded()
            if isDragging {
                isDragging = false
                onDragEnded()
            }
        }

        private func cancelDragIfNeeded() {
            removeDragLifecycleMonitors()
            dragStartScreenX = nil
            popDragCursorIfNeeded()
            if isDragging {
                isDragging = false
                onDragCancelled()
            }
        }
    }
}

// MARK: - Window Movability Bridge

@MainActor
struct WindowMovabilityBridge: NSViewRepresentable {
    let isMovable: Bool

    func makeNSView(context: Context) -> BridgeNSView {
        let view = BridgeNSView()
        view.desiredMovable = isMovable
        return view
    }

    func updateNSView(_ nsView: BridgeNSView, context: Context) {
        nsView.desiredMovable = isMovable
        nsView.applyMovability()
    }

    static func dismantleNSView(_ nsView: BridgeNSView, coordinator: ()) {
        nsView.restoreWindowMovability()
    }

    @MainActor
    final class BridgeNSView: NSView {
        var desiredMovable = true
        private var hasScheduledApply = false

        override func hitTest(_ point: NSPoint) -> NSView? {
            nil
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            applyMovability()
        }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if newWindow == nil {
                restoreWindowMovability()
            }
            super.viewWillMove(toWindow: newWindow)
        }

        func applyMovability() {
            guard !hasScheduledApply else { return }
            hasScheduledApply = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.hasScheduledApply = false
                guard let window = self.window, window.isMovable != self.desiredMovable else {
                    return
                }
                window.isMovable = self.desiredMovable
            }
        }

        func restoreWindowMovability() {
            guard let window, !window.isMovable else { return }
            window.isMovable = true
        }
    }
}
