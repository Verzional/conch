import Foundation

/// Pure ANSI scrollback sanitizer and size capper for SQLite session persistence.
///
/// Preserves SGR styling escape sequences (`\x1b[...m` — foreground/background colors,
/// 256-color, truecolor, bold, dim, italic, underline) while stripping OSC (7/133/title),
/// cursor-movement, screen-erase, and private-mode sequences so replaying scrollback
/// on relaunch is seamless and cannot corrupt terminal state or trigger stale signals.
///
/// Everything here is a single linear pass over contiguous UTF-8 bytes. Never build the
/// output through `String`/`String.UnicodeScalarView` appends: each append copies the whole
/// accumulated string and turns SGR-heavy scrollback into an O(N²) main-thread stall (LP-006).
nonisolated enum TerminalScrollbackCodec {
    static let defaultMaxLines = 500
    static let defaultMaxBytes = 128 * 1024
    /// Raw bytes read from the tail of Ghostty's scrollback dump (4× the persisted cap).
    static let defaultMaxRawReadBytes = 512 * 1024

    private static let resetSuffix: [UInt8] = [0x1B, 0x5B, 0x30, 0x6D]

    // MARK: - Tail Reader

    /// Reads at most `maxRawBytes` from the END of the file at `path`, starting on a clean line
    /// boundary (or UTF-8 scalar boundary when no newline exists) so no escape sequence or
    /// multi-byte scalar is cut in half.
    static func readTailForPersistence(
        atPath path: String,
        maxRawBytes: Int = defaultMaxRawReadBytes
    ) -> String? {
        guard maxRawBytes > 0, let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }

        do {
            let fileSize = try handle.seekToEnd()
            if fileSize == 0 { return "" }

            if fileSize <= UInt64(maxRawBytes) {
                try handle.seek(toOffset: 0)
                let data = try handle.readToEnd() ?? Data()
                return String(decoding: data, as: UTF8.self)
            }

            try handle.seek(toOffset: fileSize - UInt64(maxRawBytes))
            let data = try handle.readToEnd() ?? Data()
            let bytes = [UInt8](data)

            let start: Int
            if let newline = bytes.firstIndex(of: 0x0A) {
                start = newline + 1
            } else {
                var index = 0
                while index < bytes.count, (bytes[index] & 0xC0) == 0x80 {
                    index += 1
                }
                start = index
            }
            guard start <= bytes.count else { return "" }
            return String(decoding: bytes[start...], as: UTF8.self)
        } catch {
            return nil
        }
    }

    // MARK: - Sanitizer

    static func sanitizeForPersistence(
        _ raw: String,
        maxLines: Int = defaultMaxLines,
        maxBytes: Int = defaultMaxBytes
    ) -> String? {
        guard !raw.isEmpty, maxLines > 0, maxBytes > 0 else { return nil }

        var raw = raw
        return raw.withUTF8 { buffer in
            sanitizeBytes(buffer, maxLines: maxLines, maxBytes: maxBytes)
        }
    }

    private struct LineSpan {
        let start: Int
        let end: Int
        let hasVisible: Bool
    }

    private static func sanitizeBytes(
        _ bytes: UnsafeBufferPointer<UInt8>,
        maxLines: Int,
        maxBytes: Int
    ) -> String? {
        let count = bytes.count
        guard count > 0 else { return nil }

        var output: [UInt8] = []
        output.reserveCapacity(min(count, maxBytes * 4))
        var lines: [LineSpan] = []
        var currentLineStart = 0
        var currentLineHasVisible = false

        func flushLine() {
            lines.append(
                LineSpan(
                    start: currentLineStart,
                    end: output.count,
                    hasVisible: currentLineHasVisible
                )
            )
            output.append(0x0A)
            currentLineStart = output.count
            currentLineHasVisible = false
        }

        var i = 0
        while i < count {
            let b = bytes[i]

            switch b {
            case 0x0D:
                if i + 1 < count, bytes[i + 1] == 0x0A {
                    i += 2
                } else {
                    i += 1
                }
                flushLine()

            case 0x0A:
                i += 1
                flushLine()

            case 0x1B:
                guard i + 1 < count else {
                    i = count
                    continue
                }
                let next = bytes[i + 1]

                if next == 0x5B {  // CSI: ESC [
                    var j = i + 2
                    var validSGRParams = true
                    while j < count {
                        let v = bytes[j]
                        if v >= 0x30 && v <= 0x3F {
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
                    guard j < count else {
                        i = count
                        continue
                    }

                    let finalByte = bytes[j]
                    if finalByte == 0x6D && validSGRParams {  // 'm' (SGR)
                        output.append(contentsOf: UnsafeBufferPointer(rebasing: bytes[i...j]))
                    } else if finalByte == 0x43 {  // 'C' (CUF -> spaces)
                        let repeatCount = parseRepeatCount(bytes, from: i + 2, to: j)
                        output.append(contentsOf: repeatElement(0x20, count: repeatCount))
                    } else if finalByte == 0x62, let lastByte = output.last, lastByte != 0x0A {  // 'b' (REP)
                        let repeatCount = parseRepeatCount(bytes, from: i + 2, to: j)
                        var scalarStart = output.count - 1
                        var guardSteps = 0
                        while scalarStart > 0, (output[scalarStart] & 0xC0) == 0x80, guardSteps < 3 {
                            scalarStart -= 1
                            guardSteps += 1
                        }
                        let lastScalar = Array(output[scalarStart..<output.count])
                        if !currentLineHasVisible, scalarIsVisible(lastScalar) {
                            currentLineHasVisible = true
                        }
                        for _ in 0..<repeatCount {
                            output.append(contentsOf: lastScalar)
                        }
                    }
                    i = j + 1
                    continue
                }

                if next == 0x5D {  // OSC: ESC ] ... (BEL | ST)
                    i = skipStringTerminatedSequence(in: bytes, from: i + 2, allowBEL: true)
                    continue
                }

                if next == 0x50 || next == 0x58 || next == 0x5E || next == 0x5F {
                    // DCS / SOS / PM / APC: ESC <type> ... ST
                    i = skipStringTerminatedSequence(in: bytes, from: i + 2, allowBEL: false)
                    continue
                }

                // Other 2-byte ESC sequence (e.g., ESC 7, ESC 8, ESC c).
                i += 2

            case 0x09:
                output.append(0x09)
                i += 1

            case 0x00..<0x20:
                // Drop NUL and stray C0 controls other than tab and newline.
                i += 1

            case 0x20..<0x80:
                output.append(b)
                if b != 0x20 { currentLineHasVisible = true }
                i += 1

            default:
                var k = i + 1
                while k < count, (bytes[k] & 0xC0) == 0x80 {
                    k += 1
                }
                let slice = UnsafeBufferPointer(rebasing: bytes[i..<k])
                output.append(contentsOf: slice)
                if !currentLineHasVisible, scalarIsVisible(Array(slice)) {
                    currentLineHasVisible = true
                }
                i = k
            }
        }

        lines.append(
            LineSpan(start: currentLineStart, end: output.count, hasVisible: currentLineHasVisible)
        )

        guard let firstVisible = lines.firstIndex(where: \.hasVisible),
            let lastVisible = lines.lastIndex(where: \.hasVisible)
        else {
            return nil
        }

        let windowStart = max(firstVisible, lastVisible - maxLines + 1)
        let budget = max(0, maxBytes - resetSuffix.count)
        guard budget > 0 else { return nil }

        var keptStart = lastVisible + 1
        var totalBytes = 0
        var keptCount = 0
        var index = lastVisible
        while index >= windowStart {
            let span = lines[index]
            let lineBytes = (span.end - span.start) + (keptCount == 0 ? 0 : 1)
            if totalBytes + lineBytes > budget { break }
            totalBytes += lineBytes
            keptStart = index
            keptCount += 1
            index -= 1
        }
        guard keptCount > 0 else { return nil }

        var finalBytes: [UInt8] = []
        finalBytes.reserveCapacity(totalBytes + resetSuffix.count)
        for lineIndex in keptStart...lastVisible {
            if lineIndex != keptStart { finalBytes.append(0x0A) }
            let span = lines[lineIndex]
            finalBytes.append(contentsOf: output[span.start..<span.end])
        }
        if !finalBytes.ends(with: resetSuffix) {
            finalBytes.append(contentsOf: resetSuffix)
        }
        return String(decoding: finalBytes, as: UTF8.self)
    }

    /// Parses an unsigned decimal parameter from `bytes[from..<to]` (default 1, clamped 1...256).
    private static func parseRepeatCount(
        _ bytes: UnsafeBufferPointer<UInt8>,
        from: Int,
        to: Int
    ) -> Int {
        var value = 0
        var sawDigit = false
        var idx = from
        while idx < to {
            let digit = bytes[idx]
            guard digit >= 0x30 && digit <= 0x39 else { return 1 }
            sawDigit = true
            value = min(value * 10 + Int(digit - 0x30), 100_000)
            idx += 1
        }
        guard sawDigit else { return 1 }
        return max(1, min(value, 256))
    }

    private static func skipStringTerminatedSequence(
        in bytes: UnsafeBufferPointer<UInt8>,
        from startIndex: Int,
        allowBEL: Bool
    ) -> Int {
        let count = bytes.count
        var j = startIndex
        while j < count {
            let v = bytes[j]
            if allowBEL && v == 0x07 {
                return j + 1
            }
            if v == 0x1B, j + 1 < count, bytes[j + 1] == 0x5C {
                return j + 2
            }
            j += 1
        }
        return count
    }

    /// `true` when the UTF-8 scalar bytes decode to something other than horizontal whitespace.
    private static func scalarIsVisible(_ scalarBytes: [UInt8]) -> Bool {
        let decoded = String(decoding: scalarBytes, as: UTF8.self)
        for scalar in decoded.unicodeScalars where !CharacterSet.whitespaces.contains(scalar) {
            return true
        }
        return false
    }
}

extension Array where Element == UInt8 {
    fileprivate nonisolated func ends(with suffix: [UInt8]) -> Bool {
        guard count >= suffix.count else { return false }
        return self[(count - suffix.count)...].elementsEqual(suffix)
    }
}
