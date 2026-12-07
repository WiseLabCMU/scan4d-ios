// swiftlint:disable identifier_name large_tuple
// Plane geometry: short vector names (x, y, n, u, v) are the math's own notation.
import Foundation
import simd
#if canImport(ARKit)
import ARKit
#endif

// MARK: - Class 2 plane model (labelled planes + feature points)

/// One ARKit plane, by value: everything `PlaneModel` reads from an `ARPlaneAnchor`, so the
/// builder is testable in the Simulator with hand-made planes.
nonisolated struct PlaneSample: Sendable {
    /// The anchor's identifier: the `id` of its entry in `roomplan.json`.
    let id: UUID
    /// ARKit's label for the plane; `.none` when ARKit did not (or could not) classify it.
    let label: SemanticClass
    /// Anchor-to-world transform. The plane lies in the anchor's local XZ; local +Y is its normal.
    let transform: simd_float4x4
    /// The plane's outline in anchor-local coordinates (y = 0), as
    /// `ARPlaneGeometry.boundaryVertices`.
    let boundary: [SIMD3<Float>]
    /// `ARPlaneAnchor.planeExtent.rotationOnYAxis`: turns the local X axis onto the extent's long
    /// side, which is the axis a horizontal plane's box is aligned to.
    var extentRotation: Float = 0
}

#if canImport(ARKit)
extension PlaneSample {
    /// A sample from a live anchor. Reads the anchor's geometry once (ARKit bridges a fresh array
    /// on every property access).
    nonisolated init(anchor: ARPlaneAnchor) {
        let label: SemanticClass
        switch anchor.classification {
        case .wall:    label = .wall
        case .floor:   label = .floor
        case .ceiling: label = .ceiling
        case .table:   label = .table
        case .seat:    label = .seat
        case .door:    label = .door
        case .window:  label = .window
        default:       label = .none
        }
        self.init(id: anchor.identifier, label: label, transform: anchor.transform,
                  boundary: anchor.geometry.boundaryVertices,
                  extentRotation: anchor.planeExtent.rotationOnYAxis)
    }
}
#endif

/// What a class 2 capture saves in place of the LiDAR mesh and RoomPlan's room, in the SAME files
/// and formats class 1 uses, so every reader (the preview, Post-process, export, the server) takes
/// it with no schema change:
///
/// - `mesh.obj`: every plane's outline filled with a regular grid of triangles (fine enough for
///   per-vertex photo color), then the world map's feature points as vertices with no faces.
///   Readers that draw faces see the planes; readers that take vertices also get the points.
/// - `face_classes.bin`: one byte per face, the plane's ARKit label in `ARMeshClassification`'s
///   numbering (the two enums share their cases).
/// - `roomplan.json`: each classified plane as a RoomPlan-style box, `source: "arkit_planes"`.
///   Walls, floors, doors and windows are surfaces; tables and seats are objects (`table`,
///   `chair`) standing on the floor; ceilings are surfaces of category `unknown`, since the
///   schema has no ceiling (their label survives in `face_classes.bin`).
///
/// Everything is in the capture's raw world frame, the frame of `cameras/` and the world map.
nonisolated struct PlaneModel {
    let obj: Data
    let vertexCount: Int
    let faceCount: Int
    let faceClasses: Data
    let room: RoomPlanExportData
    /// The labels found (`SemanticClass` raw values), for `semantic_classes_detected`.
    let classesDetected: Set<String>

    /// `roomplan.json`'s `source` for a class 2 room.
    static let roomSource = "arkit_planes"

    /// First line of a class 2 `mesh.obj`. The preview draws a mesh's face-less vertices as points
    /// only under this header: in a class 1 mesh such vertices are what the privacy filter cut the
    /// faces from (people), and must stay invisible.
    static let objHeader = "# scan4d class 2: arkit planes + feature points\n"

    /// Whether `obj` is a class 2 plane model (starts with `objHeader`).
    static func isPlaneModelOBJ(_ obj: Data) -> Bool {
        obj.starts(with: Data(objHeader.utf8))
    }

    /// Grid spacing of the plane triangles: fine enough that per-vertex photo color reads as a
    /// picture of the wall, coarse enough to keep a room to a few tens of thousands of vertices.
    static let cellSize: Float = 0.05
    /// Ceiling on grid vertices. A larger plane area coarsens the grid instead.
    static let maxGridVertices = 150_000
    /// Planes smaller than this (m²) are left out: early, unstable detections.
    static let minPlaneArea: Float = 0.05
    /// A plane is vertical when its normal is within this many degrees of the horizon.
    static let verticalToleranceDeg: Float = 20
    /// An object box shorter than this has no floor under it worth trusting: it becomes a slab.
    static let minObjectHeight: Float = 0.1
    /// Height of the slab drawn for a table or seat with no floor plane below it.
    static let slabHeight: Float = 0.05

    // MARK: Build

    /// The model for `planes` plus `featurePoints`. Nil when no plane is large enough to draw:
    /// the scan then saves with the empty mesh it always had.
    static func build(planes: [PlaneSample], featurePoints: [SIMD3<Float>]) -> PlaneModel? {
        let framed = planes.compactMap(FramedPlane.init(sample:)).filter { $0.area >= minPlaneArea }
        guard !framed.isEmpty else { return nil }

        let totalArea = framed.reduce(0) { $0 + $1.area }
        let cell = max(cellSize, sqrt(totalArea / Float(maxGridVertices)))

        var obj = Data()
        obj.append(contentsOf: objHeader.utf8)
        var faceLines = Data()
        var classes = Data()
        var vertexCount = 0
        var faceCount = 0
        for plane in framed {
            let grid = plane.grid(cell: cell)
            guard !grid.faces.isEmpty else { continue }
            for v in grid.vertices {
                obj.append(contentsOf: "v \(v.x) \(v.y) \(v.z)\n".utf8)
            }
            let classByte = faceClassByte(plane.sample.label)
            for f in grid.faces {
                // OBJ indices are 1-based and global.
                faceLines.append(contentsOf: "f \(f.0 + vertexCount + 1) \(f.1 + vertexCount + 1) \(f.2 + vertexCount + 1)\n".utf8)
                classes.append(classByte)
            }
            vertexCount += grid.vertices.count
            faceCount += grid.faces.count
        }
        guard faceCount > 0 else { return nil }
        for p in featurePoints where p.x.isFinite && p.y.isFinite && p.z.isFinite {
            obj.append(contentsOf: "v \(p.x) \(p.y) \(p.z)\n".utf8)
            vertexCount += 1
        }
        obj.append(faceLines)

        let floorY = framed.filter { $0.sample.label == .floor && !$0.isVertical }
            .map(\.center.y).min()
        var surfaces: [RoomPlanExportData.ExportSurface] = []
        var objects: [RoomPlanExportData.ExportObject] = []
        for plane in framed {
            if let s = plane.exportSurface() { surfaces.append(s) }
            if let o = plane.exportObject(floorY: floorY) { objects.append(o) }
        }
        let room = RoomPlanExportData(version: 1, source: roomSource, surfaces: surfaces, objects: objects)
        let detected = Set(framed.map(\.sample.label).filter { $0 != .none }.map(\.rawValue))
        return PlaneModel(obj: obj, vertexCount: vertexCount, faceCount: faceCount,
                          faceClasses: classes, room: room, classesDetected: detected)
    }

    /// The labels `build` would record for `planes` (`SemanticClass` raw values): classified
    /// planes large enough to keep. Cheap (no triangulation), for the Stop tap's metadata snapshot.
    static func labels(in planes: [PlaneSample]) -> Set<String> {
        Set(planes.compactMap(FramedPlane.init(sample:))
            .filter { $0.area >= minPlaneArea && $0.sample.label != .none }
            .map(\.sample.label.rawValue))
    }

    /// `ARMeshClassification`'s raw value for a plane label (none 0, wall 1, floor 2, ceiling 3,
    /// table 4, seat 5, window 6, door 7): the byte `face_classes.bin` stores per face.
    static func faceClassByte(_ label: SemanticClass) -> UInt8 {
        switch label {
        case .wall:    return 1
        case .floor:   return 2
        case .ceiling: return 3
        case .table:   return 4
        case .seat:    return 5
        case .window:  return 6
        case .door:    return 7
        case .none, .fixture: return 0
        }
    }

    /// The model encoded as `roomplan.json` writes it (same encoder settings as the exporter).
    func roomJSON() -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try? encoder.encode(room)
    }
}

// MARK: - One plane in world space

/// A plane resolved into a world-space frame: `x` and `y` span it, `normal` = x × y, and the
/// outline is in (x, y) coordinates about `origin`. Walls get x along the horizon and y up, which
/// is the frame RoomPlan gives its wall surfaces; horizontal planes get x along their extent's long
/// side.
nonisolated struct FramedPlane {
    let sample: PlaneSample
    let origin: SIMD3<Float>
    let x: SIMD3<Float>
    let y: SIMD3<Float>
    let normal: SIMD3<Float>
    let isVertical: Bool
    /// The outline in plane coordinates.
    let outline: [SIMD2<Float>]
    let lo: SIMD2<Float>
    let hi: SIMD2<Float>

    var area: Float { abs(Self.polygonArea(outline)) }
    /// The centre of the outline's bounding rectangle, in world space.
    var center: SIMD3<Float> { origin + x * ((lo.x + hi.x) / 2) + y * ((lo.y + hi.y) / 2) }
    var size: SIMD2<Float> { hi - lo }

    init?(sample: PlaneSample) {
        guard sample.boundary.count >= 3 else { return nil }
        let m = sample.transform
        let rot = simd_float3x3(SIMD3(m.columns.0.x, m.columns.0.y, m.columns.0.z),
                                SIMD3(m.columns.1.x, m.columns.1.y, m.columns.1.z),
                                SIMD3(m.columns.2.x, m.columns.2.y, m.columns.2.z))
        var n = rot * SIMD3<Float>(0, 1, 0)
        guard simd_length(n) > 1e-6 else { return nil }
        n = simd_normalize(n)
        let up = SIMD3<Float>(0, 1, 0)
        let vertical = abs(n.y) <= sin(PlaneModel.verticalToleranceDeg * .pi / 180)
        var xAxis: SIMD3<Float>
        if vertical {
            xAxis = simd_cross(up, n)
        } else {
            // Faces the room: a ceiling's normal points down, everything else horizontal points up.
            let wantUp = sample.label != .ceiling
            if (n.y > 0) != wantUp { n = -n }
            let spin = simd_quatf(angle: sample.extentRotation, axis: SIMD3(0, 1, 0))
            xAxis = rot * spin.act(SIMD3(1, 0, 0))
            xAxis -= n * simd_dot(xAxis, n)
        }
        guard simd_length(xAxis) > 1e-6 else { return nil }
        xAxis = simd_normalize(xAxis)
        let yAxis = simd_normalize(simd_cross(n, xAxis))
        let o = SIMD3(m.columns.3.x, m.columns.3.y, m.columns.3.z)
        let outline = sample.boundary.map { local -> SIMD2<Float> in
            let w4 = m * SIMD4<Float>(local, 1)
            let d = SIMD3(w4.x, w4.y, w4.z) - o
            return SIMD2(simd_dot(d, xAxis), simd_dot(d, yAxis))
        }
        self.sample = sample
        self.origin = o
        self.x = xAxis
        self.y = yAxis
        self.normal = n
        self.isVertical = vertical
        self.outline = outline
        self.lo = outline.reduce(SIMD2(repeating: .greatestFiniteMagnitude)) { simd_min($0, $1) }
        self.hi = outline.reduce(SIMD2(repeating: -.greatestFiniteMagnitude)) { simd_max($0, $1) }
    }

    // MARK: Triangles

    /// A regular grid over the outline: every cell whose centre lies inside it, as two triangles
    /// wound so their normal is the plane's. Vertices are shared between neighbouring cells.
    func grid(cell: Float) -> (vertices: [SIMD3<Float>], faces: [(Int, Int, Int)]) {
        let cols = max(1, Int(ceil(size.x / cell)))
        let rows = max(1, Int(ceil(size.y / cell)))
        var index: [Int: Int] = [:]
        var vertices: [SIMD3<Float>] = []
        var faces: [(Int, Int, Int)] = []
        func vertex(_ c: Int, _ r: Int) -> Int {
            let key = r * (cols + 1) + c
            if let i = index[key] { return i }
            let u = min(lo.x + Float(c) * cell, hi.x)
            let v = min(lo.y + Float(r) * cell, hi.y)
            vertices.append(origin + x * u + y * v)
            index[key] = vertices.count - 1
            return vertices.count - 1
        }
        for r in 0..<rows {
            for c in 0..<cols {
                let centre = SIMD2(min(lo.x + (Float(c) + 0.5) * cell, hi.x),
                                   min(lo.y + (Float(r) + 0.5) * cell, hi.y))
                guard Self.contains(outline, centre) else { continue }
                let a = vertex(c, r), b = vertex(c + 1, r), d = vertex(c + 1, r + 1), e = vertex(c, r + 1)
                // (x, y) is right-handed about the normal, so counter-clockwise in (u, v) faces it.
                faces.append((a, b, d))
                faces.append((a, d, e))
            }
        }
        return (vertices, faces)
    }

    /// Even-odd point-in-polygon test.
    static func contains(_ polygon: [SIMD2<Float>], _ p: SIMD2<Float>) -> Bool {
        var inside = false
        var j = polygon.count - 1
        for i in polygon.indices {
            let a = polygon[i], b = polygon[j]
            if (a.y > p.y) != (b.y > p.y),
               p.x < (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x {
                inside.toggle()
            }
            j = i
        }
        return inside
    }

    /// Signed shoelace area.
    static func polygonArea(_ polygon: [SIMD2<Float>]) -> Float {
        var sum: Float = 0
        var j = polygon.count - 1
        for i in polygon.indices {
            sum += polygon[j].x * polygon[i].y - polygon[i].x * polygon[j].y
            j = i
        }
        return sum / 2
    }

    // MARK: roomplan.json entries

    /// The schema's surface category for this plane, or nil when it is not a surface (or ARKit's
    /// label disagrees with the plane's orientation).
    var surfaceCategory: String? {
        switch sample.label {
        case .wall, .door, .window: return isVertical ? sample.label.rawValue : nil
        case .floor:                return isVertical ? nil : "floor"
        case .ceiling:              return isVertical ? nil : "unknown"
        default:                    return nil
        }
    }

    /// The schema's object category for this plane, or nil when it is not an object.
    var objectCategory: String? {
        guard !isVertical else { return nil }
        switch sample.label {
        case .table: return "table"
        case .seat:  return "chair"
        default:     return nil
        }
    }

    func exportSurface() -> RoomPlanExportData.ExportSurface? {
        guard let category = surfaceCategory else { return nil }
        let c = center
        return RoomPlanExportData.ExportSurface(
            id: sample.id.uuidString, category: category,
            dimensions: RoomPlanExportData.Dimensions(width: size.x, height: size.y, depth: 0),
            transform: Self.flatten(x: x, y: y, z: normal, origin: c),
            confidence: "unknown")
    }

    /// A box standing on the floor whose top is this plane (a table top, a seat), aligned to the
    /// plane's x. With no floor plane at least `minObjectHeight` below, a thin slab at the plane.
    func exportObject(floorY: Float?) -> RoomPlanExportData.ExportObject? {
        guard let category = objectCategory else { return nil }
        let top = center.y
        let bottom: Float
        if let f = floorY, top - f >= PlaneModel.minObjectHeight {
            bottom = f
        } else {
            bottom = top - PlaneModel.slabHeight
        }
        let up = SIMD3<Float>(0, 1, 0)
        var bx = x - up * simd_dot(x, up)
        bx = simd_length(bx) > 1e-6 ? simd_normalize(bx) : SIMD3(1, 0, 0)
        let bz = simd_cross(bx, up)
        // Footprint in (bx, bz): the plane's extents measured along the box axes.
        // Explicit types and no local named like a property: the CI compiler (Xcode 26) reports
        // a circular reference and gives up type-checking otherwise.
        let planeOrigin: SIMD3<Float> = origin, planeX: SIMD3<Float> = x, planeY: SIMD3<Float> = y
        let corners: [SIMD3<Float>] = outline.map { planeOrigin + planeX * $0.x + planeY * $0.y }
        let us: [Float] = corners.map { simd_dot($0, bx) }
        let ws: [Float] = corners.map { simd_dot($0, bz) }
        guard let uMin = us.min(), let uMax = us.max(), let wMin = ws.min(), let wMax = ws.max() else { return nil }
        let mid: SIMD3<Float> = bx * ((uMin + uMax) / 2) + bz * ((wMin + wMax) / 2)
        let boxCenter = SIMD3<Float>(mid.x, (top + bottom) / 2, mid.z)
        let dimensions = RoomPlanExportData.Dimensions(width: uMax - uMin, height: top - bottom,
                                                       depth: wMax - wMin)
        return RoomPlanExportData.ExportObject(
            id: sample.id.uuidString, category: category, dimensions: dimensions,
            transform: Self.flatten(x: bx, y: up, z: bz, origin: boxCenter),
            confidence: "unknown")
    }

    /// Column-major 16 floats, the `roomplan.json` convention: col0 = x, col1 = y, col2 = z
    /// (a surface's normal), col3 = centre.
    static func flatten(x: SIMD3<Float>, y: SIMD3<Float>, z: SIMD3<Float>, origin: SIMD3<Float>) -> [Float] {
        [x.x, x.y, x.z, 0, y.x, y.y, y.z, 0, z.x, z.y, z.z, 0, origin.x, origin.y, origin.z, 1]
    }
}
