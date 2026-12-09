import SwiftUI
import SwiftData

// MARK: - The Scans tab's grid view (REQ-042)

/// Every space as a tile, in the order picked from the tab's sort menu (LibraryOrder.swift).
/// With Group Connected Maps on, each stitched map folds into one tile, so spaces on their own
/// are easy to browse past a building of linked rooms; a tap opens the group in place, under a
/// header that folds it back. In edit mode a tap selects for the bulk actions, and a folded
/// group's tile selects all of its spaces.
struct LibraryGridView: View {
    let locations: [ScanLocation]
    let isEditing: Bool
    @Binding var selectedLocations: Set<PersistentIdentifier>
    /// Per-location status while a bulk Post-process runs (locationId → step message).
    var processingByLocation: [UUID: String] = [:]
    var sort: LibrarySort = .date
    var ascending = false
    var groupLinked = false
    /// Each stitched map's spaces (`StitchGraph.components`), nil until first built. The parent
    /// keeps them, so stepping through the tab's views doesn't start from nothing each time.
    @Binding var linkedGroups: [[UUID]]?
    /// The groups open in place, by `LibraryGroup.id`.
    @Binding var openGroups: Set<UUID>

    private var columns: [GridItem] {
        [GridItem(.adaptive(minimum: AppConstants.libraryTileMinWidth), spacing: AppConstants.libraryGridSpacing)]
    }

    /// What the groups are built from: they are rebuilt when a space comes or goes, or a scan
    /// does (a stitch goes with its scan).
    private struct GroupsKey: Equatable {
        let grouped: Bool
        let spaces: [UUID]
        let scans: [Int]
    }

    private var groupsKey: GroupsKey {
        GroupsKey(grouped: groupLinked, spaces: locations.map { $0.id }, scans: locations.map { $0.scans.count })
    }

    var body: some View {
        ZStack {
            if groupLinked && linkedGroups == nil {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                grid
            }
        }
        .task(id: groupsKey) {
            guard groupLinked else { return }
            linkedGroups = await StitchGraphBuilder.build(from: locations).components
        }
    }

    private var grid: some View {
        let lookup: [UUID: ScanLocation] = Dictionary(locations.map { ($0.id, $0) },
                                                      uniquingKeysWith: { first, _ in first })
        let spaces = locations.map { LibrarySpace(id: $0.id, name: $0.name, date: $0.lastScannedAt) }
        let entries = LibraryOrder.entries(spaces: spaces, groups: groupLinked ? (linkedGroups ?? []) : [],
                                           sort: sort, ascending: ascending)
        let runs = LibraryOrder.runs(entries, open: groupLinked ? openGroups : [])
        return ScrollView {
            LazyVGrid(columns: columns, spacing: AppConstants.libraryGridSpacing) {
                ForEach(runs) { run in
                    switch run.kind {
                    case .tiles(let tiles):
                        Section {
                            ForEach(tiles) { entry in
                                cell(entry, lookup: lookup)
                            }
                        }
                    case .open(let group):
                        Section {
                            ForEach(group.members, id: \.self) { id in
                                if let location = lookup[id] {
                                    spaceTile(location, inGroup: true)
                                }
                            }
                        } header: {
                            openHeader(group, members: group.members.compactMap { lookup[$0] })
                        }
                    }
                }
            }
            .padding()
        }
    }

    @ViewBuilder
    private func cell(_ entry: LibraryEntry, lookup: [UUID: ScanLocation]) -> some View {
        switch entry {
        case .space(let id):
            if let location = lookup[id] {
                spaceTile(location, inGroup: false)
            }
        case .group(let group):
            groupTile(group, members: group.members.compactMap { lookup[$0] })
        }
    }

    /// A space's tile: opens the space, or in edit mode selects it. In an open group it carries
    /// the group's green outline, so the group reads apart from the tiles after it.
    private func spaceTile(_ location: ScanLocation, inGroup: Bool) -> some View {
        let pid = location.persistentModelID
        let selected = selectedLocations.contains(pid)
        return ZStack(alignment: .topTrailing) {
            NavigationLink(value: location) {
                LocationGridTile(location: location, processingMessage: processingByLocation[location.id])
                    .overlay {
                        if inGroup {
                            RoundedRectangle(cornerRadius: AppConstants.libraryTileCornerRadius)
                                .stroke(Color.green.opacity(AppConstants.libraryGroupStrokeOpacity), lineWidth: 1)
                        }
                    }
            }
            .buttonStyle(.plain)
            .disabled(isEditing)
            .opacity(isEditing ? AppConstants.libraryEditingTileOpacity : 1.0)

            if isEditing {
                selectionMark(selected ? .all : .unselected)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            guard isEditing else { return }
            setSelected([pid], !selected)
        }
    }

    /// A folded group's tile: opens the group in place, or in edit mode selects all its spaces
    /// (or lets go of them, once all are selected).
    private func groupTile(_ group: LibraryGroup, members: [ScanLocation]) -> some View {
        let ids = members.map { $0.persistentModelID }
        let state = GroupSelection(ids.map { selectedLocations.contains($0) })
        return Button {
            if isEditing {
                setSelected(ids, state != .all)
            } else {
                withAnimation { _ = openGroups.insert(group.id) }
            }
        } label: {
            ZStack(alignment: .topTrailing) {
                LinkedGroupTile(members: members,
                                processingMessage: group.members.lazy.compactMap { processingByLocation[$0] }.first)
                    .opacity(isEditing ? AppConstants.libraryEditingTileOpacity : 1.0)
                if isEditing {
                    selectionMark(state)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityHint(isEditing ? "Selects every map in this group" : "Shows the maps in this group")
    }

    /// An open group's header, a row of its own above its tiles: a tap folds the group back
    /// into one tile. In edit mode it also selects the whole group.
    private func openHeader(_ group: LibraryGroup, members: [ScanLocation]) -> some View {
        let ids = members.map { $0.persistentModelID }
        let state = GroupSelection(ids.map { selectedLocations.contains($0) })
        return HStack(spacing: 12) {
            Button {
                withAnimation { _ = openGroups.remove(group.id) }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "link")
                        .foregroundColor(.green)
                    Text("\(members.count) connected \(members.count == 1 ? "map" : "maps")")
                        .foregroundColor(.white)
                    Image(systemName: "chevron.up")
                        .foregroundColor(.cyan)
                }
                .font(.headline)
                .fittedLabel()
            }
            .buttonStyle(.plain)
            .accessibilityHint("Folds them back into one tile")

            Spacer(minLength: 0)

            if isEditing {
                Button {
                    setSelected(ids, state != .all)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: state.symbol)
                        Text(state == .all ? "Deselect Group" : "Select Group")
                    }
                    .font(.subheadline)
                    .fittedLabel()
                    .foregroundColor(state == .unselected ? .gray : .cyan)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.top, AppConstants.libraryGroupHeaderTopPadding)
    }

    /// The edit-mode mark on a tile's corner.
    private func selectionMark(_ state: GroupSelection) -> some View {
        Image(systemName: state.symbol)
            .font(.title2)
            .foregroundColor(state == .unselected ? .gray : .cyan)
            .background(Circle().fill(Color.white).padding(4))
            .offset(x: 8, y: -8)
    }

    private func setSelected(_ ids: [PersistentIdentifier], _ selected: Bool) {
        if selected {
            selectedLocations.formUnion(ids)
        } else {
            selectedLocations.subtract(ids)
        }
    }
}

/// How much of a group the edit-mode selection holds.
private enum GroupSelection {
    case unselected
    case partly
    case all

    init(_ selected: [Bool]) {
        if !selected.isEmpty && selected.allSatisfy({ $0 }) {
            self = .all
        } else if selected.contains(true) {
            self = .partly
        } else {
            self = .unselected
        }
    }

    var symbol: String {
        switch self {
        case .unselected: return "circle"
        case .partly: return "minus.circle.fill"
        case .all: return "checkmark.circle.fill"
        }
    }
}

// MARK: - A folded group's tile

/// A stitched map folded into one tile, sized like a space's tile: its rooms' pictures, their
/// names, how many there are and when one was last scanned, with the green outline the graph
/// view's cluster cards have and the edge of a second card behind it.
struct LinkedGroupTile: View {
    /// The group's spaces in the grid's order; the first one placed the group there.
    let members: [ScanLocation]
    /// The step a bulk Post-process is running on one of them, if any.
    var processingMessage: String?

    private var radius: CGFloat { AppConstants.libraryTileCornerRadius }

    private var newestScan: CapturedScan? {
        members.compactMap { $0.newestScan }.max { $0.capturedAt < $1.capturedAt }
    }

    var body: some View {
        VStack(spacing: 0) {
            mosaic
                .frame(height: AppConstants.libraryTileImageHeight)
                .clipped()

            VStack(alignment: .leading, spacing: 4) {
                Text(members.map { $0.name }.joined(separator: ", "))
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .foregroundColor(.white)
                    .lineLimit(1)

                HStack(spacing: 4) {
                    Image(systemName: "link")
                        .foregroundColor(.green)
                    Text("\(members.count) maps")
                        .foregroundColor(.white.opacity(0.7))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if let newestScan {
                        Text(newestScan.timeSinceCapture)
                            .foregroundColor(.white.opacity(0.7))
                            .lineLimit(1)
                    }
                }
                .font(.caption2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(Color.white.opacity(0.05))
        }
        .clipShape(RoundedRectangle(cornerRadius: radius))
        .overlay(
            RoundedRectangle(cornerRadius: radius)
                .stroke(Color.green.opacity(AppConstants.libraryGroupStrokeOpacity), lineWidth: 1)
        )
        .background(alignment: .top) {
            // The top of a second card, just showing above this one: a stack, folded.
            RoundedRectangle(cornerRadius: radius / 2)
                .fill(Color.green.opacity(AppConstants.libraryGroupStrokeOpacity))
                .frame(height: AppConstants.libraryGroupStackOffset * 2)
                .padding(.horizontal, AppConstants.libraryGroupStackInset)
                .offset(y: -AppConstants.libraryGroupStackOffset)
        }
        .overlay(alignment: .bottom) {
            // Bulk Post-process: which step is running on one of these maps.
            if let processingMessage {
                HStack(spacing: 6) {
                    ProgressView()
                        .progressViewStyle(CircularProgressViewStyle(tint: .white))
                        .scaleEffect(0.6)
                    Text(processingMessage)
                        .font(.caption2)
                        .foregroundColor(.white)
                        .lineLimit(1)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(.ultraThinMaterial)
                .clipShape(Capsule())
                .padding(.bottom, 8)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(members.count) connected maps: \(members.map { $0.name }.joined(separator: ", "))")
    }

    /// Up to four rooms' pictures: two side by side, or two rows of two; the last says how many
    /// more rooms the group has.
    private var mosaic: some View {
        let shown = Array(members.prefix(AppConstants.libraryGroupMosaicMax))
        let more = members.count - shown.count
        let rows: [Range<Int>] = shown.count <= 2 ? [0..<shown.count] : [0..<2, 2..<shown.count]
        return VStack(spacing: AppConstants.libraryGroupMosaicSpacing) {
            ForEach(rows, id: \.lowerBound) { row in
                HStack(spacing: AppConstants.libraryGroupMosaicSpacing) {
                    ForEach(row, id: \.self) { index in
                        SpaceThumbnail(location: shown[index])
                            .overlay {
                                if more > 0 && index == shown.count - 1 {
                                    ZStack {
                                        Color.black.opacity(AppConstants.libraryGroupMoreDim)
                                        Text("+\(more)")
                                            .font(.headline)
                                            .foregroundColor(.white)
                                    }
                                }
                            }
                    }
                }
            }
        }
    }
}

/// One room's picture in a group's mosaic: the colored preview of its newest room scan, else
/// that scan's camera thumbnail, as on the space's own tile.
private struct SpaceThumbnail: View {
    let location: ScanLocation
    @State private var image: UIImage?

    var body: some View {
        Color.gray.opacity(0.2)
            .overlay {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                } else {
                    Image(systemName: "photo")
                        .foregroundColor(.white.opacity(0.4))
                }
            }
            .clipped()
            .task(id: location.updatedAt) {
                guard let latest = location.latestRoomScan else {
                    image = nil
                    return
                }
                let preview = latest.modelPreviewURL
                let fallback = latest.thumbnailURL
                let size = AppConstants.libraryGroupThumbMaxPixel
                if let found = await ThumbnailCache.image(for: preview, maxPixel: size) {
                    image = found
                } else {
                    image = await ThumbnailCache.image(for: fallback, maxPixel: size)
                }
            }
    }
}

// MARK: - Previews

#Preview("LibraryGridView, grouped") {
    let config = ModelConfiguration(isStoredInMemoryOnly: true)
    // swiftlint:disable:next force_try
    let container = try! ModelContainer(for: ScanLocation.self, CapturedScan.self, configurations: config)
    let names = ["Lab", "Kitchen", "Lab (link 2)", "Garage", "Lab (link 3)", "Lab (link 10)", "Office"]
    let locations: [ScanLocation] = names.enumerated().map { index, name in
        let location = ScanLocation(name: name)
        location.scans.append(CapturedScan(name: "Scan", capturedAt: Date().addingTimeInterval(-3600 * Double(index + 1)),
                                           vertexCount: 1500, faceCount: 2000))
        container.mainContext.insert(location)
        return location
    }
    // The Lab rooms are one stitched map. Constant bindings: the preview has no stitch links,
    // so the grid's own rebuild of the groups is dropped and these stay.
    let lab: [UUID] = locations.filter { $0.name.hasPrefix("Lab") }.map { $0.id }
    return NavigationStack {
        LibraryGridView(locations: locations, isEditing: false, selectedLocations: .constant([]),
                        sort: .name, ascending: true, groupLinked: true,
                        linkedGroups: .constant([lab]), openGroups: .constant([]))
            .background(Color.black)
    }
    .modelContainer(container)
    .preferredColorScheme(.dark)
}

#Preview("LinkedGroupTile") {
    let names = ["Lab", "Lab (link 2)", "Lab (link 3)", "Lab (link 4)", "Lab (link 5)", "Lab (link 6)"]
    let members: [ScanLocation] = names.map { name in
        let location = ScanLocation(name: name)
        location.scans.append(CapturedScan(name: "Scan", vertexCount: 1500, faceCount: 2000))
        return location
    }
    return LinkedGroupTile(members: members)
        .frame(width: 160)
        .padding()
        .background(Color.black)
}
