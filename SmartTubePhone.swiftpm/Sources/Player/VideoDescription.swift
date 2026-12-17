import SmartTubeKit
import SwiftUI

/// The description, three lines until tapped, then the chapters: tapping one jumps to it.
struct VideoDescription: View {
    let vm: PlaybackViewModel
    let video: Video
    @State private var isExpanded = false

    private var text: String { vm.nextDescription ?? video.description ?? "" }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if !text.isEmpty {
                Text(text)
                    .font(.footnote)
                    .lineLimit(isExpanded ? nil : 3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(.quaternary.opacity(0.6), in: .rect(cornerRadius: PhoneTheme.cornerRadius))
                    .contentShape(.rect)
                    .onTapGesture { withAnimation(.snappy) { isExpanded.toggle() } }
            }
            if !vm.chapters.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Chapters").font(.headline)
                    ScrollView(.horizontal) {
                        HStack(spacing: 10) {
                            ForEach(vm.chapters) { chapter in
                                Button {
                                    vm.seek(to: chapter.startTime)
                                } label: {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(Duration.seconds(chapter.startTime), format: .time(pattern: .minuteSecond))
                                            .font(.caption.monospacedDigit())
                                            .foregroundStyle(PhoneTheme.accent)
                                        Text(chapter.title).font(.caption.weight(.medium)).lineLimit(2)
                                            .multilineTextAlignment(.leading)
                                    }
                                    .frame(width: 150, alignment: .leading)
                                    .padding(10)
                                    .background(
                                        .quaternary.opacity(0.6), in: .rect(cornerRadius: PhoneTheme.cornerRadius))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .scrollIndicators(.hidden)
                }
            }
        }
    }
}
