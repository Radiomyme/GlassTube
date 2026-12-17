import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - TVHomeFeedFailedRowTests
//
// A row whose request fails is reported in `failedRows` (Home shows a Try Again card in its
// place) and `retry` loads that row alone again.

@Suite("tvOS Home feed: failed rows and retry")
@MainActor
struct TVHomeFeedFailedRowTests {

    private func settle(until condition: () -> Bool) async {
        for _ in 0..<500 where !condition() { await Task.yield() }
    }

    private func shorts(_ ids: [String]) -> VideoGroup {
        VideoGroup(
            title: "Shorts",
            videos: ids.map { Video(id: $0, title: $0, channelTitle: "c", channelId: "c", isShort: true) })
    }

    @Test("A failed Shorts request is reported, and retry brings the row back")
    func shortsFailThenRetry() async {
        let mock = MockInnerTubeAPI()
        mock.shortsError = URLError(.notConnectedToInternet)
        let vm = TVHomeFeedViewModel(api: mock, localHistory: { [] })
        defer { vm.cancel() }
        await vm.updateAuthToken(nil)
        await settle { vm.failedRows.contains(.shorts) }
        #expect(vm.failedRows == [.shorts])
        #expect(!vm.feed.rows.contains { $0.kind == .shorts })

        mock.shortsError = nil
        mock.shortsResult = shorts(["s1", "s2"])
        vm.retry(.shorts)
        #expect(vm.retryingRows == [.shorts])
        await settle { vm.retryingRows.isEmpty }
        #expect(vm.failedRows.isEmpty)
        #expect(vm.feed.rows.first { $0.kind == .shorts }?.videos.map(\.id) == ["s1", "s2"])
    }

    @Test("A retry that fails again keeps the row reported")
    func retryFailsAgain() async {
        let mock = MockInnerTubeAPI()
        mock.shortsError = URLError(.timedOut)
        let vm = TVHomeFeedViewModel(api: mock, localHistory: { [] })
        defer { vm.cancel() }
        await vm.updateAuthToken(nil)
        await settle { vm.failedRows.contains(.shorts) }

        vm.retry(.shorts)
        await settle { vm.retryingRows.isEmpty }
        #expect(vm.failedRows == [.shorts])
    }

    @Test("Rows that answered aren't reported")
    func nothingFailed() async {
        let mock = MockInnerTubeAPI()
        mock.shortsResult = shorts(["s1"])
        let vm = TVHomeFeedViewModel(api: mock, localHistory: { [] })
        defer { vm.cancel() }
        await vm.updateAuthToken(nil)
        await settle { vm.feed.rows.contains { $0.kind == .shorts } }
        #expect(vm.failedRows.isEmpty)
    }
}
