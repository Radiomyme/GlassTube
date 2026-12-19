import GlassTubeKit
import SwiftUI

/// Signed out, a star that keeps the channel in this device's favorites (`LocalSubscriptionStore`):
/// its videos fill Library › Favorites, and the channel weighs in the suggestions.
struct FavoriteChannelButton: View {
    let channel: LocalChannel
    /// The player's small button, or the channel page's.
    var isCompact = false
    @State private var isFavorite = false

    /// A warm gold for the filled star, which reads as "kept" on any background.
    private static let starColor = Color(red: 1.0, green: 0.80, blue: 0.30)

    var body: some View {
        Button {
            Task { await toggle() }
        } label: {
            Label {
                Text(isFavorite ? "In Favorites" : "Add to Favorites")
            } icon: {
                Image(systemName: isFavorite ? AppSymbol.favorited : AppSymbol.favorite)
                    .foregroundStyle(isFavorite ? Self.starColor : .primary)
                    .contentTransition(.symbolEffect(.replace))
            }
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.capsule)
        .controlSize(isCompact ? .small : .regular)
        .tint(.primary)
        .sensoryFeedback(.selection, trigger: isFavorite)
        .task(id: channel.id) {
            isFavorite = await LocalSubscriptionStore.shared.isFollowing(channel.id)
            // Added or removed here or elsewhere (the channel page under the player).
            for await note in NotificationCenter.default.notifications(named: .localSubscriptionsDidChange) {
                guard note.userInfo?["channelId"] as? String == channel.id else { continue }
                isFavorite = note.userInfo?["followed"] as? Bool ?? false
            }
        }
    }

    private func toggle() async {
        if isFavorite {
            await LocalSubscriptionStore.shared.unfollow(channelId: channel.id)
        } else {
            await LocalSubscriptionStore.shared.follow(channel)
        }
    }
}
