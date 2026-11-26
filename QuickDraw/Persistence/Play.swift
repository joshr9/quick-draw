import Foundation
import PencilKit
import QuickDrawCore
import SwiftData
import UIKit

/// A saved play. Every property has a default and nothing is `.unique`, so CloudKit sync can be switched on
/// later without a migration.
@Model
final class Play {
    var id: UUID = UUID()
    var name: String = ""
    var courtTypeRaw: String = CourtMode.half.rawValue
    var courtSpecID: String = "nfhs-v1"
    var createdAt: Date = Date()
    var modifiedAt: Date = Date()
    /// `PKDrawing.dataRepresentation()`: full-court space, light palette, fully editable.
    @Attribute(.externalStorage) var drawingData: Data = Data()
    @Attribute(.externalStorage) var thumbnailPNG: Data? = nil
    var schemaVersion: Int = 1

    init(name: String, courtType: CourtMode, drawingData: Data, thumbnailPNG: Data?) {
        self.name = name
        self.courtTypeRaw = courtType.rawValue
        self.drawingData = drawingData
        self.thumbnailPNG = thumbnailPNG
    }

    var courtType: CourtMode { CourtMode(rawValue: courtTypeRaw) ?? .half }
    var drawing: PKDrawing { (try? PKDrawing(data: drawingData)) ?? PKDrawing() }
}

/// A small picture of a play: the full court and its ink, in either appearance. Always regenerable from the
/// drawing; the stored PNG is the light version.
enum PlayThumbnail {
    static func png(for drawing: PKDrawing, width: CGFloat = 480) -> Data? {
        image(for: drawing, theme: .light, width: width).pngData()
    }

    static func image(for canonical: PKDrawing, theme: BoardTheme, width: CGFloat = 480) -> UIImage {
        let region = CourtSpace.region(for: .full).insetBy(dx: -24, dy: -24)
        let scale = width / region.width
        let size = CGSize(width: width, height: (region.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        let drawing = BoardTheme.light.remap(canonical, to: theme)
        var ink: UIImage?
        // PencilKit stays in light traits; the dark palette is our own remap.
        UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
            ink = drawing.image(from: region, scale: scale * format.scale)
        }
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            theme.courtSurface.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            let cg = ctx.cgContext
            cg.saveGState()
            cg.scaleBy(x: scale, y: scale)
            cg.translateBy(x: -region.minX, y: -region.minY)
            cg.setStrokeColor(theme.courtLine.cgColor)
            cg.setLineWidth(1 / scale)
            let p = CourtGeometry.paths
            for path in [p.lines, p.boundary, p.dashed, p.rims] {
                cg.addPath(path)
                cg.strokePath()
            }
            cg.restoreGState()
            ink?.draw(in: CGRect(origin: .zero, size: size))
        }
    }

    /// Thumbnails for the playbook, cached per play, edit and appearance.
    private static let cache = NSCache<NSString, UIImage>()

    static func cached(for play: Play, theme: BoardTheme) -> UIImage {
        let key = "\(play.id)-\(play.modifiedAt.timeIntervalSince1970)-\(theme)" as NSString
        if let hit = cache.object(forKey: key) { return hit }
        let image: UIImage
        if theme == .light, let data = play.thumbnailPNG, let stored = UIImage(data: data) {
            image = stored
        } else {
            image = Self.image(for: play.drawing, theme: theme)
        }
        cache.setObject(image, forKey: key)
        return image
    }
}
