import Foundation
import Testing

@testable import Conch

@MainActor
struct SecureKeyboardEntryControllerTests {
    @Test func defaultsOffWithZeroCarbonCalls() {
        let (defaults, suiteName) = TestFixtures.makeIsolatedUserDefaults(
            prefix: "com.conch.tests.secure-input.default"
        )
        defer { defaults.removePersistentDomain(forName: suiteName) }

        var enableCalls = 0
        var disableCalls = 0
        let controller = SecureKeyboardEntryController(
            userDefaults: defaults,
            isAppActive: true,
            enableHook: {
                enableCalls += 1
                return noErr
            },
            disableHook: {
                disableCalls += 1
                return noErr
            },
            isSystemEnabledHook: { false }
        )

        #expect(!controller.isEnabled)
        #expect(!controller.isLockHeld)
        #expect(enableCalls == 0)
        #expect(disableCalls == 0)
    }

    @Test func enableWhileActiveAcquiresOnceAndNeverDoubleEnablesOrUnderflows() {
        let (defaults, suiteName) = TestFixtures.makeIsolatedUserDefaults(
            prefix: "com.conch.tests.secure-input.active"
        )
        defer { defaults.removePersistentDomain(forName: suiteName) }

        var enableCalls = 0
        var disableCalls = 0
        let controller = SecureKeyboardEntryController(
            userDefaults: defaults,
            isAppActive: true,
            enableHook: {
                enableCalls += 1
                return noErr
            },
            disableHook: {
                disableCalls += 1
                return noErr
            },
            isSystemEnabledHook: { enableCalls > disableCalls }
        )

        controller.setEnabled(true)
        #expect(controller.isEnabled)
        #expect(controller.isLockHeld)
        #expect(enableCalls == 1)
        #expect(disableCalls == 0)

        // Repeated enable / activate calls must never double-enable.
        controller.setEnabled(true)
        controller.handleDidBecomeActive()
        controller.handleDidBecomeActive()
        #expect(enableCalls == 1)
        #expect(disableCalls == 0)

        // Resigning active releases exactly once; repeated resign never underflows.
        controller.handleDidResignActive()
        controller.handleDidResignActive()
        #expect(!controller.isLockHeld)
        #expect(controller.isEnabled)
        #expect(enableCalls == 1)
        #expect(disableCalls == 1)

        // Re-activating re-acquires cleanly.
        controller.handleDidBecomeActive()
        #expect(controller.isLockHeld)
        #expect(enableCalls == 2)
        #expect(disableCalls == 1)

        // Turning off releases once; repeated disable never underflows.
        controller.setEnabled(false)
        controller.setEnabled(false)
        #expect(!controller.isEnabled)
        #expect(!controller.isLockHeld)
        #expect(enableCalls == 2)
        #expect(disableCalls == 2)
    }

    @Test func toggleWhileInactiveDefersAcquireUntilBecomeActive() {
        let (defaults, suiteName) = TestFixtures.makeIsolatedUserDefaults(
            prefix: "com.conch.tests.secure-input.inactive"
        )
        defer { defaults.removePersistentDomain(forName: suiteName) }

        var enableCalls = 0
        var disableCalls = 0
        let controller = SecureKeyboardEntryController(
            userDefaults: defaults,
            isAppActive: false,
            enableHook: {
                enableCalls += 1
                return noErr
            },
            disableHook: {
                disableCalls += 1
                return noErr
            },
            isSystemEnabledHook: { false }
        )

        controller.toggle()
        #expect(controller.isEnabled)
        #expect(!controller.isLockHeld)
        #expect(enableCalls == 0)
        #expect(disableCalls == 0)

        controller.handleDidBecomeActive()
        #expect(controller.isLockHeld)
        #expect(enableCalls == 1)
        #expect(disableCalls == 0)
    }

    @Test func applicationWillTerminateReleasesHeldLockExactlyOnce() {
        let (defaults, suiteName) = TestFixtures.makeIsolatedUserDefaults(
            prefix: "com.conch.tests.secure-input.terminate"
        )
        defer { defaults.removePersistentDomain(forName: suiteName) }

        var enableCalls = 0
        var disableCalls = 0
        let controller = SecureKeyboardEntryController(
            userDefaults: defaults,
            isAppActive: true,
            enableHook: {
                enableCalls += 1
                return noErr
            },
            disableHook: {
                disableCalls += 1
                return noErr
            },
            isSystemEnabledHook: { false }
        )

        controller.setEnabled(true)
        #expect(controller.isLockHeld)
        #expect(enableCalls == 1)

        controller.handleApplicationWillTerminate()
        controller.handleApplicationWillTerminate()
        #expect(!controller.isLockHeld)
        #expect(disableCalls == 1)
        // User preference stays persisted across quit.
        #expect(controller.isEnabled)
        #expect(defaults.bool(forKey: SecureKeyboardEntryController.defaultsKey))
    }

    @Test func failedEnableHookLeavesLockUnheldAndPreventsDisableUnderflow() {
        let (defaults, suiteName) = TestFixtures.makeIsolatedUserDefaults(
            prefix: "com.conch.tests.secure-input.failure"
        )
        defer { defaults.removePersistentDomain(forName: suiteName) }

        var enableCalls = 0
        var disableCalls = 0
        let controller = SecureKeyboardEntryController(
            userDefaults: defaults,
            isAppActive: true,
            enableHook: {
                enableCalls += 1
                return OSStatus(-50)
            },
            disableHook: {
                disableCalls += 1
                return noErr
            },
            isSystemEnabledHook: { false }
        )

        controller.setEnabled(true)
        #expect(controller.isEnabled)
        #expect(!controller.isLockHeld)
        #expect(enableCalls == 1)

        controller.handleDidResignActive()
        controller.handleApplicationWillTerminate()
        controller.setEnabled(false)
        #expect(disableCalls == 0)
    }

    @Test func userDefaultsPersistenceRestoresPreferenceOnReInit() {
        let (defaults, suiteName) = TestFixtures.makeIsolatedUserDefaults(
            prefix: "com.conch.tests.secure-input.persist"
        )
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let first = SecureKeyboardEntryController(
            userDefaults: defaults,
            isAppActive: false,
            enableHook: { noErr },
            disableHook: { noErr },
            isSystemEnabledHook: { false }
        )
        first.setEnabled(true)
        #expect(defaults.bool(forKey: SecureKeyboardEntryController.defaultsKey))

        var activeEnableCalls = 0
        let restoredActive = SecureKeyboardEntryController(
            userDefaults: defaults,
            isAppActive: true,
            enableHook: {
                activeEnableCalls += 1
                return noErr
            },
            disableHook: { noErr },
            isSystemEnabledHook: { true }
        )
        #expect(restoredActive.isEnabled)
        #expect(restoredActive.isLockHeld)
        #expect(activeEnableCalls == 1)

        var inactiveEnableCalls = 0
        let restoredInactive = SecureKeyboardEntryController(
            userDefaults: defaults,
            isAppActive: false,
            enableHook: {
                inactiveEnableCalls += 1
                return noErr
            },
            disableHook: { noErr },
            isSystemEnabledHook: { false }
        )
        #expect(restoredInactive.isEnabled)
        #expect(!restoredInactive.isLockHeld)
        #expect(inactiveEnableCalls == 0)
    }
}
