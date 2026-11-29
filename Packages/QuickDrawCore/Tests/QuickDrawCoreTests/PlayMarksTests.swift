import CoreGraphics
import Foundation
import PencilKit
import Testing
@testable import QuickDrawCore

private func raw(_ pts: [CGPoint], date: Date = Date(), width: CGFloat = 7) -> PKStroke {
    let cps = pts.enumerated().map { i, p in
        PKStrokePoint(location: p, timeOffset: TimeInterval(i) * 0.01, size: CGSize(width: width, height: width),
                      opacity: 1, force: 1, azimuth: 0.11, altitude: .pi / 2) // a real pen's azimuth can be anything
    }
    return PKStroke(ink: PKInk(.pen, color: .black), path: PKStrokePath(controlPoints: cps, creationDate: date))
}

private func line(_ a: CGPoint, _ b: CGPoint, steps: Int = 20) -> [CGPoint] {
    (0...steps).map { i in a + (b - a) * (CGFloat(i) / CGFloat(steps)) }
}

private func circle(_ c: CGPoint, r: CGFloat = 12) -> [CGPoint] {
    (0...24).map { i in
        let t = CGFloat(i) / 24 * 2 * .pi
        return CGPoint(x: c.x + r * cos(t), y: c.y + r * sin(t))
    }
}

private func dot(_ p: CGPoint) -> [CGPoint] { [p, p + CGPoint(x: 1, y: 0.5), p + CGPoint(x: 1.5, y: 1)] }

private func zigzag(from a: CGPoint, length: CGFloat, legs: Int = 10, amp: CGFloat = 8) -> [CGPoint] {
    var out: [CGPoint] = [a]
    for i in 1...legs {
        let x = a.x + length * CGFloat(i) / CGFloat(legs + 1)
        out += line(out.last!, CGPoint(x: x, y: a.y + (i % 2 == 0 ? -amp : amp)), steps: 6).dropFirst()
    }
    out += line(out.last!, CGPoint(x: a.x + length, y: a.y), steps: 6).dropFirst()
    return out
}

private final class Board {
    let cleanup = StrokeCleanup()
    var drawing = PKDrawing()
    var what: [String] = []
    func draw(_ pts: [CGPoint], at date: Date = Date()) {
        drawing.strokes.append(raw(pts, date: date))
        if case .replace(let d, let w) = cleanup.strokeAdded(to: drawing) { drawing = d; what.append(w) }
    }
}

@Suite struct PlayMarksTests {
    @Test func tagsSurviveSaving() throws {
        let b = Board()
        b.draw(circle(CGPoint(x: 200, y: 200)))
        let restored = try PKDrawing(data: b.drawing.dataRepresentation())
        #expect(PlayMarks(restored).players.count == 1)
        #expect(PlayMarks(restored).players.first?.side == .offense)
    }

    @Test func rawStrokesAreNeverTaggedEvenWithATagLikeAzimuth() {
        #expect(MarkTag.of(raw(line(.zero, CGPoint(x: 100, y: 0)))) == nil)
    }

    @Test func lineThenBarAcrossItsEndIsAScreen() {
        let b = Board()
        let t0 = Date()
        b.draw(line(CGPoint(x: 100, y: 300), CGPoint(x: 300, y: 300)), at: t0)
        b.draw(line(CGPoint(x: 303, y: 285), CGPoint(x: 301, y: 316), steps: 8), at: t0.addingTimeInterval(0.5))
        #expect(b.what == ["screen"])
        #expect(b.drawing.strokes.count == 1)
        #expect(MarkTag.of(b.drawing.strokes[0]) == .screen)
    }

    @Test func dashStartingAtALineEndIsNotAScreen() {
        let b = Board()
        let t0 = Date()
        b.draw(line(CGPoint(x: 100, y: 300), CGPoint(x: 300, y: 300)), at: t0)
        // Starts at the end and heads away sideways: one end on the tip, not straddling it.
        b.draw(line(CGPoint(x: 302, y: 302), CGPoint(x: 304, y: 322), steps: 8), at: t0.addingTimeInterval(0.5))
        #expect(!b.what.contains("screen"))
    }

    @Test func zigzagIsADribbleAndTakesAnArrowhead() throws {
        let b = Board()
        let t0 = Date()
        b.draw(zigzag(from: CGPoint(x: 100, y: 300), length: 220), at: t0)
        #expect(b.what == ["dribble"])
        #expect(MarkTag.of(b.drawing.strokes[0]) == .dribble)
        b.draw([CGPoint(x: 300, y: 282), CGPoint(x: 311, y: 291), CGPoint(x: 321, y: 300),
                CGPoint(x: 311, y: 309), CGPoint(x: 300, y: 318)], at: t0.addingTimeInterval(0.6))
        #expect(b.what == ["dribble", "arrow"])
        #expect(b.drawing.strokes.count == 1)
        #expect(MarkTag.of(b.drawing.strokes[0]) == .dribble)
        let move = try #require(PlayMarks(b.drawing).moves.first)
        #expect(move.kind == .dribble)
        #expect(move.end.distance(to: CGPoint(x: 320, y: 300)) < 4)
    }

    @Test func gentleCurveIsNotADribble() {
        let b = Board()
        let wave = (0...40).map { i in CGPoint(x: 100 + CGFloat(i) * 8, y: 300 + 40 * sin(CGFloat(i) / 4)) }
        b.draw(wave)
        #expect(b.what.isEmpty)
    }

    @Test func tapInsideAPlayerCyclesItsNumber() {
        let b = Board()
        b.draw(circle(CGPoint(x: 200, y: 200)))
        for n in 1...5 {
            b.draw(dot(CGPoint(x: 200, y: 200)))
            #expect(PlayMarks(b.drawing).players.first?.number == n)
        }
        b.draw(dot(CGPoint(x: 200, y: 200)))
        #expect(PlayMarks(b.drawing).players.first?.number == nil)
        #expect(b.drawing.strokes.count == 1) // just the ring: no stray dots
    }

    @Test func tapBesideAPlayerGivesThemTheBallAndItMoves() throws {
        let b = Board()
        b.draw(circle(CGPoint(x: 200, y: 200)))
        b.draw(circle(CGPoint(x: 400, y: 200)))
        b.draw(dot(CGPoint(x: 222, y: 186)))
        var marks = PlayMarks(b.drawing)
        let ball = try #require(marks.balls.first)
        #expect(ball.center.distance(to: CGPoint(x: 200, y: 200)) < 30)
        b.draw(dot(CGPoint(x: 422, y: 186)))
        marks = PlayMarks(b.drawing)
        #expect(marks.balls.count == 1)
        #expect(marks.balls[0].center.distance(to: CGPoint(x: 400, y: 200)) < 30)
    }

    @Test func nextStepMovesPlayersAlongTheirLinesAndPassesTheBall() throws {
        let b = Board()
        let t0 = Date()
        b.draw(circle(CGPoint(x: 200, y: 200)), at: t0)                     // passer, has the ball
        b.draw(circle(CGPoint(x: 200, y: 400)), at: t0.addingTimeInterval(1)) // cutter
        b.draw(dot(CGPoint(x: 222, y: 186)), at: t0.addingTimeInterval(2))
        // Cut: from the cutter to (420, 400), with a head.
        b.draw(line(CGPoint(x: 216, y: 400), CGPoint(x: 420, y: 400)), at: t0.addingTimeInterval(3))
        b.draw([CGPoint(x: 400, y: 382), CGPoint(x: 410, y: 391), CGPoint(x: 421, y: 400),
                CGPoint(x: 410, y: 409), CGPoint(x: 400, y: 418)], at: t0.addingTimeInterval(3.5))
        // Pass: dashes from the passer to where the cutter ends up.
        var t = t0.addingTimeInterval(5)
        for k in 0..<6 {
            let a = CGPoint(x: 214 + CGFloat(k) * 34, y: 214 + CGFloat(k) * 30)
            b.draw(line(a, a + CGPoint(x: 18, y: 16), steps: 6), at: t)
            t = t.addingTimeInterval(0.3)
        }
        if let d = b.cleanup.flush(b.drawing) { b.drawing = d }

        let next = PlayMarks.nextStep(after: b.drawing)
        let marks = PlayMarks(next)
        #expect(marks.moves.isEmpty)
        #expect(marks.players.count == 2)
        let cutter = try #require(marks.players.first { $0.center.y > 300 })
        #expect(cutter.center.distance(to: CGPoint(x: 420, y: 400)) < 6)
        let passer = try #require(marks.players.first { $0.center.y < 300 })
        #expect(passer.center.distance(to: CGPoint(x: 200, y: 200)) < 2)
        let ball = try #require(marks.balls.first)
        #expect(ball.center.distance(to: cutter.center) < 30)
    }

    @Test func screenerMovesToTheScreen() throws {
        let b = Board()
        let t0 = Date()
        b.draw(circle(CGPoint(x: 100, y: 300)), at: t0)
        b.draw(line(CGPoint(x: 116, y: 300), CGPoint(x: 300, y: 300)), at: t0.addingTimeInterval(1))
        b.draw(line(CGPoint(x: 302, y: 284), CGPoint(x: 301, y: 316), steps: 8), at: t0.addingTimeInterval(1.5))
        #expect(b.what.last == "screen")
        let player = try #require(PlayMarks(PlayMarks.nextStep(after: b.drawing)).players.first)
        #expect(player.center.distance(to: CGPoint(x: 300, y: 300)) < 6)
    }

    @Test func numbersAreRedrawnUprightWhenTheCourtTurns() throws {
        let b = Board()
        b.draw(circle(CGPoint(x: 200, y: 200)))
        b.draw(dot(CGPoint(x: 200, y: 200)))
        #expect(PlayerDigits.reoriented(b.drawing, turned: false) == nil)       // already upright
        let turned = try #require(PlayerDigits.reoriented(b.drawing, turned: true))
        #expect(PlayMarks(turned).players.first?.number == 1)
        #expect(PlayerDigits.reoriented(turned, turned: true) == nil)
        #expect(turned.strokes.count == b.drawing.strokes.count)
    }

    @Test func openFoldableCourtFollowsTheHinge() {
        let upright = CourtSpace.layout(mode: .full, available: CGSize(width: 665, height: 697), previouslyRotated: false,
                                        fullRotated: true)
        #expect(upright.rotated)
        let free = CourtSpace.layout(mode: .full, available: CGSize(width: 665, height: 697), previouslyRotated: false)
        #expect(!free.rotated) // without the hinge rule, too close to call
    }

    @Test func playAnimationRunsTheStepsAndPlayersFollowTheirCuts() throws {
        let b = Board()
        let t0 = Date()
        b.draw(circle(CGPoint(x: 200, y: 400)), at: t0)
        // A curved cut that bows up to y≈300, ending at (420, 400).
        let curve = (0...30).map { i -> CGPoint in
            let t = CGFloat(i) / 30
            return CGPoint(x: 216 + 204 * t, y: 400 - 100 * sin(t * .pi))
        }
        b.draw(curve, at: t0.addingTimeInterval(1))
        b.draw([CGPoint(x: 402, y: 380), CGPoint(x: 411, y: 391), CGPoint(x: 421, y: 400),
                CGPoint(x: 406, y: 406), CGPoint(x: 398, y: 414)], at: t0.addingTimeInterval(1.5))
        #expect(b.what.last == "arrow")
        let steps = [b.drawing, PlayMarks.nextStep(after: b.drawing)]
        let anim = PlayAnimation(steps: steps)
        #expect(anim.duration > 3)

        // Half way through the move the player is up on the curve, not on the straight line between spots.
        let timing = PlayAnimation.Timing()
        let midMove = timing.drawOn + timing.settle + timing.move / 2
        let mid = PlayMarks(anim.frame(at: midMove).drawing)
        let player = try #require(mid.players.first)
        #expect(player.center.y < 340)

        // The end is exactly the last step.
        let end = PlayMarks(anim.frame(at: anim.duration).drawing)
        #expect(try #require(end.players.first).center.distance(to: CGPoint(x: 420, y: 400)) < 6)
        #expect(end.moves.isEmpty)
    }

    @Test func singleStepAnimationJustDrawsTheLinesOn() {
        let b = Board()
        b.draw(circle(CGPoint(x: 200, y: 200)))
        b.draw(line(CGPoint(x: 216, y: 200), CGPoint(x: 400, y: 200)))
        let anim = PlayAnimation(steps: [b.drawing])
        #expect(anim.frame(at: 0).drawing.strokes.count == 1)              // the line hasn't started
        #expect(anim.frame(at: anim.duration).drawing.strokes.count == 2)
    }

    @Test func tapOnAnXNumbersTheDefender() {
        let b = Board()
        let t0 = Date()
        b.draw(line(CGPoint(x: 190, y: 190), CGPoint(x: 210, y: 210), steps: 8), at: t0)
        b.draw(line(CGPoint(x: 210, y: 190), CGPoint(x: 190, y: 210), steps: 8), at: t0.addingTimeInterval(0.3))
        #expect(b.what == ["player X"])
        b.draw(dot(CGPoint(x: 200, y: 200)))
        b.draw(dot(CGPoint(x: 200, y: 200)))
        let d = PlayMarks(b.drawing).players.first
        #expect(d?.side == .defense)
        #expect(d?.number == 2)
    }

    @Test func mirrorFlipsSidelineToSidelineAndKeepsNumbers() throws {
        let b = Board()
        let cy = CourtGeometry.courtRect.midY
        b.draw(circle(CGPoint(x: 800, y: cy - 150)))
        b.draw(dot(CGPoint(x: 800, y: cy - 150)))
        let m = PlayMarks(PlayMarks.mirrored(b.drawing, turned: false))
        let p = try #require(m.players.first)
        #expect(abs(p.center.y - (cy + 150)) < 2)
        #expect(p.number == 1)
        // Mirroring twice is the original.
        let back = PlayMarks(PlayMarks.mirrored(PlayMarks.mirrored(b.drawing, turned: false), turned: false))
        #expect(try #require(back.players.first).center.distance(to: CGPoint(x: 800, y: cy - 150)) < 2)
    }

    @Test func clearLinesKeepsPlayersAndBall() {
        let b = Board()
        b.draw(circle(CGPoint(x: 200, y: 200)))
        b.draw(dot(CGPoint(x: 222, y: 186)))
        b.draw(line(CGPoint(x: 216, y: 260), CGPoint(x: 420, y: 260)))
        let kept = PlayMarks(PlayMarks.markersOnly(b.drawing))
        #expect(kept.players.count == 1)
        #expect(kept.balls.count == 1)
        #expect(kept.moves.isEmpty)
    }

    @Test func formationPlacesFiveNumberedPlayersBallAndDefense() {
        let ink = PKInk(.pen, color: .black)
        let strokes = Formation.horns.strokes(defense: true, unitsPerPoint: 1.1, penWidth: 7, offenseInk: ink,
                                              defenseInk: ink, turned: false)
        let m = PlayMarks(PKDrawing(strokes: strokes))
        let offense = m.players.filter { $0.side == .offense }, defense = m.players.filter { $0.side == .defense }
        #expect(offense.count == 5)
        #expect(defense.count == 5)
        #expect(Set(offense.compactMap(\.number)) == Set(1...5))
        #expect(Set(defense.compactMap(\.number)) == Set(1...5))
        #expect(m.balls.count == 1)
        // All inside the half court.
        #expect(m.players.allSatisfy { CourtGeometry.courtRect.contains($0.center) && $0.center.x < CourtGeometry.halfCourtLineX })
    }

    @Test func everyFormationFitsTheHalfCourtWithDefense() {
        let ink = PKInk(.pen, color: .black)
        for f in Formation.allCases {
            let m = PlayMarks(PKDrawing(strokes: f.strokes(defense: true, unitsPerPoint: 1.1, penWidth: 7, offenseInk: ink,
                                                           defenseInk: ink, turned: false)))
            #expect(m.players.count == 10, "\(f.name)")
            #expect(m.players.allSatisfy { CourtGeometry.courtRect.contains($0.center) && $0.center.x < CourtGeometry.halfCourtLineX },
                    "\(f.name)")
        }
    }

    @Test func pencilTapWithOnePointNumbersThePlayer() {
        let b = Board()
        b.draw(circle(CGPoint(x: 200, y: 200)))
        b.draw([CGPoint(x: 200, y: 200)])                 // a quick Pencil tap: one point
        #expect(PlayMarks(b.drawing).players.first?.number == 1)
        #expect(b.drawing.strokes.count == 2)               // ring + digit, no leftover dot
        b.draw([CGPoint(x: 222, y: 186), CGPoint(x: 222, y: 186)]) // two identical points, just outside
        #expect(PlayMarks(b.drawing).balls.count == 1)
    }

    @Test func samplePlayIsThreeRealSteps() throws {
        let ink = PKInk(.pen, color: .black)
        let steps = SamplePlay.steps(unitsPerPoint: 1.2, ink: ink, turned: false)
        #expect(steps.count == 3)
        let s1 = PlayMarks(steps[0]), s2 = PlayMarks(steps[1]), s3 = PlayMarks(steps[2])
        #expect(s1.players.count == 5)
        #expect(s1.balls.count == 1)
        #expect(Set(s1.moves.map(\.kind)) == [.screen, .dribble])
        #expect(Set(s2.moves.map(\.kind)) == [.cut, .pass])
        #expect(s3.moves.isEmpty)
        // 4 ends at the rim with the ball.
        let four = try #require(s3.players.first { $0.number == 4 })
        #expect(four.center.distance(to: Formation.court((9, -4))) < 8)
        let ball = try #require(s3.balls.first)
        #expect(ball.center.distance(to: four.center) < four.radius * 3)
        // And it animates.
        #expect(PlayAnimation(steps: steps).duration > 5)
    }
}
