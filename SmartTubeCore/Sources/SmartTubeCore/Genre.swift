import Foundation

// MARK: - Genre
//
// The genres the local taste profile and Recap use. A channel gets one (ChannelGenreStore),
// guessed on the device from YouTube's category, the video's keywords and titles
// (GenreClassifier), or by Apple Intelligence on the iPhone. The raw values are stored and
// listed in the on-device model's prompt: never rename one.

public enum Genre: String, CaseIterable, Codable, Sendable {
    case music, gaming, news, sports, comedy, entertainment, film, education, science, tech
    case howTo, food, travel, podcasts, lifestyle, kids, autos, fitness, other

    /// The genre of YouTube's `microformat` category, when it is specific enough; nil for the
    /// vague ones ("People & Blogs", "Nonprofits & Activism") and unknown ones. Requests send
    /// `hl=en`, so the category is the English name.
    public init?(youTubeCategory: String) {
        switch youTubeCategory {
        case "Music": self = .music
        case "Gaming": self = .gaming
        case "News & Politics": self = .news
        case "Sports": self = .sports
        case "Comedy": self = .comedy
        case "Entertainment": self = .entertainment
        case "Film & Animation": self = .film
        case "Education": self = .education
        case "Science & Technology": self = .tech
        case "Howto & Style": self = .howTo
        case "Travel & Events": self = .travel
        case "Autos & Vehicles": self = .autos
        case "Pets & Animals": self = .lifestyle
        default: return nil
        }
    }

    /// How sure a category-based guess is. Entertainment is YouTube's catch-all, so the
    /// keyword rules may override it.
    public var categoryConfidence: Double {
        self == .entertainment ? 0.5 : 0.9
    }

    /// The localized name, e.g. "Music" / "Musique".
    public var displayName: String {
        switch self {
        case .music: String(localized: "Music")
        case .gaming: String(localized: "Gaming")
        case .news: String(localized: "News")
        case .sports: String(localized: "Sports")
        case .comedy: String(localized: "Comedy")
        case .entertainment: String(localized: "Entertainment")
        case .film: String(localized: "Film & Animation")
        case .education: String(localized: "Education")
        case .science: String(localized: "Science")
        case .tech: String(localized: "Tech")
        case .howTo: String(localized: "How-To & DIY")
        case .food: String(localized: "Food")
        case .travel: String(localized: "Travel")
        case .podcasts: String(localized: "Podcasts & Talk")
        case .lifestyle: String(localized: "Lifestyle")
        case .kids: String(localized: "Kids")
        case .autos: String(localized: "Cars")
        case .fitness: String(localized: "Fitness")
        case .other: String(localized: "Other")
        }
    }
}

// MARK: - GenreSource

/// Where a genre came from, weakest first: a stronger source replaces a weaker one.
public enum GenreSource: Int, Codable, Sendable, Comparable {
    case rules = 0
    case ai = 1
    case category = 2

    public static func < (lhs: GenreSource, rhs: GenreSource) -> Bool { lhs.rawValue < rhs.rawValue }
}

// MARK: - GenreGuess

/// One video's genre guess.
public struct GenreGuess: Sendable, Equatable {
    public var genre: Genre
    /// 0…1.
    public var confidence: Double
    public var source: GenreSource

    public init(genre: Genre, confidence: Double, source: GenreSource) {
        self.genre = genre
        self.confidence = confidence
        self.source = source
    }
}
