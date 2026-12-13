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

    @Test func cleanupStagedScrollbacksRemovesOnlyAnsiRestoreFiles() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("conch-cleanup-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let ansiFile = try #require(
            ConchShellIntegration.stageRestoredScrollback(
                "hello\u{1B}[0m",
                for: UUID(),
                stagingDirectory: root
            )
        )
        let unrelatedFile = root.appendingPathComponent("keep.txt")
        try "keep".write(to: unrelatedFile, atomically: true, encoding: .utf8)

        #expect(FileManager.default.fileExists(atPath: ansiFile.path))
        ConchShellIntegration.cleanupStagedScrollbacks(stagingDirectory: root)

        #expect(!FileManager.default.fileExists(atPath: ansiFile.path))
        #expect(FileManager.default.fileExists(atPath: unrelatedFile.path))
    }

    @Test func joinTranscriptCombinesScrollbackAndScreenForClippedBlocks() throws {
        let scrollback = "❯ long-cmd\nline-1\nline-2"
        let screen = "line-3\nline-4"

        let joined = try #require(
            TerminalInteractionController.joinTranscript(scrollback: scrollback, screen: screen)
        )
        let fullBlocks = TerminalBlockExtractor.extractBlocks(from: joined)
        let viewportBlocks = TerminalBlockExtractor.extractBlocks(from: screen)
        #expect(viewportBlocks.isEmpty)

        // Simulate a top-truncated viewport block (e.g., another prompt appeared below)
        let viewportWithNext = "line-3\nline-4\n\n❯ pwd\n/tmp"
        let combinedWithNext = try #require(
            TerminalInteractionController.joinTranscript(
                scrollback: scrollback, screen: viewportWithNext)
        )
        let allBlocks = TerminalBlockExtractor.extractBlocks(from: combinedWithNext)
        let clippedViewportBlocks = TerminalBlockExtractor.extractBlocks(from: viewportWithNext)
        let truncatedTarget = try #require(clippedViewportBlocks.first)
        #expect(truncatedTarget.isTruncatedAtTop)

        let matched = try #require(
            TerminalBlockExtractor.matchFullBlock(for: truncatedTarget, in: allBlocks)
        )
        #expect(matched.command == "long-cmd")
        #expect(matched.output == "line-1\nline-2\nline-3\nline-4")
        #expect(fullBlocks.first?.output == "line-1\nline-2\nline-3\nline-4")
    }
}
