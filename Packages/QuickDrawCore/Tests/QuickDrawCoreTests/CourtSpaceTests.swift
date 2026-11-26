import CoreGraphics
import Testing
@testable import QuickDrawCore

@Suite struct CourtSpaceTests {
    @Test func courtSitsInTheMiddleOfADrawableFloor() {
        #expect(CourtGeometry.worldSize == CGSize(width: 2280, height: 1872))
        #expect(CourtGeometry.courtRect == CGRect(x: 636, y: 636, width: 1008, height: 600))
        let lines = CourtGeometry.paths.lines.boundingBoxOfPath.union(CourtGeometry.paths.boundary.boundingBoxOfPath)
        #expect(abs(lines.minX - 636) < 0.5 && abs(lines.maxX - 1644) < 0.5)
        #expect(abs(lines.minY - 636) < 0.5 && abs(lines.maxY - 1236) < 0.5)
    }

    @Test func regionsAreCourtPlusMargin() {
        #expect(CourtSpace.region(for: .full) == CGRect(x: 630, y: 630, width: 1020, height: 612))
        #expect(CourtSpace.region(for: .half) == CGRect(x: 630, y: 630, width: 516, height: 612))
    }

    @Test(arguments: [CGSize(width: 386, height: 620), CGSize(width: 800, height: 330), CGSize(width: 818, height: 954)])
    func halfCourtAlwaysBasketAtTop(available: CGSize) {
        let l = CourtSpace.layout(mode: .half, available: available, previouslyRotated: false)
        #expect(l.rotated)
        // Rotated board (672 wide × 576 tall on screen) fits.
        #expect(l.boardSize.height <= available.width + 0.001)
        #expect(l.boardSize.width <= available.height + 0.001)
    }

    @Test func foldablePhoneHalfCourtHasBasketOnTheLeft() {
        // Folded Duo, full width under the status strip: the half court keeps its unfolded orientation.
        let l = CourtSpace.layout(mode: .half, available: CGSize(width: 454, height: 600), previouslyRotated: false,
                                  halfBasketLeft: true)
        #expect(!l.rotated)
        #expect(abs(l.fit - 454.0 / 516.0) < 0.001)
    }

    @Test func fullCourtTurnsToFitPhonePortraitButNotLandscape() {
        let portrait = CourtSpace.layout(mode: .full, available: CGSize(width: 386, height: 620), previouslyRotated: false)
        #expect(portrait.rotated)
        #expect(abs(portrait.fit - 0.608) < 0.001)
        let landscape = CourtSpace.layout(mode: .full, available: CGSize(width: 800, height: 330), previouslyRotated: true)
        #expect(!landscape.rotated)
    }

    @Test func fullCourtHysteresisAvoidsFlipFlop() {
        // Container where rotated is only ~3% better (0.667 vs 0.648): keep whatever we had.
        let size = CGSize(width: 700, height: 720)
        let fromCanonical = CourtSpace.layout(mode: .full, available: size, previouslyRotated: false)
        let fromRotated = CourtSpace.layout(mode: .full, available: size, previouslyRotated: true)
        #expect(fromCanonical.rotated == false)
        #expect(fromRotated.rotated == true)
    }

    @Test func toolbarPlacementBySizeOnly() {
        #expect(ToolLayout(container: CGSize(width: 402, height: 874)) == .compact)   // iPhone portrait / folded Duo
        #expect(ToolLayout(container: CGSize(width: 874, height: 402)) == .sideRails) // iPhone landscape
        #expect(ToolLayout(container: CGSize(width: 834, height: 1210)) == .expanded) // iPad
        #expect(ToolLayout(container: CGSize(width: 760, height: 690)) == .expanded)  // unfolded, near-square
    }
}

@Suite struct CourtChoiceTests {
    @Test func largeScreensAlwaysShowFullCourt() {
        #expect(CourtSpace.court(expanded: true, compactChoice: .half) == .full)
        #expect(CourtSpace.court(expanded: true, compactChoice: .full) == .full)
    }

    @Test func compactScreensShowTheCoachsPick() {
        #expect(CourtSpace.court(expanded: false, compactChoice: .half) == .half)
        #expect(CourtSpace.court(expanded: false, compactChoice: .full) == .full)
    }

    @Test func iPadAndUnfoldedDuoAreLarge() {
        #expect(CourtSpace.isExpanded(CGSize(width: 834, height: 1210)))  // iPad portrait
        #expect(CourtSpace.isExpanded(CGSize(width: 951, height: 669)))   // unfolded Duo
        #expect(!CourtSpace.isExpanded(CGSize(width: 466, height: 678)))  // folded Duo
        #expect(!CourtSpace.isExpanded(CGSize(width: 874, height: 402)))  // iPhone landscape
    }
}
