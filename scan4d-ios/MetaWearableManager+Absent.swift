// Stands in for MetaWearableManager in a build without the Meta glasses, which is the default
// (docs/BUILDING.md, "Optional features"). It never has a device, so the capture code that asks
// it about glasses needs no conditions of its own.
#if !META
import Observation
import UIKit

@Observable
@MainActor
final class MetaWearableManager {
    static let shared = MetaWearableManager()

    struct WearableDevice: Identifiable {
        let id: String
        let name: String
    }

    let connectedDevices: [WearableDevice] = []
    let isStreaming = false
    let permissionGranted = false
    let deviceUpdateRequired = false
    let appUpdateRequired = false
    let latestProxyImage: UIImage? = nil
    var connectionFailed = false
    var activeCaptureSession: FrameCaptureSession?

    private init() {}

    static func configure() {}
    static func handle(_ url: URL) {}
    func startStreaming() {}
    func stopStreaming() {}
    func openFirmwareUpdate() {}
}
#endif
