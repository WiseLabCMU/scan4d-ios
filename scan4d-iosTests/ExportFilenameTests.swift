import XCTest
import SwiftData
@testable import scan4d_ios

/// `ExportFilename`: the space and scan names in a Share file's name. A regression shows up far
/// from the app: a file a Windows share refuses, a shell that splits it, or (with a "/") an
/// export that never writes its file.
final class ExportFilenameTests: XCTestCase {

    func testPart_keepsLettersDigitsAndDashDot() {
        XCTAssertEqual(ExportFilename.part("Lab", fallback: "x"), "Lab")
        XCTAssertEqual(ExportFilename.part("north-wing.v2", fallback: "x"), "north-wing.v2")
        XCTAssertEqual(ExportFilename.part("Scan 3", fallback: "x"), "Scan_3")
    }

    func testPart_turnsEveryOtherRunIntoOneUnderscore() {
        XCTAssertEqual(ExportFilename.part("agr office v1 (link 2)", fallback: "x"), "agr_office_v1_link_2")
        XCTAssertEqual(ExportFilename.part("2101 (2)", fallback: "x"), "2101_2")
        XCTAssertEqual(ExportFilename.part("Lab #3: north", fallback: "x"), "Lab_3_north")
        XCTAssertEqual(ExportFilename.part("a  __  b", fallback: "x"), "a_b")
        XCTAssertEqual(ExportFilename.part("  (Lab)  ", fallback: "x"), "Lab", "no underscore at either end")
    }

    func testPart_dropsWhatAPathOrWindowsCantHold() {
        let part = ExportFilename.part(#"Room 1/2 \ a:b*c?d"e<f>g|h"#, fallback: "x")
        XCTAssertEqual(part, "Room_1_2_a_b_c_d_e_f_g_h")
        for forbidden in #"/\:*?"<>| ()"# {
            XCTAssertFalse(part.contains(forbidden), "\(forbidden) in \(part)")
        }
    }

    func testPart_keepsLettersOfAnyLanguage_inOneForm() {
        XCTAssertEqual(ExportFilename.part("Küche 2", fallback: "x"), "Küche_2")
        XCTAssertEqual(ExportFilename.part("会议室", fallback: "x"), "会议室")
        // "ü" typed as u + combining diaeresis comes out as the one precomposed letter.
        XCTAssertEqual(ExportFilename.part("Ku\u{0308}che", fallback: "x"), "K\u{00FC}che")
        XCTAssertEqual(ExportFilename.part("Lab \u{1F3E0}", fallback: "x"), "Lab", "an emoji is not a letter")
    }

    func testPart_fallsBackWhenNothingIsLeft() {
        XCTAssertEqual(ExportFilename.part(nil, fallback: "Unknown_Location"), "Unknown_Location")
        XCTAssertEqual(ExportFilename.part("", fallback: "Scan"), "Scan")
        XCTAssertEqual(ExportFilename.part("( ) / !", fallback: "Scan"), "Scan")
    }

    func testPart_isCutToItsLimitWithoutATrailingUnderscore() {
        let long = ExportFilename.part(String(repeating: "abc ", count: 40), fallback: "x")
        XCTAssertLessThanOrEqual(long.count, ExportFilename.maxPartLength)
        XCTAssertFalse(long.hasSuffix("_"))
        XCTAssertTrue(long.hasPrefix("abc_abc_"))
    }

    @MainActor
    func testExportFilename_usesTheCleanedNames() throws {
        let context = try StitchTestSupport.makeInMemoryContext()
        let location = ScanLocation(name: "agr office v1 (link 2)")
        let scan = CapturedScan(name: "Scan 1", capturedAt: Date(timeIntervalSince1970: 1_700_000_000),
                                vertexCount: 0, faceCount: 0)
        context.insert(location)
        context.insert(scan)
        scan.location = location
        let name = scan.makeExportFilename(format: .ply)
        XCTAssertTrue(name.hasPrefix("scan4d_agr_office_v1_link_2_Scan_1_ply_1700000000_"), name)
        XCTAssertTrue(name.hasSuffix(".ply"), name)
        XCTAssertFalse(name.contains("("), name)
    }
}
