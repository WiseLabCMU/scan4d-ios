import SwiftUI
import UIKit

/// One colour per space of a stitched map, the same wherever the map is drawn: the floor map,
/// the 3D render's colour-by-map and its Maps list, and a space's Connected Spaces row. "The
/// orange one" then names one room on every screen, which is what lets a colour stand in for a
/// name nobody typed.
enum SpaceTint {
    /// High-contrast hues on the app's dark background. The first six are the 3D render's
    /// original palette, in its order.
    static let palette: [UIColor] = [
        UIColor(red: 0.40, green: 0.78, blue: 1.00, alpha: 1.0), // cyan
        UIColor(red: 1.00, green: 0.62, blue: 0.40, alpha: 1.0), // orange
        UIColor(red: 0.62, green: 1.00, blue: 0.55, alpha: 1.0), // green
        UIColor(red: 1.00, green: 0.55, blue: 0.85, alpha: 1.0), // pink
        UIColor(red: 0.85, green: 0.78, blue: 0.45, alpha: 1.0), // gold
        UIColor(red: 0.70, green: 0.60, blue: 1.00, alpha: 1.0), // violet
        UIColor(red: 1.00, green: 0.45, blue: 0.45, alpha: 1.0), // red
        UIColor(red: 0.35, green: 0.90, blue: 0.80, alpha: 1.0), // teal
        UIColor(red: 0.45, green: 0.58, blue: 1.00, alpha: 1.0), // blue
        UIColor(red: 1.00, green: 0.92, blue: 0.40, alpha: 1.0), // yellow
        UIColor(red: 0.90, green: 0.45, blue: 1.00, alpha: 1.0), // magenta
        UIColor(red: 0.80, green: 0.64, blue: 0.52, alpha: 1.0)  // sand
    ]

    /// The hue for a palette index (any integer; it wraps).
    static func uiColor(_ index: Int) -> UIColor {
        let count = palette.count
        return palette[((index % count) + count) % count]
    }

    static func color(_ index: Int) -> Color { Color(uiColor: uiColor(index)) }

    /// A palette index for every space of one map.
    ///
    /// A map with more spaces than hues has to repeat some, so the rule is about where repeats
    /// land: two linked spaces never share a hue while one is free, a hue already used two links
    /// away is avoided when it can be, and among what is left the least-used hue wins (then the
    /// lowest index). Spaces are taken breadth-first from the smallest id, neighbours in id
    /// order, so the result depends only on the ids and links: the same on every launch.
    static func assign(spaces: [UUID], links: [(UUID, UUID)], hues: Int = palette.count) -> [UUID: Int] {
        guard hues > 0 else { return [:] }
        let known = Set(spaces)
        var neighbours: [UUID: Set<UUID>] = [:]
        for (first, second) in links where first != second && known.contains(first) && known.contains(second) {
            neighbours[first, default: []].insert(second)
            neighbours[second, default: []].insert(first)
        }
        let sorted = spaces.sorted { $0.uuidString < $1.uuidString }

        // Breadth-first order; a space the links do not reach starts its own walk.
        var order: [UUID] = []
        var seen = Set<UUID>()
        for start in sorted where seen.insert(start).inserted {
            var queue = [start]
            var head = 0
            while head < queue.count {
                let space = queue[head]
                head += 1
                order.append(space)
                let next = (neighbours[space] ?? []).sorted { $0.uuidString < $1.uuidString }
                for neighbour in next where seen.insert(neighbour).inserted { queue.append(neighbour) }
            }
        }

        var assigned: [UUID: Int] = [:]
        var uses = [Int](repeating: 0, count: hues)
        for space in order {
            let near = neighbours[space] ?? []
            let linked = Set(near.compactMap { assigned[$0] })
            let twoAway = Set(near.flatMap { neighbours[$0] ?? [] }.filter { $0 != space }.compactMap { assigned[$0] })
            let all = Array(0..<hues)
            var candidates = all.filter { !linked.contains($0) && !twoAway.contains($0) }
            if candidates.isEmpty { candidates = all.filter { !linked.contains($0) } }
            if candidates.isEmpty { candidates = all }
            let pick = candidates.min { uses[$0] != uses[$1] ? uses[$0] < uses[$1] : $0 < $1 } ?? 0
            assigned[space] = pick
            uses[pick] += 1
        }
        return assigned
    }
}
