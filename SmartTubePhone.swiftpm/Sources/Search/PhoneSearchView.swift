import SmartTubeKit
import SwiftUI

/// Search: recent searches until one is made, then the results, which page on as they scroll.
struct PhoneSearchView: View {
    @Environment(SearchViewModel.self) private var search
    @Environment(\.playVideo) private var play

    var body: some View {
        @Bindable var search = search
        NavigationStack {
            List {
                if search.results.isEmpty && !search.isLoading {
                    ForEach(search.history) { entry in
                        Button {
                            search.query = entry.query
                            search.search()
                        } label: {
                            Label(entry.query, systemImage: "clock.arrow.circlepath")
                        }
                    }
                }
                ForEach(search.displayedResults) { video in
                    Button { play(video) } label: { VideoListRow(video: video) }
                        .buttonStyle(.plain)
                        .onAppear {
                            if video.id == search.displayedResults.last?.id { search.loadMore() }
                        }
                }
            }
            .listStyle(.plain)
            .overlay {
                if search.isLoading && search.results.isEmpty { ProgressView() }
            }
            .navigationTitle("Search")
            .searchable(text: $search.query, prompt: "Search YouTube")
            .onSubmit(of: .search) { search.search() }
            .task { await search.loadHistory() }
        }
    }
}
