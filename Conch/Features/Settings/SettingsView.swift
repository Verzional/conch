import AppKit
import SwiftUI

@MainActor
struct SettingsView: View {
    let coordinator: AppWindowCoordinator
    var onEnableNotifications: () -> Void = {}

    @State private var shellDraft = ""
    @State private var editorDraft = ""
    @State private var openGeneration = 0

    private static let fontPresets = ["SF Mono", "JetBrains Mono", "Menlo"]
    private static let controlWidth: CGFloat = 200
    private static let rowHeight: CGFloat = 26

    private var config: ConchConfig { coordinator.config }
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
                    let presets = ConchThemePreset.allCases
                    let firstLightIndex = presets.firstIndex(where: \.isLight)
                    MonochromePopUpMenu(
                        options: presets.map(\.displayName),
                        selectedIndex: presets.firstIndex(of: config.theme) ?? 0,
                        separatorBeforeIndices: firstLightIndex.map { [$0] } ?? [],
                        width: Self.controlWidth,
                        height: Self.rowHeight
                    ) { index in
                        guard presets.indices.contains(index) else { return }
                        var updated = coordinator.config
                        updated.theme = presets[index]
                        coordinator.updateConfig(updated)
                    }
                }

                row("Font") {
                    MonochromePopUpMenu(
                        options: fontOptions,
                        selectedIndex: fontOptions.firstIndex(of: config.normalizedFontFamily) ?? 0,
                        width: Self.controlWidth,
                        height: Self.rowHeight
                    ) { index in
                        guard fontOptions.indices.contains(index) else { return }
                        var updated = coordinator.config
                        updated.fontFamily = fontOptions[index]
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

                row("Docked Input Bar") {
                    MonochromeToggle(
                        label: "Docked Input Bar",
                        isOn: dockedInputBarBinding
                    )
                    .frame(width: Self.controlWidth, height: Self.rowHeight, alignment: .trailing)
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
        .onDisappear(perform: commitDrafts)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Text("~/.config/conch/config.toml")
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(palette.textMuted)

            Spacer()

            MonochromeActionButton(title: "Open", action: openConfig)
            MonochromeActionButton(title: "Reset Defaults", action: resetDefaults)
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

    private func openConfig() {
        commitDrafts()
        coordinator.openConfigAtLine(coordinator.configWarnings.first?.line)
    }
}

/// Syncs the Settings `NSWindow` titlebar and background with the active Conch theme
/// and clears macOS's initial auto-focus ring when the window opens.
@MainActor
private struct SettingsWindowConfigurator: NSViewRepresentable {
    let backgroundColor: NSColor
    let appearanceName: NSAppearance.Name
    let openGeneration: Int

    func makeNSView(context: Context) -> ConfiguratorView {
        ConfiguratorView(
            backgroundColor: backgroundColor,
            appearanceName: appearanceName,
            openGeneration: openGeneration
        )
    }

    func updateNSView(_ nsView: ConfiguratorView, context: Context) {
        nsView.backgroundColor = backgroundColor
        nsView.appearanceName = appearanceName
        nsView.openGeneration = openGeneration
    }

    static func dismantleNSView(_ nsView: ConfiguratorView, coordinator: ()) {
        nsView.clearWindowObserver()
    }

    @MainActor
    final class ConfiguratorView: NSView {
        private var lastClearedGeneration: Int?
        private weak var observedWindow: NSWindow?
        private nonisolated(unsafe) var willCloseToken: NSObjectProtocol?

        var backgroundColor: NSColor {
            didSet { applyWindowChrome() }
        }

        var appearanceName: NSAppearance.Name {
            didSet { applyWindowChrome() }
        }

        var openGeneration: Int {
            didSet { clearInitialFocusIfNeeded() }
        }

        init(
            backgroundColor: NSColor,
            appearanceName: NSAppearance.Name,
            openGeneration: Int
        ) {
            self.backgroundColor = backgroundColor
            self.appearanceName = appearanceName
            self.openGeneration = openGeneration
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError()
        }

        deinit {
            if let willCloseToken {
                NotificationCenter.default.removeObserver(willCloseToken)
            }
        }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if newWindow == nil {
                clearWindowObserver()
            }
            super.viewWillMove(toWindow: newWindow)
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            syncWindowObserver()
            applyWindowChrome()
            clearInitialFocusIfNeeded()
        }

        func clearWindowObserver() {
            if let willCloseToken {
                NotificationCenter.default.removeObserver(willCloseToken)
                self.willCloseToken = nil
            }
            observedWindow = nil
        }

        private func syncWindowObserver() {
            guard observedWindow !== window else { return }
            clearWindowObserver()
            observedWindow = window
            guard let window else { return }
            willCloseToken = NotificationCenter.default.addObserver(
                forName: NSWindow.willCloseNotification,
                object: window,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.lastClearedGeneration = nil
                }
            }
        }

        private func clearInitialFocusIfNeeded() {
            guard let window, lastClearedGeneration != openGeneration else { return }
            lastClearedGeneration = openGeneration
            DispatchQueue.main.async { [weak window] in
                window?.makeFirstResponder(nil)
            }
        }

        private func applyWindowChrome() {
            guard let window else { return }
            if !window.styleMask.contains(.fullSizeContentView) {
                window.styleMask.insert(.fullSizeContentView)
            }
            if window.titleVisibility != .visible {
                window.titleVisibility = .visible
            }
            if !window.titlebarAppearsTransparent {
                window.titlebarAppearsTransparent = true
            }
            if window.titlebarSeparatorStyle != .none {
                window.titlebarSeparatorStyle = .none
            }
            if !window.isOpaque {
                window.isOpaque = true
            }
            if window.backgroundColor != backgroundColor {
                window.backgroundColor = backgroundColor
            }
            if window.appearance?.name != appearanceName {
                window.appearance = NSAppearance(named: appearanceName)
            }
        }
    }
}

@MainActor
private final class MenuAnchorBox {
    weak var view: NSView?
}

@MainActor
private struct MenuAnchorRepresentable: NSViewRepresentable {
    let box: MenuAnchorBox

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        box.view = view
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        box.view = nsView
    }
}

@MainActor
private final class MenuSelectionProxy: NSObject {
    var selectedIndex: Int?

    @objc func selectItem(_ sender: NSMenuItem) {
        selectedIndex = sender.tag
    }
}

/// Flat monochrome dropdown trigger backed by a native `NSMenu` for full macOS keyboard navigation.
@MainActor
private struct MonochromePopUpMenu: View {
    let options: [String]
    let selectedIndex: Int
    var separatorBeforeIndices: Set<Int> = []
    let width: CGFloat
    let height: CGFloat
    let onSelect: (Int) -> Void

    @State private var isHovered = false
    @State private var anchorBox = MenuAnchorBox()
    @Environment(\.conchPalette) private var palette

    private var selectedTitle: String {
        guard options.indices.contains(selectedIndex) else { return "" }
        return options[selectedIndex]
    }

    var body: some View {
        Button(action: presentMenu) {
            HStack(spacing: 6) {
                Text(selectedTitle)
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer(minLength: 4)

                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(palette.textMuted)
            }
            .padding(.horizontal, 8)
            .frame(width: width, height: height)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isHovered ? palette.activeRow : palette.elevated)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(
                        isHovered ? palette.hairlineElevated : palette.hairline,
                        lineWidth: 1
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(MenuAnchorRepresentable(box: anchorBox))
        .onHover { isHovered = $0 }
    }

    private func presentMenu() {
        guard let anchorView = anchorBox.view, !options.isEmpty else { return }

        let menu = NSMenu()
        menu.minimumWidth = anchorView.bounds.width
        let proxy = MenuSelectionProxy()

        for (index, title) in options.enumerated() {
            if separatorBeforeIndices.contains(index) {
                menu.addItem(.separator())
            }
            let item = NSMenuItem(
                title: title,
                action: #selector(MenuSelectionProxy.selectItem(_:)),
                keyEquivalent: ""
            )
            item.target = proxy
            item.tag = index
            item.state = (index == selectedIndex) ? .on : .off
            menu.addItem(item)
        }

        let origin = NSPoint(x: 0, y: anchorView.bounds.height + 4)
        menu.popUp(positioning: nil, at: origin, in: anchorView)

        if let chosen = proxy.selectedIndex, chosen != selectedIndex {
            onSelect(chosen)
        }
    }
}

@MainActor
private struct MonochromeStepper: View {
    let canDecrement: Bool
    let canIncrement: Bool
    let decrementLabel: String
    let incrementLabel: String
    let onDecrement: () -> Void
    let onIncrement: () -> Void

    @State private var hoveredSide: Side?
    @Environment(\.conchPalette) private var palette

    private enum Side {
        case decrement
        case increment
    }

    var body: some View {
        HStack(spacing: 0) {
            stepperSegment(
                symbol: "minus",
                side: .decrement,
                label: decrementLabel,
                isEnabled: canDecrement,
                action: onDecrement
            )

            palette.hairline
                .frame(width: 1, height: 14)

            stepperSegment(
                symbol: "plus",
                side: .increment,
                label: incrementLabel,
                isEnabled: canIncrement,
                action: onIncrement
            )
        }
        .frame(height: 24)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(palette.elevated)
        )
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(palette.hairline, lineWidth: 1)
        )
    }

    private func stepperSegment(
        symbol: String,
        side: Side,
        label: String,
        isEnabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        let isHovered = (hoveredSide == side) && isEnabled
        return Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(isHovered ? palette.textPrimary : palette.textSecondary)
                .frame(width: 24, height: 24)
                .background(isHovered ? palette.hoverRow : .clear)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.35)
        .accessibilityLabel(label)
        .onHover { hovering in
            if hovering {
                hoveredSide = side
            } else if hoveredSide == side {
                hoveredSide = nil
            }
        }
    }
}

@MainActor
private struct MonochromeTextField: View {
    let placeholder: String
    @Binding var text: String
    let width: CGFloat
    let height: CGFloat
    let onCommit: () -> Void

    @FocusState private var isFocused: Bool
    @Environment(\.conchPalette) private var palette

    var body: some View {
        ZStack(alignment: .leading) {
            if text.isEmpty {
                Text(placeholder)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(palette.textMuted)
                    .lineLimit(1)
                    .allowsHitTesting(false)
            }

            TextField("", text: $text)
                .textFieldStyle(.plain)
                .focusEffectDisabled()
                .focused($isFocused)
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(palette.textPrimary)
                .onSubmit(onCommit)
        }
        .padding(.horizontal, 8)
        .frame(width: width, height: height)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(palette.colorScheme == .light ? palette.elevated : palette.sidebar)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(
                    isFocused ? palette.hairlineElevated : palette.hairline,
                    lineWidth: 1
                )
        )
        .onChange(of: isFocused) { wasFocused, nowFocused in
            if wasFocused && !nowFocused {
                onCommit()
            }
        }
    }
}

@MainActor
private struct MonochromeToggle: View {
    let label: String
    @Binding var isOn: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.conchPalette) private var palette

    private var isLight: Bool {
        palette.colorScheme == .light
    }

    private var trackFill: Color {
        if isLight {
            return isOn ? palette.textPrimary.opacity(0.84) : palette.activeRow
        }
        return isOn ? palette.activeRow : palette.sidebar
    }

    private var trackBorder: Color {
        if isLight {
            return isOn ? .clear : palette.hairlineElevated
        }
        return isOn ? palette.hairlineElevated : palette.hairline
    }

    private var knobFill: Color {
        if isLight {
            return palette.elevated
        }
        return isOn ? palette.textPrimary : palette.textMuted
    }

    var body: some View {
        Button {
            isOn.toggle()
        } label: {
            ZStack(alignment: isOn ? .trailing : .leading) {
                Capsule(style: .continuous)
                    .fill(trackFill)
                    .overlay(
                        Capsule(style: .continuous)
                            .strokeBorder(trackBorder, lineWidth: 1)
                    )

                Circle()
                    .fill(knobFill)
                    .overlay(
                        Circle()
                            .strokeBorder(
                                isLight && !isOn ? palette.hairline : .clear,
                                lineWidth: 1
                            )
                    )
                    .frame(width: 12, height: 12)
                    .padding(3)
            }
            .frame(width: 34, height: 18)
            .contentShape(Capsule(style: .continuous))
            .animation(reduceMotion ? nil : ConchTheme.tabAnimation, value: isOn)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityValue(isOn ? "On" : "Off")
    }
}

@MainActor
private struct MonochromeActionButton: View {
    let title: String
    let action: () -> Void

    @State private var isHovered = false
    @Environment(\.conchPalette) private var palette

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(isHovered ? palette.textPrimary : palette.textSecondary)
                .padding(.horizontal, 10)
                .frame(height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(isHovered ? palette.activeRow : palette.elevated)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .strokeBorder(
                            isHovered ? palette.hairlineElevated : palette.hairline,
                            lineWidth: 1
                        )
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}
