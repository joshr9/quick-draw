import PencilKit
import SwiftUI
import UIKit

/// Ink slots, in tray order. Orange is the brand ink (the reference mockup's hero color).
enum InkColor: String, CaseIterable, Identifiable {
    case orange, black, blue
    var id: String { rawValue }
    var accessibilityName: String {
        switch self {
        case .orange: "Orange"
        case .black: "Black"
        case .blue: "Blue"
        }
    }
}

enum PenWidth: Double, CaseIterable, Identifiable {
    case thin = 4, medium = 7, thick = 11 // court units
    var id: Double { rawValue }
    var label: String {
        switch self {
        case .thin: "Thin"
        case .medium: "Medium"
        case .thick: "Thick"
        }
    }
    /// Dot size for toolbar icons.
    var dot: CGFloat {
        switch self {
        case .thin: 5
        case .medium: 9
        case .thick: 13
        }
    }
}

/// Board colors for the two appearances.
/// - Chalk (light): white court, charcoal markings, dark ink.
/// - Carbon (dark): near-black court, chalk-white markings, light ink.
///
/// PencilKit is locked to light mode (its own dark-mode inversion darkens colored ink, verified in the
/// spike), so ink colors are swapped by us. Drawings are stored in the Chalk palette; `remap` converts
/// between palettes by color slot, so switching appearance never changes the saved drawing.
enum BoardTheme: Equatable {
    case light, dark

    init(_ scheme: ColorScheme) { self = scheme == .dark ? .dark : .light }

    var traits: UITraitCollection { UITraitCollection(userInterfaceStyle: self == .dark ? .dark : .light) }
    private func resolve(_ c: UIColor) -> UIColor { c.resolvedColor(with: traits) }

    var chrome: UIColor { resolve(QD.Palette.background) }
    var clipboard: UIColor { resolve(QD.Palette.clipboard) }
    var hairline: UIColor { resolve(QD.Palette.hairline) }
    var courtSurface: UIColor { resolve(QD.Palette.courtSurface) }
    var courtLine: UIColor { resolve(QD.Palette.courtMarkings) }

    func color(for ink: InkColor) -> UIColor {
        switch (self, ink) {
        case (.light, .orange): UIColor(hex: 0xE2581F)
        case (.light, .black): UIColor(hex: 0x171717)
        case (.light, .blue): UIColor(hex: 0x2F62C9)
        case (.dark, .orange): UIColor(hex: 0xF28A4E)
        case (.dark, .black): UIColor(hex: 0xF2F0E9)
        case (.dark, .blue): UIColor(hex: 0x80A9EA)
        }
    }

    /// Re-colors palette strokes from this theme's palette to `target`'s. Other colors are left alone.
    func remap(_ drawing: PKDrawing, to target: BoardTheme) -> PKDrawing {
        guard self != target else { return drawing }
        var out = drawing
        out.strokes = drawing.strokes.map { stroke in
            guard let slot = InkColor.allCases.first(where: { color(for: $0).isClose(to: stroke.ink.color) }) else {
                return stroke
            }
            var s = stroke
            s.ink = PKInk(stroke.ink.inkType, color: target.color(for: slot))
            return s
        }
        return out
    }
}

extension UIColor {
    convenience init(hex: UInt32) {
        self.init(red: CGFloat((hex >> 16) & 0xFF) / 255,
                  green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }

    func isClose(to other: UIColor, tolerance: CGFloat = 0.03) -> Bool {
        var (r1, g1, b1, a1): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
        var (r2, g2, b2, a2): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
        guard getRed(&r1, green: &g1, blue: &b1, alpha: &a1),
              other.getRed(&r2, green: &g2, blue: &b2, alpha: &a2) else { return false }
        return abs(r1 - r2) < tolerance && abs(g1 - g2) < tolerance && abs(b1 - b2) < tolerance
    }

    /// Mixes toward white (positive) or black (negative) for subtle material lighting.
    func lit(_ amount: CGFloat) -> UIColor {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        getRed(&r, green: &g, blue: &b, alpha: &a)
        let t: CGFloat = amount > 0 ? 1 : 0, k = abs(amount)
        return UIColor(red: r + (t - r) * k, green: g + (t - g) * k, blue: b + (t - b) * k, alpha: a)
    }
}
