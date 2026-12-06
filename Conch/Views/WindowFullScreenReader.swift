import AppKit
import SwiftUI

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

    final class ObserverView: NSView {
        var onChange: (Bool) -> Void
        private weak var observedWindow: NSWindow?

        init(onChange: @escaping (Bool) -> Void) {
            self.onChange = onChange
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard observedWindow !== window else { return }

            if let oldWindow = observedWindow {
                NotificationCenter.default.removeObserver(
                    self,
                    name: NSWindow.willEnterFullScreenNotification,
                    object: oldWindow
                )
                NotificationCenter.default.removeObserver(
                    self,
                    name: NSWindow.willExitFullScreenNotification,
                    object: oldWindow
                )
            }

            observedWindow = window

            guard let window else { return }
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(handleWillEnterFullScreen),
                name: NSWindow.willEnterFullScreenNotification,
                object: window
            )
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(handleWillExitFullScreen),
                name: NSWindow.willExitFullScreenNotification,
                object: window
            )

            let currentlyFullScreen = window.styleMask.contains(.fullScreen)
            Task { @MainActor [weak self] in
                self?.onChange(currentlyFullScreen)
            }
        }

        @objc private func handleWillEnterFullScreen() {
            onChange(true)
        }

        @objc private func handleWillExitFullScreen() {
            onChange(false)
        }
    }
}
