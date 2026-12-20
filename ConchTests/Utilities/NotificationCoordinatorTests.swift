import AppKit
import Foundation
import Testing

@testable import Conch

/// Deterministic, sleep-free async barrier for pausing and resuming `NotificationCoordinator`
/// coalescing/authorization steps in Swift Testing.
@MainActor
private final class DeterministicBarrier {
    private var sleepers: [UUID: CheckedContinuation<Void, Error>] = [:]
    private var arrivalWaiters: [CheckedContinuation<Void, Never>] = []
    private(set) var arrivalCount = 0

    func sleep() async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation {
                (continuation: CheckedContinuation<Void, Error>) in
                if Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                sleepers[id] = continuation
                arrivalCount += 1
                let waiters = arrivalWaiters
                arrivalWaiters.removeAll()
                for waiter in waiters {
                    waiter.resume()
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                guard let self, let continuation = self.sleepers.removeValue(forKey: id) else {
                    return
                }
                continuation.resume(throwing: CancellationError())
            }
        }
    }

    func waitForArrival(count target: Int = 1) async {
        while arrivalCount < target {
            await withCheckedContinuation { continuation in
                arrivalWaiters.append(continuation)
            }
        }
    }

    func releaseAll() {
        let pending = Array(sleepers.values)
        sleepers.removeAll()
        for continuation in pending {
            continuation.resume(returning: ())
        }
    }
}

@MainActor
struct NotificationCoordinatorTests {
    private struct DeliveredAlert: Equatable {
        let payload: TerminalNotificationPayload
        let workspaceID: UUID
        let tabID: UUID
        let paneID: UUID?
    }

    private func drainMainActorTasks() async {
        for _ in 0..<8 {
            await Task.yield()
        }
    }

    @Test func deferredBellDeliversWhenStillEligibleAfterCoalesceWindow() async {
        let barrier = DeterministicBarrier()
        var now: TimeInterval = 100.0
        var delivered: [DeliveredAlert] = []
        let coordinator = NotificationCoordinator(
            nowProvider: { now },
            sleepProvider: { _ in try await barrier.sleep() },
            authorizationProvider: { true },
            deliveryHandler: { payload, wsID, tabID, paneID in
                delivered.append(
                    DeliveredAlert(payload: payload, workspaceID: wsID, tabID: tabID, paneID: paneID)
                )
            }
        )

        let wsID = UUID()
        let tabID = UUID()
        let paneID = UUID()
        let payload = TerminalNotificationPayload(title: "Conch · Shell", body: "Needs attention")

        coordinator.postNotification(
            payload: payload,
            workspaceID: wsID,
            tabID: tabID,
            paneID: paneID,
            isBell: true,
            shouldStillDeliver: { true }
        )

        await barrier.waitForArrival()
        #expect(coordinator.hasPendingBell(for: tabID))
        #expect(delivered.isEmpty)

        barrier.releaseAll()
        await drainMainActorTasks()

        #expect(!coordinator.hasPendingBell(for: tabID))
        #expect(
            delivered == [
                DeliveredAlert(payload: payload, workspaceID: wsID, tabID: tabID, paneID: paneID)
            ]
        )
        now += 10
    }

    @Test func deferredBellIsCancelledBySubsequentOSCNotification() async {
        let barrier = DeterministicBarrier()
        let now: TimeInterval = 200.0
        var delivered: [DeliveredAlert] = []
        let coordinator = NotificationCoordinator(
            nowProvider: { now },
            sleepProvider: { _ in try await barrier.sleep() },
            authorizationProvider: { true },
            deliveryHandler: { payload, wsID, tabID, paneID in
                delivered.append(
                    DeliveredAlert(payload: payload, workspaceID: wsID, tabID: tabID, paneID: paneID)
                )
            }
        )

        let wsID = UUID()
        let tabID = UUID()
        let bellPayload = TerminalNotificationPayload(title: "Conch · Agent", body: "Ready for input")
        let oscPayload = TerminalNotificationPayload(title: "Claude", body: "Build finished")

        coordinator.postNotification(
            payload: bellPayload,
            workspaceID: wsID,
            tabID: tabID,
            isBell: true
        )
        await barrier.waitForArrival()
        #expect(coordinator.hasPendingBell(for: tabID))

        // Descriptive OSC arrives during the 180ms coalesce window and supersedes the deferred bell.
        coordinator.postNotification(
            payload: oscPayload,
            workspaceID: wsID,
            tabID: tabID,
            isBell: false
        )
        #expect(!coordinator.hasPendingBell(for: tabID))

        barrier.releaseAll()
        await drainMainActorTasks()

        #expect(
            delivered == [
                DeliveredAlert(payload: oscPayload, workspaceID: wsID, tabID: tabID, paneID: nil)
            ]
        )
    }

    @Test func deferredBellIsCancelledByCancelPendingNotification() async {
        let barrier = DeterministicBarrier()
        var delivered: [DeliveredAlert] = []
        let coordinator = NotificationCoordinator(
            nowProvider: { 300.0 },
            sleepProvider: { _ in try await barrier.sleep() },
            authorizationProvider: { true },
            deliveryHandler: { payload, wsID, tabID, paneID in
                delivered.append(
                    DeliveredAlert(payload: payload, workspaceID: wsID, tabID: tabID, paneID: paneID)
                )
            }
        )

        let wsID = UUID()
        let tabID = UUID()
        coordinator.postNotification(
            payload: TerminalNotificationPayload(title: "Conch · Shell", body: "Needs attention"),
            workspaceID: wsID,
            tabID: tabID,
            isBell: true
        )
        await barrier.waitForArrival()
        #expect(coordinator.hasPendingBell(for: tabID))

        coordinator.cancelPendingNotification(for: tabID)
        #expect(!coordinator.hasPendingBell(for: tabID))

        barrier.releaseAll()
        await drainMainActorTasks()
        #expect(delivered.isEmpty)
    }

    @Test func deferredBellDropsWhenShouldStillDeliverFlipsFalseAfterSleepOrAfterAuthorization() async {
        // 1. Flips false during the coalesce sleep.
        do {
            let sleepBarrier = DeterministicBarrier()
            var stillEligible = true
            var authCalled = false
            var delivered: [DeliveredAlert] = []
            let coordinator = NotificationCoordinator(
                nowProvider: { 400.0 },
                sleepProvider: { _ in try await sleepBarrier.sleep() },
                authorizationProvider: {
                    authCalled = true
                    return true
                },
                deliveryHandler: { payload, wsID, tabID, paneID in
                    delivered.append(
                        DeliveredAlert(
                            payload: payload, workspaceID: wsID, tabID: tabID, paneID: paneID
                        )
                    )
                }
            )

            let wsID = UUID()
            let tabID = UUID()
            coordinator.postNotification(
                payload: TerminalNotificationPayload(title: "Conch · Shell", body: "Needs attention"),
                workspaceID: wsID,
                tabID: tabID,
                isBell: true,
                shouldStillDeliver: { stillEligible }
            )

            await sleepBarrier.waitForArrival()
            stillEligible = false
            sleepBarrier.releaseAll()
            await drainMainActorTasks()

            #expect(!authCalled)
            #expect(delivered.isEmpty)
            #expect(!coordinator.hasPendingBell(for: tabID))
        }

        // 2. Flips false while awaiting `ensureAuthorized()`.
        do {
            let sleepBarrier = DeterministicBarrier()
            let authBarrier = DeterministicBarrier()
            var stillEligible = true
            var delivered: [DeliveredAlert] = []
            let coordinator = NotificationCoordinator(
                nowProvider: { 410.0 },
                sleepProvider: { _ in try await sleepBarrier.sleep() },
                authorizationProvider: {
                    try? await authBarrier.sleep()
                    return true
                },
                deliveryHandler: { payload, wsID, tabID, paneID in
                    delivered.append(
                        DeliveredAlert(
                            payload: payload, workspaceID: wsID, tabID: tabID, paneID: paneID
                        )
                    )
                }
            )

            let wsID = UUID()
            let tabID = UUID()
            coordinator.postNotification(
                payload: TerminalNotificationPayload(title: "Conch · Shell", body: "Needs attention"),
                workspaceID: wsID,
                tabID: tabID,
                isBell: true,
                shouldStillDeliver: { stillEligible }
            )

            await sleepBarrier.waitForArrival()
            sleepBarrier.releaseAll()
            await authBarrier.waitForArrival()

            stillEligible = false
            authBarrier.releaseAll()
            await drainMainActorTasks()

            #expect(delivered.isEmpty)
            #expect(!coordinator.hasPendingBell(for: tabID))
        }
    }

    @Test func cancelPendingNotificationEvictsRateLimiterOnlyWhenRequested() async {
        let barrier = DeterministicBarrier()
        let now: TimeInterval = 500.0
        var delivered: [DeliveredAlert] = []
        let coordinator = NotificationCoordinator(
            nowProvider: { now },
            sleepProvider: { _ in try await barrier.sleep() },
            authorizationProvider: { true },
            deliveryHandler: { payload, wsID, tabID, paneID in
                delivered.append(
                    DeliveredAlert(payload: payload, workspaceID: wsID, tabID: tabID, paneID: paneID)
                )
            }
        )

        let wsID = UUID()
        let tabID = UUID()
        let payload = TerminalNotificationPayload(title: "Conch · Shell", body: "Needs attention")

        // First bell arms the cooldown.
        coordinator.postNotification(payload: payload, workspaceID: wsID, tabID: tabID, isBell: true)
        await barrier.waitForArrival(count: 1)

        // Cancel WITHOUT evicting cooldown: immediate follow-up bell within cooldown is throttled.
        coordinator.cancelPendingNotification(for: tabID, evictCooldown: false)
        coordinator.postNotification(payload: payload, workspaceID: wsID, tabID: tabID, isBell: true)
        await drainMainActorTasks()
        #expect(!coordinator.hasPendingBell(for: tabID))
        #expect(barrier.arrivalCount == 1)

        // Cancel WITH `evictCooldown: true` (tab closed): cooldown entry is removed cleanly.
        coordinator.cancelPendingNotification(for: tabID, evictCooldown: true)
        coordinator.postNotification(payload: payload, workspaceID: wsID, tabID: tabID, isBell: true)
        await barrier.waitForArrival(count: 2)
        #expect(coordinator.hasPendingBell(for: tabID))

        barrier.releaseAll()
        await drainMainActorTasks()
        #expect(delivered.count == 1)
    }

    @Test func bellRateLimiterEvictClearsTrackedTabWithoutAffectingOtherTabs() {
        var limiter = BellRateLimiter()
        let tabA = UUID()
        let tabB = UUID()

        let a1 = limiter.shouldAllow(tabID: tabA, now: 10.0)
        #expect(a1)
        let b1 = limiter.shouldAllow(tabID: tabB, now: 10.0)
        #expect(b1)
        let a2 = limiter.shouldAllow(tabID: tabA, now: 10.5)
        #expect(!a2)
        let b2 = limiter.shouldAllow(tabID: tabB, now: 10.5)
        #expect(!b2)

        limiter.evict(tabID: tabA)
        let aAfterEvict = limiter.shouldAllow(tabID: tabA, now: 10.5)
        #expect(aAfterEvict)
        let bStillThrottled = limiter.shouldAllow(tabID: tabB, now: 10.5)
        #expect(!bStillThrottled)
    }

    @Test func appStateAndWindowCoordinatorCancelPendingBellsAndRevalidateDelivery() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("conch-notify-coord-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let ws1Dir = root.appendingPathComponent("ws-1", isDirectory: true)
        let ws2Dir = root.appendingPathComponent("ws-2", isDirectory: true)
        try FileManager.default.createDirectory(at: ws1Dir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: ws2Dir, withIntermediateDirectories: true)

        let suiteName = "conch.notify.coord.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let barrier = DeterministicBarrier()
        var delivered: [DeliveredAlert] = []
        let notificationCoordinator = NotificationCoordinator(
            nowProvider: { 600.0 },
            sleepProvider: { _ in try await barrier.sleep() },
            authorizationProvider: { true },
            deliveryHandler: { payload, wsID, tabID, paneID in
                delivered.append(
                    DeliveredAlert(payload: payload, workspaceID: wsID, tabID: tabID, paneID: paneID)
                )
            }
        )

        let coordinator = AppWindowCoordinator(
            userDefaults: defaults,
            configURL: root.appendingPathComponent("config.toml"),
            detectFirstRun: { .none },
            dockedModeFileURL: nil,
            databaseURL: root.appendingPathComponent("conch.sqlite"),
            startWatchingWorkspaces: false,
            notificationCoordinator: notificationCoordinator
        )

        let windowID = UUID()
        let appState = coordinator.makeWindowState(windowID: windowID)
        let ws1 = appState.addWorkspace(url: ws1Dir)
        let tab1 = try #require(ws1.tabs.first)
        let tab2 = appState.addTab(to: ws1, name: "Agent", kind: .agent)
        let ws2 = appState.addWorkspace(url: ws2Dir)
        let ws2Tab = try #require(ws2.tabs.first)

        // Focus tab1 in ws1; tab2 is inactive so delivery is allowed while app is active.
        appState.focusTab(workspaceID: ws1.id, tabID: tab1.id)
        #expect(!coordinator.canDeliverNotification(workspaceID: ws1.id, tabID: tab1.id, isAppActive: true))
        #expect(coordinator.canDeliverNotification(workspaceID: ws1.id, tabID: tab2.id, isAppActive: true))
        #expect(coordinator.canDeliverNotification(workspaceID: ws1.id, tabID: tab1.id, isAppActive: false))

        // Post deferred bell for inactive tab2, then select tab2 -> cancels pending bell immediately.
        notificationCoordinator.postNotification(
            payload: TerminalNotificationPayload(title: "Conch · Agent", body: "Ready for input"),
            workspaceID: ws1.id,
            tabID: tab2.id,
            isBell: true
        )
        await barrier.waitForArrival(count: 1)
        #expect(notificationCoordinator.hasPendingBell(for: tab2.id))

        appState.selectTab(id: tab2.id, in: ws1)
        #expect(!notificationCoordinator.hasPendingBell(for: tab2.id))

        // Closing a tab cancels its pending bell and makes `canDeliverNotification` return false.
        appState.selectTab(id: tab1.id, in: ws1)
        notificationCoordinator.postNotification(
            payload: TerminalNotificationPayload(title: "Conch · Shell", body: "Needs attention"),
            workspaceID: ws2.id,
            tabID: ws2Tab.id,
            isBell: true
        )
        await barrier.waitForArrival(count: 2)
        #expect(notificationCoordinator.hasPendingBell(for: ws2Tab.id))

        appState.removeWorkspace(id: ws2.id)
        #expect(!notificationCoordinator.hasPendingBell(for: ws2Tab.id))
        #expect(!coordinator.canDeliverNotification(workspaceID: ws2.id, tabID: ws2Tab.id, isAppActive: false))

        barrier.releaseAll()
        await drainMainActorTasks()
        #expect(delivered.isEmpty)
    }

    @Test func windowClassifierIdentifiesSettingsWindowsByIdentifierAndTitle() {
        #expect(
            WindowClassifier.isSettingsWindow(
                identifier: "com_apple_SwiftUI_Settings_window",
                title: ""
            )
        )
        #expect(WindowClassifier.isSettingsWindow(identifier: nil, title: "Settings"))
        #expect(WindowClassifier.isSettingsWindow(identifier: nil, title: "Conch Settings"))
        #expect(!WindowClassifier.isSettingsWindow(identifier: "main-AppWindow-1", title: "Conch"))
        #expect(!WindowClassifier.isSettingsWindow(identifier: nil, title: "Settings — Notes"))

        let settingsWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        settingsWindow.isReleasedWhenClosed = false
        settingsWindow.identifier = NSUserInterfaceItemIdentifier("com_apple_SwiftUI_Settings_window")
        settingsWindow.title = "Preferences"
        #expect(WindowClassifier.isSettingsWindow(settingsWindow))

        let titledSettings = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        titledSettings.isReleasedWhenClosed = false
        titledSettings.title = "Conch Settings"
        #expect(WindowClassifier.isSettingsWindow(titledSettings))

        let mainWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        mainWindow.isReleasedWhenClosed = false
        mainWindow.identifier = NSUserInterfaceItemIdentifier("main-AppWindow-1")
        mainWindow.title = "Conch"
        #expect(!WindowClassifier.isSettingsWindow(mainWindow))
    }
}
