import AppKit
import CoreGraphics

func rgb(_ h: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(red: CGFloat((h >> 16) & 0xFF) / 255, green: CGFloat((h >> 8) & 0xFF) / 255, blue: CGFloat(h & 0xFF) / 255, alpha: a)
}

enum Variant { case light, dark, tinted }

func render(_ v: Variant, to path: String) {
    let S = 1024
    let cs = CGColorSpace(name: CGColorSpace.sRGB)!
    let info = v == .tinted ? CGImageAlphaInfo.premultipliedLast.rawValue : CGImageAlphaInfo.noneSkipLast.rawValue
    let ctx = CGContext(data: nil, width: S, height: S, bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: info)!
    // y-down coordinates
    ctx.translateBy(x: 0, y: CGFloat(S)); ctx.scaleBy(x: 1, y: -1)

    switch v {
    case .light:
        let g = CGGradient(colorsSpace: cs, colors: [rgb(0xF28343), rgb(0xD9521B)] as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(g, start: CGPoint(x: 512, y: 0), end: CGPoint(x: 512, y: 1024), options: [])
    case .dark:
        let g = CGGradient(colorsSpace: cs, colors: [rgb(0x2C2E2C), rgb(0x111211)] as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(g, start: CGPoint(x: 512, y: 0), end: CGPoint(x: 512, y: 1024), options: [])
    case .tinted:
        ctx.clear(CGRect(x: 0, y: 0, width: S, height: S))
    }

    let line: CGColor, ink: CGColor
    switch v {
    case .light: line = rgb(0xFFF8F1); ink = rgb(0x1C1C1A)
    case .dark: line = rgb(0xE3E1DA); ink = rgb(0xF28A4E)
    case .tinted: line = rgb(0xBDBDBD); ink = rgb(0xFFFFFF)
    }

    ctx.setLineCap(.round); ctx.setLineJoin(.round)
    // Court: basket at the top, key, free-throw circle, 3-point line.
    ctx.setStrokeColor(line); ctx.setLineWidth(30)
    let basket = CGPoint(x: 512, y: 242)   // 5.25 ft from the baseline (17.5 px/ft)
    ctx.move(to: CGPoint(x: 447, y: 206)); ctx.addLine(to: CGPoint(x: 577, y: 206))             // backboard
    ctx.strokePath()
    ctx.addEllipse(in: CGRect(x: basket.x - 24, y: basket.y + 4 - 24, width: 48, height: 48))   // rim, clear of the board
    ctx.strokePath()
    ctx.addRect(CGRect(x: 407, y: 150, width: 210, height: 332))   // 12 ft wide, 19 ft deep                              // lane
    ctx.strokePath()
    ctx.addArc(center: CGPoint(x: 512, y: 482), radius: 105, startAngle: 0, endAngle: .pi, clockwise: false) // FT circle (lower half)
    ctx.strokePath()
    let r: CGFloat = 345
    ctx.move(to: CGPoint(x: basket.x - r, y: 150))
    ctx.addLine(to: CGPoint(x: basket.x - r, y: basket.y))
    ctx.addArc(center: basket, radius: r, startAngle: .pi, endAngle: 0, clockwise: true)    // y-down: sweeps below
    ctx.addLine(to: CGPoint(x: basket.x + r, y: 150))
    ctx.strokePath()

    // The play: an O cutting to the rim on a curved arrow, an X guarding.
    ctx.setStrokeColor(ink); ctx.setLineWidth(42)
    let o = CGPoint(x: 268, y: 812)
    ctx.addEllipse(in: CGRect(x: o.x - 62, y: o.y - 62, width: 124, height: 124))
    ctx.strokePath()
    // Leaves the O's rim along the curve's own direction, so there's no kink.
    let start = CGPoint(x: o.x + 62 * cos(-.pi / 3), y: o.y + 62 * sin(-.pi / 3))
    let c1 = CGPoint(x: start.x + 60, y: start.y - 104)
    let c2 = CGPoint(x: 392, y: 470)
    let tip = CGPoint(x: 478, y: 366)
    let dx = tip.x - c2.x, dy = tip.y - c2.y, len = (dx * dx + dy * dy).squareRoot()
    let ux = dx / len, uy = dy / len
    let headLen: CGFloat = 118, headHalf: CGFloat = 62
    let base = CGPoint(x: tip.x - ux * headLen, y: tip.y - uy * headLen)
    ctx.move(to: start)
    ctx.addCurve(to: base, control1: c1, control2: CGPoint(x: c2.x, y: c2.y + 20))
    ctx.strokePath()
    // Solid head.
    ctx.setFillColor(ink)
    ctx.move(to: CGPoint(x: tip.x + ux * 8, y: tip.y + uy * 8))
    ctx.addLine(to: CGPoint(x: base.x - uy * headHalf, y: base.y + ux * headHalf))
    ctx.addLine(to: CGPoint(x: base.x + uy * headHalf, y: base.y - ux * headHalf))
    ctx.closePath()
    ctx.fillPath()
    let x = CGPoint(x: 756, y: 760), h: CGFloat = 54
    ctx.move(to: CGPoint(x: x.x - h, y: x.y - h)); ctx.addLine(to: CGPoint(x: x.x + h, y: x.y + h))
    ctx.move(to: CGPoint(x: x.x + h, y: x.y - h)); ctx.addLine(to: CGPoint(x: x.x - h, y: x.y + h))
    ctx.strokePath()

    let img = ctx.makeImage()!
    let rep = NSBitmapImageRep(cgImage: img)
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
}

render(.light, to: "AppIcon.png")
render(.dark, to: "AppIcon-Dark.png")
render(.tinted, to: "AppIcon-Tinted.png")
print("ok")
