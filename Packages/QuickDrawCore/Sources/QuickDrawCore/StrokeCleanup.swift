import CoreGraphics
import Foundation
import PencilKit

/// Turns rough arrows and dash sequences into clean shapes.
/// - Arrow: a shaft stroke followed by a "V" stroke whose vertex is near the shaft's end.
///   The head is replaced with a symmetric one; the shaft is straightened only if it was nearly straight
///   (curved cuts stay curved). Shaft + head become ONE stroke so the eraser removes the whole arrow.
/// - Dashed line: 3+ short straight strokes drawn in sequence become one evenly dashed stroke
///   (gaps are points with opacity 0), straight if the dashes were roughly collinear, otherwise smoothed.
/// - Players: a small hand-drawn O or X (two crossing strokes) becomes a clean, bold, standard-size marker,
///   so players read clearly against the thinner movement lines on any device.
/// All thresholds are in screen points (× unitsPerPoint) so they feel the same on every device.
public final class StrokeCleanup {
    public var unitsPerPoint: CGFloat = 1
    /// The board shows the court turned 90° (so new player numbers are drawn to read upright on screen).
    public var viewTurned = false
    public var pendingDashes = 0

    public init() {}

    static let dashLength: CGFloat = 16   // court inches
    static let dashGap: CGFloat = 11
    /// Player markers are one standard size on screen (so they read the same on every device), drawn with a
    /// crisp weight that stays clear of the blobby look a thick marker would give a small glyph.
    public static let playerSizePoints: CGFloat = 28
    static let playerWeightPoints: CGFloat = 4.5

    public enum Outcome { case nothing, pendingDash, replace(PKDrawing, String) }

    public func reset() { pendingDashes = 0 }

    public func strokeAdded(to drawing: PKDrawing) -> Outcome {
        var strokes = drawing.strokes
        guard let new = strokes.last else { return .nothing }
        let u = unitsPerPoint
        let newPts = Self.points(new, spacing: 1.5 * u)
        let prev = strokes.count >= 2 ? strokes[strokes.count - 2] : nil

        // A tap: inside a player numbers them, just outside gives them the ball.
        if let tapped = tap(newPts, ink: new.ink, in: drawing) {
            pendingDashes = 0
            return tapped
        }

        // X: two short crossing strokes. Checked before dashes (each half of an X looks like a dash).
        if pendingDashes <= 1, let prev, let x = makePlayerX(first: prev, second: new) {
            strokes.removeLast(2)
            strokes += x
            pendingDashes = 0
            var d = drawing; d.strokes = strokes
            return .replace(d, "player X")
        }

        // Screen: a line, then a short bar across its end. Checked before dashes (the bar looks like one).
        if pendingDashes == 0, let prev, let screen = makeScreen(shaft: prev, bar: new, barPts: newPts, in: strokes) {
            strokes.removeLast(2)
            strokes.append(screen)
            var d = drawing; d.strokes = strokes
            return .replace(d, "screen")
        }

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
        if let x = makeSingleStrokeX(newPts, ink: new.ink, pen: Self.width(of: new)) {
            strokes.removeLast()
            strokes += x
            var d = drawing; d.strokes = strokes
            return .replace(d, (changed + ["player X"]).joined(separator: " + "))
        }
        if let o = makePlayerO(newPts, ink: new.ink, width: Self.width(of: new)) {
            strokes[strokes.count - 1] = o
            var d = drawing; d.strokes = strokes
            return .replace(d, (changed + ["player O"]).joined(separator: " + "))
        }
        if let z = makeDribble(newPts, ink: new.ink, width: Self.width(of: new)) {
            strokes[strokes.count - 1] = z
            var d = drawing; d.strokes = strokes
            return .replace(d, (changed + ["dribble"]).joined(separator: " + "))
        }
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
    public func flush(_ drawing: PKDrawing) -> PKDrawing? {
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
            Self.makeStroke(along: $0, ink: first.ink, width: width, creationDate: groupID, tag: .pass)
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
                               head: [b1, tip, b2], creationDate: groupID, tag: .pass)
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
        if MarkTag.of(shaft) == .dribble {
            // A clean dribble keeps its exact zigzag; the head is added on to it.
            return Self.appendingHead([tip, b1, tip, b2], to: shaft)
        }
        return Self.makeStroke(along: path, ink: shaft.ink, width: w, head: [tip, b1, tip, b2], tag: .cut)
    }

    /// The same stroke with extra sharp points on the end (an arrowhead on a dribble).
    static func appendingHead(_ head: [CGPoint], to stroke: PKStroke) -> PKStroke {
        var cps = Array(stroke.path)
        guard let last = cps.last else { return stroke }
        var t = last.timeOffset
        for p in head {
            for _ in 0..<3 {
                t += MarkTag.syntheticStep
                cps.append(PKStrokePoint(location: p.applying(stroke.transform.inverted()), timeOffset: t, size: last.size,
                                         opacity: 1, force: 1, azimuth: last.azimuth, altitude: last.altitude))
            }
        }
        var s = stroke
        s.path = PKStrokePath(controlPoints: cps, creationDate: stroke.path.creationDate)
        return s
    }

    // MARK: - Players

    /// A small closed loop, roughly round: an offensive player.
    private func makePlayerO(_ pts: [CGPoint], ink: PKInk, width: CGFloat) -> PKStroke? {
        let u = unitsPerPoint
        guard pts.count >= 8, let a = pts.first, let b = pts.last else { return nil }
        let perimeter = Self.length(pts)
        let box = Self.bounds(pts)
        let size = max(box.width, box.height)
        guard size >= 8 * u, size <= 90 * u, perimeter >= 2.2 * size else { return nil }
        guard a.distance(to: b) <= size else { return nil }  // ends roughly meet (the octant check below does the real work)
        guard min(box.width, box.height) >= 0.55 * size else { return nil }                    // not a sliver
        // Judge roundness without the stroke's first and last bits: pens hook in and out of a letter.
        let trim = pts.count / 8
        let body = Array(pts[trim..<(pts.count - trim)])
        let bodyBox = Self.bounds(body)
        let c = CGPoint(x: bodyBox.midX, y: bodyBox.midY)
        // Goes all the way around: points in at least 7 of 8 directions from the center (whole stroke, so the
        // closing arc counts).
        let octants = Set(pts.map { p -> Int in
            let ang = atan2(p.y - c.y, p.x - c.x) + .pi
            return min(7, Int(ang / (.pi / 4)))
        })
        guard octants.count >= 7 else { return nil }
        // Round: most of the line sits near one radius (a stray tick or tail doesn't spoil it).
        let radii = body.map { $0.distance(to: c) }.sorted()
        let median = radii[radii.count / 2]
        guard median > 0 else { return nil }
        let onRing = radii.filter { abs($0 - median) <= 0.3 * median }.count
        guard CGFloat(onRing) >= 0.75 * CGFloat(radii.count) else { return nil }
        let r = Self.playerSizePoints * u / 2
        let ring = (0...48).map { i -> CGPoint in
            let t = CGFloat(i) / 48 * 2 * .pi - .pi / 2
            return CGPoint(x: c.x + r * cos(t), y: c.y + r * sin(t))
        }
        return Self.makeStroke(along: ring, ink: ink, width: playerWidth(width), closed: true, tag: .offense)
    }

    /// Two short, nearly straight strokes that cross: a defensive player.
    private func makePlayerX(first: PKStroke, second: PKStroke) -> [PKStroke]? {
        guard second.path.creationDate.timeIntervalSince(first.path.creationDate) < 3 else { return nil }
        let u = unitsPerPoint
        let p1 = Self.points(first, spacing: 1.5 * u), p2 = Self.points(second, spacing: 1.5 * u)
        guard let hit = crossing(p1, p2) else { return nil }
        return cleanX(at: hit, ink: first.ink, pen: max(Self.width(of: first), Self.width(of: second)))
    }

    /// An X drawn without lifting: down one diagonal, across, down the other (three straight runs, the first
    /// and last crossing).
    private func makeSingleStrokeX(_ pts: [CGPoint], ink: PKInk, pen: CGFloat) -> [PKStroke]? {
        let u = unitsPerPoint
        let box = Self.bounds(pts)
        let size = max(box.width, box.height)
        guard pts.count >= 12, size >= 10 * u, size <= 90 * u else { return nil }
        // First and last straight runs are the two diagonals; whatever lies between (one turn, or a rounded
        // turn that reads as two) is the hop across.
        let corners = Self.simplify(pts, epsilon: max(0.12 * size, 3 * u))
        guard (4...6).contains(corners.count) else { return nil }
        let leg1 = Array(pts[corners[0]...corners[1]])
        let joint = Array(pts[corners[1]...corners[corners.count - 2]])
        let leg2 = Array(pts[corners[corners.count - 2]...corners[corners.count - 1]])
        guard let hit = crossing(leg1, leg2) else { return nil }
        // The connecting run is a short hop, not a third stroke of the letter.
        let hop = Self.length(joint)
        guard hop <= 1.4 * max(Self.length(leg1), Self.length(leg2)) else { return nil }
        return cleanX(at: hit, ink: ink, pen: pen)
    }

    /// Where two roughly straight runs cross like an X (not a T or an L), or nil. Pen hooks at the ends are
    /// ignored; the crossing may sit well off-center, as it does in real handwriting.
    private func crossing(_ r1: [CGPoint], _ r2: [CGPoint]) -> CGPoint? {
        let u = unitsPerPoint
        let s1 = Self.trimHooks(r1), s2 = Self.trimHooks(r2)
        guard let a1 = s1.first, let b1 = s1.last, let a2 = s2.first, let b2 = s2.last else { return nil }
        let l1 = a1.distance(to: b1), l2 = a2.distance(to: b2)
        guard l1 >= 8 * u, l2 >= 8 * u, max(l1, l2) <= 70 * u, max(l1, l2) <= 2.5 * min(l1, l2) else { return nil }  // longer crossings are plays, not players
        guard isNearlyStraight(s1, tolerance: 0.22), isNearlyStraight(s2, tolerance: 0.22) else { return nil }
        let angle = (b1 - a1).angle(to: b2 - a2)
        guard angle > .pi * 35 / 180, angle < .pi * 145 / 180 else { return nil }
        // Extend each run a little: a quick X often barely reaches the other line.
        let e1 = (b1 - a1) * 0.12, e2 = (b2 - a2) * 0.12
        guard let hit = Self.intersection(a1 - e1, b1 + e1, a2 - e2, b2 + e2) else { return nil }
        let m1 = (a1 + b1) * 0.5, m2 = (a2 + b2) * 0.5
        guard hit.distance(to: m1) <= 0.45 * l1, hit.distance(to: m2) <= 0.45 * l2 else { return nil }
        return hit
    }

    private func cleanX(at hit: CGPoint, ink: PKInk, pen: CGFloat) -> [PKStroke] {
        let w = playerWidth(pen)
        let h = Self.playerSizePoints * unitsPerPoint / 2 * 0.85
        let group = Date()
        return [
            Self.makeStroke(along: [hit + CGPoint(x: -h, y: -h), hit + CGPoint(x: h, y: h)], ink: ink, width: w,
                            creationDate: group, tag: .defense),
            Self.makeStroke(along: [hit + CGPoint(x: h, y: -h), hit + CGPoint(x: -h, y: h)], ink: ink, width: w,
                            creationDate: group, tag: .defense),
        ]
    }

    /// Never heavier than the pen, never more than 4.5 pt on screen, never hairline.
    private func playerWidth(_ pen: CGFloat) -> CGFloat {
        max(min(pen, Self.playerWeightPoints * unitsPerPoint), 2 * unitsPerPoint)
    }

    private func isNearlyStraight(_ pts: [CGPoint], tolerance: CGFloat) -> Bool {
        guard let a = pts.first, let b = pts.last else { return false }
        let chord = a.distance(to: b)
        guard chord > 0 else { return false }
        let dev = pts.map { $0.distanceToLine(a, b) }.max() ?? 0
        return dev <= max(6 * unitsPerPoint, tolerance * chord)
    }

    // MARK: - Screens and dribbles

    /// A line followed by a short, roughly straight bar across its end, centered on it: a screen (⊥).
    private func makeScreen(shaft: PKStroke, bar: PKStroke, barPts: [CGPoint], in strokes: [PKStroke]) -> PKStroke? {
        let u = unitsPerPoint
        guard MarkTag.of(shaft) == nil, strokes.count >= 2,
              Self.groupRange(endingAt: strokes.count - 2, in: strokes).count == 1,
              bar.path.creationDate.timeIntervalSince(shaft.path.creationDate) < 4 else { return nil }
        var s = Self.points(shaft, spacing: 1.5 * u)
        let shaftLen = Self.length(s)
        guard s.count >= 2, shaftLen >= 30 * u else { return nil }
        let b = Self.trimHooks(barPts)
        guard let ba = b.first, let bb = b.last else { return nil }
        let barLen = ba.distance(to: bb)
        guard barLen >= 8 * u, barLen <= 60 * u, barLen <= 0.8 * shaftLen,
              isNearlyStraight(b, tolerance: 0.18) else { return nil }
        let barMid = (ba + bb) * 0.5
        if s.first!.distance(to: barMid) < s.last!.distance(to: barMid) { s.reverse() }
        let tip = s.last!
        // The bar sits on the end of the line and straddles it (a dash starting there would not).
        guard tip.distanceToLine(ba, bb) <= 14 * u else { return nil }
        let along = (tip - ba).dot((bb - ba).normalized) / barLen
        guard abs(along - 0.5) <= 0.32 else { return nil }
        let back = Self.point(s, arcLengthFromEnd: min(25 * u, shaftLen * 0.3))
        let dir = (tip - back).normalized
        let angle = dir.angle(to: bb - ba)
        guard angle > .pi * 55 / 180, angle < .pi * 125 / 180 else { return nil }

        let straight = isNearlyStraight(s, tolerance: 0.08)
        let path = straight ? [s.first!, tip] : s
        let lineDir = straight ? (tip - s.first!).normalized : dir
        let w = Self.width(of: shaft)
        let half = max(26, 5.5 * w) * 0.6
        let n = CGPoint(x: -lineDir.y, y: lineDir.x)
        return Self.makeStroke(along: path, ink: shaft.ink, width: w, head: [tip + n * half, tip - n * half], tag: .screen)
    }

    /// A zigzag (or tight squiggle) drawn in one go: a dribble. Becomes an even zigzag along the same path, ending
    /// in a short straight run so an arrowhead drawn next sits true.
    private func makeDribble(_ pts: [CGPoint], ink: PKInk, width: CGFloat) -> PKStroke? {
        let u = unitsPerPoint
        guard pts.count >= 12, Self.length(pts) >= 60 * u else { return nil }
        let idx = Self.simplify(pts, epsilon: 2.5 * u)
        let corners = idx.map { pts[$0] }
        guard corners.count >= 6 else { return nil }               // 4+ turns
        // Turns alternate left, right, left…
        var signs: [CGFloat] = []
        for i in 1..<(corners.count - 1) {
            let a = corners[i] - corners[i - 1], b = corners[i + 1] - corners[i]
            signs.append(a.x * b.y - a.y * b.x)
        }
        let flips = zip(signs, signs.dropFirst()).filter { $0.0 * $0.1 < 0 }.count
        guard CGFloat(flips) >= 0.75 * CGFloat(signs.count - 1) else { return nil }
        // Tight: short legs (a wide, lazy wave is a curved cut, not a dribble).
        let legs = zip(corners, corners.dropFirst()).map { $0.0.distance(to: $0.1) }
        let meanLeg = legs.reduce(0, +) / CGFloat(legs.count)
        guard meanLeg >= 4 * u, meanLeg <= 45 * u else { return nil }
        // The centerline: midpoints of the legs, from the start to the end.
        let mids = zip(corners, corners.dropFirst()).map { ($0.0 + $0.1) * 0.5 }
        let center = Self.smooth([pts.first!] + mids.dropFirst().dropLast() + [pts.last!], spacing: 10 * u)
        let total = Self.length(center)
        guard total >= 45 * u, total >= 1.6 * meanLeg * 2 else { return nil }

        // Even zigzag: half-wave 9 pt, amplitude 5 pt, then a straight 26 pt run to the end.
        let half = 9 * u, amp = 5 * u, tail = min(26 * u, total * 0.35)
        let dense = Self.resample(center, spacing: u)
        var arc: [CGFloat] = [0]
        for (a, b) in zip(dense, dense.dropFirst()) { arc.append(arc.last! + a.distance(to: b)) }
        func at(_ d: CGFloat) -> (CGPoint, CGPoint) {
            let i = min(max(arc.firstIndex(where: { $0 >= d }) ?? dense.count - 1, 1), dense.count - 1)
            let dir = (dense[i] - dense[i - 1]).normalized
            return (dense[i], CGPoint(x: -dir.y, y: dir.x))
        }
        let zigEnd = total - tail
        var out: [CGPoint] = [dense[0]]
        var d = half / 2, side: CGFloat = 1
        while d < zigEnd - half / 2 {
            let (p, n) = at(d)
            out.append(p + n * (amp * side))
            side = -side
            d += half
        }
        out.append(at(zigEnd).0)
        out.append(dense.last!)
        guard out.count >= 5 else { return nil }
        return Self.makeStroke(along: out, ink: ink, width: width, tag: .dribble, spacing: 2 * u,
                               corners: Set(1..<(out.count - 1)))
    }

    // MARK: - Taps: player numbers and the ball

    /// A tap (a dot) inside a clean O cycles its number 1…5 → none; a tap just outside one puts the ball there
    /// (the ball moves if it was elsewhere).
    private func tap(_ pts: [CGPoint], ink: PKInk, in drawing: PKDrawing) -> Outcome? {
        let u = unitsPerPoint
        guard !pts.isEmpty else { return nil }
        let box = Self.bounds(pts)
        guard max(box.width, box.height) <= 6 * u, Self.length(pts) <= 8 * u else { return nil }
        let p = CGPoint(x: box.midX, y: box.midY)
        var strokes = drawing.strokes
        strokes.removeLast() // the dot itself
        let marks = PlayMarks(PKDrawing(strokes: strokes))
        // Number: a tap inside an O or right on an X cycles 1…5 → none.
        if let player = marks.players.min(by: { $0.center.distance(to: p) < $1.center.distance(to: p) }),
           player.center.distance(to: p) <= player.radius * (player.side == .offense ? 0.85 : 0.95) {
            let next = (player.number ?? 0) + 1
            let digitIndices = Set(player.digitIndices)
            let current = PKDrawing(strokes: strokes)
            strokes = strokes.enumerated().filter { !digitIndices.contains($0.offset) }.map(\.element)
            if next <= 5 {
                strokes += PlayerDigits.strokes(next, for: player, in: current, turned: viewTurned)
            }
            return .replace(PKDrawing(strokes: strokes), next <= 5 ? "player number" : "player number cleared")
        }
        // Ball: just outside an O.
        guard let player = marks.players.filter({ $0.side == .offense })
                .min(by: { $0.center.distance(to: p) < $1.center.distance(to: p) }),
              player.center.distance(to: p) <= player.radius * 2.4 else { return nil }
        // Ball: one per board; it sits just outside the player, on the side that was tapped.
        let ballIndices = Set(marks.balls.flatMap(\.strokeIndices))
        strokes = strokes.enumerated().filter { !ballIndices.contains($0.offset) }.map(\.element)
        let dir = (p - player.center).normalized
        let rb = max(player.radius * 0.3, 2 * u)
        let c = player.center + (dir == .zero ? CGPoint(x: 0.7, y: -0.7) : dir) * (player.radius + rb * 1.6)
        strokes.append(Self.ball(at: c, radius: rb, ink: ink))
        return .replace(PKDrawing(strokes: strokes), "ball")
    }

    /// A filled dot: a tiny ring drawn with a line as wide as the dot.
    static func ball(at c: CGPoint, radius rb: CGFloat, ink: PKInk, group: Date = Date()) -> PKStroke {
        let r = rb / 2
        let ring = (0...16).map { i -> CGPoint in
            let t = CGFloat(i) / 16 * 2 * .pi
            return CGPoint(x: c.x + r * cos(t), y: c.y + r * sin(t))
        }
        return makeStroke(along: ring, ink: ink, width: rb * 1.05, closed: true, creationDate: group, tag: .ball,
                          spacing: max(r / 4, 0.3))
    }

    // MARK: - Geometry helpers

    static func points(_ s: PKStroke, spacing: CGFloat) -> [CGPoint] {
        s.path.interpolatedPoints(by: .distance(max(spacing, 0.5))).map { $0.location.applying(s.transform) }
    }

    public static func width(of s: PKStroke) -> CGFloat {
        let sizes = s.path.map(\.size.width).sorted()
        return sizes.isEmpty ? 5 : sizes[Int(Double(sizes.count - 1) * 0.75)]
    }

    /// Drops the first and last bit of a run, where a pen tends to hook in and out.
    static func trimHooks(_ p: [CGPoint]) -> [CGPoint] {
        guard p.count >= 10 else { return p }
        let n = p.count / 10
        return Array(p[n..<(p.count - n)])
    }

    /// Ramer–Douglas–Peucker: indices of the corner points that describe `p` within `epsilon`.
    static func simplify(_ p: [CGPoint], epsilon: CGFloat) -> [Int] {
        guard p.count > 2 else { return Array(p.indices) }
        func rdp(_ i: Int, _ j: Int) -> [Int] {
            var far = i, dist: CGFloat = 0
            for k in (i + 1)..<j {
                let d = p[k].distanceToLine(p[i], p[j])
                if d > dist { dist = d; far = k }
            }
            guard dist > epsilon, far > i else { return [i, j] }
            return rdp(i, far).dropLast() + rdp(far, j)
        }
        return rdp(0, p.count - 1)
    }

    static func bounds(_ p: [CGPoint]) -> CGRect {
        let xs = p.map(\.x), ys = p.map(\.y)
        guard let x0 = xs.min(), let x1 = xs.max(), let y0 = ys.min(), let y1 = ys.max() else { return .null }
        return CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    }

    /// Where segments a1–b1 and a2–b2 cross, if they do.
    static func intersection(_ a1: CGPoint, _ b1: CGPoint, _ a2: CGPoint, _ b2: CGPoint) -> CGPoint? {
        let r = b1 - a1, s = b2 - a2
        let denom = r.x * s.y - r.y * s.x
        guard abs(denom) > 1e-6 else { return nil }
        let q = a2 - a1
        let t = (q.x * s.y - q.y * s.x) / denom
        let u = (q.x * r.y - q.y * r.x) / denom
        guard (0...1).contains(t), (0...1).contains(u) else { return nil }
        return a1 + r * t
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
    /// `tag` marks what the stroke is (see `MarkTag`), so later passes (ball, numbers, steps) can find it.
    /// `corners`: path indices kept sharp (tripled) when `path` is a polyline whose vertices matter.
    static func makeStroke(along path: [CGPoint], ink: PKInk, width: CGFloat,
                           head: [CGPoint] = [], closed: Bool = false, creationDate: Date = Date(),
                           tag: MarkTag? = nil, spacing: CGFloat = 4, corners: Set<Int>? = nil) -> PKStroke {
        var cps: [PKStrokePoint] = []
        var t: TimeInterval = 0
        let azimuth = tag?.rawValue ?? 0
        func add(_ p: CGPoint, times: Int = 1) {
            for _ in 0..<times {
                cps.append(PKStrokePoint(location: p, timeOffset: t, size: CGSize(width: width, height: width),
                                         opacity: 1, force: 1, azimuth: azimuth, altitude: .pi / 2))
                t += MarkTag.syntheticStep
            }
        }
        if let corners, path.count >= 2 {
            // Segment by segment, so every vertex is hit exactly; listed corners stay sharp.
            for i in 0..<(path.count - 1) {
                let a = path[i], b = path[i + 1]
                add(a, times: (i == 0 || corners.contains(i)) ? 3 : 1)
                let n = max(1, Int((a.distance(to: b) / spacing).rounded(.up)))
                for k in 1..<n { add(a + (b - a) * (CGFloat(k) / CGFloat(n))) }
            }
            add(path[path.count - 1], times: 3)
            for p in head { add(p, times: 3) }
            return PKStroke(ink: ink, path: PKStrokePath(controlPoints: cps, creationDate: creationDate))
        }
        let samples = resample(path, spacing: spacing)
        if closed {
            // A ring: wrap the B-spline around so there is no seam or flat spot.
            for p in samples + samples.prefix(3) { add(p) }
        } else {
            for (i, p) in samples.enumerated() {
                add(p, times: (i == 0 || i == samples.count - 1) ? 3 : 1)
            }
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
