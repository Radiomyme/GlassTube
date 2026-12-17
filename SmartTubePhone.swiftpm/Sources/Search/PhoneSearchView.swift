import SmartTubeKit
import SwiftUI

/// Search: suggestions and recent searches while typing, then the results, which page on as
/// they scroll; the filters (sort, upload date, type, length) are in the toolbar.
struct PhoneSearchView: View {
    private static let historySuggestionCount = 5

    @Environment(SearchViewModel.self) private var search
    @Environment(SettingsStore.self) private var store

    var body: some View {
        @Bindable var search = search
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if !activeFilters.isEmpty { activeFilterChips }
                if search.results.isEmpty && !search.isLoading {
                    recentSearches
                } else {
                    VideoFeed(videos: search.displayedResults, onNearEnd: { search.loadMore() })
                }
            }
            .padding(.vertical, 8)
        }
        .overlay {
            if search.isLoading && search.results.isEmpty { ProgressView() }
        }
        .navigationTitle("Search")
        .toolbar { filterMenu }
        .searchable(text: $search.query, prompt: "Search YouTube")
        .searchSuggestions {
            ForEach(suggestions, id: \.self) { suggestion in
                Label(suggestion, systemImage: AppSymbol.search).searchCompletion(suggestion)
            }
        }
        .onSubmit(of: .search) { search.search() }
        .task(id: search.query) { await search.updateSuggestions(for: search.query) }
        .task { await search.loadHistory() }
        .onChange(of: FeedFilter(store.settings, for: .search), initial: true) { _, filter in
            search.feedFilter = filter
        }
    }

    /// While the field is empty, the recent searches first.
    private var suggestions: [String] {
        guard search.query.isEmpty else { return search.suggestions }
        let recent = search.history.prefix(Self.historySuggestionCount).map(\.query)
        return recent + search.suggestions.filter { !recent.contains($0) }
    }

    private var recentSearches: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(search.history) { entry in
                Button {
                    search.query = entry.query
                    search.search()
                } label: {
                    Label(entry.query, systemImage: AppSymbol.recentSearch)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 12)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                Divider()
            }
        }
        .padding(.horizontal)
    }

    // MARK: - Filters

    private var filterMenu: some View {
        Menu("Filters", systemImage: AppSymbol.filter) {
            filterPicker("Sort by", \.sortOrder, SearchFilter.SortOrder.allCases, label: \.label)
            filterPicker("Upload date", \.uploadDate, SearchFilter.UploadDate.allCases, label: \.label)
            filterPicker("Type", \.type, SearchFilter.VideoType.allCases, label: \.label)
            filterPicker("Duration", \.duration, SearchFilter.Duration.allCases, label: \.label)
        }
    }

    private func filterPicker<Value: Hashable>(
        _ title: String, _ keyPath: WritableKeyPath<SearchFilter, Value>, _ values: [Value],
        label: KeyPath<Value, String>
    ) -> some View {
        Picker(
            LocalizedStringKey(title),
            selection: Binding(
                get: { search.filter[keyPath: keyPath] },
                set: { value in
                    var filter = search.filter
                    filter[keyPath: keyPath] = value
                    search.applyFilter(filter)
                })
        ) {
            ForEach(values, id: \.self) { Text(LocalizedStringKey($0[keyPath: label])).tag($0) }
        }
        .pickerStyle(.menu)
    }

    /// The filters set, each with a chip that clears it.
    private var activeFilterChips: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(activeFilters, id: \.label) { filter in
                    Button {
                        search.applyFilter(filter.cleared)
                    } label: {
                        Label(LocalizedStringKey(filter.label), systemImage: AppSymbol.xmark)
                            .font(.footnote.weight(.medium))
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                }
            }
            .padding(.horizontal)
        }
        .scrollIndicators(.hidden)
    }

    private var activeFilters: [(label: String, cleared: SearchFilter)] {
        let current = search.filter
        var result: [(String, SearchFilter)] = []
        func add<Value: Equatable>(_ keyPath: WritableKeyPath<SearchFilter, Value>, _ none: Value, _ label: String) {
            guard current[keyPath: keyPath] != none else { return }
            var cleared = current
            cleared[keyPath: keyPath] = none
            result.append((label, cleared))
        }
        add(\.sortOrder, .relevance, current.sortOrder.label)
        add(\.uploadDate, .anytime, current.uploadDate.label)
        add(\.type, .any, current.type.label)
        add(\.duration, .any, current.duration.label)
        return result
    }
}
