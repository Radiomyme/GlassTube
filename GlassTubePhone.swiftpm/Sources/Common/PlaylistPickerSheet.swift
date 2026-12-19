import GlassTubeKit
import SwiftUI

/// The account's playlists, to copy, move or save a video into one.
struct PlaylistPickerSheet: View {
    enum Mode {
        case copy, move, save
    }

    let mode: Mode
    let video: Video
    /// The playlist the video is listed in: left out, and emptied of the video on a move.
    let sourcePlaylistId: String?
    let api: any InnerTubeAPIProtocol
    let onFinished: (Result<PlaylistInfo, Error>) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var playlists: [PlaylistInfo] = []
    @State private var isLoading = true
    @State private var isSubmitting = false
    @State private var loadErrorMessage: String?

    var body: some View {
        NavigationStack {
            Group {
                if isLoading {
                    ProgressView()
                } else if let loadErrorMessage {
                    ContentUnavailableView(
                        "Could Not Load Playlists", systemImage: AppSymbol.warningOutline,
                        description: Text(loadErrorMessage))
                } else if playlists.isEmpty {
                    ContentUnavailableView("No Playlists", systemImage: AppSymbol.playlistEmpty)
                } else {
                    List(playlists) { playlist in
                        Button {
                            select(playlist)
                        } label: {
                            LabeledContent(playlist.title) {
                                if let count = playlist.videoCount { Text("\(count)") }
                            }
                        }
                        .disabled(isSubmitting)
                    }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", role: .cancel) { dismiss() }
                        .keyboardShortcut(.cancelAction)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationSizing(.form)
        .task { await load() }
    }

    private var title: LocalizedStringKey {
        switch mode {
        case .copy: "Copy to Playlist"
        case .move: "Move to Playlist"
        case .save: "Save to Playlist"
        }
    }

    private func load() async {
        do {
            var fetched = try await api.fetchUserPlaylists()
            if let sourcePlaylistId { fetched.removeAll { $0.id == sourcePlaylistId } }
            playlists = fetched
        } catch {
            loadErrorMessage = error.localizedDescription
        }
        isLoading = false
    }

    /// Adds the video, then on a move takes it out of the playlist it came from, as on Apple TV.
    private func select(_ playlist: PlaylistInfo) {
        isSubmitting = true
        Task {
            do {
                try await api.addToPlaylist(playlistId: playlist.id, videoId: video.id)
                if playlist.id == HomeFeedComposer.watchLaterPlaylistID {
                    WatchLaterMembershipStore.shared.markSaved(video, setVideoId: nil)
                }
                if mode == .move, let sourcePlaylistId, let setVideoId = video.setVideoId {
                    try await api.removeFromPlaylist(playlistId: sourcePlaylistId, setVideoId: setVideoId)
                    if sourcePlaylistId == HomeFeedComposer.watchLaterPlaylistID {
                        WatchLaterMembershipStore.shared.markRemoved(video.id, entryToken: setVideoId)
                    }
                    NotificationCenter.default.post(
                        name: .playlistEntryRemoved, object: nil,
                        userInfo: ["playlistId": sourcePlaylistId, "setVideoId": setVideoId])
                }
                onFinished(.success(playlist))
            } catch {
                onFinished(.failure(error))
            }
            dismiss()
        }
    }
}
