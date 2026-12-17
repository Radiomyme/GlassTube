import Foundation
import SmartTubeCore

// MARK: - Video display text
//
// YouTube answers in English (the clients send `hl=en`, and the parsers read that English), so
// the age and view count are written again here in the device's language.

extension Video {
    /// "36,1 M de vues" / "36.1M views", in the device's language. Empty without a count.
    public var localizedViewCount: String {
        guard let viewCount else { return "" }
        let count = viewCount.formatted(.number.notation(.compactName).precision(.fractionLength(0...1)))
        return String(localized: "\(count) views")
    }

    /// "il y a 6 jours" / "6 days ago": from the parsed date when there is one, else YouTube's
    /// own text ("Streamed" and the like taken off).
    public var localizedAge: String? {
        if let publishedAt, let label = VideoAge.label(publishedAt: publishedAt) { return label }
        guard let raw = publishedTimeText, !raw.isEmpty else { return nil }
        let cleaned = raw.replacingOccurrences(
            of: #"^(Streamed|Premiered|Started)\s+"#, with: "", options: .regularExpression
        ).trimmingCharacters(in: .whitespaces)
        return cleaned.isEmpty ? nil : cleaned
    }
}

extension Video {
    /// A list's ID for the video: a playlist can hold a video twice, and its position tells
    /// the two entries apart.
    public var gridID: String { "\(playlistIndex ?? -1)-\(id)" }
}
