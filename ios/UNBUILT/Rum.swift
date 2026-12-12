import SwiftUI
import AVFoundation

private enum RoomSheet: String, Identifiable {
    case name, manual, type, delivery, photos
    var id: String { rawValue }
}

private extension Navigation {
    // Called after the outer presentation (the original or the room photo list) has closed.
    @MainActor func openPhotoPart(_ pending: inout String?, pid: UUID, rid: UUID, book: FieldBook) {
        guard let source = pending else { return }
        pending = nil
        // A part may have been added while the photo was open.
        if let id = book.room(pid, rid)?.canonicalID(for: source) { push(.part(pid, rid, id)) }
    }
}

private extension PhotoSelection {
    init(original job: PhotoJob, number: Int, room: Room, pid: UUID) {
        let kind = job.photo.partID.map { "Mærkeplade · " + $0 } ?? "Vægfoto"
        self.init(job: job, pid: pid, caption: kind + " · Foto \(number) i " + room.name)
    }
}

private struct CameraScene: View {
    let name: String
    let photo: String?
    let openPhoto: () -> Void
    let rename: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button(action: rename) {
                Text(name).font(.custom("Georgia", size: 34, relativeTo: .largeTitle))
                    .multilineTextAlignment(.leading).accessibilityAddTraits(.isHeader)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            }.accessibilityHint("Rediger rumnavn")
            if let photo {
                let local = photo.hasPrefix("originals/")
                Button(action: openPhoto) {
                    VStack(alignment: .leading, spacing: 10) {
                        Color.black.aspectRatio(1.6, contentMode: .fit)
                            .overlay { DocPhoto(name: photo).scaledToFit().id(photo) }
                            .accessibilityHidden(true)
                        HStack(spacing: 8) {
                            Label(local ? "Seneste vægfoto gemt" : "Eksempelfoto",
                                  systemImage: local ? "checkmark.circle" : "photo")
                                .font(.subheadline.weight(.semibold))
                            Spacer(minLength: 0)
                            Image(systemName: "arrow.up.left.and.arrow.down.right").accessibilityHidden(true)
                        }.foregroundStyle(Palette.brown)
                    }.multilineTextAlignment(.leading).contentShape(Rectangle())
                }
                .accessibilityLabel(local ? "Åbn seneste gemte vægfoto" : "Åbn eksempelfoto")
            } else {
                VStack(spacing: 12) {
                    Image(systemName: "viewfinder").font(.largeTitle).accessibilityHidden(true)
                    Text("Tag eller vælg et vægfoto").font(.headline).multilineTextAlignment(.center)
                }
                .padding(20).frame(maxWidth: .infinity, minHeight: 160)
                .foregroundStyle(Palette.secondary)
                .background(Palette.search, in: RoundedRectangle(cornerRadius: 8))
            }
        }
        .foregroundStyle(Palette.ink)
        .padding(.top, 6)
    }
}

struct ScanView: View {
    let pid: UUID
    let room: Room
    @Environment(FieldBook.self) private var book
    @Environment(Navigation.self) private var navigation
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var size
    @State private var sheet: RoomSheet?
    @State private var selected: PhotoSelection?
    @State private var partFromPhoto: String?
    @State private var deletion: DeletionRequest?
    @State private var showFinds = false
    @State private var cameraAuthorization = AVCaptureDevice.authorizationStatus(for: .video)

    var body: some View {
        let jobs = book.photoJobs[room.id] ?? []
        let photos = PhotoJob.originals(in: jobs)
        let wallIndex = photos.lastIndex { $0.task == PhotoAnalysis.detectionTask.task && $0.photo.partID == nil }
        let wall = wallIndex.map { photos[$0] }
        let example = book.project(pid)?.isExample == true
        let sample = example ? room.parts.first { $0.photo?.hasPrefix("originals/") == false } : nil
        Page {
            BackBar {
                MoreMenu {
                    Button("Omdøb rum") { sheet = .name }
                    Button("Slet rum", systemImage: "trash", role: .destructive) { deletion = .room(room, in: pid) }
                }
            }
        } content: {
            CameraScene(name: room.name, photo: wall?.photo.assetPath ?? sample?.photo, openPhoto: {
                if let wallIndex {
                    selected = PhotoSelection(original: photos[wallIndex], number: wallIndex + 1, room: room, pid: pid)
                } else if let sample, let name = sample.photo {
                    selected = PhotoSelection(example: name, caption: "Eksempelfoto · " + room.name,
                                              source: sample, roomID: room.id, pid: pid)
                }
            }, rename: { sheet = .name })
            if let wall {
                Text(wall.latestPhotoSummary(observation: book.photoResults[wall.id], wall: room))
                    .font(.body).padding(.top, 6)
            }
            PendingCaptureWarning(roomID: room.id)
            Divider().padding(.top, 16)
            if let last = photos.last {
                photoListButton(last: last, count: photos.count,
                                analysis: DeliveryAnalysis(jobs, unreadableResults: book.unreadableResults(in: jobs)))
                Divider()
            }
            roomProgress
            if example && room.parts.isEmpty && photos.isEmpty {
                Button("Registrér eksempel") { book.addExamples(pid, room.id) }
                    .foregroundStyle(Palette.brown).frame(minHeight: 48)
            }
            cameraAccess
            if size.isAccessibilitySize { roomActions }
        } footer: {
            if !size.isAccessibilitySize { roomActions }
            PhotoAcquisition(offersCamera: cameraAuthorization != .denied && cameraAuthorization != .restricted,
                             roomID: room.id, takeCameraRequest: {
                navigation.takeRoomCameraRequest(projectID: pid, roomID: room.id)
            }) { photo, ext in
                try await book.ingest(photo.bytes, photoID: photo.id, projectID: pid, roomID: room.id,
                                      fileExtension: ext, metadata: photo.metadata, depthSidecar: photo.depthSidecar)
            }
        }
        .fullScreenCover(item: $selected, onDismiss: openPhotoPart) { photo in
            PhotoView(photo: photo) { partFromPhoto = $0 }
        }
        .confirmingDeletion($deletion)
        .onAppear { cameraAuthorization = AVCaptureDevice.authorizationStatus(for: .video) }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { cameraAuthorization = AVCaptureDevice.authorizationStatus(for: .video) }
        }
        .confirmationDialog("Dele i " + room.name, isPresented: $showFinds, titleVisibility: .visible) {
            let index = RoomSourceIndex(room)
            ForEach(room.parts) { part in
                Button(index.title(for: part.id)) { navigation.push(.part(pid, room.id, part.id)) }
            }
            Button("Tilføj del") { sheet = .manual }
            Button("Annuller", role: .cancel) {}
        }
        .sheet(item: $sheet, onDismiss: openPhotoPart) { item in
            if item == .name {
                NameSheet(title: "Rumnavn", name: room.name) { name in book.updateRoom(pid, room.id) { $0.name = name } }
            } else if item == .photos {
                RoomPhotos(pid: pid, room: room, partFromPhoto: $partFromPhoto)
            } else {
                ManualPartSheet(pid: pid, room: room)
            }
        }
    }

    private func openPhotoPart() {
        navigation.openPhotoPart(&partFromPhoto, pid: pid, rid: room.id, book: book)
    }

    private func photoListButton(last: PhotoJob, count: Int, analysis: DeliveryAnalysis) -> some View {
        Button { sheet = .photos } label: {
            HStack(spacing: 12) {
                Image(systemName: "photo.stack").accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 5) {
                    Text("Rumfotos (\(count))").font(.headline)
                    if last.task != PhotoAnalysis.detectionTask.task {
                        Text(last.task == PhotoAnalysis.ocrTask.task ? "Seneste foto · Mærkeplade" : "Seneste foto · Overflade")
                            .foregroundStyle(Palette.secondary)
                    }
                    let waiting = analysis.pending + analysis.running
                    if waiting > 0 {
                        Text(waiting == 1 ? "1 analyse i gang eller i kø" : "\(waiting) analyser i gang eller i kø")
                    }
                    if analysis.retryable > 0 {
                        Label(analysis.retryable == 1 ? "1 analyse mislykkedes. Prøv igen" :
                                "\(analysis.retryable) analyser mislykkedes. Prøv igen", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(Palette.brown)
                    }
                    if let warning = analysis.unreadableWarning {
                        Label(warning, systemImage: "exclamationmark.triangle").foregroundStyle(Palette.brown)
                    }
                }.font(.subheadline)
                Spacer(minLength: 0)
                Chevron()
            }
            .padding(.vertical, 8).frame(minHeight: 54).multilineTextAlignment(.leading).contentShape(Rectangle())
        }
    }

    @ViewBuilder private var roomProgress: some View {
        if room.parts.isEmpty {
            Text("Ingen dele registreret").foregroundStyle(Palette.secondary).padding(.vertical, 16)
        } else {
            let status = book.documentation(for: room)
            Button { showFinds = true } label: {
                HStack(spacing: 12) {
                    Image(systemName: "list.bullet").accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(status.totalCount == 1 ? "1 registrering" : "\(status.totalCount) registreringer").font(.headline)
                        Text("\(status.documentedCount) af \(status.totalCount) dokumenteret")
                            .font(.subheadline).foregroundStyle(Palette.secondary)
                    }
                    Spacer(minLength: 0)
                    Chevron()
                }
                .multilineTextAlignment(.leading).monospacedDigit()
                .padding(.vertical, 12).contentShape(Rectangle())
            }
            .accessibilityIdentifier("Vis dele i rummet")
            .accessibilityHint("Vis dele i rummet")
        }
    }

    @ViewBuilder private var cameraAccess: some View {
        if cameraAuthorization == .denied {
            Text("Kameraadgang er slået fra. Du kan fortsætte med gemte fotos eller tilføje en del selv.").font(.footnote)
            if let settings = URL(string: UIApplication.openSettingsURLString) {
                Link("Åbn Indstillinger", destination: settings).underline().frame(minHeight: 44)
            }
        } else if cameraAuthorization == .restricted {
            Text("Kameraet er begrænset på denne iPhone. Du kan fortsætte med gemte fotos eller tilføje en del selv.").font(.footnote)
        }
    }

    private var roomActions: some View {
        VStack(spacing: 10) {
            ActionGroup {
                Button { sheet = .manual } label: {
                    Label("Tilføj del", systemImage: "plus")
                        .frame(maxWidth: .infinity, minHeight: 48).contentShape(Rectangle())
                }
                if RoomScannerSheet.canOpen(supported: RoomScannerSheet.supported, authorization: cameraAuthorization) {
                    Button { navigation.push(.roomScanner(pid, room.id)) } label: {
                        Label("Scan rum med LiDAR", systemImage: "viewfinder")
                            .frame(maxWidth: .infinity, minHeight: 48).contentShape(Rectangle())
                    }
                }
            }.font(.body.weight(.medium)).foregroundStyle(Palette.ink)
            ActionButton("Gennemgå rum", .outline, systemImage: "checklist") {
                if book.updateRoom(pid, room.id, { $0.ongoing = false }) {
                    navigation.replace(.review(pid, room.id))
                }
            }
        }
    }
}

private struct PendingCaptureWarning: View {
    let roomID: UUID
    @Environment(FieldBook.self) private var book
    @State private var retrying = false
    @State private var error: String?

    var body: some View {
        let count = book.pendingCaptures.filter { $0.roomID == roomID }.count
        if count > 0 {
            VStack(alignment: .leading, spacing: 4) {
                ActionGroup {
                    Label(count == 1 ? "Et foto er ikke gemt færdigt." : "\(count) fotos er ikke gemt færdigt.",
                          systemImage: "exclamationmark.triangle")
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button("Prøv igen") {
                        retrying = true
                        error = nil
                        Task {
                            defer { retrying = false }
                            do {
                                try await book.retryPendingCaptures()
                                if book.pendingCaptures.contains(where: { $0.roomID == roomID }) {
                                    error = "Prøv igen senere. Du kan fortsætte registreringen."
                                }
                            } catch { self.error = error.localizedDescription }
                        }
                    }.fontWeight(.semibold).disabled(retrying).frame(minHeight: 48)
                }
                if let error { Text(error).font(.footnote) }
            }.font(.subheadline).foregroundStyle(Palette.brown).padding(.top, 8)
        }
    }
}

extension PhotoJob {
    typealias WallPhoto = (number: Int, photo: MotorPhoto)

    // Keep room photo numbers even when a close-up sits between two wall photos.
    static func wallPhotos(in jobs: [PhotoJob]) -> [WallPhoto] {
        originals(in: jobs).enumerated().compactMap { index, job in
            guard job.task == PhotoAnalysis.detectionTask.task else { return nil }
            return (index + 1, job.photo)
        }
    }

    /// Keep acquisition order, with the most recent capture analysis representing each original.
    static func originals(in jobs: [PhotoJob]) -> [PhotoJob] {
        var order: [UUID] = []
        var selected: [UUID: PhotoJob] = [:]
        for job in jobs.sorted(by: { $0.id < $1.id }) {
            guard job.isCaptureAnalysis || job.task == SurfaceModel.task.task else { continue }
            let id = job.photo.id
            if selected[id] == nil { order.append(id) }
            if job.isCaptureAnalysis || selected[id]?.isCaptureAnalysis != true { selected[id] = job }
        }
        return order.compactMap { selected[$0] }
    }

    var isCaptureAnalysis: Bool {
        task == PhotoAnalysis.detectionTask.task || task == PhotoAnalysis.ocrTask.task
    }

    func latestPhotoSummary(observation: PhotoObservation?, wall: Room? = nil) -> String {
        let subject = wall == nil ? "foto" : "vægfoto"
        switch state {
        case .pending: return "Seneste \(subject) afventer analyse"
        case .running: return "Analyserer seneste \(subject) …"
        case .retryable: return "Analyse afbrudt"
        case .done:
            let unavailable = "Resultatet for seneste \(subject) er utilgængeligt"
            guard let observation, observation.id == id, observation.job.photo.id == photo.id else { return unavailable }
            guard case let .detections(detections) = observation.analysis else { return observation.unreadable?.message ?? unavailable }
            if let wall {
                let active = wall.photoLinks(on: photo).filter { link in
                    guard let ref = link.detection else { return true }
                    return detections.contains { item in
                        item.index == ref.detection.index &&
                            (ref.jobID == id || (ref.jobID == nil && ref.detection.matchesLegacyBox(item)))
                    }
                }
                guard !active.isEmpty else { return "Ingen fund på seneste vægfoto" }
                let parts = PhotoPartLink.distinctParts(active)
                let heading = parts.contains { $0.detection == nil } ? "Registreret på fotoet" : "Billedforslag"
                let names = Dictionary(grouping: parts, by: \.name).sorted { $0.key < $1.key }.map { name, items in
                    items.count == 1 ? name : "\(name) (\(items.count))"
                }
                return heading + " · " + names.joined(separator: " · ")
            }
            guard !detections.isEmpty else { return "Ingen fund på seneste foto" }
            return "Seneste foto · " + Detection.countedNames(detections).joined(separator: " · ")
        }
    }
}

struct ReviewView: View {
    let pid: UUID
    let room: Room
    @Environment(FieldBook.self) private var book
    @Environment(Navigation.self) private var navigation
    @Environment(\.dynamicTypeSize) private var size
    @State private var sheet: RoomSheet?
    @State private var partFromPhoto: String?
    @State private var deletion: DeletionRequest?
    @State private var showAll = false

    var body: some View {
        let index = RoomSourceIndex(room)
        let documentation = book.documentation(for: index)
        let jobs = book.photoJobs[room.id] ?? []
        let photos = PhotoJob.originals(in: jobs)
        Page {
            BackBar {
                MoreMenu {
                    if !room.parts.isEmpty { Button("Ret fælles type") { sheet = .type } }
                    Button("Omdøb rum") { sheet = .name }
                    Button("Fortsæt scanning", action: resumeRegistration)
                    Button("Slet rum", systemImage: "trash", role: .destructive) { deletion = .room(room, in: pid) }
                }
            }
        } content: {
            Button { sheet = .name } label: { ReviewHeading(title: room.name) }
                .accessibilityHint("Rediger rumnavn")
            Text(documentation.progressLabel).font(.body.monospacedDigit()).foregroundStyle(Palette.secondary)
                .accessibilityIdentifier("room-documentation-progress")
            if documentation.totalCount > 0 {
                ProgressView(value: Double(documentation.documentedCount), total: Double(documentation.totalCount))
                    .tint(Palette.brown).padding(.top, 10).accessibilityHidden(true)
            }
            PendingCaptureWarning(roomID: room.id)
            if !photos.isEmpty {
                let analysis = DeliveryAnalysis(jobs, unreadableResults: book.unreadableResults(in: jobs))
                LineRow(title: "Rumfotos", value: String(photos.count), source: analysis.warning) {
                    sheet = .photos
                }
            }
            questions(issues(for: documentation, index: index))
            ActionGroup {
                Button(action: resumeRegistration) {
                    Label("Fortsæt registrering", systemImage: "camera")
                        .frame(maxWidth: .infinity, minHeight: 48).contentShape(Rectangle())
                }.accessibilityLabel("Fortsæt registrering i rummet")
                Button { sheet = .manual } label: {
                    Label("Tilføj del", systemImage: "plus")
                        .frame(maxWidth: .infinity, minHeight: 48).contentShape(Rectangle())
                }
            }.font(.subheadline.weight(.semibold)).foregroundStyle(Palette.brown).padding(.vertical, 6)
            partsHeading
            Divider()
            if room.parts.isEmpty {
                Text("Ingen dele registreret").foregroundStyle(Palette.secondary).padding(.vertical, 20)
            }
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(room.parts) { part in
                    let sources = index.sources(for: part.id)
                    PartRow(part: part, displayName: PartFacets(sources: sources).name, photoSource: sources.first { $0.photo != nil },
                            documentationStatus: documentation.statuses[part.id], width: ResolvedWidth(sources: sources)) {
                        navigation.push(.part(pid, room.id, part.id))
                    }
                }
            }
            changes(index)
        } footer: {
            ActionButton("Del rumoversigt", room.parts.isEmpty ? .outline : .primary, systemImage: "square.and.arrow.up") {
                sheet = .delivery
            }
        }
        .confirmingDeletion($deletion)
        .sheet(item: $sheet, onDismiss: {
            navigation.openPhotoPart(&partFromPhoto, pid: pid, rid: room.id, book: book)
        }) { item in
            switch item {
            case .type: CommonTypeView(pid: pid, room: room)
            case .delivery:
                if let project = book.project(pid) {
                    DeliveryView(project: project, roomID: room.id)
                }
            case .name:
                NameSheet(title: "Rumnavn", name: room.name) { name in book.updateRoom(pid, room.id) { $0.name = name } }
            case .manual: ManualPartSheet(pid: pid, room: room)
            case .photos: RoomPhotos(pid: pid, room: room, partFromPhoto: $partFromPhoto)
            }
        }
    }

    private struct Issue: Identifiable {
        let id: String
        let title: String
        let context: String
        let icon: String
        let target: Route
    }

    private func issues(for documentation: RoomDocumentation, index: RoomSourceIndex) -> [Issue] {
        let widths = Set(index.widthQuestions.map(\.partID))
        var links = (room.identity?.reviews ?? []).map { pair in
            Issue(id: "review-duplicate-" + pair.first + "-" + pair.second, title: "Mulig dublet",
                  context: pair.display, icon: "square.on.square", target: .duplicate(pid, room.id, pair))
        }
        // A plate can be both an unanswered question and missing evidence for the same physical part.
        var plates = Set<String>()
        for (questions, title) in [(index.plateQuestions, "Kan mærkepladen aflæses?"),
                                   (documentation.outstandingPlateChecks, "Mangler nærfoto af mærkepladen")] {
            for source in questions {
                guard let id = index.canonicalID(for: source.id), plates.insert(id).inserted else { continue }
                let name = source.id == id ? index.facets(for: id).name : source.name
                links.append(Issue(id: "review-plate-" + id, title: title, context: name + " · " + source.id,
                                   icon: "text.viewfinder", target: .closeup(pid, room.id, source.id)))
            }
        }
        for part in room.parts {
            let photo = documentation.statuses[part.id] == .missingPhoto
            let width = widths.contains(part.id)
            guard photo || width else { continue }
            let title = if photo && width { "Mangler foto og kontrolmål" }
                else if photo { PartDocumentationStatus.missingPhoto.label }
                else if documentation.statuses[part.id] == .conflictingControlWidth { ResolvedWidth.conflictLabel }
                else { PartDocumentationStatus.missingControlWidth.label }
            links.append(Issue(id: "review-part-" + part.id, title: title, context: index.title(for: part.id),
                               icon: photo ? "photo" : "ruler", target: .part(pid, room.id, part.id)))
        }
        return links
    }

    @ViewBuilder private func questions(_ issues: [Issue]) -> some View {
        if !issues.isEmpty {
            Text("Til afklaring (\(issues.count))").font(.headline).accessibilityAddTraits(.isHeader)
                .padding(.top, 18).padding(.bottom, 8)
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(issues.prefix(showAll ? issues.count : 3)) { issue in
                    if issue.id != issues.first?.id { Divider() }
                    Button { navigation.push(issue.target) } label: {
                        HStack(spacing: 12) {
                            Image(systemName: issue.icon).frame(minWidth: 24).foregroundStyle(Palette.brown)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(issue.title).font(.body.weight(.medium))
                                Text(issue.context).font(.subheadline).foregroundStyle(Palette.secondary)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                            Chevron()
                        }
                        .multilineTextAlignment(.leading).padding(.vertical, 11)
                        .frame(minHeight: 48).contentShape(Rectangle())
                    }.accessibilityIdentifier(issue.id)
                }
                if issues.count > 3 {
                    Divider()
                    Button { showAll.toggle() } label: {
                        Text(showAll ? "Vis færre" : "Vis alle \(issues.count)")
                            .font(.headline).foregroundStyle(Palette.brown)
                            .frame(maxWidth: .infinity, minHeight: 48).contentShape(Rectangle())
                    }
                }
            }
            .padding(.horizontal, 12).background(Palette.search, in: RoundedRectangle(cornerRadius: 9))
        }
    }

    private var partsHeading: some View {
        let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                                              : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            Text("Dele").font(.custom("Georgia", size: 25, relativeTo: .title2)).accessibilityAddTraits(.isHeader)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            if room.parts.count > 1 {
                Button { navigation.push(.compareParts(pid, room.id)) } label: {
                    Text("Sammenlign to dele").font(.subheadline.weight(.medium)).foregroundStyle(Palette.secondary)
                        .frame(minHeight: 44).contentShape(Rectangle())
                }
            }
        }
    }

    @ViewBuilder private func changes(_ index: RoomSourceIndex) -> some View {
        if !room.previousTypes.isEmpty {
            undoRow("Fælles type gemt", id: "undo-type") { book.updateRoom(pid, room.id) { $0.undoType() } }
        }
        ForEach(room.identity?.decisions ?? [], id: \.pair) { decision in
            let text = switch decision.answer {
            case .same: index.sources(for: decision.pair.first).contains { $0.id == decision.pair.second }
                ? "Observationerne er samlet" : "Registreret som samme · delene står adskilt"
            case .different: "Registreret som to dele"
            case .unknown: "Dubletspørgsmålet står åbent"
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(decision.pair.display).font(.caption).foregroundStyle(Palette.secondary).padding(.top, 12)
                undoRow(text, id: "undo-duplicate") { book.updateRoom(pid, room.id) { $0.decide(decision.pair, nil) } }
            }
        }
        ForEach(room.identity?.excludedIDs ?? [], id: \.self) { id in
            let source = index.source(id)
            undoRow("Afvist forslag · " + id, id: "undo-reject-" + id, rejected: source) {
                book.updateRoom(pid, room.id) { $0.excludeSource(id, excluded: false) }
            }
        }
    }

    private func resumeRegistration() {
        if book.updateRoom(pid, room.id, { $0.ongoing = true }) {
            navigation.replace(.scan(pid, room.id))
        }
    }

    private func undoRow(_ text: String, id: String, rejected: Part? = nil, action: @escaping () -> Void) -> some View {
        VStack {
            ActionGroup {
                Text(text).font(.subheadline).frame(maxWidth: .infinity, alignment: .leading)
                Button(action: action) {
                    Text("Fortryd").foregroundStyle(Palette.brown).font(.headline).frame(minHeight: 44)
                }.accessibilityIdentifier(id)
                if let rejected {
                    TrashButton(label: "Slet observation · " + rejected.id) {
                        deletion = .observation(rejected, room: room, pid: pid)
                    }
                }
            }
            Divider()
        }
    }
}

struct ComparePartsView: View {
    let pid: UUID
    let room: Room
    @Environment(Navigation.self) private var navigation
    @State private var firstID: String?
    private var first: Part? { room.parts.first { $0.id == firstID } }

    var body: some View {
        let index = RoomSourceIndex(room)
        Page { BackBar("Annuller") } content: {
            ReviewHeading(title: first == nil ? "Vælg første del" : "Vælg den anden del")
            Text(first.map { index.title(for: $0.id) } ?? room.name).foregroundStyle(Palette.secondary)
                .padding(.bottom, 8)
            if first != nil {
                Button { firstID = nil } label: {
                    Text("Skift første del").foregroundStyle(Palette.brown).frame(minHeight: 44)
                }
            }
            Divider()
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(room.parts.filter { $0.id != firstID }) { part in
                    let sources = index.sources(for: part.id)
                    PartRow(part: part, displayName: PartFacets(sources: sources).name,
                            photoSource: sources.first { $0.photo != nil }, width: ResolvedWidth(sources: sources)) {
                        if let first {
                            navigation.replace(.duplicate(pid, room.id, PartPair(first.id, part.id)))
                        } else {
                            firstID = part.id
                        }
                    }
                }
            }
        } footer: { EmptyView() }
    }
}

struct DuplicateView: View {
    let pid: UUID
    let room: Room
    let pair: PartPair
    @Environment(FieldBook.self) private var book
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var size
    @State private var mergeBlocked = false
    @State private var selected: PhotoSelection?

    var body: some View {
        Page { BackBar("Annuller") } content: {
            ReviewHeading(title: "Samme bygningsdel?")
            let layout = size >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 24))
                                         : AnyLayout(HStackLayout(alignment: .top, spacing: 16))
            layout {
                ForEach([pair.first, pair.second].compactMap { id in room.allSources.first { $0.id == id } }) { part in
                    comparison(part)
                }
            }.padding(.top, 14)
            Divider().padding(.vertical, 20)
            ActionGroup {
                ActionButton("Samme", .outline) { answer(.same) }
                ActionButton("En anden", .outline) { answer(.different) }
            }
            Button { answer(.unknown) } label: {
                Text("Ved ikke").font(.headline).foregroundStyle(Palette.brown)
                    .frame(maxWidth: .infinity, minHeight: 52).contentShape(Rectangle())
            }
            .accessibilityHint("Lader spørgsmålet stå åbent")
        } footer: { EmptyView() }
        .fullScreenCover(item: $selected) { photo in PhotoView(photo: photo) }
        .alert("Delene kan ikke samles", isPresented: $mergeBlocked) {
            Button("OK") {}
        } message: {
            if !firstPhotos.isDisjoint(with: secondPhotos) {
                Text("De to dele indeholder fund fra samme foto.")
            } else {
                Text("Andre observationer er allerede knyttet sammen eller registreret som adskilte. Gennemgå dem på delkortene.")
            }
        }
    }

    private func comparison(_ part: Part) -> some View {
        let sources = room.sources(for: part.id)
        let photo = part.photo != nil ? part : sources.first { $0.photo != nil }
        let location = [part.wall, part.position].filter { !$0.isEmpty }.joined(separator: " · ")
        let width = ResolvedWidth(sources: sources)
        let heading = Text(part.id).font(.headline.monospacedDigit()).foregroundStyle(Palette.brown)
            .accessibilityAddTraits(.isHeader)
        let frame = Palette.search.aspectRatio(size >= .xxLarge ? 1.2 : 0.82, contentMode: .fit)
        return VStack(alignment: .leading, spacing: 5) {
            if let photo, let original = photo.photo {
                Button {
                    selected = PhotoSelection(name: original, caption: room.name + " · " + photo.id, deletion: nil)
                } label: {
                    VStack(spacing: 5) {
                        HStack {
                            heading
                            Spacer(minLength: 4)
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                                .foregroundStyle(Palette.brown).accessibilityHidden(true)
                        }
                        frame.overlay {
                            DocPhoto(name: original, box: photo.detection?.detection.box).scaledToFit().accessibilityHidden(true)
                        }
                    }.contentShape(Rectangle())
                }
                .accessibilityIdentifier("Forstør foto · " + photo.id)
                .accessibilityHint("Vis hele fotoet, og dobbelttryk for at forstørre")
            } else {
                heading
                frame.overlay { Text("Intet foto").foregroundStyle(Palette.secondary) }
            }
            Text(width.status == .unknown ? "Ikke målt" : width.label)
                .font(.title2.weight(.semibold).monospacedDigit()).padding(.top, 5)
                .accessibilityHint("Bredde")
            if width.status == .conflicting {
                ForEach(sources.filter { $0.widthState == .measured }) { source in
                    Text(ResolvedWidth(sources: [source]).detail(includeSource: true)).foregroundStyle(Palette.secondary)
                }
            } else if let method = width.method {
                Text([method, sources.count > 1 ? width.sourceID : nil].compactMap { $0 }.joined(separator: " · "))
                    .foregroundStyle(Palette.secondary)
                if width.status == .methodUnverified {
                    Text("Ikke kontrolmålt").foregroundStyle(Palette.brown)
                }
            }
            Text(PartFacets(sources: sources).name).font(.headline).padding(.top, 7)
            Text(location.isEmpty ? "Placering ukendt" : location).foregroundStyle(Palette.secondary)
            Text(part.condition.isEmpty ? "Ikke vurderet" : part.condition)
            if let photo, photo.id != part.id {
                Text("Foto · " + photo.id).foregroundStyle(Palette.secondary)
            }
        }
        .font(.subheadline).frame(maxWidth: .infinity, alignment: .leading)
    }

    private var firstPhotos: Set<UUID> { Set(room.sources(for: pair.first).compactMap { $0.detection?.photoID }) }
    private var secondPhotos: Set<UUID> { Set(room.sources(for: pair.second).compactMap { $0.detection?.photoID }) }
    private func answer(_ answer: DuplicateAnswer) {
        let members = room.sources(for: pair.first) + room.sources(for: pair.second)
        let saved = book.updateRoom(pid, room.id, accepting: { updated in
            guard answer == .same else { return true }
            let joined = Set(updated.sources(for: pair.first).map(\.id))
            return members.allSatisfy { joined.contains($0.id) }
        }) { $0.decide(pair, answer) }
        if saved { dismiss() }
        else if book.storageError == nil && answer == .same { mergeBlocked = true }
    }
}

struct CommonTypeView: View {
    let pid: UUID
    let room: Room
    private let index: RoomSourceIndex
    private let types: [String]
    @Environment(FieldBook.self) private var book
    @Environment(\.dismiss) private var dismiss
    @State private var selection = Set<String>()
    @State private var kind = ""
    @State private var saveError: String?
    @FocusState private var typing: Bool
    private var cleanType: String { kind.trimmingCharacters(in: .whitespacesAndNewlines) }

    init(pid: UUID, room: Room) {
        self.pid = pid
        self.room = room
        let index = RoomSourceIndex(room)
        self.index = index
        types = Set(room.parts.compactMap { index.facets(for: $0.id).kind.resolved.value }).sorted()
    }

    var body: some View {
        Page {
            BackBar("Annuller") {
                Text(selection.count == 1 ? "1 del valgt" : "\(selection.count) dele valgt")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Palette.brown).monospacedDigit()
            }
        } content: {
            ReviewHeading(title: "Ret fælles type")
            Text("Ny type").font(.headline).padding(.top, 16).padding(.bottom, 8)
            TextField("Skriv en type", text: $kind)
                .accessibilityLabel("Ny type").focused($typing).submitLabel(.done)
                .textInputAutocapitalization(.sentences).autocorrectionDisabled().padding(12)
                .background(Palette.search, in: RoundedRectangle(cornerRadius: 8))
                .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.secondary, lineWidth: 0.8) }
            if !types.isEmpty {
                Menu {
                    ForEach(types, id: \.self) { type in
                        Button(type) { kind = type; typing = false }
                    }
                } label: {
                    Label("Brug en type fra rummet", systemImage: "chevron.down")
                        .font(.subheadline.weight(.medium)).foregroundStyle(Palette.brown).frame(minHeight: 44)
                }
            }
            Text("Vælg dele").font(.headline).padding(.top, 18).padding(.bottom, 10)
            Divider()
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(room.parts) { part in
                    let chosen = selection.contains(part.id)
                    let facets = index.facets(for: part.id)
                    Button {
                        typing = false
                        if chosen { selection.remove(part.id) } else { selection.insert(part.id) }
                    } label: {
                        HStack(spacing: 14) {
                            Image(systemName: chosen ? "checkmark.square.fill" : "square")
                                .font(.title2).foregroundStyle(Palette.brown).accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(facets.name).font(.body.weight(.medium))
                                Text(part.shortLocation).foregroundStyle(Palette.secondary)
                                Text(facets.kind.value)
                            }.font(.subheadline).frame(maxWidth: .infinity, alignment: .leading)
                        }.multilineTextAlignment(.leading).padding(.vertical, 12).contentShape(Rectangle())
                    }
                    .accessibilityAddTraits(chosen ? [.isSelected] : [])
                    .accessibilityIdentifier("select-" + part.id)
                    Divider()
                }
            }
        } footer: {
            if let saveError { Text(saveError).font(.footnote).foregroundStyle(Palette.brown) }
            ActionButton("Gem type", action: save).disabled(selection.isEmpty || cleanType.isEmpty)
        }
        .presentationDragIndicator(.visible).presentationBackground(Palette.paper)
    }

    private func save() {
        let saved = book.updateRoom(pid, room.id, accepting: { Set($0.previousTypes.keys) == selection }) {
            $0.applyType(cleanType, to: selection)
        }
        if saved { dismiss() }
        else { saveError = book.storageError ?? "De valgte dele kunne ikke opdateres. Åbn rummet igen." }
    }
}

private struct RoomPhotos: View {
    let pid: UUID
    let room: Room
    @Binding var partFromPhoto: String?
    @Environment(\.dismiss) private var dismiss
    @Environment(FieldBook.self) private var book
    @Environment(\.dynamicTypeSize) private var size
    @State private var selected: PhotoSelection?
    private func selection(for job: PhotoJob, number: Int, sources: RoomSourceIndex?) -> PhotoSelection {
        if job.task == SurfaceModel.task.task,
           let id = job.surfaceSourceID, let source = sources?.source(id),
           let name = source.photo, SurfacePhoto.fixtureID(room: room.id, name: name) == job.photo.id {
            return PhotoSelection(example: name, caption: "Eksempelfoto · " + source.id + " · " + room.name,
                                  source: source, roomID: room.id, pid: pid)
        }
        return PhotoSelection(original: job, number: number, room: room, pid: pid)
    }

    var body: some View {
        Page {
            SheetHeading(title: "Rumfotos")
        } content: {
            let all = book.photoJobs[room.id] ?? []
            let jobs = PhotoJob.originals(in: all)
            let sources = book.room(pid, room.id).map(RoomSourceIndex.init)
            let links = sources?.photoLinks(on: jobs.map(\.photo))
            let outstanding = Dictionary(grouping: all.filter {
                $0.state != .done || book.photoResults[$0.id]?.unreadable != nil
            }, by: { $0.photo.id })
            PendingCaptureWarning(roomID: room.id)
            if jobs.isEmpty {
                Text("Ingen rumfotos").foregroundStyle(Palette.secondary).padding(.vertical, 16)
            }
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(Array(jobs.enumerated()), id: \.element.photo.id) { index, job in
                    let photo = selection(for: job, number: index + 1, sources: sources)
                    Button { selected = photo } label: {
                        let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
                                                            : AnyLayout(HStackLayout(spacing: 12))
                        layout {
                            DocPhoto(name: photo.name).scaledToFit()
                                .frame(width: 92, height: 74).accessibilityHidden(true)
                            VStack(alignment: .leading) {
                                Text(photo.caption).font(.headline)
                                if job.state == .done {
                                    switch book.photoResults[job.id]?.analysis {
                                    case .lines(let lines): Text(lines.isEmpty ? "Ingen tekst fundet" : "Tekst genkendt")
                                    case .surface: Text("Undersøgt udsnit")
                                    case .detections:
                                        if let links {
                                            let count = PhotoPartLink.distinctParts(links[job.photo.id] ?? []).count
                                            Text(count == 0 ? "Ingen fund" : "\(count) fund")
                                        }
                                    case .unreadable: EmptyView() // Shown below with any other issues for this original.
                                    default: Text("Analysen er utilgængelig")
                                    }
                                }
                            }.font(.subheadline).frame(maxWidth: .infinity, alignment: .leading)
                            if !size.isAccessibilitySize { Chevron() }
                        }.multilineTextAlignment(.leading).padding(.vertical, 12).contentShape(Rectangle())
                    }
                    ForEach(outstanding[job.photo.id] ?? []) { analysis in
                        if analysis.task == SurfaceModel.task.task {
                            Text("Overflade").font(.subheadline.weight(.semibold))
                        }
                        PhotoJobState(job: analysis)
                    }
                    Divider()
                }
            }
        } footer: { EmptyView() }
        .fullScreenCover(item: $selected, onDismiss: {
            if partFromPhoto != nil { dismiss() }
        }) { photo in
            PhotoView(photo: photo) { partFromPhoto = $0 }
        }
    }
}
