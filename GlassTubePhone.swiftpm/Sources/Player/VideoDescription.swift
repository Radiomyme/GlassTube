import GlassTubeKit
import SwiftUI

/// The description, three lines until tapped (five in a regular-width window), then the
/// chapters: tapping one jumps to it.
struct VideoDescription: View {
    let vm: PlaybackViewModel
    let video: Video
    @State private var isExpanded = false
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    private var text: String { vm.nextDescription ?? video.description ?? "" }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if !text.isEmpty {
                Text(text)
                    .font(.footnote)
                    .lineLimit(isExpanded ? nil : horizontalSizeClass == .regular ? 5 : 3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(.quaternary.opacity(0.6), in: .rect(cornerRadius: PhoneTheme.cornerRadius))
                    .contentShape(.rect)
                    .onTapGesture { withAnimation(.snappy) { isExpanded.toggle() } }
            }
            if !vm.chapters.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Chapters").font(.headline)
                    ChapterStrip(vm: vm)
                }
            }
        }
    }
}

/// The chapters side by side, the one playing marked and kept in view; wider cards where the
/// window has room.
private struct ChapterStrip: View {
    let vm: PlaybackViewModel
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    /// The chapter playing now: the last one started.
    private var currentChapterID: Chapter.ID? {
        vm.chapters.last { $0.startTime <= vm.currentTime }?.id
    }

    var body: some View {
        let current = currentChapterID
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: 10) {
                    ForEach(vm.chapters) { chapter in
                        Button {
                            vm.seek(to: chapter.startTime)
                        } label: {
                            card(chapter, isCurrent: chapter.id == current)
                        }
                        .buttonStyle(.plain)
                        .contentShape(.hoverEffect, .rect(cornerRadius: PhoneTheme.cornerRadius))
                        .hoverEffect(.lift)
                        .id(chapter.id)
                    }
                }
                .padding(.vertical, 2)
            }
            .scrollIndicators(.hidden)
            .onChange(of: current) { _, id in
                guard let id else { return }
                withAnimation(.snappy) { proxy.scrollTo(id, anchor: .center) }
            }
        }
    }

    private func card(_ chapter: Chapter, isCurrent: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(Duration.seconds(chapter.startTime), format: .time(pattern: .minuteSecond))
                .font(.caption.monospacedDigit())
                .foregroundStyle(isCurrent ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
            Text(chapter.title).font(.caption.weight(.medium)).lineLimit(2)
                .multilineTextAlignment(.leading)
        }
        .frame(width: horizontalSizeClass == .regular ? 190 : 150, alignment: .leading)
        .padding(10)
        .background(.quaternary.opacity(isCurrent ? 1 : 0.6), in: .rect(cornerRadius: PhoneTheme.cornerRadius))
        .overlay {
            if isCurrent {
                RoundedRectangle(cornerRadius: PhoneTheme.cornerRadius).strokeBorder(.tint, lineWidth: 1.5)
            }
        }
    }
}
