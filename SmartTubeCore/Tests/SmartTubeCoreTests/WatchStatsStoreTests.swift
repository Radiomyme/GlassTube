import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - WatchStatsStoreTests

/// A clock the test moves by hand.
@MainActor
private final class TestClock {
    var date: Date
    init(_ date: Date) { self.date = date }
}

@MainActor
@Suite("WatchStatsStore")
struct WatchStatsStoreTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        if let paris = TimeZone(identifier: "Europe/Paris") { calendar.timeZone = paris }
        return calendar
    }()

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))
            ?? .distantPast
    }

    /// The same time `months` months earlier.
    private func monthsBefore(_ months: Int, _ date: Date) -> Date {
        calendar.date(byAdding: .month, value: -months, to: date) ?? .distantPast
    }

    private struct Fixture {
        let store: WatchStatsStore
        let defaults: UserDefaults
        let clock: TestClock
    }

    private func makeStore(
        limits: RecapLimits = .phone, now: Date? = nil
    ) -> Fixture {
        let defaults = scratchDefaults("WatchStatsStoreTests")
        let clock = TestClock(now ?? date(2026, 12, 20))
        let store = WatchStatsStore(defaults: defaults, limits: limits, calendar: calendar, now: { clock.date })
        return Fixture(store: store, defaults: defaults, clock: clock)
    }

    private func slice(
        video: String = "v1", channel: String = "UC1", channelTitle: String = "Chan", title: String? = nil,
        watch: Double = 30, listen: Double = 0, play: Bool = false, isShort: Bool = false, at endedAt: Date
    ) -> WatchSlice {
        let context = WatchContext(
            videoId: video, title: title ?? "Title \(video)", channelTitle: channelTitle, channelKey: channel,
            isShort: isShort, duration: 600)
        return WatchSlice(
            context: context, watchSeconds: watch, listenSeconds: listen, countsAsPlay: play, endedAt: endedAt)
    }

    private func savedMonths(_ defaults: UserDefaults) -> [String: RecapMonth] {
        guard let data = defaults.data(forKey: WatchStatsStore.monthsKey) else { return [:] }
        return (try? JSONDecoder().decode([String: RecapMonth].self, from: data)) ?? [:]
    }

    @Test("a slice goes to the month, day and hour it ended in")
    func monthDayHourBuckets() {
        let store = makeStore().store
        store.record(slice(watch: 30, play: true, at: date(2026, 3, 15, 21, 30)))
        store.record(slice(watch: 20, listen: 10, at: date(2026, 3, 31, 23, 59)))
        store.record(slice(watch: 12, at: date(2026, 4, 1, 0, 1)))

        let march = store.months["2026-03"]
        #expect(march?.watchSeconds == 50)
        #expect(march?.listenSeconds == 10)
        #expect(march?.plays == 1)
        #expect(march?.daySeconds[14] == 30)
        #expect(march?.daySeconds[30] == 30)
        #expect(march?.hourSeconds[21] == 30)
        #expect(march?.hourSeconds[23] == 30)
        #expect(
            march?.channels["UC1"]
                == ChannelTally(title: "Chan", seconds: 60, listenSeconds: 10, plays: 1, sampleVideoId: "v1"))
        #expect(march?.videos["v1"] == VideoTally(title: "Title v1", channelTitle: "Chan", seconds: 60))

        let april = store.months["2026-04"]
        #expect(april?.watchSeconds == 12)
        #expect(april?.daySeconds[0] == 12)
        #expect(april?.hourSeconds[0] == 12)
        #expect(store.countingSince == date(2026, 3, 15, 21, 30).addingTimeInterval(-30))
        #expect(WatchStatsStore.monthKey(for: date(2026, 1, 1, 0, 30), calendar: calendar) == "2026-01")
    }

    @Test("Shorts count in their own totals, not in channels or videos")
    func shortsStayOutOfTallies() {
        let store = makeStore().store
        store.record(slice(video: "s1", watch: 15, play: true, isShort: true, at: date(2026, 5, 2, 8)))
        let month = store.months["2026-05"]
        #expect(month?.shortsSeconds == 15)
        #expect(month?.shortsPlays == 1)
        #expect(month?.watchSeconds == 0)
        #expect(month?.plays == 0)
        #expect(month?.channels.isEmpty == true)
        #expect(month?.videos.isEmpty == true)
        #expect(month?.daySeconds[1] == 15)
        #expect(month?.hourSeconds[8] == 15)
    }

    @Test("evicting channels keeps the totals exact, and a new channel can still get in")
    func evictionKeepsTotals() throws {
        let limits = RecapLimits(months: 13, channelsPerMonth: 3, videosPerMonth: 2)
        let store = makeStore(limits: limits).store
        let seconds: [Double] = [100, 50, 300, 20, 200, 10]
        for (index, watch) in seconds.enumerated() {
            store.record(slice(video: "v\(index)", channel: "UC\(index)", watch: watch, at: date(2026, 6, 1)))
        }
        let month = try #require(store.months["2026-06"])
        #expect(month.channels.count == 3)
        #expect(Set(month.channels.keys) == ["UC2", "UC4", "UC5"])  // the newest one is spared
        #expect(month.otherChannelCount == 3)
        let tallied = month.channels.values.map(\.seconds).reduce(0, +)
        #expect(tallied + month.otherChannelSeconds == month.watchSeconds + month.listenSeconds)
        #expect(month.watchSeconds == 680)
        #expect(month.videos.count == 2)
        #expect(Set(month.videos.keys) == ["v2", "v5"])
    }

    @Test("months older than 13 are dropped")
    func prunesOldMonths() {
        let store = makeStore(limits: .tv, now: date(2026, 12, 20)).store
        for offset in 0..<16 {
            store.record(slice(at: monthsBefore(offset, date(2026, 12, 10))))
        }
        #expect(store.months.count == 13)
        #expect(store.months.keys.sorted().first == "2025-12")
        #expect(store.months.keys.sorted().last == "2026-12")
    }

    @Test("writes at most once a minute; persistNow writes at once")
    func throttlesWrites() {
        let fixture = makeStore()
        let (store, defaults, clock) = (fixture.store, fixture.defaults, fixture.clock)
        store.record(slice(watch: 30, at: date(2026, 7, 1)))
        #expect(savedMonths(defaults)["2026-07"]?.watchSeconds == 30)

        clock.date += 30
        store.record(slice(watch: 30, at: date(2026, 7, 1)))
        #expect(savedMonths(defaults)["2026-07"]?.watchSeconds == 30)

        clock.date += 31
        store.record(slice(watch: 30, at: date(2026, 7, 1)))
        #expect(savedMonths(defaults)["2026-07"]?.watchSeconds == 90)

        store.record(slice(watch: 30, at: date(2026, 7, 1)))
        #expect(savedMonths(defaults)["2026-07"]?.watchSeconds == 90)
        store.persistNow()
        #expect(savedMonths(defaults)["2026-07"]?.watchSeconds == 120)
    }

    @Test("a new store reads what the last one saved")
    func reloads() {
        let fixture = makeStore()
        let (store, defaults) = (fixture.store, fixture.defaults)
        store.record(slice(watch: 40, listen: 5, play: true, at: date(2026, 8, 9, 18)))
        store.record(slice(video: "s", watch: 7, isShort: true, at: date(2026, 8, 10, 7)))
        store.persistNow()
        let reloaded = WatchStatsStore(defaults: defaults, limits: .phone, calendar: calendar)
        #expect(reloaded.months == store.months)
        #expect(reloaded.countingSince == store.countingSince)
    }

    @Test("clear forgets everything, on disk too")
    func clearEmpties() {
        let fixture = makeStore()
        let (store, defaults) = (fixture.store, fixture.defaults)
        store.record(slice(at: date(2026, 9, 1)))
        store.persistNow()
        store.clear()
        #expect(store.months.isEmpty)
        #expect(store.countingSince == nil)
        #expect(defaults.data(forKey: WatchStatsStore.monthsKey) == nil)
        #expect(defaults.object(forKey: WatchStatsStore.sinceKey) == nil)
        #expect(WatchStatsStore(defaults: defaults, calendar: calendar).months.isEmpty)
    }

    @Test("a month with missing, extra or unreadable fields still decodes")
    func tolerantDecoding() throws {
        let json = #"{"2026-01":{"w":"oops","l":5,"d":[1,2],"h":[0,0,0,4],"c":{"UC1":{"t":"Chan","s":9}}},"bad":7}"#
        let months = try [String: RecapMonth].decodeSkippingBadEntries(from: Data(json.utf8))
        let month = try #require(months["2026-01"])
        #expect(months.count == 1)
        #expect(month.watchSeconds == 0)
        #expect(month.listenSeconds == 5)
        #expect(month.daySeconds.count == RecapMonth.dayCount)
        #expect(month.daySeconds.prefix(3) == [1, 2, 0])
        #expect(month.hourSeconds.count == RecapMonth.hourCount)
        #expect(month.hourSeconds[3] == 4)
        #expect(month.channels["UC1"] == ChannelTally(title: "Chan", seconds: 9))
    }

    /// 20 characters, a long-ish channel name (most are shorter).
    private func channelTitle(_ index: Int) -> String {
        String(format: "Channel Name %07d", index)
    }

    /// 60 characters, a typical YouTube title.
    private let videoTitle = String(repeating: "Video title ", count: 5)

    /// Full months, with typical title lengths: every channel and video slot taken (twice as
    /// many seen as kept), every day and hour watched, about 28 hours a month.
    @Test(
        "13 full months fit the budget: 45 KB on tvOS, 75 KB on iPhone",
        arguments: [(RecapLimits.tv, 45), (.phone, 75)])
    func sizeBudget(limits: RecapLimits, kilobytes: Int) throws {
        let fixture = makeStore(limits: limits, now: date(2026, 12, 31, 23))
        let (store, defaults) = (fixture.store, fixture.defaults)
        let channelCount = limits.channelsPerMonth * 2
        let videoCount = limits.videosPerMonth * 2
        for offset in 0..<limits.months {
            let monthIndex = 2026 * 12 + 11 - offset
            let (year, month) = (monthIndex / 12, monthIndex % 12 + 1)
            let days = calendar.range(of: .day, in: .month, for: date(year, month, 1))?.count ?? 28
            for day in 1...days {
                for hour in 0..<24 {
                    let n = day * 24 + hour
                    let channel = n % channelCount
                    let video = n % videoCount
                    let ended = date(year, month, day, hour, 30)
                    store.record(
                        slice(
                            video: String(format: "vid%08dxx", video + offset * 100),
                            channel: String(format: "UC%022d", channel), channelTitle: channelTitle(channel),
                            title: videoTitle, watch: 150, listen: n % 3 == 0 ? 60 : 0,
                            play: n % 4 == 0, at: ended))
                    if n % 5 == 0 {
                        store.record(slice(video: "short\(n)", watch: 40, play: true, isShort: true, at: ended))
                    }
                }
            }
        }
        store.persistNow()
        let data = try #require(defaults.data(forKey: WatchStatsStore.monthsKey))
        #expect(store.months.count == limits.months)
        #expect(store.months.values.allSatisfy { $0.channels.count == limits.channelsPerMonth })
        #expect(store.months.values.allSatisfy { $0.videos.count == limits.videosPerMonth })
        #expect(data.count <= kilobytes * 1024, "\(data.count) bytes")
    }
}
