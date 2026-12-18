import AVKit
import SmartTubeKit
import SwiftUI
import os

private let pipLog = Logger(subsystem: appSubsystem, category: "PictureInPicture")

/// One player's life: the view model, Apple's player controller showing its video, and whether
/// that video is in Picture in Picture. It outlives the player screen while Picture in Picture
/// plays on after Close (`PlayerPresenter` keeps it), so the window keeps its video and brings
/// back this same player.
@MainActor
@Observable
final class PhonePlayerSession {
    let vm: PlaybackViewModel
    /// Made once and reused by every `SystemVideoPlayer` showing this session: Picture in
    /// Picture belongs to it.
    @ObservationIgnored let controller: AVPlayerViewController
    private(set) var isInPictureInPicture = false {
        // A video in its window is watched, even with the app in the background (Recap).
        didSet { vm.setPictureInPicture(isInPictureInPicture) }
    }
    /// The video was loaded once: a player opened again on this session doesn't reload it.
    @ObservationIgnored var hasStarted = false
    /// Set by the presenter while it keeps the session: the window's restore button opens the
    /// player again.
    @ObservationIgnored var restoreUserInterface: (() -> Void)?
    /// Set by the presenter while it keeps the session: the window closed.
    @ObservationIgnored var pictureInPictureDidStop: (() -> Void)?
    /// AVKit's restore completion, held until the player brought back is on screen.
    @ObservationIgnored private var pendingRestore: ((Bool) -> Void)?
    @ObservationIgnored private let delegate = Delegate()
    /// Hosts the captions and spinner in the controller's content overlay view (kept here: it is
    /// no child of the controller, see `addContentOverlay`).
    @ObservationIgnored private var contentOverlay: UIViewController?
    /// Hands the view model every settings change, also while Picture in Picture plays on after
    /// Close with no player screen left to do it (Watch History turned off must stop Recap).
    @ObservationIgnored private var settingsStore: SettingsStore?

    init(vm: PlaybackViewModel) {
        self.vm = vm
        // AVKit's play/pause (inline, full screen, Picture in Picture) must not look like a
        // stall to the view model, which would resume the video 2 s later.
        vm.transportIsSystemOwned = true
        controller = AVPlayerViewController()
        controller.player = vm.player
        controller.allowsPictureInPicturePlayback = true
        controller.entersFullScreenWhenPlaybackBegins = false
        controller.delegate = delegate
        delegate.session = self
        contentOverlay = Self.addContentOverlay(PlayerContentOverlay(vm: vm), to: controller)
        let supported = AVPictureInPictureController.isPictureInPictureSupported()
        pipLog.notice("Picture in Picture supported: \(supported, privacy: .public)")
    }

    /// Gives the view model `store`'s settings now (before a load: history, SponsorBlock and the
    /// requests need them), then each time they change, until the session ends or is gone.
    func followSettings(of store: SettingsStore) {
        let isFollowing = settingsStore != nil
        settingsStore = store
        if isFollowing { apply(store.settings) } else { trackSettings() }
    }

    /// Applies the settings and asks to hear of their next change (Observation tells only once).
    private func trackSettings() {
        guard let settingsStore else { return }
        let settings = withObservationTracking {
            settingsStore.settings
        } onChange: { [weak self] in
            // Told before the change is stored: read it once it is, on the main actor.
            Task { @MainActor in self?.trackSettings() }
        }
        apply(settings)
    }

    private func apply(_ settings: AppSettings) {
        vm.updateSettings(settings)
        // Settings › Player › Play in Background: AVPlayer otherwise pauses a video whose app
        // leaves the screen.
        vm.player.audiovisualBackgroundPlaybackPolicy = settings.playsInBackground ? .continuesIfPossible : .pauses
    }

    /// Ends the session for good: the view model closes and the controller lets go of the player.
    func end() {
        settingsStore = nil
        finishRestore(false)
        vm.close()
        controller.player = nil
    }

    /// Tells AVKit whether the player Picture in Picture asked for is back on screen, once.
    func finishRestore(_ restored: Bool) {
        guard let pendingRestore else { return }
        self.pendingRestore = nil
        pendingRestore(restored)
    }

    /// The player's full-screen cover can show: SwiftUI presents one cover or sheet at a time,
    /// so a sheet already up (sign-in, a playlist picker) keeps it from coming back.
    private static var canPresentPlayer: Bool {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        guard let root = (windows.first { $0.isKeyWindow } ?? windows.first)?.rootViewController else { return false }
        return root.presentedViewController == nil
    }

    /// Captions and the loading spinner sit in the controller's content overlay view, between
    /// the video and Apple's controls: it goes full screen with the video, SwiftUI overlays don't.
    /// The hosting controller is not made a child of the player controller: full screen moves
    /// the content overlay view under AVKit's own full-screen controller, and UIKit throws on a
    /// child whose view ends up under another controller.
    private static func addContentOverlay(
        _ rootView: some View, to controller: AVPlayerViewController
    ) -> UIViewController? {
        controller.loadViewIfNeeded()
        guard let content = controller.contentOverlayView else { return nil }
        let overlay = UIHostingController(rootView: rootView)
        overlay.view.backgroundColor = .clear
        overlay.view.isUserInteractionEnabled = false
        overlay.view.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(overlay.view)
        NSLayoutConstraint.activate([
            overlay.view.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            overlay.view.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            overlay.view.topAnchor.constraint(equalTo: content.topAnchor),
            overlay.view.bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ])
        return overlay
    }

    /// Hears Picture in Picture starting, stopping and asking for the player back.
    @MainActor
    private final class Delegate: NSObject, @preconcurrency AVPlayerViewControllerDelegate {
        weak var session: PhonePlayerSession?

        func playerViewControllerWillStartPictureInPicture(_ playerViewController: AVPlayerViewController) {
            session?.isInPictureInPicture = true
        }

        func playerViewController(
            _ playerViewController: AVPlayerViewController,
            failedToStartPictureInPictureWithError error: any Error
        ) {
            pipLog.error("Picture in Picture failed to start: \(error.localizedDescription, privacy: .public)")
            session?.isInPictureInPicture = false
        }

        func playerViewControllerDidStopPictureInPicture(_ playerViewController: AVPlayerViewController) {
            session?.isInPictureInPicture = false
            session?.pictureInPictureDidStop?()
        }

        func playerViewController(
            _ playerViewController: AVPlayerViewController,
            restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler:
                @escaping (Bool) -> Void
        ) {
            // With the player still on screen there is nothing to bring back.
            guard let session, let restore = session.restoreUserInterface else {
                completionHandler(true)
                return
            }
            // No player can come back: the window just closes, which ends the session.
            guard PhonePlayerSession.canPresentPlayer else {
                pipLog.notice("Picture in Picture restore skipped: a sheet is up")
                completionHandler(false)
                return
            }
            // Answered by the player once it is on screen (`finishRestore`).
            session.pendingRestore = completionHandler
            restore()
        }
    }
}
