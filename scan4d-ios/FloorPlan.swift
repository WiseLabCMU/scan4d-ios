import Foundation
import simd

/// A stitched map seen from above: every space's walls and floor where the stitch puts them,
/// split into one plan per level. The floor map (Scans tab) draws it and hit-tests taps on it.
///
/// Built from what is already on disk and already solved: each space's `roomplan.json` (walls
/// and floors, a few kilobytes) and the placement the 3D render uses (`placeScans`). No mesh is
/// read, which is why a map of dozens of spaces opens at once where the 3D render takes a while.
///
/// Plan coordinates are metres, x to the right and y down the screen: the shared frame's X and
/// Z seen from above (no mirroring), turned so the walls run along the screen's edges.
enum FloorPlan {

    // MARK: - Tunables

    /// A floor this far above the mean height of the level below starts a new level. A storey
    /// is 2.4 m or more; stitched floors of one storey differ by drift and steps, well under
    /// this. Measured against the level's mean, not its last floor, so a stair landing halfway
    /// up cannot chain two storeys into one level.
    static let levelGapMeters: Float = 1.5
    /// Surfaces smaller than this are RoomPlan slivers, not walls worth drawing.
    static let minSurfaceAreaM2: Float = 0.2
    /// Side of the square that stands in for a space with no room model yet.
    static let placeholderSizeMeters: Float = 2.4
    /// A space with no room model has no floor to read its height from: the scan's origin is
    /// where the device was, about this far above the floor.
    static let deviceHeightMeters: Float = 1.3
    /// Empty margin around each level's drawing.
    static let marginMeters: Float = 0.6
    /// A tap this close to a room's outline still counts as that room.
    static let tapSlopMeters: Float = 0.6

    // MARK: - Input

    /// One space of the map.
    struct Space {
        /// The location's id.
        let id: UUID
        /// The space's canonical frame into the map's shared frame (`PlacedScan.transform`).
        let transform: simd_float4x4
        /// Walls and floors in the space's canonical frame. Empty: no room model yet.
        let planes: [PlaneRegistration.Plane]
    }

    /// One stitch: the shared pin in the map's shared frame and the two spaces it joins.
    struct JoinInput {
        let id: UUID
        let position: SIMD3<Float>
        let first: UUID
        let second: UUID
    }

    // MARK: - Output

    struct Segment: Equatable {
        var start: SIMD2<Float>
        var end: SIMD2<Float>
        var length: Float { simd_distance(start, end) }
    }

    struct Room: Identifiable {
        /// The location's id.
        let id: UUID
        var walls: [Segment]
        /// Floor patches, each a closed polygon.
        var floors: [[SIMD2<Float>]]
        /// Convex outline of everything drawn: the tap target, and the fill when there is no floor.
        var outline: [SIMD2<Float>]
        /// Where the name goes.
        var center: SIMD2<Float>
        /// Floor height in the shared frame (metres).
        var elevation: Float
        /// False: no room model yet, drawn as a dashed square at the scan's origin.
        var hasModel: Bool
    }

    /// A stitch as drawn on one level.
    struct Join: Identifiable {
        /// The link's id (a join between levels appears once on each).
        let id: UUID
        var position: SIMD2<Float>
        /// The level the join leads to when its two spaces are on different levels.
        var leadsToLevel: Int?
    }

    struct Level: Identifiable {
        /// 0 is the lowest level.
        let id: Int
        var rooms: [Room]
        var joins: [Join]
        var min: SIMD2<Float>
        var max: SIMD2<Float>
        var size: SIMD2<Float> { max - min }
        /// "Level 1" for the lowest.
        var title: String { "Level \(id + 1)" }
    }

    struct Plan {
        /// Highest level first, the order they are stacked on screen.
        var levels: [Level] = []
        var isEmpty: Bool { levels.allSatisfy { $0.rooms.isEmpty } }
        var hasPlaceholders: Bool { levels.contains { $0.rooms.contains { !$0.hasModel } } }
        /// The widest level, in metres: what the drawing scale is fitted to.
        var maxWidth: Float { levels.map(\.size.x).max() ?? 0 }
    }

    // MARK: - Build

    static func build(spaces: [Space], joins: [JoinInput]) -> Plan {
        guard !spaces.isEmpty else { return Plan() }
        var rooms = spaces.map { room(for: $0) }

        // Turn the whole map (every level by the same angle, so levels stack) until its walls
        // run along the screen's edges. The shared frame's yaw is wherever the first scan's
        // session happened to start.
        let turn = -dominantAngle(of: rooms.flatMap(\.walls))
        for index in rooms.indices {
            rooms[index].walls = rooms[index].walls.map {
                Segment(start: rotate($0.start, by: turn), end: rotate($0.end, by: turn))
            }
            rooms[index].floors = rooms[index].floors.map { $0.map { rotate($0, by: turn) } }
            rooms[index].outline = rooms[index].outline.map { rotate($0, by: turn) }
            rooms[index].center = rotate(rooms[index].center, by: turn)
        }

        let levelOf = levelIndices(elevations: rooms.map(\.elevation))
        let levelByRoom = Dictionary(uniqueKeysWithValues: zip(rooms.map(\.id), levelOf))
        let count = (levelOf.max() ?? 0) + 1
        var levels = (0..<count).map { Level(id: $0, rooms: [], joins: [], min: .zero, max: .zero) }
        for (room, level) in zip(rooms, levelOf) { levels[level].rooms.append(room) }

        for join in joins {
            guard let first = levelByRoom[join.first], let second = levelByRoom[join.second] else { continue }
            let position = rotate(SIMD2(join.position.x, join.position.z), by: turn)
            if first == second {
                levels[first].joins.append(Join(id: join.id, position: position, leadsToLevel: nil))
            } else {
                levels[first].joins.append(Join(id: join.id, position: position, leadsToLevel: second))
                levels[second].joins.append(Join(id: join.id, position: position, leadsToLevel: first))
            }
        }

        return Plan(levels: framed(levels).reversed())
    }

    /// Each level's drawn bounds: its rooms and joins plus a margin.
    private static func framed(_ unframed: [Level]) -> [Level] {
        var levels = unframed
        for index in levels.indices {
            let points = levels[index].rooms.flatMap(\.outline) + levels[index].joins.map(\.position)
            guard let first = points.first else { continue }
            var low = first, high = first
            for point in points {
                low = simd_min(low, point)
                high = simd_max(high, point)
            }
            levels[index].min = low - SIMD2(repeating: marginMeters)
            levels[index].max = high + SIMD2(repeating: marginMeters)
        }
        // Every level spans the same width, so the levels line up as they are stacked: a
        // staircase on one level sits straight above the same staircase on the level below.
        let drawn = levels.filter { !$0.rooms.isEmpty }
        if let left = drawn.map(\.min.x).min(), let right = drawn.map(\.max.x).max() {
            for index in levels.indices {
                levels[index].min.x = left
                levels[index].max.x = right
            }
        }
        return levels
    }

    /// One floor surface of a space, seen from above.
    private struct FloorPatch {
        let area: Float
        let height: Float
        let polygon: [SIMD2<Float>]
    }

    /// One space's drawing, in the shared frame before the map is turned.
    static func room(for space: Space) -> Room {
        let planes = space.planes
            .filter { $0.area >= minSurfaceAreaM2 }
            .map { PlaneRegistration.applying(space.transform, to: $0) }
        var walls: [Segment] = []
        var floors: [[SIMD2<Float>]] = []
        var wallBottoms: [Float] = []
        var largestFloor: FloorPatch?

        for plane in planes {
            switch plane.category {
            case .wall:
                // The wall's run is whichever of its two axes lies flatter; the other is its rise.
                let alongX = abs(plane.xAxis.y) <= abs(plane.yAxis.y)
                let axis = alongX ? plane.xAxis : plane.yAxis
                let run = alongX ? plane.width : plane.height
                let rise = alongX ? plane.height : plane.width
                let flat = SIMD2(axis.x, axis.z)
                guard simd_length(flat) > 1e-3, run > 0 else { continue }
                let half = simd_normalize(flat) * (run / 2)
                let middle = SIMD2(plane.center.x, plane.center.z)
                walls.append(Segment(start: middle - half, end: middle + half))
                wallBottoms.append(plane.center.y - rise / 2)
            case .floor:
                let halfX = plane.xAxis * (plane.width / 2), halfY = plane.yAxis * (plane.height / 2)
                let corners = [plane.center - halfX - halfY, plane.center + halfX - halfY,
                               plane.center + halfX + halfY, plane.center - halfX + halfY]
                let polygon = corners.map { SIMD2($0.x, $0.z) }
                floors.append(polygon)
                if plane.area > (largestFloor?.area ?? 0) {
                    largestFloor = FloorPatch(area: plane.area, height: plane.center.y, polygon: polygon)
                }
            }
        }

        let origin = SIMD2(space.transform.columns.3.x, space.transform.columns.3.z)
        guard !walls.isEmpty || !floors.isEmpty else {
            let half = placeholderSizeMeters / 2
            let square = [origin + SIMD2(-half, -half), origin + SIMD2(half, -half),
                          origin + SIMD2(half, half), origin + SIMD2(-half, half)]
            return Room(id: space.id, walls: [], floors: [], outline: square, center: origin,
                        elevation: space.transform.columns.3.y - deviceHeightMeters, hasModel: false)
        }

        let outline = convexHull(walls.flatMap { [$0.start, $0.end] } + floors.flatMap { $0 })
        // The name sits on the largest floor patch, which is inside the room even when the room
        // is L-shaped and the outline's middle is not.
        let center = centroid(largestFloor?.polygon ?? outline)
        let elevation = largestFloor?.height ?? wallBottoms.min() ?? (space.transform.columns.3.y - deviceHeightMeters)
        return Room(id: space.id, walls: walls, floors: floors, outline: outline, center: center,
                    elevation: elevation, hasModel: true)
    }

    // MARK: - Levels

    /// The level (0 = lowest) of each floor height, in the order given.
    static func levelIndices(elevations: [Float], gap: Float = levelGapMeters) -> [Int] {
        var result = [Int](repeating: 0, count: elevations.count)
        let order = elevations.indices.sorted { elevations[$0] < elevations[$1] }
        var level = 0
        var sum: Float = 0
        var members: Float = 0
        for index in order {
            let height = elevations[index]
            if members > 0, height - sum / members > gap {
                level += 1
                sum = 0
                members = 0
            }
            sum += height
            members += 1
            result[index] = level
        }
        return result
    }

    // MARK: - Geometry

    /// The direction most wall length runs along, as an angle in (-45°, 45°] (radians). Walls
    /// at right angles to each other vote for the same answer, which is the point: a room's
    /// four walls agree on one grid.
    static func dominantAngle(of walls: [Segment]) -> Float {
        var cosine: Float = 0, sine: Float = 0
        for wall in walls {
            let run = wall.end - wall.start
            let length = simd_length(run)
            guard length > 1e-3 else { continue }
            let angle = atan2(run.y, run.x) * 4
            cosine += cos(angle) * length
            sine += sin(angle) * length
        }
        guard abs(cosine) > 1e-4 || abs(sine) > 1e-4 else { return 0 }
        return atan2(sine, cosine) / 4
    }

    static func rotate(_ point: SIMD2<Float>, by angle: Float) -> SIMD2<Float> {
        let (sine, cosine) = (sin(angle), cos(angle))
        return SIMD2(point.x * cosine - point.y * sine, point.x * sine + point.y * cosine)
    }

    /// Convex hull, counter-clockwise (Andrew's monotone chain). Fewer than three distinct
    /// points come back as they are.
    static func convexHull(_ points: [SIMD2<Float>]) -> [SIMD2<Float>] {
        let sorted = points.sorted { $0.x != $1.x ? $0.x < $1.x : $0.y < $1.y }
        guard sorted.count > 2 else { return sorted }
        func cross(_ origin: SIMD2<Float>, _ first: SIMD2<Float>, _ second: SIMD2<Float>) -> Float {
            (first.x - origin.x) * (second.y - origin.y) - (first.y - origin.y) * (second.x - origin.x)
        }
        var lower: [SIMD2<Float>] = []
        for point in sorted {
            while lower.count >= 2, cross(lower[lower.count - 2], lower[lower.count - 1], point) <= 0 {
                lower.removeLast()
            }
            lower.append(point)
        }
        var upper: [SIMD2<Float>] = []
        for point in sorted.reversed() {
            while upper.count >= 2, cross(upper[upper.count - 2], upper[upper.count - 1], point) <= 0 {
                upper.removeLast()
            }
            upper.append(point)
        }
        return Array(lower.dropLast() + upper.dropLast())
    }

    /// Mean of a polygon's corners: good enough to place a name.
    static func centroid(_ polygon: [SIMD2<Float>]) -> SIMD2<Float> {
        guard !polygon.isEmpty else { return .zero }
        return polygon.reduce(SIMD2<Float>.zero, +) / Float(polygon.count)
    }

    static func area(_ polygon: [SIMD2<Float>]) -> Float {
        guard polygon.count > 2 else { return 0 }
        var twice: Float = 0
        for index in polygon.indices {
            let here = polygon[index], next = polygon[(index + 1) % polygon.count]
            twice += here.x * next.y - next.x * here.y
        }
        return abs(twice) / 2
    }

    /// Even-odd test: is `point` inside `polygon`?
    static func contains(_ polygon: [SIMD2<Float>], _ point: SIMD2<Float>) -> Bool {
        guard polygon.count > 2 else { return false }
        var inside = false
        var previous = polygon[polygon.count - 1]
        for corner in polygon {
            if (corner.y > point.y) != (previous.y > point.y) {
                let crossing = (previous.x - corner.x) * (point.y - corner.y) / (previous.y - corner.y) + corner.x
                if point.x < crossing { inside.toggle() }
            }
            previous = corner
        }
        return inside
    }

    /// Distance from `point` to the nearest edge of `polygon`.
    static func distance(from point: SIMD2<Float>, toEdgeOf polygon: [SIMD2<Float>]) -> Float {
        guard !polygon.isEmpty else { return .greatestFiniteMagnitude }
        var best = Float.greatestFiniteMagnitude
        for index in polygon.indices {
            let start = polygon[index], end = polygon[(index + 1) % polygon.count]
            let edge = end - start
            let lengthSquared = simd_length_squared(edge)
            let along = lengthSquared > 0 ? simd_clamp(simd_dot(point - start, edge) / lengthSquared, 0, 1) : 0
            best = Swift.min(best, simd_distance(point, start + edge * along))
        }
        return best
    }
}

// In an extension to keep the enum's own body within the lint type-length limit.
extension FloorPlan {

    // MARK: - Taps

    /// The room a tap at `point` (plan metres) means, if any. A floor patch under the tap wins
    /// over an outline (outlines of neighbouring L-shaped rooms overlap); among several, the
    /// smallest room, which is the one the others would otherwise hide; a near miss goes to the
    /// closest outline within `slop`.
    static func room(at point: SIMD2<Float>, in level: Level, slop: Float = tapSlopMeters) -> UUID? {
        func smallest(_ rooms: [Room]) -> UUID? {
            rooms.min { area($0.outline) < area($1.outline) }?.id
        }
        let onFloor = level.rooms.filter { room in room.floors.contains { contains($0, point) } }
        if let hit = smallest(onFloor) { return hit }
        let inOutline = level.rooms.filter { contains($0.outline, point) }
        if let hit = smallest(inOutline) { return hit }
        let near = level.rooms
            .map { (id: $0.id, distance: distance(from: point, toEdgeOf: $0.outline)) }
            .filter { $0.distance <= slop }
        return near.min { $0.distance < $1.distance }?.id
    }

    // MARK: - roomplan.json

    /// The walls and floors of a `roomplan.json`, in the frame the file is baked to (the
    /// space's canonical frame). Doors, windows and openings lie in their wall and are skipped,
    /// as everywhere planes are read. Empty when the data is not a room model.
    static func planes(roomPlanJSON data: Data) -> [PlaneRegistration.Plane] {
        guard let decoded = try? JSONDecoder().decode(RoomPlanExportData.self, from: data) else { return [] }
        return decoded.surfaces.compactMap {
            PlaneRegistration.plane(category: $0.category, width: $0.dimensions.width,
                                    height: $0.dimensions.height, transform: $0.transform)
        }
    }
}
