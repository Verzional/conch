import CoreGraphics

// MARK: - Tab Bar Layout

/// Pure tab-strip sizing: decides tab width, whether `⌘1–9` hints show, and when to scroll.
nonisolated struct TabBarLayout: Equatable, Sendable {
    static let minTabWidth: CGFloat = 84
    static let maxTabWidth: CGFloat = 144
    static let shortcutHintThreshold: CGFloat = 112
    static let tabSpacing: CGFloat = 4
    static let addButtonReservedWidth: CGFloat = 28

    let tabMaxWidth: CGFloat
    let showShortcutHints: Bool
    let isOverflowing: Bool

    static func compute(availableWidth: CGFloat, tabCount: Int) -> TabBarLayout {
        guard tabCount > 0 else {
            return TabBarLayout(
                tabMaxWidth: maxTabWidth, showShortcutHints: true, isOverflowing: false)
        }

        let tabsBudget = max(0, availableWidth - addButtonReservedWidth)
        let totalSpacing = CGFloat(max(0, tabCount - 1)) * tabSpacing
        let perTabBudget = floor((tabsBudget - totalSpacing) / CGFloat(tabCount))

        if perTabBudget >= shortcutHintThreshold {
            return TabBarLayout(
                tabMaxWidth: min(maxTabWidth, perTabBudget),
                showShortcutHints: true,
                isOverflowing: false
            )
        }
        if perTabBudget >= minTabWidth {
            return TabBarLayout(
                tabMaxWidth: perTabBudget,
                showShortcutHints: false,
                isOverflowing: false
            )
        }
        return TabBarLayout(
            tabMaxWidth: minTabWidth,
            showShortcutHints: false,
            isOverflowing: true
        )
    }
}

// MARK: - Tab Reorder Layout

/// Pure uniform-width horizontal tab reorder layout calculator.
///
/// Computes clamped drag translation, target insertion index, sibling shift offsets,
/// and exact residual post-commit offset from uniform `tabWidth` + `spacing` so no
/// frame-measurement feedback loops or mid-drag array mutations ever happen.
nonisolated enum TabReorderLayout {
    struct Result: Equatable, Sendable {
        let clampedDeltaX: CGFloat
        let targetIndex: Int
        let siblingOffsets: [CGFloat]
        let residualOffsetAfterCommit: CGFloat
    }

    static func compute(
        tabCount: Int,
        startIndex: Int,
        tabWidth: CGFloat,
        spacing: CGFloat,
        rawDeltaX: CGFloat
    ) -> Result {
        guard tabCount > 0, startIndex >= 0, startIndex < tabCount else {
            return Result(
                clampedDeltaX: 0,
                targetIndex: max(0, min(startIndex, max(0, tabCount - 1))),
                siblingOffsets: Array(repeating: 0, count: max(0, tabCount)),
                residualOffsetAfterCommit: 0
            )
        }

        let stride = tabWidth + spacing
        guard stride > 0 else {
            return Result(
                clampedDeltaX: 0,
                targetIndex: startIndex,
                siblingOffsets: Array(repeating: 0, count: tabCount),
                residualOffsetAfterCommit: 0
            )
        }

        let minDelta = -CGFloat(startIndex) * stride
        let maxDelta = CGFloat(max(0, tabCount - 1 - startIndex)) * stride
        let clampedDeltaX = min(max(rawDeltaX, minDelta), maxDelta)
        let rawTarget = startIndex + Int((clampedDeltaX / stride).rounded())
        let targetIndex = min(max(rawTarget, 0), tabCount - 1)

        var siblingOffsets = Array(repeating: CGFloat(0), count: tabCount)
        if targetIndex > startIndex {
            for index in (startIndex + 1)...targetIndex {
                siblingOffsets[index] = -stride
            }
        } else if targetIndex < startIndex {
            for index in targetIndex..<startIndex {
                siblingOffsets[index] = stride
            }
        }

        let residualOffsetAfterCommit =
            clampedDeltaX - CGFloat(targetIndex - startIndex) * stride

        return Result(
            clampedDeltaX: clampedDeltaX,
            targetIndex: targetIndex,
            siblingOffsets: siblingOffsets,
            residualOffsetAfterCommit: residualOffsetAfterCommit
        )
    }
}
