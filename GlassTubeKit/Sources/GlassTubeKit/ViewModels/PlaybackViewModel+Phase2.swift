import GlassTubeCore
import os

private let playerLog = AppLogger(category: "Player")

extension PlaybackViewModel {
    // MARK: - Phase 2: Background enrichment

    /// Fetches what AVPlayer doesn't need to start: SponsorBlock (on a miss), the watch-next
    /// data (related videos, votes, chapters), end cards, tracking URLs, and the prefetch of the
    /// video autoplay will play next. Runs in `session.phase2Task`, which the next load cancels.
    func loadAsyncPhase2(
        video: Video,
        cached: CachedVideoData,
        info: PlayerInfo,
        tracking: TrackingInputs?,
        sponsorCached: Bool
    ) async {
        guard !Task.isCancelled else { return }
        if !sponsorCached, sponsorBlockApplies(to: video) {
            await fetchSponsorSegments(for: video, stale: cached.staleFields.contains(.sponsorSegments))
        }

        guard !Task.isCancelled else { return }
        // A full miss blocks, so relatedVideos is filled before the panel opens.
        let nextInfo = await watchNextInfo(for: video, cached: cached)
        guard !Task.isCancelled else { return }
        guard await applyRelatedVideos(nextInfo?.relatedVideos ?? [], to: video) else { return }
        apply(nextInfo, to: video)
        // hasNext is now resolved (related videos + queue fallback): Now Playing's next-track
        // command follows it. Without this the next/previous buttons only appear if hasNext was
        // already true in phase 1 (playlist videos), never for home-feed autoplay.
        updateNowPlayingInfo()

        guard !Task.isCancelled else { return }
        await applyEndCards(for: video, cached: cached, info: info)

        guard !Task.isCancelled else { return }
        let resolvedTrackingURLs = await trackingURLs(
            cached: tracking?.cached, accountBound: tracking?.accountBound, signedOut: info.trackingURLs,
            videoId: video.id)
        guard !Task.isCancelled else { return }
        tracker.setTrackingURLs(resolvedTrackingURLs)

        prefetchAutoplayNext(after: video)
    }

    /// SponsorBlock segments the load had none of. `stale` ones were applied by `loadAsync`
    /// already and are only revalidated for the cache; on a full miss they are fetched and applied.
    private func fetchSponsorSegments(for video: Video, stale: Bool) async {
        let videoId = video.id
        let categories = settings.activeSponsorCategories
        if stale {
            Task(priority: .background) { [sponsorBlock, preloadCache] in
                let segments = await sponsorBlock.fetchSegments(videoId: videoId, categories: categories)
                await preloadCache.store(sponsorSegments: segments, for: videoId)
            }
            return
        }
        let fetched = await sponsorBlock.fetchSegments(videoId: videoId, categories: categories)
        await preloadCache.store(sponsorSegments: fetched, for: videoId)
        guard !Task.isCancelled else { return }
        sponsorSegments = withoutShortSegments(fetched ?? [])
        playerLog.notice("[sponsorBlock] phase2 applied \(sponsorSegments.count) segments for \(videoId)")
    }

    /// The watch-next data: the cached one (a stale one is revalidated in the background for
    /// the cache), else a request. nil when the request fails.
    private func watchNextInfo(for video: Video, cached: CachedVideoData) async -> NextInfo? {
        let videoId = video.id
        if let cachedNext = cached.nextInfo {
            if cached.staleFields.contains(.nextInfo) {
                playerLog.notice(
                    "SWR: nextInfo stale chapters=\(cachedNext.chapters.count) — using cached, revalidating in background"
                )
                Task(priority: .background) { [api, preloadCache] in
                    if let fresh = try? await api.fetchNextInfo(videoId: videoId) {
                        await preloadCache.store(nextInfo: fresh, for: videoId)
                    }
                }
            } else {
                playerLog.notice("cache HIT: nextInfo chapters=\(cachedNext.chapters.count) (skipping network)")
            }
            return cachedNext
        }
        let nextInfo = try? await api.fetchNextInfo(videoId: videoId)
        if let nextInfo { await preloadCache.store(nextInfo: nextInfo, for: videoId) }
        return nextInfo
    }

    /// Fills Related (and with it Next) from `related`, else from a search for the title, without
    /// the blocked channels. A queue video with an item after it keeps Next on. Returns false
    /// when another load started meanwhile.
    private func applyRelatedVideos(_ related: [Video], to video: Video) async -> Bool {
        if !related.isEmpty {
            relatedVideos = withoutBlockedChannels(related.filter { $0.id != video.id })
            hasNext = !relatedVideos.isEmpty
        } else if !video.title.isEmpty {
            let searched = try? await api.search(query: video.title)
            // A later load may have started while the search ran: these aren't its videos.
            guard !Task.isCancelled, currentVideo?.id == video.id else { return false }
            relatedVideos = Array(
                withoutBlockedChannels((searched?.videos ?? []).filter { $0.id != video.id })
                    .prefix(InnerTubeClients.maxVideoResults))
            hasNext = !relatedVideos.isEmpty
        }
        if !hasNext, video.playlistId == CurrentQueueStore.playlistID, let index = video.playlistIndex {
            let queueHasNext = await CurrentQueueStore.shared.videoAt(index: index + 1) != nil
            guard !Task.isCancelled, currentVideo?.id == video.id else { return false }
            hasNext = queueHasNext
        }
        return true
    }

    /// Shows the watch-next data: the user's vote and the like count, the published date,
    /// title and description, the subscription state and the chapters. Signed out, the vote is
    /// the one kept on this device (the anonymous response always says `.none`).
    func apply(_ nextInfo: NextInfo?, to video: Video) {
        if hasAuthToken {
            if let status = nextInfo?.likeStatus { likeDislike.setLikeStatus(status) }
        } else {
            // Before beginCounts: a vote kept here never reached YouTube, so its count stays as is.
            likeDislike.seedLocalVote(videoId: video.id)
        }
        likeDislike.beginCounts(youTubeLikes: nextInfo?.likeCount)
        publishedAt = nextInfo?.publishedAt
        nextTitle = nextInfo?.title
        nextDescription = nextInfo?.description
        reportedSubscription = nextInfo?.isSubscribed.map { (video.id, $0) }
        if hasAuthToken {
            Task { [api] in await SubscriptionStateStore.shared.loadListIfNeeded(api: api) }
        }
        if let chapters = nextInfo?.chapters, !chapters.isEmpty {
            self.chapters = chapters
            playerLog.notice("[chapters] applied \(chapters.count) chapters for \(video.id)")
        } else {
            playerLog.notice("[chapters] none for \(video.id) (nextInfo chapters=\(nextInfo?.chapters.count ?? -1))")
        }
    }

    /// The end cards: the cached ones (stale ones are shown, then replaced by fresh ones), else
    /// the player response's, else the watch page's, which is large and so loads beside the
    /// rest of this phase, not before it.
    private func applyEndCards(for video: Video, cached: CachedVideoData, info: PlayerInfo) async {
        let videoId = video.id
        guard settings.endCardsEnabled else {
            endCards = []
            return
        }
        if let cachedCards = cached.endCards {
            endCards = cachedCards
            guard cached.staleFields.contains(.endCards) else {
                playerLog.notice("cache HIT: endCards (skipping network)")
                return
            }
            playerLog.notice("SWR: endCards stale — using cached, revalidating in background")
            Task(priority: .background) { [weak self] in
                // The cached list can be outdated or empty: the fresh one is for this video too.
                await self?.fetchWatchPageEndCards(videoId: videoId, revalidating: true)
            }
            return
        }
        if !info.endCards.isEmpty {
            endCards = info.endCards
            playerLog.notice("endCards: \(info.endCards.count) from primary response")
            await preloadCache.store(endCards: info.endCards, for: videoId)
            return
        }
        Task { [weak self] in await self?.fetchWatchPageEndCards(videoId: videoId, revalidating: false) }
    }

    /// The watch page's end cards, stored in the cache and shown while `videoId` is current.
    private func fetchWatchPageEndCards(videoId: String, revalidating: Bool) async {
        do {
            let cards = try await api.fetchEndCards(videoId: videoId)
            await preloadCache.store(endCards: cards, for: videoId)
            guard currentVideo?.id == videoId else { return }
            endCards = cards
            playerLog.notice("endCards: \(cards.count) from the watch page\(revalidating ? " (revalidated)" : "")")
        } catch {
            // A failed revalidation keeps the stale cards shown, without a log line.
            if !revalidating { playerLog.error("endCards fetch failed: \(error.localizedDescription)") }
        }
    }

    /// Prefetches the video autoplay will play next, if any: none with shuffle or loop, or
    /// from a queue.
    private func prefetchAutoplayNext(after video: Video) {
        let autoplaysFirstRelated = settings.autoplayEnabled && !settings.shuffleEnabled && !settings.loopEnabled
        guard autoplaysFirstRelated, video.playlistId != CurrentQueueStore.playlistID,
            let nextId = relatedVideos.first?.id
        else { return }
        let (sponsorCategories, deArrowEnabled, token) = (
            settings.activeSponsorCategories, settings.deArrowEnabled, currentAuthToken
        )
        playerLog.notice("[prefetch] scheduling autoplay's next video")
        Task(priority: .background) { [preloadCache] in
            await preloadCache.prefetch(
                videoId: nextId, sponsorCategories: sponsorCategories, authToken: token,
                deArrowEnabled: deArrowEnabled, priority: .speculative)
        }
    }
}
