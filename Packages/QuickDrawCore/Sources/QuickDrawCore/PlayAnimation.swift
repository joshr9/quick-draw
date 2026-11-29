import CoreGraphics
import Foundation
import PencilKit
#if canImport(UIKit)
import UIKit
#endif

/// A play's steps as one continuous animation, the same frames for in-app playback and video export.
///
/// For each step: its lines draw themselves on, the board holds for a beat, then every player (and the ball)
/// travels along their own line to where they stand in the next step while those lines fade. Players are matched
/// from step to step by identity (the group a marker was created with; "Next step" keeps it), so a cutter follows
/// the curve of the cut and the ball flies along the pass. Anything without a match fades out or in.
public struct PlayAnimation {
    public struct Timing: Sendable {
        public var drawOn: TimeInterval = 0.9
        public var settle: TimeInterval = 0.45
        public var move: TimeInterval = 1.4
        public var finalHold: TimeInterval = 1.2
        public init() {}
    }

    public struct Frame {
        public var drawing: PKDrawing
        /// The step shown (during a move, the step being left).
        public var step: Int
    }

    private enum Phase { case drawOn(Int), settle(Int), move(Int), finalHold(Int) }
    private struct Segment { let start: TimeInterval; let length: TimeInterval; let phase: Phase }

    /// One marker group's trip between two steps.
    private struct Trip {
        let strokes: [PKStroke]
        let from: CGPoint
        let to: CGPoint
        let path: [CGPoint]
    }

    private struct Transition {
        var trips: [Trip] = []
        var leaving: [PKStroke] = []   // markers with no match in the next step: fade out
        var arriving: [PKStroke] = []  // markers new in the next step: fade in
        var lines: [PKStroke] = []     // this step's lines: fade out
    }

    public let steps: [PKDrawing]
    public let timing: Timing
    public let duration: TimeInterval
    private let segments: [Segment]
    private let lineStrokes: [[Int]]       // per step: indices of line strokes (drawn on)
    private let transitions: [Transition]

    public init(steps: [PKDrawing], timing: Timing = Timing()) {
        self.steps = steps
        self.timing = timing
        let marks = steps.map(PlayMarks.init)
        lineStrokes = zip(steps, marks).map { drawing, m in
            drawing.strokes.indices.filter { !m.keptIndices.contains($0) }
        }
        var trans: [Transition] = []
        for i in 0..<max(0, steps.count - 1) {
            trans.append(Self.transition(from: steps[i], marks[i], to: steps[i + 1], marks[i + 1]))
        }
        transitions = trans

        var segs: [Segment] = []
        var t: TimeInterval = 0
        func add(_ length: TimeInterval, _ phase: Phase) {
            guard length > 0 else { return }
            segs.append(Segment(start: t, length: length, phase: phase))
            t += length
        }
        for i in steps.indices {
            if !lineStrokes[i].isEmpty { add(timing.drawOn, .drawOn(i)) }
            if i < steps.count - 1 {
                add(timing.settle, .settle(i))
                add(timing.move, .move(i))
            } else {
                add(timing.finalHold, .finalHold(i))
            }
        }
        segments = segs
        duration = t
    }

    /// When each step's own phase begins (for scrubbing to a step).
    public func startTime(ofStep step: Int) -> TimeInterval {
        segments.first { seg in
            switch seg.phase {
            case .drawOn(let i), .settle(let i), .finalHold(let i): i == step
            case .move: false
            }
        }?.start ?? 0
    }

    public func frame(at time: TimeInterval) -> Frame {
        guard !segments.isEmpty else { return Frame(drawing: steps.first ?? PKDrawing(), step: 0) }
        let t = min(max(time, 0), duration)
        let seg = segments.last { $0.start <= t } ?? segments[0]
        let f = seg.length > 0 ? min(1, (t - seg.start) / seg.length) : 1
        switch seg.phase {
        case .drawOn(let i):
            return Frame(drawing: drawingOn(step: i, fraction: CGFloat(Self.easeOut(f))), step: i)
        case .settle(let i), .finalHold(let i):
            return Frame(drawing: steps[i], step: i)
        case .move(let i):
            return Frame(drawing: moving(transition: transitions[i], fraction: CGFloat(Self.easeInOut(f))), step: i)
        }
    }

    // MARK: - Frames

    private func drawingOn(step i: Int, fraction f: CGFloat) -> PKDrawing {
        let drawing = steps[i]
        let lines = Set(lineStrokes[i])
        var out: [PKStroke] = []
        for (k, s) in drawing.strokes.enumerated() {
            if lines.contains(k) {
                if let partial = Self.prefix(s, fraction: f) { out.append(partial) }
            } else {
                out.append(s)
            }
        }
        return PKDrawing(strokes: out)
    }

    private func moving(transition tr: Transition, fraction f: CGFloat) -> PKDrawing {
        var out: [PKStroke] = []
        let fade = 1 - f
        for s in tr.lines { out.append(Self.faded(s, alpha: fade)) }
        for s in tr.leaving { out.append(Self.faded(s, alpha: fade)) }
        for s in tr.arriving { out.append(Self.faded(s, alpha: f)) }
        for trip in tr.trips {
            let p = Self.point(on: trip.path, from: trip.from, to: trip.to, fraction: f)
            let d = CGPoint(x: p.x - trip.from.x, y: p.y - trip.from.y)
            for s in trip.strokes {
                var moved = s
                moved.transform = s.transform.concatenating(CGAffineTransform(translationX: d.x, y: d.y))
                out.append(moved)
            }
        }
        return PKDrawing(strokes: out)
    }

    // MARK: - Matching steps

    private static func transition(from a: PKDrawing, _ ma: PlayMarks, to b: PKDrawing, _ mb: PlayMarks) -> Transition {
        var tr = Transition()
        let lineIdx = a.strokes.indices.filter { !ma.keptIndices.contains($0) }
        tr.lines = lineIdx.map { a.strokes[$0] }

        struct Marker { let center: CGPoint; let radius: CGFloat; let indices: [Int]; let isBall: Bool }
        func markers(_ m: PlayMarks) -> [Date: Marker] {
            var out: [Date: Marker] = [:]
            for p in m.players {
                out[p.group] = Marker(center: p.center, radius: p.radius,
                                      indices: (p.strokeIndices + p.digitIndices).sorted(), isBall: false)
            }
            for ball in m.balls {
                out[ball.group] = Marker(center: ball.center, radius: 14, indices: ball.strokeIndices, isBall: true)
            }
            return out
        }
        let from = markers(ma), to = markers(mb)
        let movement = ma.moves.filter { $0.kind != .pass }
        let passes = ma.moves.filter { $0.kind == .pass }

        // Players first (the ball may follow its carrier's route).
        var routes: [Date: [CGPoint]] = [:]
        for (group, m) in from where !m.isBall {
            guard let dest = to[group] else { continue }
            routes[group] = route(from: m.center, to: dest.center, reach: m.radius * 2.4, using: movement)
        }
        for (group, m) in from where m.isBall {
            guard let dest = to[group] else { continue }
            // Passed: along the pass that starts at its carrier. Carried: along the carrier's route. Otherwise straight.
            let carrier = ma.players.filter { $0.side == .offense }
                .min(by: { $0.center.distance(to: m.center) < $1.center.distance(to: m.center) })
            let reach = (carrier?.radius ?? m.radius) * 2.6
            // A carrier who dribbles (or cuts) first takes the ball along, then passes from where they ended up.
            let carried: [CGPoint]? = carrier.flatMap { c in
                routes[c.group].map { r in
                    let off = CGPoint(x: m.center.x - c.center.x, y: m.center.y - c.center.y)
                    return r.map { CGPoint(x: $0.x + off.x, y: $0.y + off.y) }
                }
            }
            func passStarts(_ p: PlayMarks.Move, near q: CGPoint) -> Bool { p.start.distance(to: q) <= reach }
            if let lead = carried, let end = lead.last,
               let pass = passes.first(where: { passStarts($0, near: end) }) {
                routes[group] = lead + pass.path + [dest.center]
            } else if let pass = passes.first(where: { p in
                passStarts(p, near: m.center) || carrier.map { passStarts(p, near: $0.center) } == true
            }) {
                routes[group] = [m.center] + pass.path + [dest.center]
            } else if let carrier, carrier.center.distance(to: m.center) <= carrier.radius * 3,
                      let carried = routes[carrier.group] {
                let off = CGPoint(x: m.center.x - carrier.center.x, y: m.center.y - carrier.center.y)
                routes[group] = carried.map { CGPoint(x: $0.x + off.x, y: $0.y + off.y) }
            } else {
                routes[group] = [m.center, dest.center]
            }
        }

        for (group, m) in from {
            let strokes = m.indices.map { a.strokes[$0] }
            if let dest = to[group], let path = routes[group] {
                tr.trips.append(Trip(strokes: strokes, from: m.center, to: dest.center, path: path))
            } else {
                tr.leaving += strokes
            }
        }
        for (group, m) in to where from[group] == nil {
            tr.arriving += m.indices.map { b.strokes[$0] }
        }
        return tr
    }

    /// The way a player gets from one spot to the next: along the lines that start at them (chained), when those
    /// lead to where they end up; otherwise straight.
    private static func route(from start: CGPoint, to end: CGPoint, reach: CGFloat, using moves: [PlayMarks.Move]) -> [CGPoint] {
        var path = [start]
        var pos = start
        var used = Set<Int>()
        for _ in 0..<3 {
            var best: (i: Int, pts: [CGPoint], d: CGFloat)?
            for (i, m) in moves.enumerated() where !used.contains(i) {
                let options = m.reversible ? [m.path, Array(m.path.reversed())] : [m.path]
                for pts in options {
                    guard let first = pts.first else { continue }
                    let d = first.distance(to: pos)
                    if d <= reach, d < (best?.d ?? .infinity) { best = (i, pts, d) }
                }
            }
            guard let best, let last = best.pts.last else { break }
            used.insert(best.i)
            path += best.pts
            pos = last
        }
        // Only use the lines if they actually lead to the next spot.
        guard path.count > 1, pos.distance(to: end) <= reach * 1.5 else { return [start, end] }
        return path + [end]
    }

    // MARK: - Geometry

    /// A point `fraction` of the way along `path` by length, bent so it starts exactly at `from` and ends at `to`.
    private static func point(on path: [CGPoint], from: CGPoint, to: CGPoint, fraction f: CGFloat) -> CGPoint {
        guard path.count >= 2 else { return CGPoint(x: from.x + (to.x - from.x) * f, y: from.y + (to.y - from.y) * f) }
        let total = StrokeCleanup.length(path)
        var target = total * f, p = path[0]
        if total > 0 {
            for (a, b) in zip(path, path.dropFirst()) {
                let seg = a.distance(to: b)
                if target <= seg {
                    p = seg > 0 ? a + (b - a) * (target / seg) : a
                    break
                }
                target -= seg
                p = b
            }
        }
        let startOff = from - path[0], endOff = to - path[path.count - 1]
        return p + startOff * (1 - f) + endOff * f
    }

    /// The first `fraction` of a stroke (by control points), or nil when nothing is drawn yet.
    static func prefix(_ s: PKStroke, fraction f: CGFloat) -> PKStroke? {
        let n = s.path.count
        let k = Int((CGFloat(n) * f).rounded(.up))
        guard k >= 2 else { return nil }
        if k >= n { return s }
        var out = s
        out.path = PKStrokePath(controlPoints: Array(s.path.prefix(k)), creationDate: s.path.creationDate)
        return out
    }

    static func faded(_ s: PKStroke, alpha: CGFloat) -> PKStroke {
        guard alpha < 0.999 else { return s }
        var out = s
        #if canImport(UIKit)
        var a: CGFloat = 1
        s.ink.color.getRed(nil, green: nil, blue: nil, alpha: &a)
        out.ink = PKInk(s.ink.inkType, color: s.ink.color.withAlphaComponent(a * max(0, alpha)))
        #endif
        return out
    }

    static func easeInOut(_ x: Double) -> Double { x < 0.5 ? 2 * x * x : 1 - pow(-2 * x + 2, 2) / 2 }
    static func easeOut(_ x: Double) -> Double { 1 - pow(1 - x, 3) }
}
