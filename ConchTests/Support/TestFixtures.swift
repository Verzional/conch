import Foundation

/// Shared test fixtures and deterministic async polling helpers for `ConchTests`.
enum TestFixtures {
    /// Creates an isolated temporary directory under the system temp folder.
    /// Callers are responsible for cleanup (or prefer `withTempDirectory`).
    static func makeTempDirectory(prefix: String = "conch-tests") throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Runs `body` with a freshly created temporary directory and deletes it on exit.
    static func withTempDirectory<T>(
        prefix: String = "conch-tests",
        _ body: (URL) throws -> T
    ) throws -> T {
        let dir = try makeTempDirectory(prefix: prefix)
        defer { try? FileManager.default.removeItem(at: dir) }
        return try body(dir)
    }

    /// Async overload of `withTempDirectory(prefix:_:)`, preserving caller actor isolation.
    static func withTempDirectory<T>(
        prefix: String = "conch-tests",
        isolation: isolated (any Actor)? = #isolation,
        _ body: (URL) async throws -> T
    ) async throws -> T {
        let dir = try makeTempDirectory(prefix: prefix)
        defer { try? FileManager.default.removeItem(at: dir) }
        return try await body(dir)
    }

    /// Creates an isolated `UserDefaults` suite along with its suite name for cleanup via
    /// `defaults.removePersistentDomain(forName: suiteName)`.
    static func makeIsolatedUserDefaults(
        prefix: String = "conch.tests"
    ) -> (defaults: UserDefaults, suiteName: String) {
        let suiteName = "\(prefix).\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName) ?? .standard
        defaults.removePersistentDomain(forName: suiteName)
        return (defaults, suiteName)
    }

    /// Runs `body` with an isolated `UserDefaults` suite and clears its domain on exit.
    static func withIsolatedUserDefaults<T>(
        prefix: String = "conch.tests",
        _ body: (UserDefaults) throws -> T
    ) throws -> T {
        let (defaults, suiteName) = makeIsolatedUserDefaults(prefix: prefix)
        defer { defaults.removePersistentDomain(forName: suiteName) }
        return try body(defaults)
    }

    /// Async overload of `withIsolatedUserDefaults(prefix:_:)`, preserving caller actor isolation.
    static func withIsolatedUserDefaults<T>(
        prefix: String = "conch.tests",
        isolation: isolated (any Actor)? = #isolation,
        _ body: (UserDefaults) async throws -> T
    ) async throws -> T {
        let (defaults, suiteName) = makeIsolatedUserDefaults(prefix: prefix)
        defer { defaults.removePersistentDomain(forName: suiteName) }
        return try await body(defaults)
    }

    /// Polls `condition` until it returns `true` or `timeout` elapses, avoiding blind settle sleeps.
    @discardableResult
    static func waitUntil(
        timeout: Duration = .seconds(3),
        pollInterval: Duration = .milliseconds(10),
        isolation: isolated (any Actor)? = #isolation,
        condition: () async throws -> Bool
    ) async throws -> Bool {
        let clock = ContinuousClock()
        let deadline = clock.now + timeout
        while true {
            if try await condition() {
                return true
            }
            if clock.now >= deadline {
                return false
            }
            try await Task.sleep(for: pollInterval)
        }
    }
}
