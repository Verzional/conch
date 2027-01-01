import AppKit
import SwiftUI

@MainActor
struct WindowBackgroundSync: NSViewRepresentable {
    let backgroundColor: NSColor
    var appearanceName: NSAppearance.Name = .darkAqua
    var backgroundOpacity: Double = ConchConfig.fallbackBackgroundOpacity
    var backgroundBlur: Bool = false
    var cornerRadius: CGFloat = 0

    func makeNSView(context: Context) -> SyncView {
        SyncView(
            backgroundColor: backgroundColor,
            appearanceName: appearanceName,
            backgroundOpacity: backgroundOpacity,
            backgroundBlur: backgroundBlur,
            cornerRadius: cornerRadius
        )
    }

    func updateNSView(_ nsView: SyncView, context: Context) {
        nsView.update(
            backgroundColor: backgroundColor,
            appearanceName: appearanceName,
            backgroundOpacity: backgroundOpacity,
            backgroundBlur: backgroundBlur,
            cornerRadius: cornerRadius
        )
    }

    @MainActor
    final class NonInteractiveVisualEffectView: NSVisualEffectView {
        override func hitTest(_ point: NSPoint) -> NSView? {
            nil
        }
    }

    @MainActor
    final class SyncView: NSView {
        var backgroundColor: NSColor {
            didSet { apply() }
        }

        var appearanceName: NSAppearance.Name {
            didSet { apply() }
        }

        var backgroundOpacity: Double {
            didSet { apply() }
        }

        var backgroundBlur: Bool {
            didSet { apply() }
        }

        var cornerRadius: CGFloat {
            didSet { apply() }
        }

        private var blurEffectView: NonInteractiveVisualEffectView?
        var isBlurEffectActive: Bool { blurEffectView != nil }

        init(
            backgroundColor: NSColor,
            appearanceName: NSAppearance.Name,
            backgroundOpacity: Double = ConchConfig.fallbackBackgroundOpacity,
            backgroundBlur: Bool = false,
            cornerRadius: CGFloat = 0
        ) {
            self.backgroundColor = backgroundColor
            self.appearanceName = appearanceName
            self.backgroundOpacity = backgroundOpacity
            self.backgroundBlur = backgroundBlur
            self.cornerRadius = cornerRadius
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError()
        }

        func update(
            backgroundColor: NSColor,
            appearanceName: NSAppearance.Name,
            backgroundOpacity: Double,
            backgroundBlur: Bool,
            cornerRadius: CGFloat = 0
        ) {
            self.backgroundColor = backgroundColor
            self.appearanceName = appearanceName
            self.backgroundOpacity = backgroundOpacity
            self.backgroundBlur = backgroundBlur
            self.cornerRadius = cornerRadius
        }

        override func hitTest(_ point: NSPoint) -> NSView? {
            nil
        }

        override func layout() {
            super.layout()
            blurEffectView?.frame = bounds
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            apply()
        }

        private func apply() {
            guard let window else { return }
            let clampedOpacity = ConchConfig.clampedBackgroundOpacity(backgroundOpacity)
            let isOpaque = clampedOpacity >= 0.999
            let usesRoundedMask = cornerRadius > 0
            let targetOpaque = usesRoundedMask ? false : isOpaque
            let targetBackgroundColor: NSColor =
                usesRoundedMask
                ? .clear
                : (isOpaque ? backgroundColor : backgroundColor.withAlphaComponent(clampedOpacity))
            let targetAppearance = NSAppearance(named: appearanceName)

            if window.isOpaque != targetOpaque {
                window.isOpaque = targetOpaque
            }
            if window.backgroundColor != targetBackgroundColor {
                window.backgroundColor = targetBackgroundColor
            }
            if window.appearance?.name != appearanceName {
                window.appearance = targetAppearance
            }

            let shouldEnableBlur = !isOpaque && backgroundBlur
            if shouldEnableBlur {
                let effectView: NonInteractiveVisualEffectView
                if let existing = blurEffectView {
                    effectView = existing
                } else {
                    let created = NonInteractiveVisualEffectView(frame: bounds)
                    created.autoresizingMask = [.width, .height]
                    created.blendingMode = .behindWindow
                    created.material = .hudWindow
                    created.state = .active
                    addSubview(created)
                    blurEffectView = created
                    effectView = created
                }
                if effectView.frame != bounds {
                    effectView.frame = bounds
                }
                if effectView.appearance?.name != appearanceName {
                    effectView.appearance = targetAppearance
                }
                if usesRoundedMask {
                    effectView.wantsLayer = true
                    effectView.layer?.cornerRadius = cornerRadius
                    effectView.layer?.cornerCurve = .continuous
                    effectView.layer?.masksToBounds = true
                }
            } else if let existing = blurEffectView {
                existing.removeFromSuperview()
                blurEffectView = nil
            }

            if usesRoundedMask {
                window.invalidateShadow()
            }
        }
    }
}
