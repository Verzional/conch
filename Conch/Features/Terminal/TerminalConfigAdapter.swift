import AppKit
import GhosttyTerminal
import SwiftUI

enum TerminalConfigAdapter {
    nonisolated static let windowPaddingX: CGFloat = 10
    nonisolated static let windowPaddingY: CGFloat = 6
    nonisolated static let windowPaddingBottom: CGFloat = 0

    /// Resolves a guaranteed fixed-pitch `NSFont` matching the user's configured terminal font.
    /// Never passes `"SF Mono"` to `NSFont(name:size:)` (which fails on macOS and falls back
    /// to proportional SF Pro); always falls back to `NSFont.monospacedSystemFont`.
    static func monospacedNSFont(
        for config: ConchConfig,
        size overrideSize: CGFloat? = nil,
        weight: NSFont.Weight = .regular
    ) -> NSFont {
        let resolvedSize = overrideSize ?? CGFloat(ConchConfig.clampedFontSize(config.fontSize))
        let family = config.normalizedFontFamily

        if family.isEmpty || family.caseInsensitiveCompare("SF Mono") == .orderedSame {
            return NSFont.monospacedSystemFont(ofSize: resolvedSize, weight: weight)
        }

        let fontManagerWeight = weight == .regular ? 5 : 6
        if let familyFont = NSFontManager.shared.font(
            withFamily: family,
            traits: [],
            weight: fontManagerWeight,
            size: resolvedSize
        ), familyFont.isFixedPitch {
            return familyFont
        }

        if let directFont = NSFont(name: family, size: resolvedSize), directFont.isFixedPitch {
            return directFont
        }

        let descriptor = NSFontDescriptor(fontAttributes: [.family: family])
        if let descriptorFont = NSFont(descriptor: descriptor, size: resolvedSize),
            descriptorFont.isFixedPitch,
            descriptorFont.familyName?.caseInsensitiveCompare(family) == .orderedSame
        {
            return descriptorFont
        }

        return NSFont.monospacedSystemFont(ofSize: resolvedSize, weight: weight)
    }

    static func monospacedFont(
        for config: ConchConfig,
        size overrideSize: CGFloat? = nil,
        weight: NSFont.Weight = .regular
    ) -> Font {
        let resolvedSize = overrideSize ?? CGFloat(ConchConfig.clampedFontSize(config.fontSize))
        let family = config.normalizedFontFamily
        if family.isEmpty || family.caseInsensitiveCompare("SF Mono") == .orderedSame {
            return .system(
                size: resolvedSize,
                weight: weight == .regular ? .regular : .medium,
                design: .monospaced
            )
        }
        return Font(monospacedNSFont(for: config, size: resolvedSize, weight: weight))
    }

    static func backgroundHex(for preset: ConchThemePreset) -> String {
        spec(for: preset).background
    }

    static func backgroundRGB(for preset: ConchThemePreset) -> (
        red: Double, green: Double, blue: Double
    ) {
        rgb(fromHex: spec(for: preset).background)
    }

    static func backgroundColor(for config: ConchConfig) -> Color {
        let components = backgroundRGB(for: config.theme)
        return Color(
            .sRGB,
            red: components.red,
            green: components.green,
            blue: components.blue,
            opacity: 1
        )
    }

    static func backgroundNSColor(for config: ConchConfig) -> NSColor {
        let components = backgroundRGB(for: config.theme)
        return NSColor(
            srgbRed: components.red,
            green: components.green,
            blue: components.blue,
            alpha: 1
        )
    }

    static func backgroundCGColor(for config: ConchConfig) -> CGColor {
        backgroundNSColor(for: config).cgColor
    }

    static func terminalTheme(for config: ConchConfig) -> TerminalTheme {
        let palette = paletteConfiguration(for: config.theme)
        return TerminalTheme(light: palette, dark: palette)
    }

    static func terminalConfiguration(for config: ConchConfig) -> TerminalConfiguration {
        TerminalConfiguration { builder in
            builder.withFontFamily(config.normalizedFontFamily)
            builder.withFontSize(Float(ConchConfig.clampedFontSize(config.fontSize)))
            builder.withWindowPaddingX(Int(windowPaddingX))
            builder.withCustom(
                "window-padding-y",
                "\(Int(windowPaddingY)),\(Int(windowPaddingBottom))"
            )
            builder.withCustom("link-url", "true")
            builder.withCustom("link-previews", "true")
            builder.withCustom("macos-option-as-alt", config.optionAsAlt.rawValue)
            builder.withCustom("minimum-contrast", config.theme.isLight ? "3" : "1")
        }
    }

    private static func paletteConfiguration(for preset: ConchThemePreset) -> TerminalConfiguration
    {
        let spec = spec(for: preset)
        return TerminalConfiguration { builder in
            builder.withBackground(spec.background)
            builder.withForeground(spec.foreground)
            builder.withCursorColor(spec.cursor)
            builder.withSelectionBackground(spec.selection)
            for (index, color) in spec.ansi.enumerated() {
                builder.withPalette(index, color: "#\(color)")
            }
        }
    }

    private static func rgb(fromHex hex: String) -> (red: Double, green: Double, blue: Double) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard cleaned.count == 6, let value = UInt32(cleaned, radix: 16) else {
            return (17.0 / 255.0, 18.0 / 255.0, 22.0 / 255.0)
        }
        let red = Double((value >> 16) & 0xFF) / 255.0
        let green = Double((value >> 8) & 0xFF) / 255.0
        let blue = Double(value & 0xFF) / 255.0
        return (red, green, blue)
    }

    private struct ThemeSpec {
        let background: String
        let foreground: String
        let cursor: String
        let selection: String
        let ansi: [String]
    }

    private static func spec(for preset: ConchThemePreset) -> ThemeSpec {
        switch preset {
        case .ghosttyDark:
            ThemeSpec(
                background: "111216",
                foreground: "E4E4E7",
                cursor: "E4E4E7",
                selection: "272A34",
                ansi: [
                    "1B1D24", "C8707A", "8FB573", "D2B26F", "7A9CC6", "A98BC0", "6FB5B0", "C9CCD3",
                    "4A4E5A", "E0868F", "A6CC8A", "E4C888", "94B4DB", "C2A3D6", "8AC9C4", "EDEEF1",
                ]
            )
        case .catppuccinMocha:
            ThemeSpec(
                background: "1E1E2E",
                foreground: "CDD6F4",
                cursor: "F5E0DC",
                selection: "585B70",
                ansi: [
                    "45475A", "F38BA8", "A6E3A1", "F9E2AF", "89B4FA", "F5C2E7", "94E2D5", "BAC2DE",
                    "585B70", "F38BA8", "A6E3A1", "F9E2AF", "89B4FA", "F5C2E7", "94E2D5", "A6ADC8",
                ]
            )
        case .tokyoNight:
            ThemeSpec(
                background: "1A1B26",
                foreground: "C0CAF5",
                cursor: "C0CAF5",
                selection: "283457",
                ansi: [
                    "15161E", "F7768E", "9ECE6A", "E0AF68", "7AA2F7", "BB9AF7", "7DCFFF", "A9B1D6",
                    "414868", "F7768E", "9ECE6A", "E0AF68", "7AA2F7", "BB9AF7", "7DCFFF", "C0CAF5",
                ]
            )
        case .tokyoNightDay:
            ThemeSpec(
                background: "E1E2E7",
                foreground: "3760BF",
                cursor: "3760BF",
                selection: "B7C1E3",
                ansi: [
                    "E9E9ED", "F52A65", "587539", "8C6C3E", "2E7DE9", "9854F1", "007197", "6172B0",
                    "A1A6C5", "F52A65", "587539", "8C6C3E", "2E7DE9", "9854F1", "007197", "3760BF",
                ]
            )
        case .catppuccinLatte:
            ThemeSpec(
                background: "EFF1F5",
                foreground: "4C4F69",
                cursor: "DC8A78",
                selection: "ACB0BE",
                ansi: [
                    "5C5F77", "D20F39", "40A02B", "DF8E1D", "1E66F5", "EA76CB", "179299", "ACB0BE",
                    "6C6F85", "DE293E", "49AF3D", "EEA02D", "456EFF", "FE85D8", "2D9FA8", "BCC0CC",
                ]
            )
        }
    }
}
