import Foundation
import Observation
import os

private let recapLog = Logger(subsystem: appSubsystem, category: "Recap")

// MARK: - RecapViewModel
//
// The Recap screen's state: the period's stats and its text. The template text shows at once;
// the intelligence's text (Apple Intelligence on the iPhone) replaces it when it comes, and is
// cached per period with a signature of the stats it was written for, so a revisit doesn't ask
// the model again until the figures change. "Erase Recap and Taste Data" drops the shown text and
// the cache, and a text still being written when it happens is thrown away.

/// A written Recap text, cached under its period's key.
struct CachedRecapText: Codable, Sendable, Equatable {
    /// `RecapViewModel.signature(of:locale:)` of the stats it was written for.
    var signature: String
    var text: RecapText
    var storedAt: Date
}

@Observable
@MainActor
public final class RecapViewModel {
    /// How many periods' texts the cache keeps (this month and this year).
    static let cacheCapacity = 2
    /// The signature counts the total and listening time in steps of this many seconds.
    static let signatureStep = 300

    /// The period shown. Setting another one shows its stats and template at once, and stops a
    /// load still running from applying its result. It doesn't load: the view does, with
    /// `.task(id: period) { await model.load() }`, so one change makes one load, cancelled with
    /// the view.
    public var period: RecapPeriod {
        didSet {
            guard period != oldValue else { return }
            generation += 1
            showTemplate()
        }
    }
    public private(set) var stats: RecapStats
    /// The template at once, then the intelligence's text.
    public private(set) var text: RecapText
    /// True while the intelligence writes the text.
    public private(set) var isWriting = false

    @ObservationIgnored private let profile: LocalProfile
    @ObservationIgnored private let intelligence: @MainActor () -> any TasteIntelligence
    @ObservationIgnored private let refineGenres: (@MainActor () async -> Void)?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let locale: Locale
    @ObservationIgnored private let calendar: Calendar
    @ObservationIgnored private let now: () -> Date
    /// Bumped by every `load()`, period change and erase: only the latest load applies its result.
    @ObservationIgnored private var generation = 0
    /// Bumped by every erase of the profile: a text written across one is neither cached nor shown.
    @ObservationIgnored private var eraseCount = 0
    @ObservationIgnored private var eraseObserver: Task<Void, Never>?

    /// - Parameters:
    ///   - intelligence: read at each load, so a settings change applies to the next text.
    ///   - refineGenres: runs first in each load (the channel genre refinement, when it is due).
    public init(
        profile: LocalProfile, intelligence: @escaping @MainActor () -> any TasteIntelligence,
        refineGenres: (@MainActor () async -> Void)? = nil,
        defaults: UserDefaults = .standard, locale: Locale = .autoupdatingCurrent,
        calendar: Calendar = .autoupdatingCurrent, now: @escaping () -> Date = Date.init
    ) {
        self.profile = profile
        self.intelligence = intelligence
        self.refineGenres = refineGenres
        self.defaults = defaults
        self.locale = locale
        self.calendar = calendar
        self.now = now
        let period = RecapPeriod.currentMonth(now: now(), calendar: calendar)
        let stats = profile.recapStats(period, now: now(), calendar: calendar)
        self.period = period
        self.stats = stats
        text = RecapTemplateWriter.write(stats, locale: locale)
        // Subscribed here, not in the task, so an erase right after init is heard too.
        let erases = NotificationCenter.default.notifications(named: .localProfileDidChange, object: profile)
        eraseObserver = Task { [weak self] in
            for await _ in erases {
                guard let self else { return }
                profileWasErased()
            }
        }
    }

    isolated deinit {
        eraseObserver?.cancel()
    }

    /// Refines the genres, recomputes the stats and the template, then shows the cached text or
    /// asks the intelligence for one. With the template intelligence (Apple Intelligence off or
    /// unavailable) the cache is skipped, so a model's text isn't shown any more. A result for a
    /// period that is no longer shown, or of a load that a newer one replaced, is cached but not
    /// shown; one written while the profile was erased, or whose stats moved meanwhile, is dropped.
    public func load() async {
        generation += 1
        let loadGeneration = generation
        let requested = period
        if let refineGenres { await refineGenres() }
        guard isLatest(loadGeneration, for: requested) else { return }
        showTemplate()
        let stats = self.stats
        guard stats.hasEnoughData else { return }

        let writer = intelligence()
        guard !(writer is TemplateTasteIntelligence) else { return }
        let signature = Self.signature(of: stats, locale: locale)
        if let cached = cachedTexts()[requested.key], cached.signature == signature {
            text = cached.text
            return
        }
        isWriting = true
        let erasesBefore = eraseCount
        let facts = RecapFacts.make(stats: stats, locale: locale)
        let written = await writer.recapText(stats, facts: facts, locale: locale)
        // Erased meanwhile (or erased in another defaults suite): the text names channels that are
        // gone, so it must not come back.
        guard eraseCount == erasesBefore, signature == currentSignature(of: requested) else {
            recapLog.info("Dropped a Recap text: the figures changed while it was written")
            if isLatest(loadGeneration, for: requested) { showTemplate() }
            return
        }
        if let written, written.source == .appleIntelligence {
            store(written, for: requested, signature: signature)
        }
        guard isLatest(loadGeneration, for: requested) else { return }
        isWriting = false
        if let written { text = written }
    }

    // MARK: Helpers

    /// "Erase Recap and Taste Data": no load in flight applies or caches its text, the cache in
    /// this model's suite goes too (the profile erases its own), and the empty stats show.
    private func profileWasErased() {
        eraseCount += 1
        generation += 1
        defaults.removeObject(forKey: LocalProfile.recapTextCacheKey)
        showTemplate()
    }

    /// The signature of `period`'s stats as the stores hold them now.
    private func currentSignature(of period: RecapPeriod) -> String {
        Self.signature(of: profile.recapStats(period, now: now(), calendar: calendar), locale: locale)
    }

    private func isLatest(_ loadGeneration: Int, for requested: RecapPeriod) -> Bool {
        loadGeneration == generation && requested == period
    }

    /// The period's stats as the stores hold them now, and its template text; not writing.
    private func showTemplate() {
        stats = profile.recapStats(period, now: now(), calendar: calendar)
        text = RecapTemplateWriter.write(stats, locale: locale)
        isWriting = false
    }

    /// What a cached text was written for: the total and listening time in 5-minute steps, the
    /// top 3 channels and the locale.
    static func signature(of stats: RecapStats, locale: Locale) -> String {
        let channels = stats.topChannels.prefix(3).map(\.key).joined(separator: ",")
        return "\(stats.totalSeconds / signatureStep)|\(stats.listenSeconds / signatureStep)|\(channels)|"
            + locale.identifier
    }

    // MARK: Cache

    private func cachedTexts() -> [String: CachedRecapText] {
        guard let data = defaults.data(forKey: LocalProfile.recapTextCacheKey) else { return [:] }
        do {
            return try [String: CachedRecapText].decodeSkippingBadEntries(from: data)
        } catch {
            recapLog.error("Couldn't read the cached Recap texts: \(error.localizedDescription, privacy: .public)")
            return [:]
        }
    }

    /// Caches `text` for `period`, keeping the `cacheCapacity` most recent periods.
    private func store(_ text: RecapText, for period: RecapPeriod, signature: String) {
        var cache = cachedTexts()
        cache[period.key] = CachedRecapText(signature: signature, text: text, storedAt: now())
        while cache.count > Self.cacheCapacity {
            let oldest = cache.filter { $0.key != period.key }
                .min {
                    $0.value.storedAt != $1.value.storedAt ? $0.value.storedAt < $1.value.storedAt : $0.key < $1.key
                }
            guard let oldest else { break }
            cache.removeValue(forKey: oldest.key)
        }
        do {
            defaults.set(try JSONEncoder().encode(cache), forKey: LocalProfile.recapTextCacheKey)
        } catch {
            recapLog.error("Couldn't save the Recap text: \(error.localizedDescription, privacy: .public)")
        }
    }
}

// MARK: - LocalProfile + Recap

extension LocalProfile {
    /// The stats of `period` as the stores hold them now (the Recap entry cards).
    public func recapStats(
        _ period: RecapPeriod, now: Date = Date(), calendar: Calendar = .autoupdatingCurrent
    ) -> RecapStats {
        RecapStats.make(
            period: period, months: stats.months, channelGenres: channelGenres.genres.mapValues(\.genre),
            countingSince: stats.countingSince, now: now, calendar: calendar)
    }
}
