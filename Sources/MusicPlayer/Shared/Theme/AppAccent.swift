import SwiftUI

/// The app accent: indigo in light appearance, lavender on dark surfaces such as Now Playing.
enum AppAccent {
    static let light = Color(red: 84.0 / 255, green: 80.0 / 255, blue: 120.0 / 255)
    static let dark = Color(red: 201.0 / 255, green: 198.0 / 255, blue: 241.0 / 255)

    static func color(for scheme: ColorScheme) -> Color {
        scheme == .dark ? dark : light
    }
}
