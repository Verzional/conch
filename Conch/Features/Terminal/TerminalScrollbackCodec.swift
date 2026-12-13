import Foundation

/// Pure ANSI scrollback sanitizer and size capper for SQLite session persistence.
///
/// Preserves SGR styling escape sequences (`\x1b[...m` — foreground/background colors,
/// 256-color, truecolor, bold, dim, italic, underline) while stripping OSC (7/133/title),
/// cursor-movement, screen-erase, and private-mode sequences so replaying scrollback
/// on relaunch is seamless and cannot corrupt terminal state or trigger stale signals.
nonisolated enum TerminalScrollbackCodec {
    static let defaultMaxLines = 500
    static let defaultMaxBytes = 128 * 1024

    static func sanitizeForPersistence(
        _ raw: String,
        maxLines: Int = defaultMaxLines,
        maxBytes: Int = defaultMaxBytes
    ) -> String? {
        guard !raw.isEmpty, maxLines > 0, maxBytes > 0 else { return nil }

        let normalized =
            raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        let filtered = filterEscapeSequencesKeepingSGR(normalized)
        var lines = filtered.components(separatedBy: "\n")

        while let first = lines.first, !hasVisibleContent(first) {
            lines.removeFirst()
        }
        while let last = lines.last, !hasVisibleContent(last) {
            lines.removeLast()
        }

        guard !lines.isEmpty else { return nil }

        if lines.count > maxLines {
            lines = Array(lines.suffix(maxLines))
        }

        let resetSuffix = "\u{1B}[0m"
        let budget = max(0, maxBytes - resetSuffix.utf8.count)
        guard budget > 0 else { return nil }

        // Keep as many trailing lines as fit within `budget` bytes (never splitting mid-line or mid-escape).
        var keptReversed: [String] = []
        var totalBytes = 0
        for line in lines.reversed() {
            let lineBytes = line.utf8.count + (keptReversed.isEmpty ? 0 : 1)
            if totalBytes + lineBytes > budget {
                break
            }
            keptReversed.append(line)
            totalBytes += lineBytes
        }

        guard !keptReversed.isEmpty else { return nil }
        let joined = keptReversed.reversed().joined(separator: "\n")
        return joined.hasSuffix(resetSuffix) ? joined : (joined + resetSuffix)
    }

    /// Strips all ANSI/VT escape sequences except SGR (`\x1b[<params>m`).
    private static func filterEscapeSequencesKeepingSGR(_ input: String) -> String {
        let scalars = Array(input.unicodeScalars)
        let count = scalars.count
        var output = String.UnicodeScalarView()
        output.reserveCapacity(count)

        var i = 0
        while i < count {
            let scalar = scalars[i]
            if scalar.value == 0x1B {
                guard i + 1 < count else { break }
                let next = scalars[i + 1].value

                if next == 0x5B { // CSI: ESC [
                    var j = i + 2
                    var validSGRParams = true
                    while j < count {
                        let v = scalars[j].value
                        if v >= 0x30 && v <= 0x3F {
                            // Digits 0-9, `;`, `:` are valid SGR parameter bytes.
                            if !((v >= 0x30 && v <= 0x39) || v == 0x3B || v == 0x3A) {
                                validSGRParams = false
                            }
                            j += 1
                            continue
                        }
                        if v >= 0x20 && v <= 0x2F {
                            validSGRParams = false
                            j += 1
                            continue
                        }
                        break
                    }
                    if j < count {
                        let finalByte = scalars[j].value
                        if finalByte == 0x6D && validSGRParams { // 'm' (SGR)
                            output.append(contentsOf: scalars[i...j])
                        } else if finalByte == 0x43 { // 'C' (CUF: Cursor Forward -> spaces)
                            let paramString = String(String.UnicodeScalarView(scalars[(i + 2)..<j]))
                            let count = max(1, min(Int(paramString) ?? 1, 256))
                            for _ in 0..<count {
                                output.append(UnicodeScalar(0x20))
                            }
                        } else if finalByte == 0x62, let last = output.last { // 'b' (REP)
                            let paramString = String(String.UnicodeScalarView(scalars[(i + 2)..<j]))
                            let count = max(1, min(Int(paramString) ?? 1, 256))
                            for _ in 0..<count {
                                output.append(last)
                            }
                        }
                        i = j + 1
                    } else {
                        break
                    }
                    continue
                }

                if next == 0x5D { // OSC: ESC ] ... (BEL | ST)
                    i = skipStringTerminatedSequence(in: scalars, from: i + 2, allowBEL: true)
                    continue
                }

                if next == 0x50 || next == 0x58 || next == 0x5E || next == 0x5F {
                    // DCS / SOS / PM / APC: ESC <type> ... ST
                    i = skipStringTerminatedSequence(in: scalars, from: i + 2, allowBEL: false)
                    continue
                }

                // Other 2-byte ESC sequence (e.g., ESC 7, ESC 8, ESC c).
                i += 2
                continue
            }

            // Drop NUL and stray C0 controls other than tab and newline.
            if scalar.value < 0x20 && scalar.value != 0x09 && scalar.value != 0x0A {
                i += 1
                continue
            }

            output.append(scalar)
            i += 1
        }

        return String(output)
    }

    private static func skipStringTerminatedSequence(
        in scalars: [UnicodeScalar],
        from startIndex: Int,
        allowBEL: Bool
    ) -> Int {
        let count = scalars.count
        var j = startIndex
        while j < count {
            let v = scalars[j].value
            if allowBEL && v == 0x07 {
                return j + 1
            }
            if v == 0x1B && j + 1 < count && scalars[j + 1].value == 0x5C {
                return j + 2
            }
            j += 1
        }
        return count
    }

    /// Returns `true` if `line` contains at least one non-whitespace character outside SGR sequences.
    private static func hasVisibleContent(_ line: String) -> Bool {
        let scalars = Array(line.unicodeScalars)
        let count = scalars.count
        var i = 0
        while i < count {
            let v = scalars[i].value
            if v == 0x1B, i + 1 < count, scalars[i + 1].value == 0x5B {
                var j = i + 2
                while j < count && scalars[j].value != 0x6D {
                    j += 1
                }
                i = min(j + 1, count)
                continue
            }
            if !CharacterSet.whitespaces.contains(scalars[i]) {
                return true
            }
            i += 1
        }
        return false
    }
}
