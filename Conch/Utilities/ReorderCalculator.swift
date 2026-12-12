import CoreGraphics

/// Pure 1D direct-manipulation reorder math for vertical lists (workspaces) and
/// horizontal strips (tabs).
///
/// Reconstructs the initial slot origin from `startIndex` so live swaps mid-drag
/// never introduce drift or feedback loops, even when items have mixed sizes.
nonisolated enum ReorderCalculator {
    struct Result: Equatable, Sendable {
        let visualOffset: CGFloat
        let targetIndex: Int
    }

    static func slotOrigin(at index: Int, sizes: [CGFloat], spacing: CGFloat) -> CGFloat {
        guard index > 0, !sizes.isEmpty else { return 0 }
        let clampedIndex = min(index, sizes.count)
        var origin: CGFloat = 0
        for i in 0..<clampedIndex {
            origin += sizes[i] + spacing
        }
        return origin
    }

    static func compute(
        sizes: [CGFloat],
        spacing: CGFloat,
        startIndex: Int,
        currentIndex: Int,
        translation: CGFloat
    ) -> Result {
        guard sizes.indices.contains(startIndex),
            sizes.indices.contains(currentIndex)
        else {
            return Result(visualOffset: 0, targetIndex: currentIndex)
        }

        let draggedSize = sizes[currentIndex]

        var initialSizes = sizes
        if currentIndex != startIndex {
            let moved = initialSizes.remove(at: currentIndex)
            initialSizes.insert(moved, at: startIndex)
        }

        let startOrigin = slotOrigin(at: startIndex, sizes: initialSizes, spacing: spacing)
        let currentOrigin = slotOrigin(at: currentIndex, sizes: sizes, spacing: spacing)

        let totalExtent =
            sizes.reduce(0, +) + spacing * CGFloat(max(0, sizes.count - 1))
        let maxOrigin = max(0, totalExtent - draggedSize)
        let clampedDesiredOrigin = min(max(startOrigin + translation, 0), maxOrigin)
        let visualOffset = clampedDesiredOrigin - currentOrigin

        var targetIndex = currentIndex
        if clampedDesiredOrigin > currentOrigin {
            let draggedTrailing = clampedDesiredOrigin + draggedSize
            var probe = currentIndex + 1
            while probe < sizes.count {
                let probeMid =
                    slotOrigin(at: probe, sizes: sizes, spacing: spacing) + sizes[probe] / 2
                if draggedTrailing > probeMid {
                    targetIndex = probe
                    probe += 1
                } else {
                    break
                }
            }
        } else if clampedDesiredOrigin < currentOrigin {
            var probe = currentIndex - 1
            while probe >= 0 {
                let probeMid =
                    slotOrigin(at: probe, sizes: sizes, spacing: spacing) + sizes[probe] / 2
                if clampedDesiredOrigin < probeMid {
                    targetIndex = probe
                    probe -= 1
                } else {
                    break
                }
            }
        }

        return Result(visualOffset: visualOffset, targetIndex: targetIndex)
    }
}
