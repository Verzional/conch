import AppKit
import Foundation
import Observation

/// Observes live macOS Light ↔ Dark appearance changes via `NSApplication.shared.effectiveAppearance`
/// without mutating `NSApp.appearance` globally.
@Observable
@MainActor
final class SystemAppearanceObserver {
    private(set) var isDarkMode: Bool

    @ObservationIgnored var onChange: ((Bool) -> Void)?
    @ObservationIgnored private nonisolated(unsafe) var observation: NSKeyValueObservation?

    private static var isRunningHostedUnitTests: Bool {
        guard let configPath = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"]
        else {
            return false
        }
        return !configPath.isEmpty
    }

    init(
        initialIsDarkMode: Bool? = nil,
        observeSystemChanges: Bool = !SystemAppearanceObserver.isRunningHostedUnitTests
    ) {
        self.isDarkMode = initialIsDarkMode ?? Self.resolveCurrentSystemIsDarkMode()

        if observeSystemChanges {
            self.observation = NSApplication.shared.observe(
                \.effectiveAppearance,
                options: [.new]
            ) { [weak self] _, _ in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.applySystemAppearance(isDarkMode: Self.resolveCurrentSystemIsDarkMode())
                }
            }
        }
    }

    deinit {
        observation?.invalidate()
    }

    static func resolveCurrentSystemIsDarkMode() -> Bool {
        if let app = NSApp {
            return app.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        }
        return UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark"
    }

    func applySystemAppearance(isDarkMode newValue: Bool) {
        guard newValue != isDarkMode else { return }
        isDarkMode = newValue
        onChange?(newValue)
    }

    func updateForTesting(isDarkMode newValue: Bool) {
        applySystemAppearance(isDarkMode: newValue)
    }
}
