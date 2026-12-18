import AppKit
import SwiftUI

@MainActor
struct WindowBackgroundSync: NSViewRepresentable {
    let backgroundColor: NSColor
    var appearanceName: NSAppearance.Name = .darkAqua

    func makeNSView(context: Context) -> SyncView {
        SyncView(backgroundColor: backgroundColor, appearanceName: appearanceName)
    }

    func updateNSView(_ nsView: SyncView, context: Context) {
        nsView.backgroundColor = backgroundColor
        nsView.appearanceName = appearanceName
    }

    @MainActor
    final class SyncView: NSView {
        var backgroundColor: NSColor {
            didSet { apply() }
        }

        var appearanceName: NSAppearance.Name {
            didSet { apply() }
        }

        init(backgroundColor: NSColor, appearanceName: NSAppearance.Name) {
            self.backgroundColor = backgroundColor
            self.appearanceName = appearanceName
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
            guard let window else { return }
            if window.backgroundColor != backgroundColor {
                window.backgroundColor = backgroundColor
            }
            if window.appearance?.name != appearanceName {
                window.appearance = NSAppearance(named: appearanceName)
            }
        }
    }
}
