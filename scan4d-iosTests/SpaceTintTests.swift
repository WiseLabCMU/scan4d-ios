import XCTest
@testable import scan4d_ios

/// `SpaceTint.assign`: the colour each space of a map gets. The floor map, the 3D render and the
/// Connected Spaces row all read one assignment, so what matters is that neighbours differ (a
/// colour has to point at one room among those around it) and that it never changes between
/// launches (the room someone learned as "the orange one" stays orange).
final class SpaceTintTests: XCTestCase {

    /// Ids that sort in the order given, so a test can say which space is taken first.
    private func ids(_ count: Int) -> [UUID] {
        (0..<count).map { UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", $0))! }
    }

    func testAssign_givesEverySpaceAHue() {
        let spaces = ids(5)
        let tints = SpaceTint.assign(spaces: spaces, links: [(spaces[0], spaces[1])])
        XCTAssertEqual(Set(tints.keys), Set(spaces))
    }

    func testAssign_aSmallMapUsesEachHueOnce() {
        let spaces = ids(6)
        let links = (1..<6).map { (spaces[$0 - 1], spaces[$0]) }
        let tints = SpaceTint.assign(spaces: spaces, links: links)
        XCTAssertEqual(Set(tints.values).count, 6, "fewer spaces than hues: no hue repeats")
        XCTAssertEqual(tints[spaces[0]], 0, "the first space keeps the palette's first hue")
    }

    func testAssign_linkedSpacesNeverShareAHue_inALongChain() {
        let spaces = ids(40)
        let links = (1..<40).map { (spaces[$0 - 1], spaces[$0]) }
        let tints = SpaceTint.assign(spaces: spaces, links: links)
        for (first, second) in links {
            XCTAssertNotEqual(tints[first], tints[second])
        }
        // Two links apart is avoided too while hues are free, and a chain always has some.
        for index in 2..<40 {
            XCTAssertNotEqual(tints[spaces[index - 2]], tints[spaces[index]])
        }
    }

    func testAssign_aHubsNeighboursDifferFromTheHub() {
        // One corridor with 20 rooms off it: more neighbours than hues, so rooms repeat among
        // themselves, but none may match the corridor it is linked to.
        let spaces = ids(21)
        let links = (1..<21).map { (spaces[0], spaces[$0]) }
        let tints = SpaceTint.assign(spaces: spaces, links: links)
        for room in spaces.dropFirst() {
            XCTAssertNotEqual(tints[room], tints[spaces[0]])
        }
    }

    func testAssign_doesNotDependOnTheOrderGiven() {
        let spaces = ids(15)
        let links = (1..<15).map { (spaces[($0 - 1) / 2], spaces[$0]) }   // a binary tree
        let forward = SpaceTint.assign(spaces: spaces, links: links)
        let shuffled = SpaceTint.assign(spaces: spaces.reversed(), links: links.reversed().map { ($0.1, $0.0) })
        XCTAssertEqual(forward, shuffled)
    }

    func testAssign_ignoresLinksToSpacesOutsideTheMap() {
        let spaces = ids(3)
        let stranger = UUID()
        let tints = SpaceTint.assign(spaces: spaces, links: [(spaces[0], stranger), (spaces[1], spaces[1])])
        XCTAssertEqual(tints.count, 3)
        XCTAssertNil(tints[stranger])
    }

    func testColor_wrapsAnyIndex() {
        let count = SpaceTint.palette.count
        XCTAssertEqual(SpaceTint.uiColor(count), SpaceTint.uiColor(0))
        XCTAssertEqual(SpaceTint.uiColor(-1), SpaceTint.uiColor(count - 1))
    }
}
