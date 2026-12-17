import SwiftUI

/// GlassTube's colors on iPhone, the same as on Apple TV.
enum PhoneTheme {
    /// Brand red, for progress bars and LIVE badges. Controls use `.tint` instead: it follows
    /// Settings › Interface › Accent Color.
    static let accent = Color.glassTubeRed
    static let cornerRadius: CGFloat = 12
}
