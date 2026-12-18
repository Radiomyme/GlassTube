import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - SeedPickerTests
//
// Which history videos seed suggestions: watched ones first, unknown seconds next, never one
// opened but not watched; one per channel; hidden, Shorts, blocked and pushed-away channels out.

@Suite("SeedPicker")
struct SeedPickerTests {
    private func video(
        _ id: String, channel: String? = nil, channelTitle: String? = nil, duration: Double? = 600,
        isShort: Bool = false
    ) -> Video {
        Video(
            id: id, title: "Title \(id)", channelTitle: channelTitle ?? "Channel \(channel ?? id)",
            channelId: channel ?? "UC\(id)", duration: duration, isShort: isShort)
    }

    private func pick(
        _ history: [Video], seconds: [String: Double], taste: TasteProfile = .empty,
        hidden: Set<String> = [], blocked: Set<String> = [], limit: Int = SeedPicker.maxSeeds
    ) -> [Seed] {
        SeedPicker.pick(
            history: history, seconds: { seconds[$0] }, taste: taste, hidden: hidden, blocked: blocked,
            limit: limit)
    }

    @Test("watched videos come first, then those with unknown seconds")
    func tierOrder() {
        let history = [video("unknown1"), video("watched1"), video("unknown2"), video("watched2")]
        let seeds = pick(history, seconds: ["watched1": 300, "watched2": 120])
        #expect(seeds.map(\.video.id) == ["watched1", "watched2", "unknown1", "unknown2"])
    }

    @Test("watched: 120 s, or half of a short video")
    func tierOneBar() {
        #expect(SeedPicker.tier(seconds: 120, duration: 3600) == 1)
        #expect(SeedPicker.tier(seconds: 45, duration: 90) == 1)
        #expect(SeedPicker.tier(seconds: 44, duration: 90) == nil)
        #expect(SeedPicker.tier(seconds: 119, duration: nil) == nil)
        #expect(SeedPicker.tier(seconds: 119, duration: 0) == nil)
        #expect(SeedPicker.tier(seconds: nil, duration: 600) == 2)
    }

    @Test("a video opened but not watched is never a seed")
    func openedButNotWatchedExcluded() {
        let history = [video("opened"), video("zero"), video("watched")]
        let seeds = pick(history, seconds: ["opened": 20, "zero": 0, "watched": 600])
        #expect(seeds.map(\.video.id) == ["watched"])
    }

    @Test("one seed per channel: its watched video, else its most recent")
    func onePerChannel() {
        let history = [
            video("a1", channel: "UCa"), video("b1", channel: "UCb"), video("a2", channel: "UCa"),
            video("b2", channel: "UCb"), video("c1", channel: "UCc"),
        ]
        let seeds = pick(history, seconds: ["a1": 300, "a2": 300, "b2": 300])
        #expect(seeds.map(\.video.id) == ["a1", "b2", "c1"])
    }

    @Test("a channel without an ID is keyed by its name")
    func channelWithoutID() {
        let history = [
            Video(id: "x1", title: "X", channelTitle: "Same"), Video(id: "x2", title: "X", channelTitle: "Same"),
        ]
        #expect(pick(history, seconds: [:]).map(\.video.id) == ["x1"])
    }

    @Test("hidden videos, Shorts and channels with a negative affinity are left out")
    func hiddenShortsAndNegativeExcluded() {
        let history = [
            video("hidden"), video("short", isShort: true), video("disliked", channel: "UCbad"),
            video("neutral"), video("liked", channel: "UCgood"),
        ]
        let taste = TasteProfile(channelAffinity: ["UCbad": -0.1, "UCgood": 0.5], genreShare: [:])
        let seeds = pick(history, seconds: [:], taste: taste, hidden: ["hidden"])
        #expect(Set(seeds.map(\.video.id)) == ["neutral", "liked"])
    }

    @Test("blocked channels are left out, by ID or by name")
    func blockedExcluded() {
        let history = [
            video("byId", channel: "UCblocked"), video("byName", channel: "UCother", channelTitle: "Blocked Name"),
            video("kept"),
        ]
        let seeds = pick(history, seconds: [:], blocked: ["UCblocked", "Blocked Name"])
        #expect(seeds.map(\.video.id) == ["kept"])
    }

    @Test("weight = 0.6 × recency + 0.4 × affinity, in weight order")
    func weights() throws {
        let history = (0..<6).map { video("v\($0)") }
        let taste = TasteProfile(channelAffinity: ["UCv5": 1], genreShare: [:])
        let seeds = pick(history, seconds: [:], taste: taste)
        #expect(seeds.map(\.video.id) == ["v5", "v0", "v1", "v2", "v3", "v4"])
        let first = try #require(seeds.first { $0.video.id == "v0" })
        #expect(abs(first.weight - 0.6) < 1e-9)
        let liked = try #require(seeds.first { $0.video.id == "v5" })
        #expect(abs(liked.weight - (0.6 / 2 + 0.4)) < 1e-9)
        let second = try #require(seeds.first { $0.video.id == "v1" })
        #expect(abs(second.weight - 0.6 / 1.2) < 1e-9)
    }

    @Test("at most 8 seeds by default, and the limit is kept")
    func limit() {
        let history = (0..<20).map { video("v\($0)") }
        #expect(pick(history, seconds: [:]).count == SeedPicker.maxSeeds)
        #expect(pick(history, seconds: [:], limit: 3).map(\.video.id) == ["v0", "v1", "v2"])
        #expect(pick(history, seconds: [:], limit: 0).isEmpty)
    }
}
