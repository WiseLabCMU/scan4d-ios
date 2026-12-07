import XCTest
import SwiftData
import simd
@testable import scan4d_ios

/// The name a linked space starts with (`AdjacentSpaceName`): numbered within its map, and the
/// one-time renumbering of the "Adjacent to ..." chains earlier builds wrote.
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

    func testNumbered_putsADigitEndingBaseInParentheses() {
        XCTAssertEqual(AdjacentSpaceName.numbered("Lab", 2), "Lab 2")
        XCTAssertEqual(AdjacentSpaceName.numbered("2101", 2), "2101 (2)")
        XCTAssertEqual(AdjacentSpaceName.numbered("Room 4", 3), "Room 4 (3)")
    }

    func testNext_startsAtTwoAndSkipsTakenNames() {
        XCTAssertEqual(AdjacentSpaceName.next(base: "Lab", taken: []), "Lab 2")
        XCTAssertEqual(AdjacentSpaceName.next(base: "Lab", taken: ["Lab", "Lab 2", "Lab 3"]), "Lab 4")
        // A gap is filled: the name only has to be free.
        XCTAssertEqual(AdjacentSpaceName.next(base: "Lab", taken: ["Lab 2", "Lab 4"]), "Lab 3")
    }

    func testStrippingLegacyPrefix_removesTheWholeChain() {
        XCTAssertEqual(AdjacentSpaceName.strippingLegacyPrefix("Adjacent to Adjacent to Lab"), "Lab")
        XCTAssertEqual(AdjacentSpaceName.strippingLegacyPrefix("Lab"), "Lab")
        XCTAssertTrue(AdjacentSpaceName.isLegacy("Adjacent to Lab"))
        XCTAssertFalse(AdjacentSpaceName.isLegacy("Lab next to the adjacent room"))
    }

    func testStrippingNumber_takesEitherFormAndLeavesABareNumber() {
        XCTAssertEqual(AdjacentSpaceName.strippingNumber("Lab 3"), "Lab")
        XCTAssertEqual(AdjacentSpaceName.strippingNumber("2101 (2)"), "2101")
        XCTAssertEqual(AdjacentSpaceName.strippingNumber("2101"), "2101")
        XCTAssertEqual(AdjacentSpaceName.strippingNumber("Living Room"), "Living Room")
    }

    func testBase_dropsANumberOnlyFromASpaceTheAppNamed() {
        // A first space someone named keeps its number: "Room 4" is its name.
        XCTAssertEqual(AdjacentSpaceName.base(ofFirstSpace: "Room 4", madeAdjacent: false), "Room 4")
        // A first space made by a link flow (the map's original was deleted) gives its base back.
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
        let second = makeSpace("Lab 2", age: 10, adjacent: true, in: context)
        try link(lab.scan, second.scan, in: context)

        // Linked from "Lab 2": still the Lab map, so the next free number, not "Lab 2 2".
        XCTAssertEqual(AdjacentSpaceName.name(forSpaceAdjacentTo: second.location, in: context), "Lab 3")
    }

    func testNewName_isFreeAcrossTheDevice_notJustTheMap() throws {
        let context = try StitchTestSupport.makeInMemoryContext()
        let lab = makeSpace("Lab", age: 0, in: context)
        // Another map that also started at a "Lab" already holds "Lab 2".
        let other = makeSpace("Lab", age: 5, in: context)
        let otherSecond = makeSpace("Lab 2", age: 6, adjacent: true, in: context)
        try link(other.scan, otherSecond.scan, in: context)

        XCTAssertEqual(AdjacentSpaceName.name(forSpaceAdjacentTo: lab.location, in: context), "Lab 3")
    }

    func testNewName_withNoSource_stillGivesAName() throws {
        let context = try StitchTestSupport.makeInMemoryContext()
        XCTAssertEqual(AdjacentSpaceName.name(forSpaceAdjacentTo: nil, in: context), "Space 2")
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
        XCTAssertEqual(first.location.name, "Lab 2")
        XCTAssertEqual(second.location.name, "Lab 3")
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

        XCTAssertEqual(first.location.name, "Lab 2")
        XCTAssertEqual(second.location.name, "Lab 3")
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

        XCTAssertEqual(nextA.location.name, "Lab 2")
        XCTAssertEqual(nextB.location.name, "Lab 3")
    }
}
