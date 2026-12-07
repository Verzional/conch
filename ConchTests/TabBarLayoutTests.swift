import CoreGraphics
import Testing

@testable import Conch

struct TabBarLayoutTests {
    @Test func spaciousShowsHintsAndCapsWidth() {
        let layout = TabBarLayout.compute(availableWidth: 800, tabCount: 3)
        #expect(layout.showShortcutHints)
        #expect(!layout.isOverflowing)
        #expect(layout.tabMaxWidth == 170)
    }

    @Test func tightHidesHintsButKeepsTabsVisible() {
        let layout = TabBarLayout.compute(availableWidth: 360, tabCount: 3)
        #expect(!layout.showShortcutHints)
        #expect(!layout.isOverflowing)
        #expect(layout.tabMaxWidth >= 84)
        #expect(layout.tabMaxWidth < 116)
    }

    @Test func overflowClampsToMinWidth() {
        let layout = TabBarLayout.compute(availableWidth: 250, tabCount: 3)
        #expect(!layout.showShortcutHints)
        #expect(layout.isOverflowing)
        #expect(layout.tabMaxWidth == 84)
    }

    @Test func zeroTabsAndZeroWidthAreSafe() {
        let empty = TabBarLayout.compute(availableWidth: 500, tabCount: 0)
        #expect(!empty.isOverflowing)
        #expect(empty.tabMaxWidth == 170)

        let collapsed = TabBarLayout.compute(availableWidth: 0, tabCount: 2)
        #expect(collapsed.isOverflowing)
        #expect(collapsed.tabMaxWidth == 84)
    }

    @Test func singleTabNeverOverflowsInNormalWindow() {
        let layout = TabBarLayout.compute(availableWidth: 400, tabCount: 1)
        #expect(!layout.isOverflowing)
        #expect(layout.showShortcutHints)
    }
}
