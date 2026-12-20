import AppKit
import SwiftUI

/// Pure key-matching policy for bare `Esc` dismissal of read-only floating overlays.
nonisolated enum OverlayEscapeKeyPolicy {
    static let escapeKeyCode: UInt16 = 53

    static func shouldDismiss(
        keyCode: UInt16,
        modifierFlags: NSEvent.ModifierFlags
    ) -> Bool {
        guard keyCode == escapeKeyCode else { return false }
        let relevant: NSEvent.ModifierFlags = [.command, .option, .shift, .control]
        return modifierFlags.intersection(relevant).isEmpty
    }
}

/// Window-scoped local `.keyDown` monitor that reliably dismisses non-text floating overlays
/// (`ShortcutCardOverlay`, `UnstagedChangesPopover`) on bare `Esc` regardless of macOS Full
/// Keyboard Access or SwiftUI focus state, without instantiating extra `NSTextView`s (LP-002)
/// or leaking events across windows (LP-007).
@MainActor
struct OverlayEscapeKeyMonitor: NSViewRepresentable {
    let onEscape: () -> Void

    func makeNSView(context: Context) -> MonitorView {
        let view = MonitorView()
        view.onEscape = onEscape
        return view
    }

    func updateNSView(_ nsView: MonitorView, context: Context) {
        nsView.onEscape = onEscape
    }

    static func dismantleNSView(_ nsView: MonitorView, coordinator: ()) {
        nsView.removeMonitor()
    }

    @MainActor
    final class MonitorView: NSView {
        var onEscape: (() -> Void)?
        nonisolated(unsafe) private var keyDownMonitor: Any?

        deinit {
            if let monitor = keyDownMonitor {
                NSEvent.removeMonitor(monitor)
            }
        }

        override func hitTest(_ point: NSPoint) -> NSView? {
            nil
        }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            super.viewWillMove(toWindow: newWindow)
            if newWindow == nil {
                removeMonitor()
            }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil {
                installMonitorIfNeeded()
            } else {
                removeMonitor()
            }
        }

        private func installMonitorIfNeeded() {
            guard keyDownMonitor == nil, window != nil else { return }
            keyDownMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) {
                [weak self] event in
                let consumed = MainActor.assumeIsolated {
                    guard let self else { return false }
                    return self.handleKeyDown(event)
                }
                return consumed ? nil : event
            }
        }

        func removeMonitor() {
            if let monitor = keyDownMonitor {
                NSEvent.removeMonitor(monitor)
                keyDownMonitor = nil
            }
        }

        private func handleKeyDown(_ event: NSEvent) -> Bool {
            guard let window = self.window,
                window.isKeyWindow,
                window.attachedSheet == nil,
                NSApp.modalWindow == nil
            else {
                return false
            }
            guard event.window == nil || event.window === window else {
                return false
            }
            guard
                OverlayEscapeKeyPolicy.shouldDismiss(
                    keyCode: event.keyCode,
                    modifierFlags: event.modifierFlags
                )
            else {
                return false
            }
            onEscape?()
            return true
        }
    }
}
