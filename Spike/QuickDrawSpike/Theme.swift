import SwiftUI
import UIKit
import PencilKit

enum AppearanceSetting: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var label: String {
        switch self {
        case .system: "System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }
    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

enum InkColor: String, CaseIterable, Identifiable {
    case black, blue, red
    var id: String { rawValue }
}

/// The board is themed by us, not by PencilKit. PencilKit is always locked to
/// light mode (otherwise it auto-inverts ink), and we swap palette colors instead.
/// Drawings are stored in the canonical (.light) palette.
enum BoardTheme: Equatable {
    case light, dark

    var boardBackground: UIColor { self == .light ? .white : UIColor(hex: 0x18181B) }
    var courtLine: UIColor { self == .light ? UIColor(hex: 0x303030) : UIColor(hex: 0x9CA3AF) }
    var surround: UIColor { self == .light ? UIColor(hex: 0xF5F5F7) : .black }

    func color(for ink: InkColor) -> UIColor {
        switch (self, ink) {
        case (.light, .black): UIColor(hex: 0x171717)
        case (.light, .blue): UIColor(hex: 0x2563EB)
        case (.light, .red): UIColor(hex: 0xEF4444)
        case (.dark, .black): UIColor(hex: 0xF4F4F5)  // "black" marker reads as white chalk
        case (.dark, .blue): UIColor(hex: 0x60A5FA)
        case (.dark, .red): UIColor(hex: 0xF87171)
        }
    }

    /// Re-colors palette strokes from this theme's palette to `target`'s. Non-palette colors are left alone.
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
}
