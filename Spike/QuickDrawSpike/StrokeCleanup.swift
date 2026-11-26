import PencilKit
import UIKit

/// Turns rough arrows and dash sequences into clean shapes.
/// - Arrow: a shaft stroke followed by a "V" stroke whose vertex is near the shaft's end.
///   The head is replaced with a symmetric one; the shaft is straightened only if it was nearly straight
///   (curved cuts stay curved). Shaft + head become ONE stroke so the eraser removes the whole arrow.
/// - Dashed line: 3+ short straight strokes drawn in sequence become one evenly dashed stroke
///   (gaps are points with opacity 0), straight if the dashes were roughly collinear, otherwise smoothed.
/// All thresholds are in screen points (× unitsPerPoint) so they feel the same on every device.
final class StrokeCleanup {
    var unitsPerPoint: CGFloat = 1
    var pendingDashes = 0

    static let dashLength: CGFloat = 16   // court inches
    static let dashGap: CGFloat = 11

    enum Outcome { case nothing, pendingDash, replace(PKDrawing, String) }

    func reset() { pendingDashes = 0 }

    func strokeAdded(to drawing: PKDrawing) -> Outcome {
        var strokes = drawing.strokes
        guard let new = strokes.last else { return .nothing }
        let u = unitsPerPoint
        let newPts = Self.points(new, spacing: 1.5 * u)
        let prev = strokes.count >= 2 ? strokes[strokes.count - 2] : nil

        if isDashShaped(newPts) {
            if pendingDashes == 0 || (prev.map { continues(new, newPts, after: $0) } ?? false) {
                pendingDashes += 1
                return .pendingDash
            }
            // A dash that starts a separate line: finish the previous group first.
            var outcome: Outcome = .pendingDash
            if pendingDashes >= 3 {
                let range = (strokes.count - 1 - pendingDashes)..<(strokes.count - 1)
                if let dashed = makeDashedLine(Array(strokes[range])) {
                    strokes.replaceSubrange(range, with: dashed)
                    var d = drawing; d.strokes = strokes
                    outcome = .replace(d, "dashed line")
                }
            }
            pendingDashes = 1
            return outcome
        }

        var changed: [String] = []
        var shaftIndex: Int? = strokes.count >= 2 ? strokes.count - 2 : nil
        if pendingDashes >= 3 {
            let range = (strokes.count - 1 - pendingDashes)..<(strokes.count - 1)
            if let dashed = makeDashedLine(Array(strokes[range])) {
                strokes.replaceSubrange(range, with: dashed)
                shaftIndex = strokes.count - 2
                changed.append("dashed line")
            }
        }
        pendingDashes = 0
        if let i = shaftIndex {
            let head = strokes[strokes.count - 1]
            let group = Self.groupRange(endingAt: i, in: strokes)
            if group.count >= 2 {
                // Dashed shaft: keep the dashes, add a solid head stroke that joins the group.
                if let headStroke = makeArrowHead(dashes: Array(strokes[group]), head: head) {
                    strokes[strokes.count - 1] = headStroke
                    changed.append("dashed arrow")
                }
            } else if let arrow = makeArrow(shaft: strokes[i], head: head) {
                strokes.removeLast()
                strokes[i] = arrow
                changed.append("arrow")
            }
        }
        guard !changed.isEmpty else { return .nothing }
        var d = drawing; d.strokes = strokes
        return .replace(d, changed.joined(separator: " + "))
    }

    /// Called after a pause. Consolidates a pending dash group of 3+; keeps smaller groups pending.
    func flush(_ drawing: PKDrawing) -> PKDrawing? {
        guard pendingDashes >= 3, drawing.strokes.count >= pendingDashes else { return nil }
        var strokes = drawing.strokes
        let range = (strokes.count - pendingDashes)..<strokes.count
        guard let dashed = makeDashedLine(Array(strokes[range])) else { return nil }
        strokes.replaceSubrange(range, with: dashed)
        pendingDashes = 0
        var d = drawing; d.strokes = strokes
        return d
    }

    // MARK: - Recognition

    private func isDashShaped(_ pts: [CGPoint]) -> Bool {
        let u = unitsPerPoint
        let len = Self.length(pts)
        guard len >= 2 * u, len <= 30 * u, let a = pts.first, let b = pts.last else { return false }
        return a.distance(to: b) >= 0.85 * len
    }

    private func continues(_ new: PKStroke, _ newPts: [CGPoint], after prev: PKStroke) -> Bool {
        let prevPts = Self.points(prev, spacing: 1.5 * unitsPerPoint)
        guard let ns = newPts.first, let pe = prevPts.last, let ps = prevPts.first else { return false }
        let near = min(pe.distance(to: ns), ps.distance(to: ns)) <= 45 * unitsPerPoint
        let dt = new.path.creationDate.timeIntervalSince(prev.path.creationDate)
        return near && dt < 3.0
    }

    /// PencilKit's pen ink ignores per-point opacity, so a dashed line is N strokes.
    /// They share one creationDate, which acts as a group ID (the eraser removes the whole group).
    private func makeDashedLine(_ dashes: [PKStroke]) -> [PKStroke]? {
        guard let first = dashes.first else { return nil }
        var pts: [CGPoint] = []
        for dash in dashes {
            var p = Self.points(dash, spacing: 1.5 * unitsPerPoint)
            if let last = pts.last, let a = p.first, let b = p.last, b.distance(to: last) < a.distance(to: last) {
                p.reverse()
            }
            pts += p
        }
        guard pts.count >= 2, let a = pts.first, let b = pts.last else { return nil }
        let path = isNearlyStraight(pts, tolerance: 0.06) ? [a, b] : Self.smooth(pts, spacing: 10 * unitsPerPoint)
        let groupID = Date()
        let width = dashes.map(Self.width(of:)).max() ?? 5
        return Self.dashSegments(along: path).map {
            Self.makeStroke(along: $0, ink: first.ink, width: width, creationDate: groupID)
        }
    }

    private func makeArrowHead(dashes: [PKStroke], head: PKStroke) -> PKStroke? {
        let shaftPts = dashes.flatMap { Self.points($0, spacing: 1.5 * unitsPerPoint) }
        guard let groupID = dashes.first?.path.creationDate,
              let tip = shaftPts.last, shaftPts.count >= 2, isArrowHead(head, tip: tip, shaftPts: shaftPts) else { return nil }
        let back = Self.point(shaftPts, arcLengthFromEnd: 30)
        let dir = (tip - back).normalized
        let (b1, b2) = barbs(tip: tip, dir: dir, width: Self.width(of: dashes[0]))
        return Self.makeStroke(along: [], ink: dashes[0].ink, width: Self.width(of: dashes[0]),
                               head: [b1, tip, b2], creationDate: groupID)
    }

    private func barbs(tip: CGPoint, dir: CGPoint, width w: CGFloat) -> (CGPoint, CGPoint) {
        let barb = max(26, 5.5 * w)
        return (tip - dir.rotated(by: .pi * 30 / 180) * barb, tip - dir.rotated(by: -.pi * 30 / 180) * barb)
    }

    /// True if `head` is a V whose vertex sits at `tip` and points the way the shaft travels.
    private func isArrowHead(_ head: PKStroke, tip: CGPoint, shaftPts: [CGPoint]) -> Bool {
        let u = unitsPerPoint
        let h = Self.points(head, spacing: 1 * u)
        guard h.count >= 3, let a = h.first, let b = h.last else { return false }
        let headLen = Self.length(h)
        guard headLen >= 8 * u, headLen <= 90 * u else { return false }
        var vi = 0, vDist: CGFloat = -1
        for (i, p) in h.enumerated() {
            let d = p.distanceToLine(a, b)
            if d > vDist { vDist = d; vi = i }
        }
        let v = h[vi]
        let leg1 = a.distance(to: v), leg2 = b.distance(to: v)
        guard leg1 >= 4 * u, leg2 >= 4 * u, max(leg1, leg2) <= 3.5 * min(leg1, leg2) else { return false }
        let legAngle = (a - v).angle(to: b - v)
        guard legAngle > .pi / 12, legAngle < .pi * 0.72 else { return false }
        guard tip.distance(to: v) <= 35 * u else { return false }
        let shaftLen = Self.length(shaftPts)
        guard shaftLen >= 25 * u, shaftLen > 1.2 * max(leg1, leg2) else { return false }
        let back = Self.point(shaftPts, arcLengthFromEnd: min(25 * u, shaftLen * 0.3))
        let dir = (tip - back).normalized
        let bisector = ((a - v).normalized + (b - v).normalized).normalized
        return bisector.dot(dir * -1) >= cos(.pi * 55 / 180)
    }

    private func makeArrow(shaft: PKStroke, head: PKStroke) -> PKStroke? {
        var s = Self.points(shaft, spacing: 1.5 * unitsPerPoint)
        guard s.count >= 2 else { return nil }
        // The tip is whichever shaft end the V was drawn at.
        let hp = Self.points(head, spacing: unitsPerPoint)
        guard let hMid = hp.isEmpty ? nil : hp[hp.count / 2] else { return nil }
        if s.first!.distance(to: hMid) < s.last!.distance(to: hMid) { s.reverse() }
        let tip = s.last!
        guard isArrowHead(head, tip: tip, shaftPts: s) else { return nil }

        // Straighten only nearly-straight shafts; curved cuts stay curved.
        let straight = isNearlyStraight(s, tolerance: 0.08)
        let path = straight ? [s.first!, tip] : s
        let back = Self.point(s, arcLengthFromEnd: min(25 * unitsPerPoint, Self.length(s) * 0.3))
        let dir = straight ? (tip - s.first!).normalized : (tip - back).normalized
        let w = Self.width(of: shaft)
        let (b1, b2) = barbs(tip: tip, dir: dir, width: w)
        return Self.makeStroke(along: path, ink: shaft.ink, width: w, head: [tip, b1, tip, b2])
    }

    private func isNearlyStraight(_ pts: [CGPoint], tolerance: CGFloat) -> Bool {
        guard let a = pts.first, let b = pts.last else { return false }
        let chord = a.distance(to: b)
        guard chord > 0 else { return false }
        let dev = pts.map { $0.distanceToLine(a, b) }.max() ?? 0
        return dev <= max(6 * unitsPerPoint, tolerance * chord)
    }

    // MARK: - Geometry helpers

    static func points(_ s: PKStroke, spacing: CGFloat) -> [CGPoint] {
        s.path.interpolatedPoints(by: .distance(max(spacing, 0.5))).map { $0.location.applying(s.transform) }
    }

    static func width(of s: PKStroke) -> CGFloat {
        let sizes = s.path.map(\.size.width).sorted()
        return sizes.isEmpty ? 5 : sizes[Int(Double(sizes.count - 1) * 0.75)]
    }

    static func length(_ p: [CGPoint]) -> CGFloat {
        zip(p, p.dropFirst()).reduce(0) { $0 + $1.0.distance(to: $1.1) }
    }

    static func point(_ p: [CGPoint], arcLengthFromEnd target: CGFloat) -> CGPoint {
        var acc: CGFloat = 0
        for i in stride(from: p.count - 1, to: 0, by: -1) {
            acc += p[i].distance(to: p[i - 1])
            if acc >= target { return p[i - 1] }
        }
        return p.first ?? .zero
    }

    static func resample(_ p: [CGPoint], spacing: CGFloat) -> [CGPoint] {
        guard p.count >= 2 else { return p }
        var out = [p[0]]
        var carry: CGFloat = 0
        for (a, b) in zip(p, p.dropFirst()) {
            let seg = a.distance(to: b)
            guard seg > 0 else { continue }
            var t = spacing - carry
            while t <= seg {
                out.append(a + (b - a) * (t / seg))
                t += spacing
            }
            carry = seg - (t - spacing)
        }
        if let last = p.last, out.last != last { out.append(last) }
        return out
    }

    /// Resample, then Chaikin corner-cutting; endpoints are kept.
    static func smooth(_ p: [CGPoint], spacing: CGFloat) -> [CGPoint] {
        var pts = resample(p, spacing: spacing)
        for _ in 0..<3 where pts.count > 2 {
            var next = [pts[0]]
            for (a, b) in zip(pts, pts.dropFirst()) {
                next.append(a + (b - a) * 0.25)
                next.append(a + (b - a) * 0.75)
            }
            next.append(pts[pts.count - 1])
            pts = next
        }
        return pts
    }

    /// Splits a path into dash sub-paths (court units).
    static func dashSegments(along path: [CGPoint]) -> [[CGPoint]] {
        let samples = resample(path, spacing: 1.5)
        var segments: [[CGPoint]] = []
        var current: [CGPoint] = []
        var dist: CGFloat = 0
        let period = dashLength + dashGap
        for (i, p) in samples.enumerated() {
            if i > 0 { dist += p.distance(to: samples[i - 1]) }
            if dist.truncatingRemainder(dividingBy: period) < dashLength {
                current.append(p)
            } else if !current.isEmpty {
                segments.append(current); current = []
            }
        }
        if current.count >= 2 { segments.append(current) }
        return segments.filter { $0.count >= 2 }
    }

    /// Strokes sharing a creationDate form a group (a dashed line, plus its arrowhead).
    static func groupRange(endingAt i: Int, in strokes: [PKStroke]) -> Range<Int> {
        let id = strokes[i].path.creationDate
        var start = i
        while start > 0, strokes[start - 1].path.creationDate == id { start -= 1 }
        return start..<(i + 1)
    }

    /// PKStrokePath is a uniform cubic B-spline, so ends and corner points are tripled to keep them sharp.
    static func makeStroke(along path: [CGPoint], ink: PKInk, width: CGFloat,
                           head: [CGPoint] = [], creationDate: Date = Date()) -> PKStroke {
        var cps: [PKStrokePoint] = []
        var t: TimeInterval = 0
        func add(_ p: CGPoint, times: Int = 1) {
            for _ in 0..<times {
                cps.append(PKStrokePoint(location: p, timeOffset: t, size: CGSize(width: width, height: width),
                                         opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2))
                t += 0.001
            }
        }
        let samples = resample(path, spacing: 4)
        for (i, p) in samples.enumerated() {
            add(p, times: (i == 0 || i == samples.count - 1) ? 3 : 1)
        }
        for p in head { add(p, times: 3) }
        return PKStroke(ink: ink, path: PKStrokePath(controlPoints: cps, creationDate: creationDate))
    }
}

extension CGPoint {
    static func - (a: CGPoint, b: CGPoint) -> CGPoint { CGPoint(x: a.x - b.x, y: a.y - b.y) }
    static func + (a: CGPoint, b: CGPoint) -> CGPoint { CGPoint(x: a.x + b.x, y: a.y + b.y) }
    static func * (a: CGPoint, k: CGFloat) -> CGPoint { CGPoint(x: a.x * k, y: a.y * k) }
    var length: CGFloat { (x * x + y * y).squareRoot() }
    var normalized: CGPoint { let l = length; return l > 0 ? CGPoint(x: x / l, y: y / l) : .zero }
    func dot(_ o: CGPoint) -> CGFloat { x * o.x + y * o.y }
    func distance(to o: CGPoint) -> CGFloat { (self - o).length }
    func angle(to o: CGPoint) -> CGFloat {
        let d = normalized.dot(o.normalized)
        return acos(Swift.max(-1, Swift.min(1, d)))
    }
    func rotated(by a: CGFloat) -> CGPoint {
        CGPoint(x: x * cos(a) - y * sin(a), y: x * sin(a) + y * cos(a))
    }
    func distanceToLine(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let ab = b - a
        let l = ab.length
        guard l > 0 else { return distance(to: a) }
        return abs(ab.x * (a.y - y) - ab.y * (a.x - x)) / l
    }
}
