import Carbon.HIToolbox
import Foundation
import Testing

@testable import Conch

@MainActor
struct GlobalHotKeyControllerTests {
    @Test func defaultsUnregisteredWithZeroCarbonCalls() {
        var registerCalls = 0
        var unregisterCalls = 0
        var installCalls = 0
        var removeCalls = 0

        let controller = GlobalHotKeyController(
            registerHook: { _, _ in
                registerCalls += 1
                return (noErr, OpaquePointer(bitPattern: 1))
            },
            unregisterHook: { _ in
                unregisterCalls += 1
                return noErr
            },
            installHandlerHook: { _ in
                installCalls += 1
                return (noErr, OpaquePointer(bitPattern: 2))
            },
            removeHandlerHook: { _ in
                removeCalls += 1
                return noErr
            }
        )

        #expect(controller.activeRegistration == nil)
        #expect(!controller.lastRegistrationFailed)
        #expect(registerCalls == 0)
        #expect(unregisterCalls == 0)
        #expect(installCalls == 0)
        #expect(removeCalls == 0)

        controller.update(combo: nil)
        controller.unregister()
        #expect(registerCalls == 0)
        #expect(unregisterCalls == 0)
        #expect(installCalls == 0)
        #expect(removeCalls == 0)
    }

    @Test func registerUpdateSameComboAndClearAreBalancedAndIdempotent() throws {
        var registerCalls = 0
        var unregisterCalls = 0
        var installCalls = 0
        var removeCalls = 0
        var lastRegistered: GlobalHotKeyRegistration?
        var capturedCallback: (@MainActor () -> Void)?

        let controller = GlobalHotKeyController(
            registerHook: { registration, hotKeyID in
                registerCalls += 1
                lastRegistered = registration
                #expect(hotKeyID.signature == GlobalHotKeyController.hotKeySignature)
                #expect(hotKeyID.id == GlobalHotKeyController.hotKeyID)
                return (noErr, OpaquePointer(bitPattern: 100 + registerCalls))
            },
            unregisterHook: { _ in
                unregisterCalls += 1
                return noErr
            },
            installHandlerHook: { onPressed in
                installCalls += 1
                capturedCallback = onPressed
                return (noErr, OpaquePointer(bitPattern: 200))
            },
            removeHandlerHook: { _ in
                removeCalls += 1
                return noErr
            }
        )

        var pressedCount = 0
        controller.onHotKeyPressed = { pressedCount += 1 }

        let graveCombo = try #require(KeyCombo.parse("ctrl+`"))
        controller.update(combo: graveCombo)
        #expect(registerCalls == 1)
        #expect(unregisterCalls == 0)
        #expect(installCalls == 1)
        #expect(removeCalls == 0)
        #expect(!controller.lastRegistrationFailed)
        #expect(lastRegistered == GlobalHotKeyRegistration(keyCode: 50, modifiers: 4096))
        #expect(controller.activeRegistration == lastRegistered)

        // Fire simulated Carbon callback.
        capturedCallback?()
        #expect(pressedCount == 1)

        // Identical combo is a strict no-op.
        controller.update(combo: graveCombo)
        #expect(registerCalls == 1)
        #expect(unregisterCalls == 0)
        #expect(installCalls == 1)

        // Updating to a different combo unregisters old before registering new without re-installing handler.
        let spaceCombo = try #require(KeyCombo.parse("opt+space"))
        controller.update(combo: spaceCombo)
        #expect(registerCalls == 2)
        #expect(unregisterCalls == 1)
        #expect(installCalls == 1)
        #expect(controller.activeRegistration == GlobalHotKeyRegistration(keyCode: 49, modifiers: 2048))

        // Clearing unregisters cleanly.
        controller.update(combo: nil)
        #expect(unregisterCalls == 2)
        #expect(controller.activeRegistration == nil)
        #expect(!controller.lastRegistrationFailed)

        // Full teardown removes handler once; repeated calls never underflow.
        controller.handleApplicationWillTerminate()
        controller.handleApplicationWillTerminate()
        #expect(unregisterCalls == 2)
        #expect(removeCalls == 1)
    }

    @Test func failedRegistrationSetsFlagWithoutUnderflowingUnregisterOnTeardown() throws {
        var registerCalls = 0
        var unregisterCalls = 0

        let controller = GlobalHotKeyController(
            registerHook: { _, _ in
                registerCalls += 1
                return (OSStatus(eventHotKeyExistsErr), nil)
            },
            unregisterHook: { _ in
                unregisterCalls += 1
                return noErr
            },
            installHandlerHook: { _ in
                (noErr, OpaquePointer(bitPattern: 300))
            },
            removeHandlerHook: { _ in noErr }
        )

        let combo = try #require(KeyCombo.parse("ctrl+grave"))
        controller.update(combo: combo)

        #expect(registerCalls == 1)
        #expect(controller.activeRegistration == nil)
        #expect(controller.lastRegistrationFailed == true)

        controller.handleApplicationWillTerminate()
        #expect(unregisterCalls == 0)
        #expect(controller.lastRegistrationFailed == false)
    }

    @Test func graveKeyParsesAllAliasesAndMapsToCarbonKeyCode50() throws {
        for alias in ["`", "grave", "backtick", "GRAVE", "Backtick"] {
            let parsed = try #require(KeyIdentifier.parse(alias))
            #expect(parsed == .grave)
            #expect(parsed.configToken == "grave")
            #expect(parsed.displayToken == "`")
            #expect(parsed.ansiHardwareKeyCodes == [50])
            #expect(parsed.shiftedCharacterAlias == "~")
            #expect(parsed.carbonVirtualKeyCode == 50)
        }

        let combo = try #require(KeyCombo.parse("cmd+opt+`"))
        let registration = try #require(GlobalHotKeyRegistration(combo: combo))
        #expect(registration.keyCode == 50)
        #expect(registration.modifiers == (UInt32(cmdKey) | UInt32(optionKey)))
    }
}
