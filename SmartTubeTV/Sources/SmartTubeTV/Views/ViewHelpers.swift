import SmartTubeCore
import SwiftUI

// MARK: - ShortsPresentation
//
// Identifiable item for presenting ShortsPlayerView with fullScreenCover.

struct ShortsPresentation: Identifiable {
    let id = UUID()
    let videos: [Video]
    let startIndex: Int
}

// MARK: - PlayerPage
//
// The page the player shows over itself (More › Go to Channel, or an end card's playlist).

/// A page opened over the player: a channel, or a playlist from an end card.
enum PlayerPage: Identifiable, Hashable {
    case channel(id: String)
    case playlist(id: String, title: String)

    var id: String {
        switch self {
        case .channel(let id): "channel.\(id)"
        case .playlist(let id, _): "playlist.\(id)"
        }
    }
}

// MARK: - App language

extension Locale {
    /// The language the app's text is shown in, which may not be the device's: numbers next to
    /// that text are formatted to match it.
    static var appLanguage: Locale {
        Locale(identifier: Bundle.main.preferredLocalizations.first ?? "en")
    }
}

// MARK: - Shared layout constants

let videoGridRowSpacing: CGFloat = 40

// MARK: - Focused list rows

extension View {
    /// tvOS: a focused List or Form row grows past the list's edges, and a list that clips its
    /// content cuts the row's rounded ends off square. Use on every List and Form tvOS shows.
    func unclippedFocusedRows() -> some View {
        scrollClipDisabled()
    }
}

// MARK: - DownloadAlertItem

/// Alert payload for the result of a card's context-menu action (e.g. Watch Later).
struct DownloadAlertItem: Identifiable {
    let id = UUID()
    let title: String
    let message: String
}

// MARK: - AccessibilityID
//
// Accessibility identifiers used by the UI tests. New identifiers go here; older views still
// use string literals.

enum AccessibilityID {
    // MARK: tvOS Home
    static let homeFeed = "home.feed"
    static let homeFeatured = "home.featured"
    static let homeFeaturedPlay = "home.featured.play"
    static let homeRefreshing = "home.refreshing"
    static let settingsPageHeader = "settings.pageHeader"
    static let channelFilterPicker = "channel.filterPicker"
    static let channelSponsorBlockButton = "channel.sponsorBlockButton"
    static let channelSubscribeButton = "channel.subscribeButton"
    static func homeRowSeeAll(_ rowId: String) -> String { "home.row.\(rowId).seeAll" }
    static let homeSignInBanner = "home.signInBanner"
    static let homeRecapCapsule = "home.recapCapsule"
    static let homeRecommendedAge = "home.recommendedAge"
    static func homeRow(_ rowId: String) -> String { "home.row.\(rowId)" }
    static func homeFailedRow(_ rowKind: String) -> String { "home.failedRow.\(rowKind)" }
    static let notice = "app.notice"

    // MARK: Search
    static let searchResults = "search.results"
    static let searchFilterButton = "search.filterButton"

    // MARK: tvOS Settings
    static let settingsHomeRowsLink = "settings.homeRowsLink"
    static func settingsHomeRow(_ rowKind: String) -> String { "settings.homeRow.\(rowKind)" }
    static func settingsCategory(_ category: String) -> String { "settings.category.\(category)" }
    static let settingsRunPlaybackCheck = "settings.runPlaybackCheck"
    static func settingsPlaybackCheckFinding(_ title: String) -> String { "settings.playbackCheck.\(title)" }
    static let settingsRememberSpeedPerChannel = "settings.rememberSpeedPerChannel"
    static let settingsBlockedChannels = "settings.blockedChannels"
    static func settingsChannelRow(_ channelId: String) -> String { "settings.channelRow.\(channelId)" }
    static let personalizationToggle = "settings.personalizationToggle"
    static let personalizationErase = "settings.personalizationErase"

    // MARK: Recap
    static let libraryRecapCard = "library.recapCard"
    /// A Recap card, by its place in the row (0 is the first card).
    static func recapCard(_ index: Int) -> String { "recap.card.\(index)" }
    /// A period chip of the Recap page: "month" or "year".
    static func recapPeriodChip(_ name: String) -> String { "recap.chip.\(name)" }

    // MARK: Player
    static let playerEndScreen = "player.endScreen"
    static func playerEndCard(_ cardId: String) -> String { "player.endCard.\(cardId)" }
    static let settingsEndCards = "settings.endCards"

    // MARK: Cards
    static func videoCard(_ videoId: String) -> String { "video.card.\(videoId)" }
    static func shortsCard(_ videoId: String) -> String { "shorts.card.\(videoId)" }
    static func playlistCard(_ playlistId: String) -> String { "playlist.card.\(playlistId)" }
}
