import Foundation
import simd

/// The room's shell: its walls, floors and ceilings, and which side of each is the inside.
///
/// The solid label view fills a shell surface on its inside only. Seen from outside it keeps its
/// outline (the detection is still shown) and no fill, so the view goes through it to what is
/// in the room. Tables, seats, doors and windows are not shell and stay filled from every side.
///
/// A floor's inside is above it and a ceiling's below it. A wall's is not in the room model:
/// `roomplan.json` stores a wall as a flat rectangle whose normal may point either way. It is
/// read from the scan itself: the inside is the side the device stood on, with a clear view of
/// the wall, while scanning (`capturePositions`). A wall seen from both sides (a partition
/// between two scanned rooms) has two insides and stays filled from both. A wall nothing had a
/// clear view of is not guessed at: it stays filled from both sides, as every wall was before.
nonisolated enum RoomShell {

    // MARK: - Tunables

    /// A capture position this close to a wall's plane says nothing about its side: pose noise
    /// and the wall's own thickness are of this order.
    static let minClearanceMeters: Float = 0.15
    /// Capture positions with a clear view needed before a side counts as scanned from.
    static let minVotes = 3
    /// The lesser side of a wall counts as scanned from only with at least this share of the
    /// greater side's votes. A few stray poses beyond a wall (tracking drift, a step through a
    /// doorway) do not make it a partition.
    static let minorityShare: Float = 0.1
    /// Capture positions used at most; a long scan is thinned evenly to this many.
    static let maxPositions = 400
    /// Where along a wall, as a share of its width from its centre, a view of it is tested.
    /// Three points: a wall that another one meets mid-span is still seen beside the join.
    static let sampleFractions: [Float] = [0, -0.35, 0.35]
    /// The tested point sits this far off the wall, toward the viewer, so a line of sight ends
    /// in front of the wall and not on a wall that meets it there.
    static let sampleStandoffMeters: Float = 0.05
    /// A capture position counts for a wall when its height is within the wall's own, give or
    /// take this: positions on another storey say nothing about it.
    static let verticalSlackMeters: Float = 0.5
    /// A floor or ceiling tilted further than this from level (as the cosine of the tilt of its
    /// normal from vertical) is not treated as one.
    static let minLevelNormalY: Float = 0.5

    // MARK: - Types

    enum Kind: Equatable {
        case wall, floor, ceiling
    }

    /// A shell rectangle in the scan's frame (`roomplan.json` convention: the rectangle spans
    /// `xAxis` by `yAxis` about `center`, `normal` is the third column of its transform).
    struct Surface {
        let kind: Kind
        let center: SIMD3<Float>
        let xAxis: SIMD3<Float>
        let yAxis: SIMD3<Float>
        let normal: SIMD3<Float>
        let width: Float
        let height: Float

        init(kind: Kind, transform: simd_float4x4, width: Float, height: Float) {
            self.kind = kind
            center = SIMD3(transform.columns.3.x, transform.columns.3.y, transform.columns.3.z)
            xAxis = Self.unit(transform.columns.0)
            yAxis = Self.unit(transform.columns.1)
            normal = Self.unit(transform.columns.2)
            self.width = width
            self.height = height
        }

        private static func unit(_ column: SIMD4<Float>) -> SIMD3<Float> {
            let axis = SIMD3(column.x, column.y, column.z)
            let length = simd_length(axis)
            return length > 1e-6 ? axis / length : .zero
        }
    }

    /// The inside of a surface, relative to its own normal.
    enum Side: Equatable {
        /// Inside is where the normal points.
        case front
        /// Inside is behind the normal.
        case back
        /// Inside on both sides: a partition scanned from each.
        case both
        /// Not known. Drawn as `both`.
        case unknown

        /// Whether the surface is filled on one side only.
        var isOneSided: Bool { self == .front || self == .back }
    }

    /// The shell kind a label class is drawn as, nil for everything that is not shell.
    static func kind(for semanticClass: SemanticClass) -> Kind? {
        switch semanticClass {
        case .wall: return .wall
        case .floor: return .floor
        case .ceiling: return .ceiling
        default: return nil
        }
    }

    // MARK: - Sides

    /// The inside of each of `surfaces`, in order. Walls are judged against each other (one wall
    /// hides another from a capture position), so pass every wall of the scan together.
    static func sides(of surfaces: [Surface], capturePositions: [SIMD3<Float>]) -> [Side] {
        let positions = thinned(capturePositions)
        let walls = surfaces.enumerated().compactMap { index, surface in
            surface.kind == .wall ? WallSpan(surface, index: index) : nil
        }
        return surfaces.enumerated().map { index, surface in
            switch surface.kind {
            case .floor: return levelSide(normal: surface.normal, insideIsAbove: true)
            case .ceiling: return levelSide(normal: surface.normal, insideIsAbove: false)
            case .wall:
                guard let wall = walls.first(where: { $0.index == index }) else { return .unknown }
                return wallSide(wall, among: walls, positions: positions)
            }
        }
    }

    /// A floor's inside is above it, a ceiling's below it.
    static func levelSide(normal: SIMD3<Float>, insideIsAbove: Bool) -> Side {
        guard abs(normal.y) >= minLevelNormalY else { return .unknown }
        return (normal.y > 0) == insideIsAbove ? .front : .back
    }

    /// What `sides` decides from the votes of each side of a wall.
    static func side(frontVotes: Int, backVotes: Int) -> Side {
        func scannedFrom(_ votes: Int, _ other: Int) -> Bool {
            votes >= minVotes && Float(votes) >= Float(other) * minorityShare
        }
        switch (scannedFrom(frontVotes, backVotes), scannedFrom(backVotes, frontVotes)) {
        case (true, true): return .both
        case (true, false): return .front
        case (false, true): return .back
        case (false, false): return .unknown
        }
    }

    /// Whether a line of sight travelling along `rayDirection` meets a one-sided surface from
    /// its outside. `insideNormal` points from the surface into the room.
    static func isSeenFromOutside(insideNormal: SIMD3<Float>, rayDirection: SIMD3<Float>) -> Bool {
        simd_dot(insideNormal, rayDirection) > 0
    }

    // MARK: - Walls

    /// A wall seen from above: a segment on the floor plan, and the heights it spans.
    private struct WallSpan {
        let index: Int
        let center: SIMD3<Float>
        let normal: SIMD3<Float>
        let along: SIMD3<Float>
        let halfWidth: Float
        let bottom: Float
        let top: Float
        let start: SIMD2<Float>
        let end: SIMD2<Float>

        /// nil for a rectangle that does not stand upright: its side cannot be read off a plan.
        init?(_ surface: Surface, index: Int) {
            var flatNormal = SIMD3(surface.normal.x, 0, surface.normal.z)
            guard simd_length(flatNormal) > 0.7 else { return nil }
            flatNormal = simd_normalize(flatNormal)
            // The wall's run on the plan: whichever of its two axes lies flatter.
            let run = abs(surface.xAxis.y) <= abs(surface.yAxis.y)
                ? (axis: surface.xAxis, length: surface.width, rise: surface.height)
                : (axis: surface.yAxis, length: surface.height, rise: surface.width)
            var flatRun = SIMD3(run.axis.x, 0, run.axis.z)
            guard simd_length(flatRun) > 1e-3, run.length > 0 else { return nil }
            flatRun = simd_normalize(flatRun)

            self.index = index
            center = surface.center
            normal = flatNormal
            along = flatRun
            halfWidth = run.length / 2
            bottom = surface.center.y - run.rise / 2
            top = surface.center.y + run.rise / 2
            let middle = SIMD2(surface.center.x, surface.center.z)
            let half = SIMD2(flatRun.x, flatRun.z) * halfWidth
            start = middle - half
            end = middle + half
        }
    }

    private static func wallSide(_ wall: WallSpan, among walls: [WallSpan], positions: [SIMD3<Float>]) -> Side {
        var front = 0, back = 0
        for position in positions {
            guard position.y > wall.bottom - verticalSlackMeters,
                  position.y < wall.top + verticalSlackMeters else { continue }
            let distance = simd_dot(position - wall.center, wall.normal)
            guard abs(distance) >= minClearanceMeters else { continue }
            let toward: Float = distance > 0 ? 1 : -1
            let eye = SIMD2(position.x, position.z)
            // Other walls standing at the position's height can hide this one from it.
            let blockers = walls.filter { $0.index != wall.index && $0.bottom < position.y && $0.top > position.y }
            let sees = sampleFractions.contains { fraction in
                let target = wall.center + wall.along * (fraction * 2 * wall.halfWidth)
                    + wall.normal * (toward * sampleStandoffMeters)
                let point = SIMD2(target.x, target.z)
                return !blockers.contains { crosses(eye, point, $0.start, $0.end) }
            }
            guard sees else { continue }
            if toward > 0 { front += 1 } else { back += 1 }
        }
        return side(frontVotes: front, backVotes: back)
    }

    /// Evenly thinned to `maxPositions`.
    private static func thinned(_ positions: [SIMD3<Float>]) -> [SIMD3<Float>] {
        guard positions.count > maxPositions else { return positions }
        let step = Float(positions.count) / Float(maxPositions)
        return (0..<maxPositions).map { positions[min(Int(Float($0) * step), positions.count - 1)] }
    }

    /// Whether segment `first`-`second` properly crosses segment `third`-`fourth`. Touching at
    /// an end, or running along the other, is not a crossing: a line of sight past a wall's end
    /// is clear.
    private static func crosses(_ first: SIMD2<Float>, _ second: SIMD2<Float>,
                                _ third: SIMD2<Float>, _ fourth: SIMD2<Float>) -> Bool {
        func turn(_ from: SIMD2<Float>, _ via: SIMD2<Float>, _ point: SIMD2<Float>) -> Float {
            (via.x - from.x) * (point.y - from.y) - (via.y - from.y) * (point.x - from.x)
        }
        let tolerance: Float = 1e-5
        let thirdSide = turn(first, second, third), fourthSide = turn(first, second, fourth)
        let firstSide = turn(third, fourth, first), secondSide = turn(third, fourth, second)
        return thirdSide * fourthSide < -tolerance && firstSide * secondSide < -tolerance
    }
}

// MARK: - Capture positions

/// Where the device was during a scan, in the frame the scan's mesh and room model are in.
nonisolated enum CapturePositions {

    /// The position of every saved frame of the scan (`transforms.json`), lifted by the scan's
    /// registration so they sit in the mesh's frame. Empty when the scan has no poses.
    static func load(scanDirectory: URL) -> [SIMD3<Float>] {
        let candidates = [
            scanDirectory.appendingPathComponent("raw_data").appendingPathComponent("transforms.json"),
            scanDirectory.appendingPathComponent("transforms.json")
        ]
        for url in candidates {
            guard let data = try? Data(contentsOf: url) else { continue }
            let registration = MeshPreviewView.appliedRegistration(scanDirectory: scanDirectory)
            return positions(transformsJSON: data, registration: registration ?? matrix_identity_float4x4)
        }
        return []
    }

    /// The frame positions of a `transforms.json`, each moved by `registration`.
    ///
    /// Reads both layouts on devices (see `MeshPreviewView.buildKeyframeMarkerNodes`): files
    /// with `transform_layout` store the matrix's rows, older files its columns.
    static func positions(transformsJSON data: Data, registration: simd_float4x4) -> [SIMD3<Float>] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let frames = root["frames"] as? [[String: Any]] else { return [] }
        let rowMajor = (root["transform_layout"] as? String) == "row-major"
        return frames.compactMap { frame in
            guard let arrays = frame["transform_matrix"] as? [[NSNumber]], arrays.count == 4,
                  arrays.allSatisfy({ $0.count == 4 }) else { return nil }
            let raw = rowMajor
                ? SIMD4(arrays[0][3].floatValue, arrays[1][3].floatValue, arrays[2][3].floatValue, 1)
                : SIMD4(arrays[3][0].floatValue, arrays[3][1].floatValue, arrays[3][2].floatValue, 1)
            let moved = registration * raw
            return SIMD3(moved.x, moved.y, moved.z)
        }
    }
}
