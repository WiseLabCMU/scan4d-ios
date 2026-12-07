import Foundation
import os

// MARK: - Class 2 plane labels that stick

/// What ARKit last called each class 2 plane, by anchor id.
///
/// ARKit's plane labels come and go. In the first class 2 device runs (2026-12-07) the office's
/// door plane and its partition came back unlabelled on the first Rescan, and its largest wall on
/// the second; with that wall unlabelled, the second Rescan had one wall pair to register on and
/// registration needs two. So a plane keeps the last label ARKit gave it other than none: through
/// a walk, and on a Rescan from the scan it extends (plane ids survive in the world map). When
/// ARKit gives a plane a different label, the newer one wins.
nonisolated struct PlaneLabels: Sendable {
    private(set) var byPlane: [UUID: SemanticClass] = [:]

    init() {}

    /// The labels saved in `room`, when it is a class 2 plane model (`source` `arkit_planes`): its
    /// ids are plane ids. Empty for a RoomPlan room, whose ids are RoomPlan's own.
    init(room: RoomPlanExportData) {
        guard room.source == PlaneModel.roomSource else { return }
        for surface in room.surfaces {
            note(UUID(uuidString: surface.id), Self.label(surfaceCategory: surface.category))
        }
        for object in room.objects {
            note(UUID(uuidString: object.id), Self.label(objectCategory: object.category))
        }
    }

    /// The labels saved by the scan whose world map is `worldMapURL` (the `roomplan.json` beside
    /// it). Empty when there is no such file.
    init(scanBesideWorldMap worldMapURL: URL?) {
        guard let url = worldMapURL?.deletingLastPathComponent().appendingPathComponent("roomplan.json"),
              let data = try? Data(contentsOf: url),
              let room = try? JSONDecoder().decode(RoomPlanExportData.self, from: data) else {
            self.init()
            return
        }
        self.init(room: room)
    }

    var count: Int { byPlane.count }

    /// Remembers `label` for plane `id`. `.none` is never remembered: it is what a label falls
    /// back from.
    mutating func note(_ id: UUID?, _ label: SemanticClass) {
        guard let id, label != .none else { return }
        byPlane[id] = label
    }

    /// `label`, ARKit's label for plane `id` now; when that is `.none`, the last label noted for it.
    func label(for id: UUID, now label: SemanticClass) -> SemanticClass {
        label != .none ? label : byPlane[id] ?? .none
    }

    /// `samples`, each unlabelled one given the last label noted for it (and `labelKept` set).
    func relabel(_ samples: [PlaneSample]) -> [PlaneSample] {
        samples.map { sample in
            guard sample.label == .none, let kept = byPlane[sample.id] else { return sample }
            return PlaneSample(id: sample.id, label: kept, transform: sample.transform,
                               boundary: sample.boundary, extentRotation: sample.extentRotation,
                               labelKept: true)
        }
    }

    /// The label a class 2 `roomplan.json` surface category was written from
    /// (`FramedPlane.surfaceCategory`): ceilings are written as `unknown`.
    static func label(surfaceCategory category: String) -> SemanticClass {
        switch category {
        case "wall":    return .wall
        case "floor":   return .floor
        case "door":    return .door
        case "window":  return .window
        case "unknown": return .ceiling
        default:        return .none
        }
    }

    /// The label a class 2 `roomplan.json` object category was written from
    /// (`FramedPlane.objectCategory`): seats are written as `chair`.
    static func label(objectCategory category: String) -> SemanticClass {
        switch category {
        case "table": return .table
        case "chair": return .seat
        default:      return .none
        }
    }
}

/// `PlaneLabels` for a capture in progress: reset on main at record start, noted from the AR
/// session's delegate queue on every plane update while recording, read on main at the Stop tap.
nonisolated final class PlaneLabelMemory: Sendable {
    private let state = OSAllocatedUnfairLock(initialState: PlaneLabels())

    func reset(to labels: PlaneLabels) { state.withLock { $0 = labels } }

    func note(_ id: UUID, _ label: SemanticClass) { state.withLock { $0.note(id, label) } }

    func label(for id: UUID, now label: SemanticClass) -> SemanticClass {
        state.withLock { $0.label(for: id, now: label) }
    }

    var snapshot: PlaneLabels { state.withLock { $0 } }
}
