import Foundation
import os

private let suggestionsLog = Logger(subsystem: appSubsystem, category: "TVHome")

// MARK: - TVHomeFeedViewModel: suggestions
//
// For You, "Because you watch" and the picks mixed into Recommended, from the related videos of
// the history videos the user really watched (`SeedPicker`), ranked on the device
// (`SuggestionRanker`), leaving out every video in this device's history or finished here.
// Related videos come from a 30-minute memo, then the player's preload cache, then one anonymous
// WEB `/next` per seed (at most 8, 4 at a time). Under 3 seeds, the related videos only go to
// Recommended. With personalization or Watch History off, nothing watched here seeds a request:
// signed in, Recommended mixes in related videos of the history as before the local profile
// (of the account's history alone with Watch History off); signed out, none.

extension TVHomeFeedViewModel {
    /// Off (`usesLocalProfile`) and signed in, Recommended mixes in related videos of this many
    /// recently watched videos, each of another channel.
    nonisolated static let relatedSourceCount = 10
    /// For You and "Because you watch" need this many seeds; with fewer, Recommended alone.
    static let minimumSeeds = 3
    /// Related lists fetched at a time.
    static let maxRelatedInFlight = 4
    /// How long a seed's fetched related videos are reused.
    static let relatedMemoLifetime: TimeInterval = 30 * 60

    /// The default `relatedLookup`: the related videos of the player's preload cache, if any.
    nonisolated public static func preloadedRelated(_ videoId: String) async -> [Video]? {
        await VideoPreloadCache.shared.consume(videoId: videoId).nextInfo?.relatedVideos
    }

    /// The suggestions for the current history. Empty when a newer load started meanwhile.
    func buildSuggestions(generation: Int, signedIn: Bool) async -> SuggestionOutput {
        let history = sources.history
        let clears = historyClears
        guard usesLocalProfile, historyEnabled else {
            // As before the local profile: signed in only. With Watch History off, nothing this
            // device watched leaves it: the account's history alone.
            guard signedIn else { return .empty }
            let watched = historyEnabled ? history : sources.accountHistory
            return await leftoversOnly(seeds: Self.recentSeeds(watched), generation: generation)
        }
        let taste = await profile.taste()
        guard generation == loadGeneration, !Task.isCancelled else { return .empty }
        let watchedSeconds = Dictionary(
            profile.history.entries.map { ($0.video.id, $0.watchedSeconds) }, uniquingKeysWith: { first, _ in first })
        let hidden = profile.feedback.hiddenVideoIDs
        let seeds = SeedPicker.pick(
            history: history, seconds: { watchedSeconds[$0] ?? nil }, taste: taste, hidden: hidden,
            blocked: blockedChannelIDs)
        guard seeds.count >= Self.minimumSeeds else {
            // Cold start: too little to tell a taste from.
            return await leftoversOnly(seeds: seeds.map(\.video), generation: generation)
        }
        guard let related = await relatedVideos(of: seeds.map(\.video), generation: generation) else { return .empty }
        // `history` holds only the device's newest `localHistoryLimit` videos: the whole device
        // history and the videos finished here are left out too (the ranker also drops
        // candidates YouTube marks as watched to the end).
        let watched = Set(history.map(\.id)).union(profile.history.entries.map(\.video.id)).union(hidden)
        let finished = await Self.finishedHere(related.values.joined().map(\.id), skipping: watched)
        guard generation == loadGeneration, !Task.isCancelled else { return .empty }
        var output = SuggestionRanker.rank(
            SuggestionInput(
                seeds: seeds, related: related, taste: taste,
                channelGenres: profile.channelGenres.genres.mapValues(\.genre),
                excludedIDs: watched.union(finished),
                blockedChannels: blockedChannelIDs, now: now()))
        // The history was cleared meanwhile: no row may name what it held.
        if clears != historyClears { output.because = [] }
        suggestionsLog.notice(
            "suggestions: seeds=\(seeds.count) forYou=\(output.forYou.count) because=\(output.because.count) leftovers=\(output.leftovers.count)"
        )
        return output
    }

    /// The IDs among `ids` (not in `skipping`) that `VideoStateStore` has as watched to the end
    /// on this device.
    static func finishedHere(_ ids: some Sequence<String>, skipping: Set<String>) async -> Set<String> {
        var finished = Set<String>()
        var checked = skipping
        for id in ids where checked.insert(id).inserted {
            if let fraction = await VideoStateStore.shared.state(for: id)?.watchedFraction,
                fraction >= SuggestionRanker.finishedProgress
            {
                finished.insert(id)
            }
        }
        return finished
    }

    /// The first `relatedSourceCount` history videos that aren't Shorts, one per channel (by
    /// name: a channel's ID is missing or an @handle in some feeds).
    static func recentSeeds(_ history: [Video]) -> [Video] {
        var channels = Set<String>()
        let seeds = history.filter {
            !$0.isShort && channels.insert($0.channelTitle.isEmpty ? $0.id : $0.channelTitle).inserted
        }
        return Array(seeds.prefix(relatedSourceCount))
    }

    /// The seeds' related videos (no Shorts), taking turns, for Recommended alone.
    private func leftoversOnly(seeds: [Video], generation: Int) async -> SuggestionOutput {
        guard !seeds.isEmpty, let related = await relatedVideos(of: seeds, generation: generation) else {
            return .empty
        }
        let lists = seeds.map { (related[$0.id] ?? []).filter { !$0.isShort } }
        return SuggestionOutput(forYou: [], because: [], leftovers: HomeFeedComposer.interleaved(lists))
    }

    /// Each seed's related videos by seed ID: from the memo, else `relatedLookup`, else the API
    /// (`maxRelatedInFlight` at a time). Nil when a newer load started meanwhile.
    func relatedVideos(of seeds: [Video], generation: Int) async -> [String: [Video]]? {
        let date = now()
        relatedMemo = relatedMemo.filter { date.timeIntervalSince($0.value.fetchedAt) < Self.relatedMemoLifetime }
        var related: [String: [Video]] = [:]
        var missing: [String] = []
        for seed in seeds where related[seed.id] == nil {
            if let memo = relatedMemo[seed.id] {
                related[seed.id] = memo.videos
            } else if !missing.contains(seed.id) {
                missing.append(seed.id)
            }
        }
        let api = self.api
        let lookup = relatedLookup
        var pending = missing[...]
        var requests = 0
        await withTaskGroup(of: (id: String, videos: [Video]?, requested: Bool).self) { group in
            func startNext() {
                guard let id = pending.popFirst() else { return }
                group.addTask {
                    if let cached = await lookup(id) { return (id, cached, false) }
                    return (id, try? await api.fetchRelatedVideos(videoId: id), true)
                }
            }
            for _ in 0..<Self.maxRelatedInFlight { startNext() }
            for await answer in group {
                guard generation == loadGeneration, !Task.isCancelled else {
                    group.cancelAll()
                    return
                }
                if answer.requested { requests += 1 }
                if let videos = answer.videos {
                    related[answer.id] = videos
                    relatedMemo[answer.id] = (date, videos)
                }
                startNext()
            }
        }
        guard generation == loadGeneration, !Task.isCancelled else { return nil }
        suggestionsLog.notice(
            "related: seeds=\(seeds.count) memo=\(seeds.count - missing.count) requests=\(requests)")
        return related
    }

    /// What writes the subtitles changed ("Use Apple Intelligence" turned off, or the model came
    /// or went): the lines written so far go, and the rows on screen are written again by the
    /// current writer (with the templates, none). A write still running keeps none of its lines.
    public func forgetWrittenSubtitles() {
        becauseSubtitleCache = [:]
        subtitleWriterEpoch += 1
        if !sources.becauseSubtitles.isEmpty {
            sources.becauseSubtitles = [:]
            recompose()
        }
        guard !sources.becauseRows.isEmpty else { return }
        let generation = loadGeneration
        Task { await writeBecauseSubtitles(generation: generation) }
    }

    /// Asks `becauseLineWriter` for the "Because you watch" rows without a subtitle yet, then
    /// shows every subtitle known, if no newer load started meanwhile. Lines that come back
    /// after the written subtitles were forgotten (`subtitleWriterEpoch`) are dropped: they may be
    /// the old writer's, and a newer write shows the rows' subtitles.
    func writeBecauseSubtitles(generation: Int) async {
        let rows = sources.becauseRows
        guard !rows.isEmpty else { return }
        let missing = rows.filter { becauseSubtitleCache[$0.rowID] == nil }
        if let writer = becauseLineWriter, !missing.isEmpty {
            let epoch = subtitleWriterEpoch
            let written = await writer(missing)
            guard epoch == subtitleWriterEpoch else { return }
            let wanted = Set(missing.map(\.rowID))
            for (rowID, text) in written where wanted.contains(rowID) && !text.isEmpty {
                becauseSubtitleCache[rowID] = text
            }
        }
        guard generation == loadGeneration, !Task.isCancelled else { return }
        var subtitles: [String: String] = [:]
        for row in sources.becauseRows {
            if let text = becauseSubtitleCache[row.rowID] { subtitles[row.rowID] = text }
        }
        guard subtitles != sources.becauseSubtitles else { return }
        sources.becauseSubtitles = subtitles
        recompose()
    }
}
