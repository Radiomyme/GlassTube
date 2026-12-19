import Foundation

// MARK: - GenreLiterals
//
// The genre raw values as a literal list: the on-device model's genre guide
// (`FoundationModelsTasteIntelligence`) must offer exactly `Genre.allCases`. Built on every
// platform so `GenreRawValuesTests` (run on tvOS) catches a genre added to Core but not here.

enum GenreLiterals {
    /// `Genre.allCases.map(\.rawValue)`, in order.
    static let all = [
        "music", "gaming", "news", "sports", "comedy", "entertainment", "film", "education", "science", "tech",
        "howTo", "food", "travel", "podcasts", "lifestyle", "kids", "autos", "fitness", "other",
    ]
}
