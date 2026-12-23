import SwiftUI

private struct ShortcutEntry: Identifiable {
    let id: String
    let label: String
    let keycaps: [[String]]

    init(_ label: String, keycaps: [[String]]) {
        self.id = "\(label)-\(keycaps.map { $0.joined(separator: " ") }.joined(separator: "|"))"
        self.label = label
        self.keycaps = keycaps
    }
}

private struct ShortcutSection: Identifiable {
    let id: String
    let title: String
    let entries: [ShortcutEntry]

    init(_ title: String, entries: [ShortcutEntry]) {
        self.id = title
        self.title = title
        self.entries = entries
    }
}

/// Shared monochrome spaced keycap badge used by `ShortcutCardOverlay` and the empty canvas.
@MainActor
struct ShortcutKeycap: View {
    let tokens: [String]
    var textColor: Color? = nil
    @Environment(\.conchPalette) private var palette

    var body: some View {
        HStack(spacing: 3.5) {
            ForEach(Array(tokens.enumerated()), id: \.offset) { _, token in
                Text(token)
                    .font(.system(size: 11, weight: .regular, design: .monospaced))
                    .foregroundStyle(textColor ?? palette.textPrimary)
                    .fixedSize()
            }
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3.5)
        .frame(minWidth: 26)
        .background(
            RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                .fill(palette.elevated)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                .strokeBorder(palette.hairline, lineWidth: 1)
        )
    }
}

@MainActor
struct ShortcutCardOverlay: View {
    let onDismiss: () -> Void

    @FocusState private var isCardFocused: Bool
    @Environment(\.conchPalette) private var palette

    private static let leftSections: [ShortcutSection] = [
        ShortcutSection(
            "WORKSPACES",
            entries: [
                ShortcutEntry("Add Workspace", keycaps: [["⌘", "O"]]),
                ShortcutEntry("Remove Workspace", keycaps: [["⌃", "⇧", "W"]]),
                ShortcutEntry("Quick Switcher", keycaps: [["⌘", "P"]]),
                ShortcutEntry("Toggle Sidebar", keycaps: [["⌘", "B"]]),
                ShortcutEntry("Unstaged Changes", keycaps: [["⌘", "⇧", "U"]]),
                ShortcutEntry("Prev / Next", keycaps: [["⌃", "⇧", "↑"], ["⌃", "⇧", "↓"]]),
                ShortcutEntry("Jump 1–9", keycaps: [["⌃", "⇧", "1–9"]]),
            ]
        ),
        ShortcutSection(
            "SPLITS",
            entries: [
                ShortcutEntry("Split Right", keycaps: [["⌘", "D"]]),
                ShortcutEntry("Split Down", keycaps: [["⌘", "⇧", "D"]]),
                ShortcutEntry("Prev / Next Split", keycaps: [["⌘", "["], ["⌘", "]"]]),
                ShortcutEntry("Focus Direction", keycaps: [["⌘", "⌥", "←", "↑", "↓", "→"]]),
                ShortcutEntry("Zoom / Equalize", keycaps: [["⌘", "⇧", "↩"], ["⌘", "⌃", "="]]),
            ]
        ),
    ]

    private static let rightSections: [ShortcutSection] = [
        ShortcutSection(
            "TABS",
            entries: [
                ShortcutEntry("New Tab", keycaps: [["⌘", "T"]]),
                ShortcutEntry("Close Split / Tab", keycaps: [["⌘", "W"]]),
                ShortcutEntry("Prev / Next", keycaps: [["⌘", "⇧", "["], ["⌘", "⇧", "]"]]),
                ShortcutEntry("Jump 1–9", keycaps: [["⌘", "1–9"]]),
                ShortcutEntry("Rename Tab", keycaps: [["Double-Click"]]),
            ]
        ),
        ShortcutSection(
            "TERMINAL & APP",
            entries: [
                ShortcutEntry("Clear Screen", keycaps: [["⌘", "K"]]),
                ShortcutEntry(
                    "Font Size",
                    keycaps: [["⌘", "+"], ["⌘", "-"], ["⌘", "0"]]
                ),
                ShortcutEntry(
                    "Find / Next / Prev",
                    keycaps: [["⌘", "F"], ["⌘", "G"], ["⌘", "⇧", "G"]]
                ),
                ShortcutEntry("History Search", keycaps: [["⌃", "R"]]),
                ShortcutEntry("Copy Last Block", keycaps: [["⌘", "⇧", "C"]]),
                ShortcutEntry("New / Close Window", keycaps: [["⌘", "N"], ["⌘", "⇧", "W"]]),
                ShortcutEntry("Settings / Reload", keycaps: [["⌘", ","], ["⌘", "⇧", ","]]),
            ]
        ),
    ]

    var body: some View {
        ZStack(alignment: .center) {
            Color.black.opacity(palette.colorScheme == .light ? 0.14 : 0.35)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture(perform: dismiss)

            card
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            OverlayEscapeKeyMonitor(onEscape: dismiss)
                .allowsHitTesting(false)
        )
        .focusable(true)
        .focusEffectDisabled()
        .focused($isCardFocused)
        .onAppear { isCardFocused = true }
        .onDisappear { isCardFocused = false }
        .onKeyPress(.escape) {
            dismiss()
            return .handled
        }
        .onExitCommand(perform: dismiss)
    }

    private var card: some View {
        VStack(spacing: 0) {
            header
            palette.hairline.frame(height: 1)
            shortcutGrid
        }
        .frame(width: 660)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(palette.sidebar)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(palette.hairlineElevated, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .shadow(color: .black.opacity(palette.popoverShadowOpacity), radius: 24, y: 8)
    }

    private var header: some View {
        HStack {
            Text("KEYBOARD SHORTCUTS")
                .font(.system(size: 10.5, weight: .medium))
                .tracking(0.8)
                .foregroundStyle(palette.textMuted)

            Spacer()

            ShortcutKeycap(tokens: ["Esc"], textColor: palette.textMuted)
        }
        .padding(.horizontal, 22)
        .frame(height: 44)
    }

    private var shortcutGrid: some View {
        HStack(alignment: .top, spacing: 0) {
            shortcutColumn(Self.leftSections)

            palette.hairline
                .frame(width: 1)
                .padding(.horizontal, 20)

            shortcutColumn(Self.rightSections)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 22)
        .padding(.vertical, 20)
    }

    private func shortcutColumn(_ sections: [ShortcutSection]) -> some View {
        VStack(alignment: .leading, spacing: 24) {
            ForEach(sections) { section in
                VStack(alignment: .leading, spacing: 10) {
                    Text(section.title)
                        .font(.system(size: 10, weight: .medium))
                        .tracking(0.8)
                        .foregroundStyle(palette.textMuted)

                    VStack(spacing: 7) {
                        ForEach(section.entries) { entry in
                            ShortcutRow(entry: entry)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func dismiss() {
        onDismiss()
    }
}

@MainActor
private struct ShortcutRow: View {
    let entry: ShortcutEntry
    @Environment(\.conchPalette) private var palette

    var body: some View {
        HStack(spacing: 0) {
            Text(entry.label)
                .font(.system(size: 12, weight: .regular))
                .foregroundStyle(palette.textSecondary)
                .lineLimit(1)

            Spacer(minLength: 14)

            HStack(spacing: 4) {
                ForEach(Array(entry.keycaps.enumerated()), id: \.offset) { index, tokens in
                    if index > 0 {
                        Text("/")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(palette.textMuted)
                    }
                    ShortcutKeycap(tokens: tokens)
                }
            }
            .fixedSize(horizontal: true, vertical: false)
        }
        .frame(minHeight: 24)
    }
}
