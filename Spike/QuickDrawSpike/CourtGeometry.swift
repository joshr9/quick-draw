import CoreGraphics

enum CourtType: String, CaseIterable, Identifiable {
    case half, full
    var id: String { rawValue }
}

/// NFHS court in "court space": 1 unit = 1 inch, with a 3 ft out-of-bounds margin.
/// Full court is canonical horizontal (baskets left/right); half court is basket at top.
enum CourtGeometry {
    static let margin: CGFloat = 36
    static let courtLength: CGFloat = 1008        // 84 ft
    static let courtWidth: CGFloat = 600          // 50 ft
    static let basketFromBaseline: CGFloat = 63   // 5'3"
    static let backboardFromBaseline: CGFloat = 48
    static let backboardWidth: CGFloat = 72
    static let rimRadius: CGFloat = 9
    static let laneWidth: CGFloat = 144           // 12 ft
    static let ftFromBaseline: CGFloat = 48 + 180 // 15 ft from backboard face
    static let ftCircleRadius: CGFloat = 72
    static let threeRadius: CGFloat = 237         // 19'9"
    static let centerCircleRadius: CGFloat = 72

    static func size(for type: CourtType) -> CGSize {
        switch type {
        case .full: CGSize(width: courtLength + 2 * margin, height: courtWidth + 2 * margin) // 1080 x 672
        case .half: CGSize(width: courtWidth + 2 * margin, height: courtLength / 2 + 2 * margin) // 672 x 576
        }
    }

    struct Paths { let solid: CGPath; let dashed: CGPath }

    static func paths(for type: CourtType) -> Paths {
        let solid = CGMutablePath()
        let dashed = CGMutablePath()
        let m = margin
        switch type {
        case .full:
            solid.addRect(CGRect(x: m, y: m, width: courtLength, height: courtWidth))
            solid.move(to: CGPoint(x: m + courtLength / 2, y: m))
            solid.addLine(to: CGPoint(x: m + courtLength / 2, y: m + courtWidth))
            solid.addEllipse(in: circleRect(CGPoint(x: m + courtLength / 2, y: m + courtWidth / 2), centerCircleRadius))
            addEnd(solid, dashed, CGAffineTransform(translationX: m, y: m))
            addEnd(solid, dashed, CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: m + courtLength, ty: m))
        case .half:
            let half = courtLength / 2
            solid.addRect(CGRect(x: m, y: m, width: courtWidth, height: half))
            let swap = CGAffineTransform(a: 0, b: 1, c: 1, d: 0, tx: m, ty: m) // (u,v) -> (v,u)
            addEnd(solid, dashed, swap)
            let arc = CGMutablePath()
            arc.addArc(center: CGPoint(x: half, y: courtWidth / 2), radius: centerCircleRadius,
                       startAngle: .pi / 2, endAngle: 3 * .pi / 2, clockwise: false)
            solid.addPath(arc, transform: swap)
        }
        return Paths(solid: solid, dashed: dashed)
    }

    /// One basket end in local (u, v) space: u = distance from baseline, v = across court (0...600).
    private static func addEnd(_ solid: CGMutablePath, _ dashed: CGMutablePath, _ t: CGAffineTransform) {
        let p = CGMutablePath()
        let d = CGMutablePath()
        let mid = courtWidth / 2
        p.addRect(CGRect(x: 0, y: mid - laneWidth / 2, width: ftFromBaseline, height: laneWidth))
        let ft = CGPoint(x: ftFromBaseline, y: mid)
        p.move(to: CGPoint(x: ft.x, y: ft.y - ftCircleRadius))
        p.addArc(center: ft, radius: ftCircleRadius, startAngle: -.pi / 2, endAngle: .pi / 2, clockwise: false)
        d.move(to: CGPoint(x: ft.x, y: ft.y + ftCircleRadius))
        d.addArc(center: ft, radius: ftCircleRadius, startAngle: .pi / 2, endAngle: 3 * .pi / 2, clockwise: false)
        p.move(to: CGPoint(x: backboardFromBaseline, y: mid - backboardWidth / 2))
        p.addLine(to: CGPoint(x: backboardFromBaseline, y: mid + backboardWidth / 2))
        p.addEllipse(in: circleRect(CGPoint(x: basketFromBaseline, y: mid), rimRadius))
        p.move(to: CGPoint(x: 0, y: mid - threeRadius))
        p.addLine(to: CGPoint(x: basketFromBaseline, y: mid - threeRadius))
        p.addArc(center: CGPoint(x: basketFromBaseline, y: mid), radius: threeRadius,
                 startAngle: -.pi / 2, endAngle: .pi / 2, clockwise: false)
        p.addLine(to: CGPoint(x: 0, y: mid + threeRadius))
        solid.addPath(p, transform: t)
        dashed.addPath(d, transform: t)
    }

    private static func circleRect(_ c: CGPoint, _ r: CGFloat) -> CGRect {
        CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)
    }
}
