import AppKit
import CoreGraphics
import Testing

@testable import Conch

struct WindowFullScreenReaderTests {
    @Test func attachesGuardOnlyInFullScreenOnProMotionDisplays() {
        #expect(
            !FullScreenCompositorPolicy.shouldAttachDirectScanoutGuard(
                isFullScreen: false,
                maximumFramesPerSecond: 120
            )
        )
        #expect(
            !FullScreenCompositorPolicy.shouldAttachDirectScanoutGuard(
                isFullScreen: false,
                maximumFramesPerSecond: 60
            )
        )
        #expect(
            !FullScreenCompositorPolicy.shouldAttachDirectScanoutGuard(
                isFullScreen: true,
                maximumFramesPerSecond: 60
            )
        )
        #expect(
            !FullScreenCompositorPolicy.shouldAttachDirectScanoutGuard(
                isFullScreen: true,
                isTransitioningFullScreen: true,
                maximumFramesPerSecond: 120
            )
        )
        #expect(
            FullScreenCompositorPolicy.shouldAttachDirectScanoutGuard(
                isFullScreen: true,
                maximumFramesPerSecond: 120
            )
        )
    }

    @Test func positionsGuardWindowAtBottomRightOfHostFrame() {
        let hostFrame = CGRect(x: 100, y: 50, width: 1512, height: 982)
        let guardFrame = FullScreenCompositorPolicy.guardFrame(for: hostFrame)

        #expect(guardFrame == CGRect(x: 1610, y: 50, width: 2, height: 2))
    }

    @Test @MainActor func guardWindowNeverStealsFocusOrMouseEvents() {
        let guardWindow = DirectScanoutGuardWindow()

        #expect(!guardWindow.canBecomeKey)
        #expect(!guardWindow.canBecomeMain)
        #expect(guardWindow.ignoresMouseEvents)
        #expect(!guardWindow.isOpaque)
        #expect(!guardWindow.hasShadow)
        #expect(guardWindow.isExcludedFromWindowsMenu)
        #expect(!guardWindow.isReleasedWhenClosed)
        #expect(guardWindow.backgroundColor.alphaComponent > 0)
        #expect(guardWindow.collectionBehavior.contains(.fullScreenAuxiliary))
        #expect(guardWindow.collectionBehavior.contains(.ignoresCycle))
        #expect(guardWindow.collectionBehavior.contains(.transient))
        #expect(guardWindow.collectionBehavior.contains(.stationary))
    }
}
