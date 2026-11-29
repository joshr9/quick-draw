import PencilKit
import QuickDrawCore
import SwiftUI

struct BoardRepresentable: UIViewRepresentable {
    let session: BoardSession
    let theme: BoardTheme
    let style: CourtStyle
    /// Area between the toolbars, in window coordinates.
    let fitRect: CGRect
    /// The floating menu's frame (window coordinates), or .zero when there is none or it's tucked away.
    var floatingMenuRect: CGRect = .zero

    func makeUIView(context: Context) -> CanvasHostView {
        let host = CanvasHostView()
        session.host = host
        host.theme = theme
        host.style = style
        host.mode = session.courtMode
        host.onDrawingChanged = { [weak session, weak host] drawing, isEdit in
            guard let session, let host else { return }
            let canonical = host.theme.remap(drawing, to: .light)
            DispatchQueue.main.async { session.drawingDidChange(canonical, isEdit: isEdit) }
        }
        host.onNearFloatingControl = { [weak session] near in
            DispatchQueue.main.async { session?.penNearFloatingMenu = near }
        }
        host.onCleanedUp = { what in
            // The coach found player markers on their own: that tip has done its job.
            if what.contains(where: { $0.contains("player") }) { PlayersTip().invalidate(reason: .actionPerformed) }
        }
        host.onHistoryGesture = { [weak session] redo, did in
            DispatchQueue.main.async { session?.historyGestureDidFire(redo: redo, did: did) }
        }
        host.onPencilSwitchEraser = { [weak session] in
            DispatchQueue.main.async { session?.erasing.toggle() }
        }
        host.onPencilNextColor = { [weak session] in
            DispatchQueue.main.async { session?.nextColor() }
        }
        host.onPlayback = { [weak session] time, duration, step, paused in
            session?.playbackDidUpdate(time: time, duration: duration, step: step, paused: paused)
        }
        host.onHingeChanged = { [weak session] hasHinge in
            DispatchQueue.main.async { if session?.isFoldable != hasHinge { session?.isFoldable = hasHinge } }
        }
        host.halfBasketLeft = session.halfBasketLeft
        host.onOffscreenMarksChanged = { [weak session] n in
            DispatchQueue.main.async { session?.hiddenMarks = n }
        }
        host.fitRectInWindow = fitRect
        // VoiceOver: the finger-tap gestures as actions on the board.
        host.canvas.accessibilityCustomActions = [
            UIAccessibilityCustomAction(name: "Undo") { [weak session] _ in session?.undo(); return true },
            UIAccessibilityCustomAction(name: "Redo") { [weak session] _ in session?.redo(); return true },
        ]
        host.load(canonical: session.drawing)
        host.setTool(session.tool(for: theme))
        host.cleanupEnabled = session.autoClean
        return host
    }

    func updateUIView(_ host: CanvasHostView, context: Context) {
        host.theme = theme
        host.style = style
        host.halfBasketLeft = session.halfBasketLeft
        host.splitAtHinge = session.isFoldable && session.isExpanded
        host.mode = session.courtMode
        host.fitRectInWindow = fitRect
        host.floatingControlRectInWindow = floatingMenuRect
        // VoiceOver: what's on the board right now.
        let marks = session.drawing.strokes.count
        let court = session.courtMode == .half ? "Half court" : "Full court"
        host.canvas.accessibilityValue = marks == 0 ? "\(court), empty" : "\(court), \(marks) mark\(marks == 1 ? "" : "s")"
            + (session.activePlayName.map { ", \($0)" } ?? "")
        host.setTool(session.tool(for: theme))
        host.cleanupEnabled = session.autoClean
    }
}
