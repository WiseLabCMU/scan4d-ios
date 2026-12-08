import XCTest
import SceneKit
import UIKit
import simd
@testable import scan4d_ios

/// The SceneKit half of `RoomShell`: the one-sided fill, what a tap makes of it, and the whole
/// label build from a scan's files. The side rule itself is in `RoomShellTests`.
final class RoomShellSceneTests: XCTestCase {

    // MARK: - The fill

    func testShellFill_isOneQuadThatFacesTheInside() throws {
        let transform = RoomShellFixture.wallTransform(from: SIMD2(0, 0), to: SIMD2(4, 0))
        let forward = SIMD3(transform.columns.2.x, transform.columns.2.y, transform.columns.2.z)
        for (side, expected) in [(RoomShell.Side.front, forward), (.back, -forward)] {
            let geometry = MeshPreviewView.buildShellFillGeometry(
                dimensions: SIMD3(4, 2.5, 0), transform: transform,
                color: SIMD4(0.2, 0.4, 1, 1), opacity: 0.75, inside: side)
            XCTAssertEqual(geometry.elements.first?.primitiveCount, 2)
            XCTAssertEqual(geometry.firstMaterial?.isDoubleSided, false)
            let inside = try XCTUnwrap(MeshPreviewView.shellInsideNormal(ofGeometry: geometry))
            XCTAssertEqual(simd_dot(inside, expected), 1, accuracy: 1e-4)

            // The first triangle's own winding has to agree, or SceneKit culls the wrong side.
            let corners = try vertices(of: geometry)
            let order = try indices(of: geometry)
            let facing = simd_cross(corners[order[1]] - corners[order[0]], corners[order[2]] - corners[order[0]])
            XCTAssertGreaterThan(simd_dot(simd_normalize(facing), expected), 0.99)
            // The fill keeps the alpha a restyle reads back.
            let alpha = (geometry.firstMaterial?.diffuse.contents as? UIColor)?.cgColor.alpha
            XCTAssertEqual(try XCTUnwrap(alpha), 0.75, accuracy: 1e-3)
        }
    }

    func testInsideNormal_followsTheNodeIntoTheWorld_andOnlyShellFillsHaveOne() throws {
        let geometry = MeshPreviewView.buildShellFillGeometry(
            dimensions: SIMD3(4, 2.5, 0), transform: matrix_identity_float4x4,
            color: SIMD4(0.2, 0.4, 1, 1), opacity: 0.75, inside: .front)
        let parent = SCNNode()
        parent.simdOrientation = simd_quatf(angle: .pi / 2, axis: SIMD3(0, 1, 0))   // +z becomes +x
        let node = SCNNode(geometry: geometry)
        parent.addChildNode(node)
        let world = try XCTUnwrap(MeshPreviewView.shellInsideNormal(of: node))
        XCTAssertEqual(world.x, 1, accuracy: 1e-4)

        XCTAssertNil(MeshPreviewView.shellInsideNormal(of: SCNNode(geometry: SCNBox(width: 1, height: 1, length: 1, chamferRadius: 0))))
        XCTAssertNil(MeshPreviewView.shellInsideNormal(of: SCNNode()))
    }

    // MARK: - A tap

    /// A view looking down -z from (0, 0, 5) at a wall on z = 0 whose inside is `wallInside`,
    /// with a table box 2 m behind the wall.
    @MainActor
    private func makeTapScene(wallInside: RoomShell.Side) -> SCNView {
        let view = SCNView(frame: CGRect(x: 0, y: 0, width: 200, height: 200))
        let scene = SCNScene()
        view.scene = scene
        let camera = SCNNode()
        camera.camera = SCNCamera()
        camera.simdPosition = SIMD3(0, 0, 5)
        scene.rootNode.addChildNode(camera)
        view.pointOfView = camera

        // The wall's own normal is +z (identity transform): `.front` puts the room, and the
        // camera, on its +z side.
        let wall = SCNNode(geometry: MeshPreviewView.buildShellFillGeometry(
            dimensions: SIMD3(4, 2.5, 0), transform: matrix_identity_float4x4,
            color: SIMD4(0.2, 0.4, 1, 1), opacity: 0.75, inside: wallInside))
        wall.name = RoomPlanCategory.wall.rawValue
        scene.rootNode.addChildNode(wall)

        let table = SCNNode(geometry: SCNBox(width: 1, height: 1, length: 1, chamferRadius: 0))
        table.name = RoomPlanCategory.table.rawValue
        table.simdPosition = SIMD3(0, 0, -2)
        scene.rootNode.addChildNode(table)
        return view
    }

    /// Resolves a tap in the middle of `view` once it is on screen: `SCNView.hitTest` returns
    /// nothing for a view that has never been in a window and drawn.
    @MainActor
    private func tapMiddle(of view: SCNView) throws -> TappedSemanticLabel? {
        let window = try XCTUnwrap(UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.keyWindow }.first, "the tests run inside the app")
        window.addSubview(view)
        defer { view.removeFromSuperview() }
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        return MeshPreviewView.resolveSemanticTap(
            in: view, at: CGPoint(x: view.bounds.midX, y: view.bounds.midY), hiddenLabels: [], confidence: [:])
    }

    @MainActor
    func testTap_fromInsideNamesTheWall_fromOutsideWhatIsBehindIt() throws {
        let fromInside = try tapMiddle(of: makeTapScene(wallInside: .front))
        XCTAssertEqual(fromInside?.category, .wall)

        let fromOutside = try tapMiddle(of: makeTapScene(wallInside: .back))
        XCTAssertEqual(fromOutside?.category, .table, "the tap goes through a wall met from outside")
    }

    // MARK: - The whole build, from a scan's files

    /// A 4 by 3 m room on disk: four walls, a floor, a door in one wall and a table, scanned
    /// from inside when `scanned`.
    private func makeScanDirectory(scanned: Bool) throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("shell_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        func flat(_ matrix: simd_float4x4) -> [Float] {
            [matrix.columns.0, matrix.columns.1, matrix.columns.2, matrix.columns.3].flatMap { [$0.x, $0.y, $0.z, $0.w] }
        }
        func surface(_ category: String, _ transform: simd_float4x4, _ width: Float, _ height: Float)
            -> RoomPlanExportData.ExportSurface {
            RoomPlanExportData.ExportSurface(
                id: UUID().uuidString, category: category,
                dimensions: RoomPlanExportData.Dimensions(width: width, height: height, depth: 0),
                transform: flat(transform), confidence: "high")
        }
        let corners = [SIMD2<Float>(0, 0), SIMD2(4, 0), SIMD2(4, 3), SIMD2(0, 3)]
        var surfaces = corners.indices.map { index -> RoomPlanExportData.ExportSurface in
            let start = corners[index], end = corners[(index + 1) % 4]
            return surface("wall", RoomShellFixture.wallTransform(from: start, to: end), simd_distance(start, end), 2.5)
        }
        // The floor's rectangle lies in its own XY plane; its normal here points down.
        let lying = simd_float4x4(SIMD4(1, 0, 0, 0), SIMD4(0, 0, 1, 0), SIMD4(0, -1, 0, 0), SIMD4(2, 0, 1.5, 1))
        surfaces.append(surface("floor", lying, 4, 3))
        surfaces.append(surface("door", RoomShellFixture.wallTransform(from: SIMD2(1, 0), to: SIMD2(2, 0), height: 2), 1, 2))
        var tablePlace = matrix_identity_float4x4
        tablePlace.columns.3 = SIMD4(2, 0.4, 1.5, 1)
        let table = RoomPlanExportData.ExportObject(
            id: UUID().uuidString, category: "table",
            dimensions: RoomPlanExportData.Dimensions(width: 1, height: 0.8, depth: 0.6),
            transform: flat(tablePlace), confidence: "high")
        let room = RoomPlanExportData(version: 1, source: "test", surfaces: surfaces, objects: [table])
        try JSONEncoder().encode(room).write(to: directory.appendingPathComponent("roomplan.json"))

        if scanned {
            let frames = RoomShellFixture.positions(minX: 0.5, maxX: 3.5, minZ: 0.5, maxZ: 2.5).map { position in
                ["transform_matrix": [[1, 0, 0, position.x], [0, 1, 0, position.y], [0, 0, 1, position.z], [0, 0, 0, 1]]]
            }
            let poses: [String: Any] = ["transform_layout": "row-major", "frames": frames]
            let rawData = directory.appendingPathComponent("raw_data")
            try FileManager.default.createDirectory(at: rawData, withIntermediateDirectories: true)
            try JSONSerialization.data(withJSONObject: poses).write(to: rawData.appendingPathComponent("transforms.json"))
        }
        return directory
    }

    func testBuiltLabels_openTheShellAndNothingElse() throws {
        let directory = try makeScanDirectory(scanned: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let result = try XCTUnwrap(MeshPreviewView.buildRoomPlanOutlines(scanDirectoryURL: directory))
        let middle = SIMD3<Float>(2, 1.25, 1.5)

        let wallFills = result.outlineNodes.filter { $0.category == .wall }
        XCTAssertEqual(wallFills.count, 4)
        for wall in wallFills {
            let inside = try XCTUnwrap(MeshPreviewView.shellInsideNormal(ofGeometry: wall.fillGeometry))
            let center = try vertices(of: wall.fillGeometry).reduce(.zero, +) / 4
            XCTAssertGreaterThan(simd_dot(inside, middle - center), 0, "each wall's fill faces the room")
            // The outline is untouched: all twelve edges, drawn from both sides.
            XCTAssertEqual(wall.geometry.elements.first?.primitiveCount, 12)
            XCTAssertEqual(wall.geometry.firstMaterial?.isDoubleSided, true)
        }

        let floor = try XCTUnwrap(result.outlineNodes.first { $0.category == .floor })
        let floorInside = try XCTUnwrap(MeshPreviewView.shellInsideNormal(ofGeometry: floor.fillGeometry))
        XCTAssertEqual(floorInside.y, 1, accuracy: 1e-4, "a floor is filled from above")

        for other in result.outlineNodes where other.category == .door || other.category == .table {
            XCTAssertNil(MeshPreviewView.shellInsideNormal(ofGeometry: other.fillGeometry), "\(String(describing: other.category))")
            XCTAssertEqual(other.fillGeometry.firstMaterial?.isDoubleSided, true)
        }
    }

    func testBuiltLabels_withNoCapturePositions_wallsStayAsTheyWere() throws {
        let directory = try makeScanDirectory(scanned: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let result = try XCTUnwrap(MeshPreviewView.buildRoomPlanOutlines(scanDirectoryURL: directory))
        for wall in result.outlineNodes where wall.category == .wall {
            XCTAssertNil(MeshPreviewView.shellInsideNormal(ofGeometry: wall.fillGeometry))
            XCTAssertEqual(wall.fillGeometry.firstMaterial?.isDoubleSided, true)
            XCTAssertEqual(wall.fillGeometry.elements.first?.primitiveCount, 12, "the box fill")
        }
        // The floor needs no positions.
        let floor = try XCTUnwrap(result.outlineNodes.first { $0.category == .floor })
        XCTAssertNotNil(MeshPreviewView.shellInsideNormal(ofGeometry: floor.fillGeometry))
    }

    // MARK: - Reading a geometry back

    private func vertices(of geometry: SCNGeometry) throws -> [SIMD3<Float>] {
        let source = try XCTUnwrap(geometry.sources(for: .vertex).first)
        return (0..<source.vectorCount).map { index in
            let offset = source.dataOffset + index * source.dataStride
            let values = (0..<3).map { component in
                source.data.withUnsafeBytes {
                    $0.loadUnaligned(fromByteOffset: offset + component * MemoryLayout<Float32>.size, as: Float32.self)
                }
            }
            return SIMD3(values[0], values[1], values[2])
        }
    }

    private func indices(of geometry: SCNGeometry) throws -> [Int] {
        let element = try XCTUnwrap(geometry.elements.first)
        XCTAssertEqual(element.bytesPerIndex, MemoryLayout<UInt32>.size)
        return (0..<element.primitiveCount * 3).map { index in
            Int(element.data.withUnsafeBytes {
                $0.loadUnaligned(fromByteOffset: index * MemoryLayout<UInt32>.size, as: UInt32.self)
            })
        }
    }
}
