import AppKit
import SwiftUI

/// Visual search navigation direction mapped onto Ghostty's bottom-to-top match ordering
/// (`navigate_search:previous` moves down toward newer output; `navigate_search:next` moves up
/// toward older scrollback).
nonisolated enum TerminalSearchDirection: Equatable, Sendable {
    case down
    case up

    var ghosttyBindingAction: String {
        switch self {
        case .down: "navigate_search:previous"
        case .up: "navigate_search:next"
        }
    }
}

/// Pure state and counter formatting for scrollback search (`⌘F` / `⌘G` / `⌘⇧G`).
///
/// Ghostty reports `selectedMatchIndex` as a 0-based index (`0` for the first match, `nil` when
/// unknown or none selected). The formatted counter presents 1-based human coordinates (`3 / 14`).
nonisolated struct TerminalSearchState: Equatable, Sendable {
    var query: String = ""
    var totalMatches: Int?
    var selectedMatchIndex: Int?

    var hasQuery: Bool {
        !query.isEmpty
    }

    var isNoMatch: Bool {
        hasQuery && totalMatches == 0
    }

    var hasNavigableMatches: Bool {
        hasQuery && totalMatches != 0
    }

    var counterLabel: String? {
        guard hasQuery, let total = totalMatches else { return nil }
        if total == 0 {
            return "0 / 0"
        }
        if let selected = selectedMatchIndex {
            let oneBased = min(total, max(1, selected + 1))
            return "\(oneBased) / \(total)"
        }
        return "- / \(total)"
    }

    mutating func updateQuery(_ rawQuery: String) {
        let sanitized =
            rawQuery
            .replacingOccurrences(of: "\r\n", with: "")
            .replacingOccurrences(of: "\r", with: "")
            .replacingOccurrences(of: "\n", with: "")
        guard sanitized != query else { return }
        query = sanitized
        totalMatches = nil
        selectedMatchIndex = nil
    }

    mutating func applyTotal(_ total: Int?) {
        guard hasQuery else {
            totalMatches = nil
            selectedMatchIndex = nil
            return
        }
        let normalized = total.map { max(0, $0) }
        totalMatches = normalized
        if normalized == 0 {
            selectedMatchIndex = nil
        }
    }

    mutating func applySelected(_ selected: Int?) {
        guard hasQuery else {
            selectedMatchIndex = nil
            return
        }
        selectedMatchIndex = selected.map { max(0, $0) }
    }

    mutating func reset() {
        query = ""
        totalMatches = nil
        selectedMatchIndex = nil
    }
}

/// Compact floating top-right scrollback search pill mounted over `TerminalSurfaceView`
/// with zero terminal reflow (`SIGWINCH`).
@MainActor
struct TerminalSearchBar: View {
    @Binding var query: String
    let counterLabel: String?
    let isNoMatch: Bool
    let canNavigate: Bool
    let focusRequestID: UUID
    let onPrevious: () -> Void
    let onNext: () -> Void
    let onDismiss: () -> Void

    @Environment(\.conchPalette) private var palette

    private static let barWidth: CGFloat = 296
    private static let barHeight: CGFloat = 32

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11.5, weight: .regular))
                .foregroundStyle(palette.textMuted)

            OverlayTextField(
                text: $query,
                placeholder: "Find…",
                textColor: palette.nsTextPrimary,
                placeholderColor: NSColor(palette.textMuted),
                focusRequestID: focusRequestID,
                selectAllOnFocus: true,
                onSubmit: onNext,
                onShiftSubmit: onPrevious,
                onDismiss: onDismiss
            )
            .frame(maxWidth: .infinity)
            .frame(height: 18)

            if let counterLabel {
                Text(counterLabel)
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(isNoMatch ? palette.errorRose : palette.textMuted)
                    .lineLimit(1)
                    .fixedSize()
            }

            palette.hairline
                .frame(width: 1, height: 12)
                .padding(.horizontal, 1)

            HStack(spacing: 2) {
                SearchPillButton(
                    symbol: "chevron.up",
                    label: "Previous Match",
                    help: "Previous Match (⌘⇧G)",
                    isDisabled: !canNavigate,
                    action: onPrevious
                )

                SearchPillButton(
                    symbol: "chevron.down",
                    label: "Next Match",
                    help: "Next Match (⌘G)",
                    isDisabled: !canNavigate,
                    action: onNext
                )

                SearchPillButton(
                    symbol: "xmark",
                    label: "Close Search",
                    help: "Close Search (Esc)",
                    isDisabled: false,
                    action: onDismiss
                )
            }
        }
        .padding(.leading, 9)
        .padding(.trailing, 5)
        .frame(width: Self.barWidth, height: Self.barHeight)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(palette.sidebar)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(palette.hairlineElevated, lineWidth: 1)
        )
        .shadow(color: .black.opacity(palette.popoverShadowOpacity), radius: 10, y: 3)
        .contentShape(Rectangle())
    }
}

@MainActor
private struct SearchPillButton: View {
    let symbol: String
    let label: String
    let help: String
    let isDisabled: Bool
    let action: () -> Void

    @State private var isHovered = false
    @Environment(\.conchPalette) private var palette

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(
                    isHovered && !isDisabled ? palette.textPrimary : palette.textSecondary
                )
                .frame(width: 22, height: 22)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(isHovered && !isDisabled ? palette.hoverRow : .clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.35 : 1)
        .help(help)
        .accessibilityLabel(label)
        .onHover { isHovered = $0 }
    }
}
