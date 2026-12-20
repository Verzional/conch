import CoreGraphics
import Testing

@testable import Conch

struct TitlebarDoubleClickActionTests {
    @Test func defaultsToFillWhenUnsetOrBlank() {
        #expect(TitlebarDoubleClickAction.resolve(rawSetting: nil) == .fill)
        #expect(TitlebarDoubleClickAction.resolve(rawSetting: "") == .fill)
        #expect(TitlebarDoubleClickAction.resolve(rawSetting: "   ") == .fill)
        #expect(TitlebarDoubleClickAction.resolve(rawSetting: "unknown") == .fill)
    }

    @Test func mapsKnownAppleDoubleClickSettings() {
        #expect(TitlebarDoubleClickAction.resolve(rawSetting: "Fill") == .fill)
        #expect(TitlebarDoubleClickAction.resolve(rawSetting: "Maximize") == .zoom)
        #expect(TitlebarDoubleClickAction.resolve(rawSetting: "Zoom") == .zoom)
        #expect(TitlebarDoubleClickAction.resolve(rawSetting: "Minimize") == .minimize)
        #expect(TitlebarDoubleClickAction.resolve(rawSetting: "None") == .none)
        #expect(TitlebarDoubleClickAction.resolve(rawSetting: " maximize ") == .zoom)
    }
}

struct TitlebarFillCalculatorTests {
    private let visibleFrame = CGRect(x: 0, y: 25, width: 1440, height: 875)

    @Test func expandsToVisibleFrameAndSavesCurrentFrame() {
        let initial = CGRect(x: 120, y: 120, width: 960, height: 640)
        let transition = TitlebarFillCalculator.nextFillTransition(
            currentFrame: initial,
            visibleFrame: visibleFrame,
            savedPreFillFrame: nil
        )
        #expect(transition.targetFrame == visibleFrame)
        #expect(transition.savedPreFillFrame == initial)
    }

    @Test func restoresSavedPreFillFrameWithinTolerance() {
        let initial = CGRect(x: 120, y: 120, width: 960, height: 640)
        let nearlyFilled = CGRect(x: 2, y: 27, width: 1437, height: 872)
        let transition = TitlebarFillCalculator.nextFillTransition(
            currentFrame: nearlyFilled,
            visibleFrame: visibleFrame,
            savedPreFillFrame: initial
        )
        #expect(transition.targetFrame == initial)
        #expect(transition.savedPreFillFrame == nil)
    }

    @Test func usesCenteredFallbackWhenStartingAlreadyFilled() {
        let transition = TitlebarFillCalculator.nextFillTransition(
            currentFrame: visibleFrame,
            visibleFrame: visibleFrame,
            savedPreFillFrame: nil
        )
        #expect(transition.savedPreFillFrame == nil)
        #expect(transition.targetFrame.width < visibleFrame.width)
        #expect(transition.targetFrame.height < visibleFrame.height)
        #expect(transition.targetFrame.width >= 780)
        #expect(transition.targetFrame.height >= 500)
        #expect(
            abs(transition.targetFrame.midX - visibleFrame.midX) <= 1
        )
        #expect(
            abs(transition.targetFrame.midY - visibleFrame.midY) <= 1
        )
    }

    @Test func toleranceRejectsDifferencesBeyondThreshold() {
        let shifted = CGRect(x: 6, y: 25, width: 1440, height: 875)
        #expect(!TitlebarFillCalculator.isApproximatelyEqual(shifted, visibleFrame))

        let transition = TitlebarFillCalculator.nextFillTransition(
            currentFrame: shifted,
            visibleFrame: visibleFrame,
            savedPreFillFrame: CGRect(x: 100, y: 100, width: 800, height: 600)
        )
        #expect(transition.targetFrame == visibleFrame)
        #expect(transition.savedPreFillFrame == shifted)
    }

    @Test func fallbackRespectsSmallVisibleFrames() {
        let smallScreen = CGRect(x: 0, y: 0, width: 700, height: 480)
        let fallback = TitlebarFillCalculator.fallbackRestoreFrame(
            visibleFrame: smallScreen,
            minSize: CGSize(width: 780, height: 500)
        )
        #expect(fallback == smallScreen)
    }
}
