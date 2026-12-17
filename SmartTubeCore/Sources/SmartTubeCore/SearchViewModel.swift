import Foundation
import Observation
import os

private let searchLog = Logger(subsystem: appSubsystem, category: "Search")

// MARK: - SearchViewModel

@MainActor
@Observable
public final class SearchViewModel {

    public var query: String = ""
    public var filter: SearchFilter = .default
    public private(set) var results: [Video] = []
    /// What Settings leave out of search results (`FeedFilter`): `displayedResults` doesn't
    /// show it.
    public var feedFilter = FeedFilter()
    public var displayedResults: [Video] { feedFilter.apply(results) }
    public private(set) var suggestions: [String] = []
    public private(set) var history: [SearchHistoryEntry] = []
    public private(set) var isLoading: Bool = false
    public var error: Error?

    private let api: any InnerTubeAPIProtocol
    private let historyStore: SearchHistoryStore
    private var nextPageToken: String?
    private(set) var searchTask: Task<Void, Never>?  // internal for tests
    /// Bumped by every new search: a replaced search may still answer, and must then leave
    /// the results, page token and spinner to the newer one.
    private var searchGeneration = 0
    /// What the results shown or loading are for, and when that search started.
    private var searched: StartedSearch?
    /// The query of the last search run (submitted or refiltered), `nil` before any: a view
    /// tells "searched and found nothing" from "not searched yet" with it.
    public var searchedQuery: String? { searched?.query }
    /// Submitting a query runs it again moments after the typing debounce did, or the other way
    /// round. A repeat within this window keeps the results; a later one refreshes them.
    private static let repeatWindow: TimeInterval = 5 * 60
    private var suggestTask: Task<Void, Never>?
    private var hideObserverTasks: [Task<Void, Never>] = []

    private static let recommendedTerms: [String] = [
        "new music", "news today", "cooking recipes", "travel vlog",
        "programming tutorial", "workout", "movie trailer", "lofi hip hop",
        "documentary", "gaming highlights",
    ]

    public init(api: any InnerTubeAPIProtocol, historyStore: SearchHistoryStore = .shared) {
        self.api = api
        self.historyStore = historyStore
        suggestions = Self.recommendedTerms
        Task { await loadHistory() }
        observeFeedHideNotifications()
    }

    /// Call from `.task(id: query)` in the view to debounce live suggestions.
    /// When `q` is empty, restores the recommended terms immediately.
    public func updateSuggestions(for q: String) async {
        searchLog.debug("[Suggestions] updateSuggestions q='\(q, privacy: .private)'")
        if q.isEmpty {
            searchLog.debug("[Suggestions] empty query — restoring recommendedTerms")
            // An answer still on its way would bring back the cleared query's suggestions.
            suggestTask?.cancel()
            suggestions = Self.recommendedTerms
            return
        }
        try? await Task.sleep(for: .milliseconds(300))
        guard !Task.isCancelled else {
            searchLog.debug("[Suggestions] cancelled before fetch")
            return
        }
        fetchSuggestions(for: q)
    }

    /// Runs the search for `query`. `recordHistory: false` for live results while typing,
    /// so partial queries don't end up in the search history.
    public func search(recordHistory: Bool = true) {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        if recordHistory {
            Task { await recordSearch(trimmed) }
        }
        guard !repeatsLastSearch(trimmed) else { return }
        searched = StartedSearch(query: trimmed, filter: filter, startedAt: Date())
        results = []
        nextPageToken = nil
        searchTask?.cancel()
        searchGeneration += 1
        searchTask = Task { await performSearch(query: trimmed, filter: filter) }
    }

    /// Cancel in the search field: the search on screen goes, with its results, and the
    /// recent searches show again. A search still loading is dropped.
    public func clearResults() {
        searchTask?.cancel()
        searchTask = nil
        searchGeneration += 1
        searched = nil
        results = []
        nextPageToken = nil
        error = nil
        isLoading = false
    }

    private struct StartedSearch {
        let query: String
        let filter: SearchFilter
        let startedAt: Date
    }

    /// Whether `query` is the search shown or loading. A failed search, or one that showed
    /// nothing, is never a repeat: its Try Again must run it again.
    private func repeatsLastSearch(_ query: String) -> Bool {
        guard error == nil, isLoading || !displayedResults.isEmpty, let searched, searched.query == query,
            searched.filter == filter
        else { return false }
        return Date().timeIntervalSince(searched.startedAt) < Self.repeatWindow
    }

    // MARK: - History management

    public func loadHistory() async {
        history = await historyStore.all
    }

    private func recordSearch(_ query: String) async {
        await historyStore.add(query)
        history = await historyStore.all
    }

    /// Searches again with `newFilter`. With the field cleared, the search on screen is run
    /// again and its query put back, so the results and the filter chips always match.
    public func applyFilter(_ newFilter: SearchFilter) {
        filter = newFilter
        var trimmed = query.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty, let previous = searched?.query {
            query = previous
            trimmed = previous
        }
        guard !trimmed.isEmpty else { return }
        searched = StartedSearch(query: trimmed, filter: filter, startedAt: Date())
        results = []
        nextPageToken = nil
        searchTask?.cancel()
        searchGeneration += 1
        searchTask = Task { await performSearch(query: trimmed, filter: filter) }
    }

    public func loadMore() {
        guard let token = nextPageToken, !isLoading else { return }
        // Set before the task runs: the grid's last two lines can both ask in one layout pass.
        isLoading = true
        // The search shown, not the field: it may have been cleared or edited since.
        let shownQuery = searched?.query ?? query
        searchTask = Task { await performSearch(query: shownQuery, continuationToken: token, filter: filter) }
    }

    /// Fetches a page of results, and the next one while a page adds no shown result, up to
    /// `VideoPaging.maxHiddenPagesInARow` pages in a row (`hiddenPages` counts them).
    private func performSearch(
        query: String, continuationToken: String? = nil, filter: SearchFilter = .default, hiddenPages: Int = 0
    ) async {
        let generation = searchGeneration
        isLoading = true
        defer { if generation == searchGeneration { isLoading = false } }
        if continuationToken == nil { error = nil }
        do {
            let group = try await retryWithBackoff(label: "SearchVM") {
                try await api.search(query: query, continuationToken: continuationToken, filter: filter)
            }
            guard generation == searchGeneration else { return }
            if continuationToken == nil { results = [] }
            let shownBefore = displayedResults.count
            results.appendNew(group.videos)
            nextPageToken = group.nextPageToken
            // A page whose results are all hidden adds no card, so no card asks for the next.
            if displayedResults.count == shownBefore, hiddenPages + 1 < VideoPaging.maxHiddenPagesInARow,
                let next = nextPageToken, !Task.isCancelled
            {
                await performSearch(query: query, continuationToken: next, filter: filter, hiddenPages: hiddenPages + 1)
            }
        } catch {
            if !Task.isCancelled, generation == searchGeneration { self.error = error }
        }
    }

    private func fetchSuggestions(for query: String) {
        searchLog.debug("[Suggestions] fetching for q='\(query, privacy: .private)'")
        suggestTask?.cancel()
        suggestTask = Task {
            do {
                let s = try await api.fetchSearchSuggestions(query: query)
                guard !Task.isCancelled else {
                    searchLog.debug("[Suggestions] cancelled after fetch")
                    return
                }
                let result = s.isEmpty ? Self.recommendedTerms : s
                searchLog.debug("[Suggestions] showing \(result.count, privacy: .public) suggestions")
                suggestions = result
            } catch {
                searchLog.error("[Suggestions] fetch failed: \(error.localizedDescription, privacy: .public)")
                if !Task.isCancelled { suggestions = Self.recommendedTerms }
            }
        }
    }

    // MARK: - Feed hide handling

    private func observeFeedHideNotifications() {
        hideObserverTasks.append(
            observeNotifications(named: .hideVideoFromFeed, for: self) { owner, note in
                guard let videoId = note.userInfo?["videoId"] as? String else { return }
                owner.results.removeAll { $0.id == videoId }
            })
        hideObserverTasks.append(
            observeNotifications(named: .hideChannelFromFeed, for: self) { owner, note in
                guard let channelId = note.userInfo?["channelId"] as? String else { return }
                owner.results.removeAll { $0.channelId == channelId }
            })
    }
}
