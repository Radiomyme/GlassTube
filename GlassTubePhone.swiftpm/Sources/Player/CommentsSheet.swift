import GlassTubeKit
import SwiftUI

/// The video's comments, page by page, with their replies one tap away.
struct CommentsList: View {
    let comments: CommentsController
    let videoId: String

    var body: some View {
        List {
            ForEach(comments.comments) { comment in
                CommentThread(comment: comment, replies: comments.replies(of: comment))
                    .onAppear { if comment.id == comments.comments.last?.id { comments.loadMore() } }
            }
            .listRowBackground(Color.clear)
            if comments.isLoading { ProgressView().frame(maxWidth: .infinity).listRowBackground(Color.clear) }
        }
        .listStyle(.plain)
        .overlay {
            if comments.comments.isEmpty, !comments.isLoading {
                if comments.failed {
                    ContentUnavailableView {
                        Label("Couldn't Load Comments", systemImage: AppSymbol.warningOutline)
                    } actions: {
                        Button("Try Again") { comments.retry() }
                    }
                } else {
                    ContentUnavailableView("No Comments", systemImage: AppSymbol.comments)
                }
            }
        }
        // Again when the video changes under the open list (Up Next, Next, Play Now).
        .task(id: videoId) { comments.load(videoId: videoId) }
    }
}

/// The comments in a sheet, on iPhone.
struct CommentsSheet: View {
    let comments: CommentsController
    let videoId: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            CommentsList(comments: comments, videoId: videoId)
                .navigationTitle("Comments")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
        }
        .presentationDetents([.medium, .large])
    }
}

/// The comments in a panel of the player, beside or under the video (iPad, wide windows), so
/// the video stays in view. No navigation stack: the player's cover has none to nest in.
struct CommentsPanel: View {
    let comments: CommentsController
    let videoId: String
    let close: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Comments").font(.headline)
                Spacer()
                Button("Close Comments", systemImage: AppSymbol.xmark, action: close)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.glass)
                    .buttonBorderShape(.circle)
                    .tint(.primary)
                    .hoverEffect(.highlight)
            }
            .padding(.horizontal)
            .padding(.vertical, 10)
            Divider()
            CommentsList(comments: comments, videoId: videoId).scrollContentBackground(.hidden)
        }
        .background(.quaternary.opacity(0.35), in: .rect(cornerRadius: PlayerLayout.videoCornerRadius))
        .clipShape(.rect(cornerRadius: PlayerLayout.videoCornerRadius))
    }
}

/// A comment, then its replies once opened.
private struct CommentThread: View {
    let comment: Comment
    let replies: CommentRepliesController?
    @State private var showsReplies = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            CommentRow(comment: comment)
            if let replies {
                Button(showsReplies ? "Hide Replies" : repliesTitle) {
                    showsReplies.toggle()
                    if showsReplies { replies.load() }
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .buttonStyle(.plain)
                .padding(.leading, 44)
                if showsReplies {
                    ForEach(replies.replies) { reply in
                        CommentRow(comment: reply).padding(.leading, 44)
                            .onAppear { if reply.id == replies.replies.last?.id { replies.loadMore() } }
                    }
                    if replies.isLoading { ProgressView().padding(.leading, 44) }
                }
            }
        }
    }

    /// YouTube's reply count is text ("1", "15", "1.2K").
    private var repliesTitle: LocalizedStringKey {
        comment.replyCount == "1" ? "1 Reply" : "\(comment.replyCount) Replies"
    }
}

private struct CommentRow: View {
    let comment: Comment

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            ChannelAvatar(url: comment.authorAvatarURL, size: 34)
            VStack(alignment: .leading, spacing: 4) {
                Text("\(comment.author) · \(comment.publishedTime)").font(.caption).foregroundStyle(.secondary)
                Text(comment.text).font(.subheadline)
                if !comment.likeCount.isEmpty {
                    Label(
                        comment.likeCount, systemImage: comment.isLiked ? AppSymbol.thumbsUpFilled : AppSymbol.thumbsUp
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }
        }
    }
}
