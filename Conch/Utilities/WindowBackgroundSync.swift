import AppKit
import SwiftUI

@MainActor
struct WindowBackgroundSync: NSViewRepresentable {
    let backgroundColor: NSColor

    func makeNSView(context: Context) -> SyncView {
        SyncView(backgroundColor: backgroundColor)
    }

    func updateNSView(_ nsView: SyncView, context: Context) {
        nsView.backgroundColor = backgroundColor
    }

    @MainActor
    final class SyncView: NSView {
        var backgroundColor: NSColor {
            didSet { apply() }
        }

        init(backgroundColor: NSColor) {
            self.backgroundColor = backgroundColor
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            apply()
        }

        private func apply() {
            guard let window, window.backgroundColor != backgroundColor else { return }
            window.backgroundColor = backgroundColor
        }
    }
}
