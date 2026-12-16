import ARKit
import Foundation
#if canImport(RoomPlan)
import RoomPlan
#endif

// MARK: - Device class (what a capture can measure)

/// The iOS device classes of the HVAC Scanner planning deck, numbered as the deck and the Android
/// prototype (`scan4d-android`, private, not in this repo) number them:
///
/// - **Class 1, `lidar`:** iPhone Pro and iPad Pro with LiDAR. Measured depth, the live mesh,
///   RoomPlan.
/// - **Class 2, `noLiDAR`:** every other ARKit iPhone and iPad. Tracking at true scale and ARKit's
///   labelled planes; no depth of the room.
///
/// A capture runs as `current`: the hardware's own class, or a LESS capable class picked in
/// Developer Mode (Settings → Capture As), never a more capable one. That is what lets a LiDAR
/// device record class 2 data of the same room for a quality comparison. A LiDAR device running as
/// class 2 still has the sensor inside ARKit, which may help its plane detection, so a simulated
/// class 2 scan can look better than one from real class 2 hardware.
///
/// `nonisolated`: read from the AR delegate queue and from save-time background work, and it
/// touches no actor-isolated state (the project defaults to MainActor isolation).
nonisolated enum DeviceClass: Int, CaseIterable, Comparable, Sendable {
    /// Class 1: LiDAR (measured depth, live mesh, RoomPlan).
    case lidar = 1
    /// Class 2: no LiDAR (tracking and labelled planes only).
    case noLiDAR = 2

    /// A LOWER number is the MORE capable class, as in the deck.
    static func < (lhs: DeviceClass, rhs: DeviceClass) -> Bool { lhs.rawValue < rhs.rawValue }

    /// What this hardware is. Fixed for the process.
    static let hardware: DeviceClass =
        ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh) ? .lidar : .noLiDAR

    /// The class a capture runs as, from the hardware's class and the Developer Mode request
    /// (`AppConstants.Key.simulatedDeviceClass`; 0 or any unknown value = the hardware's class).
    /// Never more capable than the hardware: asking a class 2 device for class 1 gives class 2.
    /// Pure, so the rule is testable without a device.
    static func effective(hardware: DeviceClass, requested: Int) -> DeviceClass {
        guard let asked = DeviceClass(rawValue: requested) else { return hardware }
        return max(hardware, asked)
    }

    /// The class captures run as right now. Read at the capture transitions; the Settings picker
    /// is disabled while a capture is active (`ScanStore.isCaptureActive`), so it does not change
    /// under a recording.
    static var current: DeviceClass {
        effective(hardware: hardware,
                  requested: UserDefaults.standard.integer(forKey: AppConstants.Key.simulatedDeviceClass))
    }

    /// True when a capture runs as a less capable class than the hardware.
    static var isSimulated: Bool { current != hardware }

    var hasLiDAR: Bool { self == .lidar }

    /// Whether captures may request LiDAR scene depth (`.sceneDepth` frame semantics).
    static var allowsSceneDepth: Bool {
        current.hasLiDAR && ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth)
    }

    /// Whether captures run RoomPlan. Class 2 records ARKit's labelled planes instead
    /// (`PlaneModel`).
    static var allowsRoomPlan: Bool {
        #if canImport(RoomPlan)
        return current.hasLiDAR && RoomCaptureSession.isSupported
        #else
        return false
        #endif
    }

    /// The small label the capture screen shows on class 2, real or simulated.
    static let captureLabel = "Depth estimate only"

    /// The diagnostics header's line: the class captures run as, and the hardware's when the two
    /// differ. Pure, for tests; the header passes `current` and `hardware`.
    static func diagnosticsLine(current: DeviceClass, hardware: DeviceClass) -> String {
        current == hardware ? current.settingsName
            : "\(current.settingsName), simulated on \(hardware.settingsName) hardware"
    }

    /// The name Settings shows for this class.
    var settingsName: String {
        switch self {
        case .lidar:   return "Class 1 (LiDAR)"
        case .noLiDAR: return "Class 2 (no LiDAR)"
        }
    }
}
