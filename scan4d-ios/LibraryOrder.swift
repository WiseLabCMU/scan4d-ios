import Foundation

// MARK: - The Scans tab grid's order (REQ-042)
//
// The grid lists every space, in the order picked from its sort menu: by date (when someone last
// scanned there) or by name. With Group Connected Maps on, each stitched map folds into one tile
// that sits where its first space in that order would; opening it shows its spaces under a
// header, in the same order. Pure so the order can be tested without SwiftData; the views are in
// LibraryGridView.swift.

/// What the grid is ordered by.
nonisolated enum LibrarySort: String, CaseIterable, Identifiable {
    /// When someone last scanned in the space: its newest scan's capture time.
    case date
    /// A to Z, numbers in number order ("Lab 2" before "Lab 10").
    case name

    var id: String { rawValue }

    var title: String {
        switch self {
        case .date: return "Date"
        case .name: return "Name"
        }
    }

    /// The direction a first pick sorts in: newest first, A to Z. Picking it again reverses it.
    var defaultAscending: Bool { self == .name }
}

/// One space as the order sees it.
nonisolated struct LibrarySpace: Equatable {
    let id: UUID
    let name: String
    /// When it was last scanned (`ScanLocation.lastScannedAt`).
    let date: Date
}

/// A stitched map folded into one tile.
nonisolated struct LibraryGroup: Equatable, Identifiable {
    /// Its smallest space id: stable while the map keeps its spaces, so an open group stays open
    /// through a re-sort.
    let id: UUID
    /// Its spaces in the grid's order. The first is the one that placed the group.
    let members: [UUID]
}

/// One cell of the grid: a space on its own, or a stitched map.
nonisolated enum LibraryEntry: Equatable, Identifiable {
    case space(UUID)
    case group(LibraryGroup)

    /// A group's id is one of its own spaces', which never has a cell of its own while the
    /// group is there, so ids stay unique.
    var id: UUID {
        switch self {
        case .space(let id): return id
        case .group(let group): return group.id
        }
    }
}

/// A stretch of the grid. Closed tiles flow row after row; an open group starts on a row of its
/// own, under its header, and the tiles after it start a new row.
nonisolated struct LibraryRun: Equatable, Identifiable {
    nonisolated enum Kind: Equatable {
        case tiles([LibraryEntry])
        case open(LibraryGroup)
    }

    let id: UUID
    let kind: Kind
}

nonisolated enum LibraryOrder {

    /// Whether `lhs` comes before `rhs`. A tie on the key picked falls to the other key (name A
    /// to Z, or newest first, whichever direction was picked), then to the id, so the order never
    /// changes between launches.
    static func precedes(_ lhs: LibrarySpace, _ rhs: LibrarySpace, by sort: LibrarySort, ascending: Bool) -> Bool {
        let names = lhs.name.localizedStandardCompare(rhs.name)
        switch sort {
        case .date:
            if lhs.date != rhs.date { return ascending ? lhs.date < rhs.date : lhs.date > rhs.date }
            if names != .orderedSame { return names == .orderedAscending }
        case .name:
            if names != .orderedSame { return names == (ascending ? .orderedAscending : .orderedDescending) }
            if lhs.date != rhs.date { return lhs.date > rhs.date }
        }
        return lhs.id.uuidString < rhs.id.uuidString
    }

    static func sorted(_ spaces: [LibrarySpace], by sort: LibrarySort, ascending: Bool) -> [LibrarySpace] {
        spaces.sorted { precedes($0, $1, by: sort, ascending: ascending) }
    }

    /// The grid's cells. `groups` are the stitched maps (`StitchGraph.components`), empty for
    /// no grouping. A group takes the place of its first space in the order, with its spaces
    /// in that order; one with fewer than two spaces left in `spaces` (the rest deleted since
    /// the groups were built) is a plain space.
    static func entries(spaces: [LibrarySpace], groups: [[UUID]], sort: LibrarySort, ascending: Bool) -> [LibraryEntry] {
        let ordered = sorted(spaces, by: sort, ascending: ascending)
        guard !groups.isEmpty else { return ordered.map { .space($0.id) } }

        let present = Set(ordered.map(\.id))
        var groupOf: [UUID: Int] = [:]
        for (index, group) in groups.enumerated() {
            let members = group.filter { present.contains($0) }
            guard members.count > 1 else { continue }
            for id in members { groupOf[id] = index }
        }
        var membersOf: [Int: [UUID]] = [:]
        for space in ordered {
            if let group = groupOf[space.id] { membersOf[group, default: []].append(space.id) }
        }

        var placed = Set<Int>()
        var out: [LibraryEntry] = []
        for space in ordered {
            guard let group = groupOf[space.id] else {
                out.append(.space(space.id))
                continue
            }
            guard placed.insert(group).inserted else { continue }
            let members = membersOf[group] ?? [space.id]
            let id = members.min { $0.uuidString < $1.uuidString } ?? space.id
            out.append(.group(LibraryGroup(id: id, members: members)))
        }
        return out
    }

    /// The grid in stretches: an open group (by `LibraryGroup.id`) breaks the tiles around it.
    static func runs(_ entries: [LibraryEntry], open: Set<UUID>) -> [LibraryRun] {
        var out: [LibraryRun] = []
        var tiles: [LibraryEntry] = []
        for entry in entries {
            if case .group(let group) = entry, open.contains(group.id) {
                if let first = tiles.first {
                    out.append(LibraryRun(id: first.id, kind: .tiles(tiles)))
                    tiles = []
                }
                out.append(LibraryRun(id: group.id, kind: .open(group)))
            } else {
                tiles.append(entry)
            }
        }
        if let first = tiles.first {
            out.append(LibraryRun(id: first.id, kind: .tiles(tiles)))
        }
        return out
    }
}

// MARK: - A space's dates

extension ScanLocation {
    /// Its newest scan of any kind, room or focus: the last time someone scanned there.
    var newestScan: CapturedScan? {
        scans.max { $0.capturedAt < $1.capturedAt }
    }

    /// When it was last scanned: what the grid's Date order and its tiles' time read. A space
    /// without scans falls back to when it last changed.
    var lastScannedAt: Date {
        newestScan?.capturedAt ?? updatedAt
    }
}
