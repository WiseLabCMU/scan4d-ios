import XCTest
import SwiftData
import simd
@testable import scan4d_ios

/// The name a linked space starts with (`AdjacentSpaceName`): numbered within its map in the link
/// form ("Lab (link 2)"), and the one-time renaming of the two forms earlier builds wrote: the
/// "Adjacent to ..." chains and the bare numbers ("Lab 2", "2101 (2)").
///
/// A regression here is quiet and lasting: a name is user data, shown on every tile and sent to
/// the server, so a wrong rename (or one that touches a name someone typed) stays wrong.
@MainActor
final class AdjacentSpaceNameTests: XCTestCase {

    private var defaults: UserDefaults!
    private var suiteName = ""

    override func setUp() async throws {
        suiteName = "AdjacentSpaceNameTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suiteName)
    }

    // MARK: - Names

    func testNumbered_saysLinkWhateverTheBaseEndsIn() {
        XCTAssertEqual(AdjacentSpaceName.numbered("Lab", 2), "Lab (link 2)")
        XCTAssertEqual(AdjacentSpaceName.numbered("2101", 2), "2101 (link 2)")
        XCTAssertEqual(AdjacentSpaceName.numbered("agr office v1", 3), "agr office v1 (link 3)")
    }

    func testBareNumbered_isTheFormTheBuildBeforeWrote() {
        XCTAssertEqual(AdjacentSpaceName.bareNumbered("Lab", 2), "Lab 2")
        XCTAssertEqual(AdjacentSpaceName.bareNumbered("2101", 2), "2101 (2)")
        XCTAssertEqual(AdjacentSpaceName.bareNumbered("Room 4", 3), "Room 4 (3)")
    }

    func testNext_startsAtTwoAndSkipsTakenNames() {
        XCTAssertEqual(AdjacentSpaceName.next(base: "Lab", taken: []), "Lab (link 2)")
        XCTAssertEqual(AdjacentSpaceName.next(base: "Lab", taken: ["Lab", "Lab (link 2)", "Lab (link 3)"]),
                       "Lab (link 4)")
        // A gap is filled: the name only has to be free.
        XCTAssertEqual(AdjacentSpaceName.next(base: "Lab", taken: ["Lab (link 2)", "Lab (link 4)"]), "Lab (link 3)")
        // A bare-numbered name doesn't hold the number: it is a different name.
        XCTAssertEqual(AdjacentSpaceName.next(base: "Lab", taken: ["Lab 2"]), "Lab (link 2)")
    }

    func testStrippingLegacyPrefix_removesTheWholeChain() {
        XCTAssertEqual(AdjacentSpaceName.strippingLegacyPrefix("Adjacent to Adjacent to Lab"), "Lab")
        XCTAssertEqual(AdjacentSpaceName.strippingLegacyPrefix("Lab"), "Lab")
        XCTAssertTrue(AdjacentSpaceName.isLegacy("Adjacent to Lab"))
        XCTAssertFalse(AdjacentSpaceName.isLegacy("Lab next to the adjacent room"))
    }

    func testSplitNumber_readsEveryFormTheAppWrote() {
        XCTAssertEqual(AdjacentSpaceName.splitNumber("Lab (link 3)")?.stem, "Lab")
        XCTAssertEqual(AdjacentSpaceName.splitNumber("Lab (link 3)")?.number, 3)
        XCTAssertEqual(AdjacentSpaceName.splitNumber("agr office v1 (link 12)")?.stem, "agr office v1")
        XCTAssertEqual(AdjacentSpaceName.splitNumber("agr office v1 (link 12)")?.number, 12)
        XCTAssertEqual(AdjacentSpaceName.splitNumber("Lab 3")?.stem, "Lab")
        XCTAssertEqual(AdjacentSpaceName.splitNumber("2101 (2)")?.stem, "2101")
        XCTAssertEqual(AdjacentSpaceName.splitNumber("2101 (2)")?.number, 2)
    }

    func testSplitNumber_findsNoNumberInOtherNames() {
        XCTAssertNil(AdjacentSpaceName.splitNumber("2101"), "a name that is only a number is whole")
        XCTAssertNil(AdjacentSpaceName.splitNumber("Living Room"))
        XCTAssertNil(AdjacentSpaceName.splitNumber("Lab (link)"))
        XCTAssertNil(AdjacentSpaceName.splitNumber("Lab (east)"))
        XCTAssertNil(AdjacentSpaceName.splitNumber(" (link 2)"), "nothing before the number")
    }

    func testStrippingNumber_takesEveryFormAndLeavesABareNumber() {
        XCTAssertEqual(AdjacentSpaceName.strippingNumber("Lab (link 3)"), "Lab")
        XCTAssertEqual(AdjacentSpaceName.strippingNumber("Lab 3"), "Lab")
        XCTAssertEqual(AdjacentSpaceName.strippingNumber("2101 (2)"), "2101")
        XCTAssertEqual(AdjacentSpaceName.strippingNumber("2101"), "2101")
        XCTAssertEqual(AdjacentSpaceName.strippingNumber("Living Room"), "Living Room")
    }

    func testBase_dropsANumberOnlyFromASpaceTheAppNamed() {
        // A first space someone named keeps its number: "Room 4" is its name.
        XCTAssertEqual(AdjacentSpaceName.base(ofFirstSpace: "Room 4", madeAdjacent: false), "Room 4")
        // A first space made by a link flow (the map's original was deleted) gives its base back.
        XCTAssertEqual(AdjacentSpaceName.base(ofFirstSpace: "Lab (link 2)", madeAdjacent: true), "Lab")
        XCTAssertEqual(AdjacentSpaceName.base(ofFirstSpace: "Lab 2", madeAdjacent: true), "Lab")
        XCTAssertEqual(AdjacentSpaceName.base(ofFirstSpace: "Adjacent to Lab", madeAdjacent: true), "Lab")
        XCTAssertEqual(AdjacentSpaceName.base(ofFirstSpace: "", madeAdjacent: false), "Space")
    }

    // MARK: - The store

    /// A space with one scan captured `age` seconds after a fixed start, so the map's first
    /// space is whichever the test says it is.
    private func makeSpace(_ name: String, age: TimeInterval, adjacent: Bool = false,
                           in context: ModelContext) -> (location: ScanLocation, scan: CapturedScan) {
        let location = ScanLocation(name: name, scanCase: adjacent ? .linkAdjacent : .rescanSpace)
        let scan = CapturedScan(name: "\(name)-scan", capturedAt: Date(timeIntervalSince1970: 1_000 + age),
                                vertexCount: 0, faceCount: 0)
        context.insert(location)
        context.insert(scan)
        scan.location = location
        return (location, scan)
    }

    private func link(_ source: CapturedScan, _ target: CapturedScan, in context: ModelContext) throws {
        _ = try StitchLinkStore.create(
            sourceScan: source, targetScan: target,
            sourceAnchor: matrix_identity_float4x4, targetAnchor: matrix_identity_float4x4,
            sourceAnchorId: UUID(), targetAnchorId: UUID(),
            sourceCompassHeading: nil, targetCompassHeading: nil,
            linkType: .midSession, in: context)
    }

    func testNewName_numbersFromTheMapsFirstSpace_notFromTheSource() throws {
        let context = try StitchTestSupport.makeInMemoryContext()
        let lab = makeSpace("Lab", age: 0, in: context)
        let second = makeSpace("Lab (link 2)", age: 10, adjacent: true, in: context)
        try link(lab.scan, second.scan, in: context)

        // Linked from "Lab (link 2)": still the Lab map, so the next free number.
        XCTAssertEqual(AdjacentSpaceName.name(forSpaceAdjacentTo: second.location, in: context), "Lab (link 3)")
    }

    func testNewName_isFreeAcrossTheDevice_notJustTheMap() throws {
        let context = try StitchTestSupport.makeInMemoryContext()
        let lab = makeSpace("Lab", age: 0, in: context)
        // Another map that also started at a "Lab" already holds "Lab (link 2)".
        let other = makeSpace("Lab", age: 5, in: context)
        let otherSecond = makeSpace("Lab (link 2)", age: 6, adjacent: true, in: context)
        try link(other.scan, otherSecond.scan, in: context)

        XCTAssertEqual(AdjacentSpaceName.name(forSpaceAdjacentTo: lab.location, in: context), "Lab (link 3)")
    }

    func testNewName_withNoSource_stillGivesAName() throws {
        let context = try StitchTestSupport.makeInMemoryContext()
        XCTAssertEqual(AdjacentSpaceName.name(forSpaceAdjacentTo: nil, in: context), "Space (link 2)")
    }

    func testRenumber_replacesAChainOldestFirst_andLeavesTypedNames() throws {
        let context = try StitchTestSupport.makeInMemoryContext()
        let lab = makeSpace("Lab", age: 0, in: context)
        let first = makeSpace("Adjacent to Lab", age: 10, adjacent: true, in: context)
        let second = makeSpace("Adjacent to Adjacent to Lab", age: 20, adjacent: true, in: context)
        let typed = makeSpace("Kitchen", age: 30, adjacent: true, in: context)
        try link(lab.scan, first.scan, in: context)
        try link(first.scan, second.scan, in: context)
        try link(second.scan, typed.scan, in: context)

        AdjacentSpaceName.renumberLegacyNames(context: context, defaults: defaults)

        XCTAssertEqual(lab.location.name, "Lab")
        XCTAssertEqual(first.location.name, "Lab (link 2)")
        XCTAssertEqual(second.location.name, "Lab (link 3)")
        XCTAssertEqual(typed.location.name, "Kitchen", "a name someone typed is never changed")
        XCTAssertTrue(defaults.bool(forKey: AdjacentSpaceName.renumberedKey))
    }

    func testRenumber_runsOnce() throws {
        let context = try StitchTestSupport.makeInMemoryContext()
        _ = makeSpace("Lab", age: 0, in: context)
        AdjacentSpaceName.renumberLegacyNames(context: context, defaults: defaults)

        // A name in the old form that appears afterwards was typed: the sweep is over.
        let later = makeSpace("Adjacent to the stairs", age: 50, in: context)
        AdjacentSpaceName.renumberLegacyNames(context: context, defaults: defaults)
        XCTAssertEqual(later.location.name, "Adjacent to the stairs")
    }

    func testRenumber_whenTheMapsFirstSpaceIsItselfLegacy() throws {
        let context = try StitchTestSupport.makeInMemoryContext()
        // "Lab" itself was deleted: its two linked spaces are all that is left of the map.
        let first = makeSpace("Adjacent to Lab", age: 10, adjacent: true, in: context)
        let second = makeSpace("Adjacent to Adjacent to Lab", age: 20, adjacent: true, in: context)
        try link(first.scan, second.scan, in: context)

        AdjacentSpaceName.renumberLegacyNames(context: context, defaults: defaults)

        XCTAssertEqual(first.location.name, "Lab (link 2)")
        XCTAssertEqual(second.location.name, "Lab (link 3)")
    }

    func testRenumber_keepsNamesDistinctAcrossMaps() throws {
        let context = try StitchTestSupport.makeInMemoryContext()
        let labA = makeSpace("Lab", age: 0, in: context)
        let nextA = makeSpace("Adjacent to Lab", age: 10, adjacent: true, in: context)
        let labB = makeSpace("Lab", age: 100, in: context)
        let nextB = makeSpace("Adjacent to Lab", age: 110, adjacent: true, in: context)
        try link(labA.scan, nextA.scan, in: context)
        try link(labB.scan, nextB.scan, in: context)

        AdjacentSpaceName.renumberLegacyNames(context: context, defaults: defaults)

        XCTAssertEqual(nextA.location.name, "Lab (link 2)")
        XCTAssertEqual(nextB.location.name, "Lab (link 3)")
    }

    // MARK: - Relabelling bare numbers

    func testRelabel_givesTheLinkFormAndKeepsTheNumber() throws {
        let context = try StitchTestSupport.makeInMemoryContext()
        let office = makeSpace("agr office v1", age: 0, in: context)
        let second = makeSpace("agr office v1 (2)", age: 10, adjacent: true, in: context)
        let third = makeSpace("agr office v1 (3)", age: 20, adjacent: true, in: context)
        let lab = makeSpace("Lab", age: 30, in: context)
        let lab3 = makeSpace("Lab 3", age: 40, adjacent: true, in: context)
        try link(office.scan, second.scan, in: context)
        try link(second.scan, third.scan, in: context)
        try link(lab.scan, lab3.scan, in: context)

        AdjacentSpaceName.relabelBareNumbers(context: context, defaults: defaults)

        XCTAssertEqual(office.location.name, "agr office v1")
        XCTAssertEqual(second.location.name, "agr office v1 (link 2)")
        XCTAssertEqual(third.location.name, "agr office v1 (link 3)")
        XCTAssertEqual(lab.location.name, "Lab")
        XCTAssertEqual(lab3.location.name, "Lab (link 3)", "the number is kept, even with a gap before it")
        XCTAssertTrue(defaults.bool(forKey: AdjacentSpaceName.linkFormKey))
    }

    func testRelabel_leavesNamesTheAppDidNotGive() throws {
        let context = try StitchTestSupport.makeInMemoryContext()
        let lab = makeSpace("Lab", age: 0, in: context)
        // Linked, but numbered after another stem: typed.
        let garage = makeSpace("Garage 2", age: 10, adjacent: true, in: context)
        // The map's form, but a space someone created and named: typed.
        let created = makeSpace("Lab 4", age: 20, in: context)
        // Parentheses the app never put after a base that ends in a letter: typed.
        let paren = makeSpace("Lab (5)", age: 30, adjacent: true, in: context)
        // Already in the link form.
        let done = makeSpace("Lab (link 6)", age: 40, adjacent: true, in: context)
        try link(lab.scan, garage.scan, in: context)
        try link(lab.scan, created.scan, in: context)
        try link(lab.scan, paren.scan, in: context)
        try link(lab.scan, done.scan, in: context)

        AdjacentSpaceName.relabelBareNumbers(context: context, defaults: defaults)

        XCTAssertEqual(garage.location.name, "Garage 2")
        XCTAssertEqual(created.location.name, "Lab 4")
        XCTAssertEqual(paren.location.name, "Lab (5)")
        XCTAssertEqual(done.location.name, "Lab (link 6)")
    }

    func testRelabel_whenTheMapsFirstSpaceIsItselfBareNumbered() throws {
        let context = try StitchTestSupport.makeInMemoryContext()
        // "Lab" itself was deleted: "Lab 2" is now the map's first space.
        let second = makeSpace("Lab 2", age: 10, adjacent: true, in: context)
        let third = makeSpace("Lab 3", age: 20, adjacent: true, in: context)
        try link(second.scan, third.scan, in: context)

        AdjacentSpaceName.relabelBareNumbers(context: context, defaults: defaults)

        XCTAssertEqual(second.location.name, "Lab (link 2)")
        XCTAssertEqual(third.location.name, "Lab (link 3)")
    }

    func testRelabel_takesTheNextFreeNumberWhenItsOwnIsTaken() throws {
        let context = try StitchTestSupport.makeInMemoryContext()
        let lab = makeSpace("Lab", age: 0, in: context)
        let bare = makeSpace("Lab 2", age: 10, adjacent: true, in: context)
        // Someone typed the new form on a space of their own.
        _ = makeSpace("Lab (link 2)", age: 20, in: context)
        try link(lab.scan, bare.scan, in: context)

        AdjacentSpaceName.relabelBareNumbers(context: context, defaults: defaults)

        XCTAssertEqual(bare.location.name, "Lab (link 3)")
    }

    func testRelabel_runsOnce() throws {
        let context = try StitchTestSupport.makeInMemoryContext()
        _ = makeSpace("Lab", age: 0, in: context)
        AdjacentSpaceName.relabelBareNumbers(context: context, defaults: defaults)

        let lab = makeSpace("Lab", age: 50, in: context)
        let later = makeSpace("Lab 2", age: 60, adjacent: true, in: context)
        try link(lab.scan, later.scan, in: context)
        AdjacentSpaceName.relabelBareNumbers(context: context, defaults: defaults)
        XCTAssertEqual(later.location.name, "Lab 2", "a bare number that appears afterwards was typed")
    }

    /// The launch order: bare numbers first, so the number a space already shows stays its own
    /// and a legacy name in the same map takes the next one.
    func testRelabelThenRenumber_keepsTheNumbersSpacesAlreadyShow() throws {
        let context = try StitchTestSupport.makeInMemoryContext()
        let lab = makeSpace("Lab", age: 0, in: context)
        let bare = makeSpace("Lab 2", age: 10, adjacent: true, in: context)
        let legacy = makeSpace("Adjacent to Lab 2", age: 20, adjacent: true, in: context)
        try link(lab.scan, bare.scan, in: context)
        try link(bare.scan, legacy.scan, in: context)

        AdjacentSpaceName.relabelBareNumbers(context: context, defaults: defaults)
        AdjacentSpaceName.renumberLegacyNames(context: context, defaults: defaults)

        XCTAssertEqual(bare.location.name, "Lab (link 2)")
        XCTAssertEqual(legacy.location.name, "Lab (link 3)")
    }
}
