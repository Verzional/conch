import Foundation
import Testing

@testable import Conch

struct ConchConfigTests {
    @Test func defaultsMatchSpec() {
        let config = ConchConfig.default
        #expect(config.fontFamily == "SF Mono")
        #expect(config.fontSize == 13.0)
        #expect(config.theme == .ghosttyDark)
        #expect(config.defaultShell.isEmpty)
        #expect(config.externalEditor == "code")
        #expect(config.normalizedDefaultShell == nil)
    }

    @Test func parsesQuotedBareAndCommentedValues() {
        let toml = """
            # leading comment
            font_family = "JetBrains Mono" # trailing comment
            font-size = 15
            theme = 'tokyo-night'
            default_shell = "/bin/zsh"
            external_editor = zed
            unknown_key = "ignored"
            """
        let config = ConchConfig.parse(toml)
        #expect(config.fontFamily == "JetBrains Mono")
        #expect(config.fontSize == 15)
        #expect(config.theme == .tokyoNight)
        #expect(config.defaultShell == "/bin/zsh")
        #expect(config.externalEditor == "zed")
    }

    @Test func hashInsideQuotesIsNotAComment() {
        let config = ConchConfig.parse(#"font_family = "Font #1""#)
        #expect(config.fontFamily == "Font #1")
    }

    @Test func clampsFontSizeAndFallsBackOnInvalidTheme() {
        #expect(ConchConfig.parse("font_size = 4").fontSize == 9)
        #expect(ConchConfig.parse("font_size = 500").fontSize == 32)
        #expect(ConchConfig.parse(#"theme = "solarized""#).theme == .ghosttyDark)
        #expect(ConchConfig.clampedFontSize(.nan) == 13)
        #expect(ConchConfig.clampedFontSize(.infinity) == 13)
    }

    @Test func serializationRoundTrips() {
        var config = ConchConfig()
        config.fontFamily = #"Quote "Mono" \ Slash"#
        config.fontSize = 14.5
        config.theme = .catppuccinMocha
        config.defaultShell = "/opt/homebrew/bin/fish"
        config.externalEditor = "cursor"
        #expect(ConchConfig.parse(config.serializedTOML()) == config)
    }

    @Test func saveAndLoadUseTemporaryDirectory() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("conch-config-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("nested/config.toml")

        var config = ConchConfig()
        config.fontSize = 18
        config.theme = .tokyoNight
        try config.save(to: url)

        #expect(ConchConfig.load(from: url) == config)
        #expect(
            ConchConfig.load(from: directory.appendingPathComponent("missing.toml")) == .default)
    }

    @Test func normalizesBlankValues() {
        var config = ConchConfig()
        config.fontFamily = "   "
        config.defaultShell = "  /bin/bash  "
        #expect(config.normalizedFontFamily == "SF Mono")
        #expect(config.normalizedDefaultShell == "/bin/bash")
    }

    @Test func parsesSerializesAndResolvesGlobalPresets() {
        let toml = """
            font_family = "SF Mono"
            font_size = 13

            [[presets.web.tabs]]
            name = "API"
            kind = "server"
            cmd = "pnpm api"

            [[presets.web.tabs]]
            name = "Web"
            kind = "server"
            cmd = "pnpm dev"

            [[presets.default.tabs]]
            name = "Custom Agent"
            kind = "agent"
            cmd = "agy"
            """

        let parsed = ConchConfig.parse(toml)
        #expect(
            parsed.resolvedPreset(named: "web") == [
                TabRecipe(name: "API", kind: .server, cmd: "pnpm api"),
                TabRecipe(name: "Web", kind: .server, cmd: "pnpm dev"),
            ]
        )
        #expect(
            parsed.resolvedPreset(named: nil) == [
                TabRecipe(name: "Custom Agent", kind: .agent, cmd: "agy")
            ]
        )
        #expect(parsed.resolvedPreset(named: "missing") == nil)

        // Serialization preserves presets across round-trips.
        let roundTripped = ConchConfig.parse(parsed.serializedTOML())
        #expect(roundTripped == parsed)

        // Built-in default preset is provided when config defines no `default` preset.
        let emptyPresets = ConchConfig.default
        #expect(emptyPresets.resolvedPreset(named: nil) == ConchConfig.builtInDefaultPreset)
        #expect(emptyPresets.resolvedPreset(named: "default") == ConchConfig.builtInDefaultPreset)
    }
}

struct WorkspaceRecipeTests {
    @Test func parsesAgentServerShellTabs() {
        let toml = """
            [[tabs]]
            name = "Agent"
            kind = "agent"
            cmd = "antigravity"

            [[tabs]]
            name = "Server"
            kind = "server"
            cmd = "pnpm dev"

            [[tabs]]
            name = "Shell"
            kind = "shell"
            """
        let recipe = WorkspaceRecipe.parse(toml)
        #expect(
            recipe.tabs == [
                TabRecipe(name: "Agent", kind: .agent, cmd: "antigravity"),
                TabRecipe(name: "Server", kind: .server, cmd: "pnpm dev"),
                TabRecipe(name: "Shell", kind: .shell, cmd: nil),
            ])
    }

    @Test func invalidKindFallsBackToShellAndMissingNameIsDerived() {
        let toml = """
            [[tabs]]
            kind = "bogus"

            [[tabs]]
            kind = "server"
            cmd = "   "
            """
        let recipe = WorkspaceRecipe.parse(toml)
        #expect(recipe.tabs.count == 2)
        #expect(recipe.tabs[0] == TabRecipe(name: "Shell", kind: .shell, cmd: nil))
        #expect(recipe.tabs[1] == TabRecipe(name: "Server", kind: .server, cmd: nil))
    }

    @Test func dropsEmptyBlocksAndIgnoresUnknownSections() {
        let toml = """
            [settings]
            name = "ignored"

            [[tabs]]

            [[tabs]]
            name = "Only"
            """
        let recipe = WorkspaceRecipe.parse(toml)
        #expect(recipe.tabs == [TabRecipe(name: "Only", kind: .shell, cmd: nil)])
        #expect(WorkspaceRecipe.parse("not toml at all").tabs.isEmpty)
    }

    @Test func loadsFromWorkspaceDirectory() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("conch-recipe-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        #expect(WorkspaceRecipe.load(forWorkspaceAt: directory) == nil)

        let toml = "[[tabs]]\nname = \"Dev\"\nkind = \"server\"\ncmd = \"go run .\"\n"
        try toml.write(
            to: directory.appendingPathComponent(WorkspaceRecipe.fileName),
            atomically: true, encoding: .utf8)

        #expect(
            WorkspaceRecipe.load(forWorkspaceAt: directory)?.tabs == [
                TabRecipe(name: "Dev", kind: .server, cmd: "go run .")
            ])
    }
}
