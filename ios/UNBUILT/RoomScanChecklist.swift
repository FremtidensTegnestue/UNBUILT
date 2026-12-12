import SwiftUI

struct RoomScanChecklistItem: Identifiable, Equatable {
    let id: String
    let partID: String?
    let name: String
    let detail: String
    let status: PartDocumentationStatus

    var accessibilityLabel: String {
        [name, detail, status.accessibilityLabel].filter { !$0.isEmpty }.joined(separator: ", ")
    }

    var action: String? {
        guard partID != nil else { return nil }
        switch status {
        case .readyToMark: return "Markér dokumenteret"
        case .documented: return "Fjern markering"
        default: return nil
        }
    }
}

/// Retains positions and catalogue links for one scan. Camera buffers and rejected
/// inference results never become checklist entries or persisted observations.
@MainActor
final class RoomScanChecklist: ObservableObject {
    struct CatalogueVersion: Equatable {
        let revision: Int64
        let jobs: [PhotoJob]
    }

    private struct Track {
        let source: IdentitySource
        let item: RoomScanChecklistItem
    }

    @Published private(set) var physicalItems: [RoomScanChecklistItem] = []
    @Published private(set) var unlocatedItems: [RoomScanChecklistItem] = []
    @Published var missingOnly = false
    private let book: FieldBook
    private let projectID: UUID
    private let roomID: UUID
    private let epochID: UUID
    private var loadedVersion: CatalogueVersion?
    private var catalogueItems: [RoomScanChecklistItem] = []
    private var savedSources: [IdentitySource] = []
    private var canonicalIDs: [String: String] = [:]
    private var decisions: [PartDecision] = []
    private var previousGroups: [[String]] = []
    private var tracks: [Track] = []
    private var nextTrack = 1
    private var links: [Detection: String] = [:]
    private var currentItems: [Detection: RoomScanChecklistItem] = [:]

    init(book: FieldBook, projectID: UUID, roomID: UUID, epochID: UUID) {
        self.book = book
        self.projectID = projectID
        self.roomID = roomID
        self.epochID = epochID
    }

    var catalogueVersion: CatalogueVersion {
        CatalogueVersion(revision: book.revision, jobs: book.photoJobs[roomID] ?? [])
    }

    var progressLabel: String {
        let documented = physicalItems.filter { $0.status == .documented }.count
        return "\(documented) af \(physicalItems.count) fundne dele dokumenteret"
    }

    var visiblePhysicalItems: [RoomScanChecklistItem] {
        physicalItems.filter { !missingOnly || $0.status != .documented }
    }

    func item(for detection: Detection) -> RoomScanChecklistItem? {
        currentItems[detection]
    }

    @discardableResult
    func refreshCatalogue() -> Bool {
        let version = catalogueVersion
        guard version != loadedVersion else { return false }
        loadedVersion = version
        if let room = book.room(projectID, roomID) {
            let index = RoomSourceIndex(room)
            let documentation = book.documentation(for: index)
            catalogueItems = room.parts.compactMap { part in
                guard let status = documentation.statuses[part.id] else { return nil }
                let detail = [part.wall, part.position, part.id].filter { !$0.isEmpty }.joined(separator: " · ")
                return RoomScanChecklistItem(id: part.id, partID: part.id, name: index.facets(for: part.id).name,
                                             detail: detail, status: status)
            }
            canonicalIDs = [:]
            savedSources = index.allSources.compactMap { part in
                let source = IdentitySource(part)
                guard source.epochID == epochID, let canonical = index.canonicalID(for: part.id),
                      documentation.statuses[canonical] != nil else { return nil }
                canonicalIDs[source.id] = canonical
                return source
            }
            decisions = room.identity?.decisions ?? []
            previousGroups = room.identity?.groups ?? []
        } else {
            catalogueItems = []
            canonicalIDs = [:]
            savedSources = []
            decisions = []
            previousGroups = []
        }

        // Consume a provisional alias as soon as the shutter supplies a strong
        // catalogue match. It must not compete with its saved source on the next frame.
        if !tracks.isEmpty, !savedSources.isEmpty, let matches = match(tracks.map(\.source), includeTracks: false) {
            tracks.removeAll { matches.links[$0.source.id] != nil }
        }
        publishPhysicalItems()
        return true
    }

    func setDocumented(_ item: RoomScanChecklistItem) -> Bool {
        guard let id = item.partID, item.action != nil else { return false }
        return book.setPartDocumented(item.status == .readyToMark, projectID: projectID, roomID: roomID, partID: id)
    }

    /// Camera boxes may change on every prediction. Only accepted inference or changed
    /// catalogue evidence can run matching. A single batch cannot identify two of its
    /// detections as the same physical part.
    func update(_ detections: [Detection], in imageRect: CGRect, resolve: Bool, allowNewTracks: Bool) {
        let visible = detections.filter { $0.box.intersects(imageRect) }
        if resolve {
            links = [:]
            let frameID = UUID()
            let candidates = visible.enumerated().compactMap { index, detection -> (Detection, IdentitySource)? in
                guard imageRect.contains(CGPoint(x: detection.box.midX, y: detection.box.midY)) else { return nil }
                let source = IdentitySource(id: "live-\(index)", photoID: frameID, detection: detection)
                guard source.epochID == epochID, reliable(source) || source.ray?.wallCorners != nil else { return nil }
                return (detection, source)
            }
            if let matches = match(candidates.map { $0.1 }, includeTracks: true) {
                for (detection, source) in candidates {
                    if let id = matches.links[source.id] {
                        links[detection] = id
                    } else if allowNewTracks, !matches.ambiguous.contains(source.id), reliable(source) {
                        let number = nextTrack
                        nextTrack += 1
                        let id = "scan-\(number)"
                        let position = [detection.spatial?.wallLabel, "Fund \(number)"]
                            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
                        let item = RoomScanChecklistItem(id: id, partID: nil, name: detection.name,
                                                         detail: position, status: .missingPhoto)
                        let track = IdentitySource(id: id, photoID: frameID, detection: detection)
                        tracks.append(Track(source: track, item: item))
                        links[detection] = id
                    }
                }
                publishPhysicalItems()
            }
        }

        let byID = Dictionary(uniqueKeysWithValues: physicalItems.map { ($0.id, $0) })
        var unlocated: [RoomScanChecklistItem] = []
        currentItems = [:]
        for detection in visible {
            if let id = links[detection], let item = byID[id] {
                currentItems[detection] = item
            } else {
                let id = "suggestion-\(detection.modelRevision ?? "")-\(detection.index)"
                let item = RoomScanChecklistItem(id: id, partID: nil, name: detection.name,
                                                 detail: "Placering ikke fastlagt", status: .missingPhoto)
                unlocated.append(item)
                currentItems[detection] = item
            }
        }
        if unlocatedItems != unlocated { unlocatedItems = unlocated }
    }

    func clearCurrent() {
        links = [:]
        currentItems = [:]
        if !unlocatedItems.isEmpty { unlocatedItems = [] }
    }

    private func publishPhysicalItems() {
        let updated = catalogueItems + tracks.map(\.item)
        if physicalItems != updated { physicalItems = updated }
    }

    private func reliable(_ source: IdentitySource) -> Bool {
        guard let point = source.point, point.x.isFinite, point.y.isFinite, point.z.isFinite else { return false }
        return source.surfaceID != nil || source.wallID != nil
    }

    private func match(_ incoming: [IdentitySource], includeTracks: Bool)
        -> (links: [String: String], ambiguous: Set<String>)? {
        guard !incoming.isEmpty else { return ([:], []) }
        let labels = Set(incoming.compactMap(\.label))
        let candidates = savedSources + (includeTracks ? tracks.map(\.source) : [])
        let matching = candidates.filter { $0.label.map(labels.contains) == true }
        let trackIDs = includeTracks ? Set(tracks.map { $0.source.id }) : []
        guard let result = try? book.motor?.match(matching + incoming, decisions: decisions,
                                                  suggestions: [], previousGroups: previousGroups) else { return nil }
        let inputs = Set(incoming.map(\.id))
        var ambiguous = Set(result.reviews.flatMap { [$0.first, $0.second] })
        var links: [String: String] = [:]
        for group in result.groups {
            let ids = Set(group.compactMap { canonicalIDs[$0] ?? (trackIDs.contains($0) ? $0 : nil) })
            for id in group where inputs.contains(id) && !ambiguous.contains(id) {
                if ids.count == 1 { links[id] = ids.first }
                if ids.count > 1 { ambiguous.insert(id) }
            }
        }
        return (links, ambiguous)
    }
}

struct RoomScanChecklistButton: View {
    @ObservedObject var checklist: RoomScanChecklist
    let setMissingOnly: (Bool) -> Void
    let setDocumented: (RoomScanChecklistItem) -> Bool
    @State private var showing = false

    var body: some View {
        Button { showing = true } label: {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    Label("Tjekliste", systemImage: "checklist").font(.subheadline.weight(.semibold))
                    Text(checklist.progressLabel).font(.footnote).monospacedDigit()
                }.fixedSize()
                VStack(spacing: 4) {
                    Label("Tjekliste", systemImage: "checklist").font(.subheadline.weight(.semibold))
                    Text(checklist.progressLabel).font(.footnote).monospacedDigit()
                }
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
        }
        .buttonStyle(.bordered)
        .tint(.white)
        .accessibilityLabel("Tjekliste")
        .accessibilityValue(checklist.progressLabel)
        .accessibilityIdentifier("scan-checklist")
        .sheet(isPresented: $showing) {
            RoomScanChecklistSheet(checklist: checklist, setMissingOnly: setMissingOnly, setDocumented: setDocumented)
                .foregroundStyle(.primary)
                .presentationDetents([.medium, .large])
        }
    }
}

struct RoomScanChecklistSheet: View {
    @ObservedObject var checklist: RoomScanChecklist
    let setMissingOnly: (Bool) -> Void
    let setDocumented: (RoomScanChecklistItem) -> Bool
    @Environment(\.dismiss) private var dismiss
    @State private var failure: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Toggle("Vis kun mangler", isOn: Binding(get: { checklist.missingOnly }, set: setMissingOnly))
                        .accessibilityHint("Filtrerer listen og markeringerne i kameraet.")
                    if let failure { Text(failure).foregroundStyle(.secondary) }
                } header: {
                    Text(checklist.progressLabel)
                }
                if checklist.visiblePhysicalItems.isEmpty && checklist.unlocatedItems.isEmpty {
                    Text(checklist.missingOnly ? "Ingen synlige mangler." : "Ingen dele fundet endnu.")
                        .foregroundStyle(.secondary)
                }
                ForEach(checklist.visiblePhysicalItems) { item in
                    row(item, showLocation: true)
                }
                if !checklist.unlocatedItems.isEmpty {
                    Section("Forslag uden placering") {
                        ForEach(checklist.unlocatedItems) { item in
                            row(item, showLocation: false)
                        }
                    }
                }
            }
            .navigationTitle("Tjekliste")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Luk") { dismiss() } } }
        }
    }

    private func row(_ item: RoomScanChecklistItem, showLocation: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            VStack(alignment: .leading, spacing: 4) {
                Text(item.name).font(.headline)
                if showLocation { Text(item.detail).font(.footnote).foregroundStyle(.secondary) }
                Text(item.status.label).font(.subheadline)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(item.accessibilityLabel)
            if let action = item.action {
                Button(action) {
                    failure = setDocumented(item) ? nil : "Status for \(item.name) kunne ikke ændres."
                }
                .buttonStyle(.borderless)
                .frame(minHeight: 44, alignment: .leading)
                .accessibilityLabel("\(action), \(item.name), \(item.detail)")
                .accessibilityIdentifier("scan-checklist-status-\(item.id)")
            }
        }
    }
}
