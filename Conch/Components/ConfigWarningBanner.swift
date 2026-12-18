import SwiftUI

/// Calm monochrome floating banner for non-blocking `config.toml` parse diagnostics.
/// Mounted strictly as a `ZStack` overlay over `TerminalHostView` (ADR-006: zero PTY reflow).
@MainActor
struct ConfigWarningBanner: View {
    let warnings: [ConfigDiagnostic]
    let onOpenConfig: (Int?) -> Void
    let onDismiss: () -> Void

    @State private var isOpenHovered = false
    @State private var isDismissHovered = false
    @Environment(\.conchPalette) private var palette

    private var firstWarning: ConfigDiagnostic? {
        warnings.first
    }

    private var summaryText: String {
        guard let first = firstWarning else { return "" }
        if warnings.count == 1 {
            return "config.toml line \(first.line): \(first.message)"
        }
        return "config.toml: \(warnings.count) warnings — line \(first.line): \(first.message)"
    }

    private var tooltipText: String {
        warnings
            .map { "Line \($0.line): \($0.message)" }
            .joined(separator: "\n")
    }

    var body: some View {
        if let first = firstWarning {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(palette.errorRose.opacity(0.85))

                Text(summaryText)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(tooltipText)

                Spacer(minLength: 8)

                Button {
                    onOpenConfig(first.line)
                } label: {
                    Text("Open Config")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(
                            isOpenHovered ? palette.textPrimary : palette.textSecondary
                        )
                        .padding(.horizontal, 8)
                        .frame(height: 22)
                        .background(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(isOpenHovered ? palette.activeRow : palette.hoverRow)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .strokeBorder(palette.hairline, lineWidth: 1)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { isOpenHovered = $0 }

                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(
                            isDismissHovered ? palette.textPrimary : palette.textSecondary
                        )
                        .frame(width: 20, height: 20)
                        .background(
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(isDismissHovered ? palette.activeRow : .clear)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Dismiss")
                .accessibilityLabel("Dismiss config warning")
                .onHover { isDismissHovered = $0 }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(palette.elevated)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(palette.hairlineElevated, lineWidth: 1)
            )
            .shadow(
                color: Color.black.opacity(palette.popoverShadowOpacity),
                radius: 12,
                y: 4
            )
        }
    }
}
