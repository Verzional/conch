import AppKit
import SwiftUI

// MARK: - Window Lifecycle Observer

/// Bridges `NSWindow` attachment, key/main activation, and close notifications back to
/// `AppWindowCoordinator` for a specific SwiftUI `WindowGroup` instance.
@MainActor
struct WindowLifecycleObserver: NSViewRepresentable {
    let windowID: UUID
    let coordinator: AppWindowCoordinator

    func makeNSView(context: Context) -> ObserverView {
        ObserverView(windowID: windowID, coordinator: coordinator)
    }

    func updateNSView(_ nsView: ObserverView, context: Context) {
        nsView.windowID = windowID
        nsView.coordinator = coordinator
        nsView.syncWindowIfNeeded()
    }

    static func dismantleNSView(_ nsView: ObserverView, coordinator: ()) {
        nsView.clearObservers()
    }

    @MainActor
    final class ObserverView: NSView {
        var windowID: UUID
        weak var coordinator: AppWindowCoordinator?

        private weak var observedWindow: NSWindow?
        private var closeDelegateProxy: WindowCloseDelegateProxy?
        private nonisolated(unsafe) var notificationTokens: [NSObjectProtocol] = []

        init(windowID: UUID, coordinator: AppWindowCoordinator) {
            self.windowID = windowID
            self.coordinator = coordinator
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError()
        }

        deinit {
            let center = NotificationCenter.default
            for token in notificationTokens {
                center.removeObserver(token)
            }
        }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if newWindow == nil {
                clearObservers()
                observedWindow = nil
            }
            super.viewWillMove(toWindow: newWindow)
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            syncWindowIfNeeded()
        }

        func syncWindowIfNeeded() {
            guard observedWindow !== window else { return }
            clearObservers()
            observedWindow = window

            guard let window else { return }
            coordinator?.attachWindow(window, for: windowID)

            let proxy = WindowCloseDelegateProxy()
            proxy.onShouldClose = { [weak self] sender in
                guard let self, let coordinator = self.coordinator else { return true }
                return coordinator.handleWindowShouldClose(windowID: self.windowID, sender: sender)
            }
            proxy.install(on: window)
            closeDelegateProxy = proxy

            let center = NotificationCenter.default
            let becomeKeyToken = center.addObserver(
                forName: NSWindow.didBecomeKeyNotification,
                object: window,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.coordinator?.markWindowActive(self.windowID)
                }
            }
            let becomeMainToken = center.addObserver(
                forName: NSWindow.didBecomeMainNotification,
                object: window,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.coordinator?.markWindowActive(self.windowID)
                }
            }
            let willCloseToken = center.addObserver(
                forName: NSWindow.willCloseNotification,
                object: window,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.coordinator?.handleWindowWillClose(windowID: self.windowID)
                }
            }

            notificationTokens = [becomeKeyToken, becomeMainToken, willCloseToken]
        }

        func clearObservers() {
            closeDelegateProxy?.uninstall()
            closeDelegateProxy = nil
            let center = NotificationCenter.default
            for token in notificationTokens {
                center.removeObserver(token)
            }
            notificationTokens.removeAll()
        }
    }
}

// MARK: - Window Close Delegate Proxy

/// Forwarding `NSWindowDelegate` proxy that preserves SwiftUI's existing window delegate
/// while intercepting `windowShouldClose(_:)` to guard active terminal processes.
final class WindowCloseDelegateProxy: NSObject, NSWindowDelegate {
    /// AppKit invokes `NSWindowDelegate` forwarding (`responds(to:)` / `forwardingTarget(for:)`)
    /// strictly on the main thread, matching the `@MainActor` mutations in `install`/`uninstall`.
    nonisolated(unsafe) weak var originalDelegate: (any NSWindowDelegate)?
    private weak var attachedWindow: NSWindow?
    var onShouldClose: (@MainActor (NSWindow) -> Bool)?

    @MainActor
    func install(on window: NSWindow) {
        if window.delegate === self {
            attachedWindow = window
            return
        }
        if let existingProxy = window.delegate as? WindowCloseDelegateProxy {
            existingProxy.uninstall()
        }
        originalDelegate = window.delegate
        attachedWindow = window
        window.delegate = self
    }

    @MainActor
    func uninstall() {
        if let window = attachedWindow, window.delegate === self {
            window.delegate = originalDelegate
        }
        attachedWindow = nil
        originalDelegate = nil
    }

    override nonisolated func responds(to aSelector: Selector!) -> Bool {
        if aSelector == #selector(NSWindowDelegate.windowShouldClose(_:)) {
            return true
        }
        if super.responds(to: aSelector) {
            return true
        }
        return originalDelegate?.responds(to: aSelector) ?? false
    }

    override nonisolated func forwardingTarget(for aSelector: Selector!) -> Any? {
        if aSelector != #selector(NSWindowDelegate.windowShouldClose(_:)),
            let originalDelegate,
            originalDelegate.responds(to: aSelector)
        {
            return originalDelegate
        }
        return super.forwardingTarget(for: aSelector)
    }

    @MainActor
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if let onShouldClose, !onShouldClose(sender) {
            return false
        }
        if let originalDelegate,
            originalDelegate.responds(to: #selector(NSWindowDelegate.windowShouldClose(_:)))
        {
            return originalDelegate.windowShouldClose?(sender) ?? true
        }
        return true
    }
}
