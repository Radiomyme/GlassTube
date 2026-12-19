import AVKit
import GlassTubeCore
import SwiftUI
import os

private let nativeLog = AppLogger(category: "NativePlayer")

// MARK: - TVNativePlayerState

/// Everything the system player's menus, markers and info panel show. Read in the SwiftUI
/// body (so observation picks up changes) and handed to the representable as plain values.
struct TVNativePlayerState: Equatable {
    var formats: [VideoFormat]
    var selectedFormatID: UUID?
    var audioTracks: [AudioTrack]
    var selectedAudioID: String?
    /// The item has an HLS audio group, so Apple's own Audio menu already lists the languages.
    var systemAudioMenuListsTracks: Bool
    var captions: [CaptionTrack]
    var selectedCaptionID: String?
    var chapters: [Chapter]
    var segmentMarkers: [SegmentMarkerSpan]
    var skipSegment: SponsorSegment?
    var hasNext: Bool
    var hasPrevious: Bool
    var statsVisible: Bool
    var description: String
    var likeStatus: LikeStatus
    /// The like count, when known (`LikeDislikeController.voteCounts`).
    var voteCounts: VideoVoteCounts?
    var sleepTimerMinutes: Int?
    var audioOnly: Bool
    /// `nil` when the video isn't played from the queue (no shuffle to toggle).
    var queueShuffle: Bool?
    var hasChannel: Bool
    /// Signed in with a known channel: whether the account subscribes to it (`nil` hides
    /// Subscribe / Unsubscribe).
    var subscribed: Bool?
    /// Signed in: the playing video in Watch Later (`nil` hides the save actions).
    var watchLater: TVNativeWatchLaterState?
    /// Settings: Up on the remote jumps to the next chapter while the controls are hidden.
    var upSkipsToNextChapter: Bool
    /// The recommendation the Up Next card counts down to; Select plays it at once.
    var upNextVideoId: String?
    /// The end-screen bubble's cards (0 while it isn't shown) and the highlighted one.
    var endScreenPickCount: Int
    var endScreenPick: Int?

    @MainActor init(vm: PlaybackViewModel, video: Video, settings: AppSettings) {
        formats = vm.availableFormats
        selectedFormatID = vm.selectedFormat?.id
        audioTracks = vm.availableAudioTracks
        selectedAudioID = vm.selectedAudioTrack?.id
        systemAudioMenuListsTracks = vm.audioManager.audioSelectionGroup != nil
        captions = vm.availableCaptions
        selectedCaptionID = vm.selectedCaption?.id
        chapters = vm.chapters
        segmentMarkers = SegmentMarkerLayout.spans(for: vm.sponsorSegments, duration: vm.duration)
        skipSegment = vm.currentToastSegment
        hasNext = vm.hasNext
        hasPrevious = vm.hasPrevious
        statsVisible = vm.statsForNerdsVisible
        let current = vm.playerInfo?.video ?? video
        description = vm.nextDescription ?? current.description ?? ""
        likeStatus = vm.likeStatus
        voteCounts = vm.voteCounts
        sleepTimerMinutes = vm.sleepTimerMinutes
        audioOnly = vm.isAudioOnlyMode
        queueShuffle = current.playlistId == CurrentQueueStore.playlistID ? settings.queueShuffleEnabled : nil
        hasChannel = (current.channelId ?? video.channelId)?.isEmpty == false
        subscribed = vm.subscribedToCurrentChannel
        watchLater = vm.hasAuthToken ? TVNativeWatchLaterState(of: vm.currentVideo ?? video) : nil
        upSkipsToNextChapter = settings.upSkipsToNextChapter
        upNextVideoId = vm.upNext?.video.id
        endScreenPickCount = vm.showsEndScreenBubble ? vm.endScreenCards.count : 0
        endScreenPick = vm.endScreenPick
    }

    /// The state without what the transport bar's menus don't show: while it stays the same,
    /// the menus aren't rebuilt, which would close or move focus in one that is open.
    var menuState: TVNativePlayerState {
        var state = self
        state.segmentMarkers = []
        state.skipSegment = nil
        state.description = ""
        state.upSkipsToNextChapter = false
        state.upNextVideoId = nil
        state.endScreenPickCount = 0
        state.endScreenPick = nil
        return state
    }
}

/// The More menu's Watch Later item: Save, or Remove when this app knows the entry to remove.
enum TVNativeWatchLaterState: Equatable {
    case notSaved
    case saved(entryToken: String)
    /// Saved by this app in an earlier session: YouTube's entry token for it isn't known.
    case savedWithoutEntryToken

    @MainActor init(of video: Video, store: WatchLaterMembershipStore = .shared) {
        if let token = store.entryToken(for: video, listedInWatchLater: video.playlistId == "WL") {
            self = .saved(entryToken: token)
        } else {
            self = store.contains(video.id) ? .savedWithoutEntryToken : .notSaved
        }
    }
}

/// What the "More" menu does outside the view model (settings, navigation).
struct TVNativePlayerActions {
    var toggleAudioOnly: () -> Void
    var toggleQueueShuffle: () -> Void
    var openChannel: () -> Void
    /// A playlist or channel from an end card.
    var openPage: (PlayerPage) -> Void
    /// Settings › Remember Speed per Channel: saves the speeds after a pick in the speed menu.
    var saveChannelPlaybackSpeeds: @MainActor ([String: Double]) -> Void
}

// MARK: - TVNativePlayerView

/// Apple's player (AVPlayerViewController) around the view model's AVPlayer. Decoding, stream
/// selection and the HLS proxies are untouched; only the controls change.
struct TVNativePlayerView: UIViewControllerRepresentable {
    let vm: PlaybackViewModel
    let state: TVNativePlayerState
    let actions: TVNativePlayerActions
    /// Shown (thumbnail + title) until the first item exists.
    let video: Video

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        TVScanStartCorrection.installOnce()
        let controller = AVPlayerViewController()
        controller.player = vm.player
        // AVKit's play/pause must not look like a stall to the view model (it would resume).
        vm.transportIsSystemOwned = true
        vm.saveChannelPlaybackSpeeds = actions.saveChannelPlaybackSpeeds
        // PlayerDisplayMatcher owns Match Content and the HDR10 setting.
        controller.appliesPreferredDisplayCriteriaAutomatically = false
        // The system speed menu offers the app's speeds, including the in-between steps.
        controller.speeds = AppSettings.availableSpeeds.map { speed in
            AVPlaybackSpeed(rate: Float(speed), localizedName: speed.formatted(.number.locale(.appLanguage)) + "×")
        }

        // Captions, the loading placeholder and stats sit under the transport bar.
        let model = context.coordinator.overlayModel
        Self.addOverlay(TVNativeContentOverlay(vm: vm, model: model, video: video), to: controller)
        Self.addOverlay(
            TVNativeControlsOverlay(vm: vm, model: model, video: video), to: controller, followsSafeArea: false)

        context.coordinator.attach(controller: controller, player: vm.player)
        #if DEBUG
        PlaybackDiagnosticsDump.schedule(vm: vm)
        #endif
        return controller
    }

    /// Fills the controller's content overlay view with `rootView`, under the transport bar.
    private static func addOverlay(
        _ rootView: some View, to controller: AVPlayerViewController, followsSafeArea: Bool = true
    ) {
        guard let content = controller.contentOverlayView else { return }
        let overlay = UIHostingController(rootView: rootView)
        if !followsSafeArea { overlay.safeAreaRegions = [] }
        overlay.view.backgroundColor = .clear
        overlay.view.isUserInteractionEnabled = false
        overlay.view.translatesAutoresizingMaskIntoConstraints = false
        controller.addChild(overlay)
        content.addSubview(overlay.view)
        NSLayoutConstraint.activate([
            overlay.view.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            overlay.view.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            overlay.view.topAnchor.constraint(equalTo: content.topAnchor),
            overlay.view.bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ])
        overlay.didMove(toParent: controller)
    }

    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {
        context.coordinator.apply(state, vm: vm, actions: actions, video: vm.currentVideo ?? video)
    }

    static func dismantleUIViewController(_ controller: AVPlayerViewController, coordinator: Coordinator) {
        coordinator.vm?.transportIsSystemOwned = false
        coordinator.vm?.saveChannelPlaybackSpeeds = nil
        coordinator.detach()
    }

    // MARK: - Coordinator

    @MainActor
    final class Coordinator: NSObject, @preconcurrency AVPlayerViewControllerDelegate {
        let overlayModel = TVNativeOverlayModel()
        let segmentStrip = TVSegmentMarkerStrip()
        weak var vm: PlaybackViewModel?
        weak var controller: AVPlayerViewController?
        weak var player: AVPlayer?
        var itemObservation: NSKeyValueObservation?
        var lastState: TVNativePlayerState?
        var actions: TVNativePlayerActions?
        /// The playing video, for the Watch Later and playlist actions.
        var video: Video?
        var displayID: ObjectIdentifier?
        var subtitleCheck: Task<Void, Never>?
        var chapterShortcut: TVNativePressShortcut?
        /// Select for the end screen, the Up Next card and the skip button: one recognizer, as two
        /// on the same press run in no set order.
        var selectShortcut: TVNativePressShortcut?
        /// What `selectShortcut` does, decided when the press starts (`selectAction`).
        var selectTarget: (() -> Void)?
        /// Left and Right (clicks or swipes) highlight an end card; Select opens it.
        var endScreenShortcuts: [TVNativePressShortcut] = []
        var focusObservation: Task<Void, Never>?

        func attach(controller: AVPlayerViewController, player: AVPlayer) {
            self.controller = controller
            self.player = player
            displayID = ObjectIdentifier(controller)
            controller.delegate = self
            chapterShortcut = TVNativePressShortcut(.upArrow, on: controller.view) { [weak self] in
                guard let vm = self?.vm, vm.hasNextChapter else { return }
                nativeLog.notice("[native] Up → next chapter")
                vm.skipToNextChapter()
            }
            selectShortcut = TVNativePressShortcut(.select, on: controller.view) { [weak self] in
                self?.selectTarget?()
            }
            selectShortcut?.receivesPress = { [weak self] in
                guard let self else { return false }
                selectTarget = selectAction()
                return selectTarget != nil
            }
            attachEndScreenShortcuts(to: controller.view)
            focusObservation = Task { [weak self] in
                for await note in NotificationCenter.default.notifications(named: UIFocusSystem.didUpdateNotification) {
                    let context = note.userInfo?[UIFocusSystem.focusUpdateContextUserInfoKey] as? UIFocusUpdateContext
                    self?.focusMoved(to: context?.nextFocusedView)
                }
            }
            itemObservation = player.observe(\.currentItem, options: [.initial, .new]) { [weak self] _, _ in
                Task { @MainActor in self?.itemChanged() }
            }
        }

        func detach() {
            itemObservation = nil
            focusObservation?.cancel()
            subtitleCheck?.cancel()
            if let displayID { PlayerDisplayMatcher.shared.release(displayID) }
        }

        func apply(
            _ state: TVNativePlayerState, vm: PlaybackViewModel, actions: TVNativePlayerActions, video: Video
        ) {
            self.vm = vm
            self.actions = actions
            self.video = video
            reportDisplay()
            guard state != lastState, let controller else { return }
            let previous = lastState
            lastState = state

            if previous?.menuState != state.menuState { rebuildMenus() }
            let countsAppeared = (previous?.voteCounts == nil) != (state.voteCounts == nil)
            if controller.customInfoViewControllers.isEmpty || previous?.description != state.description
                || countsAppeared
            {
                controller.customInfoViewControllers = infoControllers(for: state, vm: vm)
            }
            if previous?.chapters != state.chapters {
                TVNativeChapterMarkers.apply(state.chapters, to: player?.currentItem)
            }
            chapterShortcut?.isEnabled = state.upSkipsToNextChapter && !state.chapters.isEmpty
            selectShortcut?.isEnabled =
                state.endScreenPick != nil || state.upNextVideoId != nil || state.skipSegment != nil
            for shortcut in endScreenShortcuts { shortcut.isEnabled = state.endScreenPickCount > 0 }
            segmentStrip.spans = state.segmentMarkers
            // AVKit may build or rebuild its progress bar at any time; a no-op while attached.
            segmentStrip.attach(in: controller.view)
        }

        func playerViewController(
            _ playerViewController: AVPlayerViewController,
            willTransitionToVisibilityOfTransportBar visible: Bool,
            with coordinator: any AVPlayerViewControllerAnimationCoordinator
        ) {
            chapterShortcut?.transportBarVisible = visible
            overlayModel.transportBarVisible = visible
        }

        /// AVKit's full-width focus container: the video while the transport bar is hidden, the
        /// scrubber while it shows.
        var videoOrScrubberFocused = false

        func itemChanged() {
            let item = player?.currentItem
            if item != nil { overlayModel.hadItem = true }
            reportDisplay()
            if let lastState { TVNativeChapterMarkers.apply(lastState.chapters, to: item) }
            checkSubtitles(of: item)
        }

        /// Apple's Subtitles menu lists the item's subtitle renditions (YouTube's HLS has them).
        /// When there are some, the app's own Captions menu and captions step aside.
        func checkSubtitles(of item: AVPlayerItem?) {
            subtitleCheck?.cancel()
            overlayModel.itemHasSubtitles = false
            rebuildMenus()
            guard let asset = item?.asset else { return }
            subtitleCheck = Task { [weak self] in
                let group = try? await asset.loadMediaSelectionGroup(for: .legible)
                guard !Task.isCancelled, let self else { return }
                self.overlayModel.itemHasSubtitles = group?.options.isEmpty == false
                self.rebuildMenus()
            }
        }

        func reportDisplay() {
            guard let controller, let window = controller.view.window, let displayID else { return }
            PlayerDisplayMatcher.shared.show(player?.currentItem?.asset, in: window, from: displayID)
        }

        func rebuildMenus() {
            guard let controller, let vm, let lastState, let actions else { return }
            controller.transportBarCustomMenuItems = menuItems(for: lastState, vm: vm, actions: actions)
        }
    }
}

// MARK: - PlayerView wiring

extension PlayerView {
    /// Apple's player for the current video; the only player view on tvOS.
    var nativePlayer: some View {
        TVNativePlayerView(
            vm: vm,
            state: TVNativePlayerState(vm: vm, video: video, settings: store.settings),
            actions: TVNativePlayerActions(
                toggleAudioOnly: {
                    vm.toggleAudioOnlyLive()
                    store.settings.audioOnlyMode = vm.isAudioOnlyMode
                },
                toggleQueueShuffle: { store.settings.queueShuffleEnabled.toggle() },
                openChannel: {
                    let channelId = vm.playerInfo?.video.channelId ?? video.channelId
                    if let channelId, !channelId.isEmpty {
                        pageOverPlayer = .channel(id: channelId)
                    }
                },
                openPage: { page in pageOverPlayer = page },
                saveChannelPlaybackSpeeds: { speeds in store.settings.channelPlaybackSpeeds = speeds }
            ),
            video: video
        )
    }
}
