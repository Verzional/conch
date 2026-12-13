import Foundation
import Testing

@testable import Conch

struct TerminalScrollbackCodecTests {
    @Test func preservesSGRStylingAndStripsOSCCursorAndPrivateModes() {
        let raw =
            "\u{1B}]7;file://host/Users/dev/repo\u{07}"
            + "\u{1B}]133;A\u{07}"
            + "\u{1B}[2J\u{1B}[999;1H\u{1B}[?25l"
            + "\u{1B}[2m❯\u{1B}[0m \u{1B}[1mgit status\u{1B}[0m\r\n"
            + "\u{1B}[38;2;74;222;128m M README.md\n"
            + "\u{1B}]133;D;0\u{1B}\\"
            + "\n   \n"

        let sanitized = TerminalScrollbackCodec.sanitizeForPersistence(raw)
        #expect(
            sanitized
                == "\u{1B}[2m❯\u{1B}[0m \u{1B}[1mgit status\u{1B}[0m\n\u{1B}[38;2;74;222;128m M README.md\u{1B}[0m"
        )
    }

    @Test func convertsCursorForwardAndRepeatSequencesForColumnSpacing() {
        let raw = "AGENTS.md\u{1B}[3CConch\u{1B}[CREADME.md\n-\u{1B}[4b"
        let sanitized = TerminalScrollbackCodec.sanitizeForPersistence(raw)
        #expect(sanitized == "AGENTS.md   Conch README.md\n-----\u{1B}[0m")
    }

    @Test func returnsNilForEmptyOrFormattingOnlyTranscripts() {
        #expect(TerminalScrollbackCodec.sanitizeForPersistence("") == nil)
        #expect(TerminalScrollbackCodec.sanitizeForPersistence("   \n\t\n  ") == nil)
        #expect(TerminalScrollbackCodec.sanitizeForPersistence("\u{1B}[0m   \u{1B}[2m\n") == nil)
        #expect(TerminalScrollbackCodec.sanitizeForPersistence("\u{1B}[2J\u{1B}[999;1H") == nil)
    }

    @Test func capsToMaxLinesAndMaxBytesOnLineBoundaries() {
        let lines = (1...10).map { "line-\($0)" }.joined(separator: "\n")
        let cappedLines = TerminalScrollbackCodec.sanitizeForPersistence(lines, maxLines: 3)
        #expect(cappedLines == "line-8\nline-9\nline-10\u{1B}[0m")

        // Budget fits only the last two lines + reset suffix (`\x1b[0m` = 4 bytes)
        let cappedBytes = TerminalScrollbackCodec.sanitizeForPersistence(
            lines,
            maxLines: 10,
            maxBytes: "line-9\nline-10".utf8.count + 4
        )
        #expect(cappedBytes == "line-9\nline-10\u{1B}[0m")
    }

    @Test func stagesScrollbackAndInjectsRestoreEnvironmentVariable() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("conch-scrollback-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let tabID = UUID()
        let content = "\u{1B}[2m❯\u{1B}[0m \u{1B}[1mpwd\u{1B}[0m\n/repo/conch\u{1B}[0m"
        let staged = try #require(
            ConchShellIntegration.stageRestoredScrollback(
                content,
                for: tabID,
                stagingDirectory: root
            )
        )
        #expect(try String(contentsOf: staged, encoding: .utf8) == content)

        let env = ConchShellIntegration.environmentVariables(
            tabKind: .shell,
            initialCommand: nil,
            defaultShell: "/bin/zsh",
            restoredScrollbackFilePath: staged.path,
            userEnvironment: ["SHELL": "/bin/zsh"],
            stagedDirectoryURL: root
        )
        #expect(env["CONCH_RESTORE_SCROLLBACK_FILE"] == staged.path)
    }
}
