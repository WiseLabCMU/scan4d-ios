import XCTest
import simd
@testable import scan4d_ios

/// `FloorPlan`: a stitched map seen from above, for the Scans tab's map view.
///
/// The plan is how a place nobody named gets found, by where it is. A regression draws a room
/// in the wrong spot or on the wrong level, or sends a tap to the room next door, and nothing
/// crashes to say so.
final class FloorPlanTests: XCTestCase {

    // MARK: - Fixtures

    private func wall(from start: SIMD3<Float>, to end: SIMD3<Float>, height: Float = 2.5) -> PlaneRegistration.Plane {
        let run = end - start
        let along = simd_normalize(run)
        let upward = SIMD3<Float>(0, 1, 0)
        return PlaneRegistration.Plane(center: (start + end) / 2 + upward * (height / 2),
                                       normal: simd_normalize(simd_cross(along, upward)),
                                       xAxis: along, yAxis: upward,
                                       width: simd_length(run), height: height, category: .wall)
    }

    private func floor(center: SIMD3<Float>, width: Float, depth: Float) -> PlaneRegistration.Plane {
        PlaneRegistration.Plane(center: center, normal: SIMD3(0, 1, 0),
                                xAxis: SIMD3(1, 0, 0), yAxis: SIMD3(0, 0, 1),
                                width: width, height: depth, category: .floor)
    }

    /// A rectangular room with its floor at `floorY`, its low corner at (`minX`, `minZ`).
    private func roomPlanes(minX: Float, minZ: Float, width: Float, depth: Float,
                            floorY: Float = 0) -> [PlaneRegistration.Plane] {
        let corners = [SIMD3(minX, floorY, minZ), SIMD3(minX + width, floorY, minZ),
                       SIMD3(minX + width, floorY, minZ + depth), SIMD3(minX, floorY, minZ + depth)]
        var planes = (0..<4).map { wall(from: corners[$0], to: corners[($0 + 1) % 4]) }
        planes.append(floor(center: SIMD3(minX + width / 2, floorY, minZ + depth / 2), width: width, depth: depth))
        return planes
    }

    private func translation(_ offset: SIMD3<Float>) -> simd_float4x4 {
        var matrix = matrix_identity_float4x4
        matrix.columns.3 = SIMD4(offset.x, offset.y, offset.z, 1)
        return matrix
    }

    private func yaw(_ degrees: Float) -> simd_float4x4 {
        simd_float4x4(simd_quatf(angle: degrees * .pi / 180, axis: SIMD3(0, 1, 0)))
    }

    private let idA = UUID(uuidString: "00000000-0000-0000-0000-00000000000A")!
    private let idB = UUID(uuidString: "00000000-0000-0000-0000-00000000000B")!
    private let idC = UUID(uuidString: "00000000-0000-0000-0000-00000000000C")!

    // MARK: - Levels

    func testLevels_splitWhereFloorsAreAStoreyApart() {
        // Ground floor rooms within drift of each other, then a storey up.
        XCTAssertEqual(FloorPlan.levelIndices(elevations: [0.0, 3.1, 0.2, -0.1, 3.0]), [0, 1, 0, 0, 1])
    }

    func testLevels_aHalfLandingDoesNotChainTwoStoreysTogether() {
        // 0 m, a landing at 1.4 m, 2.8 m: each step is under the gap, the storeys are not.
        let levels = FloorPlan.levelIndices(elevations: [0, 1.4, 2.8])
        XCTAssertEqual(levels[0], 0)
        XCTAssertEqual(levels[2], 1)
    }

    func testLevels_oneFloorIsOneLevel() {
        XCTAssertEqual(FloorPlan.levelIndices(elevations: [0.1, -0.2, 0.3]), [0, 0, 0])
        XCTAssertEqual(FloorPlan.levelIndices(elevations: []), [])
    }

    // MARK: - A room

    func testRoom_wallsAndFloorLandWhereTheTransformPutsThem() {
        let space = FloorPlan.Space(id: idA, transform: translation(SIMD3(10, 0, 5)),
                                    planes: roomPlanes(minX: 0, minZ: 0, width: 4, depth: 3))
        let room = FloorPlan.room(for: space)
        XCTAssertTrue(room.hasModel)
        XCTAssertEqual(room.walls.count, 4)
        XCTAssertEqual(room.floors.count, 1)
        XCTAssertEqual(room.elevation, 0, accuracy: 1e-4)
        // Seen from above: x stays x, z becomes the plan's y.
        XCTAssertEqual(room.center.x, 12, accuracy: 1e-3)
        XCTAssertEqual(room.center.y, 6.5, accuracy: 1e-3)
        XCTAssertEqual(FloorPlan.area(room.outline), 12, accuracy: 1e-2)
    }

    func testRoom_withNoModelIsAPlaceholderAtTheScansOrigin() {
        let space = FloorPlan.Space(id: idA, transform: translation(SIMD3(2, 4.3, -1)), planes: [])
        let room = FloorPlan.room(for: space)
        XCTAssertFalse(room.hasModel)
        XCTAssertEqual(room.center, SIMD2(2, -1))
        // The origin is the device, about 1.3 m above the floor it stood on.
        XCTAssertEqual(room.elevation, 3.0, accuracy: 1e-4)
        XCTAssertEqual(FloorPlan.area(room.outline),
                       FloorPlan.placeholderSizeMeters * FloorPlan.placeholderSizeMeters, accuracy: 1e-3)
    }

    func testRoom_withWallsButNoFloorReadsItsHeightFromTheWallFeet() {
        let planes = roomPlanes(minX: 0, minZ: 0, width: 4, depth: 3, floorY: 3.2).filter { $0.category == .wall }
        let room = FloorPlan.room(for: FloorPlan.Space(id: idA, transform: matrix_identity_float4x4, planes: planes))
        XCTAssertEqual(room.elevation, 3.2, accuracy: 1e-3)
        XCTAssertTrue(room.floors.isEmpty)
        XCTAssertEqual(FloorPlan.area(room.outline), 12, accuracy: 1e-2)
    }

    // MARK: - The whole map

    func testBuild_turnsTheMapSoWallsRunAlongTheScreen() {
        // The same room, but the shared frame happens to sit 30 degrees off its walls.
        let space = FloorPlan.Space(id: idA, transform: yaw(30),
                                    planes: roomPlanes(minX: 0, minZ: 0, width: 4, depth: 3))
        let plan = FloorPlan.build(spaces: [space], joins: [])
        let level = try? XCTUnwrap(plan.levels.first)
        for wall in level?.rooms.first?.walls ?? [] {
            let run = wall.end - wall.start
            XCTAssertTrue(abs(run.x) < 1e-2 || abs(run.y) < 1e-2, "wall \(run) is not along an axis")
        }
        // 4 x 3 m plus the margin all round, whichever way up it landed.
        let size = level?.size ?? .zero
        let sides = [size.x, size.y].sorted()
        XCTAssertEqual(sides[0], 3 + 2 * FloorPlan.marginMeters, accuracy: 0.05)
        XCTAssertEqual(sides[1], 4 + 2 * FloorPlan.marginMeters, accuracy: 0.05)
    }

    func testBuild_stacksLevelsHighestFirst_andShowsAStairJoinOnBoth() throws {
        let ground = FloorPlan.Space(id: idA, transform: matrix_identity_float4x4,
                                     planes: roomPlanes(minX: 0, minZ: 0, width: 4, depth: 3))
        let next = FloorPlan.Space(id: idB, transform: translation(SIMD3(4, 0, 0)),
                                   planes: roomPlanes(minX: 0, minZ: 0, width: 4, depth: 3))
        let upstairs = FloorPlan.Space(id: idC, transform: translation(SIMD3(4, 3, 0)),
                                       planes: roomPlanes(minX: 0, minZ: 0, width: 4, depth: 3))
        let door = UUID(), stairs = UUID()
        let plan = FloorPlan.build(spaces: [ground, next, upstairs], joins: [
            FloorPlan.JoinInput(id: door, position: SIMD3(4, 1, 1.5), first: idA, second: idB),
            FloorPlan.JoinInput(id: stairs, position: SIMD3(7, 1.5, 1), first: idB, second: idC)
        ])

        XCTAssertEqual(plan.levels.map(\.id), [1, 0], "highest level first")
        XCTAssertEqual(plan.levels.map(\.title), ["Level 2", "Level 1"])
        let upper = plan.levels[0], lower = plan.levels[1]
        XCTAssertEqual(upper.rooms.map(\.id), [idC])
        XCTAssertEqual(Set(lower.rooms.map(\.id)), [idA, idB])

        // The door joins two rooms of the lower level; the stairs appear on both, each pointing
        // at the other level.
        XCTAssertEqual(lower.joins.first { $0.id == door }?.leadsToLevel, .some(nil))
        XCTAssertEqual(lower.joins.first { $0.id == stairs }?.leadsToLevel, 1)
        XCTAssertEqual(upper.joins.first { $0.id == stairs }?.leadsToLevel, 0)
        XCTAssertNil(upper.joins.first { $0.id == door })
        // Levels share one width, so the stairs are at the same place across on both.
        XCTAssertEqual(upper.min.x, lower.min.x)
        XCTAssertEqual(upper.max.x, lower.max.x)
        let stairsUp = try XCTUnwrap(lower.joins.first { $0.id == stairs })
        let stairsDown = try XCTUnwrap(upper.joins.first { $0.id == stairs })
        XCTAssertEqual(stairsUp.position.x - lower.min.x, stairsDown.position.x - upper.min.x, accuracy: 1e-4)
        XCTAssertFalse(plan.isEmpty)
        XCTAssertFalse(plan.hasPlaceholders)
    }

    func testBuild_withNothingIsEmpty() {
        XCTAssertTrue(FloorPlan.build(spaces: [], joins: []).isEmpty)
    }

    // MARK: - Taps

    func testTap_findsTheRoomUnderIt_andTheNearestOneJustOutside() throws {
        let left = FloorPlan.Space(id: idA, transform: matrix_identity_float4x4,
                                   planes: roomPlanes(minX: 0, minZ: 0, width: 4, depth: 3))
        let right = FloorPlan.Space(id: idB, transform: translation(SIMD3(4, 0, 0)),
                                    planes: roomPlanes(minX: 0, minZ: 0, width: 4, depth: 3))
        let plan = FloorPlan.build(spaces: [left, right], joins: [])
        let level = try XCTUnwrap(plan.levels.first)
        let roomA = try XCTUnwrap(level.rooms.first { $0.id == idA })
        let roomB = try XCTUnwrap(level.rooms.first { $0.id == idB })

        XCTAssertEqual(FloorPlan.room(at: roomA.center, in: level), idA)
        XCTAssertEqual(FloorPlan.room(at: roomB.center, in: level), idB)
        // Just past room B's far wall: still B. Far away: nothing.
        let away = simd_normalize(roomB.center - roomA.center)
        XCTAssertEqual(FloorPlan.room(at: roomB.center + away * 2.3, in: level), idB)
        XCTAssertNil(FloorPlan.room(at: roomB.center + away * 20, in: level))
    }

    func testTap_onASmallRoomInsideALargeOnesOutlineMeansTheSmallOne() throws {
        // A closet in the corner of a hall: both outlines hold the tap.
        let hall = FloorPlan.Space(id: idA, transform: matrix_identity_float4x4,
                                   planes: roomPlanes(minX: 0, minZ: 0, width: 10, depth: 8).filter { $0.category == .wall })
        let closet = FloorPlan.Space(id: idB, transform: matrix_identity_float4x4,
                                     planes: roomPlanes(minX: 1, minZ: 1, width: 1.5, depth: 1.5).filter { $0.category == .wall })
        let plan = FloorPlan.build(spaces: [hall, closet], joins: [])
        let level = try XCTUnwrap(plan.levels.first)
        let small = try XCTUnwrap(level.rooms.first { $0.id == idB })
        XCTAssertEqual(FloorPlan.room(at: small.center, in: level), idB)
    }

    // MARK: - Geometry

    func testConvexHull_dropsInsidePoints() {
        let hull = FloorPlan.convexHull([SIMD2(0, 0), SIMD2(2, 0), SIMD2(2, 2), SIMD2(0, 2), SIMD2(1, 1), SIMD2(1, 0)])
        XCTAssertEqual(hull.count, 4)
        XCTAssertEqual(FloorPlan.area(hull), 4, accuracy: 1e-5)
    }

    func testContains_andDistance() {
        let square: [SIMD2<Float>] = [SIMD2(0, 0), SIMD2(2, 0), SIMD2(2, 2), SIMD2(0, 2)]
        XCTAssertTrue(FloorPlan.contains(square, SIMD2(1, 1)))
        XCTAssertFalse(FloorPlan.contains(square, SIMD2(3, 1)))
        XCTAssertEqual(FloorPlan.distance(from: SIMD2(3, 1), toEdgeOf: square), 1, accuracy: 1e-5)
    }

    func testDominantAngle_isTheWallsCommonGrid() {
        let angle: Float = 20 * .pi / 180
        let along = SIMD2(cos(angle), sin(angle)), across = SIMD2(-sin(angle), cos(angle))
        let walls = [FloorPlan.Segment(start: .zero, end: along * 5),
                     FloorPlan.Segment(start: .zero, end: across * 3)]
        XCTAssertEqual(FloorPlan.dominantAngle(of: walls), angle, accuracy: 1e-3)
        XCTAssertEqual(FloorPlan.dominantAngle(of: []), 0)
    }

    // MARK: - roomplan.json

    func testPlanes_readWallsAndFloorsAndSkipTheRest() throws {
        // Column-major transforms, as RoomPlanExporter writes them: a wall 4 m wide centred at
        // (2, 1.25, 0), a floor, and a door that lies in the wall.
        let json = """
        {"version": 1, "source": "roomplan", "objects": [], "surfaces": [
          {"id": "w", "category": "wall", "confidence": "high",
           "dimensions": {"width": 4, "height": 2.5, "depth": 0},
           "transform": [1,0,0,0, 0,1,0,0, 0,0,1,0, 2,1.25,0,1]},
          {"id": "f", "category": "floor", "confidence": "high",
           "dimensions": {"width": 4, "height": 3, "depth": 0},
           "transform": [1,0,0,0, 0,0,1,0, 0,1,0,0, 2,0,1.5,1]},
          {"id": "d", "category": "door", "confidence": "high",
           "dimensions": {"width": 0.9, "height": 2, "depth": 0},
           "transform": [1,0,0,0, 0,1,0,0, 0,0,1,0, 1,1,0,1]}
        ]}
        """
        let planes = FloorPlan.planes(roomPlanJSON: Data(json.utf8))
        XCTAssertEqual(planes.count, 2)
        let room = FloorPlan.room(for: FloorPlan.Space(id: idA, transform: matrix_identity_float4x4, planes: planes))
        XCTAssertEqual(room.walls.first?.length ?? 0, 4, accuracy: 1e-4)
        XCTAssertEqual(room.center.x, 2, accuracy: 1e-4)
        XCTAssertEqual(room.center.y, 1.5, accuracy: 1e-4)

        XCTAssertTrue(FloorPlan.planes(roomPlanJSON: Data("not json".utf8)).isEmpty)
    }
}
