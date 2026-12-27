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
        #expect(coordinator.resolvedTheme == .builtIn(.conchAbyss))
        #expect(primary.effectiveTheme == .builtIn(.conchAbyss))
        #expect(secondary.effectiveTheme == .builtIn(.conchAbyss))

        observer.updateForTesting(isDarkMode: false)
        #expect(coordinator.isSystemDarkMode == false)
        #expect(coordinator.resolvedTheme == .builtIn(.conchAbyss))
        #expect(primary.effectiveTheme == .builtIn(.conchAbyss))
        #expect(secondary.effectiveTheme == .builtIn(.conchAbyss))

        // Enable Follow System with Tokyo Night pair: Light macOS resolves to Tokyo Night Day.
        var updated = coordinator.config
        updated.theme = .tokyoNight
        updated.followSystemAppearance = true
        coordinator.updateConfig(updated)

        #expect(coordinator.resolvedTheme == .builtIn(.tokyoNightDay))
        #expect(primary.effectiveTheme == .builtIn(.tokyoNightDay))
        #expect(secondary.effectiveTheme == .builtIn(.tokyoNightDay))

        // Flip macOS back to Dark: both windows resolve to Tokyo Night.
        observer.updateForTesting(isDarkMode: true)
        #expect(coordinator.resolvedTheme == .builtIn(.tokyoNight))
        #expect(primary.effectiveTheme == .builtIn(.tokyoNight))
        #expect(secondary.effectiveTheme == .builtIn(.tokyoNight))

        // Newly opened windows inherit the coordinator's current system appearance immediately.
        observer.updateForTesting(isDarkMode: false)
        let third = coordinator.makeWindowState(windowID: UUID())
        #expect(third.effectiveTheme == .builtIn(.tokyoNightDay))
        #expect(NSApp?.appearance == nil)
    }

    @Test func derivedPaletteSupportsDarkAndLightCustomThemes() throws {
        let darkCustom = try #require(
            CustomThemeLoader.parse(
                """
                background = #191724
                foreground = #e0def4
                palette = 1=#eb6f92
                palette = 2=#31748f
                """,
                name: "rose-pine"
            )
        )
        let darkPalette = ConchPalette.derived(from: darkCustom)
        #expect(darkPalette == ConchTheme.palette(for: .custom(darkCustom)))
        #expect(darkPalette.colorScheme == .dark)
        #expect(darkPalette.nsAppearanceName == .darkAqua)
        #expect(darkPalette.elevated != darkPalette.canvas)
        #expect(darkPalette.sidebar != darkPalette.canvas)

        let darkCanvas = try #require(SRGBKey(color: darkPalette.nsCanvas))
        let darkText = try #require(SRGBKey(color: darkPalette.nsTextPrimary))
        let darkUnderline = try #require(SRGBKey(color: darkPalette.nsLinkUnderlineColor))
        let expectedDarkCanvas = SRGBKey(
            color: NSColor(srgbRed: 25 / 255, green: 23 / 255, blue: 36 / 255, alpha: 1)
        )
        #expect(darkCanvas == expectedDarkCanvas)
        #expect(darkText.a > 0)
        #expect(darkUnderline.a > 0)

        let lightCustom = try #require(
            CustomThemeLoader.parse(
                """
                background #faf4ed
                foreground #575279
                color1 #b4637a
                color2 #286983
                """,
                name: "rose-pine-dawn"
            )
        )
        let lightPalette = ConchPalette.derived(from: lightCustom)
        #expect(lightPalette == ConchTheme.palette(for: .custom(lightCustom)))
        #expect(lightPalette.colorScheme == .light)
        #expect(lightPalette.nsAppearanceName == .aqua)
        #expect(lightPalette.elevated != lightPalette.canvas)
        #expect(lightPalette.sidebar != lightPalette.canvas)

        let lightCanvas = try #require(SRGBKey(color: lightPalette.nsCanvas))
        let lightText = try #require(SRGBKey(color: lightPalette.nsTextPrimary))
        #expect(lightCanvas.a == 255)
        #expect(lightText.a > 0)
    }

    @Test @MainActor func coordinatorLiveReloadsEditedCustomThemeAcrossAllWindows() throws {
        let root = try TestFixtures.makeTempDirectory(prefix: "conch-custom-reload")
        defer { try? FileManager.default.removeItem(at: root) }
        let (defaults, suiteName) = TestFixtures.makeIsolatedUserDefaults(
            prefix: "com.conch.tests.custom-reload"
        )
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let themesDir = root.appendingPathComponent("themes", isDirectory: true)
        try FileManager.default.createDirectory(at: themesDir, withIntermediateDirectories: true)
        let themeFile = themesDir.appendingPathComponent("rose-pine.conf")
        try "background = #191724\nforeground = #e0def4\n".write(
            to: themeFile,
            atomically: true,
            encoding: .utf8
        )

        let configURL = root.appendingPathComponent("config.toml")
        try "theme = \"rose-pine\"\n".write(to: configURL, atomically: true, encoding: .utf8)

        let coordinator = AppWindowCoordinator(
            userDefaults: defaults,
            configURL: configURL,
            detectFirstRun: { .none },
            dockedModeFileURL: nil,
            databaseURL: root.appendingPathComponent("conch.sqlite"),
            startWatchingWorkspaces: false
        )
        let primary = coordinator.makeWindowState(windowID: UUID())
        let secondary = coordinator.makeWindowState(windowID: UUID())

        #expect(coordinator.customThemes.count == 1)
        if case .custom(let loaded) = primary.effectiveTheme {
            #expect(loaded.background == "#191724")
        } else {
            Issue.record("Expected custom theme on primary window")
        }
        #expect(secondary.effectiveTheme == primary.effectiveTheme)

        // Edit the theme file on disk without changing config.toml and reload (⌘⇧,).
        try "background = #232136\nforeground = #e0def4\n".write(
            to: themeFile,
            atomically: true,
            encoding: .utf8
        )
        coordinator.reloadConfigFromDisk()

        if case .custom(let updated) = primary.effectiveTheme {
            #expect(updated.background == "#232136")
        } else {
            Issue.record("Expected updated custom theme on primary window after reload")
        }
        #expect(secondary.effectiveTheme == primary.effectiveTheme)
        #expect(NSApp?.appearance == nil)
    }
}
