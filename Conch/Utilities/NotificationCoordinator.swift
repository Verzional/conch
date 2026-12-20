import AppKit
import Foundation
import UserNotifications

nonisolated struct TerminalNotificationPayload: Equatable, Sendable {
    let title: String
    let body: String
}

/// Per-tab cooldown gate so rapid raw `BEL` (`\a`) bursts cannot flood Notification Center
/// and trailing `BEL` alerts immediately following a descriptive OSC notification are suppressed.
nonisolated struct BellRateLimiter: Sendable {
    private var lastSentByTabID: [UUID: TimeInterval] = [:]

    mutating func shouldAllow(
        tabID: UUID,
        now: TimeInterval,
        cooldownSeconds: TimeInterval = TerminalNotificationPolicy.defaultBellCooldownSeconds
    ) -> Bool {
        if let last = lastSentByTabID[tabID], now - last < cooldownSeconds {
            return false
        }
        lastSentByTabID[tabID] = now
        return true
    }

    /// Records a non-bell notification (e.g. OSC 9 / OSC 777) so trailing `BEL` alerts
    /// within the cooldown window for the same tab are suppressed.
    mutating func recordExternalNotification(tabID: UUID, now: TimeInterval) {
        lastSentByTabID[tabID] = now
    }
}

/// Pure notification suppression, duration gating, and payload formatting rules.
nonisolated enum TerminalNotificationPolicy {
    static let defaultBellCooldownSeconds: TimeInterval = 3.0
    private static let maxCommandSubjectLength = 48

    /// Delivers notifications only when enabled and either Conch is backgrounded or the alert
    /// comes from an inactive tab. Active tab alerts while Conch is frontmost are suppressed.
    static func shouldDeliver(
        notificationsEnabled: Bool,
        isAppActive: Bool,
        isTabActive: Bool
    ) -> Bool {
        notificationsEnabled && !(isAppActive && isTabActive)
    }

    static func shouldNotifyCommandCompletion(
        durationNanos: UInt64,
        thresholdSeconds: Int,
        hasCompletedInitialBoot: Bool
    ) -> Bool {
        guard hasCompletedInitialBoot else { return false }
        let thresholdNanos = UInt64(max(1, thresholdSeconds)) * 1_000_000_000
        return durationNanos >= thresholdNanos
    }

    static func formatDuration(nanos: UInt64) -> String {
        let totalSeconds = Int(nanos / 1_000_000_000)
        if totalSeconds < 60 {
            return "\(totalSeconds)s"
        }
        if totalSeconds < 3600 {
            let minutes = totalSeconds / 60
            let seconds = totalSeconds % 60
            return seconds == 0 ? "\(minutes)m" : "\(minutes)m \(seconds)s"
        }
        let hours = totalSeconds / 3600
        let minutes = (totalSeconds % 3600) / 60
        return minutes == 0 ? "\(hours)h" : "\(hours)h \(minutes)m"
    }

    static func makeCommandCompletionPayload(
        workspaceName: String,
        tabName: String,
        command: String?,
        exitCode: Int?,
        durationNanos: UInt64
    ) -> TerminalNotificationPayload {
        let title = "\(workspaceName) · \(tabName)"
        let subject = sanitizedCommandSubject(command) ?? "Command"
        let duration = formatDuration(nanos: durationNanos)

        let body: String
        if let exitCode, exitCode != 0 {
            body = "\(subject) failed (exit \(exitCode)) · \(duration)"
        } else {
            body = "\(subject) finished (\(duration))"
        }
        return TerminalNotificationPayload(title: title, body: body)
    }

    static func requestIdentifier(for tabID: UUID) -> String {
        "conch.tab.\(tabID.uuidString)"
    }

    static func makeTerminalMessagePayload(
        workspaceName: String,
        tabName: String,
        title rawTitle: String?,
        body rawBody: String?,
        isAgentSession: Bool = false
    ) -> TerminalNotificationPayload {
        let defaultTitle = "\(workspaceName) · \(tabName)"
        let cleanTitle = collapsedSingleLine(rawTitle)
        let cleanBody = collapsedSingleLine(rawBody)

        switch (cleanTitle, cleanBody) {
        case (let title?, let body?):
            return TerminalNotificationPayload(title: title, body: body)
        case (nil, let body?):
            return TerminalNotificationPayload(title: defaultTitle, body: body)
        case (let title?, nil):
            return TerminalNotificationPayload(title: defaultTitle, body: title)
        case (nil, nil):
            return TerminalNotificationPayload(
                title: defaultTitle,
                body: isAgentSession ? "Ready for input" : "Needs attention"
            )
        }
    }

    private static func sanitizedCommandSubject(_ rawCommand: String?) -> String? {
        guard let collapsed = collapsedSingleLine(rawCommand) else { return nil }
        guard collapsed.count > maxCommandSubjectLength else { return collapsed }
        return String(collapsed.prefix(maxCommandSubjectLength)) + "…"
    }

    private static func collapsedSingleLine(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let components = raw.split(whereSeparator: \.isWhitespace)
        guard !components.isEmpty else { return nil }
        return components.joined(separator: " ")
    }
}

/// Manages native macOS notification authorization, foreground banner presentation for inactive
/// tabs, and click-to-focus routing back into the originating Conch workspace and tab.
@MainActor
final class NotificationCoordinator: NSObject, UNUserNotificationCenterDelegate {
    nonisolated static let workspaceIDUserInfoKey = "conch.workspaceID"
    nonisolated static let tabIDUserInfoKey = "conch.tabID"
    nonisolated static let paneIDUserInfoKey = "conch.paneID"
    nonisolated static let bellCoalesceDelayMilliseconds: Int = 180

    private enum AuthorizationCache {
        case unknown
        case authorized
        case denied
    }

    var onSelectTab: ((UUID, UUID, UUID?) -> Void)?

    private let isRuntimeAvailable: Bool
    private var center: UNUserNotificationCenter?
    private var authorizationCache: AuthorizationCache = .unknown
    private var inFlightAuthorizationTask: Task<Bool, Never>?
    private var bellRateLimiter = BellRateLimiter()
    private var pendingBellTasksByTabID: [UUID: Task<Void, Never>] = [:]

    override init() {
        let isRunningTests =
            ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        let hasBundleID = Bundle.main.bundleIdentifier != nil
        self.isRuntimeAvailable = !isRunningTests && hasBundleID
        super.init()

        if isRuntimeAvailable {
            let userNotificationCenter = UNUserNotificationCenter.current()
            userNotificationCenter.delegate = self
            self.center = userNotificationCenter
        }
    }

    func requestAuthorizationIfNeeded() {
        guard isRuntimeAvailable else { return }
        Task { [weak self] in
            _ = await self?.ensureAuthorized()
        }
    }

    func cancelPendingNotifications() {
        for task in pendingBellTasksByTabID.values {
            task.cancel()
        }
        pendingBellTasksByTabID.removeAll()
    }

    func postNotification(
        payload: TerminalNotificationPayload,
        workspaceID: UUID,
        tabID: UUID,
        paneID: UUID? = nil,
        isBell: Bool = false
    ) {
        guard isRuntimeAvailable else { return }
        let now = ProcessInfo.processInfo.systemUptime

        if isBell {
            guard bellRateLimiter.shouldAllow(tabID: tabID, now: now) else { return }
            pendingBellTasksByTabID[tabID]?.cancel()
            let delayMilliseconds = Self.bellCoalesceDelayMilliseconds
            pendingBellTasksByTabID[tabID] = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(delayMilliseconds))
                guard !Task.isCancelled, let self else { return }
                guard await self.ensureAuthorized() else {
                    if !Task.isCancelled {
                        self.pendingBellTasksByTabID[tabID] = nil
                    }
                    return
                }
                guard !Task.isCancelled else { return }
                self.pendingBellTasksByTabID[tabID] = nil
                self.enqueue(
                    payload: payload,
                    workspaceID: workspaceID,
                    tabID: tabID,
                    paneID: paneID
                )
            }
            return
        }

        // Non-bell alerts (OSC 9 / OSC 777 / command completion) supersede any deferred bell
        // for the same tab and arm the cooldown against trailing `BEL` bursts.
        pendingBellTasksByTabID.removeValue(forKey: tabID)?.cancel()
        bellRateLimiter.recordExternalNotification(tabID: tabID, now: now)

        Task { [weak self] in
            guard let self else { return }
            guard await self.ensureAuthorized() else { return }
            self.enqueue(
                payload: payload,
                workspaceID: workspaceID,
                tabID: tabID,
                paneID: paneID
            )
        }
    }

    private func ensureAuthorized() async -> Bool {
        guard let center else { return false }
        switch authorizationCache {
        case .authorized:
            return true
        case .denied:
            let settings = await center.notificationSettings()
            let allowed = Self.isAuthorized(settings.authorizationStatus)
            if allowed {
                authorizationCache = .authorized
            }
            return allowed
        case .unknown:
            break
        }

        if let inFlightAuthorizationTask {
            return await inFlightAuthorizationTask.value
        }

        let task = Task<Bool, Never> { [weak self] in
            guard let self, let center = self.center else { return false }
            let settings = await center.notificationSettings()
            switch settings.authorizationStatus {
            case .authorized, .provisional, .ephemeral:
                self.authorizationCache = .authorized
                return true
            case .denied:
                self.authorizationCache = .denied
                return false
            case .notDetermined:
                let granted = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
                self.authorizationCache = granted ? .authorized : .denied
                return granted
            @unknown default:
                return false
            }
        }
        inFlightAuthorizationTask = task
        let granted = await task.value
        inFlightAuthorizationTask = nil
        return granted
    }

    private nonisolated static func isAuthorized(_ status: UNAuthorizationStatus) -> Bool {
        switch status {
        case .authorized, .provisional, .ephemeral:
            true
        case .denied, .notDetermined:
            false
        @unknown default:
            false
        }
    }

    private func enqueue(
        payload: TerminalNotificationPayload,
        workspaceID: UUID,
        tabID: UUID,
        paneID: UUID?
    ) {
        guard let center else { return }
        let content = UNMutableNotificationContent()
        content.title = payload.title
        content.body = payload.body
        content.sound = .default
        var userInfo: [AnyHashable: Any] = [
            Self.workspaceIDUserInfoKey: workspaceID.uuidString,
            Self.tabIDUserInfoKey: tabID.uuidString,
        ]
        if let paneID {
            userInfo[Self.paneIDUserInfoKey] = paneID.uuidString
        }
        content.userInfo = userInfo
        let request = UNNotificationRequest(
            identifier: TerminalNotificationPolicy.requestIdentifier(for: tabID),
            content: content,
            trigger: nil
        )
        center.add(request)
    }

    // MARK: - UNUserNotificationCenterDelegate

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let userInfo = response.notification.request.content.userInfo
        let workspaceID = (userInfo[Self.workspaceIDUserInfoKey] as? String).flatMap(UUID.init)
        let tabID = (userInfo[Self.tabIDUserInfoKey] as? String).flatMap(UUID.init)
        let paneID = (userInfo[Self.paneIDUserInfoKey] as? String).flatMap(UUID.init)

        await MainActor.run {
            if let workspaceID, let tabID, let onSelectTab = self.onSelectTab {
                onSelectTab(workspaceID, tabID, paneID)
                return
            }

            NSApp.activate(ignoringOtherApps: true)
            if let window = Self.primaryAppWindow() {
                if window.isMiniaturized {
                    window.deminiaturize(nil)
                }
                window.makeKeyAndOrderFront(nil)
            }
        }
    }

    private static func primaryAppWindow() -> NSWindow? {
        if let main = NSApp.mainWindow, main.title != "Settings" {
            return main
        }
        return NSApp.windows.first { window in
            window.canBecomeMain && window.title != "Settings"
        } ?? NSApp.keyWindow
    }
}
