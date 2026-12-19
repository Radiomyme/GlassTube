import Foundation
import Testing

@testable import GlassTubeCore

// MARK: - PlaylistReappearTests
//
// The playlist page calls `load` each time it appears. Coming back to a loaded playlist must
// leave a next page on its way alone, and a page just pushed must read as loading, not empty.

@Suite("Playlist page reappearing")
@MainActor
struct PlaylistReappearTests {
    private func group(_ ids: [String], next: String? = nil) -> VideoGroup {
        var group = VideoGroup(title: "Playlist", videos: ids.map { Video(id: $0, title: $0, channelTitle: "c") })
        group.nextPageToken = next
        return group
    }

    @Test("loading the same playlist again keeps its next page loading")
    func reloadKeepsNextPage() async {
        let mock = MockInnerTubeAPI()
        mock.playlistVideosResult = group(["a1", "a2"], next: "page2")
        mock.playlistPagesByToken = ["page2": group(["b1"])]
        var heldPage: CheckedContinuation<Void, Never>?
        mock.playlistVideosGate = { token in
            guard token == "page2" else { return }
            await withCheckedContinuation { heldPage = $0 }
        }
        let vm = PlaylistViewModel(api: mock)
        vm.load(playlistId: "PL1")
        await waitForTasks { !vm.videos.isEmpty && !vm.isLoading }

        vm.loadMoreIfNeeded(lastVideo: vm.videos[1])
        await waitForTasks { heldPage != nil }
        vm.load(playlistId: "PL1")
        heldPage?.resume()
        await waitForTasks { !vm.isLoading }

        #expect(vm.videos.map(\.id) == ["a1", "a2", "b1"])
        #expect(mock.calls.filter { $0.args == ["PL1", "nil"] }.count == 1)
    }

    @Test("a playlist not loaded yet is not loaded, then loaded once it answers")
    func hasLoadedFollowsTheFirstLoad() async {
        let mock = MockInnerTubeAPI()
        mock.playlistVideosResult = group([])
        let vm = PlaylistViewModel(api: mock)
        #expect(!vm.hasLoaded)

        vm.load(playlistId: "PL1")
        #expect(!vm.hasLoaded)
        await waitForTasks { vm.hasLoaded }

        #expect(vm.videos.isEmpty)
        #expect(!vm.isLoading)
    }

    @Test("refreshing reads as not loaded until the new answer")
    func refreshResetsHasLoaded() async {
        let mock = MockInnerTubeAPI()
        mock.playlistVideosResult = group(["a1"])
        let vm = PlaylistViewModel(api: mock)
        vm.load(playlistId: "PL1")
        await waitForTasks { vm.hasLoaded }

        vm.load(playlistId: "PL1", refresh: true)
        #expect(!vm.hasLoaded)
        await waitForTasks { vm.hasLoaded }
        #expect(vm.videos.map(\.id) == ["a1"])
    }
}
