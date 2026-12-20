import AppKit
import CoreGraphics
import SwiftUI

nonisolated enum FullScreenCompositorPolicy {
    static let guardSize = CGSize(width: 2, height: 2)

    static func shouldAttachDirectScanoutGuard(
        isFullScreen: Bool,
        isTransitioningFullScreen: Bool = false,
        maximumFramesPerSecond: Int
    ) -> Bool {
        isFullScreen && !isTransitioningFullScreen && maximumFramesPerSecond > 60
    }

    static func guardFrame(for hostFrame: CGRect) -> CGRect {
        CGRect(
            x: hostFrame.maxX - guardSize.width,
            y: hostFrame.minY,
            width: guardSize.width,
            height: guardSize.height
        )
    }
}

@MainActor
final class DirectScanoutGuardWindow: NSWindow {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init(contentRect: NSRect = NSRect(origin: .zero, size: FullScreenCompositorPolicy.guardSize)) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = NSColor(white: 0, alpha: 0.01)
        hasShadow = false
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        isExcludedFromWindowsMenu = true
        collectionBehavior = [.fullScreenAuxiliary, .ignoresCycle, .transient, .stationary]
    }
}

@MainActor
struct WindowFullScreenReader: NSViewRepresentable {
    @Binding var isFullScreen: Bool

    func makeNSView(context: Context) -> ObserverView {
        ObserverView { value in
            isFullScreen = value
        }
    }

    func updateNSView(_ nsView: ObserverView, context: Context) {
        nsView.onChange = { value in
            isFullScreen = value
        }
    }

    static func dismantleNSView(_ nsView: ObserverView, coordinator: ()) {
        nsView.tearDown()
    }

    final class ObserverView: NSView {
        var onChange: (Bool) -> Void
        private weak var observedWindow: NSWindow?
        private var guardWindow: DirectScanoutGuardWindow?
        private var isInFullScreen = false
        private var isTransitioningFullScreen = false

        init(onChange: @escaping (Bool) -> Void) {
            self.onChange = onChange
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError()
        }

        deinit {
            NotificationCenter.default.removeObserver(self)
        }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            super.viewWillMove(toWindow: newWindow)
            if newWindow == nil {
                tearDown()
            }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard observedWindow !== window else { return }

            removeWindowObservers(from: observedWindow)
            detachGuardWindow()
            observedWindow = window

            guard let window else {
                isInFullScreen = false
                isTransitioningFullScreen = false
                return
            }

            addWindowObservers(to: window)

            let currentlyFullScreen = window.styleMask.contains(.fullScreen)
            isInFullScreen = currentlyFullScreen
            isTransitioningFullScreen = false
            syncDirectScanoutGuard()

            Task { @MainActor [weak self] in
                self?.onChange(currentlyFullScreen)
            }
        }

        func tearDown() {
            removeWindowObservers(from: observedWindow)
            detachGuardWindow()
            observedWindow = nil
            isInFullScreen = false
            isTransitioningFullScreen = false
        }

        private func addWindowObservers(to window: NSWindow) {
            let center = NotificationCenter.default
            center.addObserver(
                self,
                selector: #selector(handleWillEnterFullScreen),
                name: NSWindow.willEnterFullScreenNotification,
                object: window
            )
            center.addObserver(
                self,
                selector: #selector(handleDidEnterFullScreen),
                name: NSWindow.didEnterFullScreenNotification,
                object: window
            )
            center.addObserver(
                self,
                selector: #selector(handleWillExitFullScreen),
                name: NSWindow.willExitFullScreenNotification,
                object: window
            )
            center.addObserver(
                self,
                selector: #selector(handleDidExitFullScreen),
                name: NSWindow.didExitFullScreenNotification,
                object: window
            )
            center.addObserver(
                self,
                selector: #selector(handleDidChangeScreen),
                name: NSWindow.didChangeScreenNotification,
                object: window
            )
            center.addObserver(
                self,
                selector: #selector(handleDidResize),
                name: NSWindow.didResizeNotification,
                object: window
            )
            center.addObserver(
                self,
                selector: #selector(handleWillClose),
                name: NSWindow.willCloseNotification,
                object: window
            )
        }

        private func removeWindowObservers(from window: NSWindow?) {
            guard let window else { return }
            let center = NotificationCenter.default
            for name: Notification.Name in [
                NSWindow.willEnterFullScreenNotification,
                NSWindow.didEnterFullScreenNotification,
                NSWindow.willExitFullScreenNotification,
                NSWindow.didExitFullScreenNotification,
                NSWindow.didChangeScreenNotification,
                NSWindow.didResizeNotification,
                NSWindow.willCloseNotification,
            ] {
                center.removeObserver(self, name: name, object: window)
            }
        }

        private func syncDirectScanoutGuard() {
            guard let window = observedWindow else {
                detachGuardWindow()
                return
            }

            let maxFPS = window.screen?.maximumFramesPerSecond ?? 60
            let shouldAttach = FullScreenCompositorPolicy.shouldAttachDirectScanoutGuard(
                isFullScreen: isInFullScreen && window.styleMask.contains(.fullScreen),
                isTransitioningFullScreen: isTransitioningFullScreen,
                maximumFramesPerSecond: maxFPS
            )

            guard shouldAttach else {
                detachGuardWindow()
                return
            }

            let targetFrame = FullScreenCompositorPolicy.guardFrame(for: window.frame)
            let guardWindow = self.guardWindow ?? DirectScanoutGuardWindow(contentRect: targetFrame)
            self.guardWindow = guardWindow

            if guardWindow.frame != targetFrame {
                guardWindow.setFrame(targetFrame, display: false)
            }

            if guardWindow.parent !== window {
                guardWindow.parent?.removeChildWindow(guardWindow)
                window.addChildWindow(guardWindow, ordered: .above)
            }

            if !guardWindow.isVisible {
                guardWindow.orderFront(nil)
            }
        }

        private func detachGuardWindow() {
            guard let guardWindow else { return }
            guardWindow.parent?.removeChildWindow(guardWindow)
            guardWindow.orderOut(nil)
            self.guardWindow = nil
        }

        @objc private func handleWillEnterFullScreen() {
            isTransitioningFullScreen = true
            detachGuardWindow()
            onChange(true)
        }

        @objc private func handleDidEnterFullScreen() {
            isTransitioningFullScreen = false
            isInFullScreen = true
            syncDirectScanoutGuard()
        }

        @objc private func handleWillExitFullScreen() {
            isTransitioningFullScreen = true
            isInFullScreen = false
            detachGuardWindow()
            onChange(false)
        }

        @objc private func handleDidExitFullScreen() {
            isTransitioningFullScreen = false
            isInFullScreen = false
            detachGuardWindow()
        }

        @objc private func handleDidChangeScreen() {
            syncDirectScanoutGuard()
        }

        @objc private func handleDidResize() {
            guard let guardWindow, let window = observedWindow else { return }
            let targetFrame = FullScreenCompositorPolicy.guardFrame(for: window.frame)
            if guardWindow.frame != targetFrame {
                guardWindow.setFrame(targetFrame, display: false)
            }
        }

        @objc private func handleWillClose() {
            detachGuardWindow()
        }
    }
}
