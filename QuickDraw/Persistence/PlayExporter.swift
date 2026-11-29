import PencilKit
import QuickDrawCore
import UIKit

/// Shareable PNG of a play: exactly what the coach sees (half or full court, same orientation), always in the
/// light palette on white, about 2048 px on the long edge, with a slim caption bar carrying the play's name.
/// Court lines come from the same `CourtGeometry` paths as the screen, so they can't differ.
enum PlayExporter {
    static let longEdge: CGFloat = 2048

    /// `longEdge`: pixels on the court's long edge (video uses less). Sizes are kept even for video encoders.
    /// `caption`: false leaves off the name bar (previews).
    static func image(canonical: PKDrawing, mode: CourtMode, halfBasketLeft: Bool, name: String?,
                      longEdge: CGFloat = PlayExporter.longEdge, caption showsCaption: Bool = true) -> UIImage {
        let region = CourtSpace.region(for: mode).insetBy(dx: -18, dy: -18)
        // Same orientation as the board: a half court shows basket-up unless the coach turned it.
        let rotated = mode == .half && !halfBasketLeft
        let courtSize = rotated ? CGSize(width: region.height, height: region.width) : region.size
        let scale = longEdge / max(courtSize.width, courtSize.height)
        func even(_ v: CGFloat) -> CGFloat { (v / 2).rounded() * 2 }
        let courtPx = CGSize(width: even(courtSize.width * scale), height: even(courtSize.height * scale))
        let k = longEdge / PlayExporter.longEdge // type and margins scale with the image
        let caption: CGFloat = showsCaption ? even(112 * k) : 0
        let size = CGSize(width: courtPx.width, height: courtPx.height + caption)

        // Player numbers read upright in the picture, whichever way the court was turned when they were drawn.
        let upright = PlayerDigits.reoriented(canonical, turned: rotated) ?? canonical
        var ink: UIImage?
        UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
            ink = upright.image(from: region, scale: scale)
        }
        let theme = BoardTheme.light
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            let cg = ctx.cgContext
            theme.courtSurface.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))

            // Court space → pixels (turned 90° clockwise for a basket-up half court).
            cg.saveGState()
            if rotated {
                cg.translateBy(x: courtPx.width, y: 0)
                cg.rotate(by: .pi / 2)
            }
            cg.scaleBy(x: scale, y: scale)
            cg.translateBy(x: -region.minX, y: -region.minY)
            if mode == .half {
                // Like the board: nothing past the half-court line's outer edge, so the corners are square.
                cg.clip(to: CGRect(x: region.minX, y: region.minY,
                                   width: CourtGeometry.halfCourtLineX + 1.25 / scale - region.minX, height: region.height))
            }
            cg.setStrokeColor(theme.courtLine.cgColor)
            cg.setLineCap(.round)
            let p = CourtGeometry.paths
            for (path, width) in [(p.lines, 2.5), (p.dashed, 2.5), (p.rims, 3.0), (p.boundary, 4.0)] {
                cg.setLineWidth(width / scale)
                cg.setLineDash(phase: 0, lengths: path === p.dashed ? [14 / scale, 11 / scale] : [])
                cg.addPath(path)
                cg.strokePath()
            }
            cg.resetClip()
            ink?.draw(in: region)
            cg.restoreGState()

            // Caption bar: play name left, app name right.
            guard showsCaption else { return }
            let bar = CGRect(x: 0, y: courtPx.height, width: size.width, height: caption)
            UIColor(hex: 0xF2F0E9).setFill()
            ctx.fill(bar)
            UIColor.black.withAlphaComponent(0.08).setFill()
            ctx.fill(CGRect(x: 0, y: bar.minY, width: size.width, height: max(1, 2 * k)))
            let title = (name?.isEmpty == false ? name! : "Quick Draw play") as NSString
            let titleAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 44 * k, weight: .semibold),
                .foregroundColor: UIColor(hex: 0x222420),
            ]
            let brandAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 32 * k, weight: .heavy).withTraits(.traitItalic),
                .foregroundColor: UIColor(hex: 0xD65A30),
            ]
            let brand = "QUICK DRAW" as NSString
            let brandSize = brand.size(withAttributes: brandAttrs)
            let margin: CGFloat = 48 * k
            brand.draw(at: CGPoint(x: size.width - margin - brandSize.width, y: bar.midY - brandSize.height / 2),
                       withAttributes: brandAttrs)
            let titleRect = CGRect(x: margin, y: bar.midY - 28 * k, width: size.width - margin * 3 - brandSize.width, height: 56 * k)
            let style = NSMutableParagraphStyle()
            style.lineBreakMode = .byTruncatingTail
            var attrs = titleAttrs
            attrs[.paragraphStyle] = style
            title.draw(with: titleRect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: attrs, context: nil)
        }
    }
}

private extension UIFont {
    func withTraits(_ traits: UIFontDescriptor.SymbolicTraits) -> UIFont {
        guard let d = fontDescriptor.withSymbolicTraits(traits) else { return self }
        return UIFont(descriptor: d, size: pointSize)
    }
}
