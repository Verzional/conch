import AppKit
import SwiftUI
import Testing

@testable import Conch

struct ConchThemeTests {
    private struct SRGBKey: Hashable {
        let r: Int
        let g: Int
        let b: Int
        let a: Int

        init?(color: NSColor) {
            guard let srgb = color.usingColorSpace(.sRGB) else { return nil }
            self.r = Int((srgb.redComponent * 255).rounded())
            self.g = Int((srgb.greenComponent * 255).rounded())
            self.b = Int((srgb.blueComponent * 255).rounded())
            self.a = Int((srgb.alphaComponent * 255).rounded())
        }
    }

    @Test func allFourteenPresetsMatchLightModeAppearanceAndHaveDistinctCanvasTokens() throws {
        let presets = ConchThemePreset.allCases
        #expect(presets.count == 14)

        let lightCount = presets.filter(\.isLight).count
        let darkCount = presets.filter { !$0.isLight }.count
        #expect(lightCount == 7)
        #expect(darkCount == 7)

        var seenCanvases: Set<SRGBKey> = []

        for preset in presets {
            let palette = ConchTheme.palette(for: preset)

            // `isLight` must align 1:1 with SwiftUI `ColorScheme` and AppKit `NSAppearance.Name`.
            if preset.isLight {
                #expect(palette.colorScheme == .light)
                #expect(palette.nsAppearanceName == .aqua)
            } else {
                #expect(palette.colorScheme == .dark)
                #expect(palette.nsAppearanceName == .darkAqua)
            }

            // `nsCanvas`, `nsTextPrimary`, and `nsLinkUnderlineColor` must resolve to valid sRGB colors.
            let canvasKey = try #require(SRGBKey(color: palette.nsCanvas))
            let textKey = try #require(SRGBKey(color: palette.nsTextPrimary))
            let underlineKey = try #require(SRGBKey(color: palette.nsLinkUnderlineColor))
            #expect(canvasKey.a == 255)
            #expect(textKey.a > 0)
            #expect(underlineKey.a > 0)

            // Every preset has a distinct canvas color token.
            #expect(
                seenCanvases.insert(canvasKey).inserted,
                "Duplicate nsCanvas token detected for preset \(preset.rawValue)"
            )
        }

        #expect(seenCanvases.count == presets.count)
    }

    @Test func paletteLookupCoversDefaultAndRepresentativeThemes() {
        #expect(ConchTheme.palette(for: .conchAbyss) == .conchAbyss)
        #expect(ConchTheme.palette(for: .conchPearl) == .conchPearl)
        #expect(ConchTheme.palette(for: .tokyoNight) == .tokyoNight)
        #expect(ConchTheme.palette(for: .gruvboxLight) == .gruvboxLight)
    }

    @Test @MainActor func overlayNSFieldRetainsPendingFocusUntilWindowAttachment() {
        let field = OverlayNSField(frame: NSRect(x: 0, y: 0, width: 200, height: 20))
        #expect(!field.hasPendingFocusRequest)

        field.requestFocus(selectAll: true)
        #expect(field.hasPendingFocusRequest)

        // While detached (`window == nil`), attempting focus must NOT drop the pending request.
        #expect(!field.attemptPendingFocusIfReady())
        #expect(field.hasPendingFocusRequest)

        // Once attached to a non-key/invisible window, attempting focus clears the stale request
        // cleanly without stealing focus unexpectedly.
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView?.addSubview(field)
        #expect(!field.attemptPendingFocusIfReady())
        #expect(!field.hasPendingFocusRequest)
    }

    @Test @MainActor func systemAppearanceObserverNotifiesOnlyOnPolarityFlip() {
        let observer = SystemAppearanceObserver(
            initialIsDarkMode: true,
            observeSystemChanges: false
        )
        var transitions: [Bool] = []
        observer.onChange = { transitions.append($0) }

        #expect(observer.isDarkMode == true)
        observer.updateForTesting(isDarkMode: true)
        #expect(transitions.isEmpty)

        observer.updateForTesting(isDarkMode: false)
        #expect(observer.isDarkMode == false)
        #expect(transitions == [false])

        observer.updateForTesting(isDarkMode: false)
        #expect(transitions == [false])

        observer.updateForTesting(isDarkMode: true)
        #expect(observer.isDarkMode == true)
        #expect(transitions == [false, true])
    }

    @Test @MainActor func coordinatorPropagatesSystemAppearanceAcrossAllWindows() throws {
        let root = try TestFixtures.makeTempDirectory(prefix: "conch-appearance-sync")
        defer { try? FileManager.default.removeItem(at: root) }
        let (defaults, suiteName) = TestFixtures.makeIsolatedUserDefaults(
            prefix: "com.conch.tests.appearance"
        )
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let observer = SystemAppearanceObserver(
            initialIsDarkMode: true,
            observeSystemChanges: false
        )
        let coordinator = AppWindowCoordinator(
            userDefaults: defaults,
            configURL: root.appendingPathComponent("config.toml"),
            detectFirstRun: { .none },
            dockedModeFileURL: nil,
            databaseURL: root.appendingPathComponent("conch.sqlite"),
            startWatchingWorkspaces: false,
            systemAppearanceObserver: observer
        )

        let primary = coordinator.makeWindowState(windowID: UUID())
        let secondary = coordinator.makeWindowState(windowID: UUID())

        // Manual mode (default): system appearance changes do not alter effectiveTheme.
        #expect(coordinator.resolvedTheme == .conchAbyss)
        #expect(primary.effectiveTheme == .conchAbyss)
        #expect(secondary.effectiveTheme == .conchAbyss)

        observer.updateForTesting(isDarkMode: false)
        #expect(coordinator.isSystemDarkMode == false)
        #expect(coordinator.resolvedTheme == .conchAbyss)
        #expect(primary.effectiveTheme == .conchAbyss)
        #expect(secondary.effectiveTheme == .conchAbyss)

        // Enable Follow System with Tokyo Night pair: Light macOS resolves to Tokyo Night Day.
        var updated = coordinator.config
        updated.theme = .tokyoNight
        updated.followSystemAppearance = true
        coordinator.updateConfig(updated)

        #expect(coordinator.resolvedTheme == .tokyoNightDay)
        #expect(primary.effectiveTheme == .tokyoNightDay)
        #expect(secondary.effectiveTheme == .tokyoNightDay)

        // Flip macOS back to Dark: both windows resolve to Tokyo Night.
        observer.updateForTesting(isDarkMode: true)
        #expect(coordinator.resolvedTheme == .tokyoNight)
        #expect(primary.effectiveTheme == .tokyoNight)
        #expect(secondary.effectiveTheme == .tokyoNight)

        // Newly opened windows inherit the coordinator's current system appearance immediately.
        observer.updateForTesting(isDarkMode: false)
        let third = coordinator.makeWindowState(windowID: UUID())
        #expect(third.effectiveTheme == .tokyoNightDay)
        #expect(NSApp?.appearance == nil)
    }
}
