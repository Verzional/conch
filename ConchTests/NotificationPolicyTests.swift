import Foundation
import Testing

@testable import Conch

struct NotificationPolicyTests {
    @Test func deliveryPolicyRespectsEnabledAppAndTabActivity() {
        // Active tab while Conch is frontmost must stay silent.
        #expect(
            !TerminalNotificationPolicy.shouldDeliver(
                notificationsEnabled: true, isAppActive: true, isTabActive: true)
        )

        // Unfocused app -> always notify (active or inactive tab) when enabled.
        #expect(
            TerminalNotificationPolicy.shouldDeliver(
                notificationsEnabled: true, isAppActive: false, isTabActive: true)
        )
        #expect(
            TerminalNotificationPolicy.shouldDeliver(
                notificationsEnabled: true, isAppActive: false, isTabActive: false)
        )

        // Background tab (or active tab in a non-key window) while Conch is frontmost -> notify when enabled.
        #expect(
            TerminalNotificationPolicy.shouldDeliver(
                notificationsEnabled: true, isAppActive: true, isTabActive: false)
        )
        let isFrontmostTabInNonKeyWindow = true && false
        #expect(
            TerminalNotificationPolicy.shouldDeliver(
                notificationsEnabled: true,
                isAppActive: true,
                isTabActive: isFrontmostTabInNonKeyWindow
            )
        )

        // Disabled -> never notify.
        #expect(
            !TerminalNotificationPolicy.shouldDeliver(
                notificationsEnabled: false, isAppActive: false, isTabActive: false)
        )
        #expect(
            !TerminalNotificationPolicy.shouldDeliver(
                notificationsEnabled: false, isAppActive: true, isTabActive: false)
        )
    }

    @Test func commandCompletionGatesOnBootAndThreshold() {
        #expect(
            !TerminalNotificationPolicy.shouldNotifyCommandCompletion(
                durationNanos: 10_000_000_000,
                thresholdSeconds: 5,
                hasCompletedInitialBoot: false
            )
        )
        #expect(
            !TerminalNotificationPolicy.shouldNotifyCommandCompletion(
                durationNanos: 4_999_999_999,
                thresholdSeconds: 5,
                hasCompletedInitialBoot: true
            )
        )
        #expect(
            TerminalNotificationPolicy.shouldNotifyCommandCompletion(
                durationNanos: 5_000_000_000,
                thresholdSeconds: 5,
                hasCompletedInitialBoot: true
            )
        )
        #expect(
            !TerminalNotificationPolicy.shouldNotifyCommandCompletion(
                durationNanos: 14_000_000_000,
                thresholdSeconds: 15,
                hasCompletedInitialBoot: true
            )
        )
        #expect(
            TerminalNotificationPolicy.shouldNotifyCommandCompletion(
                durationNanos: 15_000_000_000,
                thresholdSeconds: 15,
                hasCompletedInitialBoot: true
            )
        )
    }

    @Test func durationFormattingCoversSecondsMinutesAndHours() {
        #expect(TerminalNotificationPolicy.formatDuration(nanos: 0) == "0s")
        #expect(TerminalNotificationPolicy.formatDuration(nanos: 5_000_000_000) == "5s")
        #expect(TerminalNotificationPolicy.formatDuration(nanos: 60_000_000_000) == "1m")
        #expect(TerminalNotificationPolicy.formatDuration(nanos: 72_000_000_000) == "1m 12s")
        #expect(TerminalNotificationPolicy.formatDuration(nanos: 3_600_000_000_000) == "1h")
        #expect(TerminalNotificationPolicy.formatDuration(nanos: 3_660_000_000_000) == "1h 1m")
    }

    @Test func commandCompletionPayloadFormatsSuccessFailureAndFallbacks() {
        let success = TerminalNotificationPolicy.makeCommandCompletionPayload(
            workspaceName: "Conch",
            tabName: "Server",
            command: "pnpm   build",
            exitCode: 0,
            durationNanos: 12_000_000_000
        )
        #expect(success.title == "Conch · Server")
        #expect(success.body == "pnpm build finished (12s)")

        let failure = TerminalNotificationPolicy.makeCommandCompletionPayload(
            workspaceName: "Conch",
            tabName: "Agent",
            command: "swift test\n--parallel",
            exitCode: 1,
            durationNanos: 8_000_000_000
        )
        #expect(failure.title == "Conch · Agent")
        #expect(failure.body == "swift test --parallel failed (exit 1) · 8s")

        let noCommandSuccess = TerminalNotificationPolicy.makeCommandCompletionPayload(
            workspaceName: "Conch",
            tabName: "Shell",
            command: nil,
            exitCode: nil,
            durationNanos: 8_000_000_000
        )
        #expect(noCommandSuccess.body == "Command finished (8s)")

        let noCommandFailure = TerminalNotificationPolicy.makeCommandCompletionPayload(
            workspaceName: "Conch",
            tabName: "Shell",
            command: "   ",
            exitCode: 2,
            durationNanos: 8_000_000_000
        )
        #expect(noCommandFailure.body == "Command failed (exit 2) · 8s")

        let longCmd = String(repeating: "a", count: 60)
        let truncated = TerminalNotificationPolicy.makeCommandCompletionPayload(
            workspaceName: "Conch",
            tabName: "Shell",
            command: longCmd,
            exitCode: 0,
            durationNanos: 5_000_000_000
        )
        #expect(truncated.body == "\(String(repeating: "a", count: 48))… finished (5s)")
    }

    @Test func terminalMessagePayloadHandlesOSCAndBareBellFallbacks() {
        let osc777 = TerminalNotificationPolicy.makeTerminalMessagePayload(
            workspaceName: "Conch",
            tabName: "Agent",
            title: "Build Complete",
            body: "All checks passed"
        )
        #expect(osc777 == TerminalNotificationPayload(title: "Build Complete", body: "All checks passed"))

        let osc9 = TerminalNotificationPolicy.makeTerminalMessagePayload(
            workspaceName: "Conch",
            tabName: "Agent",
            title: nil,
            body: "Task awaiting input"
        )
        #expect(osc9 == TerminalNotificationPayload(title: "Conch · Agent", body: "Task awaiting input"))

        let titleOnly = TerminalNotificationPolicy.makeTerminalMessagePayload(
            workspaceName: "Conch",
            tabName: "Agent",
            title: "Heads up",
            body: "   "
        )
        #expect(titleOnly == TerminalNotificationPayload(title: "Conch · Agent", body: "Heads up"))

        let bareBell = TerminalNotificationPolicy.makeTerminalMessagePayload(
            workspaceName: "Conch",
            tabName: "Shell",
            title: nil,
            body: nil
        )
        #expect(bareBell == TerminalNotificationPayload(title: "Conch · Shell", body: "Needs attention"))

        let agentBareBell = TerminalNotificationPolicy.makeTerminalMessagePayload(
            workspaceName: "Conch",
            tabName: "Agent",
            title: nil,
            body: nil,
            isAgentSession: true
        )
        #expect(agentBareBell == TerminalNotificationPayload(title: "Conch · Agent", body: "Ready for input"))

        let agentOSC = TerminalNotificationPolicy.makeTerminalMessagePayload(
            workspaceName: "Conch",
            tabName: "Agent",
            title: "Antigravity",
            body: "Finished refactoring",
            isAgentSession: true
        )
        #expect(agentOSC == TerminalNotificationPayload(title: "Antigravity", body: "Finished refactoring"))
    }

    @Test func bellRateLimiterEnforcesCooldownIndependentlyPerTab() {
        var limiter = BellRateLimiter()
        let tabA = UUID()
        let tabB = UUID()

        let a1 = limiter.shouldAllow(tabID: tabA, now: 100.0)
        #expect(a1)
        let a2 = limiter.shouldAllow(tabID: tabA, now: 101.5)
        #expect(!a2)
        let a3 = limiter.shouldAllow(tabID: tabA, now: 102.99)
        #expect(!a3)
        let b1 = limiter.shouldAllow(tabID: tabB, now: 101.5)
        #expect(b1)
        let a4 = limiter.shouldAllow(tabID: tabA, now: 103.0)
        #expect(a4)
    }

    @Test func bellRateLimiterSuppressesTrailingBellAfterExternalNotification() {
        var limiter = BellRateLimiter()
        let tabA = UUID()
        let tabB = UUID()

        limiter.recordExternalNotification(tabID: tabA, now: 50.0)

        let aImmediate = limiter.shouldAllow(tabID: tabA, now: 50.05)
        #expect(!aImmediate)
        let aBeforeCooldown = limiter.shouldAllow(tabID: tabA, now: 52.99)
        #expect(!aBeforeCooldown)
        let bImmediate = limiter.shouldAllow(tabID: tabB, now: 50.05)
        #expect(bImmediate)
        let aAfterCooldown = limiter.shouldAllow(tabID: tabA, now: 53.0)
        #expect(aAfterCooldown)
    }

    @Test func requestIdentifierIsDeterministicPerTab() {
        let tabA = UUID()
        let tabB = UUID()

        #expect(
            TerminalNotificationPolicy.requestIdentifier(for: tabA)
                == "conch.tab.\(tabA.uuidString)"
        )
        #expect(
            TerminalNotificationPolicy.requestIdentifier(for: tabA)
                == TerminalNotificationPolicy.requestIdentifier(for: tabA)
        )
        #expect(
            TerminalNotificationPolicy.requestIdentifier(for: tabA)
                != TerminalNotificationPolicy.requestIdentifier(for: tabB)
        )
    }

    @MainActor
    @Test func appStateFocusTabSwitchesWorkspaceAndTabAndDismissesOverlays() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("conch-notify-focus-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let suiteName = "conch.notify.focus.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let appState = AppState(
            userDefaults: defaults,
            configURL: root.appendingPathComponent("config.toml"),
            detectFirstRun: { .none },
            dockedModeFileURL: nil,
            databaseURL: root.appendingPathComponent("conch.sqlite"),
            loadPersistedWorkspaces: false,
            startWatchingWorkspaces: false
        )

        let ws1Dir = root.appendingPathComponent("repo-1", isDirectory: true)
        let ws2Dir = root.appendingPathComponent("repo-2", isDirectory: true)
        try FileManager.default.createDirectory(at: ws1Dir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: ws2Dir, withIntermediateDirectories: true)

        let ws1 = appState.addWorkspace(url: ws1Dir)
        let ws1Tab1 = try #require(ws1.tabs.first)
        let ws1Tab2 = appState.addTab(to: ws1, name: "Agent", kind: .agent)
        let ws2 = appState.addWorkspace(url: ws2Dir)

        #expect(appState.activeWorkspaceID == ws2.id)

        appState.isQuickSwitcherOpen = true
        appState.focusTab(workspaceID: ws1.id, tabID: ws1Tab1.id)
        #expect(appState.activeWorkspaceID == ws1.id)
        #expect(ws1.activeTabID == ws1Tab1.id)
        #expect(!appState.isQuickSwitcherOpen)

        appState.openTerminalSearch()
        #expect(appState.isTerminalSearchOpen)
        appState.focusTab(workspaceID: ws1.id, tabID: ws1Tab2.id)
        #expect(ws1.activeTabID == ws1Tab2.id)
        #expect(!appState.isTerminalSearchOpen)

        // Unknown workspace/tab IDs are safe no-ops.
        appState.focusTab(workspaceID: UUID(), tabID: ws1Tab1.id)
        appState.focusTab(workspaceID: ws1.id, tabID: UUID())
        #expect(appState.activeWorkspaceID == ws1.id)
        #expect(ws1.activeTabID == ws1Tab2.id)
    }
}
