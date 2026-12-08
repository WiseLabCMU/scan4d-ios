import SceneKit
import UIKit
import simd

// MARK: - One-sided fills for the room's shell
//
// The SceneKit half of `RoomShell`: a wall, floor or ceiling whose inside is known is filled by
// one quad that faces the inside, so SceneKit's own back-face culling leaves it out when it is
// seen from outside. The outline is a separate geometry and is drawn from both sides as before.
//
// The quad carries its inside direction as its normals, which is what a tap reads back
// (`shellInsideNormal`): a shell surface seen from outside is not drawn, so it is not what a tap
// there means either.

extension MeshPreviewView {

    /// Marks the geometry of a one-sided shell fill. A box fill has no name.
    nonisolated static let shellFillGeometryName = "roomShellFill"

    /// The inside of each of `surfaces`, in order. A surface that is not shell (a door, a
    /// window) gets `.both`: it is filled from every side.
    ///
    /// The capture positions are read only when there is a wall to judge with them.
    nonisolated static func shellSides(of surfaces: [RoomPlanExportData.ExportSurface],
                                       scanDirectory: URL) -> [RoomShell.Side] {
        var shell: [RoomShell.Surface] = []
        var shellIndex: [Int: Int] = [:]
        for (index, surface) in surfaces.enumerated() {
            guard surface.transform.count == 16,
                  let kind = RoomShell.kind(for: SemanticClass.fromSurfaceCategory(surface.category)) else { continue }
            shellIndex[index] = shell.count
            shell.append(RoomShell.Surface(kind: kind, transform: reconstructMatrix(from: surface.transform),
                                           width: surface.dimensions.width, height: surface.dimensions.height))
        }
        guard !shell.isEmpty else { return Array(repeating: .both, count: surfaces.count) }
        let positions = shell.contains { $0.kind == .wall } ? CapturePositions.load(scanDirectory: scanDirectory) : []
        let sides = RoomShell.sides(of: shell, capturePositions: positions)
        return surfaces.indices.map { index in shellIndex[index].map { sides[$0] } ?? .both }
    }

    /// The fill of a shell surface whose inside is `inside` (`.front` or `.back`): one quad on
    /// the rectangle's own plane, its front face toward the room. `dimensions` and `transform`
    /// are the label box's, as for `buildOrientedBoxFillGeometry`.
    nonisolated static func buildShellFillGeometry(dimensions: SIMD3<Float>, transform: simd_float4x4,
                                                   color: SIMD4<Float>, opacity: CGFloat,
                                                   inside: RoomShell.Side) -> SCNGeometry {
        let halfX = dimensions.x / 2, halfY = dimensions.y / 2
        let corners = [SIMD4(-halfX, -halfY, 0, 1), SIMD4(halfX, -halfY, 0, 1),
                       SIMD4(halfX, halfY, 0, 1), SIMD4(-halfX, halfY, 0, 1)].map { corner -> SIMD3<Float> in
            let placed = transform * corner
            return SIMD3(placed.x, placed.y, placed.z)
        }
        let axis = SIMD3(transform.columns.2.x, transform.columns.2.y, transform.columns.2.z)
        let length = simd_length(axis)
        let forward = length > 1e-6 ? axis / length : SIMD3<Float>(0, 0, 1)
        let insideNormal = inside == .back ? -forward : forward

        // Counter-clockwise seen from the inside, whatever the transform's handedness.
        let facing = simd_cross(corners[1] - corners[0], corners[2] - corners[0])
        let indices: [UInt32] = simd_dot(facing, insideNormal) >= 0 ? [0, 1, 2, 0, 2, 3] : [0, 2, 1, 0, 3, 2]

        let vertexSource = SCNGeometrySource(vertices: corners.map { SCNVector3($0.x, $0.y, $0.z) })
        let normal = SCNVector3(insideNormal.x, insideNormal.y, insideNormal.z)
        let normalSource = SCNGeometrySource(normals: Array(repeating: normal, count: corners.count))
        let element = SCNGeometryElement(
            data: Data(bytes: indices, count: indices.count * MemoryLayout<UInt32>.size),
            primitiveType: .triangles, primitiveCount: 2, bytesPerIndex: MemoryLayout<UInt32>.size)

        let geometry = SCNGeometry(sources: [vertexSource, normalSource], elements: [element])
        geometry.name = shellFillGeometryName
        let material = SCNMaterial()
        material.lightingModel = .constant
        material.diffuse.contents = UIColor(red: CGFloat(color.x), green: CGFloat(color.y),
                                            blue: CGFloat(color.z), alpha: opacity)
        // One side only: from outside the room the fill is culled and the view goes through.
        material.isDoubleSided = false
        material.cullMode = .back
        material.blendMode = .alpha
        material.writesToDepthBuffer = true
        material.readsFromDepthBuffer = true
        geometry.materials = [material]
        return geometry
    }

    /// The direction from a one-sided shell fill into its room, in the geometry's own space;
    /// nil for any other geometry (a box fill, an outline, the mesh).
    nonisolated static func shellInsideNormal(ofGeometry geometry: SCNGeometry?) -> SIMD3<Float>? {
        guard let geometry, geometry.name == shellFillGeometryName,
              let source = geometry.sources(for: .normal).first,
              source.vectorCount > 0, source.usesFloatComponents,
              source.bytesPerComponent == MemoryLayout<Float32>.size, source.componentsPerVector >= 3 else { return nil }
        let step = MemoryLayout<Float32>.size
        let data = source.data
        guard data.count >= source.dataOffset + 3 * step else { return nil }
        let values = (0..<3).map { component in
            data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: source.dataOffset + component * step, as: Float32.self) }
        }
        return SIMD3(values[0], values[1], values[2])
    }

    /// The same direction in the scene's world space, for the node that draws the fill.
    @MainActor
    static func shellInsideNormal(of node: SCNNode) -> SIMD3<Float>? {
        guard let local = shellInsideNormal(ofGeometry: node.geometry) else { return nil }
        let world = node.simdConvertVector(local, to: nil)
        let length = simd_length(world)
        return length > 1e-6 ? world / length : nil
    }

    /// The direction a tap at `point` looks along, from the camera into the scene. Zero when the
    /// view cannot say (no camera yet).
    @MainActor
    static func tapRayDirection(in view: SCNView, at point: CGPoint) -> SIMD3<Float> {
        let near = view.unprojectPoint(SCNVector3(Float(point.x), Float(point.y), 0))
        let far = view.unprojectPoint(SCNVector3(Float(point.x), Float(point.y), 1))
        let ray = SIMD3(far.x - near.x, far.y - near.y, far.z - near.z)
        let length = simd_length(ray)
        return length > 1e-6 && length.isFinite ? ray / length : .zero
    }
}
