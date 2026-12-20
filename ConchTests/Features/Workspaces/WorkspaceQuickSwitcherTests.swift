import Foundation
import Testing

@testable import Conch

struct WorkspaceQuickSwitcherTests {
    private let alpha = WorkspaceMatcher.Candidate(
        id: UUID(), name: "alpha", path: "/code/alpha")
    private let alphabet = WorkspaceMatcher.Candidate(
        id: UUID(), name: "alphabet", path: "/code/alphabet")
    private let beta = WorkspaceMatcher.Candidate(
        id: UUID(), name: "beta", path: "/work/alpha-tools/beta")
    private let gamma = WorkspaceMatcher.Candidate(
        id: UUID(), name: "gamma-ray", path: "/code/gamma-ray")

    private var all: [WorkspaceMatcher.Candidate] { [beta, alphabet, alpha, gamma] }

    @Test func emptyQueryKeepsOriginalOrder() {
        #expect(WorkspaceMatcher.filter(all, query: "") == all.map(\.id))
        #expect(WorkspaceMatcher.filter(all, query: "   ") == all.map(\.id))
    }

    @Test func ranksExactThenPrefixThenSubstringThenPath() {
        let ids = WorkspaceMatcher.filter(all, query: "ALPHA")
        #expect(ids == [alpha.id, alphabet.id, beta.id])
    }

    @Test func matchesSubstringInName() {
        #expect(WorkspaceMatcher.filter(all, query: "ray") == [gamma.id])
    }

    @Test func matchesOrderedSubsequenceOnName() {
        #expect(WorkspaceMatcher.filter(all, query: "gmr") == [gamma.id])
    }

    @Test func noMatchReturnsEmpty() {
        #expect(WorkspaceMatcher.filter(all, query: "zzz").isEmpty)
    }

    @Test func filtersOpenAndRecentWorkspaces() {
        let recentAlpha = URL(fileURLWithPath: "/archive/alpha-old")
        let recentDelta = URL(fileURLWithPath: "/archive/delta")

        let empty = WorkspaceMatcher.filter(open: all, recent: [recentAlpha, recentDelta], query: "")
        #expect(empty.open == all.map(\.id))
        #expect(empty.recent == [recentAlpha, recentDelta])

        let both = WorkspaceMatcher.filter(
            open: all, recent: [recentAlpha, recentDelta], query: "alpha")
        #expect(both.open == [alpha.id, alphabet.id, beta.id])
        #expect(both.recent == [recentAlpha])

        let recentOnly = WorkspaceMatcher.filter(
            open: all, recent: [recentAlpha, recentDelta], query: "delt")
        #expect(recentOnly.open.isEmpty)
        #expect(recentOnly.recent == [recentDelta])
    }

    @Test func abbreviatesHomePath() {
        #expect(PathDisplayFormatter.abbreviatedPath("/hm/me/code", homePath: "/hm/me") == "~/code")
        #expect(PathDisplayFormatter.abbreviatedPath("/hm/me", homePath: "/hm/me/") == "~")
        #expect(
            PathDisplayFormatter.abbreviatedPath("/hm/meh/code", homePath: "/hm/me")
                == "/hm/meh/code")
        #expect(PathDisplayFormatter.abbreviatedPath("/opt/x", homePath: "/hm/me") == "/opt/x")
    }

    @Test func selectionMovementClampsAndWrapsAcrossEntries() {
        #expect(WorkspaceQuickSwitcherSelection.clampedIndex(3, count: 0) == 0)
        #expect(WorkspaceQuickSwitcherSelection.clampedIndex(-2, count: 4) == 0)
        #expect(WorkspaceQuickSwitcherSelection.clampedIndex(9, count: 4) == 3)
        #expect(WorkspaceQuickSwitcherSelection.clampedIndex(2, count: 4) == 2)

        #expect(WorkspaceQuickSwitcherSelection.movedIndex(from: 0, by: 1, count: 0) == 0)
        #expect(WorkspaceQuickSwitcherSelection.movedIndex(from: 0, by: 1, count: 1) == 0)
        #expect(WorkspaceQuickSwitcherSelection.movedIndex(from: 0, by: -1, count: 1) == 0)

        #expect(WorkspaceQuickSwitcherSelection.movedIndex(from: 0, by: 1, count: 3) == 1)
        #expect(WorkspaceQuickSwitcherSelection.movedIndex(from: 2, by: 1, count: 3) == 0)
        #expect(WorkspaceQuickSwitcherSelection.movedIndex(from: 0, by: -1, count: 3) == 2)
        #expect(WorkspaceQuickSwitcherSelection.movedIndex(from: 1, by: -1, count: 3) == 0)
        #expect(WorkspaceQuickSwitcherSelection.movedIndex(from: 10, by: 1, count: 3) == 0)
        #expect(WorkspaceQuickSwitcherSelection.movedIndex(from: -5, by: -1, count: 3) == 2)
    }
}
