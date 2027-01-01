import Carbon.HIToolbox
import Foundation
import Observation

/// Pure Carbon virtual key + modifier registration descriptor derived from `KeyCombo`.
nonisolated struct GlobalHotKeyRegistration: Equatable, Sendable {
    let keyCode: UInt32
    let modifiers: UInt32

    init(keyCode: UInt32, modifiers: UInt32) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    init?(combo: KeyCombo) {
        guard let keyCode = combo.key.carbonVirtualKeyCode else { return nil }
        let modifiers = combo.modifiers.carbonModifierFlags
        guard modifiers != 0 else { return nil }
        self.keyCode = keyCode
        self.modifiers = modifiers
    }
}

/// Manages Conch's opt-in system-wide Carbon hotkey (`RegisterEventHotKey` / `UnregisterEventHotKey`)
/// for the Drop-Down Quick Terminal.
///
/// Mirrors `SecureKeyboardEntryController` with injectable hooks so lifecycle, idempotency,
/// and registration-conflict paths are unit-tested without touching the system hotkey table.
@Observable
@MainActor
final class GlobalHotKeyController {
    nonisolated static let hotKeySignature: OSType = 0x434E_4348  // 'CNCH'
    nonisolated static let hotKeyID: UInt32 = 1

    typealias RegisterHook =
        @MainActor (
            _ registration: GlobalHotKeyRegistration,
            _ hotKeyID: EventHotKeyID
        ) -> (status: OSStatus, hotKeyRef: EventHotKeyRef?)
    typealias UnregisterHook = (_ hotKeyRef: EventHotKeyRef) -> OSStatus
    typealias InstallHandlerHook =
        @MainActor (
            _ onPressed: @escaping @MainActor () -> Void
        ) -> (status: OSStatus, handlerRef: EventHandlerRef?)
    typealias RemoveHandlerHook = (_ handlerRef: EventHandlerRef) -> OSStatus

    @ObservationIgnored var onHotKeyPressed: (() -> Void)?

    private(set) var activeRegistration: GlobalHotKeyRegistration?
    private(set) var lastRegistrationFailed: Bool = false

    @ObservationIgnored private let registerHook: RegisterHook
    @ObservationIgnored nonisolated(unsafe) private let unregisterHook: UnregisterHook
    @ObservationIgnored private let customInstallHandlerHook: InstallHandlerHook?
    @ObservationIgnored nonisolated(unsafe) private let removeHandlerHook: RemoveHandlerHook
    @ObservationIgnored nonisolated(unsafe) private var hotKeyRef: EventHotKeyRef?
    @ObservationIgnored nonisolated(unsafe) private var eventHandlerRef: EventHandlerRef?

    init(
        registerHook: @escaping RegisterHook = GlobalHotKeyController.defaultRegisterHotKey,
        unregisterHook: @escaping UnregisterHook = { UnregisterEventHotKey($0) },
        installHandlerHook: InstallHandlerHook? = nil,
        removeHandlerHook: @escaping RemoveHandlerHook = { RemoveEventHandler($0) }
    ) {
        self.registerHook = registerHook
        self.unregisterHook = unregisterHook
        self.customInstallHandlerHook = installHandlerHook
        self.removeHandlerHook = removeHandlerHook
    }

    deinit {
        if let ref = hotKeyRef {
            _ = unregisterHook(ref)
            hotKeyRef = nil
        }
        if let handler = eventHandlerRef {
            _ = removeHandlerHook(handler)
            eventHandlerRef = nil
        }
    }

    /// Reconciles the registered system hotkey with `combo`.
    /// Passing `nil` unregisters any active hotkey cleanly; passing an identical combo is a no-op.
    func update(combo: KeyCombo?) {
        guard let combo else {
            unregisterHotKeyOnly()
            lastRegistrationFailed = false
            return
        }

        guard let registration = GlobalHotKeyRegistration(combo: combo) else {
            unregisterHotKeyOnly()
            lastRegistrationFailed = true
            return
        }

        if activeRegistration == registration && !lastRegistrationFailed {
            return
        }

        unregisterHotKeyOnly()

        guard installHandlerIfNeeded() else {
            lastRegistrationFailed = true
            return
        }

        let hotKeyID = EventHotKeyID(
            signature: Self.hotKeySignature,
            id: Self.hotKeyID
        )
        let result = registerHook(registration, hotKeyID)
        if result.status == noErr {
            hotKeyRef = result.hotKeyRef
            activeRegistration = registration
            lastRegistrationFailed = false
        } else {
            hotKeyRef = nil
            activeRegistration = nil
            lastRegistrationFailed = true
        }
    }

    /// Idempotently unregisters the active Carbon hotkey and removes the event handler.
    func unregister() {
        unregisterHotKeyOnly()
        if let handler = eventHandlerRef {
            _ = removeHandlerHook(handler)
            eventHandlerRef = nil
        }
        lastRegistrationFailed = false
    }

    func handleApplicationWillTerminate() {
        unregister()
    }

    private func handleHotKeyPressed() {
        onHotKeyPressed?()
    }

    private func unregisterHotKeyOnly() {
        if let ref = hotKeyRef {
            _ = unregisterHook(ref)
            hotKeyRef = nil
        }
        activeRegistration = nil
    }

    private func installHandlerIfNeeded() -> Bool {
        if eventHandlerRef != nil {
            return true
        }
        let result: (status: OSStatus, handlerRef: EventHandlerRef?)
        if let customInstallHandlerHook {
            result = customInstallHandlerHook { [weak self] in
                self?.handleHotKeyPressed()
            }
        } else {
            result = Self.defaultInstallHandler(owner: self)
        }
        guard result.status == noErr else {
            return false
        }
        eventHandlerRef = result.handlerRef
        return true
    }

    private static func defaultRegisterHotKey(
        _ registration: GlobalHotKeyRegistration,
        hotKeyID: EventHotKeyID
    ) -> (status: OSStatus, hotKeyRef: EventHotKeyRef?) {
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            registration.keyCode,
            registration.modifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &ref
        )
        return (status, ref)
    }

    private static func defaultInstallHandler(
        owner: GlobalHotKeyController
    ) -> (status: OSStatus, handlerRef: EventHandlerRef?) {
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        var handlerRef: EventHandlerRef?
        let userData = Unmanaged.passUnretained(owner).toOpaque()
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData -> OSStatus in
                guard let event, let userData else {
                    return OSStatus(eventNotHandledErr)
                }
                var hotKeyID = EventHotKeyID()
                let paramStatus = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                guard paramStatus == noErr,
                    hotKeyID.signature == GlobalHotKeyController.hotKeySignature,
                    hotKeyID.id == GlobalHotKeyController.hotKeyID
                else {
                    return OSStatus(eventNotHandledErr)
                }
                let controller = Unmanaged<GlobalHotKeyController>.fromOpaque(userData)
                    .takeUnretainedValue()
                Task { @MainActor [weak controller] in
                    controller?.handleHotKeyPressed()
                }
                return noErr
            },
            1,
            &eventType,
            userData,
            &handlerRef
        )
        return (status, handlerRef)
    }
}
