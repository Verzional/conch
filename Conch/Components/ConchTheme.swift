import SwiftUI

enum ConchTheme {
    static let canvas = Color(red: 17 / 255, green: 18 / 255, blue: 22 / 255)
    static let sidebar = Color(red: 22 / 255, green: 24 / 255, blue: 30 / 255)
    static let hairline = Color.white.opacity(0.07)
    static let hairlineElevated = Color.white.opacity(0.11)
    static let activeRow = Color.white.opacity(0.065)
    static let hoverRow = Color.white.opacity(0.035)

    static let textPrimary = Color.white.opacity(0.92)
    static let textSecondary = Color.white.opacity(0.62)
    static let textMuted = Color.white.opacity(0.38)

    static let errorRose = Color(red: 244 / 255, green: 63 / 255, blue: 94 / 255)
    static let diffGreen = Color(red: 74 / 255, green: 222 / 255, blue: 128 / 255).opacity(0.85)
    static let diffRed = Color(red: 248 / 255, green: 113 / 255, blue: 113 / 255).opacity(0.85)

    static let headerHeight: CGFloat = 32
    static let sidebarWidth: CGFloat = 224
    static let collapsedTabLeadingPadding: CGFloat = 120
    static let collapsedTabFullScreenLeadingPadding: CGFloat = 50
    static let tabMinWidth: CGFloat = 84
    static let tabMaxWidth: CGFloat = 170

    static let sidebarAnimation: Animation = .snappy(duration: 0.22, extraBounce: 0)
    static let tabAnimation: Animation = .snappy(duration: 0.16, extraBounce: 0)
}
