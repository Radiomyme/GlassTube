import Foundation
import Testing

@testable import GlassTubeCore

// MARK: - TasteProfileTests
//
// The derived taste: month decay, feedback weights and their decay, the follow boost,
// normalisation of channel affinity, and genre shares from channel seconds × channel genre.

@Suite("TasteProfile")
struct TasteProfileTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        if let paris = TimeZone(identifier: "Europe/Paris") { calendar.timeZone = paris }
        return calendar
    }()

    private var now: Date { date(2026, 12, 18) }

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour)) ?? .distantPast
    }

    private func month(_ channels: [String: Int]) -> RecapMonth {
        var month = RecapMonth()
        for (key, seconds) in channels {
            month.channels[key] = ChannelTally(title: key, seconds: seconds)
        }
        return month
    }

    private func feedback(_ kind: LocalFeedback.Kind, _ channel: String, daysAgo: Double = 0) -> LocalFeedback {
        LocalFeedback(kind: kind, channelKey: channel, channelTitle: channel, at: now - daysAgo * 86_400)
    }

    private func build(
        months: [String: RecapMonth] = [:], feedback: [String: LocalFeedback] = [:],
        followed: Set<String> = [], genres: [String: Genre] = [:]
    ) -> TasteProfile {
        TasteProfile.build(
            TasteInputs(
                months: months, feedback: feedback, followedChannelIDs: followed, channelGenres: genres, now: now),
            calendar: calendar)
    }

    /// The raw seconds-equivalent behind a positive affinity: a = x / (x + 1800).
    private func raw(_ affinity: Double) -> Double {
        affinity * TasteProfile.normalisingSeconds / (1 - affinity)
    }

    private func isClose(_ lhs: Double, _ rhs: Double, tolerance: Double = 1e-6) -> Bool {
        abs(lhs - rhs) <= tolerance
    }

    // MARK: Decay

    @Test("a month's seconds weigh half as much two months later, a quarter four months later")
    func monthDecayHalvesAtTwoMonths() {
        let taste = build(months: [
            "2026-12": month(["now": 1000]),
            "2026-11": month(["oneAgo": 1000]),
            "2026-10": month(["twoAgo": 1000]),
            "2026-08": month(["fourAgo": 1000]),
            "2025-12": month(["yearAgo": 1000]),
        ])
        #expect(isClose(raw(taste.affinity("now")), 1000))
        #expect(isClose(raw(taste.affinity("oneAgo")), 1000 * pow(0.5, 0.5)))
        #expect(isClose(raw(taste.affinity("twoAgo")), 500))
        #expect(isClose(raw(taste.affinity("fourAgo")), 250))
        #expect(isClose(raw(taste.affinity("yearAgo")), 1000 * pow(0.5, 6)))
    }

    @Test("month weights")
    func monthWeights() {
        #expect(TasteProfile.monthWeight(age: 0) == 1)
        #expect(TasteProfile.monthWeight(age: 2) == 0.5)
        #expect(TasteProfile.monthWeight(age: 4) == 0.25)
        #expect(TasteProfile.monthWeight(age: -1) == 1)  // a month ahead of the clock counts as now
    }

    @Test("months are counted in the calendar's time zone")
    func monthAgeUsesTimeZone() {
        // 1 Jan 00:30 in Paris is already January there, but still December in UTC.
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        let newYear = calendar.date(from: DateComponents(year: 2027, month: 1, day: 1, hour: 0, minute: 30))
        let inputs = TasteInputs(months: ["2026-12": month(["c": 1000])], now: newYear ?? now)
        #expect(isClose(raw(TasteProfile.build(inputs, calendar: calendar).affinity("c")), 1000 * pow(0.5, 0.5)))
        #expect(isClose(raw(TasteProfile.build(inputs, calendar: utc).affinity("c")), 1000))
    }

    // MARK: Feedback

    @Test("feedback weights: like +600, dislike −900, Not Interested −300 seconds")
    func feedbackWeights() {
        let taste = build(feedback: [
            "v1": feedback(.like, "liked"),
            "v2": feedback(.dislike, "disliked"),
            "v3": feedback(.notInterested, "notInterested"),
        ])
        #expect(isClose(taste.affinity("liked"), 600.0 / 2400))
        #expect(isClose(taste.affinity("disliked"), -0.5))
        #expect(isClose(taste.affinity("notInterested"), -300.0 / 1800))
    }

    @Test("feedback halves every 60 days")
    func feedbackDecay() {
        let taste = build(feedback: [
            "v1": feedback(.dislike, "recent"),
            "v2": feedback(.dislike, "twoMonths", daysAgo: 60),
            "v3": feedback(.dislike, "fourMonths", daysAgo: 120),
        ])
        #expect(isClose(taste.affinity("recent"), -900.0 / 1800))
        #expect(isClose(taste.affinity("twoMonths"), -450.0 / 1800))
        #expect(isClose(taste.affinity("fourMonths"), -225.0 / 1800))
    }

    @Test("votes add up with watch time on the same channel")
    func feedbackAddsToSeconds() {
        let taste = build(
            months: ["2026-12": month(["c": 1200])],
            feedback: ["v1": feedback(.like, "c"), "v2": feedback(.like, "c")])
        #expect(isClose(raw(taste.affinity("c")), 2400))
    }

    @Test("feedback without a channel is ignored")
    func feedbackWithoutChannel() {
        let taste = build(feedback: ["v1": feedback(.like, ""), "v2": feedback(.like, "t:")])
        #expect(taste.channelAffinity.isEmpty)
    }

    // MARK: Follow

    @Test("a followed channel gets +1800 seconds, not decayed")
    func followBoost() {
        let taste = build(
            months: ["2026-10": month(["watched": 1800])], followed: ["followed", "watched"])
        #expect(isClose(taste.affinity("followed"), 0.5))
        #expect(isClose(raw(taste.affinity("watched")), 900 + 1800))
    }

    @Test("following outweighs one dislike")
    func followBeatsDislike() {
        let taste = build(feedback: ["v1": feedback(.dislike, "c")], followed: ["c"])
        #expect(isClose(raw(taste.affinity("c")), 900))
    }

    // MARK: Normalisation

    @Test(
        "affinity: x / (x + 1800) when positive, x / 1800 down to −1 when negative",
        arguments: [
            (0.0, 0.0), (1800.0, 0.5), (5400.0, 0.75), (-900.0, -0.5), (-1800.0, -1.0), (-9000.0, -1.0),
        ])
    func normalisation(raw: Double, expected: Double) {
        #expect(isClose(TasteProfile.normalised(raw), expected))
    }

    @Test("affinities stay within −1…1; channels with no signal are left out")
    func affinityBounds() {
        var feedback: [String: LocalFeedback] = [:]
        for index in 0..<10 { feedback["d\(index)"] = self.feedback(.dislike, "hated") }
        let taste = build(
            months: ["2026-12": month(["loved": 10_000_000, "zero": 0])], feedback: feedback)
        #expect(taste.affinity("loved") < 1)
        #expect(taste.affinity("loved") > 0.99)
        #expect(taste.affinity("hated") == -1)
        #expect(taste.channelAffinity["zero"] == nil)
        #expect(taste.affinity("unknown") == 0)
    }

    // MARK: Genres

    @Test("genre shares come from channel seconds × channel genre and sum to 1")
    func genreShares() {
        let taste = build(
            months: [
                "2026-12": month(["m1": 600, "m2": 600, "o": 900, "unknown": 5000]),
                "2026-10": month(["g": 600]),  // weighs half
            ],
            genres: ["m1": .music, "m2": .music, "g": .gaming, "o": .other])
        #expect(isClose(taste.share(.music), 0.8))
        #expect(isClose(taste.share(.gaming), 0.2))
        #expect(taste.share(.other) == 0)
        #expect(taste.share(nil) == 0)
        #expect(taste.genreShare[.other] == nil)
        #expect(isClose(taste.genreShare.values.reduce(0, +), 1))
    }

    @Test("likes and dislikes move their channel's genre by 300 seconds; a share is never negative")
    func genreVotes() {
        let taste = build(
            months: ["2026-12": month(["m": 300, "n": 100])],
            feedback: [
                "v1": feedback(.like, "m"), "v2": feedback(.dislike, "n"), "v3": feedback(.notInterested, "m"),
            ],
            genres: ["m": .music, "n": .news])
        #expect(isClose(taste.share(.music), 1))
        #expect(taste.genreShare[.news] == nil)
    }

    @Test("no data gives the empty profile")
    func emptyInputs() {
        #expect(build() == .empty)
        #expect(build(genres: ["c": .music]) == .empty)
    }

    @Test("month keys that aren't months are skipped")
    func badMonthKeys() {
        let taste = build(months: ["garbage": month(["c": 1000]), "2026-13": month(["c": 1000])])
        #expect(taste.channelAffinity.isEmpty)
        #expect(TasteProfile.monthIndex(of: "2026-01") == 2026 * 12)
    }
}
