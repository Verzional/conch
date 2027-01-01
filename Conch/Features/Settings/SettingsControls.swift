import AppKit
import SwiftUI

// MARK: - Settings Window Configurator

/// Syncs the Settings `NSWindow` titlebar and background with the active Conch theme
/// and clears macOS's initial auto-focus ring when the window opens.
@MainActor
struct SettingsWindowConfigurator: NSViewRepresentable {
    let contentSize: NSSize
    let backgroundColor: NSColor
    let appearanceName: NSAppearance.Name
    let openGeneration: Int

    func makeNSView(context: Context) -> ConfiguratorView {
        ConfiguratorView(
            contentSize: contentSize,
            backgroundColor: backgroundColor,
            appearanceName: appearanceName,
            openGeneration: openGeneration
        )
    }

    func updateNSView(_ nsView: ConfiguratorView, context: Context) {
        nsView.contentSize = contentSize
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

        var contentSize: NSSize {
            didSet {
                guard oldValue != contentSize else { return }
                applyWindowSize()
            }
        }

        var backgroundColor: NSColor {
            didSet { applyWindowChrome() }
        }

        var appearanceName: NSAppearance.Name {
            didSet { applyWindowChrome() }
        }

        var openGeneration: Int {
            didSet {
                applyWindowSize()
                clearInitialFocusIfNeeded()
            }
        }

        init(
            contentSize: NSSize,
            backgroundColor: NSColor,
            appearanceName: NSAppearance.Name,
            openGeneration: Int
        ) {
            self.contentSize = contentSize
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
            if window.styleMask.contains(.resizable) {
                window.styleMask.remove(.resizable)
            }
            if window.titleVisibility != .hidden {
                window.titleVisibility = .hidden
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
            applyWindowSize()
        }

        private func applyWindowSize() {
            guard let window else { return }
            let targetFrameSize = window.frameRect(
                forContentRect: NSRect(origin: .zero, size: contentSize)
            ).size
            if window.minSize != targetFrameSize {
                window.minSize = targetFrameSize
            }
            if window.maxSize != targetFrameSize {
                window.maxSize = targetFrameSize
            }
            let currentFrame = window.frame
            if abs(currentFrame.width - targetFrameSize.width) > 0.5
                || abs(currentFrame.height - targetFrameSize.height) > 0.5
            {
                let updatedFrame = NSRect(
                    x: currentFrame.minX,
                    y: currentFrame.maxY - targetFrameSize.height,
                    width: targetFrameSize.width,
                    height: targetFrameSize.height
                )
                window.setFrame(updatedFrame, display: true)
            }
        }
    }
}

// MARK: - PopUp Menu Anchor Helpers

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

// MARK: - Monochrome Control Primitives

/// Flat monochrome dropdown trigger backed by a native `NSMenu` for full macOS keyboard navigation.
@MainActor
struct MonochromePopUpMenu: View {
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
struct MonochromeStepper: View {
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
struct MonochromeTextField: View {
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
                .fill(palette.colorScheme == .light ? palette.elevated : palette.canvas)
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
struct MonochromeToggle: View {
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
        return isOn ? palette.activeRow : palette.canvas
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
struct MonochromeActionButton: View {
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

// MARK: - Grouped Card & Row Primitives

/// Inset macOS-style grouped container for Calm Monochrome Settings sections.
@MainActor
struct SettingsGroupCard<Content: View>: View {
    @ViewBuilder let content: () -> Content

    @Environment(\.conchPalette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            content()
        }
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(palette.sidebar)
        )
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(palette.hairline, lineWidth: 1)
        )
    }
}

/// Anchored 36pt horizontal row inside a `SettingsGroupCard`.
@MainActor
struct SettingsRow<Control: View>: View {
    let label: String
    @ViewBuilder let control: () -> Control

    @Environment(\.conchPalette) private var palette

    var body: some View {
        HStack(spacing: 12) {
            Text(label)
                .font(.system(size: 12))
                .foregroundStyle(palette.textPrimary)
                .lineLimit(1)

            Spacer(minLength: 12)

            control()
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity)
        .frame(height: 36)
    }
}

/// Inset 1pt horizontal divider between rows inside a `SettingsGroupCard`.
@MainActor
struct SettingsRowDivider: View {
    @Environment(\.conchPalette) private var palette

    var body: some View {
        palette.hairline
            .frame(height: 1)
            .padding(.horizontal, 12)
    }
}

// MARK: - Segmented & Icon Controls

/// Compact monochrome segmented control matching Conch's Calm Monochrome pill language.
@MainActor
struct MonochromeSegmentedControl<Option: Hashable & Identifiable>: View {
    let options: [Option]
    @Binding var selection: Option
    let title: (Option) -> String
    var width: CGFloat = 200
    var height: CGFloat = 26

    @State private var hoveredOptionID: Option.ID?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.conchPalette) private var palette

    var body: some View {
        let innerHeight = max(height - 4, 0)
        HStack(spacing: 2) {
            ForEach(options) { option in
                let isSelected = selection == option
                let isHovered = hoveredOptionID == option.id && !isSelected
                Button {
                    guard selection != option else { return }
                    selection = option
                } label: {
                    Text(title(option))
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(isSelected ? palette.textPrimary : palette.textSecondary)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity)
                        .frame(height: innerHeight)
                        .background(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(
                                    isSelected
                                        ? palette.activeRow
                                        : (isHovered ? palette.hoverRow : .clear)
                                )
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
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
                        hoveredOptionID = option.id
                    } else if hoveredOptionID == option.id {
                        hoveredOptionID = nil
                    }
                }
            }
        }
        .padding(2)
        .frame(width: width, height: height)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(palette.canvas)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(palette.hairline, lineWidth: 1)
        )
    }
}

/// Square inline icon button matching `MonochromePopUpMenu` chrome.
@MainActor
struct MonochromeIconButton: View {
    let symbol: String
    let help: String
    var size: CGFloat = 26
    let action: () -> Void

    @State private var isHovered = false
    @Environment(\.conchPalette) private var palette

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(isHovered ? palette.textPrimary : palette.textSecondary)
                .frame(width: size, height: size)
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
        .help(help)
        .accessibilityLabel(help)
        .onHover { isHovered = $0 }
    }
}

// MARK: - Shortcut Recorder Controls

/// Monochrome interactive keycap pill used in `Settings → Shortcuts` to record or unbind a chord
/// without instantiating an `NSTextView` (`LP-002` safe).
@MainActor
struct ShortcutRecorderButton: View {
    let combo: KeyCombo?
    let isRecording: Bool
    let actionTitle: String
    let onToggleRecording: () -> Void

    @State private var isHovered = false
    @Environment(\.conchPalette) private var palette

    private var fillColor: Color {
        if isRecording { return palette.activeRow }
        return isHovered ? palette.activeRow : palette.elevated
    }

    private var borderColor: Color {
        if isRecording || isHovered { return palette.hairlineElevated }
        return palette.hairline
    }

    var body: some View {
        Button(action: onToggleRecording) {
            Group {
                if isRecording {
                    Text("Press shortcut…")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(palette.textPrimary)
                } else if let combo {
                    HStack(spacing: 3.5) {
                        ForEach(Array(combo.keycapTokens.enumerated()), id: \.offset) { _, token in
                            Text(token)
                                .font(.system(size: 11, weight: .regular, design: .monospaced))
                                .foregroundStyle(palette.textPrimary)
                                .fixedSize()
                        }
                    }
                } else {
                    Text("Unbound")
                        .font(.system(size: 11, weight: .regular))
                        .foregroundStyle(palette.textMuted)
                }
            }
            .padding(.horizontal, 9)
            .frame(minWidth: 62, minHeight: 24, maxHeight: 24)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(fillColor)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(borderColor, lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
            isRecording
                ? "Recording shortcut for \(actionTitle)"
                : "\(actionTitle): \(combo?.keycapTokens.joined(separator: " ") ?? "Unbound")"
        )
        .onHover { isHovered = $0 }
    }
}

/// Window-scoped temporary local `.keyDown` monitor installed strictly while recording a shortcut
/// in Settings (`LP-002` safe — zero `NSTextView` allocation). Cancels automatically on `Esc`,
/// window resign, window close, or view teardown.
@MainActor
struct ShortcutRecorderKeyMonitor: NSViewRepresentable {
    let isActive: Bool
    let onCapture: (KeyCombo) -> Void
    let onUnbind: () -> Void
    let onCancel: () -> Void
    let onInvalidKey: () -> Void

    func makeNSView(context: Context) -> MonitorView {
        let view = MonitorView()
        update(view)
        return view
    }

    func updateNSView(_ nsView: MonitorView, context: Context) {
        update(nsView)
    }

    static func dismantleNSView(_ nsView: MonitorView, coordinator: ()) {
        nsView.teardown()
    }

    private func update(_ view: MonitorView) {
        view.onCapture = onCapture
        view.onUnbind = onUnbind
        view.onCancel = onCancel
        view.onInvalidKey = onInvalidKey
        view.setActive(isActive)
    }

    @MainActor
    final class MonitorView: NSView {
        var onCapture: ((KeyCombo) -> Void)?
        var onUnbind: (() -> Void)?
        var onCancel: (() -> Void)?
        var onInvalidKey: (() -> Void)?

        private var isActive = false
        private weak var observedWindow: NSWindow?
        nonisolated(unsafe) private var keyDownMonitor: Any?
        nonisolated(unsafe) private var resignKeyToken: NSObjectProtocol?
        nonisolated(unsafe) private var willCloseToken: NSObjectProtocol?

        deinit {
            if let monitor = keyDownMonitor {
                NSEvent.removeMonitor(monitor)
            }
            if let resignKeyToken {
                NotificationCenter.default.removeObserver(resignKeyToken)
            }
            if let willCloseToken {
                NotificationCenter.default.removeObserver(willCloseToken)
            }
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if newWindow == nil {
                teardown()
            }
            super.viewWillMove(toWindow: newWindow)
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            syncMonitors()
        }

        func setActive(_ active: Bool) {
            guard isActive != active else { return }
            isActive = active
            syncMonitors()
        }

        func teardown() {
            isActive = false
            removeKeyMonitor()
            removeWindowObservers()
        }

        private func syncMonitors() {
            guard isActive, let window else {
                removeKeyMonitor()
                removeWindowObservers()
                return
            }
            installWindowObserversIfNeeded(for: window)
            installKeyMonitorIfNeeded()
        }

        private func installWindowObserversIfNeeded(for window: NSWindow) {
            guard observedWindow !== window else { return }
            removeWindowObservers()
            observedWindow = window

            resignKeyToken = NotificationCenter.default.addObserver(
                forName: NSWindow.didResignKeyNotification,
                object: window,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.isActive else { return }
                    self.onCancel?()
                }
            }
            willCloseToken = NotificationCenter.default.addObserver(
                forName: NSWindow.willCloseNotification,
                object: window,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.isActive else { return }
                    self.onCancel?()
                }
            }
        }

        private func removeWindowObservers() {
            if let resignKeyToken {
                NotificationCenter.default.removeObserver(resignKeyToken)
                self.resignKeyToken = nil
            }
            if let willCloseToken {
                NotificationCenter.default.removeObserver(willCloseToken)
                self.willCloseToken = nil
            }
            observedWindow = nil
        }

        private func installKeyMonitorIfNeeded() {
            guard keyDownMonitor == nil else { return }
            keyDownMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) {
                [weak self] event in
                let consumed = MainActor.assumeIsolated { () -> Bool in
                    guard let self else { return false }
                    return self.handleKeyDown(event)
                }
                return consumed ? nil : event
            }
        }

        private func removeKeyMonitor() {
            if let monitor = keyDownMonitor {
                NSEvent.removeMonitor(monitor)
                keyDownMonitor = nil
            }
        }

        private func handleKeyDown(_ event: NSEvent) -> Bool {
            guard isActive,
                let window = self.window,
                window.isKeyWindow,
                window.attachedSheet == nil,
                event.window == nil || event.window === window
            else {
                return false
            }

            let modifiers = Self.keyModifierFlags(from: event.modifierFlags)

            // Bare Esc cancels recording.
            if modifiers.isEmpty && event.keyCode == 53 {
                onCancel?()
                return true
            }

            // Bare Delete / Backspace / Forward Delete unbinds the shortcut (`"none"`).
            if modifiers.isEmpty && (event.keyCode == 51 || event.keyCode == 117) {
                onUnbind?()
                return true
            }

            if let combo = KeyCombo.fromRecordedEvent(
                charactersIgnoringModifiers: event.charactersIgnoringModifiers,
                keyCode: event.keyCode,
                modifiers: modifiers
            ) {
                onCapture?(combo)
            } else {
                onInvalidKey?()
            }
            return true
        }

        private static func keyModifierFlags(
            from flags: NSEvent.ModifierFlags
        ) -> KeyModifierFlags {
            var result: KeyModifierFlags = []
            if flags.contains(.command) { result.insert(.command) }
            if flags.contains(.shift) { result.insert(.shift) }
            if flags.contains(.option) { result.insert(.option) }
            if flags.contains(.control) { result.insert(.control) }
            return result
        }
    }
}
