import Foundation
import Testing
@testable import SwiftKeyCore

@Suite struct SchedulePanelSizeTests {
    private let roomy = CGSize(width: 3_000, height: 2_000)

    @Test func standardSizeBeforeAnyDrag() {
        #expect(SchedulePanelSize.size(stored: nil, available: roomy) == CGSize(width: 600, height: 680))
    }

    @Test func storedSizeIsKept() {
        let stored = CGSize(width: 900, height: 700)
        #expect(SchedulePanelSize.size(stored: stored, available: roomy) == stored)
    }

    @Test func clampsToScreenAndMinimum() {
        let small = CGSize(width: 500, height: 300)
        #expect(SchedulePanelSize.size(stored: CGSize(width: 900, height: 900), available: small)
            == CGSize(width: 500, height: 400))
        #expect(SchedulePanelSize.size(stored: CGSize(width: 100, height: 100), available: roomy)
            == CGSize(width: 600, height: 520))
    }

    @Test func minimumNeverExceedsScreen() {
        #expect(SchedulePanelSize.minimumSize(available: roomy) == CGSize(width: 600, height: 520))
        #expect(SchedulePanelSize.minimumSize(available: CGSize(width: 500, height: 450))
            == CGSize(width: 500, height: 450))
    }

    @Test func largerTextWidensOnlyANarrowerPanel() {
        #expect(SchedulePanelSize.size(stored: nil, available: roomy, textScale: 2) == CGSize(width: 1_200, height: 680))
        #expect(SchedulePanelSize.size(stored: CGSize(width: 1_400, height: 700), available: roomy, textScale: 2)
            == CGSize(width: 1_400, height: 700))
        #expect(SchedulePanelSize.size(stored: nil, available: roomy, textScale: 0.8) == CGSize(width: 600, height: 680))
        #expect(SchedulePanelSize.minimumSize(available: roomy, textScale: 1.5) == CGSize(width: 900, height: 520))
        #expect(SchedulePanelSize.size(stored: nil, available: CGSize(width: 1_000, height: 900), textScale: 2).width == 1_000)
    }

    @Test func storedSizeIsRounded() {
        #expect(SchedulePanelSize.stored(from: CGSize(width: 900.4, height: 700.6)) == CGSize(width: 900, height: 701))
    }

    @Test func draggingOnlyTheBottomEdgeAtLargeTextKeepsTheStandardWidth() {
        let stored = SchedulePanelSize.stored(after: CGSize(width: 1_200, height: 800),
                                              before: CGSize(width: 1_200, height: 680), previous: nil)
        #expect(stored == CGSize(width: 600, height: 800))
        let large = CGSize(width: 3_000, height: 2_000)
        #expect(SchedulePanelSize.size(stored: stored, available: large, textScale: 1).width == 600)
        #expect(SchedulePanelSize.size(stored: stored, available: large, textScale: 2).width == 1_200)
    }

    @Test func draggingOnlyTheWidthKeepsThePreviousHeight() {
        let previous = CGSize(width: 700, height: 750)
        #expect(SchedulePanelSize.stored(after: CGSize(width: 900.4, height: 680), before: CGSize(width: 600, height: 680),
                                         previous: previous) == CGSize(width: 900, height: 750))
        #expect(SchedulePanelSize.stored(after: CGSize(width: 900, height: 680), before: CGSize(width: 600, height: 680),
                                         previous: nil) == CGSize(width: 900, height: 680))
    }

    @Test func noChangeKeepsWhatWasStored() {
        let size = CGSize(width: 1_200, height: 680)
        #expect(SchedulePanelSize.stored(after: size, before: size, previous: nil) == nil)
        let previous = CGSize(width: 700, height: 750)
        #expect(SchedulePanelSize.stored(after: size, before: CGSize(width: 1_200.2, height: 679.8), previous: previous) == previous)
    }

    @Test func cornerDragStoresBothSidesRounded() {
        #expect(SchedulePanelSize.stored(after: CGSize(width: 900.4, height: 700.6), before: CGSize(width: 600, height: 680),
                                         previous: CGSize(width: 650, height: 650)) == CGSize(width: 900, height: 701))
    }
}
