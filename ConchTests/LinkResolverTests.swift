import Foundation
import Testing

@testable import Conch

struct LinkResolverTests {
    private let workDir = URL(fileURLWithPath: "/repo/conch", isDirectory: true)
    private let homeDir = URL(fileURLWithPath: "/hm/dev", isDirectory: true)

    @Test func resolvesHTTPAndHTTPSURLs() {
        let local = LinkResolver.resolve(
            raw: "http://localhost:3000",
            workingDirectory: workDir,
            fileExists: { _ in false }
        )
        #expect(local == .webURL(URL(string: "http://localhost:3000")!))

        let trailingPunctuation = LinkResolver.resolve(
            raw: "https://example.com/docs/intro).",
            workingDirectory: workDir,
            fileExists: { _ in false }
        )
        #expect(trailingPunctuation == .webURL(URL(string: "https://example.com/docs/intro")!))

        let balancedParens = LinkResolver.resolve(
            raw: "https://en.wikipedia.org/wiki/Swift_(programming_language).",
            workingDirectory: workDir,
            fileExists: { _ in false }
        )
        #expect(
            balancedParens
                == .webURL(
                    URL(string: "https://en.wikipedia.org/wiki/Swift_(programming_language)")!)
        )
    }

    @Test func resolvesFileSchemeURLWithLineAndColumn() {
        let existing: Set<String> = ["/repo/conch/src/main.swift"]
        let resolved = LinkResolver.resolve(
            raw: "file:///repo/conch/src/main.swift:42:10",
            workingDirectory: workDir,
            fileExists: { existing.contains($0) }
        )
        #expect(
            resolved
                == .fileLocation(
                    FileLocation(
                        url: URL(fileURLWithPath: "/repo/conch/src/main.swift"),
                        line: 42,
                        column: 10
                    )
                )
        )
    }

    @Test func resolvesRelativeAbsoluteHomeAndParenFilePaths() {
        let existing: Set<String> = [
            "/repo/conch/src/app/page.tsx",
            "/repo/conch/README.md",
            "/repo/sibling.swift",
            "/hm/dev/notes/todo.md",
            "/opt/tool/main.rs",
        ]
        let exists: (String) -> Bool = { existing.contains($0) }

        #expect(
            LinkResolver.resolve(
                raw: "src/app/page.tsx:42:10",
                workingDirectory: workDir,
                homeDirectory: homeDir,
                fileExists: exists
            )
                == .fileLocation(
                    FileLocation(
                        url: URL(fileURLWithPath: "/repo/conch/src/app/page.tsx"),
                        line: 42,
                        column: 10
                    )
                )
        )

        #expect(
            LinkResolver.resolve(
                raw: "./README.md:5",
                workingDirectory: workDir,
                homeDirectory: homeDir,
                fileExists: exists
            )
                == .fileLocation(
                    FileLocation(
                        url: URL(fileURLWithPath: "/repo/conch/README.md"),
                        line: 5,
                        column: nil
                    )
                )
        )

        #expect(
            LinkResolver.resolve(
                raw: "../sibling.swift(18,4)",
                workingDirectory: workDir,
                homeDirectory: homeDir,
                fileExists: exists
            )
                == .fileLocation(
                    FileLocation(
                        url: URL(fileURLWithPath: "/repo/sibling.swift"),
                        line: 18,
                        column: 4
                    )
                )
        )

        #expect(
            LinkResolver.resolve(
                raw: "~/notes/todo.md:12:",
                workingDirectory: workDir,
                homeDirectory: homeDir,
                fileExists: exists
            )
                == .fileLocation(
                    FileLocation(
                        url: URL(fileURLWithPath: "/hm/dev/notes/todo.md"),
                        line: 12,
                        column: nil
                    )
                )
        )

        #expect(
            LinkResolver.resolve(
                raw: "/opt/tool/main.rs:100:2",
                workingDirectory: workDir,
                homeDirectory: homeDir,
                fileExists: exists
            )
                == .fileLocation(
                    FileLocation(
                        url: URL(fileURLWithPath: "/opt/tool/main.rs"),
                        line: 100,
                        column: 2
                    )
                )
        )
    }

    @Test func resolvesGitDiffPrefixesAndRejectsMissingFiles() {
        let existing: Set<String> = ["/repo/conch/src/app/page.tsx"]
        let resolved = LinkResolver.resolve(
            raw: "b/src/app/page.tsx:10",
            workingDirectory: workDir,
            fileExists: { existing.contains($0) }
        )
        #expect(
            resolved
                == .fileLocation(
                    FileLocation(
                        url: URL(fileURLWithPath: "/repo/conch/src/app/page.tsx"),
                        line: 10,
                        column: nil
                    )
                )
        )

        #expect(
            LinkResolver.resolve(
                raw: "src/does/not/exist.ts:12",
                workingDirectory: workDir,
                fileExists: { existing.contains($0) }
            ) == nil
        )
    }

    @Test func extractsAndResolvesTokensFromStackTraceLines() {
        let line = "    at render (src/app/page.tsx:42:10) in server"
        let existing: Set<String> = ["/repo/conch/src/app/page.tsx"]

        let result = LinkResolver.resolveToken(
            in: line,
            at: 20,
            workingDirectory: workDir,
            fileExists: { existing.contains($0) }
        )
        #expect(
            result?.link
                == .fileLocation(
                    FileLocation(
                        url: URL(fileURLWithPath: "/repo/conch/src/app/page.tsx"),
                        line: 42,
                        column: 10
                    )
                )
        )
        #expect(LinkResolver.extractToken(in: line, at: -1) == nil)
        #expect(LinkResolver.extractToken(in: line, at: line.count + 5) == nil)
    }

    @Test func buildsExternalEditorArguments() {
        let location = FileLocation(
            url: URL(fileURLWithPath: "/repo/conch/src/app/page.tsx"),
            line: 42,
            column: 10
        )
        #expect(
            ExternalEditorLauncher.arguments(for: location, editor: "code")
                == ["--goto", "/repo/conch/src/app/page.tsx:42:10"]
        )
        #expect(
            ExternalEditorLauncher.arguments(for: location, editor: "cursor")
                == ["--goto", "/repo/conch/src/app/page.tsx:42:10"]
        )
        #expect(
            ExternalEditorLauncher.arguments(for: location, editor: "zed")
                == ["/repo/conch/src/app/page.tsx:42:10"]
        )
        #expect(
            ExternalEditorLauncher.arguments(for: location, editor: "nvim")
                == ["+42", "/repo/conch/src/app/page.tsx"]
        )
    }
}
