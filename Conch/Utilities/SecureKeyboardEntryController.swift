import AppKit
import Carbon.HIToolbox
import Foundation
import Observation

/// Manages macOS Carbon Secure Event Input (`EnableSecureEventInput` / `DisableSecureEventInput`)
/// with a strict refcount-balance invariant: the lock is acquired at most once while enabled and
/// frontmost, released when resigning active or terminating, and never double-enabled or underflowed.
@Observable
@MainActor
final class SecureKeyboardEntryController {
    nonisolated static let defaultsKey = "conch.secureKeyboardEntryEnabled"

    var isEnabled: Bool {
        didSet {
            guard isEnabled != oldValue else { return }
            userDefaults.set(isEnabled, forKey: Self.defaultsKey)
            reconcileLock()
        }
    }

    private(set) var isLockHeld: Bool = false
    private(set) var isAppActive: Bool

    var isSystemSecureEventInputEnabled: Bool {
        isSystemEnabledHook()
    }

    @ObservationIgnored private let userDefaults: UserDefaults
    @ObservationIgnored private let enableHook: () -> OSStatus
    @ObservationIgnored private let disableHook: () -> OSStatus
    @ObservationIgnored private let isSystemEnabledHook: () -> Bool

    init(
        userDefaults: UserDefaults = .standard,
        isAppActive: Bool = NSApp?.isActive ?? false,
        enableHook: @escaping () -> OSStatus = { EnableSecureEventInput() },
        disableHook: @escaping () -> OSStatus = { DisableSecureEventInput() },
        isSystemEnabledHook: @escaping () -> Bool = { IsSecureEventInputEnabled() }
    ) {
        self.userDefaults = userDefaults
        self.enableHook = enableHook
        self.disableHook = disableHook
        self.isSystemEnabledHook = isSystemEnabledHook
        self.isAppActive = isAppActive
        self.isEnabled = userDefaults.bool(forKey: Self.defaultsKey)
        reconcileLock()
    }

    func setEnabled(_ enabled: Bool) {
        isEnabled = enabled
    }

    func toggle() {
        isEnabled.toggle()
    }

    func handleDidBecomeActive() {
        isAppActive = true
        reconcileLock()
    }

    func handleDidResignActive() {
        isAppActive = false
        releaseLockIfNeeded()
    }

    func handleApplicationWillTerminate() {
        isAppActive = false
        releaseLockIfNeeded()
    }

    private func reconcileLock() {
        if isEnabled && isAppActive {
            acquireLockIfNeeded()
        } else {
            releaseLockIfNeeded()
        }
    }

    private func acquireLockIfNeeded() {
        guard !isLockHeld else { return }
        let status = enableHook()
        if status == noErr {
            isLockHeld = true
        }
    }

    private func releaseLockIfNeeded() {
        guard isLockHeld else { return }
        _ = disableHook()
        isLockHeld = false
    }
}
