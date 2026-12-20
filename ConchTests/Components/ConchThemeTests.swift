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
}
