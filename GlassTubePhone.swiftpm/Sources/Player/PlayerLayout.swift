import SwiftUI

/// Where the player's parts go in a window of `size`: worked out from the window and its size
/// classes, never from the device, so a Stage Manager or Split View window that changes size
/// lays out again.
struct PlayerLayout {
    /// The window, safe areas included.
    let size: CGSize
    /// The video fills the window (iPhone in landscape, or F on a keyboard).
    let isFullScreen: Bool
    /// A regular-width window (iPad, or a wide iPhone in landscape).
    let isRegular: Bool

    /// Up Next's column beside the video, as in YouTube for iPad.
    static let sideColumnWidth: CGFloat = 380
    /// The narrowest the video's column may get with the side column next to it.
    static let minimumPrimaryWidth: CGFloat = 560
    /// Room around the video when it is a card (wide windows).
    static let videoInset: CGFloat = 20
    static let videoCornerRadius: CGFloat = 16

    /// The video, its details and the actions on the left, Up Next on the right: a wide window
    /// only. In a tall or narrow one the column would shrink the video, so everything stacks.
    var hasSideColumn: Bool {
        !isFullScreen && isRegular && size.width > size.height
            && size.width - Self.sideColumnWidth >= Self.minimumPrimaryWidth
    }

    /// Comments where there is room for them next to the video: Up Next's column in a wide
    /// window, under the video in a tall regular one. A sheet otherwise, as on iPhone.
    var commentsPlacement: CommentsPlacement {
        if hasSideColumn { return .side }
        if isRegular, !isFullScreen { return .below }
        return .sheet
    }

    /// The column the video sits in.
    var primaryWidth: CGFloat { hasSideColumn ? size.width - Self.sideColumnWidth : size.width }

    /// The video's inset: a rounded card in a wide window, edge to edge otherwise.
    var videoPadding: CGFloat { hasSideColumn ? Self.videoInset : 0 }

    var videoCornerRadius: CGFloat { hasSideColumn ? Self.videoCornerRadius : 0 }

    /// 16:9 across its column, but never more than about two thirds of the window's height: a
    /// short wide window keeps room for the title and actions.
    var videoSize: CGSize {
        if isFullScreen { return size }
        let width = primaryWidth - 2 * videoPadding
        let height = width * 9 / 16
        guard isRegular else { return CGSize(width: width, height: height) }
        let maxHeight = (size.height * 0.62).rounded()
        return height > maxHeight
            ? CGSize(width: maxHeight * 16 / 9, height: maxHeight) : CGSize(width: width, height: height)
    }
}

/// Where the comments open.
enum CommentsPlacement {
    /// In Up Next's column, beside the video.
    case side
    /// In place of the details, under the video.
    case below
    /// A sheet over the player.
    case sheet
}
