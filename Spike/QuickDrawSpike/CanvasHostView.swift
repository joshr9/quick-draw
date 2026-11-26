import UIKit
import PencilKit

/// SPIKE: owns its undo stack so SwiftUI's responder chain can't mix stacks.
final class QDCanvasView: PKCanvasView {
    private let ownUndoManager = UndoManager()
    override var undoManager: UndoManager? { ownUndoManager }
}

final class CourtLayerView: UIView {
    private let solid = CAShapeLayer()
    private let dashed = CAShapeLayer()

    var courtType: CourtType = .half { didSet { updatePaths() } }

    var theme: BoardTheme = .light { didSet { applyTheme() } }

    private func applyTheme() {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        backgroundColor = theme.boardBackground
        for l in [solid, dashed] { l.strokeColor = theme.courtLine.cgColor }
        CATransaction.commit()
    }

    var scale: CGFloat = 1 {
        didSet {
            CATransaction.begin(); CATransaction.setDisableActions(true)
            // Shape layers are anchored at the origin, so scaling maps court space 1:1 onto the board.
            for l in [solid, dashed] { l.setAffineTransform(CGAffineTransform(scaleX: scale, y: scale)) }
            let w = 1.5 / max(scale, 0.01) // ~1.5 screen pt regardless of size
            solid.lineWidth = w; dashed.lineWidth = w
            dashed.lineDashPattern = [NSNumber(value: Double(8 / scale)), NSNumber(value: Double(6 / scale))]
            CATransaction.commit()
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        for l in [solid, dashed] {
            l.fillColor = nil
            l.lineJoin = .round; l.lineCap = .round
            l.anchorPoint = .zero
            l.position = .zero
            layer.addSublayer(l)
        }
        applyTheme() // didSet doesn't fire inside init
        updatePaths()
    }
    required init?(coder: NSCoder) { fatalError() }

    private func updatePaths() {
        let p = CourtGeometry.paths(for: courtType)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        solid.path = p.solid; dashed.path = p.dashed
        CATransaction.commit()
    }
}

struct LayoutInfo: Equatable {
    var fit: CGFloat = 0
    var rotated = false
    var boardFrameInWindow: CGRect = .zero
    var zoomScale: CGFloat = 0
}

final class CanvasHostView: UIView, PKCanvasViewDelegate {
    let board = UIView()
    let court = CourtLayerView()
    let canvas = QDCanvasView()
    let cleanup = StrokeCleanup()
    var cleanupEnabled = true
    /// Reports the drawing in the *current theme's* palette.
    var onDrawingChanged: ((PKDrawing) -> Void)?
    var onLayout: ((LayoutInfo) -> Void)?
    var onCleanup: ((String) -> Void)?
    private(set) var courtType: CourtType = .half
    private(set) var rotated = false
    private(set) var fit: CGFloat = 1
    private var lastInfo = LayoutInfo()
    private var lastDrawing = PKDrawing()
    private var applyingProgrammaticChange = false
    private var dashTimer: Timer?

    var theme: BoardTheme = .light {
        didSet {
            guard theme != oldValue else { return }
            court.theme = theme
            backgroundColor = theme.surround
            // Re-color existing ink. Undo history holds old-theme drawings, so drop it (theme switches are rare).
            setDrawingProgrammatically(oldValue.remap(canvas.drawing, to: theme))
            canvas.undoManager?.removeAllActions()
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = theme.surround
        addSubview(board)
        board.addSubview(court)
        board.addSubview(canvas)
        // Always light: stops PencilKit from auto-inverting ink. Dark mode is our own BoardTheme.
        board.overrideUserInterfaceStyle = .light
        board.layer.shadowColor = UIColor.black.cgColor
        board.layer.shadowOpacity = 0.08
        board.layer.shadowRadius = 8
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
    }
    required init?(coder: NSCoder) { fatalError() }

    /// `canonical` is in the light palette.
    func setCourt(_ type: CourtType, canonical: PKDrawing) {
        courtType = type
        court.courtType = type
        setDrawingProgrammatically(BoardTheme.light.remap(canonical, to: theme))
        canvas.undoManager?.removeAllActions()
        setNeedsLayout()
    }

    func setTool(_ tool: PKTool) { canvas.tool = tool }

    func undo() { performUndoRedo { canvas.undoManager?.undo() } }
    func redo() { performUndoRedo { canvas.undoManager?.redo() } }

    private func performUndoRedo(_ body: () -> Void) {
        dashTimer?.invalidate()
        cleanup.reset()
        applyingProgrammaticChange = true
        body()
        applyingProgrammaticChange = false
        lastDrawing = canvas.drawing
        processedCount = canvas.drawing.strokes.count
        onDrawingChanged?(canvas.drawing)
    }

    /// Programmatic drawing changes are not undoable by default; register it ourselves.
    func clear() {
        guard !canvas.drawing.strokes.isEmpty else { return }
        replaceDrawing(with: PKDrawing(), actionName: "Clear")
    }

    private func replaceDrawing(with new: PKDrawing, actionName: String) {
        let old = canvas.drawing
        setDrawingProgrammatically(new)
        canvas.undoManager?.registerUndo(withTarget: self) { host in
            host.replaceDrawing(with: old, actionName: actionName)
        }
        canvas.undoManager?.setActionName(actionName)
    }

    private func setDrawingProgrammatically(_ d: PKDrawing) {
        dashTimer?.invalidate()
        cleanup.reset()
        applyingProgrammaticChange = true
        canvas.drawing = d
        applyingProgrammaticChange = false
        lastDrawing = d
        processedCount = d.strokes.count
        onDrawingChanged?(d)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let size = CourtGeometry.size(for: courtType)
        let avail = bounds.insetBy(dx: 8, dy: 8).size
        guard avail.width > 0, avail.height > 0 else { return }
        let fitCanon = min(avail.width / size.width, avail.height / size.height)
        let fitRot = min(avail.width / size.height, avail.height / size.width)
        // Hysteresis so near-square containers don't flip-flop.
        if rotated { if fitCanon > fitRot * 1.05 { rotated = false } }
        else if fitRot > fitCanon * 1.05 { rotated = true }
        fit = rotated ? fitRot : fitCanon

        board.transform = .identity
        board.bounds = CGRect(x: 0, y: 0, width: size.width * fit, height: size.height * fit)
        board.center = CGPoint(x: bounds.midX, y: bounds.midY)
        board.transform = rotated ? CGAffineTransform(rotationAngle: .pi / 2) : .identity
        board.layer.shadowPath = UIBezierPath(rect: board.bounds).cgPath
        court.frame = board.bounds
        canvas.frame = board.bounds
        court.scale = fit

        // SPIKE 1: fixed-zoom canvas. Content coordinates == court space.
        if abs(canvas.zoomScale - fit) > 0.0001 || canvas.minimumZoomScale != fit {
            canvas.minimumZoomScale = min(fit, canvas.minimumZoomScale)
            canvas.maximumZoomScale = max(fit, canvas.maximumZoomScale)
            canvas.zoomScale = fit
            canvas.minimumZoomScale = fit
            canvas.maximumZoomScale = fit
        }
        canvas.contentSize = CGSize(width: size.width * fit, height: size.height * fit)
        canvas.contentOffset = .zero

        let info = LayoutInfo(fit: fit, rotated: rotated,
                              boardFrameInWindow: board.convert(board.bounds, to: nil),
                              zoomScale: canvas.zoomScale)
        if info != lastInfo {
            lastInfo = info
            DispatchQueue.main.async { [weak self] in self?.onLayout?(info) }
        }
    }

    // MARK: - Drawing changes + shape cleanup
    //
    // PencilKit reports drawing changes late (often after the NEXT stroke has begun), and replacing
    // `canvas.drawing` while a stroke is in progress froze its renderer and input in testing.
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
        onDrawingChanged?(drawing)

        let um = canvas.undoManager
        let grew = drawing.strokes.count > previous.strokes.count
        if !grew || um?.isUndoing == true || um?.isRedoing == true || !(canvas.tool is PKInkingTool) {
            // Erase / undo / anything else: nothing to recognize; restart from here.
            dashTimer?.invalidate()
            cleanup.reset()
            processedCount = drawing.strokes.count
            if canvas.tool is PKEraserTool, let expanded = Self.expandGroupErase(old: previous, new: drawing) {
                pendingGroupErase = expanded
            }
        }
        scheduleIdlePass()
    }

    private func scheduleIdlePass() {
        idlePass?.cancel()
        guard !toolInUse else { return }
        let item = DispatchWorkItem { [weak self] in self?.runIdlePass() }
        idlePass = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: item)
    }

    private func runIdlePass() {
        guard !toolInUse else { return }
        if let erased = pendingGroupErase {
            pendingGroupErase = nil
            replaceDrawing(with: erased, actionName: "Erase")
            return
        }
        let current = canvas.drawing
        guard cleanupEnabled, current.strokes.count > processedCount else {
            processedCount = current.strokes.count
            return
        }
        cleanup.unitsPerPoint = 1 / max(fit, 0.01)
        var working = PKDrawing(strokes: Array(current.strokes[..<processedCount]))
        var what: [String] = []
        for stroke in current.strokes[processedCount...] {
            working.strokes.append(stroke)
            if case .replace(let d, let w) = cleanup.strokeAdded(to: working) {
                working = d
                what.append(w)
            }
        }
        processedCount = working.strokes.count
        if !what.isEmpty { applyCleanup(working, what.joined(separator: ", ")) }
        scheduleDashFlush()
    }

    static func expandGroupErase(old: PKDrawing, new: PKDrawing) -> PKDrawing? {
        guard new.strokes.count < old.strokes.count else { return nil }
        var before: [Date: Int] = [:], after: [Date: Int] = [:]
        for s in old.strokes { before[s.path.creationDate, default: 0] += 1 }
        for s in new.strokes { after[s.path.creationDate, default: 0] += 1 }
        let broken = Set(before.filter { $0.value >= 2 && (after[$0.key] ?? 0) > 0 && after[$0.key]! < $0.value }.keys)
        guard !broken.isEmpty else { return nil }
        var d = new
        d.strokes.removeAll { broken.contains($0.path.creationDate) }
        return d
    }

    private func applyCleanup(_ d: PKDrawing, _ what: String) {
        let pending = cleanup.pendingDashes
        replaceDrawing(with: d, actionName: "Clean Up")
        // replaceDrawing resets the recognizer; keep a dash group that is still being drawn.
        cleanup.pendingDashes = pending
        scheduleDashFlush()
        onCleanup?(what)
    }

    private func scheduleDashFlush() {
        dashTimer?.invalidate()
        guard cleanup.pendingDashes > 0 else { return }
        dashTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: false) { [weak self] _ in
            guard let self, !self.toolInUse, self.processedCount == self.canvas.drawing.strokes.count,
                  let d = self.cleanup.flush(self.canvas.drawing) else { return }
            self.applyCleanup(d, "dashed line")
        }
    }
}
