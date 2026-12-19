import Foundation
import Testing

@testable import GlassTubeCore
@testable import GlassTubeKit

// MARK: - The player's watch and listening time (Recap)
//
// A player on a scratch `LocalProfile`, with Watch History and "Learn From What I Watch" on.
// The tests call `noteWatchTick(at:isPlaying:)` themselves, one tick a second: the time
// observer only ticks while an item plays, which the tests' players never do.

@MainActor
private struct WatchStatsHarness {
    static let when = Date(timeIntervalSince1970: 1_780_000_000)

    let defaults = scratchDefaults("WatchStatsHook")
    let profile: LocalProfile
    let vm: PlaybackViewModel
    private let start = ContinuousClock.now
    private var elapsed: Duration = .zero

    init(
        history: AppSettings.HistoryState = .enabled, personalization: Bool = true,
        api: any InnerTubeAPIProtocol = FakePlaybackAPI()
    ) {
        profile = LocalProfile(
            stats: WatchStatsStore(defaults: defaults, now: { Self.when }),
            feedback: LocalFeedbackStore(defaults: defaults),
            channelGenres: ChannelGenreStore(defaults: defaults),
            history: LocalWatchHistoryStore(defaults: defaults),
            followedChannelIDs: { [] }, defaults: defaults, now: { Self.when })
        var settings = AppSettings()
        settings.historyState = history
        settings.personalizationEnabled = personalization
        settings.sponsorBlockEnabled = false
        settings.tvVideoCodec = .h264
        vm = PlaybackViewModel(
            api: api, preloadCache: FakePreloadCache(), settings: settings,
            feedback: LocalFeedbackStore(defaults: defaults), profile: profile)
        vm.upNextCountdownSeconds = 0
    }

    /// `seconds` of playback: a tick a second, the first one only starting the meter.
    mutating func play(seconds: Int) {
        for _ in 0...seconds {
            vm.noteWatchTick(at: start + elapsed, isPlaying: true)
            elapsed += .seconds(1)
        }
        // A pause between two stretches: the gap isn't credited.
        vm.noteWatchTick(at: start + elapsed, isPlaying: false)
        elapsed += .seconds(60)
    }

    /// Every month's totals, added up.
    var total: RecapMonth {
        profile.stats.months.values.reduce(into: RecapMonth()) { sum, month in
            sum.watchSeconds += month.watchSeconds
            sum.listenSeconds += month.listenSeconds
            sum.shortsSeconds += month.shortsSeconds
            sum.plays += month.plays
            sum.shortsPlays += month.shortsPlays
            sum.channels.merge(month.channels) { first, _ in first }
            sum.videos.merge(month.videos) { first, _ in first }
        }
    }

    /// The statistics as a fresh store reads them back from the defaults.
    var saved: RecapMonth {
        WatchStatsStore(defaults: defaults, now: { Self.when }).months.values.reduce(into: RecapMonth()) { sum, month in
            sum.watchSeconds += month.watchSeconds
            sum.listenSeconds += month.listenSeconds
        }
    }

    var savedWatchSeconds: Int { saved.watchSeconds }

    /// The settings changed in the middle of playback, as a settings change hands them over.
    func change(_ edit: (inout AppSettings) -> Void) {
        var settings = vm.settings
        edit(&settings)
        vm.updateSettings(settings)
    }

    static func video(_ id: String, channelId: String = "UC1") -> Video {
        Video(id: id, title: "Title \(id)", channelTitle: "Channel", channelId: channelId)
    }
}

@Suite("Player watch and listening time")
@MainActor
struct WatchStatsHookTests {
    @Test("A video playing on screen is watched")
    func watching() {
        var harness = WatchStatsHarness()
        harness.vm.beginWatchSession(for: WatchStatsHarness.video("w1"))

        harness.play(seconds: 10)
        harness.vm.flushWatchStats()

        #expect(harness.total.watchSeconds == 10)
        #expect(harness.total.listenSeconds == 0)
        #expect(harness.total.channels["UC1"]?.seconds == 10)
    }

    @Test("Audio-only mode is listening")
    func audioOnlyIsListening() {
        var harness = WatchStatsHarness()
        harness.vm.isAudioOnlyMode = true
        harness.vm.beginWatchSession(for: WatchStatsHarness.video("a1"))

        harness.play(seconds: 10)
        harness.vm.flushWatchStats()

        #expect(harness.total.watchSeconds == 0)
        #expect(harness.total.listenSeconds == 10)
        #expect(harness.total.channels["UC1"]?.listenSeconds == 10)
    }

    @Test("Background playback is listening, and watching again with Picture in Picture")
    func backgroundAndPictureInPicture() {
        var harness = WatchStatsHarness()
        harness.vm.beginWatchSession(for: WatchStatsHarness.video("b1"))
        harness.play(seconds: 5)

        // What played on screen is handed over and written as watched before listening starts.
        harness.vm.continueInBackground()
        #expect(harness.total.watchSeconds == 5)
        #expect(harness.saved.watchSeconds == 5)
        #expect(harness.saved.listenSeconds == 0)

        harness.play(seconds: 10)
        harness.vm.setPictureInPicture(true)
        harness.play(seconds: 6)
        harness.vm.flushWatchStats()

        #expect(harness.vm.watchMode == .watching)
        #expect(harness.total.listenSeconds == 10)
        #expect(harness.total.watchSeconds == 11)

        harness.vm.setPictureInPicture(false)
        #expect(harness.vm.watchMode == .listening)
        harness.vm.handleForeground()
        #expect(harness.vm.watchMode == .watching)
    }

    @Test("The Shorts player counts its videos as Shorts, out of the channel tallies")
    func shorts() {
        var harness = WatchStatsHarness()
        harness.vm.markAsShortsPlayer()
        harness.vm.beginWatchSession(for: WatchStatsHarness.video("s1"))

        harness.play(seconds: 8)
        harness.vm.flushWatchStats()

        #expect(harness.total.shortsSeconds == 8)
        #expect(harness.total.shortsPlays == 1)
        #expect(harness.total.watchSeconds == 0)
        #expect(harness.total.channels.isEmpty)
        #expect(harness.total.videos.isEmpty)
    }

    @Test("A video already playing when the Shorts player is marked counts as a Short from then on")
    func markingAfterBegin() {
        var harness = WatchStatsHarness()
        harness.vm.beginWatchSession(for: WatchStatsHarness.video("s2"))

        harness.vm.markAsShortsPlayer()
        harness.play(seconds: 6)
        harness.vm.flushWatchStats()

        #expect(harness.vm.watchRecorder.context?.isShort == true)
        #expect(harness.total.shortsSeconds == 6)
    }

    @Test("Stopping hands the seconds over and writes them at once")
    func stopFlushesAndPersists() {
        var harness = WatchStatsHarness()
        harness.vm.beginWatchSession(for: WatchStatsHarness.video("p1"))
        harness.play(seconds: 10)
        // The first slice is written; the next ones wait a minute (the store's clock stands still).
        harness.vm.flushWatchStats()
        harness.play(seconds: 5)
        #expect(harness.savedWatchSeconds == 10)

        harness.vm.stop()

        #expect(harness.total.watchSeconds == 15)
        #expect(harness.savedWatchSeconds == 15)
    }

    @Test("Closing the player hands the seconds over and writes them")
    func closeFlushesAndPersists() {
        var harness = WatchStatsHarness()
        harness.vm.beginWatchSession(for: WatchStatsHarness.video("c1"))
        harness.play(seconds: 10)
        harness.vm.flushWatchStats()
        harness.play(seconds: 7)

        harness.vm.close()

        #expect(harness.total.watchSeconds == 17)
        #expect(harness.savedWatchSeconds == 17)
    }

    @Test("Suspending and going to the background hand the seconds over")
    func suspendAndBackgroundFlush() {
        var harness = WatchStatsHarness()
        harness.vm.beginWatchSession(for: WatchStatsHarness.video("g1"))
        harness.play(seconds: 4)

        // The first slice is written; the next ones wait a minute (the store's clock stands still).
        harness.vm.flushWatchStats()
        harness.play(seconds: 2)
        #expect(harness.savedWatchSeconds == 4)

        harness.vm.suspend()
        #expect(harness.total.watchSeconds == 6)
        #expect(harness.savedWatchSeconds == 6)

        harness.play(seconds: 3)
        harness.vm.handleBackground()
        #expect(harness.total.watchSeconds == 9)
        #expect(harness.savedWatchSeconds == 9)
    }

    @Test("The end of the video hands its seconds over")
    func playbackEndFlushes() {
        var harness = WatchStatsHarness()
        // Looping: no autoplay task starts.
        harness.change { $0.loopEnabled = true }
        harness.vm.beginWatchSession(for: WatchStatsHarness.video("e1"))
        harness.play(seconds: 9)
        #expect(harness.total.watchSeconds == 0)

        harness.vm.handlePlaybackEnd()

        #expect(harness.total.watchSeconds == 9)
    }

    @Test("Turning Watch History off in the middle of a video stops the measuring")
    func historyTurnedOffMidSession() {
        var harness = WatchStatsHarness()
        harness.vm.beginWatchSession(for: WatchStatsHarness.video("o1"))
        harness.play(seconds: 5)
        harness.vm.flushWatchStats()

        harness.change { $0.historyState = .disabled }
        harness.play(seconds: 40)
        harness.vm.stop()

        #expect(harness.total.watchSeconds == 5)
    }

    @Test("Turning Learn From What I Watch off in the middle of a video stops the measuring")
    func personalizationTurnedOffMidSession() {
        var harness = WatchStatsHarness()
        harness.vm.beginWatchSession(for: WatchStatsHarness.video("o2"))
        harness.play(seconds: 5)
        harness.vm.flushWatchStats()

        harness.change { $0.personalizationEnabled = false }
        harness.play(seconds: 40)
        harness.vm.stop()

        #expect(harness.total.watchSeconds == 5)
    }

    @Test("Nothing is measured with Watch History off")
    func historyOff() {
        var harness = WatchStatsHarness(history: .disabled)
        harness.vm.beginWatchSession(for: WatchStatsHarness.video("h1"))

        harness.play(seconds: 40)
        harness.vm.stop()

        #expect(harness.profile.stats.months.isEmpty)
        #expect(harness.profile.stats.countingSince == nil)
    }

    @Test("Nothing is measured with Learn From What I Watch off")
    func personalizationOff() {
        var harness = WatchStatsHarness(personalization: false)
        harness.vm.beginWatchSession(for: WatchStatsHarness.video("l1"))

        harness.play(seconds: 40)
        harness.vm.stop()

        #expect(harness.profile.stats.months.isEmpty)
    }

    @Test("The player's answer gives the channel its genre, once per video")
    func genreFromPlayerAnswer() {
        let harness = WatchStatsHarness()
        let video = WatchStatsHarness.video("m1", channelId: "UCmusic")
        harness.vm.beginWatchSession(for: video)
        let info = PlayerInfo(
            video: video, formats: [], hlsURL: nil, dashURL: nil, captionTracks: [], trackingURLs: nil,
            endCards: [], signals: ContentSignals(category: "Music"))

        harness.vm.playerInfo = info
        let first = harness.profile.channelGenres.genre(for: "UCmusic")
        harness.vm.playerInfo = info

        #expect(first?.genre == .music)
        #expect(harness.profile.channelGenres.genre(for: "UCmusic") == first)
        #expect(harness.vm.genreNotedVideoId == "m1")
    }

    @Test("The player's answer keeps the channel ID, length and Short the feed's video knew")
    func answerKeepsFeedMetadata() {
        let harness = WatchStatsHarness()
        let feedVideo = Video(
            id: "k1", title: "Feed", channelTitle: "Channel", channelId: "UCfeed", duration: 40, isShort: true)
        harness.vm.beginWatchSession(for: feedVideo)

        harness.vm.playerInfo = PlayerInfo(
            video: Video(id: "k1", title: "Answer", channelTitle: "Channel"), formats: [], hlsURL: nil,
            dashURL: nil, captionTracks: [], trackingURLs: nil, endCards: [])

        let context = harness.vm.watchRecorder.context
        #expect(context?.title == "Answer")
        #expect(context?.channelKey == "UCfeed")
        #expect(context?.duration == 40)
        #expect(context?.isShort == true)
    }

    @Test("A player answer for another video changes nothing")
    func staleAnswerIgnored() {
        let harness = WatchStatsHarness()
        harness.vm.beginWatchSession(for: WatchStatsHarness.video("now"))

        harness.vm.playerInfo = PlayerInfo(
            video: WatchStatsHarness.video("stale", channelId: "UCstale"), formats: [], hlsURL: nil, dashURL: nil,
            captionTracks: [], trackingURLs: nil, endCards: [], signals: ContentSignals(category: "Music"))

        #expect(harness.vm.watchRecorder.context?.videoId == "now")
        #expect(harness.profile.channelGenres.genre(for: "UCstale") == nil)
    }

    @Test("No genre is noted with Learn From What I Watch off")
    func noGenreWhenOff() {
        let harness = WatchStatsHarness(personalization: false)
        let video = WatchStatsHarness.video("m2", channelId: "UCoff")
        harness.vm.beginWatchSession(for: video)

        harness.vm.playerInfo = PlayerInfo(
            video: video, formats: [], hlsURL: nil, dashURL: nil, captionTracks: [], trackingURLs: nil,
            endCards: [], signals: ContentSignals(category: "Music"))

        #expect(harness.profile.channelGenres.genre(for: "UCoff") == nil)
    }
}

// load() writes the shared queue store's playing index.
extension CurrentQueueStoreSharedSuites {
    @Suite("Player watch time across loads")
    @MainActor
    struct WatchStatsLoadTests {
        @Test("Loading another video hands the last one's seconds over under its own ID")
        func loadReplaceFlushesOldVideo() async {
            var harness = WatchStatsHarness()
            harness.vm.load(video: WatchStatsHarness.video("old"))
            await harness.vm.session.loadTask?.value
            harness.play(seconds: 12)

            harness.vm.load(video: WatchStatsHarness.video("new"))

            #expect(harness.total.videos["old"]?.seconds == 12)
            #expect(harness.total.videos["new"] == nil)
            #expect(harness.profile.history.entries.first { $0.video.id == "old" }?.watchedSeconds == 12)
            #expect(harness.vm.watchRecorder.context?.videoId == "new")
            await harness.vm.session.loadTask?.value
        }
    }
}
