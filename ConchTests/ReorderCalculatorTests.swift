import CoreGraphics
import Testing

@testable import Conch

struct ReorderCalculatorTests {
    @Test func uniformTabWidthsSwapAtMidpointWithZeroDriftCompensation() {
        let sizes: [CGFloat] = [100, 100, 100]
        let spacing: CGFloat = 4

        // Before crossing tab 1's midpoint (slot 1 is 104...204, mid = 154; trailing = origin + 100).
        let beforeSwap = ReorderCalculator.compute(
            sizes: sizes,
            spacing: spacing,
            startIndex: 0,
            currentIndex: 0,
            translation: 53
        )
        #expect(beforeSwap.targetIndex == 0)
        #expect(beforeSwap.visualOffset == 53)

        // Crossing midpoint at translation = 55 -> triggers swap to index 1.
        let atSwap = ReorderCalculator.compute(
            sizes: sizes,
            spacing: spacing,
            startIndex: 0,
            currentIndex: 0,
            translation: 55
        )
        #expect(atSwap.targetIndex == 1)
        #expect(atSwap.visualOffset == 55)

        // Immediately after swapping to currentIndex = 1 with the exact same translation = 55:
        // visual position before swap = 0 + 55 = 55; after swap = 104 + (-49) = 55 (zero drift!).
        let afterSwap = ReorderCalculator.compute(
            sizes: sizes,
            spacing: spacing,
            startIndex: 0,
            currentIndex: 1,
            translation: 55
        )
        #expect(afterSwap.targetIndex == 1)
        #expect(afterSwap.visualOffset == -49)
        let visualBefore = ReorderCalculator.slotOrigin(at: 0, sizes: sizes, spacing: spacing)
            + atSwap.visualOffset
        let visualAfter = ReorderCalculator.slotOrigin(at: 1, sizes: sizes, spacing: spacing)
            + afterSwap.visualOffset
        #expect(abs(visualBefore - visualAfter) < 0.001)
    }

    @Test func clampsDesiredOriginAtStartAndEndBoundaries() {
        let sizes: [CGFloat] = [100, 100, 100]
        let spacing: CGFloat = 4

        // Dragging index 0 far to the left clamps at origin 0.
        let clampedLeft = ReorderCalculator.compute(
            sizes: sizes,
            spacing: spacing,
            startIndex: 0,
            currentIndex: 0,
            translation: -200
        )
        #expect(clampedLeft.targetIndex == 0)
        #expect(clampedLeft.visualOffset == 0)

        // Dragging index 0 far to the right clamps at maxOrigin = 308 - 100 = 208.
        let clampedRight = ReorderCalculator.compute(
            sizes: sizes,
            spacing: spacing,
            startIndex: 0,
            currentIndex: 0,
            translation: 500
        )
        #expect(clampedRight.targetIndex == 2)
        #expect(clampedRight.visualOffset == 208)

        // Once swapped to index 2 (origin 208), same translation = 500 yields visualOffset == 0.
        let settledRight = ReorderCalculator.compute(
            sizes: sizes,
            spacing: spacing,
            startIndex: 0,
            currentIndex: 2,
            translation: 500
        )
        #expect(settledRight.targetIndex == 2)
        #expect(settledRight.visualOffset == 0)
    }

    @Test func mixedWorkspaceHeightsSwapCleanlyWithZeroDriftAndNoOscillation() {
        // Non-Git row (30pt), Git row (50pt), Non-Git row (30pt), spacing 2pt.
        let initialSizes: [CGFloat] = [30, 50, 30]
        let spacing: CGFloat = 2

        // Dragging the 50pt Git row (startIndex 1, origin 32) upward by -18 -> desiredOrigin = 14.
        // Slot 0 midpoint is 15 -> 14 < 15 triggers swap to index 0!
        let tallMovingUp = ReorderCalculator.compute(
            sizes: initialSizes,
            spacing: spacing,
            startIndex: 1,
            currentIndex: 1,
            translation: -18
        )
        #expect(tallMovingUp.targetIndex == 0)
        #expect(tallMovingUp.visualOffset == -18)

        // After swap, array is [50, 30, 30], currentIndex = 0, startIndex = 1.
        // Reconstructed startOrigin is still 32, so desiredOrigin = 14, currentOrigin = 0 -> visualOffset = +14.
        let afterTallSwap = ReorderCalculator.compute(
            sizes: [50, 30, 30],
            spacing: spacing,
            startIndex: 1,
            currentIndex: 0,
            translation: -18
        )
        #expect(afterTallSwap.targetIndex == 0)
        #expect(afterTallSwap.visualOffset == 14)

        let visualBefore =
            ReorderCalculator.slotOrigin(at: 1, sizes: initialSizes, spacing: spacing)
            + tallMovingUp.visualOffset
        let visualAfter =
            ReorderCalculator.slotOrigin(at: 0, sizes: [50, 30, 30], spacing: spacing)
            + afterTallSwap.visualOffset
        #expect(abs(visualBefore - visualAfter) < 0.001)

        // Dragging the 30pt non-Git row (startIndex 0, origin 0) downward past the 50pt Git row
        // (origin 32, mid 57): trailing = origin + 30 > 57 -> triggers at translation = 28.
        let shortMovingDown = ReorderCalculator.compute(
            sizes: initialSizes,
            spacing: spacing,
            startIndex: 0,
            currentIndex: 0,
            translation: 28
        )
        #expect(shortMovingDown.targetIndex == 1)

        // After swap to [50, 30, 30] (currentIndex 1, origin 52):
        // visualOffset = 28 - 52 = -24 -> visual position = 52 - 24 = 28 (zero drift, no bounce-back!).
        let afterShortSwap = ReorderCalculator.compute(
            sizes: [50, 30, 30],
            spacing: spacing,
            startIndex: 0,
            currentIndex: 1,
            translation: 28
        )
        #expect(afterShortSwap.targetIndex == 1)
        #expect(afterShortSwap.visualOffset == -24)
    }

    @Test func tabReorderLayoutComputesLeftToRightAndRightToLeftOffsetsAndRestingSlot() {
        let spacing: CGFloat = 4
        let frames = [
            TabSlotFrame(minX: 0, width: 100),
            TabSlotFrame(minX: 104, width: 100),
            TabSlotFrame(minX: 208, width: 100),
        ]

        // 1. Left-to-right drag of tab 0 past tab 1's midpoint (mid = 154; dragged live mid = delta + 50).
        let midStep = TabReorderLayout.compute(
            frames: frames,
            spacing: spacing,
            draggedStartIndex: 0,
            rawDeltaX: 110
        )
        #expect(midStep.clampedDeltaX == 110)
        #expect(midStep.targetIndex == 1)
        #expect(midStep.siblingOffsets == [0, -104, 0])
        #expect(midStep.restingOffsetX == 104)

        // 2. Dragging tab 0 far right clamps cleanly at last slot (208) and shifts tabs 1 & 2 left.
        let clampedRight = TabReorderLayout.compute(
            frames: frames,
            spacing: spacing,
            draggedStartIndex: 0,
            rawDeltaX: 500
        )
        #expect(clampedRight.clampedDeltaX == 208)
        #expect(clampedRight.targetIndex == 2)
        #expect(clampedRight.siblingOffsets == [0, -104, -104])
        #expect(clampedRight.restingOffsetX == 208)

        // 3. Right-to-left drag of tab 2 past tab 0's midpoint clamps at -208 and shifts tabs 0 & 1 right.
        let clampedLeft = TabReorderLayout.compute(
            frames: frames,
            spacing: spacing,
            draggedStartIndex: 2,
            rawDeltaX: -400
        )
        #expect(clampedLeft.clampedDeltaX == -208)
        #expect(clampedLeft.targetIndex == 0)
        #expect(clampedLeft.siblingOffsets == [104, 104, 0])
        #expect(clampedLeft.restingOffsetX == -208)

        // 4. Small drag within own slot keeps targetIndex unchanged and restingOffsetX == 0.
        let tinyDrag = TabReorderLayout.compute(
            frames: frames,
            spacing: spacing,
            draggedStartIndex: 1,
            rawDeltaX: 20
        )
        #expect(tinyDrag.targetIndex == 1)
        #expect(tinyDrag.siblingOffsets == [0, 0, 0])
        #expect(tinyDrag.restingOffsetX == 0)
    }
}
