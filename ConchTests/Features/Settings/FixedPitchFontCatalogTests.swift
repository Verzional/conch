import Foundation
import Testing

@testable import Conch

struct FixedPitchFontCatalogTests {
    @Test func buildFontOptionsExpandsBuiltInRosterWithUserInstalledFontsAlphabetically() {
        let installed = [
            "Menlo",
            ".SFNSMono",
            ".AppleSystemUIFontMonospaced",
            "sf mono",
            "  jetbrains mono  ",
            "Berkeley Mono",
            "Fira Code",
            "",
            "   ",
        ]

        let options = FixedPitchFontCatalog.buildFontOptions(
            installedFamilies: installed,
            configuredFamily: "SF Mono"
        )

        #expect(
            options == [
                "Berkeley Mono",
                "Fira Code",
                "JetBrains Mono",
                "Menlo",
                "Monaco",
                "SF Mono",
            ]
        )
    }

    @Test func buildFontOptionsPreservesBuiltInsAndUninstalledConfiguredFamily() {
        let options = FixedPitchFontCatalog.buildFontOptions(
            installedFamilies: [],
            configuredFamily: "Custom Synced Mono"
        )

        #expect(
            options == [
                "Custom Synced Mono",
                "JetBrains Mono",
                "Menlo",
                "Monaco",
                "SF Mono",
            ]
        )
    }

    @Test func isUserInstalledFontURLExcludesSystemSupplementalFonts() {
        #expect(
            !FixedPitchFontCatalog.isUserInstalledFontURL(
                URL(fileURLWithPath: "/System/Library/Fonts/Supplemental/Courier New.ttf")
            )
        )
        #expect(
            !FixedPitchFontCatalog.isUserInstalledFontURL(
                URL(fileURLWithPath: "/System/Library/Fonts/Supplemental/Andale Mono.ttf")
            )
        )
        #expect(
            !FixedPitchFontCatalog.isUserInstalledFontURL(
                URL(fileURLWithPath: "/System/Library/Fonts/Supplemental/PTMono.ttc")
            )
        )
        #expect(!FixedPitchFontCatalog.isUserInstalledFontURL(nil))

        #expect(
            FixedPitchFontCatalog.isUserInstalledFontURL(
                URL(fileURLWithPath: "/Library/Fonts/BerkeleyMono-Regular.otf")
            )
        )
        #expect(
            FixedPitchFontCatalog.isUserInstalledFontURL(
                FileManager.default.homeDirectoryForCurrentUser
                    .appendingPathComponent("Library/Fonts/FiraCode-Regular.ttf")
            )
        )
    }

    @Test @MainActor func installedFixedPitchFamiliesExcludesLegacySupplementalAndPrivateFonts() {
        let families = FixedPitchFontCatalog.installedFixedPitchFamilies()
        #expect(!families.contains("Courier New"))
        #expect(!families.contains("Andale Mono"))
        #expect(!families.contains("PT Mono"))
        #expect(families.allSatisfy { !$0.hasPrefix(".") && !$0.isEmpty })

        let lowercased = families.map { $0.lowercased() }
        #expect(Set(lowercased).count == lowercased.count)
    }
}
