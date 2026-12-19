import Foundation

// MARK: - TVHomeFeedViewModel: hiding and other notifications
//
// "Not interested", "Don't recommend channel", a dislike or Not Interested kept on this device,
// subscription changes, another account, a cleared history and erased taste data: Home follows
// each at once, without a reload where it can.

extension TVHomeFeedViewModel {

    func observeFeedHideNotifications() {
        observerTasks.append(
            observeNotifications(named: .hideVideoFromFeed, for: self) { owner, note in
                guard let id = note.userInfo?["videoId"] as? String else { return }
                owner.remove { $0.id == id }
            })
        observerTasks.append(
            observeNotifications(named: .hideChannelFromFeed, for: self) { owner, note in
                guard let id = note.userInfo?["channelId"] as? String else { return }
                owner.remove { $0.channelId == id }
            })
        observerTasks.append(
            observeNotifications(named: .subscriptionsDidChange, for: self) { owner, note in
                guard let id = note.userInfo?["channelId"] as? String else { return }
                let subscribed = note.userInfo?["subscribed"] as? Bool ?? false
                owner.applySubscriptionChange(channelId: id, subscribed: subscribed)
            })
        observerTasks.append(
            observeNotifications(named: .accountDidChange, for: self) { owner, note in
                owner.reloadForAccountChange(signedIn: note.userInfo?["signedIn"] as? Bool ?? false)
            })
        observerTasks.append(
            observeNotifications(named: .localWatchHistoryDidClear, for: self) { owner, note in
                owner.localHistoryDidClear()
                guard (note.object as? LocalWatchHistoryStore) === owner.profile.history else { return }
                owner.forgetHistorySuggestions(
                    removedVideoId: note.userInfo?[LocalWatchHistoryStore.removedVideoIdKey] as? String)
            })
        observeLocalProfileNotifications()
    }

    /// Only this view model's profile: another one (a test's scratch stores) leaves Home alone.
    private func observeLocalProfileNotifications() {
        observerTasks.append(
            observeNotifications(named: .localFeedbackDidChange, for: self) { owner, note in
                guard (note.object as? LocalFeedbackStore) === owner.profile.feedback,
                    let id = note.userInfo?["videoId"] as? String
                else { return }
                owner.localFeedbackDidChange(videoId: id)
            })
        observerTasks.append(
            observeNotifications(named: .localProfileDidChange, for: self) { owner, note in
                guard (note.object as? LocalProfile) === owner.profile else { return }
                owner.forgetSuggestions()
            })
    }

    /// A vote or Not Interested on this device: a video now hidden leaves the rows the composer
    /// hides it from at once (a dislike only the suggestions, `HomeFeedInput.dislikedVideoIDs`).
    func localFeedbackDidChange(videoId: String) {
        guard profile.feedback.hiddenVideoIDs.contains(videoId) else { return }
        recompose()
    }

    /// The taste data was erased (or personalization turned off): For You and the "Because you
    /// watch" rows go, and the next load fetches their related videos again.
    func forgetSuggestions() {
        sources.forYou = []
        sources.becauseRows = []
        sources.becauseSubtitles = [:]
        relatedMemo = [:]
        becauseSubtitleCache = [:]
        subtitleWriterEpoch += 1
        recompose()
    }

    /// This device's history lost one video, or all of them (Settings › Clear Watch History):
    /// the "Because you watch" rows named after it go, and so do the related videos fetched for
    /// it. For You stays: the taste it comes from survives the clear.
    func forgetHistorySuggestions(removedVideoId: String?) {
        if let removedVideoId {
            relatedMemo[removedVideoId] = nil
            sources.becauseRows.removeAll { $0.seed.id == removedVideoId }
        } else {
            historyClears += 1
            relatedMemo = [:]
            sources.becauseRows = []
        }
        let rowIDs = Set(sources.becauseRows.map(\.rowID))
        sources.becauseSubtitles = sources.becauseSubtitles.filter { rowIDs.contains($0.key) }
        recompose()
    }

    /// The suggestion rows were built from another account's history: they go with the old feed
    /// at the next first paint instead of staying until the new suggestions.
    func dropSuggestionRows() {
        sources.forYou = []
        sources.becauseRows = []
        sources.becauseSubtitles = [:]
    }

    /// Another account, or none. Settings, where that happens, is another tab: Home doesn't see
    /// the token change, and a new token alone looks like a refresh.
    func reloadForAccountChange(signedIn: Bool) {
        hasAuthToken = signedIn
        dropSuggestionRows()
        load()
    }

    /// A subscribe/unsubscribe made in this app: an unsubscribed channel's videos leave the
    /// Subscriptions row at once; after a subscribe the row is fetched again.
    func applySubscriptionChange(channelId: String, subscribed: Bool) {
        guard hasAuthToken, loadedAt != nil else { return }
        guard subscribed else {
            sources.subscriptions.removeAll { $0.channelId == channelId }
            recompose()
            return
        }
        let api = self.api
        let generation = loadGeneration
        Task {
            guard let subscriptions = await Self.subscriptions(api), generation == loadGeneration else { return }
            sources.subscriptions = subscriptions
            recompose()
        }
    }

    func remove(where shouldRemove: (Video) -> Bool) {
        sources.subscriptions.removeAll(where: shouldRemove)
        sources.recommendations.removeAll(where: shouldRemove)
        sources.history.removeAll(where: shouldRemove)
        sources.accountHistory.removeAll(where: shouldRemove)
        sources.shorts.removeAll(where: shouldRemove)
        sources.historyPicks.removeAll(where: shouldRemove)
        sources.forYou.removeAll(where: shouldRemove)
        for index in sources.becauseRows.indices {
            sources.becauseRows[index].videos.removeAll(where: shouldRemove)
        }
        recompose()
    }
}
