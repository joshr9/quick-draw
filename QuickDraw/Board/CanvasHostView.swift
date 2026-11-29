import PencilKit
import QuickDrawCore
import SwiftUI
import UIKit

/// Owns its undo stack so SwiftUI's responder chain can't mix stacks.
final class QDCanvasView: PKCanvasView {
    private let ownUndoManager = UndoManager()
    override var undoManager: UndoManager? { ownUndoManager }
}

/// Draws the court in court space. Layers are positioned with one affine transform (scale + offset),
/// so the court always lines up exactly with the PencilKit canvas above it.
final class CourtLayerView: UIView {
    private let surface = CAShapeLayer()
    private let paint = CAShapeLayer()
    private let lines = CAShapeLayer()
    private let boundary = CAShapeLayer()
    private let dashed = CAShapeLayer()
    private let rims = CAShapeLayer()
    private let cutMask = CALayer()
    private var shapeLayers: [CAShapeLayer] { [surface, paint, lines, boundary, dashed, rims] }

    var theme: BoardTheme = .light { didSet { applyTheme() } }
    var style: CourtStyle = .classic { didSet { applyTheme() } }
    private var palette: CourtPalette { CourtPalette(style: style, theme: theme) }
    private var lastFit: CGFloat = 1

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        let p = CourtGeometry.paths
        surface.path = CGPath(rect: CourtGeometry.courtRect, transform: nil)
        paint.path = p.paint
        lines.path = p.lines
        boundary.path = p.boundary
        dashed.path = p.dashed
        rims.path = p.rims
        for l in shapeLayers {
            l.anchorPoint = .zero
            l.position = .zero
            l.lineJoin = .round
            l.lineCap = .round
            layer.addSublayer(l)
        }
        for l in [lines, boundary, dashed, rims] { l.fillColor = nil }
        cutMask.backgroundColor = UIColor.black.cgColor
        applyTheme() // didSet doesn't fire inside init
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Maps court space onto this view: `view point = court point × fit − offset`.
    /// With `hideBeyondX` set (half court), no markings are drawn past that court-space x: just the half court,
    /// with clean white floor beyond it.
    func place(offset: CGPoint, fit: CGFloat, hideBeyondX: CGFloat?) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        let t = CGAffineTransform(translationX: -offset.x, y: -offset.y).scaledBy(x: fit, y: fit)
        for l in shapeLayers { l.setAffineTransform(t) }
        lastFit = fit
        let unit = palette.weight / max(fit, 0.01) // one screen point (× style weight), in court units
        lines.lineWidth = 1.25 * unit
        dashed.lineWidth = 1.25 * unit
        dashed.lineDashPattern = [NSNumber(value: Double(6 * unit)), NSNumber(value: Double(5 * unit))]
        boundary.lineWidth = 2 * unit
        rims.lineWidth = 1.5 * unit

        if let x = hideBeyondX, bounds.width > 0 {
            // Flush with the outer edge of the half-court line, so the sidelines end square on it.
            // A solid rectangle, not a gradient: gradients render at 1× and smeared the edge past the line.
            let cut = (x + lines.lineWidth / 2) * fit - offset.x
            cutMask.frame = CGRect(x: 0, y: 0, width: max(0, cut), height: bounds.height)
            layer.mask = cutMask
        } else {
            layer.mask = nil
        }
        CATransaction.commit()
    }

    private func applyTheme() {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        let p = palette
        surface.fillColor = p.court.cgColor
        paint.fillColor = p.paint?.cgColor
        for l in [lines, boundary, dashed, rims] { l.strokeColor = p.line.cgColor }
        let unit = p.weight / max(lastFit, 0.01)
        lines.lineWidth = 1.25 * unit
        dashed.lineWidth = 1.25 * unit
        boundary.lineWidth = 2 * unit
        rims.lineWidth = 1.5 * unit
        CATransaction.commit()
    }
}

/// The drawing surface: court layer + PencilKit canvas, both in court space.
///
/// - The canvas is a fixed-zoom scroll view: content coordinates are court units (inches), so strokes
///   never distort when the screen size changes.
/// - Half court is the same canvas showing only the left end; no markings are drawn past the half-court line.
/// - The screen itself is the whiteboard: no frame or card, the court is drawn straight onto the surface.
final class CanvasHostView: UIView, PKCanvasViewDelegate {
    let board = UIView()
    let court = CourtLayerView()
    let canvas = QDCanvasView()
    private let cleanup = StrokeCleanup()

    var cleanupEnabled = true
    /// Half court with the basket on the left instead of the top (foldable phones).
    var halfBasketLeft = false {
        didSet {
            guard halfBasketLeft != oldValue else { return }
            // Rotating the half court: a quick cross-fade into the new orientation (drawings come along).
            guard window != nil, mode == .half, !UIAccessibility.isReduceMotionEnabled else { setNeedsLayout(); return }
            UIView.transition(with: self, duration: 0.28, options: [.transitionCrossDissolve, .allowUserInteraction]) {
                self.setNeedsLayout()
                self.layoutIfNeeded()
            }
        }
    }
    /// Unfolded Duo: center the full court on the hinge (the screen's middle) so each panel holds exactly one half.
    var splitAtHinge = false {
        didSet { if splitAtHinge != oldValue { setNeedsLayout() } }
    }
    /// A floating control (the folded Duo's glass menu), in window coordinates. While a stroke comes within
    /// reach of it, `onNearFloatingControl(true)` fires so the control can fade out of the way.
    var floatingControlRectInWindow: CGRect = .zero
    var onNearFloatingControl: ((Bool) -> Void)?
    private var nearFloatingControl = false
    /// Reports what shape cleanup just did ("arrow", "player O", …), for first-run tips.
    var onCleanedUp: (([String]) -> Void)?
    /// Two-finger tap (undo) or three-finger tap (redo) on the board; `did` is false when there was nothing to do.
    var onHistoryGesture: ((_ redo: Bool, _ did: Bool) -> Void)?
    /// Apple Pencil double-tap or squeeze, mapped from the coach's system preference.
    var onPencilSwitchEraser: (() -> Void)?
    var onPencilNextColor: (() -> Void)?
    /// Reports whether this device has a hinge (an iPhone Duo), as soon as UIKit knows.
    var onHingeChanged: ((Bool) -> Void)?
    /// Reports the drawing in the current theme's palette, and whether the coach changed it (a stroke, erase,
    /// undo, clear) as opposed to the app (opening a play, an appearance change re-coloring the ink).
    var onDrawingChanged: ((_ drawing: PKDrawing, _ isEdit: Bool) -> Void)?
    /// Number of marks entirely off screen (for the "more on full court" hint).
    var onOffscreenMarksChanged: ((Int) -> Void)?
    /// The area not covered by toolbars, in window coordinates. The court is fitted inside it;
    /// the floor still runs under the toolbars to the screen edges.
    var fitRectInWindow: CGRect = .zero {
        didSet { if fitRectInWindow != oldValue { setNeedsLayout() } }
    }

    private(set) var layout = CourtLayout(region: CourtSpace.region(for: .half), rotated: true, fit: 0)
    /// The part of court space currently on screen.
    private(set) var visibleCourtRect: CGRect = .zero
    private var lastOffscreenMarks = -1
    private var lastDrawing = PKDrawing()
    private var applyingProgrammaticChange = false
    private var dashTimer: Timer?

    var mode: CourtMode = .half {
        didSet {
            guard mode != oldValue else { return }
            animateCourtChange()
        }
    }

    var theme: BoardTheme = .light {
        didSet {
            guard theme != oldValue else { return }
            // Chalk ↔ Carbon: the board changes material in one short cross-fade.
            UIView.transition(with: self, duration: QD.Motion.appearance, options: [.transitionCrossDissolve, .allowUserInteraction]) {
                self.court.theme = self.theme
                self.applyChrome()
                // Ink swaps palette slots (neutral ink flips black ↔ white). The saved drawing is stored in the
                // Chalk palette, so nothing is lost; undo history holds old-palette drawings, so it's dropped.
                self.setDrawingProgrammatically(oldValue.remap(self.canvas.drawing, to: self.theme), isEdit: false)
            }
            canvas.undoManager?.removeAllActions()
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .white
        addSubview(board)
        applyChrome()
        board.addSubview(court)
        board.addSubview(canvas)
        // Always light: stops PencilKit from inverting ink. Dark mode is our own BoardTheme.
        board.overrideUserInterfaceStyle = .light
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.drawingPolicy = .anyInput
        canvas.isScrollEnabled = false
        canvas.bounces = false
        canvas.bouncesZoom = false
        canvas.showsVerticalScrollIndicator = false
        canvas.showsHorizontalScrollIndicator = false
        canvas.contentInsetAdjustmentBehavior = .never
        canvas.delegate = self
        // iOS 26 softens scroll-view edges with a blur; on a board that blurred the court lines near the edges.
        for edge in [canvas.topEdgeEffect, canvas.bottomEdgeEffect, canvas.leftEdgeEffect, canvas.rightEdgeEffect] {
            edge.isHidden = true
        }
        canvas.accessibilityLabel = "Basketball court drawing board"
        canvas.accessibilityHint = "Draw with one finger or Apple Pencil."
        observeHinge()
        let observer = TouchObserver { [weak self] point in self?.penMoved(to: point) }
        canvas.addGestureRecognizer(observer)
        addHistoryGestures()
        addInteraction(UIPencilInteraction(delegate: self))
    }

    /// While the eraser is in hand, the tray's own eraser rides along with the finger or Pencil: felt edge on the
    /// touch, tilted as if held, with a small dot marking the exact spot it rubs (the artwork alone would hide it).
    private let eraserCursorHeight: CGFloat = 56
    private lazy var eraserCursor: UIView = {
        let h = eraserCursorHeight, w = h * 26 / 50
        let container = UIView(frame: CGRect(x: 0, y: 0, width: w, height: h))
        container.isUserInteractionEnabled = false
        container.alpha = 0
        let art = UIImageView(frame: container.bounds)
        art.contentMode = .scaleAspectFit
        art.tag = 1
        art.layer.shadowColor = UIColor.black.cgColor
        art.layer.shadowOpacity = 0.28
        art.layer.shadowRadius = 5
        art.layer.shadowOffset = CGSize(width: 2, height: 4)
        container.addSubview(art)
        // Pivot on the felt edge so the tilt keeps that edge on the touch.
        container.layer.anchorPoint = CGPoint(x: 0.5, y: 1)
        container.transform = CGAffineTransform(rotationAngle: -0.18)
        addSubview(container)
        return container
    }()
    private lazy var eraserContact: UIView = {
        let d: CGFloat = 8
        let v = UIView(frame: CGRect(x: 0, y: 0, width: d, height: d))
        v.layer.cornerRadius = d / 2
        v.layer.borderWidth = 1.5
        v.isUserInteractionEnabled = false
        v.alpha = 0
        addSubview(v)
        return v
    }()

    private func moveEraserRing(to point: CGPoint?) {
        let cursor = eraserCursor, contact = eraserContact
        guard canvas.tool is PKEraserTool, let point else {
            if cursor.alpha > 0 { UIView.animate(withDuration: 0.15) { cursor.alpha = 0; contact.alpha = 0 } }
            return
        }
        if let art = cursor.viewWithTag(1) as? UIImageView, art.image == nil || art.accessibilityIdentifier != "\(theme)" {
            // The opposite of the board's look, so it stands out: the light eraser on a dark court and vice versa.
            art.image = eraserImage(height: eraserCursorHeight, dark: theme != .dark)
            art.accessibilityIdentifier = "\(theme)"
        }
        let ink = theme == .dark ? UIColor.white : UIColor.black
        contact.layer.borderColor = ink.withAlphaComponent(0.7).cgColor
        contact.backgroundColor = ink.withAlphaComponent(0.15)
        let p = convert(point, from: nil)
        bringSubviewToFront(cursor)
        bringSubviewToFront(contact)
        cursor.center = p // anchor is the felt edge
        contact.center = p
        if cursor.alpha < 1 {
            UIView.animate(withDuration: 0.12) { cursor.alpha = 1; contact.alpha = 1 }
        }
    }

    /// Erased ink doesn't just vanish: it fades and shrinks away where it was.
    private func animateRemoval(from old: PKDrawing, to new: PKDrawing) {
        guard window != nil, !UIAccessibility.isReduceMotionEnabled, layout.fit > 0 else { return }
        func key(_ s: PKStroke) -> String {
            let p = s.path.first?.location ?? .zero
            return "\(s.path.creationDate.timeIntervalSinceReferenceDate)-\(s.path.count)-\(p.x)-\(p.y)"
        }
        var remaining: [String: Int] = [:]
        for s in new.strokes { remaining[key(s), default: 0] += 1 }
        var removed: [PKStroke] = []
        for s in old.strokes {
            let k = key(s)
            if let n = remaining[k], n > 0 { remaining[k] = n - 1 } else { removed.append(s) }
        }
        guard !removed.isEmpty else { return }
        let gone = PKDrawing(strokes: removed)
        let bounds = gone.bounds.insetBy(dx: -4, dy: -4)
        guard !bounds.isNull, bounds.width > 0 else { return }
        let fit = layout.fit, o = canvas.contentOffset
        var image = UIImage()
        UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
            image = gone.image(from: bounds, scale: fit * (window?.screen.scale ?? 3))
        }
        let view = UIImageView(image: image)
        view.frame = CGRect(x: bounds.minX * fit - o.x, y: bounds.minY * fit - o.y,
                            width: bounds.width * fit, height: bounds.height * fit)
        view.isUserInteractionEnabled = false
        board.insertSubview(view, aboveSubview: canvas)
        UIView.animate(withDuration: 0.3, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) {
            view.alpha = 0
            view.transform = CGAffineTransform(scaleX: 0.92, y: 0.92)
        } completion: { _ in view.removeFromSuperview() }
    }

    /// Follows the pen so a floating control can step aside while ink passes near it. `nil` = lifted.
    private func penMoved(to point: CGPoint?) {
        moveEraserRing(to: point)
        // The touch lifted. PencilKit doesn't always report the end of a quick Apple Pencil tap, which left the
        // tap's dot sitting on the board (unrecognized) until the next stroke; the lift itself is enough.
        if point == nil, toolInUse {
            toolInUse = false
            scheduleIdlePass()
        }
        let near: Bool
        if let point, !floatingControlRectInWindow.isEmpty {
            near = floatingControlRectInWindow.insetBy(dx: -56, dy: -56).contains(point)
        } else {
            near = false
        }
        guard near != nearFloatingControl else { return }
        nearFloatingControl = near
        onNearFloatingControl?(near)
    }

    /// Two fingers tap: undo. Three: redo. A second finger landing cancels the finger stroke the first one began
    /// (so the tap leaves no dot behind); a Pencil stroke is never cancelled this way, so a resting palm is safe.
    private func addHistoryGestures() {
        let canceller = MultiTouchCanceller { [weak self] in
            guard let self else { return }
            let draw = self.canvas.drawingGestureRecognizer
            draw.isEnabled = false
            draw.isEnabled = true
        }
        canvas.addGestureRecognizer(canceller)
        let three = UITapGestureRecognizer(target: self, action: #selector(threeFingerTap))
        three.numberOfTouchesRequired = 3
        let two = UITapGestureRecognizer(target: self, action: #selector(twoFingerTap))
        two.numberOfTouchesRequired = 2
        two.require(toFail: three)
        for g in [two, three] {
            g.cancelsTouchesInView = false
            g.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
            canvas.addGestureRecognizer(g)
        }
    }

    @objc private func twoFingerTap() {
        guard canvas.undoManager?.canUndo == true else { onHistoryGesture?(false, false); return }
        undo()
        onHistoryGesture?(false, true)
    }

    @objc private func threeFingerTap() {
        guard canvas.undoManager?.canRedo == true else { onHistoryGesture?(true, false); return }
        redo()
        onHistoryGesture?(true, true)
    }

    private func observeHinge() {
        guard #available(iOS 27.1, *) else { return }
        let interaction = UIHingeInteraction { [weak self] _, update in
            self?.onHingeChanged?(update.hinge != nil)
        }
        addInteraction(interaction)
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Replaces the drawing (e.g. opening a play). `canonical` is in the light palette.
    /// `animated`: a quick cross-fade of the ink (moving between steps of a play); the court stays still.
    func load(canonical: PKDrawing, animated: Bool = false) {
        let before = animated && window != nil && !UIAccessibility.isReduceMotionEnabled ? inkSnapshot() : nil
        setDrawingProgrammatically(BoardTheme.light.remap(canonical, to: theme), isEdit: false)
        canvas.undoManager?.removeAllActions()
        uprightNumbers()
        if animation != nil { renderPlaybackFrame() }
        if let before {
            board.insertSubview(before, aboveSubview: canvas)
            canvas.alpha = 0
            UIView.animate(withDuration: 0.28, delay: 0, options: [.allowUserInteraction, .curveEaseInOut]) {
                before.alpha = 0
                self.canvas.alpha = 1
            } completion: { _ in before.removeFromSuperview() }
        }
    }

    func setTool(_ tool: PKTool) { canvas.tool = tool }

    /// An undoable change to the whole board from a menu (clear lines, place a formation). `canonical` palette.
    func applyEdit(canonical: PKDrawing, actionName: String) {
        let before = window != nil && !UIAccessibility.isReduceMotionEnabled ? inkSnapshot() : nil
        replaceDrawing(with: BoardTheme.light.remap(canonical, to: theme), actionName: actionName)
        uprightNumbers()
        if let before {
            board.insertSubview(before, aboveSubview: canvas)
            UIView.animate(withDuration: 0.25, animations: { before.alpha = 0 }) { _ in before.removeFromSuperview() }
        }
    }

    /// The court is shown turned 90° (so new numbers are drawn to read upright).
    var boardTurned: Bool { layout.rotated }
    /// Court units per screen point (markers are a fixed size on screen).
    var unitsPerPoint: CGFloat { 1 / max(layout.fit, 0.01) }

    /// The court's look (Classic / Hardwood / Chalkboard).
    var style: CourtStyle = .classic {
        didSet {
            guard style != oldValue else { return }
            UIView.transition(with: self, duration: QD.Motion.appearance, options: [.transitionCrossDissolve, .allowUserInteraction]) {
                self.court.style = self.style
                self.applyChrome()
            }
        }
    }

    private func applyChrome() {
        backgroundColor = CourtPalette(style: style, theme: theme).floor
    }

    func undo() { performUndoRedo { canvas.undoManager?.undo() } }
    func redo() { performUndoRedo { canvas.undoManager?.redo() } }

    /// Undoable: programmatic drawing changes aren't registered by PencilKit, so we do it.
    /// The drawing clears instantly; a snapshot of the ink is then wiped off the board, left to right,
    /// while the court lines stay still.
    func clear() {
        guard !canvas.drawing.strokes.isEmpty else { return }
        let ink = inkSnapshot()
        replaceDrawing(with: PKDrawing(), actionName: "Clear")
        UIAccessibility.post(notification: .announcement, argument: "Board cleared")
        board.insertSubview(ink, aboveSubview: canvas)
        guard !UIAccessibility.isReduceMotionEnabled else {
            UIView.animate(withDuration: 0.15, animations: { ink.alpha = 0 }) { _ in ink.removeFromSuperview() }
            return
        }
        wipe(ink)
    }

    /// The tray's eraser glides across the board, left to right, and the ink vanishes right behind it.
    private func wipe(_ ink: UIImageView) {
        let duration: CFTimeInterval = 0.5
        let width = bounds.width
        guard width > 0 else { ink.removeFromSuperview(); return }

        // Eraser: the same artwork as the tray's, held upright and tilted like it's in a hand.
        let eraserHeight = min(bounds.height * 0.26, 150)
        let eraserSize = CGSize(width: eraserHeight * 26 / 50, height: eraserHeight)
        let eraser = UIImageView(image: eraserImage(height: eraserHeight))
        eraser.bounds = CGRect(origin: .zero, size: eraserSize)
        eraser.layer.shadowColor = UIColor.black.cgColor
        eraser.layer.shadowOpacity = 0.3
        eraser.layer.shadowRadius = 8
        eraser.layer.shadowOffset = CGSize(width: 4, height: 8)
        eraser.isUserInteractionEnabled = false
        // Starts just off the board's left edge and leaves past its right edge, so the ink edge (which
        // tracks the eraser's center exactly) clears every stroke on the board.
        let startX = bounds.minX - eraserSize.width * 0.25
        let endX = bounds.maxX + eraserSize.width * 0.25
        let y = bounds.midY
        eraser.center = CGPoint(x: endX, y: y)
        eraser.alpha = 0
        addSubview(eraser)

        // Ink mask: hidden left of the eraser's center, visible to its right. Gradient location l maps to
        // screen x = l × width (the canvas spans this whole view; a turned board maps local +y to screen left).
        let mask = CAGradientLayer()
        mask.frame = ink.bounds
        mask.colors = [UIColor.clear.cgColor, UIColor.black.cgColor]
        mask.startPoint = layout.rotated ? CGPoint(x: 0.5, y: 1) : CGPoint(x: 0, y: 0.5)
        mask.endPoint = layout.rotated ? CGPoint(x: 0.5, y: 0) : CGPoint(x: 1, y: 0.5)
        let from = startX / width, to = endX / width, soft = 0.02
        mask.locations = [NSNumber(value: to), NSNumber(value: to + soft)]
        ink.layer.mask = mask

        let timing = CAMediaTimingFunction(controlPoints: 0.45, 0, 0.25, 1)
        let sweep = CABasicAnimation(keyPath: "locations")
        sweep.fromValue = [from - soft, from]
        sweep.toValue = [to, to + soft]
        sweep.duration = duration
        sweep.timingFunction = timing

        let travel = CAKeyframeAnimation(keyPath: "position")
        travel.values = [CGPoint(x: startX, y: y + 6), CGPoint(x: startX + (endX - startX) * 0.35, y: y - 8),
                         CGPoint(x: startX + (endX - startX) * 0.7, y: y + 5), CGPoint(x: endX, y: y - 4)]
            .map { NSValue(cgPoint: $0) }
        travel.calculationMode = .cubic
        travel.duration = duration
        travel.timingFunction = timing

        let wobble = CAKeyframeAnimation(keyPath: "transform.rotation.z")
        wobble.values = [-0.2, -0.08, -0.18, -0.1].map { NSNumber(value: $0) }
        wobble.calculationMode = .cubic
        wobble.duration = duration

        let presence = CAKeyframeAnimation(keyPath: "opacity")
        presence.values = [0, 1, 1, 0]
        presence.keyTimes = [0, 0.12, 0.82, 1]
        presence.duration = duration

        CATransaction.begin()
        CATransaction.setCompletionBlock {
            ink.removeFromSuperview()
            eraser.removeFromSuperview()
        }
        mask.add(sweep, forKey: "wipe")
        eraser.layer.add(travel, forKey: "travel")
        eraser.layer.add(wobble, forKey: "wobble")
        eraser.layer.add(presence, forKey: "presence")
        CATransaction.commit()

        // Soft ticks as the felt drags across the board.
        let tick = UIImpactFeedbackGenerator(style: .soft)
        tick.prepare()
        for t in [0.12, 0.26, 0.4] {
            DispatchQueue.main.asyncAfter(deadline: .now() + t) { tick.impactOccurred(intensity: 0.45) }
        }
    }

    private var eraserImageCache: [Bool: UIImage] = [:]

    /// The tray's eraser artwork. `dark` defaults to the board's theme (as in the tray).
    private func eraserImage(height: CGFloat, dark: Bool? = nil) -> UIImage? {
        let dark = dark ?? (theme == .dark)
        if let cached = eraserImageCache[dark] { return cached }
        let renderer = ImageRenderer(content: EraserGlyph(dark: dark))
        renderer.scale = (window?.screen.scale ?? 3) * max(height / 50, 3)
        let image = renderer.uiImage
        eraserImageCache[dark] = image
        return image
    }

    // MARK: - Motion

    /// The visible ink as an image, placed exactly over the canvas (rendered in Chalk-locked traits so
    /// PencilKit doesn't invert it).
    // MARK: - Playback

    private var animation: PlayAnimation?
    private var playbackView: UIImageView?
    private var displayLink: CADisplayLink?
    private var playbackTime: TimeInterval = 0
    private var lastTick: CFTimeInterval = 0
    private(set) var playbackPaused = false
    /// 1 = normal, 0.5 = half speed.
    var playbackRate: Double = 1
    /// Each frame: current time, total duration, step shown, paused.
    var onPlayback: ((_ time: TimeInterval, _ duration: TimeInterval, _ step: Int, _ paused: Bool) -> Void)?

    /// Plays a play over the board (the canvas hides; drawing is off until `stopPlayback`). `canonical` steps.
    func startPlayback(_ steps: [PKDrawing]) {
        stopPlayback()
        let anim = PlayAnimation(steps: steps)
        animation = anim
        let view = UIImageView(frame: canvas.frame)
        view.isUserInteractionEnabled = false
        board.insertSubview(view, aboveSubview: canvas)
        playbackView = view
        canvas.isHidden = true
        canvas.isUserInteractionEnabled = false
        playbackTime = 0
        playbackPaused = false
        renderPlaybackFrame()
        let link = CADisplayLink(target: self, selector: #selector(playbackTick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        lastTick = CACurrentMediaTime()
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    func setPlaybackPaused(_ paused: Bool) {
        guard let animation else { return }
        // Play from the top again once it has finished.
        if !paused, playbackTime >= animation.duration { playbackTime = 0 }
        playbackPaused = paused
        lastTick = CACurrentMediaTime()
        renderPlaybackFrame()
    }

    /// Scrubbing: jump to a time (the playback keeps its paused state).
    func seekPlayback(to time: TimeInterval) {
        guard let animation else { return }
        playbackTime = min(max(time, 0), animation.duration)
        lastTick = CACurrentMediaTime()
        renderPlaybackFrame()
    }

    func stopPlayback() {
        displayLink?.invalidate()
        displayLink = nil
        animation = nil
        playbackView?.removeFromSuperview()
        playbackView = nil
        canvas.isHidden = false
        canvas.isUserInteractionEnabled = true
    }

    @objc private func playbackTick(_ link: CADisplayLink) {
        guard let animation else { return }
        let now = CACurrentMediaTime()
        let dt = now - lastTick
        lastTick = now
        guard !playbackPaused else { return }
        playbackTime += dt * playbackRate
        if playbackTime >= animation.duration {
            playbackTime = animation.duration
            playbackPaused = true // rest on the last step
        }
        renderPlaybackFrame()
    }

    private func renderPlaybackFrame() {
        guard let animation, let view = playbackView else { return }
        let frame = animation.frame(at: playbackTime)
        view.frame = canvas.frame
        let fit = max(layout.fit, 0.01), o = canvas.contentOffset
        let rect = CGRect(x: o.x / fit, y: o.y / fit, width: canvas.bounds.width / fit, height: canvas.bounds.height / fit)
        let upright = PlayerDigits.reoriented(frame.drawing, turned: layout.rotated) ?? frame.drawing
        let ink = BoardTheme.light.remap(upright, to: theme)
        UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
            // 2× is plenty for moving ink and keeps every frame quick to draw.
            view.image = ink.image(from: rect, scale: fit * min(window?.screen.scale ?? 2, 2))
        }
        onPlayback?(playbackTime, animation.duration, frame.step, playbackPaused)
    }

    private func inkSnapshot() -> UIImageView {
        let fit = max(layout.fit, 0.01), o = canvas.contentOffset
        let rect = CGRect(x: o.x / fit, y: o.y / fit, width: canvas.bounds.width / fit, height: canvas.bounds.height / fit)
        var image = UIImage()
        UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
            image = canvas.drawing.image(from: rect, scale: fit * (window?.screen.scale ?? 3))
        }
        let view = UIImageView(image: image)
        view.frame = canvas.frame
        view.isUserInteractionEnabled = false
        return view
    }

    /// A court-space rect, in this view's coordinates.
    private func screenRect(ofCourt r: CGRect) -> CGRect {
        let fit = layout.fit, o = canvas.contentOffset
        return board.convert(CGRect(x: r.minX * fit - o.x, y: r.minY * fit - o.y, width: r.width * fit, height: r.height * fit), to: self)
    }

    /// Half ↔ full. The half court both views share glides and scales into its new place; the rest of the
    /// new court then unfolds from the half-court line, like opening a folded court. Falls back to a
    /// cross-fade when the court also turns.
    private func animateCourtChange() {
        guard window != nil, layout.fit > 0 else { setNeedsLayout(); return }
        let shared = CourtSpace.region(for: .half)
        let before = screenRect(ofCourt: shared)
        let wasRotated = layout.rotated

        // Snapshot of the board as it is: court lines + ink, in a full-screen sheet of floor.
        let old = UIView(frame: bounds)
        old.isUserInteractionEnabled = false
        let content = UIView(frame: old.bounds)
        old.addSubview(content)
        if let courtSnap = court.snapshotView(afterScreenUpdates: false) {
            let boardCopy = UIView()
            boardCopy.bounds = board.bounds
            boardCopy.center = board.center
            boardCopy.transform = board.transform
            courtSnap.frame = court.frame
            boardCopy.addSubview(courtSnap)
            boardCopy.addSubview(inkSnapshot())
            content.addSubview(boardCopy)
        }

        setNeedsLayout()
        layoutIfNeeded()
        addSubview(old)

        let after = screenRect(ofCourt: shared)
        let reduce = UIAccessibility.isReduceMotionEnabled
        guard !reduce, layout.rotated == wasRotated, before.width > 0 else {
            UIView.animate(withDuration: reduce ? 0.15 : 0.25, delay: 0, options: [.allowUserInteraction]) {
                old.alpha = 0
            } completion: { _ in old.removeFromSuperview() }
            return
        }

        // The shared half court: from where it was to where it is now.
        let s = after.width / before.width
        let c = CGPoint(x: content.bounds.midX, y: content.bounds.midY)
        let d = CGPoint(x: after.minX - c.x - s * (before.minX - c.x), y: after.minY - c.y - s * (before.minY - c.y))
        let duration = 0.55

        if mode == .full {
            // Unfold: the far half swings open on the half-court line, like a hinge.
            let far = CGRect(x: CourtGeometry.halfCourtLineX, y: 0, width: CourtGeometry.worldSize.width, height: CourtGeometry.worldSize.height)
            let farOnScreen = screenRect(ofCourt: far).intersection(bounds)
            if !farOnScreen.isNull, let flap = snapshotView(of: farOnScreen) {
                // Hinge edge: the side of the far half that touches the shared half.
                let hinge = hingeEdge(sharedOnScreen: after, farOnScreen: farOnScreen)
                flap.layer.anchorPoint = hinge.anchor
                flap.frame = farOnScreen
                var t = CATransform3DIdentity
                t.m34 = -1 / 900
                flap.layer.transform = hinge.vertical ? CATransform3DRotate(t, .pi / 2 * hinge.sign, 0, 1, 0)
                                                      : CATransform3DRotate(t, .pi / 2 * hinge.sign, 1, 0, 0)
                flap.layer.opacity = 0
                // Masks the real board until the flap lands.
                let cover = UIView(frame: farOnScreen)
                cover.backgroundColor = CourtPalette(style: style, theme: theme).floor
                cover.isUserInteractionEnabled = false
                insertSubview(cover, belowSubview: old)
                addSubview(flap)
                UIView.animate(withDuration: 0.5, delay: 0.16, usingSpringWithDamping: 0.82, initialSpringVelocity: 0,
                               options: [.allowUserInteraction]) {
                    flap.layer.transform = CATransform3DIdentity
                    flap.layer.opacity = 1
                } completion: { _ in
                    cover.removeFromSuperview()
                    flap.removeFromSuperview()
                }
            }
        }

        board.alpha = mode == .full ? 1 : 0
        UIView.animate(withDuration: duration * 0.75, delay: 0, usingSpringWithDamping: 0.86, initialSpringVelocity: 0,
                       options: [.allowUserInteraction]) {
            content.transform = CGAffineTransform(translationX: d.x, y: d.y).scaledBy(x: s, y: s)
            if self.mode == .half { old.alpha = 0 }
            self.board.alpha = 1
        } completion: { _ in
            UIView.animate(withDuration: 0.12, animations: { old.alpha = 0 }) { _ in old.removeFromSuperview() }
        }
    }

    /// A snapshot of part of this view (court + ink as currently laid out).
    private func snapshotView(of rect: CGRect) -> UIView? {
        let renderer = UIGraphicsImageRenderer(bounds: rect)
        let image = renderer.image { _ in drawHierarchy(in: bounds, afterScreenUpdates: true) }
        let view = UIImageView(image: image)
        view.isUserInteractionEnabled = false
        return view
    }

    /// Where the far half folds from, given both halves' on-screen rects.
    private func hingeEdge(sharedOnScreen a: CGRect, farOnScreen b: CGRect) -> (anchor: CGPoint, vertical: Bool, sign: CGFloat) {
        if abs(b.minX - a.maxX) < 2 { return (CGPoint(x: 0, y: 0.5), true, 1) }    // far half to the right
        if abs(b.maxX - a.minX) < 2 { return (CGPoint(x: 1, y: 0.5), true, -1) }   // to the left
        if abs(b.minY - a.maxY) < 2 { return (CGPoint(x: 0.5, y: 0), false, -1) }  // below
        return (CGPoint(x: 0.5, y: 1), false, 1)                                   // above
    }

    // MARK: - Layout

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.height > 0 else { return }
        var free = fitRectInWindow.isEmpty ? bounds : convert(fitRectInWindow, from: nil).intersection(bounds)
        if free.isNull || free.width < 100 || free.height < 100 { free = bounds }

        // The court is fitted at its largest true-proportion size into the space between the controls.
        // The whole screen is drawable floor; the court is simply drawn on it.
        var available = free
        var fullRotated: Bool?
        if splitAtHinge && mode == .full {
            // Symmetric about the hinge: the half-court line lands on the fold, same size on each side. Held
            // upright the fold runs across the screen, so the court stands up to keep its half-court line on it.
            if bounds.height > bounds.width {
                let hinge = bounds.midY
                let half = max(0, min(hinge - free.minY, free.maxY - hinge))
                available = CGRect(x: free.minX, y: hinge - half, width: free.width, height: half * 2)
                fullRotated = true
            } else {
                let hinge = bounds.midX
                let half = max(0, min(hinge - free.minX, free.maxX - hinge))
                available = CGRect(x: hinge - half, y: free.minY, width: half * 2, height: free.height)
                fullRotated = false
            }
        }
        layout = CourtSpace.layout(mode: mode, available: available.size, previouslyRotated: layout.rotated,
                                   halfBasketLeft: halfBasketLeft, fullRotated: fullRotated)
        let fit = layout.fit
        guard fit > 0 else { return }
        let shown = layout.rotated ? CGSize(width: layout.boardSize.height, height: layout.boardSize.width) : layout.boardSize
        // Half court hangs from the top (basket up) so spare floor falls below the half-court line; a
        // basket-left half court sits against the leading edge so unfolding continues it to the right, centered
        // top to bottom like the open court.
        let courtCenter: CGPoint
        if mode == .half && !halfBasketLeft {
            courtCenter = CGPoint(x: available.midX, y: available.minY + shown.height / 2)
        } else if mode == .half {
            courtCenter = CGPoint(x: available.minX + shown.width / 2, y: available.midY)
        } else {
            courtCenter = CGPoint(x: available.midX, y: available.midY)
        }

        // The board covers the whole view (turned 90° when the court is turned).
        board.transform = .identity
        board.bounds = CGRect(origin: .zero, size: layout.rotated ? CGSize(width: bounds.height, height: bounds.width) : bounds.size)
        board.center = CGPoint(x: bounds.midX, y: bounds.midY)
        board.transform = layout.rotated ? CGAffineTransform(rotationAngle: .pi / 2) : .identity

        // board point = court point × fit − offset.
        let target = board.convert(courtCenter, from: self)
        let region = layout.region
        let world = CourtGeometry.worldSize
        let maxOffset = CGPoint(x: max(0, world.width * fit - board.bounds.width),
                                y: max(0, world.height * fit - board.bounds.height))
        let offset = CGPoint(x: min(max(region.midX * fit - target.x, 0), maxOffset.x),
                             y: min(max(region.midY * fit - target.y, 0), maxOffset.y))

        court.frame = board.bounds
        // Half court ends at the half-court line (plus a line width so the line itself shows).
        court.place(offset: offset, fit: fit, hideBeyondX: mode == .half ? CourtGeometry.halfCourtLineX : nil)
        canvas.frame = board.bounds

        // Fixed zoom: content coordinates == court space.
        if abs(canvas.zoomScale - fit) > 0.0001 || canvas.minimumZoomScale != fit {
            canvas.minimumZoomScale = min(fit, canvas.minimumZoomScale)
            canvas.maximumZoomScale = max(fit, canvas.maximumZoomScale)
            canvas.zoomScale = fit
            canvas.minimumZoomScale = fit
            canvas.maximumZoomScale = fit
        }
        canvas.contentSize = CGSize(width: world.width * fit, height: world.height * fit)
        canvas.contentOffset = offset
        uprightNumbers()

        // Marks entirely off screen (the far half of a half-court view, beyond the screen edge).
        let visibleOnBoard = board.convert(bounds, from: self) // axis-aligned (0° or 90°)
        visibleCourtRect = CGRect(x: (visibleOnBoard.minX + offset.x) / fit, y: (visibleOnBoard.minY + offset.y) / fit,
                                  width: visibleOnBoard.width / fit, height: visibleOnBoard.height / fit)
        reportOffscreenMarks()
    }

    private func reportOffscreenMarks() {
        guard !visibleCourtRect.isEmpty else { return }
        let n = DrawingUtilities.marksOutside(visibleCourtRect, in: canvas.drawing)
        guard n != lastOffscreenMarks else { return }
        lastOffscreenMarks = n
        onOffscreenMarksChanged?(n)
    }

    // MARK: - Programmatic changes

    /// Player numbers always read upright on screen, whichever way the court is turned. Not an edit and not
    /// undoable; skipped while a stroke is being drawn (the next layout catches up).
    private func uprightNumbers() {
        guard !toolInUse, layout.fit > 0,
              let fixed = PlayerDigits.reoriented(canvas.drawing, turned: layout.rotated) else { return }
        setDrawingProgrammatically(fixed, isEdit: false)
    }

    private func performUndoRedo(_ body: () -> Void) {
        dashTimer?.invalidate()
        cleanup.reset()
        // The ink as it was fades out over the new state, so an undone stroke retracts instead of popping.
        let before = UIAccessibility.isReduceMotionEnabled || window == nil ? nil : inkSnapshot()
        applyingProgrammaticChange = true
        body()
        if let before {
            board.insertSubview(before, aboveSubview: canvas)
            UIView.animate(withDuration: 0.2, delay: 0, options: [.allowUserInteraction, .curveEaseOut]) {
                before.alpha = 0
            } completion: { _ in before.removeFromSuperview() }
        }
        applyingProgrammaticChange = false
        lastDrawing = canvas.drawing
        processedCount = canvas.drawing.strokes.count
        onDrawingChanged?(canvas.drawing, true)
        reportOffscreenMarks()
    }

    private func replaceDrawing(with new: PKDrawing, actionName: String) {
        let old = canvas.drawing
        setDrawingProgrammatically(new)
        canvas.undoManager?.registerUndo(withTarget: self) { host in
            host.replaceDrawing(with: old, actionName: actionName)
        }
        canvas.undoManager?.setActionName(actionName)
    }

    private func setDrawingProgrammatically(_ d: PKDrawing, isEdit: Bool = true) {
        dashTimer?.invalidate()
        cleanup.reset()
        applyingProgrammaticChange = true
        canvas.drawing = d
        applyingProgrammaticChange = false
        lastDrawing = d
        processedCount = d.strokes.count
        onDrawingChanged?(d, isEdit)
        reportOffscreenMarks()
    }

    // MARK: - Drawing changes + shape cleanup
    //
    // PencilKit reports drawing changes late (often after the NEXT stroke has begun), and replacing
    // `canvas.drawing` while a stroke is in progress froze its renderer and input in the spike.
    // So recognition never runs from the change callback: it runs only when the pen is idle,
    // over every stroke appended since the last pass, in order.

    private var toolInUse = false
    private var processedCount = 0
    private var idlePass: DispatchWorkItem?
    private var pendingGroupErase: PKDrawing?

    func canvasViewDidBeginUsingTool(_ canvasView: PKCanvasView) {
        toolInUse = true
        idlePass?.cancel()
    }

    func canvasViewDidEndUsingTool(_ canvasView: PKCanvasView) {
        toolInUse = false
        scheduleIdlePass()
    }

    func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
        guard !applyingProgrammaticChange else { return }
        let drawing = canvas.drawing
        let previous = lastDrawing
        lastDrawing = drawing
        onDrawingChanged?(drawing, true)
        reportOffscreenMarks()

        let um = canvas.undoManager
        let grew = drawing.strokes.count > previous.strokes.count
        if !grew || um?.isUndoing == true || um?.isRedoing == true || !(canvas.tool is PKInkingTool) {
            // Erase / undo / anything else: nothing to recognize; restart from here.
            dashTimer?.invalidate()
            cleanup.reset()
            processedCount = drawing.strokes.count
            if canvas.tool is PKEraserTool, um?.isUndoing != true, um?.isRedoing != true {
                animateRemoval(from: previous, to: drawing)
                if let expanded = DrawingUtilities.expandGroupErase(old: previous, new: drawing) {
                    pendingGroupErase = expanded
                }
            }
        }
        scheduleIdlePass()
    }

    private func scheduleIdlePass() {
        idlePass?.cancel()
        guard !toolInUse else { return }
        let item = DispatchWorkItem { [weak self] in self?.runIdlePass() }
        idlePass = item
        // A tap (numbering a player, placing the ball) is handled at once so its dot hardly shows.
        DispatchQueue.main.asyncAfter(deadline: .now() + (lastStrokeIsTap ? 0.02 : 0.12), execute: item)
    }

    /// The newest stroke is tap-sized (a dot), not a line.
    private var lastStrokeIsTap: Bool {
        guard canvas.drawing.strokes.count > processedCount, let s = canvas.drawing.strokes.last else { return false }
        let b = s.renderBounds
        let limit = 10 / max(layout.fit, 0.01) + StrokeCleanup.width(of: s)
        return b.width <= limit && b.height <= limit
    }

    private func runIdlePass() {
        guard !toolInUse else { return }
        if let erased = pendingGroupErase {
            pendingGroupErase = nil
            animateRemoval(from: canvas.drawing, to: erased)
            replaceDrawing(with: erased, actionName: "Erase")
            return
        }
        let current = canvas.drawing
        guard cleanupEnabled, current.strokes.count > processedCount else {
            processedCount = current.strokes.count
            return
        }
        cleanup.unitsPerPoint = 1 / max(layout.fit, 0.01)
        cleanup.viewTurned = layout.rotated
        var working = PKDrawing(strokes: Array(current.strokes[..<processedCount]))
        var changed = false
        var what: [String] = []
        for stroke in current.strokes[processedCount...] {
            working.strokes.append(stroke)
            if case .replace(let d, let name) = cleanup.strokeAdded(to: working) {
                working = d
                changed = true
                what.append(name)
            }
        }
        if !what.isEmpty { onCleanedUp?(what) }
        processedCount = working.strokes.count
        if changed { applyCleanup(working) }
        scheduleDashFlush()
    }

    /// One Undo reverts the cleanup and restores the raw strokes.
    private func applyCleanup(_ d: PKDrawing) {
        let pending = cleanup.pendingDashes
        replaceDrawing(with: d, actionName: "Clean Up Shapes")
        cleanup.pendingDashes = pending // keep a dash group that is still being drawn
        scheduleDashFlush()
    }

    /// Dashes are consolidated after a short pause, so a coach can keep adding dashes to the same pass.
    private func scheduleDashFlush() {
        dashTimer?.invalidate()
        guard cleanup.pendingDashes > 0 else { return }
        dashTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: false) { [weak self] _ in
            guard let self, !self.toolInUse, self.processedCount == self.canvas.drawing.strokes.count,
                  let d = self.cleanup.flush(self.canvas.drawing) else { return }
            self.applyCleanup(d)
        }
    }
}

// MARK: - Apple Pencil

extension CanvasHostView: UIPencilInteractionDelegate {
    func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveTap tap: UIPencilInteraction.Tap) {
        perform(UIPencilInteraction.preferredTapAction)
    }

    func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveSqueeze squeeze: UIPencilInteraction.Squeeze) {
        guard squeeze.phase == .ended else { return }
        perform(UIPencilInteraction.preferredSqueezeAction)
    }

    /// Follows the coach's own Pencil setting: switching tools toggles the eraser; a palette action steps to the
    /// next marker color (the board has no palette to show).
    private func perform(_ action: UIPencilPreferredAction) {
        switch action {
        case .switchEraser, .switchPrevious: onPencilSwitchEraser?()
        case .showColorPalette, .showInkAttributes, .showContextualPalette: onPencilNextColor?()
        default: break
        }
    }
}

/// Fires once when a second finger joins a finger touch on the canvas (the start of a multi-finger tap), so the
/// stroke the first finger began can be cancelled. Never claims touches, and ignores the Pencil entirely.
private final class MultiTouchCanceller: UIGestureRecognizer, UIGestureRecognizerDelegate {
    private let onMultiTouch: () -> Void
    private var fired = false

    init(onMultiTouch: @escaping () -> Void) {
        self.onMultiTouch = onMultiTouch
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
        delegate = self
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        let all = event.allTouches ?? touches
        if all.contains(where: { $0.type == .pencil }) { return }
        if !fired, all.filter({ $0.phase != .ended && $0.phase != .cancelled }).count >= 2 {
            fired = true
            onMultiTouch()
        }
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) { finish(event) }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { finish(event) }

    private func finish(_ event: UIEvent) {
        let active = (event.allTouches ?? []).filter { $0.phase != .ended && $0.phase != .cancelled }
        if active.isEmpty {
            fired = false
            state = .failed
        }
    }

    override func reset() { fired = false }

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
}

/// Watches touches on the canvas without ever claiming them (PencilKit keeps drawing), reporting the finger or
/// pencil position in window coordinates, and nil when it lifts.
private final class TouchObserver: UIGestureRecognizer, UIGestureRecognizerDelegate {
    private let onMove: (CGPoint?) -> Void

    init(onMove: @escaping (CGPoint?) -> Void) {
        self.onMove = onMove
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
        delegate = self
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        onMove(touches.first?.location(in: nil))
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        onMove(touches.first?.location(in: nil))
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        onMove(nil)
        state = .failed
    }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        onMove(nil)
        state = .failed
    }

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
}
