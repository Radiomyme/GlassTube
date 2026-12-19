import Foundation
import GlassTubeCore

// MARK: - AppSymbol
//
// Single source of truth for SF Symbol names used across the app.
// Use these constants instead of raw strings in Image(systemName:) and Label(..., systemImage:).

public enum AppSymbol {
    // MARK: - Navigation tabs
    public static let home = "house.fill"
    public static let search = "magnifyingglass"
    public static let library = "square.stack.fill"
    public static let channel = "person.crop.circle.fill"
    public static let settings = "gearshape.fill"

    // MARK: - Navigation / chevrons
    public static let chevronLeft = "chevron.left"
    public static let chevronRight = "chevron.right"

    // MARK: - Playback controls
    public static let previousTrack = "backward.end.fill"
    public static let nextTrack = "forward.end.fill"
    public static let nextChapter = "forward.end.alt.fill"
    public static let thumbsUp = "hand.thumbsup"
    public static let thumbsUpFilled = "hand.thumbsup.fill"
    public static let thumbsDown = "hand.thumbsdown"

    // MARK: - Player menus (tvOS transport bar)
    public static let captions = "captions.bubble"
    public static let comments = "bubble.left.and.bubble.right"
    public static let audioLanguage = "globe"
    public static let quality = "film.stack"
    public static let stats = "chart.bar.xaxis"
    public static let more = "ellipsis.circle"
    public static let sleepTimer = "moon.zzz"
    public static let shuffle = "shuffle"

    // MARK: - Actions
    public static let checkmark = "checkmark"
    public static let xmark = "xmark"
    public static let watchLater = "clock.badge"
    public static let addToPlaylist = "rectangle.stack.badge.plus"
    public static let subscribe = "person.crop.circle.badge.plus"
    public static let unsubscribe = "person.crop.circle.badge.minus"
    public static let subscribed = "person.crop.circle.badge.checkmark"
    public static let audioOnly = "waveform.circle"
    public static let blockChannel = "person.slash"
    public static let moveToPlaylist = "arrow.right.circle"
    public static let addToQueue = "text.badge.plus"
    public static let playNext = "text.insert"
    public static let notInterested = "hand.raised"
    public static let follow = "bell"
    public static let unfollow = "bell.slash"
    /// A channel in this device's favorites (followed without an account), and one to add.
    public static let favorite = "star"
    public static let favorited = "star.fill"

    // MARK: - Status / info
    public static let warning = "exclamationmark.triangle.fill"
    public static let clock = "clock"
    /// A card's badge: saved to Watch Later in this app.
    public static let savedToWatchLater = "bookmark.fill"
    public static let views = "eye"
    public static let published = "calendar"
    public static let qrcode = "qrcode"
    public static let warningOutline = "exclamationmark.triangle"
    public static let sourceCode = "chevron.left.forwardslash.chevron.right"
    public static let deleteBackward = "delete.left"
    public static let playlistEmpty = "list.bullet.rectangle"

    // MARK: - People / account
    public static let personCircle = "person.crop.circle"
    public static let personRectangle = "person.crop.rectangle"
    public static let personCircleQuestion = "person.crop.circle.badge.questionmark"
    public static let personFill = "person.fill"

    // MARK: - Content
    public static let stackLayers = "square.stack"
    public static let queue = "list.number"
    public static let watchLaterPlaylist = "clock.fill"
    public static let likedPlaylist = "hand.thumbsup.fill"
    public static let followChannels = "person.badge.plus"
    public static let trash = "trash"
    public static let tvMediabox = "tv.and.mediabox"
    public static let tvPlay = "play.tv"

    // MARK: - tvOS Home
    public static let play = "play.fill"
    public static let seeAll = "square.grid.2x2"
    public static let filter = "line.3.horizontal.decrease"

    // MARK: - tvOS Settings categories
    public static let skipSegment = "forward.end.alt"
    public static let appearance = "paintbrush"
    public static let info = "info.circle"
    public static let playbackCheck = "stethoscope"
    public static let checkPassed = "checkmark.circle.fill"
    public static let checkFailed = "xmark.octagon.fill"
    public static let checkSkipped = "minus.circle"

    // MARK: - Player end screen
    public static let endScreenChoose = "arrow.left.arrow.right"

    // MARK: - iPhone
    public static let recentSearch = "clock.arrow.circlepath"
    public static let share = "square.and.arrow.up"
    public static let closePlayer = "chevron.down"
    public static let playbackSettings = "gearshape"
    public static let speed = "gauge.with.dots.needle.67percent"

    // MARK: - iPad player
    /// Out of the full window a keyboard's F opened.
    public static let exitFullScreen = "arrow.down.right.and.arrow.up.left"
    /// The Shorts player's buttons beside the Short, for a pointer.
    public static let previousShort = "chevron.up"
    public static let nextShort = "chevron.down"

    // MARK: - Recap and personalization
    public static let recap = "sparkles.rectangle.stack"
    /// Personalization settings, Apple Intelligence.
    public static let sparkles = "sparkles"
    /// Listening time (audio only or in the background).
    public static let listening = "headphones"

    /// A genre's symbol, in Recap's top genres and the taste list.
    public static func genre(_ genre: Genre) -> String {
        switch genre {
        case .music: "music.note"
        case .gaming: "gamecontroller"
        case .news: "newspaper"
        case .sports: "sportscourt"
        case .comedy: "theatermasks"
        case .entertainment: "sparkles.tv"
        case .film: "film"
        case .education: "graduationcap"
        case .science: "atom"
        case .tech: "desktopcomputer"
        case .howTo: "hammer"
        case .food: "fork.knife"
        case .travel: "airplane"
        case .podcasts: "mic"
        case .lifestyle: "leaf"
        case .kids: "teddybear"
        case .autos: "car"
        case .fitness: "figure.run"
        case .other: "tag"
        }
    }
}
