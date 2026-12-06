import SwiftUI

/// Shared presentation values. System surfaces retain native appearance and contrast behavior.
enum CloserStyle {
    // The light variant keeps small action labels readable on a white list surface.
    static let accent = Color(nsColor: NSColor(name: "CloserAccent") { appearance in
        if appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua {
            return NSColor(srgbRed: 0.30, green: 0.80, blue: 0.82, alpha: 1)
        }
        return NSColor(srgbRed: 0, green: 0.39, blue: 0.42, alpha: 1)
    })
    static let canvas = Color(nsColor: .windowBackgroundColor)
    static let list = Color(nsColor: .textBackgroundColor)
    static let line = Color(nsColor: .separatorColor)
    static let inset: CGFloat = 24
    static let rowInset: CGFloat = 12
    static let showWidth: CGFloat = 58
    static let keepWidth: CGFloat = 86
    static let quitWidth: CGFloat = 58
    static let label = Font.system(size: 10, weight: .semibold)
}
