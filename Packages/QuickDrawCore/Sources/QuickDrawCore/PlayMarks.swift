import CoreGraphics
import Foundation
import PencilKit

/// What a cleaned-up stroke is. Stored in its points' azimuth (which monoline ink ignores) so it survives saving,
/// and only trusted on strokes the app built (their points are spaced exactly `syntheticStep` apart in time;
/// real pen and finger input never is), so a pencil's real azimuth can't be mistaken for a tag.
public enum MarkTag: CGFloat, CaseIterable, Sendable {
    case offense = 0.11, defense = 0.12, ball = 0.14
    case cut = 0.21, screen = 0.22, dribble = 0.23, pass = 0.24
    case digit1 = 0.31, digit2 = 0.32, digit3 = 0.33, digit4 = 0.34, digit5 = 0.35
    /// Digits drawn for a turned board (they read upright on screen while the court is turned 90°).
    case digit1Turned = 0.41, digit2Turned = 0.42, digit3Turned = 0.43, digit4Turned = 0.44, digit5Turned = 0.45

    static let syntheticStep: TimeInterval = 0.001

    public static func of(_ stroke: PKStroke) -> MarkTag? {
        let path = stroke.path
        guard path.count >= 2, abs(path[1].timeOffset - path[0].timeOffset - syntheticStep) < 0.0002 else { return nil }
        let a = path[0].azimuth
        return allCases.first { abs($0.rawValue - a) < 0.004 }
    }

    public var digit: Int? {
        switch self {
        case .digit1, .digit1Turned: 1
        case .digit2, .digit2Turned: 2
        case .digit3, .digit3Turned: 3
        case .digit4, .digit4Turned: 4
        case .digit5, .digit5Turned: 5
        default: nil
        }
    }

    var isTurnedDigit: Bool { rawValue > 0.4 }

    static func digit(_ n: Int, turned: Bool) -> MarkTag? {
        allCases.first { $0.digit == n && $0.isTurnedDigit == turned }
    }
}

/// The players, ball and movement lines on a board, read back from the drawing's tagged strokes.
public struct PlayMarks {
    public enum Side: Sendable { case offense, defense }

    public struct Player {
        public var side: Side
        public var center: CGPoint
        public var radius: CGFloat
        public var number: Int?
        /// The marker itself (ring, or both lines of an X).
        public var strokeIndices: [Int]
        /// Its number, if any (same group as the ring).
        public var digitIndices: [Int]
        public var group: Date
    }

    public struct Ball {
        public var center: CGPoint
        public var strokeIndices: [Int]
        public var group: Date
    }

    public enum MoveKind: Sendable { case cut, screen, dribble, pass, freehand }

    /// A line on the board: where it starts and where it ends up.
    public struct Move {
        public var kind: MoveKind
        public var start: CGPoint
        public var end: CGPoint
        /// Raw strokes don't know which end is the start; either may be.
        public var reversible: Bool
        /// The line itself, start to end (court space), for animating along it.
        public var path: [CGPoint]
        /// Indices of its strokes (a dashed pass is several).
        public var strokeIndices: [Int]
    }

    public private(set) var players: [Player] = []
    public private(set) var balls: [Ball] = []
    public private(set) var moves: [Move] = []
    /// Indices of every stroke that is a player, number or ball (kept from step to step).
    public private(set) var keptIndices: Set<Int> = []

    public init(_ drawing: PKDrawing) {
        let strokes = drawing.strokes
        var groups: [Date: [Int]] = [:]
        var order: [Date] = []
        for (i, s) in strokes.enumerated() {
            if groups[s.path.creationDate] == nil { order.append(s.path.creationDate) }
            groups[s.path.creationDate, default: []].append(i)
        }
        func pts(_ i: Int) -> [CGPoint] { StrokeCleanup.points(strokes[i], spacing: 1) }
        /// Control points from the start up to `fromEnd` points before the end (inclusive), in court space.
        func run(_ i: Int, dropLast fromEnd: Int = 0) -> [CGPoint] {
            let s = strokes[i]
            let n = max(1, s.path.count - fromEnd)
            return (0..<n).map { s.path[$0].location.applying(s.transform) }
        }
        func cp(_ i: Int, _ k: Int) -> CGPoint {
            let s = strokes[i]
            let n = s.path.count
            return s.path[(k + n) % n].location.applying(s.transform)
        }

        for date in order {
            let idx = groups[date]!
            let tags = idx.map { MarkTag.of(strokes[$0]) }
            if let r = idx.indices.first(where: { tags[$0] == .offense }) {
                let ringIdx = idx[r]
                let box = StrokeCleanup.bounds(pts(ringIdx))
                let digits = idx.indices.filter { tags[$0]?.digit != nil }
                players.append(Player(side: .offense, center: CGPoint(x: box.midX, y: box.midY),
                                      radius: max(box.width, box.height) / 2,
                                      number: digits.first.flatMap { tags[$0]?.digit },
                                      strokeIndices: [ringIdx], digitIndices: digits.map { idx[$0] }, group: date))
                keptIndices.formUnion(idx)
            } else if tags.contains(.defense) {
                let lines = idx.indices.filter { tags[$0] == .defense }.map { idx[$0] }
                let box = StrokeCleanup.bounds(lines.flatMap(pts))
                players.append(Player(side: .defense, center: CGPoint(x: box.midX, y: box.midY),
                                      radius: max(box.width, box.height) / 2,
                                      number: nil, strokeIndices: lines, digitIndices: [], group: date))
                keptIndices.formUnion(idx)
            } else if tags.allSatisfy({ $0 == .ball }) {
                let box = StrokeCleanup.bounds(idx.flatMap(pts))
                balls.append(Ball(center: CGPoint(x: box.midX, y: box.midY), strokeIndices: idx, group: date))
                keptIndices.formUnion(idx)
            } else if tags.contains(.pass) {
                // Dashes in drawing order, then (maybe) a 3-point head [b1, tip, b2] × 3.
                let headIdx: Int? = {
                    guard idx.count > 1, let last = idx.last, strokes[last].path.count == 9 else { return nil }
                    // A head is three points, each tripled: b1, tip, b2 (a short dash has 9 points too, all distinct).
                    return cp(last, 0) == cp(last, 2) && cp(last, 3) == cp(last, 5) && cp(last, 0) != cp(last, 3) ? last : nil
                }()
                let dashes = idx.filter { $0 != headIdx }
                guard let first = dashes.first, let last = dashes.last else { continue }
                let start = cp(first, 0)
                let end = headIdx.map { cp($0, 4) } ?? cp(last, -1)
                moves.append(Move(kind: .pass, start: start, end: end, reversible: headIdx == nil,
                                  path: dashes.flatMap { run($0) } + [end], strokeIndices: idx))
            } else if idx.count == 1, let tag = tags[0] {
                let i = idx[0]
                switch tag {
                case .cut: moves.append(Move(kind: .cut, start: cp(i, 0), end: cp(i, -12), reversible: false,
                                             path: run(i, dropLast: 11), strokeIndices: idx))
                case .screen: moves.append(Move(kind: .screen, start: cp(i, 0), end: cp(i, -7), reversible: false,
                                                path: run(i, dropLast: 6), strokeIndices: idx))
                case .dribble:
                    // With a head the tip sits 12 points from the end; without, it's the last point.
                    let hasHead = strokes[i].path.count >= 15 && cp(i, -12) == cp(i, -10) && cp(i, -12) == cp(i, -6)
                    moves.append(Move(kind: .dribble, start: cp(i, 0), end: hasHead ? cp(i, -12) : cp(i, -1), reversible: false,
                                      path: run(i, dropLast: hasHead ? 11 : 0), strokeIndices: idx))
                default: break
                }
            } else if tags.allSatisfy({ $0 == nil }) {
                // Freehand: a line from one end to the other (either way round).
                let all = idx.flatMap(pts)
                guard let a = all.first, let b = all.last, a.distance(to: b) > 0 else { continue }
                moves.append(Move(kind: .freehand, start: a, end: b, reversible: true, path: all, strokeIndices: idx))
            }
        }
    }

    /// The board for the next step of a play: players, numbers and the ball stay; every line is cleared, and each
    /// player moves to where their own line ended (a cut, dribble or screen; lines chain). A pass from the ball
    /// carrier hands the ball to whoever is at the other end.
    public static func nextStep(after drawing: PKDrawing) -> PKDrawing {
        let marks = PlayMarks(drawing)
        var shifts: [Int: CGPoint] = [:]                  // player index → move
        var used = Set<Int>()
        let movement = marks.moves.enumerated().filter { $0.element.kind != .pass }

        for (pi, player) in marks.players.enumerated() {
            var pos = player.center
            let reach = player.radius * 2.2
            for _ in 0..<3 {
                var best: (i: Int, end: CGPoint, d: CGFloat)?
                for (mi, m) in movement where !used.contains(mi) {
                    let ends = m.reversible ? [(m.start, m.end), (m.end, m.start)] : [(m.start, m.end)]
                    for (from, to) in ends {
                        let d = from.distance(to: pos)
                        if d <= reach, d < (best?.d ?? .infinity) { best = (mi, to, d) }
                    }
                }
                guard let best else { break }
                used.insert(best.i)
                pos = best.end
            }
            if pos != player.center { shifts[pi] = pos - player.center }
        }

        // The ball: with its carrier, or passed to the receiver.
        var ballShift: CGPoint?
        if let ball = marks.balls.first,
           let (ci, carrier) = marks.players.enumerated()
               .filter({ $0.element.side == .offense })
               .min(by: { $0.element.center.distance(to: ball.center) < $1.element.center.distance(to: ball.center) }),
           carrier.center.distance(to: ball.center) <= carrier.radius * 3 {
            let carrierEnd = carrier.center + (shifts[ci] ?? .zero)
            ballShift = shifts[ci]
            let passes = marks.moves.filter { $0.kind == .pass }
            for pass in passes {
                let ends = pass.reversible ? [(pass.start, pass.end), (pass.end, pass.start)] : [(pass.start, pass.end)]
                guard let (_, to) = ends.first(where: { from, _ in
                    from.distance(to: carrier.center) <= carrier.radius * 2.6 || from.distance(to: carrierEnd) <= carrier.radius * 2.6
                }) else { continue }
                // Receiver: the teammate nearest the end of the pass, where they started or where they went.
                let receivers = marks.players.enumerated().filter { $0.offset != ci && $0.element.side == .offense }
                if let (ri, r) = receivers.min(by: { a, b in
                    func d(_ x: (offset: Int, element: Player)) -> CGFloat {
                        min(x.element.center.distance(to: to), (x.element.center + (shifts[x.offset] ?? .zero)).distance(to: to))
                    }
                    return d(a) < d(b)
                }), min(r.center.distance(to: to), (r.center + (shifts[ri] ?? .zero)).distance(to: to)) <= r.radius * 3 {
                    let receiverEnd = r.center + (shifts[ri] ?? .zero)
                    // Same side of the player as it was on the passer.
                    ballShift = receiverEnd + (ball.center - carrier.center) - ball.center
                }
                break
            }
        }

        var out: [PKStroke] = []
        for (pi, player) in marks.players.enumerated() {
            let shift = shifts[pi] ?? .zero
            for i in (player.strokeIndices + player.digitIndices).sorted() {
                out.append(translated(drawing.strokes[i], by: shift))
            }
        }
        for (bi, ball) in marks.balls.enumerated() {
            for i in ball.strokeIndices {
                out.append(translated(drawing.strokes[i], by: bi == 0 ? (ballShift ?? .zero) : .zero))
            }
        }
        return PKDrawing(strokes: out)
    }

    private static func translated(_ s: PKStroke, by d: CGPoint) -> PKStroke {
        guard d != .zero else { return s }
        var out = s
        out.transform = s.transform.concatenating(CGAffineTransform(translationX: d.x, y: d.y))
        return out
    }
}

/// Clean single-line digits 1–5 for numbering players, drawn as strokes so they save, undo, erase and export
/// with the rest of the board.
public enum PlayerDigits {
    /// Glyphs in a unit box (y down), with the vertices that stay sharp.
    private static let glyphs: [Int: (points: [CGPoint], corners: Set<Int>)] = [
        1: ([CGPoint(x: 0.22, y: 0.24), CGPoint(x: 0.6, y: 0), CGPoint(x: 0.6, y: 1)], [1]),
        2: ([CGPoint(x: 0.08, y: 0.26), CGPoint(x: 0.22, y: 0.07), CGPoint(x: 0.5, y: 0), CGPoint(x: 0.78, y: 0.07),
             CGPoint(x: 0.9, y: 0.27), CGPoint(x: 0.82, y: 0.48), CGPoint(x: 0.06, y: 1), CGPoint(x: 0.96, y: 1)], [6]),
        3: ([CGPoint(x: 0.08, y: 0.12), CGPoint(x: 0.35, y: 0), CGPoint(x: 0.72, y: 0.03), CGPoint(x: 0.88, y: 0.21),
             CGPoint(x: 0.8, y: 0.4), CGPoint(x: 0.45, y: 0.48), CGPoint(x: 0.84, y: 0.57), CGPoint(x: 0.95, y: 0.77),
             CGPoint(x: 0.82, y: 0.95), CGPoint(x: 0.45, y: 1), CGPoint(x: 0.06, y: 0.9)], [5]),
        4: ([CGPoint(x: 0.7, y: 1), CGPoint(x: 0.7, y: 0), CGPoint(x: 0.02, y: 0.7), CGPoint(x: 0.98, y: 0.7)], [1, 2]),
        5: ([CGPoint(x: 0.9, y: 0), CGPoint(x: 0.16, y: 0), CGPoint(x: 0.1, y: 0.45), CGPoint(x: 0.46, y: 0.38),
             CGPoint(x: 0.8, y: 0.45), CGPoint(x: 0.96, y: 0.68), CGPoint(x: 0.85, y: 0.92), CGPoint(x: 0.5, y: 1),
             CGPoint(x: 0.06, y: 0.92)], [1, 2]),
    ]

    /// `turned`: the board shows the court turned 90° clockwise, so the digit is drawn turned the other way to
    /// read upright on screen.
    static func strokes(_ n: Int, center: CGPoint, height h: CGFloat, ink: PKInk, width: CGFloat, group: Date,
                        turned: Bool = false) -> [PKStroke] {
        guard let g = glyphs[n], let tag = MarkTag.digit(n, turned: turned) else { return [] }
        let w = h * 0.62
        let pts = g.points.map { p -> CGPoint in
            let local = CGPoint(x: (p.x - 0.5) * w, y: (p.y - 0.5) * h)
            // Screen = court turned +90°; undo that so the digit reads upright: (x, y) → (y, -x).
            let q = turned ? CGPoint(x: local.y, y: -local.x) : local
            return center + q
        }
        return [StrokeCleanup.makeStroke(along: pts, ink: ink, width: width, creationDate: group, tag: tag,
                                         spacing: max(h / 24, 0.2), corners: g.corners)]
    }
}

extension PlayerDigits {
    /// Redraws any player number that isn't upright for the board as shown (`turned` = court turned 90°).
    /// Nil when every number already reads upright.
    public static func reoriented(_ drawing: PKDrawing, turned: Bool) -> PKDrawing? {
        let marks = PlayMarks(drawing)
        var replace: [Int: [PKStroke]] = [:]
        var drop = Set<Int>()
        for player in marks.players {
            guard let n = player.number, let first = player.digitIndices.first,
                  let tag = MarkTag.of(drawing.strokes[first]), tag.isTurnedDigit != turned,
                  let ringIndex = player.strokeIndices.first else { continue }
            let ring = drawing.strokes[ringIndex]
            let old = drawing.strokes[first]
            replace[first] = strokes(n, center: player.center, height: player.radius * 1.05, ink: ring.ink,
                                     width: StrokeCleanup.width(of: old), group: ring.path.creationDate, turned: turned)
            drop.formUnion(player.digitIndices.dropFirst())
        }
        guard !replace.isEmpty else { return nil }
        var out: [PKStroke] = []
        for (i, s) in drawing.strokes.enumerated() where !drop.contains(i) {
            if let r = replace[i] { out += r } else { out.append(s) }
        }
        return PKDrawing(strokes: out)
    }
}
