import SwiftUI
import UIKit

/// How the screens fit any window: an iPhone, an iPad in either orientation, or a window of any
/// size beside others. Everything goes by the width the view is given, not by the device.
enum AdaptiveLayout {
    /// The widest a page of text or settings gets: wider lines are hard to read.
    static let readableWidth: CGFloat = 720
    /// From this width, Home's billboard is a wide banner instead of a 16:9 picture.
    static let wideWidth: CGFloat = 700
    /// Space between the cards of a side-scrolling row.
    static let rowSpacing: CGFloat = 14

    /// How many columns of at least `minimum` points fit in `width`, at least one.
    static func columns(width: CGFloat, minimum: CGFloat, spacing: CGFloat) -> Int {
        guard width > 0, minimum > 0 else { return 1 }
        return max(1, Int((width + spacing) / (minimum + spacing)))
    }

    /// A card's width in a side-scrolling row `length` points wide: as many whole cards of at
    /// least `minimum` as fit, and part of the next one showing, which says the row scrolls.
    static func rowCardWidth(length: CGFloat, minimum: CGFloat, spacing: CGFloat = rowSpacing) -> CGFloat {
        let whole = CGFloat(columns(width: length, minimum: minimum, spacing: spacing))
        return max(1, (length - spacing * whole) / (whole + 0.45))
    }

    /// `count` equal columns for a `LazyVGrid`, their cards aligned on their tops.
    static func gridItems(_ count: Int, spacing: CGFloat) -> [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: spacing, alignment: .top), count: max(1, count))
    }
}

/// Words that name the device: "this iPhone", "this iPad".
enum DeviceWording {
    /// The iPad's wording on an iPad, the iPhone's on an iPhone.
    @MainActor static func text(iPhone: LocalizedStringKey, iPad: LocalizedStringKey) -> LocalizedStringKey {
        UIDevice.current.userInterfaceIdiom == .pad ? iPad : iPhone
    }
}

extension View {
    /// Keeps the content at most `maxWidth` wide, centred in a wider space.
    func readableWidth(_ maxWidth: CGFloat = AdaptiveLayout.readableWidth) -> some View {
        frame(maxWidth: maxWidth).frame(maxWidth: .infinity)
    }

    /// A card under the pointer (trackpad or mouse on iPad) gets a highlight of its own shape.
    func cardHoverEffect(cornerRadius: CGFloat = PhoneTheme.cornerRadius) -> some View {
        contentShape(.hoverEffect, .rect(cornerRadius: cornerRadius)).hoverEffect(.highlight)
    }

    /// Calls `action` with the view's width now and each time it changes.
    func onWidthChange(_ action: @escaping (CGFloat) -> Void) -> some View {
        onGeometryChange(for: CGFloat.self) {
            $0.size.width
        } action: {
            action($0)
        }
    }
}
