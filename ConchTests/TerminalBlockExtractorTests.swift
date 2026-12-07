import Testing

@testable import Conch

struct TerminalBlockExtractorTests {
    @Test func extractsLatestBlockFromSingleLinePrompt() {
        let transcript = """
            ~/Home/Xcode/Conch [main] $ echo first
            first
            ~/Home/Xcode/Conch [main] $ ls -1
            AGENTS.md
            Conch
            README.md
            ~/Home/Xcode/Conch [main] $
            """

        let block = TerminalBlockExtractor.extractLatestBlock(from: transcript)
        #expect(block == CommandBlock(command: "ls -1", output: "AGENTS.md\nConch\nREADME.md"))
    }

    @Test func extractsMultipleBlocksWithExactRowIndices() {
        let transcript = [
            "~/repo [main] $ echo one",
            "one",
            "~/repo [main] $ ls",
            "README.md",
            "Conch",
            "~/repo [main] $",
        ].joined(separator: "\n")

        let blocks = TerminalBlockExtractor.extractBlocks(from: transcript)
        #expect(
            blocks == [
                IndexedCommandBlock(
                    command: "echo one",
                    output: "one",
                    promptStartRow: 0,
                    commandRow: 0,
                    endRow: 1,
                    isTruncatedAtTop: false
                ),
                IndexedCommandBlock(
                    command: "ls",
                    output: "README.md\nConch",
                    promptStartRow: 2,
                    commandRow: 2,
                    endRow: 4,
                    isTruncatedAtTop: false
                ),
            ]
        )

        #expect(TerminalBlockExtractor.block(atViewportRow: 0, in: blocks) == blocks[0])
        #expect(TerminalBlockExtractor.block(atViewportRow: 1, in: blocks) == blocks[0])
        #expect(TerminalBlockExtractor.block(atViewportRow: 2, in: blocks) == blocks[1])
        #expect(TerminalBlockExtractor.block(atViewportRow: 4, in: blocks) == blocks[1])
        #expect(TerminalBlockExtractor.block(atViewportRow: 5, in: blocks) == nil)
    }

    @Test func extractsMultilineStarshipBlocksIncludingHeaderRows() {
        let transcript = [
            "~/Home/Xcode/Conch on main via swift",
            "❯ echo hello",
            "hello",
            "~/Home/Xcode/Conch on main via swift",
            "❯ git status --short",
            " M README.md",
            " M docs/TASKS.md",
            "~/Home/Xcode/Conch on main via swift",
            "❯",
        ].joined(separator: "\n")

        let blocks = TerminalBlockExtractor.extractBlocks(from: transcript)
        #expect(blocks.count == 2)
        #expect(
            blocks[0]
                == IndexedCommandBlock(
                    command: "echo hello",
                    output: "hello",
                    promptStartRow: 0,
                    commandRow: 1,
                    endRow: 2,
                    isTruncatedAtTop: false
                )
        )
        #expect(
            blocks[1]
                == IndexedCommandBlock(
                    command: "git status --short",
                    output: " M README.md\n M docs/TASKS.md",
                    promptStartRow: 3,
                    commandRow: 4,
                    endRow: 6,
                    isTruncatedAtTop: false
                )
        )
        #expect(TerminalBlockExtractor.block(atViewportRow: 3, in: blocks) == blocks[1])
        #expect(TerminalBlockExtractor.block(atViewportRow: 7, in: blocks) == nil)
    }

    @Test func usesActivePromptSigilToIgnoreFalsePromptsInOutput() {
        let transcript = [
            "~/repo on main",
            "❯ cat script.sh",
            "# comment line",
            "$ echo not a prompt",
            "done",
            "~/repo on main",
            "❯",
        ].joined(separator: "\n")

        let blocks = TerminalBlockExtractor.extractBlocks(from: transcript)
        #expect(blocks.count == 1)
        #expect(blocks[0].command == "cat script.sh")
        #expect(blocks[0].output == "# comment line\n$ echo not a prompt\ndone")
    }

    @Test func handlesTopTruncatedBlockAndMatchesFullScrollbackBlock() {
        let viewport = [
            "line 98",
            "line 99",
            "line 100",
            "~/repo $ echo next",
            "next",
            "~/repo $",
        ].joined(separator: "\n")

        let viewportBlocks = TerminalBlockExtractor.extractBlocks(from: viewport)
        #expect(viewportBlocks.count == 2)
        #expect(
            viewportBlocks[0]
                == IndexedCommandBlock(
                    command: "",
                    output: "line 98\nline 99\nline 100",
                    promptStartRow: 0,
                    commandRow: 0,
                    endRow: 2,
                    isTruncatedAtTop: true
                )
        )

        let fullScrollback = [
            "~/repo $ seq 1 100",
            "line 1",
            "line 98",
            "line 99",
            "line 100",
            "~/repo $ echo next",
            "next",
            "~/repo $",
        ].joined(separator: "\n")

        let fullBlocks = TerminalBlockExtractor.extractBlocks(from: fullScrollback)
        let matched = TerminalBlockExtractor.matchFullBlock(
            for: viewportBlocks[0],
            in: fullBlocks
        )
        #expect(matched?.command == "seq 1 100")
        #expect(matched?.output == "line 1\nline 98\nline 99\nline 100")
    }

    @Test func matchesBottomClippedBlockByCommandAndOutputPrefix() {
        let clipped = IndexedCommandBlock(
            command: "cat big.log",
            output: "row 1\nrow 2",
            promptStartRow: 20,
            commandRow: 20,
            endRow: 22,
            isTruncatedAtTop: false
        )
        let fullBlocks = [
            IndexedCommandBlock(
                command: "cat big.log",
                output: "row 1\nrow 2\nrow 3\nrow 4",
                promptStartRow: 5,
                commandRow: 5,
                endRow: 9,
                isTruncatedAtTop: false
            )
        ]

        let matched = TerminalBlockExtractor.matchFullBlock(for: clipped, in: fullBlocks)
        #expect(matched == fullBlocks[0])
    }

    @Test func handlesRunningCommandWithoutTrailingPrompt() {
        let transcript = """
            dev@mac conch % pnpm test
            PASS src/index.test.ts
            Tests: 12 passed
            """

        let block = TerminalBlockExtractor.extractLatestBlock(from: transcript)
        #expect(
            block
                == CommandBlock(
                    command: "pnpm test",
                    output: "PASS src/index.test.ts\nTests: 12 passed"
                )
        )
    }

    @Test func handlesEmptyOutputAndTrailingSpaces() {
        let transcript = """
            ~/repo $ touch foo.txt   
            ~/repo $   
            """

        let block = TerminalBlockExtractor.extractLatestBlock(from: transcript)
        #expect(block == CommandBlock(command: "touch foo.txt", output: ""))
    }

    @Test func returnsEmptyForTUIAndPromptOnlyTranscripts() {
        #expect(TerminalBlockExtractor.extractBlocks(from: "").isEmpty)
        #expect(TerminalBlockExtractor.extractBlocks(from: "   \n\n").isEmpty)
        #expect(TerminalBlockExtractor.extractBlocks(from: "~/repo $ ").isEmpty)
        #expect(TerminalBlockExtractor.extractBlocks(from: "VIM - Vi IMproved\n~ \n~ \n-- INSERT --").isEmpty)
        #expect(TerminalBlockExtractor.extractLatestBlock(from: "~/repo $ ") == nil)
    }

    @Test func formatsAllCommandAndOutputModesCleanly() {
        let multiLine = CommandBlock(command: "ls -1", output: "AGENTS.md\nREADME.md")
        #expect(multiLine.formattedText(for: .command) == "ls -1")
        #expect(multiLine.formattedText(for: .output) == "AGENTS.md\nREADME.md")
        #expect(multiLine.formattedText(for: .all) == "$ ls -1\nAGENTS.md\nREADME.md")

        let singleLine = CommandBlock(command: "pwd", output: "/repo/conch")
        #expect(singleLine.formattedText(for: .all) == "$ pwd\n/repo/conch")

        let emptyOutput = CommandBlock(command: "touch foo.txt", output: "")
        #expect(emptyOutput.formattedText(for: .all) == "$ touch foo.txt")
        #expect(!emptyOutput.formattedText(for: .all).hasSuffix("\n"))

        let truncatedNoCommand = IndexedCommandBlock(
            command: "",
            output: "tail line 1\ntail line 2",
            promptStartRow: 0,
            commandRow: 0,
            endRow: 1,
            isTruncatedAtTop: true
        )
        #expect(truncatedNoCommand.formattedText(for: .all) == "tail line 1\ntail line 2")
    }
}
