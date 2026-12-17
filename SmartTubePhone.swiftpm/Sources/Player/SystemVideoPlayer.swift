import AVKit
import SwiftUI

/// Apple's player controls (scrubbing, full screen, AirPlay, Picture in Picture) on `player`.
/// `onFullScreenChange` hears when the video goes full screen and back: the full-screen
/// player covers the view showing it, which SwiftUI takes for that view leaving.
struct SystemVideoPlayer: UIViewControllerRepresentable {
    let player: AVPlayer
    var onFullScreenChange: (Bool) -> Void = { _ in }

    func makeCoordinator() -> Coordinator { Coordinator(onFullScreenChange: onFullScreenChange) }

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        controller.player = player
        controller.allowsPictureInPicturePlayback = true
        controller.entersFullScreenWhenPlaybackBegins = false
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {
        if controller.player !== player { controller.player = player }
        context.coordinator.onFullScreenChange = onFullScreenChange
    }

    @MainActor
    final class Coordinator: NSObject, @preconcurrency AVPlayerViewControllerDelegate {
        var onFullScreenChange: (Bool) -> Void

        init(onFullScreenChange: @escaping (Bool) -> Void) {
            self.onFullScreenChange = onFullScreenChange
        }

        func playerViewController(
            _ playerViewController: AVPlayerViewController,
            willBeginFullScreenPresentationWithAnimationCoordinator coordinator:
                any UIViewControllerTransitionCoordinator
        ) {
            onFullScreenChange(true)
        }

        func playerViewController(
            _ playerViewController: AVPlayerViewController,
            willEndFullScreenPresentationWithAnimationCoordinator coordinator: any UIViewControllerTransitionCoordinator
        ) {
            // Set as it starts closing: the view under it only reappears from here on.
            onFullScreenChange(false)
        }
    }
}
