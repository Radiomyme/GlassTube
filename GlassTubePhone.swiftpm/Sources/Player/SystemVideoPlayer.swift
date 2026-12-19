import AVKit
import SwiftUI

/// Apple's player controls (scrubbing, full screen, AirPlay, Picture in Picture) on the
/// session's player. The session's own controller is shown, so a player opened again on a
/// session (Picture in Picture brought back) shows the controller that has the video.
struct SystemVideoPlayer: UIViewControllerRepresentable {
    let session: PhonePlayerSession

    func makeUIViewController(context: Context) -> AVPlayerViewController { session.controller }

    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {}
}
