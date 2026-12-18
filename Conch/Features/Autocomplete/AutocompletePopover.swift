import SwiftUI

/// Pure selection and dismissal state machine for the upward autocomplete popover.
nonisolated struct AutocompletePopoverState: Equatable, Sendable {
    private(set) var items: [CompletionItem] = []
    private(set) var selectedIndex: Int = 0
    private(set) var hasUserNavigatedSelection: Bool = false
    private(set) var dismissedForDraft: String?

    var isVisible: Bool {
        !items.isEmpty
    }

    var selectedItem: CompletionItem? {
        guard items.indices.contains(selectedIndex) else { return nil }
        return items[selectedIndex]
    }

    var shouldAcceptOnEnter: Bool {
        isVisible && hasUserNavigatedSelection && selectedItem != nil
    }

    mutating func update(items newItems: [CompletionItem], forDraft draft: String) {
        if let dismissedForDraft, dismissedForDraft == draft {
            items = []
            selectedIndex = 0
            hasUserNavigatedSelection = false
            return
        }

        dismissedForDraft = nil
        items = newItems
        selectedIndex = 0
        hasUserNavigatedSelection = false
    }

    mutating func moveUp() {
        guard !items.isEmpty else { return }
        selectedIndex = (selectedIndex - 1 + items.count) % items.count
        hasUserNavigatedSelection = true
    }

    mutating func moveDown() {
        guard !items.isEmpty else { return }
        selectedIndex = (selectedIndex + 1) % items.count
        hasUserNavigatedSelection = true
    }

    mutating func dismiss(forDraft draft: String) {
        dismissedForDraft = draft
        items = []
        selectedIndex = 0
        hasUserNavigatedSelection = false
    }

    mutating func clearDismissal() {
        dismissedForDraft = nil
    }

    mutating func reset() {
        items = []
        selectedIndex = 0
        hasUserNavigatedSelection = false
        dismissedForDraft = nil
    }
}

/// Calm monochrome upward-anchored autocomplete popover rendered over `TerminalSurfaceView`.
@MainActor
struct AutocompletePopoverView: View {
    let items: [CompletionItem]
    let selectedIndex: Int
    let font: Font
    let onAccept: (CompletionItem) -> Void

    @State private var hoveredID: String?
    @Environment(\.conchPalette) private var palette

    private static let rowHeight: CGFloat = 28
    private static let maxVisibleRows: Int = 7
    private static let containerPadding: CGFloat = 4

    private var listHeight: CGFloat {
        let visibleCount = min(items.count, Self.maxVisibleRows)
        return CGFloat(visibleCount) * Self.rowHeight
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                LazyVStack(spacing: 0) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        row(for: item, index: index)
                            .id(item.id)
                    }
                }
            }
            .scrollIndicators(.never)
            .frame(height: listHeight)
            .onChange(of: selectedIndex) { _, newIndex in
                guard items.indices.contains(newIndex) else { return }
                proxy.scrollTo(items[newIndex].id, anchor: .center)
            }
        }
        .padding(Self.containerPadding)
        .frame(maxWidth: 440, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(palette.elevated)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(palette.hairlineElevated, lineWidth: 1)
        )
        .shadow(color: .black.opacity(palette.popoverShadowOpacity), radius: 12, y: 4)
    }

    private func row(for item: CompletionItem, index: Int) -> some View {
        let isSelected = index == selectedIndex
        let isHovered = hoveredID == item.id

        return HStack(spacing: 8) {
            Image(systemName: item.kind.symbolName)
                .font(.system(size: 11.5, weight: .regular))
                .foregroundStyle(isSelected ? palette.textPrimary : palette.textSecondary)
                .frame(width: 14)

            Text(item.title)
                .font(font)
                .foregroundStyle(isSelected ? palette.textPrimary : palette.textSecondary)
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 8)

            if let subtitle = item.subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(.system(size: 11, weight: .regular))
                    .foregroundStyle(palette.textMuted)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }

            if isSelected {
                Text("Tab")
                    .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(palette.textMuted)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(
                        RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                            .fill(palette.hoverRow)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                            .strokeBorder(palette.hairline, lineWidth: 1)
                    )
            }
        }
        .padding(.horizontal, 8)
        .frame(height: Self.rowHeight)
        .background(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(
                    isSelected
                        ? palette.activeRow
                        : (isHovered ? palette.hoverRow : .clear)
                )
        )
        .contentShape(Rectangle())
        .onHover { hovering in
            if hovering {
                hoveredID = item.id
            } else if hoveredID == item.id {
                hoveredID = nil
            }
        }
        .onTapGesture {
            onAccept(item)
        }
    }
}
