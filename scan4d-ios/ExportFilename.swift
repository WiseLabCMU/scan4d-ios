import Foundation

/// The parts of a Share file's name that come from names someone typed: the space's and the
/// scan's (`CapturedScan.makeExportFilename`).
///
/// A Share file goes wherever its receiver keeps files: Files, AirDrop to a Mac, a Windows share,
/// a shell, an upload form. So a part keeps only letters (in any language), digits, "-", "_" and
/// "."; every other run of characters, spaces and underscores included, becomes one "_", and none
/// is left at either end: "agr office v1 (link 2)" gives "agr_office_v1_link_2". A "/" would also
/// split the path the export is written to, and the file would never be made.
enum ExportFilename {
    /// The most characters a part keeps, so a long name can't push the file name past what a
    /// file system holds (255 bytes on APFS, NTFS and ext4).
    static let maxPartLength = 64

    /// `name` as a file-name part, or `fallback` when nothing of it is left.
    static func part(_ name: String?, fallback: String) -> String {
        var kept = ""
        var gap = false
        for character in (name ?? "").precomposedStringWithCanonicalMapping {
            if character.isLetter || character.isNumber || character == "-" || character == "." {
                if gap, !kept.isEmpty { kept.append("_") }
                gap = false
                kept.append(character)
            } else {
                gap = true
            }
        }
        if kept.count > maxPartLength {
            kept = String(kept.prefix(maxPartLength))
            while kept.hasSuffix("_") { kept.removeLast() }
        }
        return kept.isEmpty ? fallback : kept
    }
}
