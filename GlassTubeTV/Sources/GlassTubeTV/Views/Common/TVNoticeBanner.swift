import SwiftUI

// MARK: - TVNoticeBanner
//
// The corner message of `TVCardPresenter.notice`: glass, top right, under the tab bar. It never
// takes the focus and goes after a few seconds (errors stay longer, to be read).

struct TVNoticeBanner: View {
    @Binding var notice: TVNotice?

    private static let shownFor: Duration = .seconds(3)
    private static let errorShownFor: Duration = .seconds(6)

    var body: some View {
        ZStack(alignment: .topTrailing) {
            if let notice {
                banner(notice)
                    .id(notice.id)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .padding(.top, 60)
        .padding(.trailing, 80)
        .animation(.spring(duration: 0.45), value: notice)
        .allowsHitTesting(false)
        .task(id: notice?.id) {
            guard let current = notice else { return }
            try? await Task.sleep(for: current.isError ? Self.errorShownFor : Self.shownFor)
            guard !Task.isCancelled, notice?.id == current.id else { return }
            notice = nil
        }
    }

    private func banner(_ notice: TVNotice) -> some View {
        HStack(alignment: .top, spacing: 20) {
            Image(systemName: notice.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .font(.system(size: 34, weight: .semibold))
                .foregroundStyle(notice.isError ? GlassTubeTheme.warning : GlassTubeTheme.accent)
            VStack(alignment: .leading, spacing: 4) {
                Text(notice.title)
                    .font(.system(size: 28, weight: .semibold))
                if let detail = notice.detail, !detail.isEmpty {
                    Text(detail)
                        .font(.system(size: 23, weight: .regular))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
        }
        .frame(maxWidth: 640, alignment: .leading)
        .padding(.horizontal, 30)
        .padding(.vertical, 22)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 30))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(AccessibilityID.notice)
    }
}
