import SwiftUI

// MARK: - GlassTubeTheme
//
// GlassTube's look, close to Popcorn Time on Apple TV: near-black pages under the artwork,
// white type, Liquid Glass controls, and one warm red kept for small accents (the progress,
// the "New" pills, the selected chip). Sizes are for a 1920×1080 screen.

enum GlassTubeTheme {
    /// The warm red accent.
    static let accent = Color(red: 0.949, green: 0.290, blue: 0.235)
    static let warning = Color(red: 1.0, green: 0.78, blue: 0.24)
    /// Behind every page.
    static let background = Color(red: 0.035, green: 0.035, blue: 0.045)

    static let primaryText = Color.white
    static let secondaryText = Color.white.opacity(0.72)
    static let tertiaryText = Color.white.opacity(0.55)

    /// The pages' side margin.
    static let sideInset: CGFloat = 80
    static let cardCorner: CGFloat = 20

    enum Font {
        static let heroTitle = SwiftUI.Font.system(size: 70, weight: .heavy)
        static let sectionTitle = SwiftUI.Font.system(size: 38, weight: .bold)
        static let body = SwiftUI.Font.system(size: 29, weight: .regular)
        static let bodyEmphasis = SwiftUI.Font.system(size: 29, weight: .semibold)
        static let metadata = SwiftUI.Font.system(size: 28, weight: .medium)
        static let pill = SwiftUI.Font.system(size: 20, weight: .bold)
    }
}

// MARK: - Pills

/// A small label on artwork or over the hero: "NEW", "LIVE", "4K".
struct GlassTubePill: View {
    let text: String
    var systemImage: String?
    /// Red (new, live) instead of glass.
    var emphasized = false

    var body: some View {
        HStack(spacing: 6) {
            if let systemImage { Image(systemName: systemImage) }
            Text(text).textCase(.uppercase)
        }
        .font(GlassTubeTheme.Font.pill)
        .tracking(0.6)
        .foregroundStyle(.white)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background {
            if emphasized {
                RoundedRectangle(cornerRadius: 8).fill(GlassTubeTheme.accent)
            } else {
                RoundedRectangle(cornerRadius: 8).fill(.black.opacity(0.35))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.white.opacity(0.55), lineWidth: 1.5))
            }
        }
    }
}

// MARK: - Main button

/// The screen's main button (Play): glass at rest like its neighbours, solid white with black
/// type once focused, as everywhere on Apple TV.
struct GlassTubePrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        PrimaryLabel(configuration: configuration)
    }

    private struct PrimaryLabel: View {
        let configuration: ButtonStyleConfiguration
        @Environment(\.isFocused) private var isFocused

        var body: some View {
            configuration.label
                .padding(.horizontal, 36)
                .padding(.vertical, 18)
                .foregroundStyle(isFocused ? Color.black : Color.white)
                .background {
                    if isFocused {
                        Capsule().fill(.white)
                    } else {
                        Capsule().fill(.clear).glassEffect(.regular, in: Capsule())
                    }
                }
                .scaleEffect(configuration.isPressed ? 0.96 : (isFocused ? 1.08 : 1))
                .shadow(color: .black.opacity(isFocused ? 0.35 : 0), radius: 18, y: 10)
                .animation(.easeOut(duration: 0.18), value: isFocused)
                .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
        }
    }
}

// MARK: - Selected chip

/// A selected chip (Library's sections, filters): solid white with black type, a little larger
/// once focused.
struct GlassTubeSelectedChipStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        ChipLabel(configuration: configuration)
    }

    private struct ChipLabel: View {
        let configuration: ButtonStyleConfiguration
        @Environment(\.isFocused) private var isFocused

        var body: some View {
            configuration.label
                .padding(.horizontal, 30)
                .padding(.vertical, 16)
                .foregroundStyle(Color.black)
                .background(Capsule().fill(.white))
                .scaleEffect(configuration.isPressed ? 0.96 : (isFocused ? 1.08 : 1))
                .shadow(color: .black.opacity(isFocused ? 0.35 : 0), radius: 16, y: 8)
                .animation(.easeOut(duration: 0.18), value: isFocused)
        }
    }
}

// MARK: - "New"

extension String {
    /// A YouTube "published" text that says hours, minutes or "1 day" ago, in English or French.
    var isRecentPublishedText: Bool {
        let text = lowercased()
        let recent = ["second", "minute", "hour", "1 day ago", "seconde", "heure", "il y a 1 jour"]
        return recent.contains { text.contains($0) }
    }
}
