import Foundation
import Testing

@testable import GlassTubeCore

// MARK: - SuggestionRankerTests
//
// For You, the "Because you watch" rows and the leftovers, ranked on the device from the seeds'
// related videos: what is left out, the per-channel caps, the slots kept for channels the taste
// doesn't know yet, the bonus for videos several seeds agree on, and a stable order.

@Suite("Suggestion ranker")
struct SuggestionRankerTests {
    private let now = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func video(
        _ id: String, channel: String? = nil, short: Bool = false, upcoming: Bool = false, progress: Double? = nil,
        published: Date? = nil
    ) -> Video {
        let channel = channel ?? "ch-\(id)"
        return Video(
            id: id, title: id, channelTitle: channel, channelId: channel, publishedAt: published,
            isUpcoming: upcoming, isShort: short, watchProgress: progress)
    }

    private func seed(_ id: String, channel: String? = nil, weight: Double = 1) -> Seed {
        Seed(video: video(id, channel: channel ?? "seed-\(id)"), weight: weight)
    }

    private func input(
        seeds: [Seed], related: [String: [Video]], taste: TasteProfile = .empty,
        genres: [String: Genre] = [:], excluded: Set<String> = [], blocked: Set<String> = []
    ) -> SuggestionInput {
        SuggestionInput(
            seeds: seeds, related: related, taste: taste, channelGenres: genres, excludedIDs: excluded,
            blockedChannels: blocked, now: now)
    }

    private func everything(_ output: SuggestionOutput) -> [String] {
        (output.forYou + output.because.flatMap(\.videos) + output.leftovers).map(\.id)
    }

    // MARK: Filtering

    @Test("Shorts, upcoming, excluded, finished, seed, blocked and disliked channels' videos are left out")
    func exclusions() {
        let blockedByName = Video(id: "byName", title: "byName", channelTitle: "Blocked Name", channelId: "UCname")
        let related = [
            "s1": [
                video("ok"), video("short", short: true), video("upcoming", upcoming: true), video("watched"),
                video("finished", progress: 0.97), video("s2"), video("byID", channel: "UCblocked"), blockedByName,
                video("disliked", channel: "neg"), video("mild", channel: "meh"),
            ],
            "s2": [video("ok")],
        ]
        let taste = TasteProfile(channelAffinity: ["neg": -0.6, "meh": -0.4], genreShare: [:])
        let output = SuggestionRanker.rank(
            input(
                seeds: [seed("s1"), seed("s2")], related: related, taste: taste, excluded: ["watched"],
                blocked: ["UCblocked", "Blocked Name"]))
        #expect(Set(everything(output)) == ["ok", "mild"])
    }

    // MARK: Scoring

    @Test("A video several seeds list gets their position scores and 0.4 per extra seed")
    func agreementBonus() throws {
        let related = [
            "s1": [video("alone"), video("shared")],
            "s2": (1...4).map { video("x\($0)") } + [video("shared")],
        ]
        let candidates = SuggestionRanker.scoredCandidates(
            input(seeds: [seed("s1"), seed("s2")], related: related))
        let shared = try #require(candidates.first { $0.video.id == "shared" })
        let alone = try #require(candidates.first { $0.video.id == "alone" })
        #expect(abs(shared.score - (1 / 1.2 + 1 / 1.8 + 0.4)) < 1e-9)
        #expect(abs(alone.score - 1) < 1e-9)
        #expect(candidates.first?.video.id == "shared")
    }

    @Test("Affinity, genre share and a recent date add to the score")
    func tasteAndRecency() throws {
        let related = [
            "s1": [
                video("plain"), video("liked", channel: "fav"), video("genre", channel: "musicChannel"),
                video("fresh", published: now.addingTimeInterval(-86_400)),
            ]
        ]
        let taste = TasteProfile(channelAffinity: ["fav": 0.5], genreShare: [.music: 1])
        let candidates = SuggestionRanker.scoredCandidates(
            input(seeds: [seed("s1")], related: related, taste: taste, genres: ["musicChannel": .music]))
        func score(_ id: String) throws -> Double { try #require(candidates.first { $0.video.id == id }).score }
        #expect(abs(try score("plain") - 1) < 1e-9)
        #expect(abs(try score("liked") - (1 / 1.2 + 1.2 * 0.5)) < 1e-9)
        #expect(abs(try score("genre") - (1 / 1.4 + 0.8)) < 1e-9)
        #expect(abs(try score("fresh") - (1 / 1.6 + 0.2)) < 1e-9)
    }

    // MARK: For You

    @Test("For You keeps at most 2 videos per channel")
    func twoPerChannel() {
        let related = ["s1": (1...6).map { video("same\($0)", channel: "same") } + [video("other")]]
        let output = SuggestionRanker.rank(input(seeds: [seed("s1")], related: related))
        #expect(output.forYou.map(\.id) == ["same1", "same2", "other"])
        #expect(output.leftovers.map(\.id) == ["same3", "same4", "same5", "same6"])
    }

    @Test("Slot 5 goes to the best video of a channel the taste doesn't know")
    func unknownChannelSlot() {
        let known = ["k1", "k2", "k3", "k4", "k5"]
        var list = known.flatMap { channel in
            [video("\(channel)-a", channel: channel), video("\(channel)-b", channel: channel)]
        }
        list.append(video("newcomer", channel: "unknown"))
        let taste = TasteProfile(
            channelAffinity: Dictionary(uniqueKeysWithValues: known.map { ($0, 0.5) }), genreShare: [:])
        let output = SuggestionRanker.rank(input(seeds: [seed("s1")], related: ["s1": list], taste: taste))
        #expect(output.forYou.count == 11)
        #expect(output.forYou[4].id == "newcomer")
        #expect(output.forYou.prefix(4).allSatisfy { $0.channelId != "unknown" })
    }

    @Test("For You holds 20 videos at most; the rest go to a Because row and the leftovers")
    func forYouCount() {
        let related = ["s1": (1...40).map { video("v\($0)") }]
        let output = SuggestionRanker.rank(input(seeds: [seed("s1")], related: related))
        #expect(output.forYou.map(\.id) == (1...20).map { "v\($0)" })
        #expect(output.because.first?.videos.map(\.id) == (21...32).map { "v\($0)" })
        #expect(output.leftovers.map(\.id) == (33...40).map { "v\($0)" })
    }

    // MARK: Because rows

    /// A seed whose 20 videos fill For You, then the seeds given with their own videos.
    private func becauseInput(_ seeds: [(seed: Seed, videos: [Video])], genres: [String: Genre]) -> SuggestionInput {
        var related = ["top": (1...20).map { video("top\($0)") }]
        var all = [seed("top", weight: 10)]
        for entry in seeds {
            related[entry.seed.video.id] = entry.videos
            all.append(entry.seed)
        }
        return input(seeds: all, related: related, genres: genres)
    }

    private func videos(_ prefix: String, _ count: Int) -> [Video] {
        (1...count).map { video("\(prefix)\($0)") }
    }

    @Test("Because rows prefer another genre, need 6 videos and hold 12 at most")
    func becauseRowsGenresAndSize() {
        let output = SuggestionRanker.rank(
            becauseInput(
                [
                    (seed("a", weight: 1.0), videos("a", 14)), (seed("b", weight: 0.9), videos("b", 8)),
                    (seed("c", weight: 0.8), videos("c", 8)),
                ],
                genres: ["seed-a": .music, "seed-b": .music, "seed-c": .gaming]))
        #expect(output.forYou.allSatisfy { $0.id.hasPrefix("top") })
        #expect(output.because.map(\.seed.id) == ["a", "c"])
        #expect(output.because.map(\.channelTitle) == ["seed-a", "seed-c"])
        #expect(output.because.first?.videos.count == SuggestionRanker.becauseMax)
        #expect(output.because.first?.videos.map(\.id) == (1...12).map { "a\($0)" })
        #expect(output.because.first?.rowID == "because.seed-a")
        #expect(Set(output.leftovers.map(\.id)) == ["a13", "a14", "b1", "b2", "b3", "b4", "b5", "b6", "b7", "b8"])
    }

    @Test("A seed with fewer than 6 videos left, or 6 from too few channels, gets no row")
    func becauseRowsMinimum() {
        let oneChannel = (1...8).map { video("one\($0)", channel: "one") }
        let output = SuggestionRanker.rank(
            becauseInput(
                [
                    (seed("small", weight: 1.0), videos("small", 5)), (seed("narrow", weight: 0.9), oneChannel),
                    (seed("big", weight: 0.8), videos("big", 6)),
                ],
                genres: [:]))
        #expect(output.because.map(\.seed.id) == ["big"])
        #expect(output.because.first?.videos.count == 6)
    }

    @Test("A Because row has at most 3 videos per channel")
    func becausePerChannel() {
        let mixed = (1...5).map { video("x\($0)", channel: "x") } + videos("y", 5)
        let output = SuggestionRanker.rank(becauseInput([(seed("m", weight: 1.0), mixed)], genres: [:]))
        let row = output.because.first?.videos ?? []
        #expect(row.count == 8)
        #expect(row.filter { $0.channelId == "x" }.count == 3)
    }

    @Test("A seed whose channel has no name gets no row: the title would end in nothing")
    func becauseRowNeedsChannelTitle() {
        let unnamed = Seed(video: Video(id: "u", title: "u", channelTitle: "  ", channelId: "uc"), weight: 1.0)
        let output = SuggestionRanker.rank(
            becauseInput([(unnamed, videos("u", 8)), (seed("n", weight: 0.9), videos("n", 8))], genres: [:]))
        #expect(output.because.map(\.seed.id) == ["n"])
    }

    // MARK: Determinism

    @Test("Ties break by ID, and the same input always gives the same output")
    func deterministic() {
        let related = [
            "s1": [video("b"), video("d")],
            "s2": [video("a"), video("c")],
        ]
        let rankInput = input(seeds: [seed("s1"), seed("s2")], related: related)
        let first = SuggestionRanker.rank(rankInput)
        #expect(first.forYou.map(\.id) == ["a", "b", "c", "d"])
        for _ in 0..<5 { #expect(SuggestionRanker.rank(rankInput) == first) }
    }
}
