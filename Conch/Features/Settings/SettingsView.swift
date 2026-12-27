import SwiftUI

// MARK: - Settings View

@MainActor
struct SettingsView: View {
    let coordinator: AppWindowCoordinator
    var onEnableNotifications: () -> Void = {}

    @State private var shellDraft = ""
    @State private var editorDraft = ""
    @State private var installedFontFamilies: [String] = []
    @State private var openGeneration = 0

    private static let controlWidth: CGFloat = 200
    private static let rowHeight: CGFloat = 26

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
        VStack(alignment: .leading, spacing: 16) {
            section("APPEARANCE") {
                row("Follow System") {
                    HStack(spacing: 8) {
                        if isCustomThemeActive {
                            Text("Built-in only")
                                .font(.system(size: 11))
                                .foregroundStyle(palette.textMuted)
                        }
                        MonochromeToggle(
                            label: "Follow System",
                            isOn: followSystemAppearanceBinding
                        )
                        .disabled(isCustomThemeActive)
                        .opacity(isCustomThemeActive ? 0.45 : 1)
                    }
                    .frame(width: Self.controlWidth, height: Self.rowHeight, alignment: .trailing)
                }

                row("Theme") {
                    themeControl
                }

                row("Font") {
                    let options = fontOptions
                    let selectedIndex =
                        options.firstIndex(where: {
                            $0.caseInsensitiveCompare(config.normalizedFontFamily) == .orderedSame
                        }) ?? 0
                    MonochromePopUpMenu(
                        options: options,
                        selectedIndex: selectedIndex,
                        width: Self.controlWidth,
                        height: Self.rowHeight
                    ) { index in
                        guard options.indices.contains(index) else { return }
                        var updated = coordinator.config
                        updated.fontFamily = options[index]
                        coordinator.updateConfig(updated)
                    }
                }

                row("Font Size") {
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
                    .frame(width: Self.controlWidth, height: Self.rowHeight, alignment: .trailing)
                }
            }

            palette.hairline.frame(height: 1)

            section("ENVIRONMENT") {
                row("Docked Input Bar") {
                    MonochromeToggle(
                        label: "Docked Input Bar",
                        isOn: dockedInputBarBinding
                    )
                    .frame(width: Self.controlWidth, height: Self.rowHeight, alignment: .trailing)
                }

                row("Default Shell") {
                    MonochromeTextField(
                        placeholder: "System default ($SHELL)",
                        text: $shellDraft,
                        width: Self.controlWidth,
                        height: Self.rowHeight,
                        onCommit: commitDrafts
                    )
                }

                row("External Editor") {
                    MonochromeTextField(
                        placeholder: "System default",
                        text: $editorDraft,
                        width: Self.controlWidth,
                        height: Self.rowHeight,
                        onCommit: commitDrafts
                    )
                }

                row("Option as Alt") {
                    let modes = OptionAsAltMode.allCases
                    MonochromePopUpMenu(
                        options: modes.map(\.displayName),
                        selectedIndex: modes.firstIndex(of: config.optionAsAlt) ?? 0,
                        width: Self.controlWidth,
                        height: Self.rowHeight
                    ) { index in
                        guard modes.indices.contains(index) else { return }
                        var updated = coordinator.config
                        updated.optionAsAlt = modes[index]
                        coordinator.updateConfig(updated)
                    }
                }
            }

            palette.hairline.frame(height: 1)

            section("NOTIFICATIONS") {
                row("Background Alerts") {
                    MonochromeToggle(
                        label: "Background Alerts",
                        isOn: notificationsEnabledBinding
                    )
                    .frame(width: Self.controlWidth, height: Self.rowHeight, alignment: .trailing)
                }

                row("Command Threshold") {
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
                    .frame(width: Self.controlWidth, height: Self.rowHeight, alignment: .trailing)
                    .disabled(!config.notificationsEnabled)
                    .opacity(config.notificationsEnabled ? 1 : 0.45)
                }
            }

            palette.hairline.frame(height: 1)

            if let firstWarning = coordinator.configWarnings.first {
                configWarningHint(firstWarning: firstWarning, totalCount: coordinator.configWarnings.count)
            }

            footer
        }
        .padding(20)
        .frame(width: 460)
        .background(palette.canvas.ignoresSafeArea())
        .containerBackground(palette.canvas, for: .window)
        .background(
            SettingsWindowConfigurator(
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
        .onChange(of: coordinator.config) { _, newConfig in
            if shellDraft != newConfig.defaultShell {
                shellDraft = newConfig.defaultShell
            }
            if editorDraft != newConfig.externalEditor {
                editorDraft = newConfig.externalEditor
            }
        }
        .onDisappear(perform: commitDrafts)
    }

    // MARK: Layout Sections

    @ViewBuilder
    private var themeControl: some View {
        if config.followSystemAppearance && !isCustomThemeActive {
            let pairs = ConchThemePreset.darkPresets
            MonochromePopUpMenu(
                options: pairs.map(\.pairDisplayName),
                selectedIndex: pairs.firstIndex(of: config.theme.darkVariant) ?? 0,
                width: Self.controlWidth,
                height: Self.rowHeight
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
                width: Self.controlWidth,
                height: Self.rowHeight
            ) { index in
                selectFullThemeOption(at: index)
            }
        }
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

    private var footer: some View {
        HStack(spacing: 8) {
            MonochromeActionButton(title: "Reset Defaults", action: resetDefaults)

            Spacer()

            MonochromeActionButton(title: "Themes Folder") {
                coordinator.openThemesDirectory()
            }
            MonochromeActionButton(title: "Open Config", action: openConfig)
        }
    }

    private func section<Content: View>(
        _ title: String, @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.system(size: 10.5, weight: .medium))
                .tracking(0.8)
                .foregroundStyle(palette.textMuted)
                .frame(maxWidth: .infinity, alignment: .leading)
            content()
        }
    }

    private func row<Control: View>(
        _ label: String, @ViewBuilder control: () -> Control
    ) -> some View {
        HStack(spacing: 12) {
            Text(label)
                .font(.system(size: 12.5))
                .foregroundStyle(palette.textSecondary)
            Spacer(minLength: 0)
            control()
        }
        .frame(maxWidth: .infinity)
        .frame(height: Self.rowHeight)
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
        coordinator.updateConfig(.default)
        loadDrafts()
    }

    private func openConfig() {
        let warningLine = coordinator.configWarnings.first?.line
        commitDrafts()
        coordinator.openConfigAtLine(warningLine)
    }
}
