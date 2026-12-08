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

    @Test func abbreviatesHomePath() {
        #expect(WorkspaceMatcher.abbreviatedPath("/hm/me/code", homePath: "/hm/me") == "~/code")
        #expect(WorkspaceMatcher.abbreviatedPath("/hm/me", homePath: "/hm/me/") == "~")
        #expect(
            WorkspaceMatcher.abbreviatedPath("/hm/meh/code", homePath: "/hm/me") == "/hm/meh/code")
        #expect(WorkspaceMatcher.abbreviatedPath("/opt/x", homePath: "/hm/me") == "/opt/x")
    }
}
