import SwiftUI
import SwiftData
import simd

// MARK: - Floor Map
//
// One stitched map seen from above (FloorPlan): every space drawn where the stitch puts it, in
// its own colour (SpaceTint), one plan per level with the highest on top. It is the body of a
// cluster card in the Scans tab's map view (StitchGraphView, `.floorPlan`).
//
// A tap on a room opens that space; in edit mode it selects it for the bulk actions. This is the
// finder for a place nobody named: its position and shape say which one it is.

struct FloorMapView: View {
    let component: [UUID]
    let graph: StitchGraph
    let isEditing: Bool
    @Binding var selectedLocations: Set<PersistentIdentifier>
    /// Per-space status while a bulk Post-process runs (as on the tiles).
    var processingByLocation: [UUID: String] = [:]
    /// Changes when rooms may have moved (a join was fine-tuned in the 3D render).
    var refresh = 0
    /// The width a plan is fitted to.
    let availableWidth: CGFloat
    let onOpenSpace: (ScanLocation) -> Void

    @State private var plan: FloorPlan.Plan?
    /// Zoom on top of the fitted scale; a pinch changes it.
    @State private var zoom: CGFloat = 1
    @GestureState private var pinch: CGFloat = 1

    /// Points per metre limits for the fitted scale: a single room should not fill the screen,
    /// and a whole storey should not shrink until its names collide.
    private static let fittedScale: ClosedRange<CGFloat> = 9...44
    private static let maxZoom: CGFloat = 6
    /// The least width a room's name may take, however narrow the room is drawn.
    private static let minChipWidth: CGFloat = 104

    private struct PlanKey: Hashable {
        let component: [UUID]
        let refresh: Int
    }

    var body: some View {
        Group {
            if let plan {
                if plan.isEmpty {
                    Text("No floor plan for this map yet")
                        .font(.caption)
                        .foregroundColor(.gray)
                        .frame(width: availableWidth, height: 80)
                } else {
                    levels(plan)
                }
            } else {
                ProgressView()
                    .frame(width: availableWidth, height: 120)
            }
        }
        .task(id: PlanKey(component: component, refresh: refresh)) {
            plan = await StitchGraphBuilder.floorPlan(for: component, in: graph)
        }
    }

    // MARK: Scale

    /// Points per metre that fits the widest level to the screen, within `fittedScale`.
    private func fitted(_ plan: FloorPlan.Plan) -> CGFloat {
        let width = CGFloat(max(plan.maxWidth, 0.1))
        return min(max(availableWidth / width, Self.fittedScale.lowerBound), Self.fittedScale.upperBound)
    }

    /// The lowest zoom: 1, or less when the fitted scale's floor left the plan wider than the
    /// screen, so a pinch can still bring the whole storey into view.
    private func minZoom(_ plan: FloorPlan.Plan) -> CGFloat {
        let width = CGFloat(max(plan.maxWidth, 0.1))
        return min(1, availableWidth / (width * fitted(plan)))
    }

    private func clampedZoom(_ value: CGFloat, _ plan: FloorPlan.Plan) -> CGFloat {
        min(max(value, minZoom(plan)), Self.maxZoom)
    }

    // MARK: Levels

    private func levels(_ plan: FloorPlan.Plan) -> some View {
        let scale = fitted(plan) * clampedZoom(zoom * pinch, plan)
        return VStack(alignment: .leading, spacing: 18) {
            ForEach(plan.levels) { level in
                VStack(alignment: .leading, spacing: 6) {
                    if plan.levels.count > 1 {
                        Text(level.title)
                            .font(.caption.weight(.semibold))
                            .foregroundColor(.white.opacity(0.7))
                    }
                    levelView(level, scale: scale)
                }
            }
            if plan.hasPlaceholders {
                HStack(spacing: 6) {
                    Image(systemName: "square.dashed")
                    Text("Dashed: no room model yet. Open the space and process its scan.")
                }
                .font(.caption2)
                .foregroundColor(.gray)
            }
        }
        .frame(minWidth: availableWidth, alignment: .leading)
        .simultaneousGesture(
            MagnifyGesture()
                .updating($pinch) { value, state, _ in state = value.magnification }
                .onEnded { value in zoom = clampedZoom(zoom * value.magnification, plan) }
        )
    }

    private func point(_ position: SIMD2<Float>, in level: FloorPlan.Level, scale: CGFloat) -> CGPoint {
        CGPoint(x: CGFloat(position.x - level.min.x) * scale, y: CGFloat(position.y - level.min.y) * scale)
    }

    private func levelView(_ level: FloorPlan.Level, scale: CGFloat) -> some View {
        let size = CGSize(width: CGFloat(level.size.x) * scale, height: CGFloat(level.size.y) * scale)
        return ZStack(alignment: .topLeading) {
            Canvas { context, _ in
                for room in level.rooms { draw(room, in: level, scale: scale, context: &context) }
                for join in level.joins where join.leadsToLevel == nil {
                    drawDoor(at: point(join.position, in: level, scale: scale), context: &context)
                }
            }
            .frame(width: size.width, height: size.height)

            let wayMarks = level.joins.filter { $0.leadsToLevel != nil }
                .map { point($0.position, in: level, scale: scale) }
            ForEach(level.rooms) { room in
                let anchor = chipPosition(point(room.center, in: level, scale: scale), clearOf: wayMarks)
                // Centred on its anchor but kept inside the level: a name is often wider than a
                // narrow room, and at the plan's edge it would hang off the card.
                nameChip(room, scale: scale)
                    .alignmentGuide(.leading) { chip in
                        -min(max(anchor.x - chip.width / 2, 0), max(size.width - chip.width, 0))
                    }
                    .alignmentGuide(.top) { chip in
                        -min(max(anchor.y - chip.height / 2, 0), max(size.height - chip.height, 0))
                    }
            }

            // Ways to another level: an arrow where the join is, on both levels it connects.
            // Above the names, so a join in the middle of a small room still shows.
            ForEach(level.joins.filter { $0.leadsToLevel != nil }) { join in
                let other = join.leadsToLevel ?? level.id
                Image(systemName: other > level.id ? "arrow.up.circle.fill" : "arrow.down.circle.fill")
                    .font(.system(size: 18))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.black, .white)
                    .position(point(join.position, in: level, scale: scale))
                    .allowsHitTesting(false)
                    .accessibilityLabel("Way to Level \(other + 1)")
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .contentShape(Rectangle())
        // A plain tap is dropped by the two-axis scroll view the map sits in (see the cluster
        // header's capsules); a simultaneous one is recognised.
        .simultaneousGesture(SpatialTapGesture().onEnded { tap in
            let position = SIMD2(Float(tap.location.x / scale) + level.min.x,
                                 Float(tap.location.y / scale) + level.min.y)
            if let id = FloorPlan.room(at: position, in: level) { activate(id) }
        })
    }

    // MARK: Drawing

    private func path(_ polygon: [SIMD2<Float>], in level: FloorPlan.Level, scale: CGFloat) -> Path {
        var shape = Path()
        guard let first = polygon.first else { return shape }
        shape.move(to: point(first, in: level, scale: scale))
        for corner in polygon.dropFirst() { shape.addLine(to: point(corner, in: level, scale: scale)) }
        shape.closeSubpath()
        return shape
    }

    private func isSelected(_ id: UUID) -> Bool {
        guard isEditing, let location = graph.nodesById[id]?.location else { return false }
        return selectedLocations.contains(location.persistentModelID)
    }

    private func draw(_ room: FloorPlan.Room, in level: FloorPlan.Level, scale: CGFloat,
                      context: inout GraphicsContext) {
        let tint = SpaceTint.color(graph.tint(of: room.id))
        let selected = isSelected(room.id)
        let outline = path(room.outline, in: level, scale: scale)
        guard room.hasModel else {
            context.fill(outline, with: .color(tint.opacity(selected ? 0.35 : 0.12)))
            context.stroke(outline, with: .color(selected ? .cyan : tint.opacity(0.9)),
                           style: StrokeStyle(lineWidth: selected ? 2.5 : 1.5, dash: [5, 4]))
            return
        }
        if room.floors.isEmpty {
            context.fill(outline, with: .color(tint.opacity(selected ? 0.4 : 0.18)))
        } else {
            for floor in room.floors {
                context.fill(path(floor, in: level, scale: scale), with: .color(tint.opacity(selected ? 0.5 : 0.28)))
            }
        }
        var walls = Path()
        for wall in room.walls {
            walls.move(to: point(wall.start, in: level, scale: scale))
            walls.addLine(to: point(wall.end, in: level, scale: scale))
        }
        context.stroke(walls, with: .color(tint), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
        if selected {
            context.stroke(outline, with: .color(.cyan), style: StrokeStyle(lineWidth: 2.5))
        }
    }

    /// A join between two spaces of this level: a small dot where they meet.
    private func drawDoor(at center: CGPoint, context: inout GraphicsContext) {
        let dot = Path(ellipseIn: CGRect(x: center.x - 3.5, y: center.y - 3.5, width: 7, height: 7))
        context.fill(dot, with: .color(.white))
        context.stroke(dot, with: .color(.black.opacity(0.6)), lineWidth: 1)
    }

    // MARK: Names

    /// Where a room's name goes: its centre, or just below a level arrow that sits there (stairs
    /// scanned as their own small space put the join mid-room), so neither covers the other.
    private func chipPosition(_ center: CGPoint, clearOf wayMarks: [CGPoint]) -> CGPoint {
        let covered = wayMarks.contains { abs($0.x - center.x) < 64 && abs($0.y - center.y) < 20 }
        return covered ? CGPoint(x: center.x, y: center.y + 24) : center
    }

    private func nameChip(_ room: FloorPlan.Room, scale: CGFloat) -> some View {
        let location = graph.nodesById[room.id]?.location
        let name = location?.name ?? "Space"
        let selected = isSelected(room.id)
        let across = room.outline.map(\.x)
        let roomWidth = CGFloat((across.max() ?? 0) - (across.min() ?? 0)) * scale
        return HStack(spacing: 4) {
            if isEditing {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .foregroundColor(selected ? .cyan : .gray)
            } else {
                Circle()
                    .fill(SpaceTint.color(graph.tint(of: room.id)))
                    .frame(width: 8, height: 8)
            }
            if let message = processingByLocation[room.id] {
                ProgressView()
                    .progressViewStyle(CircularProgressViewStyle(tint: .white))
                    .scaleEffect(0.5)
                    .frame(width: 10, height: 10)
                Text(message).fittedLabel()
            } else {
                // Shrinks before it is cut, and is cut in the middle: numbered names
                // ("Lab (link 2)", "Lab (link 3)") differ at the end.
                Text(name).fittedLabel().truncationMode(.middle)
            }
        }
        .font(.caption2.weight(.semibold))
        .foregroundColor(.white)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(Color.black.opacity(0.62))
        .clipShape(Capsule())
        // As wide as its words, up to the room's width; a narrow room still gets `minChipWidth`,
        // enough for a default name at full size.
        .frame(maxWidth: max(Self.minChipWidth, roomWidth))
        .fixedSize()
        // The level's tap gesture decides which room a touch means; the chip only shows the name.
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityHint(isEditing ? "Selects this space" : "Opens this space")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { activate(room.id) }
    }

    private func activate(_ id: UUID) {
        guard let location = graph.nodesById[id]?.location else { return }
        guard isEditing else {
            onOpenSpace(location)
            return
        }
        let selection = location.persistentModelID
        if selectedLocations.contains(selection) {
            selectedLocations.remove(selection)
        } else {
            selectedLocations.insert(selection)
        }
    }
}
