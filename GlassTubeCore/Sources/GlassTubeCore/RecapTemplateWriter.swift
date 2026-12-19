import Foundation

// MARK: - RecapTemplateWriter
//
// The Recap text without a language model: a headline for the persona and a summary of a few
// sentences, all from the string catalog. Deterministic: the same stats always give the same text,
// and the headline variant depends only on the period, so it doesn't change between visits.

public enum RecapTemplateWriter {
    /// Listening gets its own sentence from this share of the total.
    static let listeningShare = 0.2
    /// The streak gets its own sentence from this many days.
    static let streakDays = 3
    /// A channel name in a headline is cut to this many characters, so the headline fits.
    static let headlineNameLimit = 30

    /// The Recap text of `stats`, with durations formatted for `locale`.
    public static func write(_ stats: RecapStats, locale: Locale = .autoupdatingCurrent) -> RecapText {
        let variants = headlines(for: stats)
        let headline = variants.isEmpty ? "" : variants[stableHash(stats.period.key) % variants.count]
        return RecapText(
            headline: RecapTextGuard.clamp(headline, to: RecapText.headlineLimit),
            persona: RecapTextGuard.clamp(stats.persona.displayName, to: RecapText.personaLimit),
            summary: summary(for: stats, locale: locale),
            source: .template)
    }

    /// The headline variants of the stats' persona.
    static func headlines(for stats: RecapStats) -> [String] {
        switch stats.persona {
        case .nightOwl:
            let first =
                switch stats.period {
                case .month: String(localized: "A month of late nights")
                case .year: String(localized: "A year of late nights")
                }
            return [first, String(localized: "Lights low, videos on")]
        case .listener:
            return [String(localized: "Sound on, screen off"), String(localized: "All ears")]
        case .genreFan(let genre):
            let name = genre.displayName
            return [String(localized: "\(name) all the way"), String(localized: "Deep into \(name)")]
        case .loyal(let channel):
            let name = RecapTextGuard.clamp(channel, to: headlineNameLimit)
            return [String(localized: "\(name) was your go-to channel"), String(localized: "Always back to \(name)")]
        case .explorer:
            let count = stats.channelCount
            return [
                String(localized: "Explorer of \(count) channels"), String(localized: "\(count) channels and counting"),
            ]
        case .shortsSurfer:
            return [String(localized: "Quick and curious"), String(localized: "One more Short")]
        case .balanced:
            return [String(localized: "A bit of everything"), String(localized: "Something for every mood")]
        }
    }

    /// The total, then the top channel, the top genre, listening (from 20 % of the total) and the
    /// streak (from 3 days), as long as they fit in `RecapText.summaryLimit`.
    static func summary(for stats: RecapStats, locale: Locale) -> String {
        var sentences = [
            String(localized: "You spent \(RecapFacts.duration(stats.totalSeconds, locale: locale)) on GlassTube.")
        ]
        if let channel = stats.topChannels.first, !channel.title.isEmpty {
            let time = RecapFacts.duration(channel.seconds, locale: locale)
            sentences.append(String(localized: "\(channel.title) led the way with \(time)."))
        }
        if let genre = stats.topGenres.first(where: { $0.genre != .other }) {
            let percent = Int((genre.share * 100).rounded())
            sentences.append(String(localized: "Your favourite genre was \(genre.genre.displayName) (\(percent)%)."))
        }
        if stats.totalSeconds > 0, Double(stats.listenSeconds) >= listeningShare * Double(stats.totalSeconds) {
            let time = RecapFacts.duration(stats.listenSeconds, locale: locale)
            sentences.append(String(localized: "You listened for \(time), often with the screen off."))
        }
        if stats.longestStreak >= streakDays {
            let days = stats.longestStreak
            sentences.append(
                String(AttributedString(localized: "Your longest streak: ^[\(days) day](inflect: true).").characters))
        }
        var summary = ""
        for sentence in sentences {
            let next = summary.isEmpty ? sentence : summary + " " + sentence
            if next.count > RecapText.summaryLimit { break }
            summary = next
        }
        return summary.isEmpty ? RecapTextGuard.clamp(sentences[0], to: RecapText.summaryLimit) : summary
    }

    /// A hash that is the same on every launch (`hashValue` is seeded per process): the sum of the
    /// UTF-8 bytes.
    static func stableHash(_ string: String) -> Int {
        string.utf8.reduce(0) { $0 + Int($1) }
    }
}
