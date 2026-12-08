import AppKit
import SwiftUI

nonisolated enum TitlebarDoubleClickAction: Equatable, Sendable {
    case fill
    case zoom
    case minimize
    case none

    static func resolve(rawSetting: String?) -> TitlebarDoubleClickAction {
        guard let rawSetting else { return .fill }
        switch rawSetting.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "", "fill":
            return .fill
        case "maximize", "zoom":
            return .zoom
        case "minimize":
            return .minimize
        case "none":
            return .none
        default:
            return .fill
        }
    }
}

nonisolated enum TitlebarFillCalculator {
    static let tolerance: CGFloat = 4

    struct FillTransition: Equatable, Sendable {
        let targetFrame: CGRect
        let savedPreFillFrame: CGRect?
    }

    static func isApproximatelyEqual(
        _ lhs: CGRect,
        _ rhs: CGRect,
        tolerance: CGFloat = tolerance
    ) -> Bool {
        abs(lhs.minX - rhs.minX) <= tolerance
            && abs(lhs.minY - rhs.minY) <= tolerance
            && abs(lhs.width - rhs.width) <= tolerance
            && abs(lhs.height - rhs.height) <= tolerance
    }

    static func fallbackRestoreFrame(
        visibleFrame: CGRect,
        minSize: CGSize = CGSize(width: 780, height: 500)
    ) -> CGRect {
        let width = min(visibleFrame.width, max(minSize.width, floor(visibleFrame.width * 0.72)))
        let height = min(
            visibleFrame.height, max(minSize.height, floor(visibleFrame.height * 0.78)))
        let x = visibleFrame.minX + floor((visibleFrame.width - width) / 2)
        let y = visibleFrame.minY + floor((visibleFrame.height - height) / 2)
        return CGRect(x: x, y: y, width: width, height: height)
    }

    static func nextFillTransition(
        currentFrame: CGRect,
        visibleFrame: CGRect,
        savedPreFillFrame: CGRect?,
        minSize: CGSize = CGSize(width: 780, height: 500),
        tolerance: CGFloat = tolerance
    ) -> FillTransition {
        if isApproximatelyEqual(currentFrame, visibleFrame, tolerance: tolerance) {
            if let savedPreFillFrame,
                !isApproximatelyEqual(savedPreFillFrame, visibleFrame, tolerance: tolerance)
            {
                return FillTransition(targetFrame: savedPreFillFrame, savedPreFillFrame: nil)
            }
            let fallback = fallbackRestoreFrame(visibleFrame: visibleFrame, minSize: minSize)
            return FillTransition(targetFrame: fallback, savedPreFillFrame: nil)
        }
        return FillTransition(targetFrame: visibleFrame, savedPreFillFrame: currentFrame)
    }
}

@MainActor
struct TitlebarDragRegion: NSViewRepresentable {
    func makeNSView(context: Context) -> DragRegionView {
        DragRegionView()
    }

    func updateNSView(_ nsView: DragRegionView, context: Context) {}

    @MainActor
    final class DragRegionView: NSView {
        private static let savedPreFillFrames = NSMapTable<NSWindow, NSValue>.weakToStrongObjects()

        private var pendingMouseDownEvent: NSEvent?

        override var mouseDownCanMoveWindow: Bool { false }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
            true
        }

        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 {
                pendingMouseDownEvent = nil
                handleDoubleClick()
                return
            }

            pendingMouseDownEvent = event.clickCount == 1 ? event : nil
        }

        override func mouseDragged(with event: NSEvent) {
            guard let mouseDownEvent = pendingMouseDownEvent else { return }
            pendingMouseDownEvent = nil
            window?.performDrag(with: mouseDownEvent)
        }

        override func mouseUp(with event: NSEvent) {
            pendingMouseDownEvent = nil
        }

        private func handleDoubleClick() {
            guard let window, !window.styleMask.contains(.fullScreen) else { return }

            let action = TitlebarDoubleClickAction.resolve(
                rawSetting: UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick")
            )

            switch action {
            case .fill:
                guard let screen = window.screen ?? NSScreen.main else { return }
                let saved = Self.savedPreFillFrames.object(forKey: window)?.rectValue
                let transition = TitlebarFillCalculator.nextFillTransition(
                    currentFrame: window.frame,
                    visibleFrame: screen.visibleFrame,
                    savedPreFillFrame: saved,
                    minSize: window.minSize
                )
                if let nextSaved = transition.savedPreFillFrame {
                    Self.savedPreFillFrames.setObject(NSValue(rect: nextSaved), forKey: window)
                } else {
                    Self.savedPreFillFrames.removeObject(forKey: window)
                }
                window.setFrame(transition.targetFrame, display: true, animate: true)

            case .zoom:
                window.performZoom(nil)

            case .minimize:
                window.performMiniaturize(nil)

            case .none:
                break
            }
        }
    }
}
