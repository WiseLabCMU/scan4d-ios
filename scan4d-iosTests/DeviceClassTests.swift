import XCTest
@testable import scan4d_ios

/// `DeviceClass`: the Developer Mode "Capture As" rule and the per-scan judgements that follow the
/// class a scan was captured as rather than the device's current setting.
@MainActor
final class DeviceClassTests: XCTestCase {

    // MARK: effective(hardware:requested:)

    func testLiDARHardwareRunsAsRequestedClass() {
        XCTAssertEqual(DeviceClass.effective(hardware: .lidar, requested: 0), .lidar)
        XCTAssertEqual(DeviceClass.effective(hardware: .lidar, requested: 1), .lidar)
        XCTAssertEqual(DeviceClass.effective(hardware: .lidar, requested: 2), .noLiDAR)
    }

    func testNeverMoreCapableThanHardware() {
        XCTAssertEqual(DeviceClass.effective(hardware: .noLiDAR, requested: 1), .noLiDAR)
        XCTAssertEqual(DeviceClass.effective(hardware: .noLiDAR, requested: 0), .noLiDAR)
        XCTAssertEqual(DeviceClass.effective(hardware: .noLiDAR, requested: 2), .noLiDAR)
    }

    func testUnknownRequestMeansHardware() {
        XCTAssertEqual(DeviceClass.effective(hardware: .lidar, requested: 7), .lidar)
        XCTAssertEqual(DeviceClass.effective(hardware: .lidar, requested: -1), .lidar)
        XCTAssertEqual(DeviceClass.effective(hardware: .noLiDAR, requested: 7), .noLiDAR)
    }

    func testLowerNumberIsMoreCapable() {
        XCTAssertLessThan(DeviceClass.lidar, DeviceClass.noLiDAR)
        XCTAssertTrue(DeviceClass.lidar.hasLiDAR)
        XCTAssertFalse(DeviceClass.noLiDAR.hasLiDAR)
    }

    // MARK: Developer option

    func testCaptureAsIsADeveloperOptionDefaultingToHardware() {
        let stored = AppConstants.developerOptionDefaults[AppConstants.Key.simulatedDeviceClass]
        XCTAssertEqual(stored as? Int, 0)
        XCTAssertEqual(AppConstants.simulatedDeviceClass, 0)
    }

    func testRestoreDefaultsClearsCaptureAs() throws {
        let suite = "DeviceClassTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(2, forKey: AppConstants.Key.simulatedDeviceClass)
        AppConstants.restoreDeveloperDefaults(in: defaults)
        // The stored value is gone; what reads back is the registered default (the hardware's class).
        XCTAssertEqual(defaults.integer(forKey: AppConstants.Key.simulatedDeviceClass), 0)
        XCTAssertEqual(DeviceClass.effective(hardware: .lidar,
                                             requested: defaults.integer(forKey: AppConstants.Key.simulatedDeviceClass)),
                       .lidar)
    }

    func testDiagnosticsLineSaysWhenTheClassIsSimulated() {
        XCTAssertEqual(DeviceClass.diagnosticsLine(current: .noLiDAR, hardware: .noLiDAR), "Class 2 (no LiDAR)")
        XCTAssertEqual(DeviceClass.diagnosticsLine(current: .lidar, hardware: .lidar), "Class 1 (LiDAR)")
        XCTAssertEqual(DeviceClass.diagnosticsLine(current: .noLiDAR, hardware: .lidar),
                       "Class 2 (no LiDAR), simulated on Class 1 (LiDAR) hardware")
    }

    // MARK: Per-scan class

    func testScanRemembersItsClass() {
        let scan = CapturedScan(name: "t", vertexCount: 0, faceCount: 0)
        scan.deviceClassRaw = 2
        XCTAssertEqual(scan.deviceClass, .noLiDAR)
        XCTAssertFalse(scan.capturedWithLiDAR)
        scan.deviceClassRaw = 1
        XCTAssertEqual(scan.deviceClass, .lidar)
        XCTAssertTrue(scan.capturedWithLiDAR)
    }

    func testOlderScanIsJudgedByHardware() {
        let scan = CapturedScan(name: "t", vertexCount: 0, faceCount: 0)
        XCTAssertEqual(scan.deviceClassRaw, 0)
        XCTAssertNil(scan.deviceClass)
        XCTAssertEqual(scan.capturedWithLiDAR, DeviceClass.hardware.hasLiDAR)
    }

    // MARK: Capture integrity follows the scan's class

    func testClass2ScanIsNeverMissingDepth() {
        XCTAssertEqual(CaptureIntegrity.deficiencies(images: 100, cameras: 100, depth: 0, confidence: 0,
                                                     capturedWithLiDAR: false), [])
    }

    func testClass1ScanMissingDepthIsFlagged() {
        let deficient = CaptureIntegrity.deficiencies(images: 100, cameras: 100, depth: 0, confidence: 0,
                                                      capturedWithLiDAR: true)
        XCTAssertEqual(deficient.count, 2)
    }
}
