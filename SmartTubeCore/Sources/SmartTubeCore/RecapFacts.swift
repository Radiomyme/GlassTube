import Foundation

// MARK: - RecapFacts
//
// The facts a Recap text may use, as "label: value" lines for the on-device model's prompt, plus
// what the written text is checked against: every number in the facts' values. The labels are
// English (only the model reads them) and hold no digits, so a rank never lets an invented "3
// videos" through; values are formatted in the user's locale, as the Recap shows them.

public struct RecapFacts: Sendable, Equatable {
    /// How many top channels and genres the facts list.
    static let topCount = 3
    /// A channel name in the facts is cut to this many characters.
    static let nameLimit = 60

    /// "label: value", most important first (the prompt drops lines from the end).
    public var lines: [String]
    /// Every digit run in the values of `lines` (after the first ": "), without leading zeros: a
    /// written text may use only these. Labels don't count, so a digit in one is never allowed.
    public var allowedNumbers: Set<String>
    /// The top channels' names, as the facts give them.
    public var channelNames: [String]

    public init(lines: [String], channelNames: [String] = []) {
        self.lines = lines
        self.channelNames = channelNames
        allowedNumbers = Set(lines.map(Self.value(of:)).flatMap(Self.numbers(in:)))
    }

    /// The facts of `stats`, with durations, hours and percentages formatted for `locale`.
    public static func make(stats: RecapStats, locale: Locale) -> RecapFacts {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = locale
        let channels = stats.topChannels.prefix(topCount).filter { !$0.title.isEmpty }
        let names = channels.map { RecapTextGuard.clamp($0.title, to: nameLimit) }
        var lines: [String] = []
        switch stats.period {
        case .month: lines.append("Period: the month of \(stats.period.title(calendar: calendar))")
        case .year: lines.append("Period: the year \(stats.period.title(calendar: calendar)) so far")
        }
        lines.append("Total time: \(duration(stats.totalSeconds, locale: locale))")
        lines.append("Watching: \(duration(stats.watchSeconds, locale: locale))")
        if stats.listenSeconds > 0 {
            lines.append("Listening with the screen off: \(duration(stats.listenSeconds, locale: locale))")
        }
        if stats.shortsSeconds > 0 { lines.append("Shorts: \(duration(stats.shortsSeconds, locale: locale))") }
        lines.append("Persona: \(stats.persona.displayName)")
        if !channels.isEmpty {
            let listed = zip(channels, names).map { channel, name in
                "\(name) (\(duration(channel.seconds, locale: locale)))"
            }
            lines.append("Top channels, most watched first: " + listed.joined(separator: "; "))
        }
        let genres = stats.topGenres.filter { $0.genre != .other }.prefix(topCount)
        if !genres.isEmpty {
            let listed = genres.map { "\($0.genre.displayName) (\(percent($0.share)))" }
            lines.append("Top genres, most watched first: " + listed.joined(separator: "; "))
        }
        if let hour = stats.peakHour { lines.append("Most active hour: \(formattedHour(hour, locale: locale))") }
        if stats.longestStreak >= 2 { lines.append("Longest streak: \(stats.longestStreak) days in a row") }
        if let change = stats.change {
            let sign = change >= 0 ? "+" : "-"
            lines.append("Change vs last month: \(sign)\(percent(abs(change)))")
        }
        lines.append("Videos played: \(stats.plays)")
        lines.append("Channels watched: \(stats.channelCount)")
        return RecapFacts(lines: lines, channelNames: names)
    }

    // MARK: Formatting

    /// "3 hr, 5 min" / "3 h et 5 min": hours and minutes, abbreviated, in `locale`.
    public static func duration(_ seconds: Int, locale: Locale) -> String {
        Duration.seconds(max(seconds, 0))
            .formatted(.units(allowed: [.hours, .minutes], width: .abbreviated).locale(locale))
    }

    /// "10 PM" / "22 h": an hour of the day in `locale`.
    public static func formattedHour(_ hour: Int, locale: Locale) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        let parts = DateComponents(year: 2026, month: 1, day: 1, hour: min(max(hour, 0), 23))
        guard let date = calendar.date(from: parts) else { return String(hour) }
        let style = Date.FormatStyle(
            date: .omitted, time: .omitted, locale: locale, calendar: calendar, timeZone: calendar.timeZone)
        return date.formatted(style.hour())
    }

    /// "45%": a share (0…1) as a whole percentage.
    static func percent(_ share: Double) -> String {
        "\(Int((share * 100).rounded()))%"
    }

    /// The part of a "label: value" line after its first ": " (the whole line when it has none).
    static func value(of line: String) -> Substring {
        guard let separator = line.range(of: ": ") else { return line[...] }
        return line[separator.upperBound...]
    }

    /// The digit runs of `text` without their leading zeros ("08:05" → "8", "5").
    static func numbers(in text: some StringProtocol) -> [String] {
        var runs: [String] = []
        var current = ""
        for character in text {
            if character.isWholeNumber {
                current.append(character)
            } else if !current.isEmpty {
                runs.append(current)
                current = ""
            }
        }
        if !current.isEmpty { runs.append(current) }
        return runs.map { run in
            let trimmed = run.drop { $0 == "0" }
            return trimmed.isEmpty ? "0" : String(trimmed)
        }
    }
}

// MARK: - RecapPromptBuilder

/// The facts part of the on-device model's prompt (its instructions are set by the adapter).
public enum RecapPromptBuilder {
    /// The longest prompt, in characters: the model's context is small.
    public static let maximumLength = 1_200

    /// The facts as a bulleted list under one line naming the language. Lines are dropped from the
    /// end (the least important) until the prompt fits in `maximumLength`.
    public static func prompt(facts: RecapFacts, languageName: String) -> String {
        let header = "Write the recap in \(languageName), using only these facts:"
        var lines = facts.lines
        var text = render(header, lines)
        while text.count > maximumLength, !lines.isEmpty {
            lines.removeLast()
            text = render(header, lines)
        }
        return String(text.prefix(maximumLength))
    }

    private static func render(_ header: String, _ lines: [String]) -> String {
        ([header] + lines.map { "- " + $0 }).joined(separator: "\n")
    }
}

// MARK: - RecapTextGuard

/// Checks a written Recap text before it is shown: no empty headline or summary, no number that
/// isn't in the facts (the model must not invent figures), and every part cut to its length.
public enum RecapTextGuard {
    /// Quotes a model may wrap its answer in.
    private static let quotes: Set<Character> = ["\"", "“", "”", "«", "»", "'"]

    /// The text, tidied and cut to length; nil when it is empty or uses a number absent from `facts`.
    public static func validate(_ text: RecapText, facts: RecapFacts) -> RecapText? {
        let headline = tidy(text.headline)
        let summary = tidy(text.summary)
        let persona = text.persona.map(tidy) ?? ""
        guard !headline.isEmpty, !summary.isEmpty else { return nil }
        let numbers = [headline, persona, summary].flatMap(RecapFacts.numbers(in:))
        guard numbers.allSatisfy(facts.allowedNumbers.contains) else { return nil }
        let clampedPersona = clamp(persona, to: RecapText.personaLimit)
        return RecapText(
            headline: clamp(headline, to: RecapText.headlineLimit),
            persona: clampedPersona.isEmpty ? nil : clampedPersona,
            summary: clamp(summary, to: RecapText.summaryLimit),
            source: text.source)
    }

    /// `text` trimmed and cut to `limit` characters: at the end of a sentence when one ends in
    /// the second half, else at a word with an ellipsis.
    public static func clamp(_ text: String, to limit: Int) -> String {
        let text = tidy(text)
        guard text.count > limit else { return text }
        guard limit > 1 else { return String(text.prefix(max(limit, 0))) }
        let head = text.prefix(limit)
        if let end = head.lastIndex(where: { ".!?。".contains($0) }),
            head.distance(from: head.startIndex, to: end) >= limit / 2
        {
            return String(head[...end])
        }
        let cut = text.prefix(limit - 1)
        if let space = cut.lastIndex(where: \.isWhitespace), cut.distance(from: cut.startIndex, to: space) >= limit / 2
        {
            return cut[..<space].trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters)) + "…"
        }
        return String(cut) + "…"
    }

    /// One line, without surrounding spaces or quotes.
    private static func tidy(_ text: String) -> String {
        var line = text.split(whereSeparator: \.isNewline).joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
        while let first = line.first, let last = line.last, line.count >= 2, quotes.contains(first),
            quotes.contains(last)
        {
            line = String(line.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
        }
        return line
    }
}
