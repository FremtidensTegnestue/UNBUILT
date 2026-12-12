import SwiftUI
import AVFoundation

private enum RoomSheet: String, Identifiable {
    case name, manual, type, delivery, photos
    var id: String { rawValue }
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
                Text(wall.latestPhotoSummary(observation: book.photoResults[wall.id], wallPhoto: true))
                    .font(.body).padding(.top, 6)
            }
            PendingCaptureWarning(roomID: room.id)
            Divider().padding(.top, 16)
            if let last = photos.last {
                photoListButton(last: last, count: photos.count, analysis: DeliveryAnalysis(jobs))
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
        .fullScreenCover(item: $selected) { photo in PhotoView(photo: photo) }
        .confirmingDeletion($deletion)
        .onAppear { cameraAuthorization = AVCaptureDevice.authorizationStatus(for: .video) }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { cameraAuthorization = AVCaptureDevice.authorizationStatus(for: .video) }
        }
        .confirmationDialog("Dele i " + room.name, isPresented: $showFinds, titleVisibility: .visible) {
            ForEach(room.parts) { part in
                Button(part.name + " · " + part.id) { navigation.push(.part(pid, room.id, part.id)) }
            }
            Button("Tilføj del") { sheet = .manual }
            Button("Annuller", role: .cancel) {}
        }
        .sheet(item: $sheet) { item in
            if item == .name {
                NameSheet(title: "Rumnavn", name: room.name) { name in book.updateRoom(pid, room.id) { $0.name = name } }
            } else if item == .photos {
                RoomPhotos(pid: pid, room: room)
            } else {
                ManualPartSheet(pid: pid, room: room)
            }
        }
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
    static func wallPhotos(in jobs: [PhotoJob]) -> [MotorPhoto] {
        originals(in: jobs).filter { $0.task == PhotoAnalysis.detectionTask.task }.map(\.photo)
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

    func latestPhotoSummary(observation: PhotoObservation?, wallPhoto: Bool = false) -> String {
        let subject = wallPhoto ? "vægfoto" : "foto"
        switch state {
        case .pending: return "Seneste \(subject) afventer analyse"
        case .running: return "Analyserer seneste \(subject) …"
        case .retryable: return "Analyse afbrudt"
        case .done:
            guard let observation, observation.id == id, observation.job.photo.id == photo.id,
                  observation.result.schema == PhotoAnalysis.detectionsSchema,
                  let detections = try? observation.result.decode([Detection].self) else {
                return "Resultatet for seneste \(subject) er utilgængeligt"
            }
            guard !detections.isEmpty else { return "Ingen fund på seneste \(subject)" }
            let heading = wallPhoto ? "Billedforslag" : "Seneste foto"
            return heading + " · " + Detection.countedNames(detections).joined(separator: " · ")
        }
    }
}

struct ReviewView: View {
    let pid: UUID
    let room: Room
    @Environment(FieldBook.self) private var book
    @Environment(Navigation.self) private var navigation
    @State private var sheet: RoomSheet?
    @State private var deletion: DeletionRequest?
    @State private var sharing = false
    var body: some View {
        let documentation = book.documentation(for: room)
        Page {
            BackBar {
                MoreMenu {
                    if let pair = room.identity?.reviews.first {
                        Button("Mulig dublet") { navigation.push(.duplicate(pid, room.id, pair)) }
                    }
                    if !room.parts.isEmpty { Button("Ret fælles type") { sheet = .type } }
                    Button("Tilføj del") { sheet = .manual }
                    Button("Omdøb rum") { sheet = .name }
                    Button("Fortsæt scanning", action: resumeRegistration)
                    Button("Slet rum", systemImage: "trash", role: .destructive) { deletion = .room(room, in: pid) }
                }
            }
        } content: {
            Button { sheet = .name } label: { PageTitle(title: room.name) }
            Text(documentation.progressLabel).font(.body.monospacedDigit()).foregroundStyle(Palette.secondary)
                .padding(.leading, 3).accessibilityIdentifier("room-documentation-progress")
            Divider().padding(.top, 13)
            LineRow(title: "Fortsæt registrering i rummet", action: resumeRegistration)
            if room.parts.count > 1 {
                LineRow(title: "Sammenlign to dele") { navigation.push(.compareParts(pid, room.id)) }
            }
            let originals = PhotoJob.originals(in: book.photoJobs[room.id] ?? [])
            PendingCaptureWarning(roomID: room.id)
            if !originals.isEmpty {
                LineRow(title: "Rumfotos", value: String(originals.count)) {
                    sheet = .photos
                }
                if originals.contains(where: { $0.state == .pending || $0.state == .running }) {
                    Text("Fotoanalysen er i gang. Der kan komme flere fund.")
                        .font(.subheadline).foregroundStyle(Palette.secondary)
                }
            }
            ForEach(room.parts) { part in
                PartRow(part: part, photoSource: room.sources(for: part.id).first { $0.photo != nil },
                        documentationStatus: documentation.statuses[part.id]) { navigation.push(.part(pid, room.id, part.id)) }
            }
            if room.parts.isEmpty {
                Text("Ingen dele registreret").foregroundStyle(Palette.secondary).padding(.vertical, 20)
            }
            ForEach(room.identity?.reviews ?? []) { pair in
                LineRow(title: "Mulig dublet", value: pair.display) { navigation.push(.duplicate(pid, room.id, pair)) }
            }
            ForEach(room.identity?.decisions ?? [], id: \.pair) { decision in
                let text = switch decision.answer {
                case .same: room.sources(for: decision.pair.first).contains { $0.id == decision.pair.second }
                    ? "Observationerne er samlet" : "Registreret som samme · delene står adskilt"
                case .different: "Registreret som to dele"
                case .unknown: "Dubletspørgsmålet står åbent"
                }
                VStack(alignment: .leading) {
                    Text(decision.pair.display).font(.caption).foregroundStyle(Palette.secondary)
                    undoRow(text, id: "undo-duplicate") { book.updateRoom(pid, room.id) { $0.decide(decision.pair, nil) } }
                }
            }
            ForEach(room.identity?.excludedIDs ?? [], id: \.self) { id in
                let source = room.allSources.first { $0.id == id }
                undoRow("Afvist forslag · " + id, id: "undo-reject-" + id, rejected: source) {
                    book.updateRoom(pid, room.id) { $0.excludeSource(id, excluded: false) }
                }
            }
            if !room.previousTypes.isEmpty {
                undoRow("Fælles type gemt", id: "undo-type") { book.updateRoom(pid, room.id) { $0.undoType() } }
            }
            if !room.plateQuestions.isEmpty {
                Text("Åbne spørgsmål").font(.title3.weight(.semibold)).padding(.top, 40).padding(.bottom, 16)
                    .accessibilityAddTraits(.isHeader)
                Divider()
                ForEach(room.plateQuestions) { part in
                    LineRow(title: "Kan mærkepladen aflæses?", source: part.name + " · " + part.id) {
                        navigation.push(.closeup(pid, room.id, part.id))
                    }
                    .accessibilityHint("Åbner nærfoto og svar for mærkepladen")
                }
            }
        } footer: {
            if room.parts.isEmpty { ActionButton("Tilføj del") { sheet = .manual } }
            ActionButton("Del rumoversigt", room.parts.isEmpty ? .outline : .primary) { sheet = .delivery }
        }
        .overlay(alignment: .top) {
            if sheet == .type || (sheet == .delivery && !sharing) {
                // The exposed header identifies the room above its work sheet.
                GeometryReader { geo in
                    VStack(spacing: 0) {
                        CameraScene(name: room.name, photo: room.parts.first?.photo, openPhoto: {}, rename: {})
                        Color.clear.frame(height: 136)
                    }
                    .mask(alignment: .top) {
                        Rectangle().frame(height: geo.safeAreaInsets.top + 180).offset(y: -geo.safeAreaInsets.top)
                            .ignoresSafeArea(edges: .top)
                    }
                }.allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        .confirmingDeletion($deletion)
        .sheet(item: $sheet, onDismiss: { sharing = false }) { item in
            switch item {
            case .type: CommonTypeView(pid: pid, room: room)
            case .delivery:
                if let project = book.project(pid) {
                    DeliveryView(project: project, roomID: room.id) { sharing = $0 }
                }
            case .name:
                NameSheet(title: "Rumnavn", name: room.name) { name in book.updateRoom(pid, room.id) { $0.name = name } }
            case .manual: ManualPartSheet(pid: pid, room: room)
            case .photos: RoomPhotos(pid: pid, room: room)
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
            HStack {
                Text(text).font(.subheadline)
                Spacer()
                Button("Fortryd", action: action).foregroundStyle(Palette.brown).font(.headline)
                    .accessibilityIdentifier(id).frame(minHeight: 44)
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
        Page { BackBar("Annuller") } content: {
            PageTitle(title: first == nil ? "Vælg første del" : "Vælg den anden del",
                      subtitle: first.map { $0.name + " · " + $0.id } ?? room.name)
            if first != nil {
                Button("Skift første del") { firstID = nil }
                    .foregroundStyle(Palette.brown).frame(minHeight: 44)
            }
            Divider()
            ForEach(room.parts.filter { $0.id != firstID }) { part in
                PartRow(part: part, photoSource: room.sources(for: part.id).first { $0.photo != nil }) {
                    if let first {
                        navigation.replace(.duplicate(pid, room.id, PartPair(first.id, part.id)))
                    } else {
                        firstID = part.id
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
    @State private var mergeBlocked = false
    var body: some View {
        Page { BackBar("Annuller") } content: {
            PageTitle(title: "Samme bygningsdel?")
            HStack(alignment: .top, spacing: 10) {
                ForEach([pair.first, pair.second].compactMap { id in room.allSources.first { $0.id == id } }) { part in
                    VStack(spacing: 7) {
                        let photo = part.photo != nil ? part : room.sources(for: part.id).first { $0.photo != nil }
                        Color.clear.aspectRatio(0.84, contentMode: .fit)
                            .overlay { DocPhoto(name: photo?.comparisonPhoto, box: photo?.detection?.detection.box).aspectRatio(contentMode: .fill) }
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                        Text(part.name).fontWeight(.semibold)
                        let location = [part.wall, part.position].filter { !$0.isEmpty }.joined(separator: " · ")
                        Text(location.isEmpty ? "Placering ukendt" : location)
                        Text(part.id).foregroundStyle(Palette.secondary)
                        if let photo, photo.id != part.id { Text("Foto · " + photo.id).font(.caption) }
                    }.font(.subheadline).frame(maxWidth: .infinity)
                }
            }.padding(.top, 14)
            Divider().padding(.vertical, 39)
            VStack(spacing: 16) {
                ActionButton("Samme", .outline) { answer(.same) }
                ActionButton("En anden", .outline) { answer(.different) }
                ActionButton("Ved ikke", .outline) { answer(.unknown) }
            }
        } footer: { EmptyView() }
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
    @Environment(FieldBook.self) private var book
    @Environment(\.dismiss) private var dismiss
    @State private var selection: Set<String>
    @State private var kind: String
    @State private var choose = false
    init(pid: UUID, room: Room) {
        self.pid = pid
        self.room = room
        _selection = State(initialValue: Set(room.parts.map(\.id)))
        _kind = State(initialValue: room.parts.first?.kind ?? "Panelradiator")
    }
    var body: some View {
        Page { EmptyView() } content: {
            PageTitle(title: "Ret type for \(selection.count) " + (selection.count == 1 ? "del" : "dele")).padding(.top, 44)
            ForEach(room.parts) { part in
                Button {
                    if selection.contains(part.id) { selection.remove(part.id) } else { selection.insert(part.id) }
                } label: {
                    HStack(spacing: 14) {
                        Image(systemName: selection.contains(part.id) ? "checkmark.square.fill" : "square")
                            .font(.title3).foregroundStyle(Palette.brown)
                        Text(part.position.isEmpty ? part.name : part.position) + Text(" · " + part.id).foregroundColor(Palette.secondary)
                        Spacer()
                    }.frame(minHeight: 62).contentShape(Rectangle())
                }
                .accessibilityAddTraits(selection.contains(part.id) ? [.isSelected] : [])
                .accessibilityIdentifier("select-" + part.id)
                Divider()
            }
            LineRow(title: "Type", value: kind, bold: true, height: 65) { choose = true }
        } footer: {
            ActionButton("Gem type") {
                book.updateRoom(pid, room.id) { $0.applyType(kind, to: selection) }
                dismiss()
            }.disabled(selection.isEmpty)
            ActionButton("Annuller", .outline) { dismiss() }
        }
        .presentationDetents([.fraction(0.96), .large]).presentationDragIndicator(.visible)
        .presentationBackground(Palette.paper).presentationCornerRadius(16)
        .confirmationDialog("Vælg type", isPresented: $choose, titleVisibility: .visible) {
            ForEach(Array(Set([kind, "Panelradiator", "Søjleradiator", "Konvektor", "Dør", "Ukendt"])).sorted(), id: \.self) { type in
                Button(type) { kind = type }
            }
            Button("Annuller", role: .cancel) {}
        }
    }
}

private struct RoomPhotos: View {
    let pid: UUID
    let room: Room
    @Environment(FieldBook.self) private var book
    @Environment(\.dynamicTypeSize) private var size
    @State private var selected: PhotoSelection?
    private func selection(for job: PhotoJob, number: Int) -> PhotoSelection {
        if job.task == SurfaceModel.task.task,
           let source = book.room(pid, room.id)?.allSources.first(where: { $0.id == job.surfaceSourceID }),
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
            let outstanding = Dictionary(grouping: all.filter { $0.state != .done }, by: { $0.photo.id })
            PendingCaptureWarning(roomID: room.id)
            if jobs.isEmpty {
                Text("Ingen rumfotos").foregroundStyle(Palette.secondary).padding(.vertical, 16)
            }
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(Array(jobs.enumerated()), id: \.element.photo.id) { index, job in
                    let photo = selection(for: job, number: index + 1)
                    Button { selected = photo } label: {
                        let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
                                                            : AnyLayout(HStackLayout(spacing: 12))
                        layout {
                            DocPhoto(name: photo.name).scaledToFit()
                                .frame(width: 92, height: 74).accessibilityHidden(true)
                            VStack(alignment: .leading) {
                                Text(photo.caption).font(.headline)
                                if job.state == .done {
                                    if job.task == PhotoAnalysis.ocrTask.task {
                                        Text(book.lines(for: job).isEmpty ? "Ingen tekst fundet" : "Tekst genkendt")
                                    } else if job.task == SurfaceModel.task.task {
                                        Text("Undersøgt udsnit")
                                    } else {
                                        if let count = try? book.photoResults[job.id]?.result.decode([Detection].self).count {
                                            Text(count == 0 ? "Ingen fund" : "\(count) fund")
                                        } else {
                                            Text("Analysen er utilgængelig")
                                        }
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
        .fullScreenCover(item: $selected) { photo in PhotoView(photo: photo) }
    }
}
