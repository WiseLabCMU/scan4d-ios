// swiftlint:disable identifier_name large_tuple
// Plane geometry: short vector names (x, y, n, u, v) are the math's own notation.
import Foundation
import simd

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
    /// The outline in world coordinates.
    var worldOutline: [SIMD3<Float>] { outline.map { origin + x * $0.x + y * $0.y } }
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

    // MARK: Phantoms under the floor

    /// Whether this plane is a phantom of the floor, measured on points `PlaneModel.phantomSampleCell`
    /// apart: at least `PlaneModel.phantomBelowShare` of them below `floor` (by
    /// `PlaneModel.phantomDepthMargin` or more), and at least `PlaneModel.phantomFloorOverlap` of them
    /// both below it and right under it. Nothing a camera can see lies under a floor it saw from
    /// above. ARKit puts a plane there when a repeating texture fools its depth estimate: the first
    /// class 2 device scan (carpet tiles) had a second "floor" 44 cm below the real one and a "wall"
    /// 1.6 m deep, both photographs of the same carpet. On the rescan that wall's top edge came up
    /// to 4 cm below the floor, so the test takes most of the plane, not all of it. A real lower
    /// level (a step down) lies beside the floor, not under it, and is kept; so is a wall whose
    /// bottom edge dips below the floor.
    func isPhantom(under floor: FramedPlane) -> Bool {
        let floorLine = floor.center.y - PlaneModel.phantomDepthMargin
        // Most planes lie wholly above the floor line: no grid needed.
        guard let bottom = worldOutline.map(\.y).min(), bottom <= floorLine else { return false }
        let samples = grid(cell: PlaneModel.phantomSampleCell).vertices
        guard !samples.isEmpty else { return false }
        let below = samples.filter { $0.y <= floorLine }
        let under = below.filter { floor.covers($0) }.count
        let total = Float(samples.count)
        return Float(below.count) >= PlaneModel.phantomBelowShare * total
            && Float(under) >= PlaneModel.phantomFloorOverlap * total
    }

    /// Whether `point`, moved along this plane's normal onto it, lands inside its outline. For a
    /// floor: whether the point is straight above or below it.
    func covers(_ point: SIMD3<Float>) -> Bool {
        let offset = point - origin
        return Self.contains(outline, SIMD2(simd_dot(offset, x), simd_dot(offset, y)))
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
        let corners: [SIMD3<Float>] = worldOutline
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
