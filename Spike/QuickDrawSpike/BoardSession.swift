import SwiftUI
import PencilKit

@Observable
final class BoardSession {
    var courtType: CourtType = .half
    /// Canonical (.light palette) drawings, one per court type.
    var drawings: [CourtType: PKDrawing] = [:]
    var color: InkColor = .blue
    var width: CGFloat = 7
    var erasing = false
    var autoClean = true
    var layout = LayoutInfo()
    var canUndo = false
    var canRedo = false
    var lastCleanup = "—"

    @ObservationIgnored weak var host: CanvasHostView?

    func tool(for theme: BoardTheme) -> PKTool {
        erasing ? PKEraserTool(.vector) : PKInkingTool(.pen, color: theme.color(for: color), width: width)
    }

    var currentDrawing: PKDrawing { drawings[courtType] ?? PKDrawing() }

    func refreshUndoState() {
        canUndo = host?.canvas.undoManager?.canUndo ?? false
        canRedo = host?.canvas.undoManager?.canRedo ?? false
    }

    /// Debug readout of the last stroke in court-space units.
    var strokeReadout: String {
        let d = currentDrawing
        guard let last = d.strokes.last, let first = last.path.first, let end = last.path.last else {
            return "strokes 0"
        }
        let t = last.transform
        let a = first.location.applying(t), b = end.location.applying(t)
        return String(format: "strokes %d · last (%.0f,%.0f)→(%.0f,%.0f) w%.1f",
                      d.strokes.count, a.x, a.y, b.x, b.y, first.size.width)
    }
}
