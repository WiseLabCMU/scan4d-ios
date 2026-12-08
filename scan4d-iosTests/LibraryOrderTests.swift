import XCTest
@testable import scan4d_ios

/// `LibraryOrder`: the Scans tab grid's order and its folded stitched maps (REQ-042). What
/// matters is that names sort the way people count ("Lab 2" before "Lab 10"), that a group sits
/// where its first space would and keeps its spaces in the same order, and that an open group
/// breaks the grid around it.
final class LibraryOrderTests: XCTestCase {

    /// Ids that sort in the order given, so a test can say which id is the smallest.
    private func ids(_ count: Int) -> [UUID] {
        (0..<count).map { UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", $0))! }
    }

    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    /// A space scanned `hoursAgo` hours before `now`.
    private func space(_ id: UUID, _ name: String, hoursAgo: Double) -> LibrarySpace {
        LibrarySpace(id: id, name: name, date: now.addingTimeInterval(-3600 * hoursAgo))
    }

    private func names(_ spaces: [LibrarySpace], _ sort: LibrarySort, ascending: Bool) -> [String] {
        LibraryOrder.sorted(spaces, by: sort, ascending: ascending).map(\.name)
    }

    // MARK: Sorting

    func testName_countsNumbersAsNumbers_andIgnoresCase() {
        let id = ids(4)
        let spaces = [space(id[0], "Lab 10", hoursAgo: 1), space(id[1], "lab 2", hoursAgo: 2),
                      space(id[2], "Kitchen", hoursAgo: 3), space(id[3], "Lab 3", hoursAgo: 4)]
        XCTAssertEqual(names(spaces, .name, ascending: true), ["Kitchen", "lab 2", "Lab 3", "Lab 10"])
        XCTAssertEqual(names(spaces, .name, ascending: false), ["Lab 10", "Lab 3", "lab 2", "Kitchen"])
    }

    func testDate_newestFirst_orOldestFirst() {
        let id = ids(3)
        let spaces = [space(id[0], "B", hoursAgo: 5), space(id[1], "A", hoursAgo: 1), space(id[2], "C", hoursAgo: 9)]
        XCTAssertEqual(names(spaces, .date, ascending: false), ["A", "B", "C"])
        XCTAssertEqual(names(spaces, .date, ascending: true), ["C", "B", "A"])
    }

    func testTies_fallToTheOtherKey_thenToTheId() {
        let id = ids(4)
        // Same time: by name. Same name: newest first, whichever way the names run.
        let spaces = [space(id[0], "Office", hoursAgo: 2), space(id[1], "Atrium", hoursAgo: 2),
                      space(id[2], "Lab", hoursAgo: 8), space(id[3], "Lab", hoursAgo: 1)]
        XCTAssertEqual(LibraryOrder.sorted(spaces, by: .date, ascending: false).map(\.id), [id[3], id[1], id[0], id[2]])
        XCTAssertEqual(LibraryOrder.sorted(spaces, by: .name, ascending: true).map(\.id), [id[1], id[3], id[2], id[0]])
        XCTAssertEqual(LibraryOrder.sorted(spaces, by: .name, ascending: false).map(\.id), [id[0], id[3], id[2], id[1]])

        // Same name and time: the smaller id first, so the order never changes between launches.
        let twins = [space(id[1], "Lab", hoursAgo: 1), space(id[0], "Lab", hoursAgo: 1)]
        XCTAssertEqual(LibraryOrder.sorted(twins, by: .name, ascending: false).map(\.id), [id[0], id[1]])
    }

    func testFirstPick_isNewestFirst_orAToZ() {
        XCTAssertFalse(LibrarySort.date.defaultAscending)
        XCTAssertTrue(LibrarySort.name.defaultAscending)
    }

    // MARK: Groups

    func testNoGroups_isEverySpaceInOrder() {
        let id = ids(3)
        let spaces = [space(id[0], "C", hoursAgo: 1), space(id[1], "A", hoursAgo: 2), space(id[2], "B", hoursAgo: 3)]
        let entries = LibraryOrder.entries(spaces: spaces, groups: [], sort: .name, ascending: true)
        XCTAssertEqual(entries, [.space(id[1]), .space(id[2]), .space(id[0])])
    }

    func testGroup_sitsWhereItsFirstSpaceWould_withItsSpacesInOrder() {
        let id = ids(5)
        let spaces = [space(id[0], "Lab", hoursAgo: 30), space(id[1], "Kitchen", hoursAgo: 20),
                      space(id[2], "Lab 2", hoursAgo: 1), space(id[3], "Garage", hoursAgo: 10),
                      space(id[4], "Lab 3", hoursAgo: 40)]
        let lab = [id[4], id[0], id[2]]   // as the graph lists them: not in any grid order

        // Newest first: Lab 2 was scanned last, so the group leads, Lab 2 first inside it.
        let byDate = LibraryOrder.entries(spaces: spaces, groups: [lab], sort: .date, ascending: false)
        XCTAssertEqual(byDate, [.group(LibraryGroup(id: id[0], members: [id[2], id[0], id[4]])),
                                .space(id[3]), .space(id[1])])

        // Oldest first: Lab 3 is the oldest of all, so the group still leads, Lab 3 first.
        let oldest = LibraryOrder.entries(spaces: spaces, groups: [lab], sort: .date, ascending: true)
        XCTAssertEqual(oldest, [.group(LibraryGroup(id: id[0], members: [id[4], id[0], id[2]])),
                                .space(id[1]), .space(id[3])])

        // A to Z: the group goes where "Lab" would, after Garage and Kitchen.
        let byName = LibraryOrder.entries(spaces: spaces, groups: [lab], sort: .name, ascending: true)
        XCTAssertEqual(byName, [.space(id[3]), .space(id[1]),
                                .group(LibraryGroup(id: id[0], members: [id[0], id[2], id[4]]))])
    }

    func testGroup_ofOneSpaceLeft_isAPlainSpace() {
        let id = ids(3)
        // The graph still lists id[2], deleted since; id[0] is all that is left of the group.
        let spaces = [space(id[0], "A", hoursAgo: 1), space(id[1], "B", hoursAgo: 2)]
        let entries = LibraryOrder.entries(spaces: spaces, groups: [[id[0], id[2]]], sort: .name, ascending: true)
        XCTAssertEqual(entries, [.space(id[0]), .space(id[1])])
    }

    func testGroupId_isItsSmallestSpaceId_whateverTheOrder() {
        let id = ids(4)
        let spaces = [space(id[3], "A", hoursAgo: 1), space(id[1], "B", hoursAgo: 2), space(id[2], "C", hoursAgo: 3)]
        for sort in LibrarySort.allCases {
            for ascending in [true, false] {
                let entries = LibraryOrder.entries(spaces: spaces, groups: [[id[3], id[1]]], sort: sort, ascending: ascending)
                let group = entries.compactMap { entry -> LibraryGroup? in
                    if case .group(let group) = entry { return group }
                    return nil
                }
                XCTAssertEqual(group.map(\.id), [id[1]], "\(sort) ascending \(ascending)")
            }
        }
    }

    // MARK: Open groups

    func testOpenGroup_breaksTheTilesAroundIt() {
        let id = ids(6)
        let first = LibraryGroup(id: id[1], members: [id[1], id[2]])
        let second = LibraryGroup(id: id[4], members: [id[4], id[5]])
        let entries: [LibraryEntry] = [.space(id[0]), .group(first), .space(id[3]), .group(second)]

        // All closed: one stretch of tiles.
        XCTAssertEqual(LibraryOrder.runs(entries, open: []),
                       [LibraryRun(id: id[0], kind: .tiles(entries))])

        // The first open: tiles before it, the group on its own rows, the rest after it.
        XCTAssertEqual(LibraryOrder.runs(entries, open: [id[1]]),
                       [LibraryRun(id: id[0], kind: .tiles([.space(id[0])])),
                        LibraryRun(id: id[1], kind: .open(first)),
                        LibraryRun(id: id[3], kind: .tiles([.space(id[3]), .group(second)]))])

        // The last open: nothing after it.
        XCTAssertEqual(LibraryOrder.runs(entries, open: [id[4]]).last,
                       LibraryRun(id: id[4], kind: .open(second)))
    }
}
