import AppKit
import SwiftUI

@MainActor
struct SettingsView: View {
    let appState: AppState
    var onEnableNotifications: () -> Void = {}

    @State private var shellDraft = ""
    @State private var editorDraft = ""

    private static let fontPresets = ["SF Mono", "JetBrains Mono", "Menlo"]
    private static let controlWidth: CGFloat = 200
    private static let rowHeight: CGFloat = 26

    private var config: ConchConfig { appState.config }
    private var palette: ConchPalette { ConchTheme.palette(for: config.theme) }

    private var fontOptions: [String] {
        let current = config.normalizedFontFamily
        return Self.fontPresets.contains(current)
            ? Self.fontPresets
            : [current] + Self.fontPresets
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            section("APPEARANCE") {
                row("Theme") {
                    NativePopUpButton(
                        options: ConchThemePreset.allCases.map(\.displayName),
                        selectedIndex: ConchThemePreset.allCases.firstIndex(of: config.theme) ?? 0
                    ) { index in
                        guard ConchThemePreset.allCases.indices.contains(index) else { return }
                        var updated = appState.config
                        updated.theme = ConchThemePreset.allCases[index]
                        appState.updateConfig(updated)
                    }
                    .frame(width: Self.controlWidth, height: Self.rowHeight)
                }

                row("Font") {
                    NativePopUpButton(
                        options: fontOptions,
                        selectedIndex: fontOptions.firstIndex(of: config.normalizedFontFamily) ?? 0
                    ) { index in
                        guard fontOptions.indices.contains(index) else { return }
                        var updated = appState.config
                        updated.fontFamily = fontOptions[index]
                        appState.updateConfig(updated)
                    }
                    .frame(width: Self.controlWidth, height: Self.rowHeight)
                }

                row("Font Size") {
                    HStack(spacing: 8) {
                        Text("\(Int(config.fontSize)) pt")
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(palette.textPrimary)
                        Stepper(
                            "Font Size", value: fontSizeBinding, in: ConchConfig.fontSizeRange,
                            step: 1
                        )
                        .labelsHidden()
                    }
                    .frame(width: Self.controlWidth, height: Self.rowHeight, alignment: .trailing)
                }
            }

            palette.hairline.frame(height: 1)

            section("ENVIRONMENT") {
                row("Default Shell") {
                    TextField("System default ($SHELL)", text: $shellDraft)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(commitDrafts)
                        .frame(width: Self.controlWidth)
                }

                row("External Editor") {
                    TextField("code", text: $editorDraft)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(commitDrafts)
                        .frame(width: Self.controlWidth)
                }
            }

            palette.hairline.frame(height: 1)

            section("NOTIFICATIONS") {
                row("Notifications") {
                    Toggle("Notifications", isOn: notificationsEnabledBinding)
                        .toggleStyle(.switch)
                        .labelsHidden()
                        .controlSize(.small)
                        .frame(
                            width: Self.controlWidth, height: Self.rowHeight, alignment: .trailing)
                }

                row("Command Threshold") {
                    HStack(spacing: 8) {
                        Text("\(config.notificationThresholdSeconds) s")
                            .font(.system(size: 12, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(palette.textPrimary)
                        Stepper(
                            "Command Threshold",
                            value: notificationThresholdBinding,
                            in: ConchConfig.notificationThresholdRange,
                            step: 1
                        )
                        .labelsHidden()
                    }
                    .frame(width: Self.controlWidth, height: Self.rowHeight, alignment: .trailing)
                    .disabled(!config.notificationsEnabled)
                    .opacity(config.notificationsEnabled ? 1 : 0.45)
                }
            }

            palette.hairline.frame(height: 1)

            footer
        }
        .padding(20)
        .frame(width: 460)
        .background(palette.canvas)
        .environment(\.conchPalette, palette)
        .preferredColorScheme(.dark)
        .onAppear(perform: loadDrafts)
        .onDisappear(perform: commitDrafts)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Text("~/.config/conch/config.toml")
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(palette.textMuted)

            Spacer()

            Button("Open", action: openConfig)
            Button("Reset Defaults", action: resetDefaults)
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

    private var fontSizeBinding: Binding<Double> {
        Binding(
            get: { appState.config.fontSize },
            set: { newValue in
                var updated = appState.config
                updated.fontSize = newValue
                appState.updateConfig(updated)
            }
        )
    }

    private var notificationsEnabledBinding: Binding<Bool> {
        Binding(
            get: { appState.config.notificationsEnabled },
            set: { newValue in
                let wasEnabled = appState.config.notificationsEnabled
                var updated = appState.config
                updated.notificationsEnabled = newValue
                appState.updateConfig(updated)
                if !wasEnabled && newValue {
                    onEnableNotifications()
                }
            }
        )
    }

    private var notificationThresholdBinding: Binding<Int> {
        Binding(
            get: { appState.config.notificationThresholdSeconds },
            set: { newValue in
                var updated = appState.config
                updated.notificationThresholdSeconds = newValue
                appState.updateConfig(updated)
            }
        )
    }

    private func loadDrafts() {
        shellDraft = config.defaultShell
        editorDraft = config.externalEditor
    }

    private func commitDrafts() {
        var updated = appState.config
        updated.defaultShell = shellDraft
        updated.externalEditor = editorDraft
        appState.updateConfig(updated)
    }

    private func resetDefaults() {
        appState.updateConfig(.default)
        loadDrafts()
    }

    private func openConfig() {
        commitDrafts()
        let url = ConchConfig.defaultURL
        if !FileManager.default.fileExists(atPath: url.path) {
            try? appState.config.save(to: url)
        }
        ExternalEditorLauncher.open(
            FileLocation(url: url, line: nil, column: nil),
            editor: appState.config.externalEditor
        )
    }
}

@MainActor
private struct NativePopUpButton: NSViewRepresentable {
    let options: [String]
    let selectedIndex: Int
    let onSelect: (Int) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onSelect: onSelect)
    }

    func makeNSView(context: Context) -> NSPopUpButton {
        let button = NSPopUpButton(frame: .zero, pullsDown: false)
        button.setContentHuggingPriority(.defaultLow, for: .horizontal)
        button.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        button.target = context.coordinator
        button.action = #selector(Coordinator.selectionChanged(_:))
        button.addItems(withTitles: options)
        if options.indices.contains(selectedIndex) {
            button.selectItem(at: selectedIndex)
        }
        return button
    }

    func updateNSView(_ button: NSPopUpButton, context: Context) {
        context.coordinator.onSelect = onSelect
        if button.itemTitles != options {
            button.removeAllItems()
            button.addItems(withTitles: options)
        }
        if options.indices.contains(selectedIndex), button.indexOfSelectedItem != selectedIndex {
            button.selectItem(at: selectedIndex)
        }
    }

    @MainActor
    final class Coordinator: NSObject {
        var onSelect: (Int) -> Void

        init(onSelect: @escaping (Int) -> Void) {
            self.onSelect = onSelect
        }

        @objc func selectionChanged(_ sender: NSPopUpButton) {
            onSelect(sender.indexOfSelectedItem)
        }
    }
}
