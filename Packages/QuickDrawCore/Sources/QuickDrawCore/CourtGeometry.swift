import CoreGraphics

/// NFHS (US high school) court in "court space": 1 unit = 1 inch.
///
/// Court space is a large floor (`worldSize`) with the court in the middle, so the drawing surface can run
/// edge to edge on any screen. Canonical orientation is horizontal, baskets left and right.
/// "Half court" is a view of the left end (see `CourtSpace`).
public enum CourtGeometry {
    public static let specID = "nfhs-v1"

    /// Floor around the court that is still drawable (50 ft each side).
    public static let worldPadding: CGFloat = 600
    /// Out-of-bounds strip that is always kept on screen when fitting the court.
    public static let margin: CGFloat = 36
    public static let courtLength: CGFloat = 1008        // 84 ft
    public static let courtWidth: CGFloat = 600          // 50 ft
    static let basketFromBaseline: CGFloat = 63          // 5'3"
    static let backboardFromBaseline: CGFloat = 48
    static let backboardWidth: CGFloat = 72
    static let rimRadius: CGFloat = 9
    static let laneWidth: CGFloat = 144                  // 12 ft
    static let ftFromBaseline: CGFloat = 48 + 180        // 15 ft from backboard face
    static let ftCircleRadius: CGFloat = 72
    static let threeRadius: CGFloat = 237                // 19'9"
    static let centerCircleRadius: CGFloat = 72

    /// 2280 × 1872: the whole drawable floor.
    public static let worldSize = CGSize(width: courtLength + 2 * (margin + worldPadding),
                                         height: courtWidth + 2 * (margin + worldPadding))
    /// The playing surface (inside the boundary lines).
    public static let courtRect = CGRect(x: worldPadding + margin, y: worldPadding + margin,
                                         width: courtLength, height: courtWidth)
    public static var halfCourtLineX: CGFloat { courtRect.midX }

    public struct Paths {
        /// Sidelines and baselines (drawn heavier).
        public let boundary: CGPath
        /// Everything else drawn as a solid line.
        public let lines: CGPath
        /// Inner half of the free-throw circles.
        public let dashed: CGPath
        /// Filled areas: both lanes and the center circle.
        public let paint: CGPath
        /// Both rims.
        public let rims: CGPath
    }

    public static let paths: Paths = makePaths()

    private static func makePaths() -> Paths {
        let lines = CGMutablePath()
        let dashed = CGMutablePath()
        let paint = CGMutablePath()
        let rims = CGMutablePath()
        let c = courtRect
        lines.move(to: CGPoint(x: c.midX, y: c.minY))
        lines.addLine(to: CGPoint(x: c.midX, y: c.maxY))
        let center = circleRect(CGPoint(x: c.midX, y: c.midY), centerCircleRadius)
        lines.addEllipse(in: center)
        paint.addEllipse(in: center)
        for t in [CGAffineTransform(translationX: c.minX, y: c.minY),
                  CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: c.maxX, ty: c.minY)] {
            addEnd(lines: lines, dashed: dashed, paint: paint, rims: rims, t)
        }
        return Paths(boundary: CGPath(rect: c, transform: nil), lines: lines, dashed: dashed, paint: paint, rims: rims)
    }

    /// One basket end in local (u, v) space: u = distance from baseline, v = across court (0...600).
    private static func addEnd(lines: CGMutablePath, dashed: CGMutablePath, paint: CGMutablePath,
                               rims: CGMutablePath, _ t: CGAffineTransform) {
        let p = CGMutablePath()
        let d = CGMutablePath()
        let mid = courtWidth / 2
        let lane = CGRect(x: 0, y: mid - laneWidth / 2, width: ftFromBaseline, height: laneWidth)
        p.addRect(lane)
        paint.addRect(lane, transform: t)
        let ft = CGPoint(x: ftFromBaseline, y: mid)
        p.move(to: CGPoint(x: ft.x, y: ft.y - ftCircleRadius))
        p.addArc(center: ft, radius: ftCircleRadius, startAngle: -.pi / 2, endAngle: .pi / 2, clockwise: false)
        d.move(to: CGPoint(x: ft.x, y: ft.y + ftCircleRadius))
        d.addArc(center: ft, radius: ftCircleRadius, startAngle: .pi / 2, endAngle: 3 * .pi / 2, clockwise: false)
        p.move(to: CGPoint(x: backboardFromBaseline, y: mid - backboardWidth / 2))
        p.addLine(to: CGPoint(x: backboardFromBaseline, y: mid + backboardWidth / 2))
        p.move(to: CGPoint(x: 0, y: mid - threeRadius))
        p.addLine(to: CGPoint(x: basketFromBaseline, y: mid - threeRadius))
        p.addArc(center: CGPoint(x: basketFromBaseline, y: mid), radius: threeRadius,
                 startAngle: -.pi / 2, endAngle: .pi / 2, clockwise: false)
        p.addLine(to: CGPoint(x: 0, y: mid + threeRadius))
        lines.addPath(p, transform: t)
        dashed.addPath(d, transform: t)
        rims.addEllipse(in: circleRect(CGPoint(x: basketFromBaseline, y: mid), rimRadius), transform: t)
    }

    private static func circleRect(_ c: CGPoint, _ r: CGFloat) -> CGRect {
        CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)
    }
}
