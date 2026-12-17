import SwiftUI

// MARK: - Action button styles
//
// One definition for the buttons of empty states, sign-in and headers. On tvOS they are
// Liquid Glass, which brings the system focus treatment (focused glass lights up and
// lifts).

extension View {
    /// The main action of a screen or empty state (Sign In, Retry, Refresh, Search): glass at
    /// rest, solid white once focused.
    @ViewBuilder func primaryActionButtonStyle() -> some View {
        buttonStyle(GlassTubePrimaryButtonStyle())
    }

    /// A secondary action next to content (Follow, Cancel).
    @ViewBuilder func secondaryActionButtonStyle() -> some View {
        buttonStyle(.glass)
    }
}

// MARK: - TVChipButtonStyle
//
// The one definition of a chip-bar chip on tvOS: glass, with the selected chip in the
// prominent (tinted) glass, so focused and selected look different in both themes.

struct TVChipButtonStyle: PrimitiveButtonStyle {
    let isSelected: Bool
    @Environment(SettingsStore.self) private var store

    func makeBody(configuration: Configuration) -> some View {
        // `GlassButtonStyle(_ glass:)` (one style with a tint) needs tvOS 26.1.
        if isSelected {
            // The selected chip is solid white, like the selected tab of the tab bar.
            Button(configuration).buttonStyle(GlassTubeSelectedChipStyle())
        } else {
            Button(configuration).buttonStyle(.glass)
        }
    }
}

extension PrimitiveButtonStyle where Self == TVChipButtonStyle {
    static func tvChip(isSelected: Bool) -> TVChipButtonStyle { TVChipButtonStyle(isSelected: isSelected) }
}
