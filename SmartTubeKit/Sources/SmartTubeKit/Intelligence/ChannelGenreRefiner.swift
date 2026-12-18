import Foundation
import SmartTubeCore
import os

private let refinerLog = Logger(subsystem: appSubsystem, category: "Intelligence")

// MARK: - ChannelGenreRefiner
//
// Once a day, asks the intelligence for the genres of the channels the keyword rules weren't
// sure about (`LocalProfile.channelsNeedingRefinement`), and stores its answers as `.ai` genres.
// With the templates (Apple TV, or no Apple Intelligence) the answer is empty: nothing changes,
// but the day still counts, so Home and Recap don't ask again on every load.

@MainActor
enum ChannelGenreRefiner {
    /// Time between two refinements.
    static let interval: TimeInterval = 24 * 60 * 60
    /// Channels classified per refinement.
    static let channelLimit = 15

    static func refineIfDue(
        profile: LocalProfile, intelligence: any TasteIntelligence, now: Date = Date()
    ) async {
        let genres = profile.channelGenres
        if let last = genres.lastRefinedAt, now.timeIntervalSince(last) < interval, now >= last { return }
        // Marked first: Home and Recap may both ask while the model answers.
        genres.markRefined()
        let samples = profile.channelsNeedingRefinement(limit: channelLimit)
        guard !samples.isEmpty else { return }
        let answer = await intelligence.classifyChannels(samples)
        // "Erase Recap and Taste Data" during the request: its answer goes with the rest.
        guard genres.lastRefinedAt != nil else { return }
        let asked = Set(samples.map(\.key))
        let kept = answer.filter { asked.contains($0.key) }
        refinerLog.notice("refined genres: asked=\(samples.count) answered=\(kept.count)")
        genres.setAIGenres(kept)
    }
}
