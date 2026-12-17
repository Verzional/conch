@testable import Conch

extension FirstRunDefaults {
    /// Deterministic "nothing installed" probe so tests never depend on host editors or agent CLIs.
    static let none = FirstRunDefaults(externalEditor: "", detectedAgentCLI: nil)
}
