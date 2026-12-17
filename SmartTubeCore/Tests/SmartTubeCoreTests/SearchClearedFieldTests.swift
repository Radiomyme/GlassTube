import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - SearchClearedFieldTests
//
// On iPhone the results stay on screen when the search field is cleared. A filter chosen
// then must apply to those results, and paging must go on with their query.

@Suite("SearchViewModel — cleared field")
@MainActor
struct SearchClearedFieldTests {
    private func makeViewModel(_ mock: MockInnerTubeAPI) -> SearchViewModel {
        SearchViewModel(api: mock, historyStore: SearchHistoryStore(suiteName: scratchSuiteName("test")))
    }

    private func searchCalls(_ mock: MockInnerTubeAPI) -> [[String]] {
        mock.calls.filter { $0.method == "search" }.map(\.args)
    }

    @Test("a filter chosen with the field cleared searches the shown query again")
    func filterRerunsShownSearch() async {
        let mock = MockInnerTubeAPI()
        mock.searchResult = VideoGroup(title: "R", videos: [Video(id: "catvid_AAAA", title: "c", channelTitle: "C")])
        let vm = makeViewModel(mock)
        vm.query = "cats"
        vm.search(recordHistory: false)
        await vm.searchTask?.value

        vm.query = ""
        var filter = SearchFilter()
        filter.uploadDate = .thisWeek
        vm.applyFilter(filter)
        await vm.searchTask?.value

        #expect(searchCalls(mock) == [["cats", "nil"], ["cats", "nil"]])
        #expect(vm.query == "cats")
        #expect(vm.filter.uploadDate == .thisWeek)
        #expect(vm.searchedQuery == "cats")
    }

    @Test("a filter chosen before any search only sets the filter")
    func filterBeforeAnySearch() {
        let mock = MockInnerTubeAPI()
        let vm = makeViewModel(mock)
        var filter = SearchFilter()
        filter.duration = .short
        vm.applyFilter(filter)

        #expect(vm.filter.duration == .short)
        #expect(vm.searchTask == nil)
        #expect(vm.searchedQuery == nil)
        #expect(searchCalls(mock).isEmpty)
    }

    @Test("the next page follows the shown search, not the edited field")
    func loadMoreUsesShownQuery() async {
        let mock = MockInnerTubeAPI()
        mock.searchResult = VideoGroup(
            title: "R", videos: [Video(id: "p1_0000001", title: "a", channelTitle: "C")], nextPageToken: "page2")
        mock.searchPagesByToken = [
            "page2": VideoGroup(title: "R", videos: [Video(id: "p2_0000002", title: "b", channelTitle: "C")])
        ]
        let vm = makeViewModel(mock)
        vm.query = "cats"
        vm.search(recordHistory: false)
        await vm.searchTask?.value

        vm.query = ""
        vm.loadMore()
        await vm.searchTask?.value

        #expect(searchCalls(mock).last == ["cats", "page2"])
        #expect(vm.results.map(\.id) == ["p1_0000001", "p2_0000002"])
    }

    @Test("Cancel drops the results and the search, so the recent searches show again")
    func clearResultsDropsTheSearch() async {
        let mock = MockInnerTubeAPI()
        mock.searchResult = VideoGroup(
            title: "R", videos: [Video(id: "catvid_AAAA", title: "c", channelTitle: "C")], nextPageToken: "page2")
        let vm = makeViewModel(mock)
        vm.query = "cats"
        vm.search(recordHistory: false)
        await vm.searchTask?.value

        vm.query = ""
        vm.clearResults()
        vm.loadMore()

        #expect(vm.results.isEmpty)
        #expect(vm.searchedQuery == nil)
        #expect(vm.isLoading == false)
        #expect(searchCalls(mock) == [["cats", "nil"]])
    }
}
