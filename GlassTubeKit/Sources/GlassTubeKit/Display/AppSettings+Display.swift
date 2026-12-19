import GlassTubeCore
import SwiftUI
import UIKit

extension Color {
    /// GlassTube's warm red, the accent of both apps.
    public static let glassTubeRed = Color(red: 0.949, green: 0.290, blue: 0.235)
}

extension AppSettings.ThemeName {
    /// The color scheme to force, or nil to follow the system.
    public var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .dark: return .dark
        case .light: return .light
        }
    }
}

// MARK: - Accent color

extension AppSettings.AccentColorChoice {
    /// `nil` falls back to the `AccentColor` asset.
    public var color: Color? {
        switch self {
        case .system: return nil
        case .red: return .glassTubeRed
        case .orange: return .orange
        case .yellow: return .yellow
        case .green: return .green
        case .mint: return .mint
        case .teal: return .teal
        case .blue: return .blue
        case .indigo: return .indigo
        case .purple: return .purple
        case .pink: return .pink
        }
    }

    public var displayName: String {
        switch self {
        case .system: return String(localized: "Default")
        case .red: return String(localized: "Red")
        case .orange: return String(localized: "Orange")
        case .yellow: return String(localized: "Yellow")
        case .green: return String(localized: "Green")
        case .mint: return String(localized: "Mint")
        case .teal: return String(localized: "Teal")
        case .blue: return String(localized: "Blue")
        case .indigo: return String(localized: "Indigo")
        case .purple: return String(localized: "Purple")
        case .pink: return String(localized: "Pink")
        }
    }

    /// Pre-tinted, because Picker menus re-tint template images with the current accent. A drawn
    /// dot, not the SF Symbol: tvOS pickers draw a symbol in the label colour (black when
    /// focused) whatever its rendering mode.
    public var swatch: Image {
        let tint = color.map { UIColor($0) } ?? UIColor(named: "AccentColor") ?? .systemBlue
        let dot = UIGraphicsImageRenderer(size: CGSize(width: 24, height: 24)).image { _ in
            tint.setFill()
            UIBezierPath(ovalIn: CGRect(x: 0, y: 0, width: 24, height: 24)).fill()
        }
        return Image(uiImage: dot.withRenderingMode(.alwaysOriginal)).renderingMode(.original)
    }
}
