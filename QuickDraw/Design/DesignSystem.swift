import SwiftUI
import UIKit

/// Appearance choice: follow the iPhone (default), or always Chalk (light) / Carbon (dark).
enum AppearanceSetting: String, CaseIterable, Identifiable {
    case system, chalk, carbon
    static let storageKey = "appearance"

    var id: String { rawValue }
    var label: String {
        switch self {
        case .system: "Match iPhone"
        case .chalk: "Chalk"
        case .carbon: "Carbon"
        }
    }
    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .chalk: .light
        case .carbon: .dark
        }
    }
}

/// The court's look. Classic follows Appearance; Hardwood is a light, painted broadcast floor; Chalkboard is a
/// dark slate board with chalk lines (each sets the app's light/dark to match its ink).
enum CourtStyle: String, CaseIterable, Identifiable {
    case classic, hardwood, chalkboard
    static let storageKey = "courtStyle"

    var id: String { rawValue }
    var label: String {
        switch self {
        case .classic: "Classic"
        case .hardwood: "Hardwood"
        case .chalkboard: "Chalkboard"
        }
    }
    var systemImage: String {
        switch self {
        case .classic: "rectangle"
        case .hardwood: "square.split.2x1.fill"
        case .chalkboard: "rectangle.fill"
        }
    }
    /// Forced light/dark (nil: follow Appearance).
    var colorScheme: ColorScheme? {
        switch self {
        case .classic: nil
        case .hardwood: .light
        case .chalkboard: .dark
        }
    }
}

/// Colors and line weight for drawing a court in a given style and appearance.
struct CourtPalette {
    /// The whole screen (out of bounds).
    let floor: UIColor
    /// Inside the boundary.
    let court: UIColor
    /// Keys and center circle; nil = unpainted.
    let paint: UIColor?
    let line: UIColor
    /// Multiplier on the standard line widths.
    let weight: CGFloat

    init(style: CourtStyle, theme: BoardTheme) {
        switch style {
        case .classic:
            floor = theme.courtSurface; court = theme.courtSurface; paint = nil; line = theme.courtLine; weight = 1
        case .hardwood:
            floor = UIColor(hex: 0xB08053); court = UIColor(hex: 0xE2BC8B)
            // Paint is a darker stain of the same wood, so orange, black and blue ink all stay readable on it.
            paint = UIColor(hex: 0xC4925C); line = .white; weight = 1.6
        case .chalkboard:
            floor = UIColor(hex: 0x18201D); court = UIColor(hex: 0x1D2622)
            paint = UIColor.white.withAlphaComponent(0.035); line = UIColor(hex: 0xE9E7DF); weight = 1.25
        }
    }
}

/// Quick Draw design tokens — "The Modern Clipboard".
/// Chalk = light appearance (premium whiteboard), Carbon = dark (matte-black tactical board).
enum QD {
    enum Palette {
        static let background = dynamic(chalk: 0xFFFFFF, carbon: 0x090A0A) // the screen is the whiteboard
        static let clipboard = dynamic(chalk: 0xE5E1D8, carbon: 0x252624)
        static let elevated = dynamic(chalk: 0xFAF9F6, carbon: 0x353633)
        static let textPrimary = dynamic(chalk: 0x222420, carbon: 0xF5F4EE)
        static let textSecondary = dynamic(chalk: 0x85837D, carbon: 0xA3A39D)
        static let accent = dynamic(chalk: 0xD65A30, carbon: 0xE78150)
        static let hairline = dynamic(chalk: 0x222420, carbon: 0xF5F4EE, alpha: 0.1)
        static let courtSurface = dynamic(chalk: 0xFFFFFF, carbon: 0x090A0A)
        static let courtMarkings = dynamic(chalk: 0x252525, carbon: 0xEAE9E3)

        static func dynamic(chalk: UInt32, carbon: UInt32, alpha: CGFloat = 1) -> UIColor {
            UIColor { traits in
                UIColor(hex: traits.userInterfaceStyle == .dark ? carbon : chalk).withAlphaComponent(alpha)
            }
        }
    }

    static let background = Color(uiColor: Palette.background)
    static let clipboard = Color(uiColor: Palette.clipboard)
    static let elevated = Color(uiColor: Palette.elevated)
    static let textPrimary = Color(uiColor: Palette.textPrimary)
    static let textSecondary = Color(uiColor: Palette.textSecondary)
    static let accent = Color(uiColor: Palette.accent)
    static let hairline = Color(uiColor: Palette.hairline)

    enum Metrics {
        static let compactControl: CGFloat = 44 // minimum touch target
        static let regularControl: CGFloat = 44
    }

    /// Motion timings (seconds). Frequent interactions stay short.
    enum Motion {
        static let press = 0.1
        static let select = 0.22
        static let toggle = 0.2
        static let toolbar = 0.28
        static let appearance = 0.32

        static func spring(_ duration: Double, reduceMotion: Bool) -> Animation? {
            reduceMotion ? nil : .spring(duration: duration, bounce: 0.25)
        }
    }

    enum Typeface {
        static let wordmark = Font.system(size: 19, weight: .heavy).width(.condensed).italic()
        static let control = Font.system(size: 14, weight: .semibold)
        static let badge = Font.system(size: 13, weight: .semibold)
    }
}

/// Press feedback for every control: a quick dip. Skipped when Reduce Motion is on.
struct PressableStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.9 : 1)
            .opacity(configuration.isPressed ? 0.8 : 1)
            .animation(reduceMotion ? nil : .spring(duration: QD.Motion.press, bounce: 0.3), value: configuration.isPressed)
    }
}
