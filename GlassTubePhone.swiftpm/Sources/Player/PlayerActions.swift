import GlassTubeKit
import SwiftUI

/// The actions under the video, scrolling sideways: Like and Dislike (signed out, the likes
/// count only), Previous and Next, Save, Share, Comments, and the player's settings (quality,
/// captions, audio, sleep timer). Speed is in Apple's player, as on Apple TV.
struct PlayerActions: View {
    let vm: PlaybackViewModel
    let video: Video
    let showComments: () -> Void
    @Environment(AuthService.self) private var auth
    @Environment(NoticeCenter.self) private var notices
    @Environment(\.innerTubeAPI) private var api

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                // Voting needs an account: signed out, the likes count alone.
                if auth.isSignedIn {
                    likeButtons
                } else if let likes = vm.voteCounts?.likes {
                    Label {
                        Text(likes, format: .number.notation(.compactName))
                    } icon: {
                        Image(systemName: AppSymbol.thumbsUp)
                    }
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .accessibilityLabel(Text("\(likes) likes"))
                }
                if vm.hasPrevious {
                    pill("Previous", AppSymbol.previousTrack) { vm.playPrevious() }
                }
                if vm.hasNext {
                    pill("Next", AppSymbol.nextTrack) { vm.playNext() }
                }
                if auth.isSignedIn { saveMenu }
                if let url = URL(string: "https://youtu.be/\(video.id)") {
                    ShareLink(item: url, subject: Text(video.title)) {
                        Label("Share", systemImage: AppSymbol.share)
                    }
                    .buttonStyle(.glass)
                    .buttonBorderShape(.capsule)
                    .pillHoverEffect()
                }
                pill("Comments", AppSymbol.comments, action: showComments)
                PlaybackSettingsMenu(vm: vm)
            }
            .controlSize(.small)
            // White on glass: the accent color stays for progress and the selected tab.
            .foregroundStyle(.primary)
            .tint(.primary)
            .padding(.vertical, 2)
        }
        .scrollIndicators(.hidden)
    }

    private var likeButtons: some View {
        HStack(spacing: 0) {
            Button {
                vm.like()
            } label: {
                Label {
                    if let likes = vm.voteCounts?.likes {
                        Text(likes, format: .number.notation(.compactName))
                    } else {
                        Text("Like")
                    }
                } icon: {
                    Image(systemName: vm.likeStatus == .like ? AppSymbol.thumbsUpFilled : AppSymbol.thumbsUp)
                }
            }
            .pillHoverEffect()
            Divider().frame(height: 18)
            Button("Dislike", systemImage: AppSymbol.thumbsDown) { vm.dislike() }
                .labelStyle(.iconOnly)
                .symbolVariant(vm.likeStatus == .dislike ? .fill : .none)
                .pillHoverEffect()
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.capsule)
    }

    private var saveMenu: some View {
        let inWatchLater = WatchLaterMembershipStore.shared.contains(video.id)
        return Menu {
            Button(
                inWatchLater ? "Remove from Watch Later" : "Save to Watch Later", systemImage: AppSymbol.watchLater
            ) {
                toggleWatchLater(saved: inWatchLater)
            }
            Button("Save to Playlist…", systemImage: AppSymbol.addToPlaylist) {
                notices.playlistPicker = .init(mode: .save, video: video, sourcePlaylistId: nil)
            }
        } label: {
            Label("Save", systemImage: inWatchLater ? AppSymbol.watchLaterPlaylist : AppSymbol.addToPlaylist)
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.capsule)
        .pillHoverEffect()
    }

    private func pill(_ title: LocalizedStringKey, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(title, systemImage: symbol, action: action)
            .buttonStyle(.glass)
            .buttonBorderShape(.capsule)
            .pillHoverEffect()
    }

    private func toggleWatchLater(saved: Bool) {
        let video = video
        let store = WatchLaterMembershipStore.shared
        Task {
            do {
                if saved {
                    let listedInWatchLater = video.playlistId == HomeFeedComposer.watchLaterPlaylistID
                    guard let token = store.entryToken(for: video, listedInWatchLater: listedInWatchLater) else {
                        notices.notify(String(localized: "Could Not Remove"), detail: video.title, isError: true)
                        return
                    }
                    try await store.remove(video, entryToken: token, api: api)
                    notices.notify(String(localized: "Removed from Watch Later"), detail: video.title)
                } else {
                    try await store.save(video, api: api)
                    notices.notify(String(localized: "Saved to Watch Later"), detail: video.title)
                }
            } catch {
                let title = saved ? String(localized: "Could Not Remove") : String(localized: "Could Not Save")
                notices.notify(title, detail: error.localizedDescription, isError: true)
            }
        }
    }
}

/// Quality, captions, audio language and the sleep timer.
private struct PlaybackSettingsMenu: View {
    let vm: PlaybackViewModel

    var body: some View {
        Menu {
            if !vm.availableFormats.isEmpty {
                Picker(selection: format) {
                    Text("Auto").tag(UUID?.none)
                    ForEach(vm.availableFormats) { Text($0.qualityLabel).tag(UUID?.some($0.id)) }
                } label: {
                    Label("Quality", systemImage: AppSymbol.quality)
                }
                .pickerStyle(.menu)
            }
            if !vm.availableCaptions.isEmpty {
                Picker(selection: caption) {
                    Text("Off").tag(String?.none)
                    ForEach(vm.availableCaptions.sortedForMenu()) { Text($0.menuTitle).tag(String?.some($0.id)) }
                } label: {
                    Label("Captions", systemImage: AppSymbol.captions)
                }
                .pickerStyle(.menu)
            }
            if vm.availableAudioTracks.count > 1 {
                Picker(selection: audioTrack) {
                    ForEach(vm.availableAudioTracks.sortedForPicker()) { track in
                        Text(track.isOriginal ? String(localized: "\(track.name) (Original)") : track.name)
                            .tag(String?.some(track.id))
                    }
                } label: {
                    Label("Audio Language", systemImage: AppSymbol.audioLanguage)
                }
                .pickerStyle(.menu)
            }
            Picker(selection: sleepTimer) {
                Text("Off").tag(Int?.none)
                ForEach(PlaybackViewModel.sleepTimerOptions, id: \.self) { Text("\($0) min").tag(Int?.some($0)) }
            } label: {
                Label("Sleep Timer", systemImage: AppSymbol.sleepTimer)
            }
            .pickerStyle(.menu)
        } label: {
            Label("Settings", systemImage: AppSymbol.playbackSettings)
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.capsule)
        .pillHoverEffect()
    }

    private var format: Binding<UUID?> {
        Binding(
            get: { vm.selectedFormat?.id },
            set: { id in vm.selectFormat(vm.availableFormats.first { $0.id == id }) })
    }

    private var caption: Binding<String?> {
        Binding(
            get: { vm.selectedCaption?.id },
            set: { id in vm.selectCaption(vm.availableCaptions.first { $0.id == id }) })
    }

    private var audioTrack: Binding<String?> {
        Binding(
            get: { vm.selectedAudioTrack?.id },
            set: { id in vm.selectAudioTrack(vm.availableAudioTracks.first { $0.id == id }) })
    }

    private var sleepTimer: Binding<Int?> {
        Binding(get: { vm.sleepTimerMinutes }, set: { vm.setSleepTimer(minutes: $0) })
    }
}

extension View {
    /// A pointer over a pill (iPad with a trackpad or mouse) lifts it, as the system's own
    /// buttons do.
    func pillHoverEffect() -> some View {
        contentShape(.hoverEffect, .capsule).hoverEffect(.lift)
    }
}
