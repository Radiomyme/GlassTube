import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - TVHomeFeedHistoryOffTests
//
// With Watch History off, no video this device watched seeds a related-video request: the
// anonymous `/next` would send what was watched here.

@Suite("tvOS Home feed with Watch History off")
@MainActor
struct TVHomeFeedHistoryOffTests {

    @Test("Signed out with Watch History off: no related-video request at all")
    func signedOutHistoryOff() async {
        let (profile, history) = seededHomeProfile(10)
        let mock = homeSuggestionsMock(history)
        let vm = makeHomeViewModel(api: mock, localHistory: { profile.history.videos }, profile: profile)
        vm.historyEnabled = false
        defer { vm.cancel() }
        await vm.updateAuthToken(nil)
        await waitForTasks { vm.loadedAt != nil && !vm.isFillingRecommended }

        #expect(mock.calls.filter { $0.method == "fetchNextInfo" }.isEmpty)
        #expect(!vm.feed.rows.contains { $0.kind == .forYou || $0.kind == .becauseYouWatch })
    }

    @Test("Signed in with Watch History off: only the account's history seeds Recommended's picks")
    func signedInHistoryOff() async {
        let (profile, history) = seededHomeProfile(4)
        let mock = homeSuggestionsMock(history)
        let account = Video(id: "acc1", title: "acc1", channelTitle: "a", channelId: "a")
        mock.historyResult = VideoGroup(title: "History", videos: [account])
        mock.relatedResults["acc1"] = [Video(id: "accRel", title: "accRel", channelTitle: "o", channelId: "o")]
        let vm = makeHomeViewModel(api: mock, localHistory: { profile.history.videos }, profile: profile)
        vm.historyEnabled = false
        defer { vm.cancel() }
        await vm.updateAuthToken("token")
        await waitForTasks { vm.loadedAt != nil && !vm.isFillingRecommended }

        #expect(homeSeedLookups(mock, history).isEmpty)
        let lookedUp = mock.calls.filter { $0.method == "fetchNextInfo" }.compactMap(\.args.first)
        #expect(lookedUp.contains("acc1"))
        #expect(!vm.feed.rows.contains { $0.kind == .forYou || $0.kind == .becauseYouWatch })
    }
}
