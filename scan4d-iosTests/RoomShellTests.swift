import XCTest
import simd
@testable import scan4d_ios

/// `RoomShell`: which side of a wall, floor or ceiling is the inside of the room. The one-sided
/// fill drawn from it is in `RoomShellSceneTests`.
///
/// The failure these tests guard against is a wall judged the wrong way round: its fill then
/// shows from outside the room and is missing from inside, which reads as a detection that
/// vanished. So the cases are the rooms where a simple rule goes wrong (an L-shaped room, two
/// rooms in one scan) and the ones where the answer must be "not known" and nothing is guessed.
final class RoomShellTests: XCTestCase {

    // MARK: - Fixtures

    private func wall(from start: SIMD2<Float>, to end: SIMD2<Float>, height: Float = 2.5,
                      flipped: Bool = false) -> RoomShell.Surface {
        let transform = RoomShellFixture.wallTransform(from: start, to: end, height: height, flipped: flipped)
        return RoomShell.Surface(kind: .wall, transform: transform, width: simd_distance(start, end), height: height)
    }

    /// A closed loop of walls through `corners`.
    private func walls(around corners: [SIMD2<Float>]) -> [RoomShell.Surface] {
        corners.indices.map { wall(from: corners[$0], to: corners[($0 + 1) % corners.count]) }
    }

    /// The direction a surface's inside lies in, nil unless it is one-sided.
    private func insideNormal(_ surface: RoomShell.Surface, _ side: RoomShell.Side) -> SIMD3<Float>? {
        switch side {
        case .front: return surface.normal
        case .back: return -surface.normal
        case .both, .unknown: return nil
        }
    }

    // MARK: - Walls

    func testRectangleRoom_everyWallFacesWhereItWasScannedFrom() throws {
        let room = walls(around: [SIMD2(0, 0), SIMD2(4, 0), SIMD2(4, 3), SIMD2(0, 3)])
        let scanned = RoomShellFixture.positions(minX: 0.5, maxX: 3.5, minZ: 0.5, maxZ: 2.5)
        let sides = RoomShell.sides(of: room, capturePositions: scanned)
        let middle = SIMD3<Float>(2, 1.25, 1.5)
        for (surface, side) in zip(room, sides) {
            let inside = try XCTUnwrap(insideNormal(surface, side), "a wall of a plain room is one-sided")
            XCTAssertGreaterThan(simd_dot(inside, middle - surface.center), 0)
        }
    }

    func testAWallsOwnNormalDoesNotDecideItsInside() throws {
        let scanned = RoomShellFixture.positions(minX: 0.5, maxX: 3.5, minZ: 0.5, maxZ: 2.5)
        for flipped in [false, true] {
            var room = walls(around: [SIMD2(0, 0), SIMD2(4, 0), SIMD2(4, 3), SIMD2(0, 3)])
            room[0] = wall(from: SIMD2(0, 0), to: SIMD2(4, 0), flipped: flipped)
            let side = RoomShell.sides(of: room, capturePositions: scanned)[0]
            let inside = try XCTUnwrap(insideNormal(room[0], side))
            XCTAssertGreaterThan(inside.z, 0.9, "the room is on the +z side of this wall either way")
        }
    }

    /// An L: a tall part (x 0...4, z 0...6) and a leg (x 4...7, z 4...6). The wall along the
    /// leg's top (z = 4, x 4...7) has the room's middle on its outer side.
    func testLShapedRoom_theInnerCornerWallFacesTheLegItWasScannedFrom() throws {
        let corners = [SIMD2<Float>(0, 0), SIMD2(4, 0), SIMD2(4, 4), SIMD2(7, 4), SIMD2(7, 6), SIMD2(0, 6)]
        let room = walls(around: corners)
        let scanned = RoomShellFixture.positions(minX: 0.5, maxX: 3.5, minZ: 0.5, maxZ: 5.5)
            + RoomShellFixture.positions(minX: 4.5, maxX: 6.5, minZ: 4.5, maxZ: 5.5)
        let sides = RoomShell.sides(of: room, capturePositions: scanned)

        let legTop = room[2]   // from (4, 4) to (7, 4)
        let inside = try XCTUnwrap(insideNormal(legTop, sides[2]))
        XCTAssertGreaterThan(inside.z, 0.9, "inside is the leg, at greater z")
        // The rule this replaces would get it wrong: the middle of the walls is on the far side.
        let middle = room.map(\.center).reduce(.zero, +) / Float(room.count)
        XCTAssertLessThan((middle - legTop.center).z, 0)

        for side in sides { XCTAssertTrue(side.isOneSided) }
    }

    func testPartitionScannedFromBothSides_staysFilledOnBoth() {
        // Two rooms side by side, one wall between them, both walked.
        var building = walls(around: [SIMD2(0, 0), SIMD2(8, 0), SIMD2(8, 3), SIMD2(0, 3)])
        building.append(wall(from: SIMD2(4, 0), to: SIMD2(4, 3)))
        let scanned = RoomShellFixture.positions(minX: 0.5, maxX: 3.5, minZ: 0.5, maxZ: 2.5)
            + RoomShellFixture.positions(minX: 4.5, maxX: 7.5, minZ: 0.5, maxZ: 2.5)
        let sides = RoomShell.sides(of: building, capturePositions: scanned)
        XCTAssertEqual(sides[4], .both)
        for side in sides.prefix(4) { XCTAssertTrue(side.isOneSided, "the outer walls still open") }
    }

    func testBackToBackWalls_eachFacesItsOwnRoom() throws {
        // The same partition as two rectangles 12 cm apart, one per room.
        let left = wall(from: SIMD2(3.94, 0), to: SIMD2(3.94, 3))
        let right = wall(from: SIMD2(4.06, 0), to: SIMD2(4.06, 3))
        let scanned = RoomShellFixture.positions(minX: 0.5, maxX: 3.5, minZ: 0.5, maxZ: 2.5)
            + RoomShellFixture.positions(minX: 4.5, maxX: 7.5, minZ: 0.5, maxZ: 2.5)
        let sides = RoomShell.sides(of: [left, right], capturePositions: scanned)
        XCTAssertLessThan(try XCTUnwrap(insideNormal(left, sides[0])).x, -0.9)
        XCTAssertGreaterThan(try XCTUnwrap(insideNormal(right, sides[1])).x, 0.9)
    }

    func testNoCapturePositions_nothingIsGuessed() {
        let room = walls(around: [SIMD2(0, 0), SIMD2(4, 0), SIMD2(4, 3), SIMD2(0, 3)])
        let sides = RoomShell.sides(of: room, capturePositions: [])
        XCTAssertEqual(sides, Array(repeating: .unknown, count: 4))
        XCTAssertFalse(RoomShell.Side.unknown.isOneSided)
        XCTAssertFalse(RoomShell.Side.both.isOneSided)
    }

    func testAFewStrayPositionsBeyondAWall_doNotMakeItAPartition() {
        let room = walls(around: [SIMD2(0, 0), SIMD2(4, 0), SIMD2(4, 3), SIMD2(0, 3)])
        let stray = [SIMD3<Float>(2, 1.3, -1), SIMD3(2.2, 1.3, -1.2)]
        let scanned = RoomShellFixture.positions(minX: 0.5, maxX: 3.5, minZ: 0.5, maxZ: 2.5) + stray
        XCTAssertTrue(RoomShell.sides(of: room, capturePositions: scanned)[0].isOneSided)
    }

    func testVotes() {
        XCTAssertEqual(RoomShell.side(frontVotes: 3, backVotes: 0), .front)
        XCTAssertEqual(RoomShell.side(frontVotes: 0, backVotes: 7), .back)
        XCTAssertEqual(RoomShell.side(frontVotes: 2, backVotes: 0), .unknown, "too few to say")
        XCTAssertEqual(RoomShell.side(frontVotes: 100, backVotes: 5), .front, "under a tenth: strays")
        XCTAssertEqual(RoomShell.side(frontVotes: 100, backVotes: 10), .both)
        XCTAssertEqual(RoomShell.side(frontVotes: 0, backVotes: 0), .unknown)
    }

    func testPositionsOnAnotherStorey_sayNothingAboutAWall() {
        let room = walls(around: [SIMD2(0, 0), SIMD2(4, 0), SIMD2(4, 3), SIMD2(0, 3)])
        let upstairs = RoomShellFixture.positions(minX: 0.5, maxX: 3.5, minZ: 0.5, maxZ: 2.5, height: 4.3)
        XCTAssertEqual(RoomShell.sides(of: room, capturePositions: upstairs)[0], .unknown)
    }

    func testPositionsAgainstTheWall_sayNothing() {
        let only = wall(from: SIMD2(0, 0), to: SIMD2(4, 0))
        let hugging = (0..<20).map { SIMD3<Float>(0.5 + Float($0) * 0.15, 1.3, 0.05) }
        XCTAssertEqual(RoomShell.sides(of: [only], capturePositions: hugging), [.unknown])
    }

    // MARK: - Floors and ceilings

    func testAFloorsInsideIsAbove_aCeilingsBelow() {
        XCTAssertEqual(RoomShell.levelSide(normal: SIMD3(0, 1, 0), insideIsAbove: true), .front)
        XCTAssertEqual(RoomShell.levelSide(normal: SIMD3(0, -1, 0), insideIsAbove: true), .back)
        XCTAssertEqual(RoomShell.levelSide(normal: SIMD3(0, -1, 0), insideIsAbove: false), .front)
        XCTAssertEqual(RoomShell.levelSide(normal: SIMD3(0, 1, 0), insideIsAbove: false), .back)
        // A ramp is still a floor; a rectangle on edge is not.
        XCTAssertEqual(RoomShell.levelSide(normal: simd_normalize(SIMD3(0.3, 1, 0)), insideIsAbove: true), .front)
        XCTAssertEqual(RoomShell.levelSide(normal: SIMD3(1, 0, 0), insideIsAbove: true), .unknown)
    }

    func testFloorsNeedNoCapturePositions() {
        let lying = simd_float4x4(SIMD4(1, 0, 0, 0), SIMD4(0, 0, 1, 0), SIMD4(0, -1, 0, 0), SIMD4(2, 0, 1.5, 1))
        let floor = RoomShell.Surface(kind: .floor, transform: lying, width: 4, height: 3)
        let ceiling = RoomShell.Surface(kind: .ceiling, transform: lying, width: 4, height: 3)
        // The normal points down: a floor's inside is behind it, a ceiling's in front.
        XCTAssertEqual(RoomShell.sides(of: [floor, ceiling], capturePositions: []), [.back, .front])
    }

    func testOnlyWallsFloorsAndCeilingsAreShell() {
        XCTAssertEqual(RoomShell.kind(for: .wall), .wall)
        XCTAssertEqual(RoomShell.kind(for: .floor), .floor)
        XCTAssertEqual(RoomShell.kind(for: .ceiling), .ceiling)
        for other in [SemanticClass.door, .window, .table, .seat, .fixture, .none] {
            XCTAssertNil(RoomShell.kind(for: other), "\(other)")
        }
    }

    // MARK: - Seen from outside

    func testSeenFromOutside_isALookAlongTheInsideDirection() {
        let inside = SIMD3<Float>(0, 0, 1)
        XCTAssertTrue(RoomShell.isSeenFromOutside(insideNormal: inside, rayDirection: SIMD3(0, 0, 1)))
        XCTAssertTrue(RoomShell.isSeenFromOutside(insideNormal: inside, rayDirection: simd_normalize(SIMD3(1, 0, 0.2))))
        XCTAssertFalse(RoomShell.isSeenFromOutside(insideNormal: inside, rayDirection: SIMD3(0, 0, -1)))
        XCTAssertFalse(RoomShell.isSeenFromOutside(insideNormal: inside, rayDirection: .zero), "no ray: nothing is skipped")
    }

    // MARK: - Capture positions

    func testCapturePositions_readBothLayoutsAndFollowTheRegistration() throws {
        // A pose at (1, 2, 3), rotation identity.
        let rows = #"{"transform_layout": "row-major", "frames": [{"transform_matrix": [[1,0,0,1],[0,1,0,2],[0,0,1,3],[0,0,0,1]]}]}"#
        let columns = #"{"frames": [{"transform_matrix": [[1,0,0,0],[0,1,0,0],[0,0,1,0],[1,2,3,1]]}, {"file_path": "no matrix"}]}"#
        var shift = matrix_identity_float4x4
        shift.columns.3 = SIMD4(10, 0, -1, 1)
        for text in [rows, columns] {
            let plain = CapturePositions.positions(transformsJSON: Data(text.utf8), registration: matrix_identity_float4x4)
            XCTAssertEqual(plain, [SIMD3(1, 2, 3)])
            let moved = CapturePositions.positions(transformsJSON: Data(text.utf8), registration: shift)
            XCTAssertEqual(moved, [SIMD3(11, 2, 2)])
        }
        XCTAssertTrue(CapturePositions.positions(transformsJSON: Data("not json".utf8),
                                                 registration: matrix_identity_float4x4).isEmpty)
    }
}

/// Rooms for the `RoomShell` tests: walls in the `roomplan.json` convention and the capture
/// positions of a walk through them.
enum RoomShellFixture {

    private static let upward = SIMD3<Float>(0, 1, 0)

    /// A wall transform (`roomplan.json` convention) from `start` to `end` on the floor plan
    /// (x, z), standing on y = 0. `flipped` turns its normal the other way.
    static func wallTransform(from start: SIMD2<Float>, to end: SIMD2<Float>, height: Float = 2.5,
                              flipped: Bool = false) -> simd_float4x4 {
        var along = simd_normalize(SIMD3(end.x - start.x, 0, end.y - start.y))
        if flipped { along = -along }
        let normal = simd_cross(along, upward)
        let middle = SIMD3((start.x + end.x) / 2, height / 2, (start.y + end.y) / 2)
        return simd_float4x4(SIMD4(along, 0), SIMD4(upward, 0), SIMD4(normal, 0), SIMD4(middle, 1))
    }

    /// Capture positions on a grid over the rectangle, at hand height.
    static func positions(minX: Float, maxX: Float, minZ: Float, maxZ: Float, step: Float = 0.5,
                          height: Float = 1.3) -> [SIMD3<Float>] {
        var out: [SIMD3<Float>] = []
        var across = minX
        while across <= maxX {
            var deep = minZ
            while deep <= maxZ {
                out.append(SIMD3(across, height, deep))
                deep += step
            }
            across += step
        }
        return out
    }
}
