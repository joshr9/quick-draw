import CoreGraphics
import Foundation
import PencilKit

/// A ready-made play for first-time coaches: Horns into a pick-and-roll, three steps, built from the same tagged
/// strokes the clean-up makes (so ▶ Play, Next step and sharing all treat it like a hand-drawn play).
///
/// 1. Horns. 4 sets a screen for 1; 1 dribbles off it toward the left wing.
/// 2. 4 rolls to the rim, 5 pops to the top, 1 passes to 4.
/// 3. Where they end up: 4 at the rim with the ball.
public enum SamplePlay {
    public static let name = "Sample: Horns Pick & Roll"

    /// `unitsPerPoint` sizes the markers like hand-drawn ones on this board; `turned` keeps numbers upright.
    public static func steps(unitsPerPoint u: CGFloat, ink: PKInk, turned: Bool) -> [PKDrawing] {
        let w: CGFloat = 7
        let r = StrokeCleanup.playerSizePoints * u / 2
        func p(_ along: CGFloat, _ across: CGFloat) -> CGPoint { Formation.court((along, across)) }
        /// A line leaving a player from the edge of their marker, not its center.
        func fromEdge(_ center: CGPoint, toward q: CGPoint) -> CGPoint { center + (q - center).normalized * (r + 4) }

        // Step 1: Horns (1 at the point with the ball), a screen and a dribble.
        var step1 = PKDrawing(strokes: Formation.horns.strokes(defense: false, unitsPerPoint: u, penWidth: w,
                                                                offenseInk: ink, defenseInk: ink, turned: turned))
        let four = p(19, -7), one = p(30, 0), five = p(19, 7)
        let screenSpot = p(28.5, -4)
        step1.strokes.append(screen(from: fromEdge(four, toward: screenSpot), to: screenSpot, ink: ink, width: w))
        // 1 comes off the screen, close past it on the far side, then out to the wing.
        let wing = p(22, -14), around = p(27, -8.5)
        step1.strokes.append(dribble(along: [fromEdge(one, toward: around), around, wing], ink: ink, width: w, u: u))

        // Step 2: players moved; 4 rolls, 5 pops, 1 passes to 4.
        var step2 = PlayMarks.nextStep(after: step1)
        let rim = p(9, -4)
        step2.strokes.append(cut(from: fromEdge(screenSpot, toward: rim), to: rim, ink: ink, width: w))
        let top = p(28, 6)
        step2.strokes.append(cut(from: fromEdge(five, toward: top), to: top, ink: ink, width: w))
        step2.strokes += pass(from: fromEdge(wing, toward: rim), to: rim + (wing - rim).normalized * (r + 6), ink: ink, width: w)

        // Step 3: the finish.
        let step3 = PlayMarks.nextStep(after: step2)
        return [step1, step2, step3]
    }

    // MARK: - Lines, as the clean-up makes them

    private static func barbs(tip: CGPoint, dir: CGPoint, width w: CGFloat) -> (CGPoint, CGPoint) {
        let barb = max(26, 5.5 * w)
        return (tip - dir.rotated(by: .pi * 30 / 180) * barb, tip - dir.rotated(by: -.pi * 30 / 180) * barb)
    }

    static func cut(from a: CGPoint, to tip: CGPoint, ink: PKInk, width w: CGFloat) -> PKStroke {
        let (b1, b2) = barbs(tip: tip, dir: (tip - a).normalized, width: w)
        return StrokeCleanup.makeStroke(along: [a, tip], ink: ink, width: w, head: [tip, b1, tip, b2], tag: .cut)
    }

    static func screen(from a: CGPoint, to tip: CGPoint, ink: PKInk, width w: CGFloat) -> PKStroke {
        let d = (tip - a).normalized, n = CGPoint(x: -d.y, y: d.x)
        let half = max(26, 5.5 * w) * 0.6
        return StrokeCleanup.makeStroke(along: [a, tip], ink: ink, width: w, head: [tip + n * half, tip - n * half], tag: .screen)
    }

    static func pass(from a: CGPoint, to tip: CGPoint, ink: PKInk, width w: CGFloat) -> [PKStroke] {
        let group = Date()
        var out = StrokeCleanup.dashSegments(along: [a, tip]).map {
            StrokeCleanup.makeStroke(along: $0, ink: ink, width: w, creationDate: group, tag: .pass)
        }
        let (b1, b2) = barbs(tip: tip, dir: (tip - a).normalized, width: w)
        out.append(StrokeCleanup.makeStroke(along: [], ink: ink, width: w, head: [b1, tip, b2], creationDate: group, tag: .pass))
        return out
    }

    /// An even zigzag along `center` (half-wave 9 pt, amplitude 5 pt), a straight run in, and an arrowhead.
    static func dribble(along center: [CGPoint], ink: PKInk, width w: CGFloat, u: CGFloat) -> PKStroke {
        let dense = StrokeCleanup.resample(center, spacing: 1)
        var arc: [CGFloat] = [0]
        for (a, b) in zip(dense, dense.dropFirst()) { arc.append(arc.last! + a.distance(to: b)) }
        let total = arc.last ?? 0
        func at(_ d: CGFloat) -> (CGPoint, CGPoint) {
            let i = min(max(arc.firstIndex(where: { $0 >= d }) ?? dense.count - 1, 1), dense.count - 1)
            let dir = (dense[i] - dense[i - 1]).normalized
            return (dense[i], CGPoint(x: -dir.y, y: dir.x))
        }
        let half = 9 * u, amp = 5 * u, tail = min(26 * u, total * 0.35)
        var pts: [CGPoint] = [dense[0]]
        var d = half / 2, side: CGFloat = 1
        while d < total - tail - half / 2 {
            let (q, n) = at(d)
            pts.append(q + n * (amp * side))
            side = -side
            d += half
        }
        pts.append(at(total - tail).0)
        let tip = dense[dense.count - 1]
        pts.append(tip)
        let zig = StrokeCleanup.makeStroke(along: pts, ink: ink, width: w, tag: .dribble, spacing: 2 * u,
                                           corners: Set(1..<(pts.count - 1)))
        let back = dense[max(0, dense.count - 1 - Int(min(25 * u, total * 0.3)))]
        let (b1, b2) = barbs(tip: tip, dir: (tip - back).normalized, width: w)
        return StrokeCleanup.appendingHead([tip, b1, tip, b2], to: zig)
    }
}
