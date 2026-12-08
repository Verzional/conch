import CoreGraphics

/// Pure tab-strip sizing: decides tab width, whether `⌘1–9` hints show, and when to scroll.
nonisolated struct TabBarLayout: Equatable, Sendable {
    static let minTabWidth: CGFloat = 84
    static let maxTabWidth: CGFloat = 170
    static let shortcutHintThreshold: CGFloat = 120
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
