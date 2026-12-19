import Foundation
import Testing

@testable import GlassTubeCore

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

    @Test("a newcomer takes the smallest entry's place only once it has more seconds; totals stay exact")
    func evictionKeepsTotals() throws {
        let limits = RecapLimits(months: 13, channelsPerMonth: 3, videosPerMonth: 2)
        let store = makeStore(limits: limits).store
        let seconds: [Double] = [100, 50, 300, 20, 200, 10]
        for (index, watch) in seconds.enumerated() {
            store.record(slice(video: "v\(index)", channel: "UC\(index)", watch: watch, at: date(2026, 6, 1)))
        }
        var month = try #require(store.months["2026-06"])
        #expect(Set(month.channels.keys) == ["UC0", "UC2", "UC4"])
        #expect(month.otherChannelSeconds == 80)  // UC1 (evicted by UC4), UC3 and UC5 (too small)
        #expect(month.otherChannelCount == 3)
        #expect(month.watchSeconds == 680)
        #expect(Set(month.videos.keys) == ["v2", "v4"])

        // UC1 comes back with all its seconds (50 + 60 > UC0's 100) and pushes UC0 out.
        store.record(slice(video: "v1", channel: "UC1", watch: 60, at: date(2026, 6, 2)))
        month = try #require(store.months["2026-06"])
        #expect(Set(month.channels.keys) == ["UC1", "UC2", "UC4"])
        #expect(month.channels["UC1"]?.seconds == 110)
        #expect(month.otherChannelSeconds == 130)  // UC0, UC3 and UC5
        #expect(month.otherChannelCount == 3)
        #expect(Set(month.videos.keys) == ["v2", "v4"])  // v1's 110 s are still less than v4's 200 s
        let tallied = month.channels.values.map(\.seconds).reduce(0, +)
        #expect(tallied + month.otherChannelSeconds == month.watchSeconds + month.listenSeconds)
    }

    @Test("a full month plus a 10 s newcomer keeps the real top channels and videos")
    func newcomerKeepsTopEntries() throws {
        let limits = RecapLimits.tv
        let store = makeStore(limits: limits).store
        for index in 0..<limits.channelsPerMonth {
            store.record(slice(video: "c\(index)", channel: "UC\(index)", watch: 600, at: date(2026, 6, 1)))
        }
        // Four 1 h videos and a 30 min one take the 5 video slots.
        for (index, watch) in [3600.0, 3600, 3600, 3600, 1800].enumerated() {
            store.record(slice(video: "top\(index)", channel: "UC\(index)", watch: watch, at: date(2026, 6, 2)))
        }
        let before = try #require(store.months["2026-06"])
        #expect(before.videos.keys.sorted() == ["top0", "top1", "top2", "top3", "top4"])
        #expect(before.channels.count == limits.channelsPerMonth)
        store.record(slice(video: "trailer", channel: "UCnew", watch: 10, at: date(2026, 6, 30)))
        let month = try #require(store.months["2026-06"])
        #expect(month.channels.keys.sorted() == before.channels.keys.sorted())
        #expect(month.videos.keys.sorted() == before.videos.keys.sorted())
        #expect(month.videos["trailer"] == nil)
        #expect(month.otherChannelSeconds == 10)
        #expect(month.otherChannelCount == 1)
    }

    @Test("two channels outside a full list, watched in turn, count once each and build up their seconds")
    func alternatingNewcomersCountOnce() throws {
        let limits = RecapLimits(months: 13, channelsPerMonth: 2, videosPerMonth: 2)
        let store = makeStore(limits: limits).store
        store.record(slice(video: "a", channel: "UCa", watch: 300, at: date(2026, 6, 1)))
        store.record(slice(video: "b", channel: "UCb", watch: 400, at: date(2026, 6, 1)))
        for _ in 0..<5 {
            store.record(slice(video: "x", channel: "UCx", watch: 30, at: date(2026, 6, 2)))
            store.record(slice(video: "y", channel: "UCy", watch: 20, at: date(2026, 6, 2)))
        }
        var month = try #require(store.months["2026-06"])
        #expect(Set(month.channels.keys) == ["UCa", "UCb"])
        #expect(month.otherChannelCount == 2)
        #expect(month.otherChannelSeconds == 250)

        // UCx reaches 330 s, more than UCa's 300 s.
        store.record(slice(video: "x", channel: "UCx", watch: 180, at: date(2026, 6, 3)))
        month = try #require(store.months["2026-06"])
        #expect(Set(month.channels.keys) == ["UCb", "UCx"])
        #expect(month.channels["UCx"]?.seconds == 330)
        #expect(month.otherChannelCount == 2)  // UCa and UCy
        #expect(month.otherChannelSeconds == 400)
        #expect(Set(month.videos.keys) == ["b", "x"])
    }

    @Test("a slice without a channel or a title counts in the totals only")
    func namelessSliceStaysOutOfTallies() throws {
        let store = makeStore().store
        store.record(
            slice(video: "v", channel: "", channelTitle: "", title: "", watch: 30, play: true, at: date(2026, 6, 1)))
        let month = try #require(store.months["2026-06"])
        #expect(month.watchSeconds == 30)
        #expect(month.plays == 1)
        #expect(month.channels.isEmpty)
        #expect(month.videos.isEmpty)
        #expect(month.otherChannelSeconds == 30)
        #expect(month.otherChannelCount == 0)
    }

    @Test("months are Gregorian whatever the calendar setting")
    func gregorianMonthsWhateverTheCalendar() throws {
        let paris = try #require(TimeZone(identifier: "Europe/Paris"))
        let ended = date(2026, 12, 18, 21)
        for identifier: Calendar.Identifier in [.buddhist, .japanese, .islamicUmmAlQura, .hebrew] {
            var calendar = Calendar(identifier: identifier)
            calendar.timeZone = paris
            #expect(WatchStatsStore.monthKey(for: ended, calendar: calendar) == "2026-12")
            let store = WatchStatsStore(
                defaults: scratchDefaults("WatchStatsStoreTests"), limits: .tv, calendar: calendar, now: { ended })
            store.record(slice(at: ended))
            #expect(store.months.keys.sorted() == ["2026-12"])
            #expect(store.months["2026-12"]?.daySeconds[17] == 30)
        }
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

    @Test("tallies are stored as arrays, and one unreadable element spoils only itself")
    func talliesAsArrays() throws {
        var month = RecapMonth()
        month.channels["UC1"] = ChannelTally(
            title: "Chan", seconds: 90, listenSeconds: 30, plays: 2, sampleVideoId: "v1")
        month.videos["v1"] = VideoTally(title: "Title", channelTitle: "Chan", seconds: 90)
        let json = try #require(String(bytes: try JSONEncoder().encode(month), encoding: .utf8))
        #expect(json.contains(#""UC1":["Chan",90,30,2,"v1"]"#))
        #expect(json.contains(#""v1":["Title","Chan",90]"#))
        #expect(try JSONDecoder().decode(RecapMonth.self, from: Data(json.utf8)) == month)

        let damaged = #"{"c":{"UC1":["Chan","oops",4]},"v":{"v1":["Title",5,"bad"]}}"#
        let decoded = try JSONDecoder().decode(RecapMonth.self, from: Data(damaged.utf8))
        #expect(decoded.channels["UC1"] == ChannelTally(title: "Chan", seconds: 0, listenSeconds: 4))
        #expect(decoded.videos["v1"] == VideoTally(title: "Title", channelTitle: "", seconds: 0))
    }

    /// Channel names as long as stored, some in scripts that take 3 or 4 bytes a character.
    private func channelTitle(_ index: Int) -> String {
        switch index % 4 {
        case 0: String(format: "Channel \"Name\" & Co. %07d xx", index)
        case 1: "日本語のチャンネル名です\(index)"
        case 2: "Канал номер \(index) и ещё"
        default: "AC/DC 🎸 Official Music Channel \(index)"
        }
    }

    /// Video titles as long as stored, some in scripts that take 3 or 4 bytes a character.
    private func videoTitle(_ index: Int) -> String {
        switch index % 3 {
        case 0: String(repeating: "A \"Video\" Title / ", count: 4) + "\(index)"
        case 1: String(repeating: "日本語の動画タイトル", count: 3) + "\(index)"
        default: String(repeating: "Лучшее видео 🎬 ", count: 4) + "\(index)"
        }
    }

    /// 13 worst-case months: every hour of every day watched or listened to, every channel and
    /// video slot taken (twice as many seen as kept), titles at the stored maximum, some
    /// non-Latin or with characters JSON escapes, and Shorts mixed in.
    @Test(
        "13 full months fit the budget: 45 KB on tvOS, 75 KB on iPhone",
        arguments: [(RecapLimits.tv, 45_000), (.phone, 75_000)])
    func sizeBudget(limits: RecapLimits, maxBytes: Int) throws {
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
                            video: String(format: "vid%05dx%02d", video, offset),
                            channel: String(format: "UC%022d", channel), channelTitle: channelTitle(channel),
                            title: videoTitle(video), watch: 2400, listen: 1200, play: true, at: ended))
                    if n % 5 == 0 {
                        store.record(slice(video: "short\(n)", watch: 60, play: true, isShort: true, at: ended))
                    }
                }
            }
        }
        store.persistNow()
        let data = try #require(defaults.data(forKey: WatchStatsStore.monthsKey))
        #expect(store.months.count == limits.months)
        #expect(store.months.values.allSatisfy { $0.channels.count == limits.channelsPerMonth })
        #expect(store.months.values.allSatisfy { $0.videos.count == limits.videosPerMonth })
        #expect(
            store.months.values.allSatisfy { month in
                month.channels.values.allSatisfy { $0.title.utf8.count > WatchStatsStore.maxChannelTitleBytes - 4 }
            })
        #expect(data.count <= maxBytes, "\(data.count) bytes")
    }

    @Test("titles are cut to their byte cap at a whole character")
    func titlesCutAtCharacters() throws {
        let store = makeStore().store
        let longChannel = String(repeating: "é", count: 40)  // 2 bytes each
        let longTitle = String(repeating: "日", count: 40)  // 3 bytes each
        store.record(slice(channelTitle: longChannel, title: longTitle, at: date(2026, 6, 1)))
        let month = try #require(store.months["2026-06"])
        #expect(month.channels["UC1"]?.title == String(repeating: "é", count: WatchStatsStore.maxChannelTitleBytes / 2))
        #expect(month.videos["v1"]?.title == String(repeating: "日", count: WatchStatsStore.maxVideoTitleBytes / 3))
        #expect(month.videos["v1"]?.channelTitle == month.channels["UC1"]?.title)
    }
}
