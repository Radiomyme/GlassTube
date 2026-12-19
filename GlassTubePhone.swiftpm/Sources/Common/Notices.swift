import GlassTubeKit
import SwiftUI

/// What a card's menu answers with: a short notice at the top, or the playlist picker.
@MainActor
@Observable
final class NoticeCenter {
    struct PlaylistPickerRequest: Identifiable {
        let id = UUID()
        let mode: PlaylistPickerSheet.Mode
        let video: Video
        let sourcePlaylistId: String?
    }

    var notice: Notice?
    var playlistPicker: PlaylistPickerRequest?

    func notify(_ title: String, detail: String? = nil, isError: Bool = false) {
        notice = Notice(title: title, detail: detail, isError: isError)
    }
}

struct Notice: Identifiable, Equatable {
    let id = UUID()
    let title: String
    let detail: String?
    let isError: Bool
}

extension View {
    /// Shows `center`'s notices and playlist picker over this view, and hands it to the cards
    /// under it. The player has its own: a sheet from the tabs can't show over it.
    func notices(_ center: NoticeCenter) -> some View {
        modifier(NoticePresenting(center: center))
    }
}

private struct NoticePresenting: ViewModifier {
    @Bindable var center: NoticeCenter
    @Environment(\.innerTubeAPI) private var api

    func body(content: Content) -> some View {
        content
            .environment(center)
            .overlay(alignment: .top) { NoticeBanner(notice: $center.notice) }
            .sheet(item: $center.playlistPicker) { request in
                PlaylistPickerSheet(
                    mode: request.mode, video: request.video, sourcePlaylistId: request.sourcePlaylistId, api: api
                ) { result in
                    switch result {
                    case .success(let playlist):
                        center.notify(
                            String(localized: "Added to Playlist"),
                            detail: String(localized: "\"\(request.video.title)\" was added to \"\(playlist.title)\"."))
                    case .failure(let error):
                        center.notify(
                            String(localized: "Could Not Update Playlist"), detail: error.localizedDescription,
                            isError: true)
                    }
                }
            }
    }
}

/// A notice that slides in from the top and goes after a few seconds, or on a tap.
private struct NoticeBanner: View {
    @Binding var notice: Notice?

    private static let maxWidth: CGFloat = 480

    var body: some View {
        ZStack {
            if let notice {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: notice.isError ? AppSymbol.warning : AppSymbol.checkPassed)
                        .foregroundStyle(notice.isError ? AnyShapeStyle(.yellow) : AnyShapeStyle(.tint))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(notice.title).font(.subheadline.weight(.semibold))
                        if let detail = notice.detail, !detail.isEmpty {
                            Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(12)
                .glassEffect(in: .rect(cornerRadius: 16))
                // A banner, not a bar across a wide window.
                .frame(maxWidth: Self.maxWidth)
                .padding(.horizontal)
                .id(notice.id)
                .transition(.move(edge: .top).combined(with: .opacity))
                .onTapGesture { self.notice = nil }
            }
        }
        .animation(.spring(duration: 0.4), value: notice)
        .task(id: notice?.id) {
            guard let current = notice else { return }
            try? await Task.sleep(for: current.isError ? .seconds(6) : .seconds(3))
            guard !Task.isCancelled, notice?.id == current.id else { return }
            notice = nil
        }
    }
}
