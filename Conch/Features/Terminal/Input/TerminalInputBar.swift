import AppKit
import Observation
import SwiftUI

// MARK: - Active Input Bridge

/// Window-scoped coordination bridge backing strictly ONE persistent `TerminalInputBar` /
/// `CommandInputTextView` per window so tab switches and command handoffs never destroy/recreate
/// `NSTextView` or re-bootstrap `CursorUIViewService` remote views.
@Observable
@MainActor
final class ActiveTerminalInputBridge {
    var activePaneID: UUID?
    var isVisible: Bool = false
    var isOverlayActive: Bool = false
    var folderName: String = ""
    var folderFullPath: String = ""
    var draft: String = ""
    var isFocused: Bool = false
    var isAutocompleteVisible: Bool = false
    var autocompleteItems: [CompletionItem] = []
    var autocompleteSelectedIndex: Int = 0
    var isHistorySearchOpen: Bool = false
    var historySearchQuery: String = ""
    var historySearchScope: HistorySearchScope = .all
    var historySearchResults: [HistorySearchResult] = []
    var historySearchSelectedIndex: Int = 0
    var historySearchFocusRequest: HistorySearchFocusRequest = HistorySearchFocusRequest(
        selectAll: true
    )
    var barHeight: CGFloat = TerminalInputDockLayout.restingReservedHeight
    var prefixWidth: CGFloat = 0

    @ObservationIgnored
    let focusProxy = TerminalInputFocusProxy()

    @ObservationIgnored
    var onDraftChange: ((String) -> Void)?
    @ObservationIgnored
    var onUserEdit: (() -> Void)?
    @ObservationIgnored
    var onSubmit: ((String) -> Void)?
    @ObservationIgnored
    var onForwardCtrlC: (() -> Void)?
    @ObservationIgnored
    var hasTerminalSelection: (() -> Bool)?
    @ObservationIgnored
    var onCopyTerminalSelection: (() -> Void)?
    @ObservationIgnored
    var onAutocompleteTab: (() -> Void)?
    @ObservationIgnored
    var onAutocompleteMoveUp: (() -> Void)?
    @ObservationIgnored
    var onAutocompleteMoveDown: (() -> Void)?
    @ObservationIgnored
    var onAutocompleteEnter: (() -> Bool)?
    @ObservationIgnored
    var onAutocompleteEscape: (() -> Bool)?
    @ObservationIgnored
    var onDismissAutocomplete: (() -> Void)?
    @ObservationIgnored
    var onAcceptAutocompleteItem: ((CompletionItem) -> Void)?
    @ObservationIgnored
    var onHistoryUp: (() -> String?)?
    @ObservationIgnored
    var onHistoryDown: (() -> String?)?
    @ObservationIgnored
    var onResetHistoryNavigation: (() -> Void)?
    @ObservationIgnored
    var onOpenHistorySearch: (() -> Void)?
    @ObservationIgnored
    var onHistorySearchQueryChange: ((String) -> Void)?
    @ObservationIgnored
    var onHistorySearchScopeChange: ((HistorySearchScope) -> Void)?
    @ObservationIgnored
    var onHistorySearchMoveUp: (() -> Void)?
    @ObservationIgnored
    var onHistorySearchMoveDown: (() -> Void)?
    @ObservationIgnored
    var onHistorySearchStepNext: (() -> Void)?
    @ObservationIgnored
    var onHistorySearchAccept: ((HistorySearchResult) -> Void)?
    @ObservationIgnored
    var onHistorySearchAcceptSelected: (() -> Void)?
    @ObservationIgnored
    var onHistorySearchCancel: (() -> Void)?

    func clearActiveOwnerIfNeeded(paneID: UUID) {
        guard activePaneID == paneID else { return }
        clearActiveOwner()
    }

    func clearActiveOwner() {
        activePaneID = nil
        isVisible = false
        isFocused = false
        isAutocompleteVisible = false
        autocompleteItems = []
        autocompleteSelectedIndex = 0
        isHistorySearchOpen = false
        historySearchQuery = ""
        historySearchScope = .all
        historySearchResults = []
        historySearchSelectedIndex = 0
        onDraftChange = nil
        onUserEdit = nil
        onSubmit = nil
        onForwardCtrlC = nil
        hasTerminalSelection = nil
        onCopyTerminalSelection = nil
        onAutocompleteTab = nil
        onAutocompleteMoveUp = nil
        onAutocompleteMoveDown = nil
        onAutocompleteEnter = nil
        onAutocompleteEscape = nil
        onDismissAutocomplete = nil
        onAcceptAutocompleteItem = nil
        onHistoryUp = nil
        onHistoryDown = nil
        onResetHistoryNavigation = nil
        onOpenHistorySearch = nil
        onHistorySearchQueryChange = nil
        onHistorySearchScopeChange = nil
        onHistorySearchMoveUp = nil
        onHistorySearchMoveDown = nil
        onHistorySearchStepNext = nil
        onHistorySearchAccept = nil
        onHistorySearchAcceptSelected = nil
        onHistorySearchCancel = nil
    }
}

// MARK: - Terminal Input Bar View

@MainActor
struct TerminalInputBar: View {
    let bridge: ActiveTerminalInputBridge
    let config: ConchConfig
    let availablePaneHeight: CGFloat?

    @State private var measuredContentHeight: CGFloat = 0
    @State private var lastReportedPrefixWidth: CGFloat = 0
    @State private var lastReportedBarHeight: CGFloat = 0
    @Environment(\.conchPalette) private var palette

    // MARK: Layout Metrics & Bindings

    private var resolvedNSFont: NSFont {
        TerminalConfigAdapter.monospacedNSFont(for: config)
    }

    private var prefixFont: Font {
        Font(resolvedNSFont)
    }

    private var lineHeight: CGFloat {
        ceil(resolvedNSFont.ascender - resolvedNSFont.descender + resolvedNSFont.leading)
    }

    private var topPadding: CGFloat {
        TerminalInputBarLayout.topPadding(forLineHeight: lineHeight)
    }

    private var editorHeight: CGFloat {
        TerminalInputBarLayout.editorHeight(
            contentHeight: measuredContentHeight,
            lineHeight: lineHeight,
            availablePaneHeight: availablePaneHeight
        )
    }

    private var barHeight: CGFloat {
        TerminalInputBarLayout.barHeight(
            contentHeight: measuredContentHeight,
            lineHeight: lineHeight,
            availablePaneHeight: availablePaneHeight
        )
    }

    private var draftBinding: Binding<String> {
        Binding(
            get: { bridge.draft },
            set: { newValue in
                guard bridge.draft != newValue else { return }
                bridge.draft = newValue
                bridge.onDraftChange?(newValue)
            }
        )
    }

    private var focusBinding: Binding<Bool> {
        Binding(
            get: { bridge.isFocused },
            set: { newValue in
                if bridge.isFocused != newValue {
                    bridge.isFocused = newValue
                }
            }
        )
    }

    // MARK: Body

    var body: some View {
        let totalBarHeight = barHeight + 1
        VStack(spacing: 0) {
            palette.hairline.frame(height: 1)

            HStack(alignment: .top, spacing: 8) {
                HStack(alignment: .center, spacing: 6) {
                    Text(bridge.folderName)
                        .font(prefixFont)
                        .foregroundStyle(palette.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(bridge.folderFullPath)

                    Text("›")
                        .font(prefixFont)
                        .foregroundStyle(palette.textPrimary.opacity(0.78))
                }
                .fixedSize(horizontal: true, vertical: false)
                .frame(height: lineHeight, alignment: .center)
                .padding(.top, topPadding)
                .background(
                    GeometryReader { proxy in
                        Color.clear
                            .onAppear {
                                reportPrefixWidthIfNeeded(proxy.size.width)
                            }
                            .onChange(of: proxy.size.width) { _, newWidth in
                                reportPrefixWidthIfNeeded(newWidth)
                            }
                    }
                )

                TerminalCommandEditor(
                    text: draftBinding,
                    font: resolvedNSFont,
                    textColor: palette.nsTextPrimary,
                    keybindings: config.keybindings,
                    focusProxy: bridge.focusProxy,
                    isVisible: bridge.isVisible,
                    isFocused: focusBinding,
                    isAutocompleteVisible: bridge.isAutocompleteVisible,
                    onContentHeightChange: { newHeight in
                        if abs(measuredContentHeight - newHeight) > 0.5 {
                            measuredContentHeight = newHeight
                        }
                    },
                    onUserEdit: { bridge.onUserEdit?() },
                    onSubmit: submitCurrentDraft,
                    onTab: { bridge.onAutocompleteTab?() },
                    onAutocompleteMoveUp: { bridge.onAutocompleteMoveUp?() },
                    onAutocompleteMoveDown: { bridge.onAutocompleteMoveDown?() },
                    onAutocompleteEnter: { bridge.onAutocompleteEnter?() ?? false },
                    onAutocompleteEscape: { bridge.onAutocompleteEscape?() ?? false },
                    onDismissAutocomplete: { bridge.onDismissAutocomplete?() },
                    onHistoryUp: { bridge.onHistoryUp?() },
                    onHistoryDown: { bridge.onHistoryDown?() },
                    onOpenHistorySearch: { bridge.onOpenHistorySearch?() },
                    onEscape: handleEscape,
                    onCtrlC: handleCtrlC,
                    hasTerminalSelection: { bridge.hasTerminalSelection?() ?? false },
                    onCopyTerminalSelection: { bridge.onCopyTerminalSelection?() }
                )
                .frame(height: editorHeight)
                .padding(.vertical, topPadding)
            }
            .padding(.horizontal, TerminalConfigAdapter.windowPaddingX)
            .frame(height: barHeight, alignment: .top)
            .background(
                palette.sidebar.opacity(
                    ConchConfig.clampedBackgroundOpacity(config.backgroundOpacity)
                )
            )
        }
        .opacity(bridge.isVisible ? 1 : 0)
        .animation(nil, value: bridge.isVisible)
        .allowsHitTesting(bridge.isVisible)
        .accessibilityHidden(!bridge.isVisible)
        .contentShape(Rectangle())
        .onTapGesture {
            guard bridge.isVisible else { return }
            bridge.isFocused = true
            bridge.focusProxy.focusImmediately()
        }
        .onAppear {
            reportBarHeightIfNeeded(totalBarHeight)
        }
        .onChange(of: totalBarHeight) { _, newHeight in
            reportBarHeightIfNeeded(newHeight)
        }
        .onChange(of: bridge.activePaneID) { _, _ in
            if bridge.draft.isEmpty {
                measuredContentHeight = lineHeight
            }
        }
    }

    // MARK: Actions & Measurement

    private func reportPrefixWidthIfNeeded(_ width: CGFloat) {
        guard abs(lastReportedPrefixWidth - width) > 0.5 else { return }
        lastReportedPrefixWidth = width
        bridge.prefixWidth = width
    }

    private func reportBarHeightIfNeeded(_ height: CGFloat) {
        guard abs(lastReportedBarHeight - height) > 0.5 else { return }
        lastReportedBarHeight = height
        bridge.barHeight = height
    }

    private func submitCurrentDraft() {
        guard let sanitized = TerminalInputBarPolicy.sanitizedSubmission(bridge.draft) else {
            if !bridge.draft.isEmpty {
                bridge.draft = ""
                bridge.onDraftChange?("")
            }
            measuredContentHeight = lineHeight
            bridge.onResetHistoryNavigation?()
            return
        }
        bridge.draft = ""
        bridge.onDraftChange?("")
        measuredContentHeight = lineHeight
        bridge.onSubmit?(sanitized)
    }

    private func handleEscape() {
        if !bridge.draft.isEmpty {
            bridge.draft = ""
            bridge.onDraftChange?("")
            measuredContentHeight = lineHeight
            bridge.onResetHistoryNavigation?()
        }
    }

    private func handleCtrlC() {
        if bridge.draft.isEmpty {
            bridge.onForwardCtrlC?()
        } else {
            bridge.draft = ""
            bridge.onDraftChange?("")
            measuredContentHeight = lineHeight
            bridge.onResetHistoryNavigation?()
        }
    }
}
