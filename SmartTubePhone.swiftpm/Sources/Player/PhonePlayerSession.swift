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
    private(set) var isInPictureInPicture = false
    /// The video was loaded once: a player opened again on this session doesn't reload it.
    @ObservationIgnored var hasStarted = false
    /// Set by the presenter while it keeps the session: the window's restore button opens the
    /// player again.
    @ObservationIgnored var restoreUserInterface: (() -> Void)?
    /// Set by the presenter while it keeps the session: the window closed.
    @ObservationIgnored var pictureInPictureDidStop: (() -> Void)?
    @ObservationIgnored private let delegate = Delegate()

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
        Self.addContentOverlay(PlayerContentOverlay(vm: vm), to: controller)
        let supported = AVPictureInPictureController.isPictureInPictureSupported()
        pipLog.notice("Picture in Picture supported: \(supported, privacy: .public)")
    }

    /// Ends the session for good: the view model closes and the controller lets go of the player.
    func end() {
        vm.close()
        controller.player = nil
    }

    /// Captions and the loading spinner sit in the controller's content overlay view, between
    /// the video and Apple's controls: it goes full screen with the video, SwiftUI overlays don't.
    private static func addContentOverlay(_ rootView: some View, to controller: AVPlayerViewController) {
        controller.loadViewIfNeeded()
        guard let content = controller.contentOverlayView else { return }
        let overlay = UIHostingController(rootView: rootView)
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
            session?.restoreUserInterface?()
            completionHandler(true)
        }
    }
}
