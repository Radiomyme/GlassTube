import Foundation

// MARK: - Feed feedback notification names
//
// Posted by VideoCardView when the user selects a feed feedback action
// (Not Interested, Don't Like, Don't Recommend Channel).
// Defined here in GlassTubeCore so ViewModels can observe without
// importing the GlassTubeTV UI module.

public extension Notification.Name {
    /// Posted when a specific video should be removed from the current feed.
    /// userInfo key: "videoId" (String)
    static let hideVideoFromFeed = Notification.Name("com.radiomyme.glasstube.hideVideoFromFeed")
    /// Posted when all videos from a channel should be removed from the current feed.
    /// userInfo key: "channelId" (String)
    static let hideChannelFromFeed = Notification.Name("com.radiomyme.glasstube.hideChannelFromFeed")
    /// Posted by WatchLaterMembershipStore when this app adds or removes a Watch Later video,
    /// so an open Watch Later list updates without a refresh (#157).
    /// userInfo keys: "videoId" (String), "added" (Bool)
    static let watchLaterDidChange = Notification.Name("com.radiomyme.glasstube.watchLaterDidChange")
    /// Posted after this app removed an entry from a playlist (Move to Playlist), so the open
    /// playlist drops it without a refresh.
    /// userInfo keys: "playlistId" (String), "setVideoId" (String, the entry's token)
    static let playlistEntryRemoved = Notification.Name("com.radiomyme.glasstube.playlistEntryRemoved")
    /// Posted by AuthService when the user switches to another channel (Brand Account), so the
    /// app goes back to Home. Feeds reload on `accountDidChange`, which follows it.
    static let activeChannelDidChange = Notification.Name("com.radiomyme.glasstube.activeChannelDidChange")
    /// Posted once the shared InnerTubeAPI uses another account: after a sign-in, a sign-out or a
    /// Brand Account switch. Signed-in feeds reload under it, also those not on screen.
    /// userInfo key: "signedIn" (Bool)
    static let accountDidChange = Notification.Name("com.radiomyme.glasstube.accountDidChange")
    /// Posted by SubscriptionStateStore after this app subscribed to or unsubscribed from a
    /// channel, so feeds and channel lists drop or pick up that channel without waiting.
    /// userInfo keys: "channelId" (String), "subscribed" (Bool), "channel" (Channel, optional)
    static let subscriptionsDidChange = Notification.Name("com.radiomyme.glasstube.subscriptionsDidChange")
    /// Posted by LocalSubscriptionStore after a channel was followed or unfollowed on the
    /// device (signed out), so the Library's Subscriptions and Channels update without a refresh.
    /// userInfo keys: "channelId" (String), "followed" (Bool)
    static let localSubscriptionsDidChange = Notification.Name("com.radiomyme.glasstube.localSubscriptionsDidChange")
}
