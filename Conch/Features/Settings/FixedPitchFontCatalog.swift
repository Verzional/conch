import AppKit
import CoreText
import Foundation

/// Discovers user-installed fixed-pitch font families via `NSFontManager` (excluding legacy
/// `/System/Library/Fonts/Supplemental` fonts) and merges them with Conch's curated built-in
/// developer font roster into a flat, alphabetically sorted list for Settings.
enum FixedPitchFontCatalog {
    nonisolated static let builtInFamilies: [String] = [
        "JetBrains Mono",
        "Menlo",
        "Monaco",
        ConchConfig.fallbackFontFamily,
    ]

    nonisolated static func isUserInstalledFontURL(_ url: URL?) -> Bool {
        guard let path = url?.standardizedFileURL.path, !path.isEmpty else {
            return false
        }
        return !path.hasPrefix("/System/Library/Fonts/")
    }

    nonisolated static func buildFontOptions(
        installedFamilies: [String],
        configuredFamily: String
    ) -> [String] {
        var seenLowercased: Set<String> = []
        var options: [String] = []

        func appendIfValid(_ raw: String) {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, !trimmed.hasPrefix(".") else { return }
            guard seenLowercased.insert(trimmed.lowercased()).inserted else { return }
            options.append(trimmed)
        }

        for family in builtInFamilies {
            appendIfValid(family)
        }
        for family in installedFamilies {
            appendIfValid(family)
        }
        appendIfValid(configuredFamily)

        return options.sorted {
            $0.localizedCaseInsensitiveCompare($1) == .orderedAscending
        }
    }

    static func installedFixedPitchFamilies() -> [String] {
        let fontNames = NSFontManager.shared.availableFontNames(with: .fixedPitchFontMask) ?? []
        var seenLowercased: Set<String> = []
        var families: [String] = []

        for postScriptName in fontNames {
            let descriptor = CTFontDescriptorCreateWithAttributes(
                [kCTFontNameAttribute: postScriptName] as CFDictionary
            )
            let fontURL = CTFontDescriptorCopyAttribute(descriptor, kCTFontURLAttribute) as? URL
            guard isUserInstalledFontURL(fontURL) else { continue }

            let rawFamily =
                (CTFontDescriptorCopyAttribute(descriptor, kCTFontFamilyNameAttribute) as? String)
                ?? NSFont(name: postScriptName, size: 13)?.familyName
            guard let trimmed = rawFamily?.trimmingCharacters(in: .whitespacesAndNewlines),
                !trimmed.isEmpty,
                !trimmed.hasPrefix(".")
            else {
                continue
            }
            if seenLowercased.insert(trimmed.lowercased()).inserted {
                families.append(trimmed)
            }
        }

        return families.sorted {
            $0.localizedCaseInsensitiveCompare($1) == .orderedAscending
        }
    }
}
