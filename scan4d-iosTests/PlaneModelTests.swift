// swiftlint:disable identifier_name
import XCTest
import simd
@testable import scan4d_ios

/// `PlaneModel`: the class 2 plane model written in class 1's file formats. What these tests
/// defend is the compatibility contract — `roomplan.json` entries use only the schema's existing
/// categories and RoomPlan's frame convention, `face_classes.bin` stays one byte per `mesh.obj`
/// face, feature points ride along as face-less vertices — plus the geometry the preview draws.
@MainActor
final class PlaneModelTests: XCTestCase {

    // MARK: Fixtures

    /// A rectangle `w` × `h` in the anchor's local XZ, centred on the anchor.
    private func rect(_ w: Float, _ h: Float) -> [SIMD3<Float>] {
        [SIMD3(-w / 2, 0, -h / 2), SIMD3(w / 2, 0, -h / 2), SIMD3(w / 2, 0, h / 2), SIMD3(-w / 2, 0, h / 2)]
    }

    /// A horizontal anchor (local +Y = world up) at `origin`.
    private func horizontal(_ label: SemanticClass, at origin: SIMD3<Float>, w: Float, h: Float) -> PlaneSample {
        var m = matrix_identity_float4x4
        m.columns.3 = SIMD4(origin, 1)
        return PlaneSample(id: UUID(), label: label, transform: m, boundary: rect(w, h))
    }

    /// A vertical anchor at `origin` whose normal (local +Y) is world +Z: a rotation of 90° about X.
    private func wallFacingPlusZ(_ label: SemanticClass, at origin: SIMD3<Float>, w: Float, h: Float) -> PlaneSample {
        let m = simd_float4x4(SIMD4(1, 0, 0, 0), SIMD4(0, 0, 1, 0), SIMD4(0, -1, 0, 0), SIMD4(origin, 1))
        return PlaneSample(id: UUID(), label: label, transform: m, boundary: rect(w, h))
    }

    private func column(_ t: [Float], _ i: Int) -> SIMD3<Float> { SIMD3(t[i * 4], t[i * 4 + 1], t[i * 4 + 2]) }

    private func assertClose(_ a: SIMD3<Float>, _ b: SIMD3<Float>, accuracy: Float = 1e-4,
                             file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertLessThan(simd_length(a - b), accuracy, "\(a) vs \(b)", file: file, line: line)
    }

    // MARK: roomplan.json entries

    func testWallIsARoomPlanStyleSurface() throws {
        let wall = wallFacingPlusZ(.wall, at: SIMD3(0, 1.25, -2), w: 3, h: 2.5)
        let model = try XCTUnwrap(PlaneModel.build(planes: [wall], featurePoints: []))
        XCTAssertEqual(model.room.source, "arkit_planes")
        XCTAssertEqual(model.room.version, 1)
        let s = try XCTUnwrap(model.room.surfaces.first)
        XCTAssertEqual(s.category, "wall")
        XCTAssertEqual(s.id, wall.id.uuidString)
        XCTAssertEqual(s.confidence, "unknown")
        XCTAssertEqual(s.dimensions.width, 3, accuracy: 1e-4)
        XCTAssertEqual(s.dimensions.height, 2.5, accuracy: 1e-4)
        XCTAssertEqual(s.dimensions.depth, 0)
        // RoomPlan's wall frame: col0 along the wall, col1 up, col2 the normal, col3 the centre.
        assertClose(column(s.transform, 0), SIMD3(1, 0, 0))
        assertClose(column(s.transform, 1), SIMD3(0, 1, 0))
        assertClose(column(s.transform, 2), SIMD3(0, 0, 1))
        assertClose(column(s.transform, 3), SIMD3(0, 1.25, -2))
        assertClose(simd_cross(column(s.transform, 0), column(s.transform, 1)), column(s.transform, 2))
        XCTAssertTrue(model.room.objects.isEmpty)
    }

    func testWallReadsBackAsARegistrationPlane() throws {
        let wall = wallFacingPlusZ(.wall, at: SIMD3(0, 1.25, -2), w: 3, h: 2.5)
        let s = try XCTUnwrap(PlaneModel.build(planes: [wall], featurePoints: [])?.room.surfaces.first)
        let plane = try XCTUnwrap(PlaneRegistration.plane(category: s.category, width: s.dimensions.width,
                                                          height: s.dimensions.height, transform: s.transform))
        XCTAssertTrue(PlaneRegistration.orientationMatches(category: .wall, normal: plane.normal))
        XCTAssertEqual(plane.area, 7.5, accuracy: 1e-3)
    }

    func testFloorDoorAndWindowAreSurfaces() throws {
        let model = try XCTUnwrap(PlaneModel.build(planes: [
            horizontal(.floor, at: .zero, w: 4, h: 4),
            wallFacingPlusZ(.door, at: SIMD3(1, 1, -2), w: 0.9, h: 2),
            wallFacingPlusZ(.window, at: SIMD3(-1, 1.5, -2), w: 1.2, h: 1)
        ], featurePoints: []))
        XCTAssertEqual(Set(model.room.surfaces.map(\.category)), ["floor", "door", "window"])
        let floor = try XCTUnwrap(model.room.surfaces.first { $0.category == "floor" })
        assertClose(column(floor.transform, 2), SIMD3(0, 1, 0))
        XCTAssertEqual(floor.dimensions.width * floor.dimensions.height, 16, accuracy: 1e-3)
    }

    func testCeilingFacesDownAndIsUnknown() throws {
        let model = try XCTUnwrap(PlaneModel.build(planes: [horizontal(.ceiling, at: SIMD3(0, 2.5, 0), w: 3, h: 3)],
                                                   featurePoints: []))
        let s = try XCTUnwrap(model.room.surfaces.first)
        XCTAssertEqual(s.category, "unknown")
        assertClose(column(s.transform, 2), SIMD3(0, -1, 0))
        // The label survives per face.
        XCTAssertTrue(model.faceClasses.allSatisfy { $0 == 3 })
        XCTAssertEqual(model.classesDetected, ["ceiling"])
    }

    func testTableStandsOnTheFloor() throws {
        let model = try XCTUnwrap(PlaneModel.build(planes: [
            horizontal(.floor, at: .zero, w: 4, h: 4),
            horizontal(.table, at: SIMD3(1, 0.75, 0.5), w: 1.2, h: 0.8)
        ], featurePoints: []))
        let table = try XCTUnwrap(model.room.objects.first)
        XCTAssertEqual(table.category, "table")
        XCTAssertEqual(table.dimensions.height, 0.75, accuracy: 1e-4)
        XCTAssertEqual(table.dimensions.width, 1.2, accuracy: 1e-4)
        XCTAssertEqual(table.dimensions.depth, 0.8, accuracy: 1e-4)
        assertClose(column(table.transform, 1), SIMD3(0, 1, 0))
        assertClose(column(table.transform, 3), SIMD3(1, 0.375, 0.5))
        assertClose(simd_cross(column(table.transform, 0), column(table.transform, 1)), column(table.transform, 2))
    }

    func testSeatIsAChairAndASlabWithoutFloor() throws {
        let model = try XCTUnwrap(PlaneModel.build(planes: [horizontal(.seat, at: SIMD3(0, 0.45, 0), w: 0.5, h: 0.5)],
                                                   featurePoints: []))
        let seat = try XCTUnwrap(model.room.objects.first)
        XCTAssertEqual(seat.category, "chair")
        XCTAssertEqual(seat.dimensions.height, PlaneModel.slabHeight, accuracy: 1e-5)
    }

    func testOrientationThatContradictsTheLabelIsLeftOutOfTheRoom() throws {
        // ARKit called a horizontal plane a wall: drawn, but not a roomplan.json wall.
        let model = try XCTUnwrap(PlaneModel.build(planes: [horizontal(.wall, at: .zero, w: 2, h: 2)],
                                                   featurePoints: []))
        XCTAssertTrue(model.room.surfaces.isEmpty)
        XCTAssertGreaterThan(model.faceCount, 0)
    }

    func testUnclassifiedPlaneIsDrawnButNotLabelled() throws {
        let model = try XCTUnwrap(PlaneModel.build(planes: [horizontal(.none, at: .zero, w: 2, h: 2)],
                                                   featurePoints: []))
        XCTAssertTrue(model.room.surfaces.isEmpty && model.room.objects.isEmpty)
        XCTAssertTrue(model.faceClasses.allSatisfy { $0 == 0 })
        XCTAssertTrue(model.classesDetected.isEmpty)
    }

    func testCategoriesStayInsideTheExistingSchema() throws {
        let model = try XCTUnwrap(PlaneModel.build(planes: [
            horizontal(.floor, at: .zero, w: 4, h: 4),
            horizontal(.ceiling, at: SIMD3(0, 2.5, 0), w: 4, h: 4),
            horizontal(.table, at: SIMD3(1, 0.75, 0), w: 1, h: 1),
            horizontal(.seat, at: SIMD3(-1, 0.45, 0), w: 0.5, h: 0.5),
            wallFacingPlusZ(.wall, at: SIMD3(0, 1.25, -2), w: 4, h: 2.5),
            wallFacingPlusZ(.door, at: SIMD3(1, 1, -1.9), w: 0.9, h: 2),
            wallFacingPlusZ(.window, at: SIMD3(-1, 1.5, -1.9), w: 1, h: 1)
        ], featurePoints: []))
        let schemaURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("schemas/roomplan.schema.json")
        guard let data = try? Data(contentsOf: schemaURL) else {
            throw XCTSkip("schemas/roomplan.schema.json not readable from the test host")
        }
        let schema = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let defs = try XCTUnwrap(schema["definitions"] as? [String: Any])
        func enumValues(_ def: String, _ prop: String) throws -> Set<String> {
            let d = try XCTUnwrap(defs[def] as? [String: Any])
            let props = try XCTUnwrap(d["properties"] as? [String: Any])
            let p = try XCTUnwrap(props[prop] as? [String: Any])
            return Set(try XCTUnwrap(p["enum"] as? [String]))
        }
        let surfaceCategories = try enumValues("surface", "category")
        let objectCategories = try enumValues("object", "category")
        let confidences = Set(try XCTUnwrap((defs["confidence"] as? [String: Any])?["enum"] as? [String]))
        for s in model.room.surfaces {
            XCTAssertTrue(surfaceCategories.contains(s.category), s.category)
            XCTAssertTrue(confidences.contains(s.confidence))
            XCTAssertEqual(s.transform.count, 16)
        }
        for o in model.room.objects {
            XCTAssertTrue(objectCategories.contains(o.category), o.category)
            XCTAssertTrue(confidences.contains(o.confidence))
        }
        XCTAssertEqual(model.room.surfaces.count, 5)
        XCTAssertEqual(model.room.objects.count, 2)
    }

    func testRoomJSONDecodesAsTheExportType() throws {
        let model = try XCTUnwrap(PlaneModel.build(planes: [horizontal(.floor, at: .zero, w: 2, h: 2)],
                                                   featurePoints: []))
        let data = try XCTUnwrap(model.roomJSON())
        let decoded = try JSONDecoder().decode(RoomPlanExportData.self, from: data)
        XCTAssertEqual(decoded.source, PlaneModel.roomSource)
        XCTAssertEqual(decoded.surfaces.count, 1)
    }

    // MARK: mesh.obj + face_classes.bin

    func testOBJFacesMatchClassBytesAndPointsAreLoose() throws {
        let points: [SIMD3<Float>] = [SIMD3(0.1, 0.2, 0.3), SIMD3(1, 1, 1), SIMD3(.nan, 0, 0)]
        let model = try XCTUnwrap(PlaneModel.build(planes: [
            horizontal(.floor, at: .zero, w: 2, h: 2),
            wallFacingPlusZ(.wall, at: SIMD3(0, 1, -1), w: 2, h: 2)
        ], featurePoints: points))
        XCTAssertTrue(PlaneModel.isPlaneModelOBJ(model.obj))
        let parsed = MeshParser.parseOBJRaw(from: model.obj)
        XCTAssertEqual(parsed.faces.count, model.faceCount)
        XCTAssertEqual(model.faceClasses.count, model.faceCount)
        XCTAssertEqual(parsed.vertices.count, model.vertexCount)
        // The two finite feature points are the last vertices, referenced by no face.
        let gridVertexCount = model.vertexCount - 2
        assertClose(parsed.vertices[gridVertexCount], SIMD3(0.1, 0.2, 0.3))
        for f in parsed.faces {
            XCTAssertLessThan(Int(max(f.0, f.1, f.2)), gridVertexCount)
        }
        XCTAssertEqual(Set(model.faceClasses), [1, 2])
        XCTAssertEqual(model.classesDetected, ["floor", "wall"])
    }

    func testStrayFeaturePointsAreLeftOut() throws {
        // 200 points through a 6 x 3 x 5 m room, and two strays like the messy-room scan's,
        // 12.7 and 49 km out.
        var points: [SIMD3<Float>] = []
        for x in 0..<10 {
            for y in 0..<4 {
                for z in 0..<5 { points.append(SIMD3(Float(x) * 0.6 - 3, Float(y) * 0.8, Float(z) - 2)) }
            }
        }
        points += [SIMD3(12_700, 0, 0), SIMD3(-30_000, 5_000, 38_000)]
        let floor = horizontal(.floor, at: .zero, w: 2, h: 2)
        let model = try XCTUnwrap(PlaneModel.build(planes: [floor], featurePoints: points))
        let planesOnly = try XCTUnwrap(PlaneModel.build(planes: [floor], featurePoints: []))
        XCTAssertEqual(model.vertexCount, planesOnly.vertexCount + 200)
        XCTAssertEqual(model.farPointCount, 2)
    }

    func testNearPointsKeepsPointsWithinTheMinimum() {
        // A tight cloud: 3 x its 95th percentile is under a meter, but 10 m still reaches.
        let cloud: [SIMD3<Float>] = (0..<50).map { SIMD3(Float($0) * 0.01, 0, 0) }
        XCTAssertEqual(PlaneModel.nearPoints(cloud + [SIMD3(8, 0, 0)]).count, 51)
        XCTAssertEqual(PlaneModel.nearPoints(cloud + [SIMD3(8, 0, 0), SIMD3(11, 0, 0)]).count, 51)
        XCTAssertEqual(PlaneModel.nearPoints([]), [])
    }

    func testTrianglesFaceThePlaneNormal() throws {
        let model = try XCTUnwrap(PlaneModel.build(planes: [horizontal(.floor, at: .zero, w: 1, h: 1)],
                                                   featurePoints: []))
        let parsed = MeshParser.parseOBJRaw(from: model.obj)
        for f in parsed.faces.prefix(20) {
            let a = parsed.vertices[Int(f.0)], b = parsed.vertices[Int(f.1)], c = parsed.vertices[Int(f.2)]
            XCTAssertGreaterThan(simd_dot(simd_normalize(simd_cross(b - a, c - a)), SIMD3(0, 1, 0)), 0.99)
        }
    }

    func testGridCoversAConcaveOutline() throws {
        // An L: a 2 m square without one 1 m quadrant, 3 m².
        let outline: [SIMD3<Float>] = [SIMD3(0, 0, 0), SIMD3(2, 0, 0), SIMD3(2, 0, 1),
                                       SIMD3(1, 0, 1), SIMD3(1, 0, 2), SIMD3(0, 0, 2)]
        let l = PlaneSample(id: UUID(), label: .floor, transform: matrix_identity_float4x4, boundary: outline)
        let model = try XCTUnwrap(PlaneModel.build(planes: [l], featurePoints: []))
        let cells = Float(model.faceCount) / 2
        let expected = 3 / (PlaneModel.cellSize * PlaneModel.cellSize)
        XCTAssertEqual(cells, expected, accuracy: expected * 0.02)
        // Nothing in the missing quadrant.
        let parsed = MeshParser.parseOBJRaw(from: model.obj)
        for f in parsed.faces {
            let centroid = (parsed.vertices[Int(f.0)] + parsed.vertices[Int(f.1)] + parsed.vertices[Int(f.2)]) / 3
            XCTAssertFalse(centroid.x > 1.01 && centroid.z > 1.01, "\(centroid)")
        }
    }

    func testNothingToDrawGivesNoModel() {
        XCTAssertNil(PlaneModel.build(planes: [], featurePoints: [SIMD3(0, 0, 0)]))
        XCTAssertNil(PlaneModel.build(planes: [horizontal(.floor, at: .zero, w: 0.1, h: 0.1)], featurePoints: []))
    }

    func testLabelsMatchWhatBuildRecords() throws {
        let planes = [horizontal(.floor, at: .zero, w: 4, h: 4),
                      horizontal(.table, at: SIMD3(1, 0.75, 0), w: 1, h: 1),
                      horizontal(.seat, at: SIMD3(0, 0.4, 0), w: 0.1, h: 0.1),   // too small
                      horizontal(.none, at: SIMD3(0, 1, 0), w: 1, h: 1)]
        let model = try XCTUnwrap(PlaneModel.build(planes: planes, featurePoints: []))
        XCTAssertEqual(PlaneModel.labels(in: planes), model.classesDetected)
        XCTAssertEqual(model.classesDetected, ["floor", "table"])
    }

    // MARK: Phantoms under the floor
    //
    // The first class 2 device scan: a carpet-tile office where ARKit put a second "floor" 44 cm
    // under the real one and a "wall" from 0.09 to 1.6 m below it, both the same carpet at the
    // wrong depth. The room is the 6.8 x 4.4 m main floor at y = 0 here.

    private var mainFloor: PlaneSample { horizontal(.floor, at: SIMD3(0, 0, 0), w: 6.8, h: 4.4) }

    func testPhantomFloorUnderTheFloorIsLeftOut() throws {
        let floor = mainFloor
        let phantom = horizontal(.floor, at: SIMD3(-2, -0.44, 1), w: 2.5, h: 2.1)
        let model = try XCTUnwrap(PlaneModel.build(planes: [floor, phantom], featurePoints: []))
        XCTAssertEqual(model.phantomCount, 1)
        XCTAssertEqual(model.room.surfaces.map(\.id), [floor.id.uuidString])
        let floorOnly = try XCTUnwrap(PlaneModel.build(planes: [floor], featurePoints: []))
        XCTAssertEqual(model.faceCount, floorOnly.faceCount, "no phantom faces in mesh.obj")
        XCTAssertEqual(model.faceClasses.count, model.faceCount)
    }

    func testPhantomWallUnderTheFloorIsLeftOut() throws {
        let phantom = wallFacingPlusZ(.wall, at: SIMD3(0.2, -0.85, 1), w: 0.7, h: 1.5)  // y -1.6..-0.1
        let model = try XCTUnwrap(PlaneModel.build(planes: [mainFloor, phantom], featurePoints: []))
        XCTAssertEqual(model.phantomCount, 1)
        XCTAssertEqual(model.room.surfaces.map(\.category), ["floor"])
    }

    func testPhantomWallReachingTheFloorLineIsLeftOut() throws {
        // The rescan's phantom wall: its top edge came up to 4 cm below the floor.
        let phantom = wallFacingPlusZ(.wall, at: SIMD3(0.15, -0.865, 1.1), w: 0.8, h: 1.65)  // y -1.69..-0.04
        let model = try XCTUnwrap(PlaneModel.build(planes: [mainFloor, phantom], featurePoints: []))
        XCTAssertEqual(model.phantomCount, 1)
        XCTAssertEqual(model.room.surfaces.map(\.category), ["floor"])
    }

    func testLowerFloorBesideTheFloorIsKept() throws {
        // A step down into the next area lies beside the floor, not under it.
        let lower = horizontal(.floor, at: SIMD3(5, -0.2, 0), w: 3, h: 3)
        let model = try XCTUnwrap(PlaneModel.build(planes: [mainFloor, lower], featurePoints: []))
        XCTAssertEqual(model.phantomCount, 0)
        XCTAssertEqual(model.room.surfaces.count, 2)
    }

    func testWallDippingBelowTheFloorIsKept() throws {
        // ARKit's wall planes often run a little past the floor line; only the top counts.
        let wall = wallFacingPlusZ(.wall, at: SIMD3(0, 1.15, -2.2), w: 4, h: 2.5)       // y -0.1..2.4
        let model = try XCTUnwrap(PlaneModel.build(planes: [mainFloor, wall], featurePoints: []))
        XCTAssertEqual(model.phantomCount, 0)
        XCTAssertEqual(Set(model.room.surfaces.map(\.category)), ["floor", "wall"])
    }

    func testFurnitureStandsOnTheLargestFloorNotTheLowest() throws {
        let lowerBeside = horizontal(.floor, at: SIMD3(5, -0.3, 0), w: 1, h: 1)
        let table = horizontal(.table, at: SIMD3(1, 0.75, 0), w: 1.2, h: 0.8)
        let model = try XCTUnwrap(PlaneModel.build(planes: [lowerBeside, mainFloor, table], featurePoints: []))
        let box = try XCTUnwrap(model.room.objects.first)
        XCTAssertEqual(box.dimensions.height, 0.75, accuracy: 1e-4)
        XCTAssertEqual(column(box.transform, 3).y, 0.375, accuracy: 1e-4)
    }

    func testLabelsLeaveOutPhantoms() {
        let phantom = wallFacingPlusZ(.wall, at: SIMD3(0.2, -0.85, 1), w: 0.7, h: 1.5)
        XCTAssertEqual(PlaneModel.labels(in: [mainFloor, phantom]), ["floor"])
    }

    func testReportHasALinePerPlane() throws {
        let desk = horizontal(.none, at: SIMD3(1, 0.74, 0), w: 1, h: 0.9)
        let phantom = horizontal(.floor, at: SIMD3(-2, -0.44, 1), w: 2.5, h: 2.1)
        let model = try XCTUnwrap(PlaneModel.build(planes: [mainFloor, desk, phantom], featurePoints: []))
        XCTAssertEqual(model.report.count, 3)
        XCTAssertTrue(model.report.contains { $0.hasPrefix("none H 0.90 m2") && $0.contains("+0.74..+0.74 over floor") },
                      model.report.joined(separator: "\n"))
        XCTAssertEqual(model.report.filter { $0.contains("PHANTOM") }.count, 1)
    }

    func testClass1MeshIsNotAPlaneModel() {
        XCTAssertFalse(PlaneModel.isPlaneModelOBJ(Data("v 0 0 0\nv 1 0 0\nv 0 1 0\nf 1 2 3\n".utf8)))
    }

    func testFaceClassBytesFollowARMeshClassification() {
        let expected: [SemanticClass: UInt8] = [.none: 0, .wall: 1, .floor: 2, .ceiling: 3, .table: 4,
                                                .seat: 5, .window: 6, .door: 7]
        for (label, byte) in expected {
            XCTAssertEqual(PlaneModel.faceClassByte(label), byte, label.rawValue)
        }
    }

    // MARK: Feature cloud decode

    func testFeatureCloudRoundTrip() throws {
        let pts: [SIMD3<Float>] = [SIMD3(1, 2, 3), SIMD3(-0.5, 0, 4.25)]
        let data = FeaturePointCloudFile.encode(ids: [7, 9], points: pts)
        XCTAssertEqual(FeaturePointCloudFile.decodePoints(data), pts)
        XCTAssertEqual(FeaturePointCloudFile.decodePoints(FeaturePointCloudFile.encode(ids: [], points: [])), [])
    }

    func testFeatureCloudRejectsForeignOrTruncatedData() {
        XCTAssertNil(FeaturePointCloudFile.decodePoints(Data("not a cloud".utf8)))
        let data = FeaturePointCloudFile.encode(ids: [1, 2], points: [SIMD3(1, 2, 3), SIMD3(4, 5, 6)])
        XCTAssertNil(FeaturePointCloudFile.decodePoints(data.dropLast(4)))
    }
}
