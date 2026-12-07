import Foundation
import SwiftData
import os

/// The name a space made by Connect Adjacent or Pin & Extend starts with.
///
/// Those flows never show the naming prompt (Pin & Extend keeps scanning without a stop), and
/// hardly anyone renames a space afterwards, so the name the app picks is the one that has to
/// tell the spaces of a map apart: the name of the map's first space plus the next free number
/// ("Lab 2", "Lab 3"). Earlier builds wrote "Adjacent to <source>", which chained ("Adjacent to
/// Adjacent to Lab") and read the same on every tile once cut to one line.
enum AdjacentSpaceName {
    /// What earlier builds put in front of the source space's name.
    static let legacyPrefix = "Adjacent to "
    /// Set once this device's legacy names were renumbered (`renumberLegacyNames`).
    static let renumberedKey = "adjacentSpaceNamesRenumberedV1"
    /// The base when a map's first space has no usable name.
    static let fallbackBase = "Space"

    // MARK: - Names (pure)

    /// A name still in the form earlier builds gave an adjacent space.
    static func isLegacy(_ name: String) -> Bool { name.hasPrefix(legacyPrefix) }

    /// `name` without any leading "Adjacent to ".
    static func strippingLegacyPrefix(_ name: String) -> String {
        var rest = Substring(name)
        while rest.hasPrefix(legacyPrefix) { rest = rest.dropFirst(legacyPrefix.count) }
        return rest.trimmingCharacters(in: .whitespaces)
    }

    /// `name` without a trailing number in either form `numbered` writes (" 3" or " (3)").
    /// A name that is nothing but a number ("2101") is left whole.
    static func strippingNumber(_ name: String) -> String {
        guard let space = name.lastIndex(of: " ") else { return name }
        var tail = name[name.index(after: space)...]
        if tail.hasPrefix("("), tail.hasSuffix(")") { tail = tail.dropFirst().dropLast() }
        guard !tail.isEmpty, tail.allSatisfy({ $0.isASCII && $0.isNumber }) else { return name }
        let head = name[..<space].trimmingCharacters(in: .whitespaces)
        return head.isEmpty ? name : head
    }

    /// "Lab 3". A base that ends in a digit gets the number in parentheses, so room 2101's
    /// second space reads "2101 (2)" and not "2101 2".
    static func numbered(_ base: String, _ number: Int) -> String {
        if let last = base.last, last.isNumber { return "\(base) (\(number))" }
        return "\(base) \(number)"
    }

    /// The first numbered name, from 2 up, that is not in `taken`.
    static func next(base: String, taken: Set<String>) -> String {
        var number = 2
        while taken.contains(numbered(base, number)) { number += 1 }
        return numbered(base, number)
    }

    /// The base a map's names are numbered from: the name of its first (oldest) space.
    /// - Parameter madeAdjacent: the first space was itself made by a link flow (the space the
    ///   map started from was deleted), so its own number is not part of the base: after "Lab"
    ///   is deleted, "Lab 2" still gives "Lab 5", not "Lab 2 (2)".
    static func base(ofFirstSpace name: String, madeAdjacent: Bool) -> String {
        var stem = strippingLegacyPrefix(name)
        if madeAdjacent { stem = strippingNumber(stem) }
        return stem.isEmpty ? fallbackBase : stem
    }

    // MARK: - The store

    /// When a space was first scanned; one with no scan yet sorts last.
    private static func firstCaptured(_ location: ScanLocation) -> Date {
        location.scans.map(\.capturedAt).min() ?? .distantFuture
    }

    /// Oldest first, id as the tie-break so the order is the same on every launch.
    static func oldestFirst(_ locations: [ScanLocation]) -> [ScanLocation] {
        locations.sorted { first, second in
            let (firstDate, secondDate) = (firstCaptured(first), firstCaptured(second))
            return firstDate != secondDate ? firstDate < secondDate : first.id.uuidString < second.id.uuidString
        }
    }

    /// The name for a new space linked from `source`: numbered from the first space of the map
    /// `source` is in, and free on the whole device (two maps may both start at a "Lab").
    static func name(forSpaceAdjacentTo source: ScanLocation?, in context: ModelContext) -> String {
        let all = (try? context.fetch(FetchDescriptor<ScanLocation>())) ?? []
        let taken = Set(all.map(\.name))
        guard let source else { return next(base: fallbackBase, taken: taken) }
        let links = StitchLinkStore.incidentLinksByScanId(in: context)
        let map = oldestFirst(StitchLinkStore.connectedLocations(to: source, linkIndex: links))
        let first = map.first ?? source
        return next(base: base(ofFirstSpace: first.name, madeAdjacent: first.scanCase == .linkAdjacent),
                    taken: taken)
    }

    /// Once per device: every space still named "Adjacent to ..." gets its map's numbered name.
    /// A name that does not start with the prefix was typed by someone and is never touched.
    /// Run after the stitch-link migration, which is what makes the maps known.
    static func renumberLegacyNames(context: ModelContext, defaults: UserDefaults = .standard) {
        guard !defaults.bool(forKey: renumberedKey) else { return }
        guard let all = try? context.fetch(FetchDescriptor<ScanLocation>()) else { return }
        let legacy = all.filter { isLegacy($0.name) }
        guard !legacy.isEmpty else {
            defaults.set(true, forKey: renumberedKey)
            return
        }
        let links = StitchLinkStore.incidentLinksByScanId(in: context)
        var taken = Set(all.map(\.name))
        var renamed = Set<UUID>()
        for location in oldestFirst(legacy) where !renamed.contains(location.id) {
            let map = oldestFirst(StitchLinkStore.connectedLocations(to: location, linkIndex: links))
            guard let first = map.first else { continue }
            let mapBase = base(ofFirstSpace: first.name, madeAdjacent: first.scanCase == .linkAdjacent)
            for space in map where isLegacy(space.name) && renamed.insert(space.id).inserted {
                let numberedName = next(base: mapBase, taken: taken)
                taken.insert(numberedName)
                space.name = numberedName
            }
        }
        do {
            try context.save()
            defaults.set(true, forKey: renumberedKey)
            stitchLog.info("renumbered \(renamed.count) legacy adjacent space name(s)")
        } catch {
            // The flag stays unset, so the next launch tries again.
            stitchLog.error("renumbering adjacent space names failed: \(error.localizedDescription, privacy: .public)")
        }
    }
}
