import SwiftUI

// MARK: - Settings Pane

nonisolated enum SettingsPane: String, CaseIterable, Identifiable, Sendable {
    case appearance
    case textAndCursor
    case general
    case shortcuts

    var id: Self { self }

    var title: String {
        switch self {
        case .appearance: "Appearance"
        case .textAndCursor: "Text & Cursor"
        case .general: "General"
        case .shortcuts: "Shortcuts"
        }
    }

    var symbolName: String {
        switch self {
        case .appearance: "paintpalette"
        case .textAndCursor: "textformat.size"
        case .general: "slider.horizontal.3"
        case .shortcuts: "command"
        }
    }
}

// MARK: - Settings View

@MainActor
struct SettingsView: View {
    let coordinator: AppWindowCoordinator
    var onEnableNotifications: () -> Void = {}

    @State private var selectedPane: SettingsPane = .appearance
    @State private var hoveredPane: SettingsPane?
    @State private var shellDraft = ""
    @State private var editorDraft = ""
    @State private var installedFontFamilies: [String] = []
    @State private var openGeneration = 0
    @State private var recordingAction: KeybindingAction? = nil
    @State private var isRecordingQuickTerminalHotkey = false
    @State private var shortcutFeedback: String? = nil
    @State private var shortcutFeedbackTask: Task<Void, Never>? = nil
    @State private var quickTerminalFeedback: String? = nil
    @State private var quickTerminalFeedbackTask: Task<Void, Never>? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let windowWidth: CGFloat = 620
    private static let windowHeight: CGFloat = 404
    private static let railWidth: CGFloat = 156
    private static let detailHorizontalPadding: CGFloat = 24
    private static let controlWidth: CGFloat = 200
    private static let controlHeight: CGFloat = 26
    private static let themeMenuWidth: CGFloat = 170
    private static let themeButtonSize: CGFloat = 26

    private var config: ConchConfig { coordinator.config }
    private var palette: ConchPalette { ConchTheme.palette(for: coordinator.resolvedTheme) }

    private var isCustomThemeActive: Bool {
        if case .custom = coordinator.resolvedTheme {
            return true
        }
        return false
    }

    private var fontOptions: [String] {
        FixedPitchFontCatalog.buildFontOptions(
            installedFamilies: installedFontFamilies,
            configuredFamily: config.normalizedFontFamily
        )
    }

    // MARK: Body

    var body: some View {
        HStack(spacing: 0) {
            navigationRail

            palette.hairline.frame(width: 1)

            detailPane
        }
        .frame(width: Self.windowWidth)
        .frame(
            minHeight: Self.windowHeight,
            idealHeight: Self.windowHeight,
            maxHeight: .infinity
        )
        .ignoresSafeArea(.all, edges: .top)
        .background(palette.canvas.ignoresSafeArea())
        .containerBackground(palette.canvas, for: .window)
        .background(
            SettingsWindowConfigurator(
                contentSize: NSSize(width: Self.windowWidth, height: Self.windowHeight),
                backgroundColor: palette.nsCanvas,
                appearanceName: palette.nsAppearanceName,
                openGeneration: openGeneration
            )
        )
        .environment(\.conchPalette, palette)
        .preferredColorScheme(palette.colorScheme)
        .onAppear {
            openGeneration &+= 1
            loadDrafts()
        }
        .onChange(of: openGeneration) { _, _ in
            installedFontFamilies = FixedPitchFontCatalog.installedFixedPitchFamilies()
        }
        .onChange(of: selectedPane) { oldPane, _ in
            if oldPane == .general {
                commitDrafts()
            }
            if recordingAction != nil {
                recordingAction = nil
            }
            if isRecordingQuickTerminalHotkey {
                isRecordingQuickTerminalHotkey = false
            }
            if shortcutFeedback != nil {
                shortcutFeedbackTask?.cancel()
                shortcutFeedback = nil
            }
            if quickTerminalFeedback != nil {
                quickTerminalFeedbackTask?.cancel()
                quickTerminalFeedback = nil
            }
        }
        .onChange(of: coordinator.config) { _, newConfig in
            if shellDraft != newConfig.defaultShell {
                shellDraft = newConfig.defaultShell
            }
            if editorDraft != newConfig.externalEditor {
                editorDraft = newConfig.externalEditor
            }
        }
        .onDisappear {
            recordingAction = nil
            isRecordingQuickTerminalHotkey = false
            shortcutFeedbackTask?.cancel()
            shortcutFeedback = nil
            quickTerminalFeedbackTask?.cancel()
            quickTerminalFeedback = nil
            commitDrafts()
        }
    }

    // MARK: Left Navigation Rail

    private var navigationRail: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(SettingsPane.allCases) { pane in
                railItem(pane)
            }

            Spacer(minLength: 0)
        }
        .padding(.top, 38)
        .padding(.horizontal, 8)
        .frame(width: Self.railWidth)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .background(palette.sidebar)
    }

    private func railItem(_ pane: SettingsPane) -> some View {
        let isSelected = selectedPane == pane
        let isHovered = hoveredPane == pane && !isSelected

        return Button {
            guard selectedPane != pane else { return }
            selectedPane = pane
        } label: {
            HStack(spacing: 8) {
                Image(systemName: pane.symbolName)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(isSelected ? palette.textPrimary : palette.textSecondary)
                    .frame(width: 14, alignment: .center)

                Text(pane.title)
                    .font(.system(size: 12, weight: isSelected ? .medium : .regular))
                    .foregroundStyle(isSelected ? palette.textPrimary : palette.textSecondary)
                    .lineLimit(1)

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(
                        isSelected
                            ? palette.activeRow
                            : (isHovered ? palette.hoverRow : .clear)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(
                        isSelected ? palette.hairlineElevated : .clear,
                        lineWidth: 1
                    )
            )
            .contentShape(Rectangle())
            .animation(reduceMotion ? nil : ConchTheme.tabAnimation, value: isSelected)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .onHover { hovering in
            if hovering {
                hoveredPane = pane
            } else if hoveredPane == pane {
                hoveredPane = nil
            }
        }
    }

    // MARK: Detail Pane & Footer

    private var detailPane: some View {
        VStack(alignment: .leading, spacing: 0) {
            Group {
                switch selectedPane {
                case .appearance:
                    appearancePane
                case .textAndCursor:
                    textAndCursorPane
                case .general:
                    generalPane
                case .shortcuts:
                    shortcutsPane
                }
            }
            .padding(.horizontal, Self.detailHorizontalPadding)
            .padding(.top, 32)
            .padding(.bottom, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            palette.hairline.frame(height: 1)

            VStack(alignment: .leading, spacing: 8) {
                if let firstWarning = coordinator.configWarnings.first {
                    configWarningHint(
                        firstWarning: firstWarning,
                        totalCount: coordinator.configWarnings.count
                    )
                }

                footer
            }
            .padding(.horizontal, Self.detailHorizontalPadding)
            .padding(.vertical, 12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(palette.canvas)
        .background(
            ShortcutRecorderKeyMonitor(
                isActive: recordingAction != nil || isRecordingQuickTerminalHotkey,
                onCapture: { combo in
                    if isRecordingQuickTerminalHotkey {
                        handleRecordedQuickTerminalHotkey(combo)
                    } else {
                        handleRecordedShortcut(combo)
                    }
                },
                onUnbind: {
                    if isRecordingQuickTerminalHotkey {
                        handleClearQuickTerminalHotkey()
                    } else {
                        handleUnbindRecordedAction()
                    }
                },
                onCancel: {
                    recordingAction = nil
                    isRecordingQuickTerminalHotkey = false
                },
                onInvalidKey: {
                    let message = "Include a modifier key (⌘, ⌃, ⌥, or ⇧)"
                    if isRecordingQuickTerminalHotkey {
                        showQuickTerminalFeedback(message)
                    } else {
                        showShortcutFeedback(message)
                    }
                }
            )
            .allowsHitTesting(false)
        )
    }

    private var footer: some View {
        HStack(spacing: 8) {
            MonochromeActionButton(title: "Reset Defaults", action: resetDefaults)

            Spacer()

            MonochromeActionButton(title: "Open Config", action: openConfig)
        }
    }

    // MARK: Panes

    private var appearancePane: some View {
        VStack(alignment: .leading, spacing: 16) {
            section("THEME") {
                SettingsGroupCard {
                    SettingsRow(label: "Follow System") {
                        MonochromeToggle(
                            label: "Follow System",
                            isOn: followSystemAppearanceBinding
                        )
                        .disabled(isCustomThemeActive)
                        .opacity(isCustomThemeActive ? 0.45 : 1)
                        .help(isCustomThemeActive ? "Built-in themes only" : "")
                    }

                    SettingsRowDivider()

                    SettingsRow(label: "Theme") {
                        HStack(spacing: 4) {
                            themeControl

                            MonochromeIconButton(
                                symbol: "folder",
                                help: "Open Themes Folder",
                                size: Self.themeButtonSize
                            ) {
                                coordinator.openThemesDirectory()
                            }
                        }
                        .frame(width: Self.controlWidth, height: Self.controlHeight)
                    }
                }
            }

            section("WINDOW") {
                SettingsGroupCard {
                    let clampedOpacity = ConchConfig.clampedBackgroundOpacity(
                        config.backgroundOpacity
                    )
                    let percent = Int((clampedOpacity * 100.0).rounded())

                    SettingsRow(label: "Opacity") {
                        HStack(spacing: 10) {
                            Text("\(percent)%")
                                .font(.system(size: 12, design: .monospaced))
                                .monospacedDigit()
                                .foregroundStyle(palette.textPrimary)

                            MonochromeStepper(
                                canDecrement: clampedOpacity
                                    > ConchConfig.backgroundOpacityRange.lowerBound + 0.001,
                                canIncrement: clampedOpacity
                                    < ConchConfig.backgroundOpacityRange.upperBound - 0.001,
                                decrementLabel: "Decrease Background Opacity",
                                incrementLabel: "Increase Background Opacity",
                                onDecrement: {
                                    adjustBackgroundOpacity(by: -0.05)
                                },
                                onIncrement: {
                                    adjustBackgroundOpacity(by: 0.05)
                                }
                            )
                        }
                        .frame(width: Self.controlWidth, height: Self.controlHeight, alignment: .trailing)
                    }

                    if config.backgroundOpacity < 0.999 {
                        SettingsRowDivider()

                        SettingsRow(label: "Background Blur") {
                            MonochromeToggle(
                                label: "Background Blur",
                                isOn: backgroundBlurBinding
                            )
                            .frame(
                                width: Self.controlWidth,
                                height: Self.controlHeight,
                                alignment: .trailing
                            )
                        }
                    }
                }
            }

            Spacer(minLength: 0)
        }
    }

    private var textAndCursorPane: some View {
        VStack(alignment: .leading, spacing: 16) {
            section("FONT") {
                SettingsGroupCard {
                    SettingsRow(label: "Font") {
                        let options = fontOptions
                        let selectedIndex =
                            options.firstIndex(where: {
                                $0.caseInsensitiveCompare(config.normalizedFontFamily) == .orderedSame
                            }) ?? 0
                        MonochromePopUpMenu(
                            options: options,
                            selectedIndex: selectedIndex,
                            width: Self.controlWidth,
                            height: Self.controlHeight
                        ) { index in
                            guard options.indices.contains(index) else { return }
                            var updated = coordinator.config
                            updated.fontFamily = options[index]
                            coordinator.updateConfig(updated)
                        }
                    }

                    SettingsRowDivider()

                    SettingsRow(label: "Font Size") {
                        HStack(spacing: 10) {
                            Text("\(Int(config.fontSize)) pt")
                                .font(.system(size: 12, design: .monospaced))
                                .monospacedDigit()
                                .foregroundStyle(palette.textPrimary)

                            MonochromeStepper(
                                canDecrement: config.fontSize > ConchConfig.fontSizeRange.lowerBound,
                                canIncrement: config.fontSize < ConchConfig.fontSizeRange.upperBound,
                                decrementLabel: "Decrease Font Size",
                                incrementLabel: "Increase Font Size",
                                onDecrement: {
                                    adjustFontSize(by: -1)
                                },
                                onIncrement: {
                                    adjustFontSize(by: 1)
                                }
                            )
                        }
                        .frame(width: Self.controlWidth, height: Self.controlHeight, alignment: .trailing)
                    }

                    SettingsRowDivider()

                    SettingsRow(label: "Line Height") {
                        let clampedLineHeight = ConchConfig.clampedLineHeight(config.lineHeight)
                        HStack(spacing: 10) {
                            Text(String(format: "%.2f×", clampedLineHeight))
                                .font(.system(size: 12, design: .monospaced))
                                .monospacedDigit()
                                .foregroundStyle(palette.textPrimary)

                            MonochromeStepper(
                                canDecrement: clampedLineHeight
                                    > ConchConfig.lineHeightRange.lowerBound + 0.001,
                                canIncrement: clampedLineHeight
                                    < ConchConfig.lineHeightRange.upperBound - 0.001,
                                decrementLabel: "Decrease Line Height",
                                incrementLabel: "Increase Line Height",
                                onDecrement: {
                                    adjustLineHeight(by: -0.05)
                                },
                                onIncrement: {
                                    adjustLineHeight(by: 0.05)
                                }
                            )
                        }
                        .frame(width: Self.controlWidth, height: Self.controlHeight, alignment: .trailing)
                    }

                    SettingsRowDivider()

                    SettingsRow(label: "Font Ligatures") {
                        MonochromeToggle(
                            label: "Font Ligatures",
                            isOn: fontLigaturesBinding
                        )
                        .frame(width: Self.controlWidth, height: Self.controlHeight, alignment: .trailing)
                    }
                }
            }

            section("CURSOR") {
                SettingsGroupCard {
                    SettingsRow(label: "Style") {
                        MonochromeSegmentedControl(
                            options: CursorStyle.allCases,
                            selection: cursorStyleBinding,
                            title: \.displayName,
                            width: Self.controlWidth,
                            height: Self.controlHeight
                        )
                    }

                    SettingsRowDivider()

                    SettingsRow(label: "Blink") {
                        MonochromeToggle(
                            label: "Cursor Blink",
                            isOn: cursorBlinkBinding
                        )
                        .frame(width: Self.controlWidth, height: Self.controlHeight, alignment: .trailing)
                    }
                }
            }

            Spacer(minLength: 0)
        }
    }

    private var generalPane: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
                section("ENVIRONMENT") {
                    SettingsGroupCard {
                        SettingsRow(label: "Docked Input Bar") {
                            MonochromeToggle(
                                label: "Docked Input Bar",
                                isOn: dockedInputBarBinding
                            )
                            .frame(
                                width: Self.controlWidth,
                                height: Self.controlHeight,
                                alignment: .trailing
                            )
                        }

                        SettingsRowDivider()

                        SettingsRow(label: "Copy on Select") {
                            MonochromeToggle(
                                label: "Copy on Select",
                                isOn: copyOnSelectBinding
                            )
                            .frame(
                                width: Self.controlWidth,
                                height: Self.controlHeight,
                                alignment: .trailing
                            )
                        }

                        SettingsRowDivider()

                        SettingsRow(label: "Default Shell") {
                            MonochromeTextField(
                                placeholder: "System default ($SHELL)",
                                text: $shellDraft,
                                width: Self.controlWidth,
                                height: Self.controlHeight,
                                onCommit: commitDrafts
                            )
                        }

                        SettingsRowDivider()

                        SettingsRow(label: "External Editor") {
                            MonochromeTextField(
                                placeholder: "System default",
                                text: $editorDraft,
                                width: Self.controlWidth,
                                height: Self.controlHeight,
                                onCommit: commitDrafts
                            )
                        }

                        SettingsRowDivider()

                        SettingsRow(label: "Option as Alt") {
                            let modes = OptionAsAltMode.allCases
                            MonochromePopUpMenu(
                                options: modes.map(\.displayName),
                                selectedIndex: modes.firstIndex(of: config.optionAsAlt) ?? 0,
                                width: Self.controlWidth,
                                height: Self.controlHeight
                            ) { index in
                                guard modes.indices.contains(index) else { return }
                                var updated = coordinator.config
                                updated.optionAsAlt = modes[index]
                                coordinator.updateConfig(updated)
                            }
                        }
                    }
                }

                section("QUICK TERMINAL") {
                    VStack(alignment: .leading, spacing: 6) {
                        SettingsGroupCard {
                            SettingsRow(label: "Global Hotkey") {
                                HStack(spacing: 6) {
                                    if config.quickTerminalHotkey != nil {
                                        MonochromeIconButton(
                                            symbol: "xmark",
                                            help: "Clear Quick Terminal Hotkey",
                                            size: 24
                                        ) {
                                            handleClearQuickTerminalHotkey()
                                        }
                                    }

                                    ShortcutRecorderButton(
                                        combo: config.quickTerminalHotkey,
                                        isRecording: isRecordingQuickTerminalHotkey,
                                        actionTitle: "Quick Terminal"
                                    ) {
                                        recordingAction = nil
                                        isRecordingQuickTerminalHotkey.toggle()
                                    }
                                }
                                .frame(
                                    width: Self.controlWidth,
                                    height: Self.controlHeight,
                                    alignment: .trailing
                                )
                            }

                            SettingsRowDivider()

                            SettingsRow(label: "Position") {
                                MonochromeSegmentedControl(
                                    options: QuickTerminalPosition.allCases,
                                    selection: quickTerminalPositionBinding,
                                    title: \.displayName,
                                    width: Self.controlWidth,
                                    height: Self.controlHeight
                                )
                            }

                            SettingsRowDivider()

                            let clampedSize = ConchConfig.clampedQuickTerminalSize(
                                config.quickTerminalSize
                            )
                            let sizePercent = Int((clampedSize * 100.0).rounded())

                            SettingsRow(label: "Height") {
                                HStack(spacing: 10) {
                                    Text("\(sizePercent)%")
                                        .font(.system(size: 12, design: .monospaced))
                                        .monospacedDigit()
                                        .foregroundStyle(palette.textPrimary)

                                    MonochromeStepper(
                                        canDecrement: clampedSize
                                            > ConchConfig.quickTerminalSizeRange.lowerBound + 0.001,
                                        canIncrement: clampedSize
                                            < ConchConfig.quickTerminalSizeRange.upperBound - 0.001,
                                        decrementLabel: "Decrease Quick Terminal Height",
                                        incrementLabel: "Increase Quick Terminal Height",
                                        onDecrement: {
                                            adjustQuickTerminalSize(by: -0.05)
                                        },
                                        onIncrement: {
                                            adjustQuickTerminalSize(by: 0.05)
                                        }
                                    )
                                }
                                .frame(
                                    width: Self.controlWidth,
                                    height: Self.controlHeight,
                                    alignment: .trailing
                                )
                            }

                            SettingsRowDivider()

                            SettingsRow(label: "Auto-Hide on Focus Loss") {
                                MonochromeToggle(
                                    label: "Auto-Hide on Focus Loss",
                                    isOn: quickTerminalAutoHideBinding
                                )
                                .frame(
                                    width: Self.controlWidth,
                                    height: Self.controlHeight,
                                    alignment: .trailing
                                )
                            }
                        }

                        if let message = quickTerminalWarningText {
                            HStack(spacing: 6) {
                                Image(systemName: "exclamationmark.triangle")
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundStyle(palette.errorRose.opacity(0.85))
                                Text(message)
                                    .font(.system(size: 11))
                                    .foregroundStyle(palette.textSecondary)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                            }
                            .padding(.leading, 4)
                        }
                    }
                }

                section("NOTIFICATIONS") {
                    SettingsGroupCard {
                        SettingsRow(label: "Background Alerts") {
                            MonochromeToggle(
                                label: "Background Alerts",
                                isOn: notificationsEnabledBinding
                            )
                            .frame(
                                width: Self.controlWidth,
                                height: Self.controlHeight,
                                alignment: .trailing
                            )
                        }

                        if config.notificationsEnabled {
                            SettingsRowDivider()

                            SettingsRow(label: "Command Threshold") {
                                HStack(spacing: 10) {
                                    Text("\(config.notificationThresholdSeconds) s")
                                        .font(.system(size: 12, design: .monospaced))
                                        .monospacedDigit()
                                        .foregroundStyle(palette.textPrimary)

                                    MonochromeStepper(
                                        canDecrement: config.notificationThresholdSeconds
                                            > ConchConfig.notificationThresholdRange.lowerBound,
                                        canIncrement: config.notificationThresholdSeconds
                                            < ConchConfig.notificationThresholdRange.upperBound,
                                        decrementLabel: "Decrease Command Threshold",
                                        incrementLabel: "Increase Command Threshold",
                                        onDecrement: {
                                            adjustNotificationThreshold(by: -1)
                                        },
                                        onIncrement: {
                                            adjustNotificationThreshold(by: 1)
                                        }
                                    )
                                }
                                .frame(
                                    width: Self.controlWidth,
                                    height: Self.controlHeight,
                                    alignment: .trailing
                                )
                            }
                        }
                    }
                }
            }
            .padding(.bottom, 4)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    private var shortcutsPane: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let shortcutFeedback {
                HStack(spacing: 6) {
                    Image(systemName: "info.circle")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(palette.textSecondary)
                    Text(shortcutFeedback)
                        .font(.system(size: 11))
                        .foregroundStyle(palette.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(palette.elevated)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(palette.hairline, lineWidth: 1)
                )
            }

            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(KeybindingCategory.allCases) { category in
                        let actions = KeybindingAction.actions(in: category)
                        section(category.rawValue) {
                            SettingsGroupCard {
                                ForEach(Array(actions.enumerated()), id: \.element.id) {
                                    index, action in
                                    if index > 0 {
                                        SettingsRowDivider()
                                    }
                                    SettingsRow(label: action.displayName) {
                                        HStack(spacing: 6) {
                                            if config.keybindings.isCustomized(action) {
                                                MonochromeIconButton(
                                                    symbol: "arrow.counterclockwise",
                                                    help: "Reset \(action.displayName) to default",
                                                    size: 24
                                                ) {
                                                    resetKeybinding(for: action)
                                                }
                                            }

                                            ShortcutRecorderButton(
                                                combo: config.keybindings.combo(for: action),
                                                isRecording: recordingAction == action,
                                                actionTitle: action.displayName
                                            ) {
                                                if recordingAction == action {
                                                    recordingAction = nil
                                                } else {
                                                    recordingAction = action
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(.bottom, 4)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    // MARK: Theme Control & Helpers

    @ViewBuilder
    private var themeControl: some View {
        if config.followSystemAppearance && !isCustomThemeActive {
            let pairs = ConchThemePreset.darkPresets
            MonochromePopUpMenu(
                options: pairs.map(pairedThemeLabel(for:)),
                selectedIndex: pairs.firstIndex(of: config.theme.darkVariant) ?? 0,
                width: Self.themeMenuWidth,
                height: Self.controlHeight
            ) { index in
                guard pairs.indices.contains(index) else { return }
                var updated = coordinator.config
                updated.theme = pairs[index]
                updated.customThemeName = nil
                coordinator.updateConfig(updated)
            }
        } else {
            let menuModel = buildFullThemeMenuModel()
            MonochromePopUpMenu(
                options: menuModel.options,
                selectedIndex: menuModel.selectedIndex,
                separatorBeforeIndices: menuModel.separatorBeforeIndices,
                width: Self.themeMenuWidth,
                height: Self.controlHeight
            ) { index in
                selectFullThemeOption(at: index)
            }
        }
    }

    private func pairedThemeLabel(for preset: ConchThemePreset) -> String {
        guard preset.darkVariant == .conchAbyss else {
            return preset.pairDisplayName
        }
        if case .builtIn(let resolved) = coordinator.resolvedTheme,
            resolved.darkVariant == .conchAbyss
        {
            return resolved.displayName
        }
        return ConchThemePreset.conchAbyss.displayName
    }

    private func buildFullThemeMenuModel() -> (
        options: [String],
        selectedIndex: Int,
        separatorBeforeIndices: Set<Int>
    ) {
        let presets = ConchThemePreset.allCases
        let customThemes = coordinator.customThemes
        let options = presets.map(\.displayName) + customThemes.map(\.displayName)
        var separators: Set<Int> = []
        if let firstLightIndex = presets.firstIndex(where: \.isLight) {
            separators.insert(firstLightIndex)
        }
        if !customThemes.isEmpty {
            separators.insert(presets.count)
        }
        let selectedIndex: Int
        if case .custom(let activeCustom) = coordinator.resolvedTheme,
            let customIndex = customThemes.firstIndex(where: { $0.id == activeCustom.id })
        {
            selectedIndex = presets.count + customIndex
        } else {
            selectedIndex = presets.firstIndex(of: config.theme) ?? 0
        }
        return (options, selectedIndex, separators)
    }

    private func selectFullThemeOption(at index: Int) {
        let presets = ConchThemePreset.allCases
        let customThemes = coordinator.customThemes
        var updated = coordinator.config
        if presets.indices.contains(index) {
            updated.theme = presets[index]
            updated.customThemeName = nil
        } else {
            let customIndex = index - presets.count
            guard customThemes.indices.contains(customIndex) else { return }
            updated.customThemeName = customThemes[customIndex].id
        }
        coordinator.updateConfig(updated)
    }

    private func section<Content: View>(
        _ title: String, @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 10.5, weight: .medium))
                .tracking(0.8)
                .foregroundStyle(palette.textMuted)
                .padding(.leading, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
            content()
        }
    }

    private func configWarningHint(firstWarning: ConfigDiagnostic, totalCount: Int) -> some View {
        let label =
            totalCount == 1
            ? "config.toml line \(firstWarning.line): \(firstWarning.message)"
            : "config.toml: \(totalCount) warnings — line \(firstWarning.line): \(firstWarning.message)"
        let tooltip = coordinator.configWarnings
            .map { "Line \($0.line): \($0.message)" }
            .joined(separator: "\n")

        return HStack(spacing: 6) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(palette.errorRose.opacity(0.85))

            Text(label)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(palette.textSecondary)
                .lineLimit(1)
                .truncationMode(.tail)
                .help(tooltip)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(palette.elevated)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(palette.hairline, lineWidth: 1)
        )
    }

    // MARK: Config Bindings & Actions

    private var followSystemAppearanceBinding: Binding<Bool> {
        Binding(
            get: { coordinator.config.followSystemAppearance },
            set: { newValue in
                var updated = coordinator.config
                updated.followSystemAppearance = newValue
                coordinator.updateConfig(updated)
            }
        )
    }

    private var fontLigaturesBinding: Binding<Bool> {
        Binding(
            get: { coordinator.config.fontLigatures },
            set: { newValue in
                var updated = coordinator.config
                updated.fontLigatures = newValue
                coordinator.updateConfig(updated)
            }
        )
    }

    private var cursorStyleBinding: Binding<CursorStyle> {
        Binding(
            get: { coordinator.config.cursorStyle },
            set: { newValue in
                var updated = coordinator.config
                updated.cursorStyle = newValue
                coordinator.updateConfig(updated)
            }
        )
    }

    private var cursorBlinkBinding: Binding<Bool> {
        Binding(
            get: { coordinator.config.cursorBlink },
            set: { newValue in
                var updated = coordinator.config
                updated.cursorBlink = newValue
                coordinator.updateConfig(updated)
            }
        )
    }

    private var backgroundBlurBinding: Binding<Bool> {
        Binding(
            get: { coordinator.config.backgroundBlur },
            set: { newValue in
                var updated = coordinator.config
                updated.backgroundBlur = newValue
                coordinator.updateConfig(updated)
            }
        )
    }

    private var dockedInputBarBinding: Binding<Bool> {
        Binding(
            get: { coordinator.config.dockedInputBar },
            set: { newValue in
                var updated = coordinator.config
                updated.dockedInputBar = newValue
                coordinator.updateConfig(updated)
            }
        )
    }

    private var copyOnSelectBinding: Binding<Bool> {
        Binding(
            get: { coordinator.config.copyOnSelect },
            set: { newValue in
                var updated = coordinator.config
                updated.copyOnSelect = newValue
                coordinator.updateConfig(updated)
            }
        )
    }

    private var notificationsEnabledBinding: Binding<Bool> {
        Binding(
            get: { coordinator.config.notificationsEnabled },
            set: { newValue in
                let wasEnabled = coordinator.config.notificationsEnabled
                var updated = coordinator.config
                updated.notificationsEnabled = newValue
                coordinator.updateConfig(updated)
                if !wasEnabled && newValue {
                    onEnableNotifications()
                }
            }
        )
    }

    private func adjustFontSize(by delta: Double) {
        var updated = coordinator.config
        updated.fontSize = ConchConfig.clampedFontSize(updated.fontSize + delta)
        coordinator.updateConfig(updated)
    }

    private func adjustLineHeight(by delta: Double) {
        var updated = coordinator.config
        updated.lineHeight = ConchConfig.clampedLineHeight(updated.lineHeight + delta)
        coordinator.updateConfig(updated)
    }

    private func adjustBackgroundOpacity(by delta: Double) {
        var updated = coordinator.config
        updated.backgroundOpacity = ConchConfig.clampedBackgroundOpacity(
            updated.backgroundOpacity + delta
        )
        coordinator.updateConfig(updated)
    }

    private var quickTerminalPositionBinding: Binding<QuickTerminalPosition> {
        Binding(
            get: { coordinator.config.quickTerminalPosition },
            set: { newValue in
                var updated = coordinator.config
                updated.quickTerminalPosition = newValue
                coordinator.updateConfig(updated)
            }
        )
    }

    private var quickTerminalAutoHideBinding: Binding<Bool> {
        Binding(
            get: { coordinator.config.quickTerminalAutoHide },
            set: { newValue in
                var updated = coordinator.config
                updated.quickTerminalAutoHide = newValue
                coordinator.updateConfig(updated)
            }
        )
    }

    private var quickTerminalWarningText: String? {
        if let quickTerminalFeedback {
            return quickTerminalFeedback
        }
        if coordinator.globalHotKeyController.lastRegistrationFailed {
            return "Shortcut unavailable — already in use by another app"
        }
        return nil
    }

    private func adjustQuickTerminalSize(by delta: Double) {
        var updated = coordinator.config
        updated.quickTerminalSize = ConchConfig.clampedQuickTerminalSize(
            updated.quickTerminalSize + delta
        )
        coordinator.updateConfig(updated)
    }

    private func handleRecordedQuickTerminalHotkey(_ combo: KeyCombo) {
        if KeybindingMap.isReservedSystemOrTerminalCombo(combo) {
            let label = combo.keycapTokens.joined()
            if combo == KeyCombo(modifiers: .control, key: .letter("r")) {
                showQuickTerminalFeedback("\(label) is reserved for terminal history search")
            } else {
                showQuickTerminalFeedback("\(label) is reserved by macOS")
            }
            return
        }
        var updated = coordinator.config
        updated.quickTerminalHotkey = combo
        coordinator.updateConfig(updated)
        isRecordingQuickTerminalHotkey = false
        quickTerminalFeedbackTask?.cancel()
        quickTerminalFeedback = nil
    }

    private func handleClearQuickTerminalHotkey() {
        var updated = coordinator.config
        updated.quickTerminalHotkey = nil
        coordinator.updateConfig(updated)
        isRecordingQuickTerminalHotkey = false
        quickTerminalFeedbackTask?.cancel()
        quickTerminalFeedback = nil
    }

    private func showQuickTerminalFeedback(_ message: String) {
        quickTerminalFeedback = message
        quickTerminalFeedbackTask?.cancel()
        quickTerminalFeedbackTask = Task {
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            quickTerminalFeedback = nil
        }
    }

    private func adjustNotificationThreshold(by delta: Int) {
        var updated = coordinator.config
        updated.notificationThresholdSeconds = ConchConfig.clampedNotificationThreshold(
            updated.notificationThresholdSeconds + delta
        )
        coordinator.updateConfig(updated)
    }

    private func loadDrafts() {
        shellDraft = config.defaultShell
        editorDraft = config.externalEditor
    }

    private func commitDrafts() {
        var updated = coordinator.config
        updated.defaultShell = shellDraft
        updated.externalEditor = editorDraft
        coordinator.updateConfig(updated)
    }

    private func resetDefaults() {
        recordingAction = nil
        isRecordingQuickTerminalHotkey = false
        shortcutFeedbackTask?.cancel()
        shortcutFeedback = nil
        quickTerminalFeedbackTask?.cancel()
        quickTerminalFeedback = nil
        coordinator.updateConfig(.default)
        loadDrafts()
    }

    private func handleRecordedShortcut(_ combo: KeyCombo) {
        guard let action = recordingAction else { return }
        if KeybindingMap.isReservedSystemOrTerminalCombo(combo) {
            let label = combo.keycapTokens.joined()
            if combo == KeyCombo(modifiers: .control, key: .letter("r")) {
                showShortcutFeedback("\(label) is reserved for terminal history search")
            } else {
                showShortcutFeedback("\(label) is reserved by macOS")
            }
            return
        }

        var updated = coordinator.config
        if let existing = updated.keybindings.action(matching: combo), existing != action {
            updated.keybindings.set(nil, for: existing)
            updated.keybindings.set(combo, for: action)
            coordinator.updateConfig(updated)
            recordingAction = nil
            showShortcutFeedback("Moved \(combo.keycapTokens.joined()) from \(existing.displayName)")
            return
        }

        updated.keybindings.set(combo, for: action)
        coordinator.updateConfig(updated)
        recordingAction = nil
        shortcutFeedbackTask?.cancel()
        shortcutFeedback = nil
    }

    private func handleUnbindRecordedAction() {
        guard let action = recordingAction else { return }
        var updated = coordinator.config
        updated.keybindings.set(nil, for: action)
        coordinator.updateConfig(updated)
        recordingAction = nil
        shortcutFeedbackTask?.cancel()
        shortcutFeedback = nil
    }

    private func resetKeybinding(for action: KeybindingAction) {
        if recordingAction == action {
            recordingAction = nil
        }
        var updated = coordinator.config
        let defaultCombo = action.defaultCombo
        if let existing = updated.keybindings.action(matching: defaultCombo), existing != action {
            updated.keybindings.set(nil, for: existing)
            showShortcutFeedback(
                "Restored \(defaultCombo.keycapTokens.joined()) (unbound \(existing.displayName))"
            )
        } else {
            shortcutFeedbackTask?.cancel()
            shortcutFeedback = nil
        }
        updated.keybindings.reset(action)
        coordinator.updateConfig(updated)
    }

    private func showShortcutFeedback(_ message: String) {
        shortcutFeedback = message
        shortcutFeedbackTask?.cancel()
        shortcutFeedbackTask = Task {
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            shortcutFeedback = nil
        }
    }

    private func openConfig() {
        let warningLine = coordinator.configWarnings.first?.line
        commitDrafts()
        coordinator.openConfigAtLine(warningLine)
    }
}
