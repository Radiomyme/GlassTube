import AVKit
import SwiftUI

/// Apple's player controls (scrubbing, full screen, AirPlay, Picture in Picture) on the
/// session's player. The session's own controller is shown, so a player opened again on a
/// session (Picture in Picture brought back) shows the controller that has the video.
struct SystemVideoPlayer: UIViewControllerRepresentable {
    let session: PhonePlayerSession
    /// Rounds the video's corners, set on the controller's view: a SwiftUI clip shape doesn't
    /// reach into Apple's player.
    var cornerRadius: CGFloat = 0

    func makeUIViewController(context: Context) -> AVPlayerViewController { session.controller }

    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {
        guard controller.view.layer.cornerRadius != cornerRadius else { return }
        controller.view.layer.cornerRadius = cornerRadius
        controller.view.layer.cornerCurve = .continuous
        controller.view.clipsToBounds = cornerRadius > 0
    }
}
