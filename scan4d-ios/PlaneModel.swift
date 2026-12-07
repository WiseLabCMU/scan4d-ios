// swiftlint:disable identifier_name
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
    /// Whether `label` is one ARKit gave the plane earlier and has since dropped (`PlaneLabels`).
    var labelKept = false
}

#if canImport(ARKit)
extension PlaneSample {
    /// A sample from a live anchor. Reads the anchor's geometry once (ARKit bridges a fresh array
    /// on every property access).
    nonisolated init(anchor: ARPlaneAnchor) {
        self.init(id: anchor.identifier, label: Self.label(anchor.classification), transform: anchor.transform,
                  boundary: anchor.geometry.boundaryVertices,
                  extentRotation: anchor.planeExtent.rotationOnYAxis)
    }

    /// The app's label for ARKit's plane classification; `.none` when ARKit has none. Shared by the
    /// saved model and the live plane view, so the two always agree.
    nonisolated static func label(_ classification: ARPlaneAnchor.Classification) -> SemanticClass {
        switch classification {
        case .wall:    return .wall
        case .floor:   return .floor
        case .ceiling: return .ceiling
        case .table:   return .table
        case .seat:    return .seat
        case .door:    return .door
        case .window:  return .window
        default:       return .none
        }
    }
}
#endif

/// What a class 2 capture saves in place of the LiDAR mesh and RoomPlan's room, in the SAME files
/// and formats class 1 uses, so every reader (the preview, Post-process, export, the server) takes
/// it with no schema change:
///
/// - `mesh.obj`: every plane's outline filled with a regular grid of triangles (fine enough for
///   per-vertex photo color), then the world map's feature points as vertices with no faces,
///   less the strays far out from the rest (`nearPoints`). Readers that draw faces see the planes;
///   readers that take vertices also get the points.
/// - `face_classes.bin`: one byte per face, the plane's ARKit label in `ARMeshClassification`'s
///   numbering (the two enums share their cases).
/// - `roomplan.json`: each classified plane as a RoomPlan-style box, `source: "arkit_planes"`.
///   Walls, floors, doors and windows are surfaces; tables and seats are objects (`table`,
///   `chair`) standing on the floor; ceilings are surfaces of category `unknown`, since the
///   schema has no ceiling (their label survives in `face_classes.bin`).
///
/// Planes that ARKit put under the floor are left out of all three (`FramedPlane.isPhantom`).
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
    /// How many planes were left out as phantoms under the floor.
    let phantomCount: Int
    /// How many feature points were left out: strays far from the rest, or not finite (`nearPoints`).
    let farPointCount: Int
    /// One line per plane, kept or left out, for the diagnostics log (`describe(_:floorY:phantom:)`).
    let report: [String]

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
    /// A point of a plane is below the main floor when it is at least this far (m) under it
    /// (`FramedPlane.isPhantom`).
    static let phantomDepthMargin: Float = 0.05
    /// A phantom has at least this share of its points below the main floor...
    static let phantomBelowShare: Float = 0.5
    /// ...and at least this share both below it and right under its outline.
    static let phantomFloorOverlap: Float = 0.25
    /// Spacing (m) of the points those shares are measured on.
    static let phantomSampleCell: Float = 0.2
    /// A feature point farther from the middle of the cloud than this many times the distance
    /// that 95% of the points are within is a stray (`nearPoints`)...
    static let farPointSpread: Float = 3
    /// ...unless it is within this many meters of the middle.
    static let farPointMinimum: Float = 10

    // MARK: Which planes are kept

    /// The planes a model is built from, sorted.
    struct PlaneSet {
        /// Planes kept, in input order.
        let kept: [FramedPlane]
        /// The main floor: the LARGEST floor plane (nil without one). Not the lowest: the lowest is
        /// where a phantom shows up.
        let floor: FramedPlane?
        /// Planes left out as phantoms under the main floor.
        let phantoms: [FramedPlane]
    }

    /// Frames `planes`, drops those too small to trust, and separates out phantoms under the main
    /// floor. The one rule `build` and `labels(in:)` share.
    static func sort(_ planes: [PlaneSample]) -> PlaneSet {
        let framed = planes.compactMap(FramedPlane.init(sample:)).filter { $0.area >= minPlaneArea }
        guard let floor = framed.filter({ $0.sample.label == .floor && !$0.isVertical })
            .max(by: { $0.area < $1.area }) else {
            return PlaneSet(kept: framed, floor: nil, phantoms: [])
        }
        var kept: [FramedPlane] = []
        var phantoms: [FramedPlane] = []
        for plane in framed {
            if plane.sample.id != floor.sample.id && plane.isPhantom(under: floor) {
                phantoms.append(plane)
            } else {
                kept.append(plane)
            }
        }
        return PlaneSet(kept: kept, floor: floor, phantoms: phantoms)
    }

    // MARK: Build

    /// The model for `planes` plus `featurePoints`. Nil when no plane is large enough to draw:
    /// the scan then saves with the empty mesh it always had.
    static func build(planes: [PlaneSample], featurePoints: [SIMD3<Float>]) -> PlaneModel? {
        let set = sort(planes)
        let framed = set.kept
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
        let points = nearPoints(featurePoints)
        for p in points {
            obj.append(contentsOf: "v \(p.x) \(p.y) \(p.z)\n".utf8)
            vertexCount += 1
        }
        obj.append(faceLines)

        let floorY = set.floor?.center.y
        var surfaces: [RoomPlanExportData.ExportSurface] = []
        var objects: [RoomPlanExportData.ExportObject] = []
        for plane in framed {
            if let s = plane.exportSurface() { surfaces.append(s) }
            if let o = plane.exportObject(floorY: floorY) { objects.append(o) }
        }
        let room = RoomPlanExportData(version: 1, source: roomSource, surfaces: surfaces, objects: objects)
        let detected = Set(framed.map(\.sample.label).filter { $0 != .none }.map(\.rawValue))
        let lines: [String] = framed.map { describe($0, floorY: floorY, phantom: false) }
            + set.phantoms.map { describe($0, floorY: floorY, phantom: true) }
        return PlaneModel(obj: obj, vertexCount: vertexCount, faceCount: faceCount,
                          faceClasses: classes, room: room, classesDetected: detected,
                          phantomCount: set.phantoms.count, farPointCount: featurePoints.count - points.count,
                          report: lines)
    }

    /// The finite `points` that are not strays: within `farPointSpread` times the 95th-percentile
    /// distance of the cloud's middle (its median on each axis), or within `farPointMinimum`,
    /// whichever reaches farther. A world map can hold a few points far out from the room (a class 2
    /// scan of a 34 m² room had two, 12.7 and 49 km away; an office scan had points 36 m out).
    /// As vertices they stretch `mesh.obj`'s bounds for every reader that frames on them. The full
    /// cloud is still saved as `arkit_features.bin`.
    static func nearPoints(_ points: [SIMD3<Float>]) -> [SIMD3<Float>] {
        let finite = points.filter { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite }
        guard !finite.isEmpty else { return [] }
        func median(_ values: [Float]) -> Float { values.sorted()[values.count / 2] }
        let middle = SIMD3<Float>(median(finite.map(\.x)), median(finite.map(\.y)), median(finite.map(\.z)))
        let distances = finite.map { simd_distance($0, middle) }
        let sorted = distances.sorted()
        let p95 = sorted[Int(Float(sorted.count - 1) * 0.95)]
        let limit = max(farPointMinimum, farPointSpread * p95)
        return zip(finite, distances).filter { $0.1 <= limit }.map(\.0)
    }

    /// The labels `build` would record for `planes` (`SemanticClass` raw values): classified
    /// planes it keeps. Cheap (no triangulation of kept planes), for the Stop tap's metadata
    /// snapshot.
    static func labels(in planes: [PlaneSample]) -> Set<String> {
        Set(sort(planes).kept.map(\.sample.label).filter { $0 != .none }.map(\.rawValue))
    }

    /// One diagnostics line for a plane: label, orientation, area, height range, and that range
    /// over the main floor. For example `none H 0.88 m2, y -0.65..-0.65 (+0.74..+0.74 over floor)`.
    static func describe(_ plane: FramedPlane, floorY: Float?, phantom: Bool) -> String {
        let heights = plane.worldOutline.map(\.y)
        let low = heights.min() ?? plane.center.y, high = heights.max() ?? plane.center.y
        var line = String(format: "%@ %@ %.2f m2, y %.2f..%.2f", plane.sample.label.rawValue,
                          plane.isVertical ? "V" : "H", plane.area, low, high)
        if let floorY {
            line += String(format: " (%+.2f..%+.2f over floor)", low - floorY, high - floorY)
        }
        if plane.sample.labelKept { line += ", label kept (ARKit now has none)" }
        if phantom { line += " PHANTOM: under the floor, left out" }
        return line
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
