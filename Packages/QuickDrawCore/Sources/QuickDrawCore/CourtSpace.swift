import CoreGraphics

public enum CourtMode: String, CaseIterable, Identifiable, Sendable {
    case half, full
    public var id: String { rawValue }
}

/// How a court-space region is placed on screen.
public struct CourtLayout: Equatable, Sendable {
    /// The part of court space that is visible.
    public let region: CGRect
    /// True when the board is turned 90° clockwise (left basket → top).
    public let rotated: Bool
    /// Screen points per court unit.
    public let fit: CGFloat

    public init(region: CGRect, rotated: Bool, fit: CGFloat) {
        self.region = region
        self.rotated = rotated
        self.fit = fit
    }

    /// On-screen size of the board before rotation.
    public var boardSize: CGSize { CGSize(width: region.width * fit, height: region.height * fit) }
}

public enum CourtSpace {
    /// Breathing room fitted around the court lines, in court units (inches): just enough that the boundary
    /// line never touches the screen edge. The drawable floor still runs to every edge of the screen.
    public static let fitMargin: CGFloat = 6

    /// The part of court space that is fitted to the screen.
    /// - Full: the court plus `fitMargin`.
    /// - Half: the left end, out to just past the half-court line.
    public static func region(for mode: CourtMode) -> CGRect {
        let m = fitMargin
        let full = CourtGeometry.courtRect.insetBy(dx: -m, dy: -m)
        switch mode {
        case .full:
            return full
        case .half:
            return CGRect(x: full.minX, y: full.minY, width: m + CourtGeometry.courtLength / 2 + m, height: full.height)
        }
    }

    /// - Half court keeps one fixed orientation (it never flips under the coach): basket at the top by default,
    ///   or basket on the left (`halfBasketLeft`) on a foldable phone, so unfolding reveals the other half.
    /// - Full court turns to whichever orientation is bigger, with 5% hysteresis, unless `fullRotated` decides
    ///   (an open foldable: the half-court line always lies along the hinge).
    public static func layout(mode: CourtMode, available: CGSize, previouslyRotated: Bool,
                              halfBasketLeft: Bool = false, fullRotated: Bool? = nil) -> CourtLayout {
        let region = region(for: mode)
        guard available.width > 0, available.height > 0 else {
            return CourtLayout(region: region, rotated: mode == .half && !halfBasketLeft, fit: 0)
        }
        let fitCanonical = min(available.width / region.width, available.height / region.height)
        let fitRotated = min(available.width / region.height, available.height / region.width)
        let rotated: Bool
        switch mode {
        case .half:
            rotated = !halfBasketLeft
        case .full:
            if let fullRotated { rotated = fullRotated; break }
            rotated = previouslyRotated ? !(fitCanonical > fitRotated * 1.05) : fitRotated > fitCanonical * 1.05
        }
        return CourtLayout(region: region, rotated: rotated, fit: rotated ? fitRotated : fitCanonical)
    }

    /// "Expanded" = a big canvas: iPad, or an unfolded iPhone Duo. Decided by size only, never by device model.
    public static let expandedMinDimension: CGFloat = 600

    public static func isExpanded(_ size: CGSize) -> Bool {
        min(size.width, size.height) >= expandedMinDimension
    }
}

public enum ToolLayout: Equatable, Sendable {
    /// Narrow and tall (iPhone portrait, folded Duo): compact bars top and bottom.
    case compact
    /// Wide and short (iPhone landscape): vertical rails on the sides.
    case sideRails
    /// Large (iPad, unfolded Duo): expanded bottom bar with every tool inline.
    case expanded

    public init(container size: CGSize) {
        if CourtSpace.isExpanded(size) {
            self = .expanded
        } else if size.width > size.height {
            self = .sideRails
        } else {
            self = .compact
        }
    }
}

extension CourtSpace {
    /// Large screens (iPad, unfolded Duo) always show the full court; compact screens show the coach's pick.
    public static func court(expanded: Bool, compactChoice: CourtMode) -> CourtMode {
        expanded ? .full : compactChoice
    }
}
