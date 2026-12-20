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
        let visualBefore =
            ReorderCalculator.slotOrigin(at: 0, sizes: sizes, spacing: spacing)
            + atSwap.visualOffset
        let visualAfter =
            ReorderCalculator.slotOrigin(at: 1, sizes: sizes, spacing: spacing)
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

    @Test func tabReorderLayoutComputesUniformOffsetsClampingAndExactResidual() {
        let tabWidth: CGFloat = 100
        let spacing: CGFloat = 4
        let stride = tabWidth + spacing  // 104

        // 1. Left-to-right drag of tab 0 past midpoint of tab 1 (`rawDeltaX = 70` -> `70 / 104 = 0.67` -> targetIndex 1).
        let stepRight = TabReorderLayout.compute(
            tabCount: 3,
            startIndex: 0,
            tabWidth: tabWidth,
            spacing: spacing,
            rawDeltaX: 70
        )
        #expect(stepRight.clampedDeltaX == 70)
        #expect(stepRight.targetIndex == 1)
        #expect(stepRight.siblingOffsets == [0, -104, 0])
        #expect(stepRight.residualOffsetAfterCommit == -34)
        // Exact visual continuity invariant: newSlotOrigin + residual == oldSlotOrigin + clampedDeltaX
        #expect(
            CGFloat(stepRight.targetIndex) * stride + stepRight.residualOffsetAfterCommit
                == CGFloat(0) * stride + stepRight.clampedDeltaX
        )

        // 2. Dragging tab 0 far right clamps cleanly at index 2 (`maxDelta = 208`, residual = 0).
        let clampedRight = TabReorderLayout.compute(
            tabCount: 3,
            startIndex: 0,
            tabWidth: tabWidth,
            spacing: spacing,
            rawDeltaX: 500
        )
        #expect(clampedRight.clampedDeltaX == 208)
        #expect(clampedRight.targetIndex == 2)
        #expect(clampedRight.siblingOffsets == [0, -104, -104])
        #expect(clampedRight.residualOffsetAfterCommit == 0)

        // 3. Right-to-left drag of tab 2 past tab 0 clamps at `-208` and shifts tabs 0 & 1 right.
        let clampedLeft = TabReorderLayout.compute(
            tabCount: 3,
            startIndex: 2,
            tabWidth: tabWidth,
            spacing: spacing,
            rawDeltaX: -400
        )
        #expect(clampedLeft.clampedDeltaX == -208)
        #expect(clampedLeft.targetIndex == 0)
        #expect(clampedLeft.siblingOffsets == [104, 104, 0])
        #expect(clampedLeft.residualOffsetAfterCommit == 0)

        // 4. Right-to-left partial drag of tab 2 (`rawDeltaX = -80` -> targetIndex 1, residual = +24).
        let stepLeft = TabReorderLayout.compute(
            tabCount: 3,
            startIndex: 2,
            tabWidth: tabWidth,
            spacing: spacing,
            rawDeltaX: -80
        )
        #expect(stepLeft.clampedDeltaX == -80)
        #expect(stepLeft.targetIndex == 1)
        #expect(stepLeft.siblingOffsets == [0, 104, 0])
        #expect(stepLeft.residualOffsetAfterCommit == 24)
        #expect(
            CGFloat(stepLeft.targetIndex) * stride + stepLeft.residualOffsetAfterCommit
                == CGFloat(2) * stride + stepLeft.clampedDeltaX
        )

        // 5. Small drag within own slot keeps targetIndex unchanged and residual equals clampedDeltaX.
        let tinyDrag = TabReorderLayout.compute(
            tabCount: 3,
            startIndex: 1,
            tabWidth: tabWidth,
            spacing: spacing,
            rawDeltaX: 20
        )
        #expect(tinyDrag.targetIndex == 1)
        #expect(tinyDrag.siblingOffsets == [0, 0, 0])
        #expect(tinyDrag.residualOffsetAfterCommit == 20)
    }
}
