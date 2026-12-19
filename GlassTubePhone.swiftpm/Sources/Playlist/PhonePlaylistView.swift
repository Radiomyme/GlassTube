import GlassTubeKit
import SwiftUI

/// A playlist's videos; playing one plays the playlist from it. The Current Queue can be
/// cleared here.
struct PhonePlaylistView: View {
    let playlistId: String
    let title: String

    @Environment(\.innerTubeAPI) private var api
    @Environment(\.dismiss) private var dismiss
    @Environment(SettingsStore.self) private var store
    @Environment(PlayerPresenter.self) private var player
    @State private var model = LazyModel<PlaylistViewModel>()
    @State private var confirmsClearQueue = false

    private var vm: PlaylistViewModel { model { PlaylistViewModel(api: api) } }
    private var isQueue: Bool { playlistId == CurrentQueueStore.playlistID }

    var body: some View {
        let videos = vm.displayedVideos
        ScrollView {
            VideoFeed(
                videos: videos, menuContext: .card(playlistId: playlistId), onSelect: play,
                onNearEnd: { if let last = videos.last { vm.loadMoreIfNeeded(lastVideo: last) } })
            if vm.isLoading, !videos.isEmpty { ProgressView().padding() }
        }
        .overlay {
            // Until the first answer, a spinner: `load` starts fetching only after a hop, so a
            // page just pushed would flash its empty state.
            FeedStatus(
                isLoading: vm.isLoading || (!vm.hasLoaded && vm.error == nil), isEmpty: vm.videos.isEmpty,
                error: vm.error,
                emptyTitle: "No videos in this playlist"
            ) { vm.load(playlistId: playlistId, refresh: true) }
        }
        .navigationTitle(title)
        .toolbar {
            if isQueue, !vm.videos.isEmpty {
                Button("Clear Queue", systemImage: AppSymbol.trash, role: .destructive) { confirmsClearQueue = true }
            }
        }
        .confirmationDialog("Clear the queue?", isPresented: $confirmsClearQueue, titleVisibility: .visible) {
            Button("Clear Queue", role: .destructive) {
                Task {
                    await CurrentQueueStore.shared.clear()
                    dismiss()
                }
            }
        }
        .refreshable { vm.load(playlistId: playlistId, refresh: true) }
        .refreshCommand { vm.load(playlistId: playlistId, refresh: true) }
        .onAppear { vm.load(playlistId: playlistId) }
        .onDisappear { vm.cancelLoading() }
        .onChange(of: FeedFilter(store.settings, for: .playlist), initial: true) { _, filter in vm.filter = filter }
    }

    /// The Current Queue plays as it is; another playlist becomes the queue, from the video.
    private func play(_ video: Video) {
        if isQueue {
            player.play(video)
            return
        }
        let videos = vm.displayedVideos
        player.play(video, queue: videos, at: videos.firstIndex { $0.gridID == video.gridID } ?? 0)
    }
}
