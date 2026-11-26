import CoreGraphics
import Foundation
import PencilKit

public enum DrawingUtilities {
    /// Strokes sharing a `path.creationDate` form one mark (a cleaned dashed line plus its head).
    /// If an erase removed part of such a group, returns the drawing with the rest of the group removed too.
    public static func expandGroupErase(old: PKDrawing, new: PKDrawing) -> PKDrawing? {
        guard new.strokes.count < old.strokes.count else { return nil }
        var before: [Date: Int] = [:], after: [Date: Int] = [:]
        for s in old.strokes { before[s.path.creationDate, default: 0] += 1 }
        for s in new.strokes { after[s.path.creationDate, default: 0] += 1 }
        let broken = Set(before.compactMap { date, count -> Date? in
            let remaining = after[date] ?? 0
            return count >= 2 && remaining > 0 && remaining < count ? date : nil
        })
        guard !broken.isEmpty else { return nil }
        var d = new
        d.strokes.removeAll { broken.contains($0.path.creationDate) }
        return d
    }

    /// Number of marks (stroke groups) that lie entirely outside `region`.
    /// Used for the "N more on full court" hint while viewing the half court.
    public static func marksOutside(_ region: CGRect, in drawing: PKDrawing) -> Int {
        var outside = Set<Date>()
        var inside = Set<Date>()
        for s in drawing.strokes {
            if s.renderBounds.intersects(region) { inside.insert(s.path.creationDate) }
            else { outside.insert(s.path.creationDate) }
        }
        return outside.subtracting(inside).count
    }
}
