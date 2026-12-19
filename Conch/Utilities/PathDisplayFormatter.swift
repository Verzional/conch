import Foundation

/// Pure path display formatting helpers shared across workspaces and terminal views.
nonisolated enum PathDisplayFormatter {
    static func abbreviatedPath(_ path: String, homePath: String) -> String {
        var home = homePath
        while home.count > 1, home.hasSuffix("/") { home.removeLast() }
        guard !home.isEmpty, home != "/" else { return path }
        if path == home { return "~" }
        if path.hasPrefix(home + "/") { return "~" + path.dropFirst(home.count) }
        return path
    }
}
