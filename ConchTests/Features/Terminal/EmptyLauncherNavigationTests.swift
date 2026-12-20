import Foundation
import Testing

@testable import Conch

struct EmptyLauncherNavigationTests {
    @Test func itemsWithoutRecentsIncludesOpenHome() {
        let items = EmptyLauncherNavigation.items(recentWorkspaceURLs: [])
        #expect(
            items == [
                .openWorkspace,
                .openHome,
                .keyboardShortcuts,
                .settings,
            ]
        )
    }

    @Test func itemsWithRecentsExcludesOpenHomeAndAppendsInOrder() {
        let first = URL(fileURLWithPath: "/tmp/alpha")
        let second = URL(fileURLWithPath: "/tmp/beta")

        let items = EmptyLauncherNavigation.items(recentWorkspaceURLs: [first, second])
        #expect(
            items == [
                .openWorkspace,
                .keyboardShortcuts,
                .settings,
                .recentWorkspace(first),
                .recentWorkspace(second),
            ]
        )
    }

    @Test func moveSelectionHandlesEmptyList() {
        #expect(EmptyLauncherNavigation.moveSelection(current: nil, count: 0, delta: 1) == nil)
        #expect(EmptyLauncherNavigation.moveSelection(current: nil, count: 0, delta: -1) == nil)
        #expect(EmptyLauncherNavigation.moveSelection(current: 0, count: 0, delta: 1) == nil)
    }

    @Test func moveSelectionStartsFromNilBasedOnDirection() {
        #expect(EmptyLauncherNavigation.moveSelection(current: nil, count: 4, delta: 1) == 0)
        #expect(EmptyLauncherNavigation.moveSelection(current: nil, count: 4, delta: -1) == 3)
    }

    @Test func moveSelectionWrapsAroundBothEnds() {
        #expect(EmptyLauncherNavigation.moveSelection(current: 3, count: 4, delta: 1) == 0)
        #expect(EmptyLauncherNavigation.moveSelection(current: 0, count: 4, delta: -1) == 3)
        #expect(EmptyLauncherNavigation.moveSelection(current: 1, count: 4, delta: 1) == 2)
        #expect(EmptyLauncherNavigation.moveSelection(current: 2, count: 4, delta: -1) == 1)
    }

    @Test func clampedSelectionHandlesShrinkAndEmpty() {
        #expect(EmptyLauncherNavigation.clampedSelection(nil, count: 5) == nil)
        #expect(EmptyLauncherNavigation.clampedSelection(2, count: 0) == nil)
        #expect(EmptyLauncherNavigation.clampedSelection(4, count: 3) == 2)
        #expect(EmptyLauncherNavigation.clampedSelection(-1, count: 3) == 0)
        #expect(EmptyLauncherNavigation.clampedSelection(1, count: 3) == 1)
    }
}
