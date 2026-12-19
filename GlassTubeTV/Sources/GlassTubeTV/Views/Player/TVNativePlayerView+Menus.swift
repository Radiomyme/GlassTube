import AVKit
import GlassTubeCore
import SwiftUI
import os

private let nativeLog = AppLogger(category: "NativePlayer")

// MARK: - Transport bar menus
//
// Like, subscribe, quality, speed, captions, Watch Later and playlists in AVKit's transport bar.

extension TVNativePlayerView.Coordinator {
    // MARK: Transport bar menus

    func menuItems(
        for state: TVNativePlayerState, vm: PlaybackViewModel, actions: TVNativePlayerActions
    ) -> [UIMenuElement] {
        let liked = state.likeStatus == .like
        var items: [UIMenuElement] = [
            UIAction(
                title: Self.title(
                    liked ? String(localized: "Liked") : String(localized: "Like"), count: state.voteCounts?.likes),
                image: UIImage(systemName: liked ? AppSymbol.thumbsUpFilled : AppSymbol.thumbsUp),
                state: liked ? .on : .off
            ) { _ in vm.like() }
        ]
        if let captions = captionsMenu(for: state, vm: vm) { items.append(captions) }
        if let audio = audioLanguageMenu(for: state, vm: vm) { items.append(audio) }
        if let quality = qualityMenu(for: state, vm: vm) { items.append(quality) }
        items.append(moreMenu(for: state, vm: vm, actions: actions))
        return items
    }

    func captionsMenu(for state: TVNativePlayerState, vm: PlaybackViewModel) -> UIMenu? {
        guard !state.captions.isEmpty, !overlayModel.itemHasSubtitles else { return nil }
        let off = UIAction(
            title: String(localized: "Off"), state: state.selectedCaptionID == nil ? .on : .off
        ) { _ in vm.selectCaption(nil) }
        let tracks = state.captions.sortedForMenu().map { track in
            UIAction(
                title: track.menuTitle,
                state: track.id == state.selectedCaptionID ? .on : .off
            ) { _ in vm.selectCaption(track) }
        }
        return UIMenu(
            title: String(localized: "Captions"), image: UIImage(systemName: AppSymbol.captions),
            options: .singleSelection,
            children: [off] + tracks)
    }

    /// Only when Apple's Audio menu can't list the languages (YouTube's per-language variant
    /// streams); otherwise there would be two audio menus.
    func audioLanguageMenu(for state: TVNativePlayerState, vm: PlaybackViewModel) -> UIMenu? {
        guard state.audioTracks.count > 1, !state.systemAudioMenuListsTracks else { return nil }
        let tracks = state.audioTracks.sortedForPicker().map { track in
            UIAction(
                title: track.isOriginal ? String(localized: "\(track.name) (Original)") : track.name,
                state: track.id == state.selectedAudioID ? .on : .off
            ) { _ in vm.selectAudioTrack(track) }
        }
        return UIMenu(
            title: String(localized: "Audio Language"), image: UIImage(systemName: AppSymbol.audioLanguage),
            options: .singleSelection, children: tracks)
    }

    func qualityMenu(for state: TVNativePlayerState, vm: PlaybackViewModel) -> UIMenu? {
        guard !state.formats.isEmpty else { return nil }
        let auto = UIAction(
            title: String(localized: "Auto"), state: state.selectedFormatID == nil ? .on : .off
        ) { _ in vm.selectFormat(nil) }
        let formats = state.formats.map { format in
            UIAction(title: format.qualityLabel, state: format.id == state.selectedFormatID ? .on : .off) { _ in
                vm.selectFormat(format)
            }
        }
        return UIMenu(
            title: String(localized: "Quality"), image: UIImage(systemName: AppSymbol.quality),
            options: .singleSelection,
            children: [auto] + formats)
    }

    func moreMenu(
        for state: TVNativePlayerState, vm: PlaybackViewModel, actions: TVNativePlayerActions
    ) -> UIMenu {
        let dislikeTitle =
            state.likeStatus == .dislike ? String(localized: "Disliked") : String(localized: "Dislike")
        var children: [UIMenuElement] = [
            navigationSection(for: state, vm: vm),
            UIAction(
                title: dislikeTitle,
                image: UIImage(systemName: AppSymbol.thumbsDown), state: state.likeStatus == .dislike ? .on : .off
            ) { _ in vm.dislike() },
        ]
        if state.hasChannel {
            children.append(
                UIAction(
                    title: String(localized: "Go to Channel"), image: UIImage(systemName: AppSymbol.personCircle)
                ) { _ in
                    actions.openChannel()
                })
        }
        if let subscribed = state.subscribed {
            children.append(
                UIAction(
                    title: subscribed ? String(localized: "Unsubscribe") : String(localized: "Subscribe"),
                    image: UIImage(systemName: subscribed ? AppSymbol.unsubscribe : AppSymbol.subscribe)
                ) { _ in vm.toggleSubscription() })
        }
        if let watchLater = state.watchLater {
            children.append(watchLaterAction(watchLater))
            let saveToPlaylist = UIAction(
                title: String(localized: "Save to Playlist…"), image: UIImage(systemName: AppSymbol.addToPlaylist)
            ) { [weak self] _ in self?.presentPlaylistPicker() }
            children.append(saveToPlaylist)
        }
        let sleepOffState: UIMenuElement.State = state.sleepTimerMinutes == nil ? .on : .off
        let sleepOff = UIAction(title: String(localized: "Off"), state: sleepOffState) { _ in
            vm.setSleepTimer(minutes: nil)
        }
        let sleepOptions = PlaybackViewModel.sleepTimerOptions.map { minutes in
            UIAction(
                title: String(localized: "\(minutes) min"), state: state.sleepTimerMinutes == minutes ? .on : .off
            ) { _ in
                vm.setSleepTimer(minutes: minutes)
            }
        }
        children.append(
            UIMenu(
                title: String(localized: "Sleep Timer"), image: UIImage(systemName: AppSymbol.sleepTimer),
                options: .singleSelection,
                children: [sleepOff] + sleepOptions))
        children.append(
            UIAction(
                title: String(localized: "Audio Only"), image: UIImage(systemName: AppSymbol.audioOnly),
                state: state.audioOnly ? .on : .off
            ) { _ in actions.toggleAudioOnly() })
        if let shuffle = state.queueShuffle {
            children.append(
                UIAction(
                    title: String(localized: "Shuffle Queue"), image: UIImage(systemName: AppSymbol.shuffle),
                    state: shuffle ? .on : .off
                ) { _ in actions.toggleQueueShuffle() })
        }
        children.append(
            UIAction(
                title: String(localized: "Stats for Nerds"), image: UIImage(systemName: AppSymbol.stats),
                state: state.statsVisible ? .on : .off
            ) { _ in vm.toggleStatsForNerds() })
        return UIMenu(
            title: String(localized: "More"), image: UIImage(systemName: AppSymbol.more), children: children)
    }

    /// Previous and Next Video, Next Chapter and Comments, at the top of More.
    func navigationSection(for state: TVNativePlayerState, vm: PlaybackViewModel) -> UIMenu {
        var items: [UIMenuElement] = []
        if state.hasPrevious {
            items.append(
                UIAction(
                    title: String(localized: "Previous Video"), image: UIImage(systemName: AppSymbol.previousTrack)
                ) { _ in
                    vm.playPrevious()
                })
        }
        if state.hasNext {
            items.append(
                UIAction(
                    title: String(localized: "Next Video"), image: UIImage(systemName: AppSymbol.nextTrack)
                ) { _ in vm.playNext() })
        }
        if !state.chapters.isEmpty {
            // Jump straight to the next chapter without scrubbing (no-op in the last one).
            items.append(
                UIAction(
                    title: String(localized: "Next Chapter"), image: UIImage(systemName: AppSymbol.nextChapter)
                ) { _ in
                    vm.skipToNextChapter()
                })
        }
        items.append(
            UIAction(
                title: String(localized: "Comments"), image: UIImage(systemName: AppSymbol.comments)
            ) { [weak self] _ in self?.presentComments(startingAt: nil) })
        return UIMenu(options: .displayInline, children: items)
    }

    /// "Like · 12K"; just "Like" when the count isn't known.
    static func title(_ action: String, count: Int?) -> String {
        guard let count else { return action }
        return "\(action) · \(CompactCount.format(count))"
    }

    // MARK: Watch Later and playlists

    func watchLaterAction(_ watchLater: TVNativeWatchLaterState) -> UIAction {
        let image = UIImage(systemName: AppSymbol.watchLater)
        switch watchLater {
        case .notSaved:
            return UIAction(title: String(localized: "Save to Watch Later"), image: image) { [weak self] _ in
                self?.saveToWatchLater()
            }
        case .saved(let entryToken):
            return UIAction(title: String(localized: "Remove from Watch Later"), image: image) { [weak self] _ in
                self?.removeFromWatchLater(entryToken: entryToken)
            }
        case .savedWithoutEntryToken:
            // Removing needs the entry token; the Watch Later list has it.
            return UIAction(
                title: String(localized: "Saved to Watch Later"), image: image, attributes: .disabled, state: .on
            ) { _ in }
        }
    }

    /// The same request and bookkeeping as the video card's "Save to Watch Later".
    func saveToWatchLater() {
        guard let vm, let video else { return }
        Task { [weak self] in
            do {
                try await WatchLaterMembershipStore.shared.save(video, api: vm.api)
                self?.showNotice(String(localized: "Saved to Watch Later"))
            } catch {
                nativeLog.error("[native] save to Watch Later failed: \(error.localizedDescription)")
                self?.showNotice(String(localized: "Could Not Save"), error: error)
            }
        }
    }

    func removeFromWatchLater(entryToken: String) {
        guard let vm, let video else { return }
        Task { [weak self] in
            do {
                try await WatchLaterMembershipStore.shared.remove(video, entryToken: entryToken, api: vm.api)
                self?.showNotice(String(localized: "Removed from Watch Later"))
            } catch {
                nativeLog.error("[native] remove from Watch Later failed: \(error.localizedDescription)")
                self?.showNotice(String(localized: "Could Not Remove"), error: error)
            }
        }
    }

    /// The video card's playlist picker, presented over the player (a SwiftUI sheet can't be:
    /// the player is UIKit's). Its blur keeps the video showing behind the list.
    func presentPlaylistPicker() {
        guard let api = vm?.api, let video else { return }
        let page = UIHostingController<PlaylistPickerSheet?>(rootView: nil)
        page.rootView = PlaylistPickerSheet(
            mode: .save, video: video, sourcePlaylistId: nil, api: api,
            onFinished: { [weak self] result in
                switch result {
                case .success(let playlist):
                    let added = String(localized: "Added to Playlist")
                    self?.showNotice(added + ": " + playlist.title)
                case .failure(let error):
                    nativeLog.error("[native] save to playlist failed: \(error.localizedDescription)")
                    self?.showNotice(
                        String(localized: "Could Not Add to Playlist"), error: error)
                }
            },
            close: { [weak page] in
                // Only this page: dismiss on a controller that isn't presented would close the player.
                guard let page, page.presentingViewController != nil else { return }
                page.dismiss(animated: true)
            })
        page.modalPresentationStyle = .blurOverFullScreen
        page.view.backgroundColor = .clear
        presentOverPlayer(page)
    }

    /// The result of a Watch Later or playlist action, in a toast over the video.
    func showNotice(_ text: String, error: (any Error)? = nil) {
        overlayModel.notice = [text, error?.localizedDescription].compactMap { $0 }.joined(separator: ": ")
    }

    /// Presents `page` from the player once nothing else is: AVKit's info panel (or a closing
    /// menu) is a presented controller, and a controller presents one at a time. `presented`
    /// runs once `page` shows.
    func presentOverPlayer(_ page: UIViewController, presented shown: (() -> Void)? = nil) {
        guard let controller else { return }
        guard let presented = controller.presentedViewController else {
            controller.present(page, animated: true, completion: shown)
            return
        }
        nativeLog.notice("[native] closes \(String(describing: type(of: presented))) to present")
        if presented.isBeingDismissed, let coordinator = presented.transitionCoordinator {
            coordinator.animate(alongsideTransition: nil) { [weak controller] _ in
                controller?.present(page, animated: true, completion: shown)
            }
        } else {
            presented.dismiss(animated: false) { [weak controller] in
                controller?.present(page, animated: true, completion: shown)
            }
        }
    }
}
