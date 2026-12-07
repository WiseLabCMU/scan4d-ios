import XCTest
import simd
@testable import scan4d_ios

/// `PlaneLabels`: a class 2 plane keeps the last label ARKit gave it, through a walk and from the
/// scan a Rescan extends. What these tests defend is the device finding behind it: ARKit drops a
/// plane's label between walks (the office's door, partition and largest wall), and a Rescan that
/// lost its wall labels could not register.
@MainActor
final class PlaneLabelsTests: XCTestCase {

    // MARK: Fixtures

    private func rect(_ width: Float, _ depth: Float) -> [SIMD3<Float>] {
        [SIMD3(-width / 2, 0, -depth / 2), SIMD3(width / 2, 0, -depth / 2),
         SIMD3(width / 2, 0, depth / 2), SIMD3(-width / 2, 0, depth / 2)]
    }

    private func horizontal(_ label: SemanticClass, id: UUID = UUID(), height: Float, size: Float = 1) -> PlaneSample {
        var pose = matrix_identity_float4x4
        pose.columns.3 = SIMD4(0, height, 0, 1)
        return PlaneSample(id: id, label: label, transform: pose, boundary: rect(size, size))
    }

    /// Normal along world +Z, standing on the floor, `offset` along Z.
    private func vertical(_ label: SemanticClass, id: UUID = UUID(), offset: Float) -> PlaneSample {
        let pose = simd_float4x4(SIMD4(1, 0, 0, 0), SIMD4(0, 0, 1, 0), SIMD4(0, -1, 0, 0), SIMD4(0, 1.2, offset, 1))
        return PlaneSample(id: id, label: label, transform: pose, boundary: rect(3, 2.4))
    }

    // MARK: Through a walk

    func testAPlaneKeepsItsLastLabelWhenARKitDropsIt() {
        let wall = UUID()
        var labels = PlaneLabels()
        labels.note(wall, .wall)
        labels.note(wall, .none)
        XCTAssertEqual(labels.label(for: wall, now: .none), .wall)
        let relabelled = labels.relabel([vertical(.none, id: wall, offset: -2)])
        XCTAssertEqual(relabelled.map(\.label), [.wall])
        XCTAssertEqual(relabelled.map(\.labelKept), [true])
    }

    func testANewerLabelReplacesTheOlderOne() {
        let plane = UUID()
        var labels = PlaneLabels()
        labels.note(plane, .wall)
        labels.note(plane, .door)
        XCTAssertEqual(labels.label(for: plane, now: .none), .door)
        // A label ARKit gives now wins over a remembered one, and is not marked as kept.
        let relabelled = labels.relabel([vertical(.window, id: plane, offset: -2)])
        XCTAssertEqual(relabelled.map(\.label), [.window])
        XCTAssertEqual(relabelled.map(\.labelKept), [false])
    }

    func testAPlaneNeverLabelledStaysUnlabelled() {
        let relabelled = PlaneLabels().relabel([horizontal(.none, height: 0.74)])
        XCTAssertEqual(relabelled.map(\.label), [.none])
        XCTAssertEqual(PlaneLabels().label(for: UUID(), now: .none), .none)
    }

    func testMemoryResetsAndNotes() {
        let memory = PlaneLabelMemory()
        let plane = UUID()
        memory.note(plane, .floor)
        XCTAssertEqual(memory.label(for: plane, now: .none), .floor)
        memory.reset(to: PlaneLabels())
        XCTAssertEqual(memory.label(for: plane, now: .none), .none)
        XCTAssertEqual(memory.snapshot.count, 0)
    }

    // MARK: From the scan a Rescan extends

    func testLabelsComeBackFromTheExtendedScansRoom() throws {
        let floor = horizontal(.floor, height: 0, size: 6)
        let wall = vertical(.wall, offset: -2)
        let door = vertical(.door, offset: 2)
        let ceiling = horizontal(.ceiling, height: 3.5, size: 2)
        let table = horizontal(.table, height: 0.74)
        let seat = horizontal(.seat, height: 0.45, size: 0.5)
        let saved = [floor, wall, door, ceiling, table, seat]
        let room = try XCTUnwrap(PlaneModel.build(planes: saved, featurePoints: [])).room

        let seeded = PlaneLabels(room: room)
        XCTAssertEqual(seeded.count, saved.count)
        // On the Rescan ARKit has dropped every label: each plane gets its saved one back.
        let unlabelled = saved.map {
            PlaneSample(id: $0.id, label: .none, transform: $0.transform, boundary: $0.boundary)
        }
        XCTAssertEqual(seeded.relabel(unlabelled).map(\.label), saved.map(\.label))
    }

    func testARoomPlanRoomSeedsNothing() {
        let surface = RoomPlanExportData.ExportSurface(
            id: UUID().uuidString, category: "wall",
            dimensions: RoomPlanExportData.Dimensions(width: 3, height: 2.4, depth: 0),
            transform: Array(repeating: 0, count: 16), confidence: "high")
        let room = RoomPlanExportData(version: 1, source: "roomplan", surfaces: [surface], objects: [])
        XCTAssertEqual(PlaneLabels(room: room).count, 0)
    }

    func testNoRoomBesideTheWorldMapSeedsNothing() {
        XCTAssertEqual(PlaneLabels(scanBesideWorldMap: nil).count, 0)
        let missing = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString).appendingPathComponent("arworldmap.map")
        XCTAssertEqual(PlaneLabels(scanBesideWorldMap: missing).count, 0)
    }

    func testRoomBesideTheWorldMapIsRead() throws {
        let wall = vertical(.wall, offset: -2)
        let room = try XCTUnwrap(PlaneModel.build(planes: [horizontal(.floor, height: 0, size: 6), wall],
                                                  featurePoints: [])).room
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try JSONEncoder().encode(room).write(to: dir.appendingPathComponent("roomplan.json"))
        let seeded = PlaneLabels(scanBesideWorldMap: dir.appendingPathComponent("arworldmap.map"))
        XCTAssertEqual(seeded.label(for: wall.id, now: .none), .wall)
    }

    // MARK: The save log

    func testReportSaysWhichLabelsWereKept() throws {
        let wall = UUID()
        var labels = PlaneLabels()
        labels.note(wall, .wall)
        let samples = labels.relabel([horizontal(.floor, height: 0, size: 6), vertical(.none, id: wall, offset: -2)])
        let model = try XCTUnwrap(PlaneModel.build(planes: samples, featurePoints: []))
        XCTAssertEqual(model.report.filter { $0.contains("label kept") }.count, 1,
                       model.report.joined(separator: "\n"))
        XCTAssertTrue(model.report.contains { $0.hasPrefix("wall V") && $0.contains("label kept") })
    }
}
