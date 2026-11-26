import CoreGraphics
import Foundation
import PencilKit
import Testing
@testable import QuickDrawCore

private func stroke(_ pts: [CGPoint], date: Date = Date(), width: CGFloat = 7) -> PKStroke {
    let cps = pts.enumerated().map { i, p in
        PKStrokePoint(location: p, timeOffset: TimeInterval(i) * 0.01, size: CGSize(width: width, height: width),
                      opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2)
    }
    return PKStroke(ink: PKInk(.pen, color: .black), path: PKStrokePath(controlPoints: cps, creationDate: date))
}

private func line(from a: CGPoint, to b: CGPoint, wobble: CGFloat = 0, steps: Int = 20) -> [CGPoint] {
    (0...steps).map { i in
        let t = CGFloat(i) / CGFloat(steps)
        let w = (i % 2 == 0 ? 1 : -1) * wobble * (i == 0 || i == steps ? 0 : 1)
        return CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t + w)
    }
}

/// Drives the recognizer the way the app does: one stroke appended at a time.
private func run(_ strokes: [PKStroke], flushAtEnd: Bool = false) -> (PKDrawing, [String]) {
    let cleanup = StrokeCleanup()
    var drawing = PKDrawing()
    var what: [String] = []
    for s in strokes {
        drawing.strokes.append(s)
        if case .replace(let d, let w) = cleanup.strokeAdded(to: drawing) { drawing = d; what.append(w) }
    }
    if flushAtEnd, let d = cleanup.flush(drawing) { drawing = d; what.append("flush") }
    return (drawing, what)
}

@Suite struct StrokeCleanupTests {
    @Test func lineThenVBecomesOneStraightArrow() {
        let shaft = stroke(line(from: CGPoint(x: 100, y: 300), to: CGPoint(x: 400, y: 290), wobble: 4))
        let head = stroke([CGPoint(x: 380, y: 270), CGPoint(x: 391, y: 280), CGPoint(x: 402, y: 290),
                           CGPoint(x: 391, y: 300), CGPoint(x: 381, y: 310)])
        let (d, what) = run([shaft, head])
        #expect(what == ["arrow"])
        #expect(d.strokes.count == 1)
        // Shaft is now exactly straight: every shaft point lies on the start→tip line.
        let pts = d.strokes[0].path.interpolatedPoints(by: .distance(5)).map(\.location)
        let a = CGPoint(x: 100, y: 300), b = CGPoint(x: 400, y: 290)
        let shaftPts = pts.filter { $0.x < 360 }
        #expect(shaftPts.allSatisfy { $0.distanceToLine(a, b) < 1.5 })
    }

    @Test func curvedCutKeepsItsCurveButGetsAHead() {
        let curve = (0...30).map { i -> CGPoint in
            let t = CGFloat(i) / 30
            return CGPoint(x: 100 + 300 * t, y: 300 - 120 * sin(t * .pi))
        }
        let end = curve.last!
        let head = stroke([CGPoint(x: end.x - 18, y: end.y - 22), CGPoint(x: end.x, y: end.y),
                           CGPoint(x: end.x - 24, y: end.y + 14)])
        let (d, what) = run([stroke(curve), head])
        #expect(what == ["arrow"])
        let top = d.strokes[0].path.interpolatedPoints(by: .distance(5)).map(\.location.y).min()!
        #expect(top < 200) // still bows upward
    }

    @Test func freehandScribbleIsLeftAlone() {
        let wave = (0...40).map { i in CGPoint(x: 100 + CGFloat(i) * 8, y: 300 + 40 * sin(CGFloat(i) / 4)) }
        let (d, what) = run([stroke(wave)])
        #expect(what.isEmpty)
        #expect(d.strokes.count == 1)
    }

    @Test func roughDashesBecomeEvenDashedLine() {
        let base = Date()
        let dashes = (0..<5).map { i -> PKStroke in
            let x = 100 + CGFloat(i) * 50
            return stroke([CGPoint(x: x, y: 300 + CGFloat(i % 2) * 3), CGPoint(x: x + 10, y: 301),
                           CGPoint(x: x + 20, y: 299)], date: base.addingTimeInterval(Double(i) * 0.3))
        }
        let (d, what) = run(dashes, flushAtEnd: true)
        #expect(what == ["flush"])
        let groupIDs = Set(d.strokes.map(\.path.creationDate))
        #expect(groupIDs.count == 1)            // one mark
        #expect(d.strokes.count >= 7)           // evenly re-dashed (220 units / 27 per period)
    }

    @Test func twoDashesAreNotALine() {
        let a = stroke(line(from: CGPoint(x: 100, y: 300), to: CGPoint(x: 125, y: 300), steps: 4))
        let b = stroke(line(from: CGPoint(x: 150, y: 300), to: CGPoint(x: 175, y: 300), steps: 4))
        let (d, _) = run([a, b], flushAtEnd: true)
        #expect(d.strokes.count == 2)
    }

    @Test func erasingOneDashErasesTheGroup() {
        let id = Date()
        let group = (0..<3).map { i in stroke(line(from: CGPoint(x: 100 + CGFloat(i) * 30, y: 100),
                                                   to: CGPoint(x: 115 + CGFloat(i) * 30, y: 100), steps: 3), date: id) }
        let other = stroke(line(from: CGPoint(x: 100, y: 400), to: CGPoint(x: 300, y: 400)))
        let old = PKDrawing(strokes: group + [other])
        let afterEraser = PKDrawing(strokes: [group[0], group[2], other])
        let expanded = DrawingUtilities.expandGroupErase(old: old, new: afterEraser)
        #expect(expanded?.strokes.count == 1)
    }

    @Test func marksOutsideHalfCourt() {
        let half = CourtSpace.region(for: .half)
        let left = stroke(line(from: CGPoint(x: 700, y: 900), to: CGPoint(x: 900, y: 900)))
        let right = stroke(line(from: CGPoint(x: 1400, y: 900), to: CGPoint(x: 1500, y: 900)))
        let spanning = stroke(line(from: CGPoint(x: 1100, y: 800), to: CGPoint(x: 1300, y: 800)))
        #expect(DrawingUtilities.marksOutside(half, in: PKDrawing(strokes: [left, right, spanning])) == 1)
    }
}

@Suite struct PlayerMarkerTests {
    private func roughCircle(center c: CGPoint, radius r: CGFloat) -> [CGPoint] {
        (0...36).map { i in
            let t = CGFloat(i) / 36 * 2 * .pi
            let wob = r * (1 + 0.08 * sin(t * 3))
            return CGPoint(x: c.x + wob * cos(t), y: c.y + wob * sin(t))
        }
    }

    @Test func smallLoopBecomesCleanStandardO() throws {
        let (d, what) = run([stroke(roughCircle(center: CGPoint(x: 400, y: 300), radius: 11))])
        #expect(what == ["player O"])
        let o = try #require(d.strokes.first)
        let b = o.renderBounds
        // Standard size (30 in) plus stroke width, centered where it was drawn.
        #expect(abs(b.midX - 400) < 2 && abs(b.midY - 300) < 2)
        #expect(b.width > StrokeCleanup.playerSizePoints && b.width < StrokeCleanup.playerSizePoints + 16, "width \(b.width)")
    }

    @Test func oWithAPenHookStillCounts() {
        // Starts with a little inward tick, the way a hand enters a letter.
        var pts = [CGPoint(x: 395, y: 296), CGPoint(x: 398, y: 291)]
        pts += roughCircle(center: CGPoint(x: 400, y: 300), radius: 12)
        let (_, what) = run([stroke(pts)])
        #expect(what == ["player O"])
    }

    @Test func playerWeightStaysCrispWithAThickPen() throws {
        let (d, _) = run([stroke(roughCircle(center: CGPoint(x: 400, y: 300), radius: 12), width: 20)])
        let o = try #require(d.strokes.first)
        #expect(StrokeCleanup.width(of: o) <= 4.6)
    }

    @Test func bigCircleIsLeftAlone() {
        let (_, what) = run([stroke(roughCircle(center: CGPoint(x: 400, y: 300), radius: 80))])
        #expect(what.isEmpty)
    }

    @Test func twoCrossingStrokesBecomeCleanX() throws {
        let t = Date()
        let (d, what) = run([
            stroke(line(from: CGPoint(x: 100, y: 100), to: CGPoint(x: 126, y: 128), wobble: 1), date: t),
            stroke(line(from: CGPoint(x: 127, y: 99), to: CGPoint(x: 99, y: 127), wobble: 1), date: t.addingTimeInterval(0.4)),
        ])
        #expect(what == ["player X"])
        #expect(d.strokes.count == 2)
        // One group: erasing either half erases the X.
        #expect(d.strokes[0].path.creationDate == d.strokes[1].path.creationDate)
        let b = d.strokes[0].renderBounds.union(d.strokes[1].renderBounds)
        #expect(abs(b.midX - 113) < 3 && abs(b.midY - 113.5) < 3)
    }

    @Test func offCenterXWithPenHooksStillCounts() {
        // Crosses about a third of the way along one stroke; both strokes flick at the end.
        let t = Date()
        var a = line(from: CGPoint(x: 100, y: 100), to: CGPoint(x: 140, y: 140), wobble: 1.5)
        a += [CGPoint(x: 143, y: 138), CGPoint(x: 146, y: 134)]
        var b = [CGPoint(x: 128, y: 92)]
        b += line(from: CGPoint(x: 130, y: 96), to: CGPoint(x: 104, y: 126), wobble: 1.5)
        let (_, what) = run([stroke(a, date: t), stroke(b, date: t.addingTimeInterval(0.5))])
        #expect(what == ["player X"])
    }

    @Test func oneStrokeXCounts() throws {
        // Down one diagonal, up the side, down the other, without lifting.
        var pts = line(from: CGPoint(x: 200, y: 200), to: CGPoint(x: 236, y: 236))
        pts += line(from: CGPoint(x: 236, y: 236), to: CGPoint(x: 237, y: 201)).dropFirst()
        pts += line(from: CGPoint(x: 237, y: 201), to: CGPoint(x: 201, y: 237)).dropFirst()
        let (d, what) = run([stroke(pts)])
        #expect(what == ["player X"])
        #expect(d.strokes.count == 2)
        let b = d.strokes[0].renderBounds.union(d.strokes[1].renderBounds)
        #expect(abs(b.midX - 218.5) < 4 && abs(b.midY - 218.5) < 4)
    }

    @Test func sparseOneStrokeXCounts() {
        // Few samples, like a quick flick: PencilKit's spline rounds the corners.
        let pts = [(100, 420), (112, 432), (124, 444), (136, 456), (137, 444), (137, 432), (137, 421),
                   (125, 433), (113, 445), (101, 457)].map { CGPoint(x: $0.0, y: $0.1) }
        let (_, what) = run([stroke(pts)])
        #expect(what == ["player X"])
    }

    @Test func sparseTwoStrokeXCounts() {
        let t = Date()
        let a = [(240, 400), (252, 413), (264, 426), (276, 439), (279, 436)].map { CGPoint(x: $0.0, y: $0.1) }
        let b = [(270, 397), (263, 408), (255, 420), (247, 432)].map { CGPoint(x: $0.0, y: $0.1) }
        let (_, what) = run([stroke(a, date: t), stroke(b, date: t.addingTimeInterval(0.4))])
        #expect(what == ["player X"])
    }

    @Test func aZIsNotAnX() {
        var pts = line(from: CGPoint(x: 300, y: 300), to: CGPoint(x: 340, y: 300))
        pts += line(from: CGPoint(x: 340, y: 300), to: CGPoint(x: 300, y: 340)).dropFirst()
        pts += line(from: CGPoint(x: 300, y: 340), to: CGPoint(x: 340, y: 340)).dropFirst()
        let (_, what) = run([stroke(pts)])
        #expect(!what.contains("player X"))
    }

    @Test func aTShapeIsNotAnX() {
        let t = Date()
        let (_, what) = run([
            stroke(line(from: CGPoint(x: 100, y: 100), to: CGPoint(x: 130, y: 100)), date: t),
            stroke(line(from: CGPoint(x: 115, y: 100), to: CGPoint(x: 115, y: 130)), date: t.addingTimeInterval(0.4)),
        ])
        #expect(!what.contains("player X"))
    }

    @Test func dashesStillBecomeADashedLine() {
        let t = Date()
        let dashes = (0..<4).map { i in
            stroke(line(from: CGPoint(x: 100 + CGFloat(i) * 30, y: 200), to: CGPoint(x: 118 + CGFloat(i) * 30, y: 200)),
                   date: t.addingTimeInterval(Double(i) * 0.3))
        }
        let (_, what) = run(dashes, flushAtEnd: true)
        #expect(!what.contains("player X"))
        #expect(!what.isEmpty)
    }
}

