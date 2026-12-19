import GlassTubeKit
import SwiftUI

/// What sits on the video in Apple's player's content overlay view (`PhonePlayerSession`), in
/// line and full screen: the loading spinner and the caption line.
struct PlayerContentOverlay: View {
    let vm: PlaybackViewModel

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.clear
            if vm.isLoading {
                ProgressView().tint(.white).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            CaptionOverlay(cue: vm.currentCaptionCue)
        }
    }
}

/// The caption line YouTube's captions show now, over the foot of the video.
struct CaptionOverlay: View {
    let cue: CaptionCue?

    var body: some View {
        if let cue, !cue.text.isEmpty {
            Text(cue.text)
                .font(.callout.weight(.medium))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(.black.opacity(0.7), in: .rect(cornerRadius: 6))
                .padding(.bottom, 28)
                .padding(.horizontal)
                .allowsHitTesting(false)
        }
    }
}

/// SponsorBlock's Show Skip Button: the segment playing now, and a tap skips it. A SwiftUI
/// overlay (in line and in the landscape player): Apple's content overlay view takes no touches.
struct SkipSegmentButton: View {
    let vm: PlaybackViewModel

    var body: some View {
        if let segment = vm.currentToastSegment {
            Button {
                vm.skipToastSegment()
            } label: {
                Label("Skip \(segment.category.displayName)", systemImage: AppSymbol.skipSegment)
                    .font(.footnote.weight(.semibold))
            }
            .buttonStyle(.glass)
            .padding(.trailing, 10)
            .padding(.bottom, 48)
            .transition(.opacity)
        }
    }
}

/// Autoplay's next video and the seconds until it plays, with Play Now and Cancel.
struct UpNextCard: View {
    let countdown: UpNextCountdown
    let vm: PlaybackViewModel

    var body: some View {
        HStack(spacing: 12) {
            VideoThumbnail(video: countdown.video, maxPixelSize: 320).frame(width: 120)
            VStack(alignment: .leading, spacing: 6) {
                Text("Up next in \(countdown.secondsLeft)").font(.caption).foregroundStyle(.secondary)
                Text(countdown.video.shownTitle).font(.subheadline.weight(.semibold)).lineLimit(2)
                HStack {
                    Button("Play Now") { vm.playUpNextNow() }.buttonStyle(.borderedProminent)
                    Button("Cancel", role: .cancel) { vm.cancelUpNext() }.buttonStyle(.bordered)
                }
                .controlSize(.small)
            }
        }
        .padding(12)
        .background(.quaternary.opacity(0.6), in: .rect(cornerRadius: PhoneTheme.cornerRadius))
    }
}
