import Foundation

// MARK: - TasteIntelligence
//
// What writes the local profile's texts and refines its genres. On the iPhone, Kit's adapter uses
// Apple Intelligence's on-device model; everywhere else (always on Apple TV) the templates and
// keyword rules do. Everything runs on the device: nothing here is sent anywhere.

/// The written part of a Recap: a headline, a persona nickname and a short summary.
public struct RecapText: Codable, Sendable, Equatable {
    public enum Source: String, Codable, Sendable {
        case template
        case appleIntelligence
    }

    /// The longest headline shown.
    public static let headlineLimit = 60
    /// The longest persona nickname shown.
    public static let personaLimit = 40
    /// The longest summary shown.
    public static let summaryLimit = 300

    /// At most `headlineLimit` characters.
    public var headline: String
    /// At most `personaLimit` characters.
    public var persona: String?
    /// At most `summaryLimit` characters.
    public var summary: String
    public var source: Source

    public init(headline: String, persona: String?, summary: String, source: Source) {
        self.headline = headline
        self.persona = persona
        self.summary = summary
        self.source = source
    }
}

/// One "Because you watch <channel>" row to describe: its row id, the channel and up to 5 of the
/// row's video titles.
public struct BecauseQuery: Sendable, Equatable {
    /// How many candidate titles a query carries at most.
    public static let titleLimit = 5
    /// The longest line shown under a row.
    public static let lineLimit = 70

    public var rowID: String
    public var channelTitle: String
    /// At most `titleLimit`.
    public var candidateTitles: [String]

    public init(rowID: String, channelTitle: String, candidateTitles: [String]) {
        self.rowID = rowID
        self.channelTitle = channelTitle
        self.candidateTitles = Array(candidateTitles.prefix(Self.titleLimit))
    }
}

public protocol TasteIntelligence: Sendable {
    /// A genre per channel key, for channels the rules weren't sure about; `[:]` = no opinion.
    func classifyChannels(_ items: [ChannelSample]) async -> [String: Genre]
    /// The Recap's text from its stats and facts, in `locale`'s language; nil when it can't write one.
    func recapText(_ stats: RecapStats, facts: RecapFacts, locale: Locale) async -> RecapText?
    /// A short line per `BecauseQuery.rowID`; `[:]` when it can't write them.
    func becauseLines(_ queries: [BecauseQuery], locale: Locale) async -> [String: String]
}

// MARK: - TemplateTasteIntelligence

/// The intelligence that needs no model: no genre opinion, no row lines, and the Recap text from
/// `RecapTemplateWriter`. Apple TV always uses it.
public struct TemplateTasteIntelligence: TasteIntelligence {
    public init() {}

    // Synchronous: nothing to wait for (a synchronous method meets an async requirement).
    public func classifyChannels(_ items: [ChannelSample]) -> [String: Genre] { [:] }

    public func recapText(_ stats: RecapStats, facts: RecapFacts, locale: Locale) -> RecapText? {
        RecapTemplateWriter.write(stats, locale: locale)
    }

    public func becauseLines(_ queries: [BecauseQuery], locale: Locale) -> [String: String] { [:] }
}

// MARK: - FallbackTasteIntelligence

/// Asks `primary` (the on-device model) and checks its answers: a Recap text that `RecapTextGuard`
/// rejects, or none at all, gives the template instead; genres and lines for ids that weren't
/// asked for are dropped.
public struct FallbackTasteIntelligence: TasteIntelligence {
    private let primary: any TasteIntelligence
    private let fallback: TemplateTasteIntelligence

    public init(primary: any TasteIntelligence, fallback: TemplateTasteIntelligence = .init()) {
        self.primary = primary
        self.fallback = fallback
    }

    public func classifyChannels(_ items: [ChannelSample]) async -> [String: Genre] {
        guard !items.isEmpty else { return [:] }
        let asked = Set(items.map(\.key))
        return await primary.classifyChannels(items).filter { asked.contains($0.key) }
    }

    public func recapText(_ stats: RecapStats, facts: RecapFacts, locale: Locale) async -> RecapText? {
        if let written = await primary.recapText(stats, facts: facts, locale: locale),
            let checked = RecapTextGuard.validate(written, facts: facts)
        {
            return checked
        }
        return fallback.recapText(stats, facts: facts, locale: locale)
    }

    public func becauseLines(_ queries: [BecauseQuery], locale: Locale) async -> [String: String] {
        guard !queries.isEmpty else { return [:] }
        let asked = Set(queries.map(\.rowID))
        var lines: [String: String] = [:]
        for (rowID, line) in await primary.becauseLines(queries, locale: locale) where asked.contains(rowID) {
            let clamped = RecapTextGuard.clamp(line, to: BecauseQuery.lineLimit)
            if !clamped.isEmpty { lines[rowID] = clamped }
        }
        return lines
    }
}

// MARK: - IntelligenceStatus

/// Whether the on-device model writes the texts, and if not, why.
public enum IntelligenceStatus: Sendable, Equatable {
    case available
    /// "Use Apple Intelligence" is off in the app.
    case turnedOff
    case deviceNotEligible
    case appleIntelligenceNotEnabled
    case modelNotReady
    case unsupportedLanguage
    /// Apple TV: no on-device model.
    case unavailableOnThisDevice

    /// The status line under the setting.
    public var displayText: String {
        switch self {
        case .available: String(localized: "Texts are written on this iPhone.")
        case .turnedOff: String(localized: "Off")
        case .deviceNotEligible: String(localized: "Not available on this device.")
        case .appleIntelligenceNotEnabled:
            String(localized: "Turn on Apple Intelligence in Settings to get written summaries.")
        case .modelNotReady: String(localized: "Apple Intelligence is getting ready.")
        case .unsupportedLanguage: String(localized: "Not available in your language.")
        case .unavailableOnThisDevice: String(localized: "On Apple TV, Recap texts are written from templates.")
        }
    }
}
