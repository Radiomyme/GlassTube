import SwiftUI
import UIKit

extension View {
    /// Tells `isWindowed` whether the view's window doesn't fill its screen: an iPad window in
    /// Stage Manager or windowed mode, whose close, minimize and resize controls sit in its
    /// top-leading corner. Neither SwiftUI's safe area nor UIKit's corner-adapted layout regions
    /// leave room for them.
    func readsWindowed(_ isWindowed: Binding<Bool>) -> some View {
        background { WindowedReader(isWindowed: isWindowed) }
    }
}

private struct WindowedReader: UIViewRepresentable {
    @Binding var isWindowed: Bool

    func makeUIView(context: Context) -> ReaderView {
        let view = ReaderView()
        view.isUserInteractionEnabled = false
        view.report = { isWindowed = $0 }
        return view
    }

    func updateUIView(_ view: ReaderView, context: Context) { view.report = { isWindowed = $0 } }

    final class ReaderView: UIView {
        var report: ((Bool) -> Void)?
        private var reported: Bool?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            setNeedsLayout()
        }

        /// A resized window lays its views out again.
        override func layoutSubviews() {
            super.layoutSubviews()
            guard let scene = window?.windowScene else { return }
            // Window controls are the iPad's: an iPhone's scene says it isn't full screen either.
            let isWindowed = scene.traitCollection.userInterfaceIdiom == .pad && !scene.isFullScreen
            guard isWindowed != reported else { return }
            reported = isWindowed
            // Not during the layout pass: SwiftUI's state changes after it.
            Task { @MainActor [weak self] in self?.report?(isWindowed) }
        }
    }
}
