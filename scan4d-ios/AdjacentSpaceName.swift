import Foundation
import SwiftData
import os

/// The name a space made by Connect Adjacent or Pin & Extend starts with.
///
/// Those flows never show the naming prompt (Pin & Extend keeps scanning without a stop), and
/// hardly anyone renames a space afterwards, so the name the app picks is the one that has to
/// tell the spaces of a map apart: the name of the map's first space plus "(link N)", N the next
/// free number from 2 ("Lab (link 2)", "Lab (link 3)"). The word says the space is joined to the
/// map, not a copy of its first space: a bare "(2)" read like a file downloaded twice.
///
/// Two earlier forms are renamed once at launch. The first builds wrote "Adjacent to <source>",
/// which chained ("Adjacent to Adjacent to Lab") and read the same on every tile once cut to one
/// line (`renumberLegacyNames`). Then came a bare number, "Lab 2", or "2101 (2)" when the base
/// ends in a digit (`relabelBareNumbers`).
enum AdjacentSpaceName {
    /// What earlier builds put in front of the source space's name.
    static let legacyPrefix = "Adjacent to "
    /// Set once this device's legacy names were renumbered (`renumberLegacyNames`).
    static let renumberedKey = "adjacentSpaceNamesRenumberedV1"
    /// Set once this device's bare-numbered names were given the link form (`relabelBareNumbers`).
    static let linkFormKey = "adjacentSpaceNamesLinkFormV1"
    /// The base when a map's first space has no usable name.
    static let fallbackBase = "Space"
    /// What goes in front of the number inside the parentheses.
    private static let linkWord = "link "

    // MARK: - Names (pure)

    /// A name still in the form earlier builds gave an adjacent space.
    static func isLegacy(_ name: String) -> Bool { name.hasPrefix(legacyPrefix) }

    /// `name` without any leading "Adjacent to ".
    static func strippingLegacyPrefix(_ name: String) -> String {
        var rest = Substring(name)
        while rest.hasPrefix(legacyPrefix) { rest = rest.dropFirst(legacyPrefix.count) }
        return rest.trimmingCharacters(in: .whitespaces)
    }

    /// `name` cut into what comes before a trailing number and the number, for every form the app
    /// has written: "Lab (link 3)", "Lab 3" and "2101 (2)". Nil when there is no such number, or
    /// nothing before it: a name that is only a number ("2101") is a whole name.
    static func splitNumber(_ name: String) -> (stem: String, number: Int)? {
        let head: Substring
        var digits: Substring
        if name.hasSuffix(")"), let open = name.range(of: " (", options: .backwards) {
            head = name[..<open.lowerBound]
            digits = name[open.upperBound..<name.index(before: name.endIndex)]
            if digits.hasPrefix(linkWord) { digits = digits.dropFirst(linkWord.count) }
        } else if let space = name.lastIndex(of: " ") {
            head = name[..<space]
            digits = name[name.index(after: space)...]
        } else {
            return nil
        }
        guard !digits.isEmpty, digits.allSatisfy({ $0.isASCII && $0.isNumber }),
              let number = Int(digits) else { return nil }
        let stem = head.trimmingCharacters(in: .whitespaces)
        return stem.isEmpty ? nil : (stem, number)
    }

    /// `name` without a trailing number in any form the app has written (`splitNumber`).
    static func strippingNumber(_ name: String) -> String { splitNumber(name)?.stem ?? name }

    /// "Lab (link 3)": the name of the map's third space.
    static func numbered(_ base: String, _ number: Int) -> String { "\(base) (\(linkWord)\(number))" }

    /// The form the build before this one wrote: "Lab 3", or "2101 (2)" when the base ends in a
    /// digit. Read only, to find those names and rename them.
    static func bareNumbered(_ base: String, _ number: Int) -> String {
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
    ///   is deleted, "Lab (link 2)" still gives "Lab (link 5)", not "Lab (link 2) (link 2)".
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

    /// The spaces of the map `location` is in, oldest first (`location` alone when it has no link).
    private static func mapSpaces(of location: ScanLocation, links: [UUID: [StitchLink]]) -> [ScanLocation] {
        oldestFirst(StitchLinkStore.connectedLocations(to: location, linkIndex: links))
    }

    /// The base of a map listed oldest first: its first space's name (`base(ofFirstSpace:)`).
    private static func base(ofMap map: [ScanLocation]) -> String? {
        guard let first = map.first else { return nil }
        return base(ofFirstSpace: first.name, madeAdjacent: first.scanCase == .linkAdjacent)
    }

    /// The name for a new space linked from `source`: numbered from the first space of the map
    /// `source` is in, and free on the whole device (two maps may both start at a "Lab").
    static func name(forSpaceAdjacentTo source: ScanLocation?, in context: ModelContext) -> String {
        let all = (try? context.fetch(FetchDescriptor<ScanLocation>())) ?? []
        let taken = Set(all.map(\.name))
        guard let source else { return next(base: fallbackBase, taken: taken) }
        let links = StitchLinkStore.incidentLinksByScanId(in: context)
        return next(base: base(ofMap: mapSpaces(of: source, links: links)) ?? fallbackBase, taken: taken)
    }

    /// Once per device: every space still named "Adjacent to ..." gets its map's numbered name.
    /// A name that does not start with the prefix was typed by someone and is never touched.
    /// Run after the stitch-link migration, which is what makes the maps known, and after
    /// `relabelBareNumbers`, so a number the earlier form gave is kept and not handed out again.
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
            let spaces = mapSpaces(of: location, links: links)
            guard let mapBase = base(ofMap: spaces) else { continue }
            for space in spaces where isLegacy(space.name) && renamed.insert(space.id).inserted {
                let numberedName = next(base: mapBase, taken: taken)
                taken.insert(numberedName)
                space.name = numberedName
            }
        }
        save(context, key: renumberedKey, defaults: defaults,
             what: "renumbered \(renamed.count) legacy adjacent space name(s)")
    }

    /// Once per device: a space a link flow made whose name is still the bare-numbered form of
    /// its own map ("Lab 2", "agr office v1 (2)") gets the link form with the same number
    /// ("Lab (link 2)", "agr office v1 (link 2)"), or the next free one if a space already has
    /// that name. Any other name, a space someone created, or a number after some other stem
    /// ("Garage 2" in the Lab map), was typed and is never touched. A name typed in exactly the
    /// app's form can't be told apart, and is renamed too.
    /// Run after the stitch-link migration, which is what makes the maps known.
    static func relabelBareNumbers(context: ModelContext, defaults: UserDefaults = .standard) {
        guard !defaults.bool(forKey: linkFormKey) else { return }
        guard let all = try? context.fetch(FetchDescriptor<ScanLocation>()) else { return }
        let candidates = all.filter { location in
            guard location.scanCase == .linkAdjacent, let split = splitNumber(location.name) else { return false }
            return location.name == bareNumbered(split.stem, split.number)
        }
        guard !candidates.isEmpty else {
            defaults.set(true, forKey: linkFormKey)
            return
        }
        let links = StitchLinkStore.incidentLinksByScanId(in: context)
        var taken = Set(all.map(\.name))
        var renamed = 0
        for location in oldestFirst(candidates) {
            guard let split = splitNumber(location.name),
                  split.stem == base(ofMap: mapSpaces(of: location, links: links)) else { continue }
            let kept = numbered(split.stem, split.number)
            let newName = taken.contains(kept) ? next(base: split.stem, taken: taken) : kept
            taken.remove(location.name)
            taken.insert(newName)
            location.name = newName
            renamed += 1
        }
        save(context, key: linkFormKey, defaults: defaults,
             what: "gave \(renamed) adjacent space name(s) the link form")
    }

    /// Saves a sweep and records that it ran; on failure the flag stays unset, so the next
    /// launch tries again.
    private static func save(_ context: ModelContext, key: String, defaults: UserDefaults, what: String) {
        do {
            try context.save()
            defaults.set(true, forKey: key)
            stitchLog.info("\(what, privacy: .public)")
        } catch {
            stitchLog.error("\(what, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
        }
    }
}
