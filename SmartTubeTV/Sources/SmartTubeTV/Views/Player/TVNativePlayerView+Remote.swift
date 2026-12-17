import AVKit
import SmartTubeCore
import SwiftUI
import os

// MARK: - Siri Remote
//
// The presses the player takes before AVKit: Select for the end screen, Up Next and the skip
// button, Left/Right on the end cards, and the focused control's label.

extension TVNativePlayerView.Coordinator {
    func attachEndScreenShortcuts(to view: UIView) {
        for step in [-1, 1] {
            let move: () -> Void = { [weak self] in self?.vm?.moveEndScreenPick(by: step) }
            endScreenShortcuts.append(
                TVNativePressShortcut(step < 0 ? .leftArrow : .rightArrow, on: view, action: move))
            endScreenShortcuts.append(
                TVNativePressShortcut(swipe: step < 0 ? .left : .right, on: view, action: move))
        }
        for shortcut in endScreenShortcuts {
            shortcut.receivesPress = { [weak self] in self?.endScreenTakesPresses ?? false }
        }
    }

    /// What Select does now, first match: opens the highlighted end card, plays the Up Next
    /// video, skips the segment. Nil leaves the press to AVKit.
    func selectAction() -> (() -> Void)? {
        guard let vm, let state = lastState else { return nil }
        if state.endScreenPick != nil, endScreenTakesPresses {
            return { [weak self] in
                vm.chooseEndScreenPick { id, title in self?.actions?.openPage(.playlist(id: id, title: title)) }
            }
        }
        // AVKit shows the transport bar when the video ends, with the scrubber focused; a
        // focused button, tab or info-panel card keeps Select.
        if state.upNextVideoId != nil, state.endScreenPick == nil, videoOrScrubberFocused {
            return { vm.playUpNextNow() }
        }
        if state.skipSegment != nil, !overlayModel.transportBarVisible {
            return { vm.skipToastSegment() }
        }
        return nil
    }

    /// The end-screen bubble takes presses while the transport bar is hidden, and once the
    /// video has ended: AVKit then shows the bar with the scrubber focused.
    var endScreenTakesPresses: Bool {
        guard let vm else { return false }
        return !overlayModel.transportBarVisible || (vm.playbackHasEnded && videoOrScrubberFocused)
    }

    /// AVKit labels none of the transport bar's icon buttons; the overlay shows the focused
    /// one's name above it. Wider controls (the info panel's tabs, menu rows) show their own.
    func focusMoved(to view: UIView?) {
        overlayModel.panelOverPlayer = controller?.presentedViewController != nil
        guard let view, let controller, view.isDescendant(of: controller.view) else {
            videoOrScrubberFocused = false
            overlayModel.focusedControl = nil
            return
        }
        videoOrScrubberFocused = view.bounds.width >= controller.view.bounds.width
        guard let overlay = controller.contentOverlayView, view.bounds.width <= Self.iconButtonMaxWidth,
            let label = view.accessibilityLabel, !label.isEmpty
        else {
            overlayModel.focusedControl = nil
            return
        }
        overlayModel.focusedControl = TVNativeFocusedControl(
            label: label, frame: view.convert(view.bounds, to: overlay))
    }

    static let iconButtonMaxWidth: CGFloat = 140
}
