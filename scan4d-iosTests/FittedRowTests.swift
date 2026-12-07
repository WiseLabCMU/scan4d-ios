import XCTest
@testable import scan4d_ios

/// `FittedRow.fit`: what a row of buttons gives up, and in which order, when it is too narrow
/// for its words. The order is the app's rule (spacing, then equal widths, then text size); a
/// regression here brings back words broken across lines ("Proces-s") on small phones.
final class FittedRowTests: XCTestCase {

    /// The Scans tab's edit bar: trash, Sync, Share, Process, Color (each with its padding).
    private let editBar: [CGFloat] = [44, 57, 65, 82, 63]

    private func total(_ fit: FittedRow.Fit) -> CGFloat {
        fit.widths.reduce(0, +) + fit.spacing * CGFloat(fit.widths.count - 1)
    }

    func testRoomyRow_isEqualWidthsAtTheSpacingAskedFor() {
        // An iPad: every button far wider than its words.
        let fit = FittedRow.fit(ideal: editBar, available: 780, spacing: 20, minSpacing: 8)
        XCTAssertEqual(fit.spacing, 20)
        XCTAssertEqual(Set(fit.widths).count, 1, "all the same width")
        XCTAssertEqual(total(fit), 780, accuracy: 0.001)
    }

    func testTighterRow_givesUpSpacingFirst_andStaysEqual() {
        // Equal shares at 20 pt spacing would be 78 pt, under the 82 the widest word needs.
        let fit = FittedRow.fit(ideal: editBar, available: 470, spacing: 20, minSpacing: 8)
        XCTAssertLessThan(fit.spacing, 20)
        XCTAssertGreaterThanOrEqual(fit.spacing, 8)
        XCTAssertEqual(Set(fit.widths.map { ($0 * 1000).rounded() }).count, 1, "still equal widths")
        XCTAssertGreaterThanOrEqual(fit.widths[3], 82 - 0.001, "the widest word still fits")
        XCTAssertEqual(total(fit), 470, accuracy: 0.001)
    }

    func testNarrowRow_goesUnequal_soEveryWordStillFits() {
        // An iPhone SE (343 pt bar): five equal buttons cannot hold "Process", but the words fit
        // when the trash icon and the short words lend their room.
        let fit = FittedRow.fit(ideal: editBar, available: 343, spacing: 20, minSpacing: 8)
        XCTAssertEqual(fit.spacing, 8)
        for (width, need) in zip(fit.widths, editBar) {
            XCTAssertGreaterThanOrEqual(width, need, "no label has to shrink")
        }
        XCTAssertGreaterThan(fit.widths[3], fit.widths[0], "the long word gets the wider button")
        XCTAssertEqual(total(fit), 343, accuracy: 0.001)
    }

    func testTooNarrowForTheWords_everyButtonGivesUpTheSameShare() {
        let fit = FittedRow.fit(ideal: editBar, available: 250, spacing: 20, minSpacing: 8)
        XCTAssertEqual(fit.spacing, 8)
        let factors = zip(fit.widths, editBar).map { $0 / $1 }
        for factor in factors {
            XCTAssertEqual(factor, factors[0], accuracy: 0.0001)
            XCTAssertLessThan(factor, 1)
        }
        XCTAssertEqual(total(fit), 250, accuracy: 0.001)
    }

    func testFit_neverHandsOutANegativeWidth() {
        let fit = FittedRow.fit(ideal: editBar, available: 10, spacing: 20, minSpacing: 8)
        XCTAssertTrue(fit.widths.allSatisfy { $0 >= 0 })
    }

    func testOneButton_takesTheWholeRow_andNoButtons_isEmpty() {
        XCTAssertEqual(FittedRow.fit(ideal: [80], available: 300, spacing: 20, minSpacing: 8).widths, [300])
        XCTAssertEqual(FittedRow.fit(ideal: [], available: 300, spacing: 20, minSpacing: 8).widths, [])
    }

    func testTheBoundary_whereEqualWidthsStopFitting() {
        // Exactly enough for five buttons of the widest word at the least spacing: still equal.
        let exact: CGFloat = 82 * 5 + 8 * 4
        let equal = FittedRow.fit(ideal: editBar, available: exact, spacing: 20, minSpacing: 8)
        XCTAssertEqual(Set(equal.widths.map { ($0 * 1000).rounded() }).count, 1)
        XCTAssertEqual(equal.spacing, 8, accuracy: 0.001)
        // One point less: unequal.
        let under = FittedRow.fit(ideal: editBar, available: exact - 1, spacing: 20, minSpacing: 8)
        XCTAssertGreaterThan(Set(under.widths.map { ($0 * 1000).rounded() }).count, 1)
    }
}
