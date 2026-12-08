import SwiftUI
import SwiftData

// MARK: - Connected Spaces
//
// A space's neighbours on its own screen: each space one link away, with its preview, its map
// colour (SpaceTint) and its name. A tap goes next door, so the app can be walked the way the
// building is: from the space you know to the one beside it.

struct ConnectedSpacesRow: View {
    let location: ScanLocation
    @Environment(\.modelContext) private var modelContext
    @State private var neighbours: [ScanLocation] = []
    @State private var tints: [UUID: Int] = [:]

    /// How many links this space's scans carry. Read in `body` off the relationships, so a link
    /// made or removed re-runs the load (the links themselves come from a fetch, see `load`).
    private var linkCount: Int {
        location.scans.reduce(0) { $0 + $1.linksAsA.count + $1.linksAsB.count }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "link.circle.fill")
                    .foregroundColor(.green)
                Text("Connected spaces")
                    .foregroundColor(.green)
                Spacer(minLength: 8)
                // This space's own colour on the floor map and in the 3D render.
                if let own = tints[location.id] {
                    Circle()
                        .fill(SpaceTint.color(own))
                        .frame(width: 10, height: 10)
                        .accessibilityHidden(true)
                    Text("this space")
                        .foregroundColor(.white.opacity(0.6))
                }
            }
            .font(.caption)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(neighbours) { neighbour in
                        NavigationLink(value: neighbour) {
                            NeighbourChip(location: neighbour, tint: SpaceTint.color(tints[neighbour.id] ?? 0))
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Opens this connected space")
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Color.green.opacity(0.1))
        .cornerRadius(10)
        .task(id: linkCount) { await load() }
    }

    /// Neighbours from the fetched link set (an inverse array can miss a direction, see
    /// `StitchLinkStore.incidentLinks`), and the map's colours from the same assignment the floor
    /// map and the 3D render use: the graph of this space's own map gives the same result as the
    /// graph of everything.
    private func load() async {
        let links = StitchLinkStore.incidentLinksByScanId(in: modelContext)
        neighbours = StitchLinkStore.neighbours(of: location, linkIndex: links)
        let map = StitchLinkStore.connectedLocations(to: location, linkIndex: links)
        tints = await StitchGraphBuilder.build(from: map).tintIndex
    }
}

/// One neighbour: preview, colour, name.
private struct NeighbourChip: View {
    let location: ScanLocation
    let tint: Color
    @State private var thumbnail: UIImage?

    var body: some View {
        HStack(spacing: 8) {
            ZStack {
                Color.gray.opacity(0.25)
                if let thumbnail {
                    Image(uiImage: thumbnail)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } else {
                    Image(systemName: "photo")
                        .font(.caption)
                        .foregroundColor(.white.opacity(0.4))
                }
            }
            .frame(width: 44, height: 44)
            .clipShape(RoundedRectangle(cornerRadius: 8))

            Circle()
                .fill(tint)
                .frame(width: 10, height: 10)
            Text(location.name)
                .font(.subheadline.weight(.semibold))
                .foregroundColor(.white)
                .lineLimit(1)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundColor(.white.opacity(0.5))
        }
        .padding(.leading, 6)
        .padding(.trailing, 10)
        .padding(.vertical, 6)
        .frame(maxWidth: 240)
        .background(Color.white.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(tint.opacity(0.6), lineWidth: 1))
        .accessibilityElement(children: .combine)
        .task(id: location.updatedAt) {
            guard let latest = location.latestRoomScan else {
                thumbnail = nil
                return
            }
            // The coloured model preview when there is one, as on the Scans tiles.
            if let image = await ThumbnailCache.image(for: latest.modelPreviewURL) {
                thumbnail = image
            } else {
                thumbnail = await ThumbnailCache.image(for: latest.thumbnailURL)
            }
        }
    }
}
