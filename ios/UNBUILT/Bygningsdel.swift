import SwiftUI
import UIKit

struct PhotoSelection: Identifiable {
    let name: String
    let caption: String
    let deletion: DeletionRequest?
    var reviewTarget: PhotoReviewTarget?
    var id: String { name }
}

extension PhotoSelection {
    init(job: PhotoJob, pid: UUID, caption: String) {
        name = job.photo.assetPath
        self.caption = caption
        reviewTarget = PhotoReviewTarget(job: job, projectID: pid)
        let consequence = job.photo.partID == nil
            ? "Vægfotoet og alle dets billedforslag slettes permanent fra rummet. Dele, der kun er fundet på dette foto, forsvinder fra listen. Egne registreringer og rettelser bevares."
            : "Nærfotoet og dets billedforslag slettes permanent. Tekst, du har bekræftet fra dette foto, fjernes også."
        deletion = DeletionRequest(item: .photo(pid, job.photo.roomID, job.photo.id), action: "Slet foto",
                                   name: caption, consequence: consequence)
    }

    init(example name: String, caption: String, source: Part, roomID: UUID, pid: UUID) {
        self.init(name: name, caption: caption, deletion:
            DeletionRequest(item: .examplePhoto(pid, roomID, source.id, name), action: "Slet foto", name: caption,
                            consequence: "Eksempelfotoet og dets billedforslag fjernes permanent fra denne observation."))
    }
}

struct PartView: View {
    let pid: UUID
    let room: Room
    let part: Part
    @Environment(FieldBook.self) private var book
    @Environment(Navigation.self) private var navigation
    @Environment(\.dismiss) private var dismiss
    @State private var edit: Part?
    @State private var chooseWidthSource = false
    @State private var surface = false
    @State private var photo: PhotoSelection?
    @State private var deletion: DeletionRequest?
    @State private var documentationError: String?
    private var sources: [Part] { room.sources(for: part.id) }
    private var isRepresentative: Bool { room.canonicalID(for: part.id) == part.id }
    private var cover: Part { part.photo == nil && isRepresentative ? sources.first { $0.photo != nil } ?? part : part }
    private var coverIsExample: Bool { cover.photo.map { !$0.hasPrefix("originals/") } == true }
    private func editableWallPhotos(for part: Part) -> [MotorPhoto] {
        guard part.detection == nil, part.photoConfirmation == nil,
              part.photo?.hasPrefix("originals/") != false else { return [] }
        return PhotoJob.wallPhotos(in: book.photoJobs[room.id] ?? [])
    }

    var body: some View {
        let documentation = book.documentation(for: room)
        Page {
            BackBar {
                MoreMenu {
                    Button("Tag nærfoto") { navigation.push(.closeup(pid, room.id, part.id)) }
                    if cover.photo != nil { Button("Vis vægfoto") { openWallPhoto(cover) } }
                    Button("Ret note") { edit = part }
                    if part.detection != nil || part.geometry != nil {
                        Button("Afvis forslag · " + part.id) {
                            if book.updateRoom(pid, room.id, { $0.excludeSource(part.id, excluded: true) }) { dismiss() }
                        }
                    }
                    if isRepresentative {
                        Button("Slet del", systemImage: "trash", role: .destructive) {
                            deletion = .registration(part, room: room, pid: pid)
                        }
                    } else {
                        Button("Slet observation", systemImage: "trash", role: .destructive) {
                            deletion = .observation(part, room: room, pid: pid)
                        }
                    }
                }
            }
        } content: {
            PageTitle(title: part.name, subtitle: room.name + " · " + part.shortLocation)
            if let status = documentation.statuses[part.id] {
                documentationControls(status, plateChecks: documentation.outstandingPlateChecks)
            }
            if let documentationError { Text(documentationError).font(.footnote).foregroundStyle(Palette.secondary) }
            Button {
                openWallPhoto(cover)
            } label: {
                Color.clear.aspectRatio(1.25, contentMode: .fit)
                    .overlay {
                        DocPhoto(name: cover.detailPhoto, box: cover.detection?.detection.box)
                            .aspectRatio(contentMode: .fill).allowsHitTesting(false)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 9))
                    .contentShape(Rectangle())
            }.disabled(cover.photo == nil).accessibilityLabel("Åbn vægfoto")
                .padding(.top, 12).padding(.bottom, coverIsExample ? 4 : 16)
            if coverIsExample {
                Text("Eksempelfoto").font(.subheadline).foregroundStyle(Palette.secondary).padding(.bottom, 16)
            }
            let visibleSources = isRepresentative ? sources : [part]
            let surfaces = book.surfaceEvidence(roomID: room.id, sources: visibleSources)
            VStack(alignment: .leading, spacing: 5) {
                Text("Synlig overflade").font(.headline)
                ForEach(visibleSources) { source in
                    let passport = SurfacePassport(source: source, evidence: surfaces)
                    Text((visibleSources.count > 1 ? source.id + " · " : "") + passport.summary)
                    if let suggestion = passport.reference {
                        Text("Billedforslag · DMS46 · " + suggestion.description).font(.footnote)
                        Text("Fotoudsnit · " + suggestion.crop.description).font(.caption).foregroundStyle(Palette.secondary)
                    }
                }
                Button("Undersøg overflade") { surface = true }
                    .frame(minHeight: 44).foregroundStyle(Palette.brown).accessibilityIdentifier("examine-surface")
            }.frame(maxWidth: .infinity, alignment: .leading)
            Divider()
            if isRepresentative && sources.count > 1 {
                Text("Observationer (\(sources.count))").font(.headline)
                let differences = room.differingFields(for: part.id)
                if !differences.isEmpty {
                    Text("Forskel i " + differences.joined(separator: ", "))
                        .font(.subheadline).foregroundStyle(Palette.secondary)
                }
                ForEach(sources) { source in
                    HStack {
                        if let image = source.photo {
                            Button { openWallPhoto(source) } label: {
                                DocPhoto(name: image, box: source.detection?.detection.box).aspectRatio(contentMode: .fill)
                                    .frame(width: 92, height: 72).clipped()
                            }.accessibilityLabel("Åbn foto · " + source.id)
                        }
                        VStack(alignment: .leading) {
                            Text(source.id + " · " + source.name)
                            Text(source.typeSource).font(.caption)
                            Text(ResolvedWidth(sources: [source]).detail(includeSource: false)).font(.caption)
                            if let color = source.visibleColor { Text(color.description).font(.caption) }
                            if source.id != part.id {
                                Button("Vis registrering") { navigation.push(.part(pid, room.id, source.id)) }
                                Button("Registrér som en anden del") {
                                    book.updateRoom(pid, room.id) { $0.splitSource(source.id) }
                                }
                            }
                        }
                        Spacer()
                        TrashButton(label: "Slet observation · " + source.id) {
                            deletion = .observation(source, room: room, pid: pid)
                        }
                    }.padding(.vertical, 5)
                }
                Divider()
            }
            VStack(spacing: 0) {
                widthRow(visibleSources)
                ForEach(visibleSources) { source in
                    if let ref = source.detection, let estimate = ref.detection.lidarFrontEstimate {
                        LineRow(title: "LiDAR-estimat", value: estimate.dimensions, bold: true,
                                source: "Bredde × højde · vis foto " + source.id) {
                            if let job = book.photoJobs[room.id]?.first(where: { $0.photo.id == ref.photoID }) {
                                photo = PhotoSelection(job: job, pid: pid, caption: "LiDAR-estimat · " + source.id)
                            }
                        }
                    }
                }
                LineRow(title: "Type", value: part.kind, bold: true, source: part.typeSource, height: 71) { edit = part }
                if let confirmation = part.photoConfirmation {
                    Text(confirmation.description).font(.footnote).foregroundStyle(Palette.secondary)
                }
                LineRow(title: "Synlig farve", value: part.visibleColor?.value ?? "Ukendt", bold: true,
                        source: part.visibleColor?.origin.label) { edit = part }
                LineRow(title: "Tilstand", value: part.condition, bold: true, height: 50) { edit = part }
                if !part.note.isEmpty { LineRow(title: "Note", value: part.note, bold: true) { edit = part } }
                ForEach((book.photoJobs[room.id] ?? []).filter { job in
                    guard let owner = job.photo.partID else { return false }
                    return job.task == PhotoAnalysis.ocrTask.task && (owner == part.id || (isRepresentative && room.canonicalID(for: owner) == part.id))
                }) { job in
                    NameplateResult(job: job, open: {
                        photo = PhotoSelection(job: job, pid: pid, caption: "Mærkeplade · " + (job.photo.partID ?? part.id))
                    }, confirm: { text in
                        book.updateRoom(pid, room.id) { stored in
                            stored.changeSource(job.photo.partID ?? part.id) {
                                $0.plateAnswer = text
                                $0.plateConfirmationPhotoID = job.photo.id
                            }
                        }
                    })
                }
                if part.platePhoto {
                    LineRow(title: "Nærfoto", value: "Mærkeplade", bold: true) {
                        openPhoto("plate", caption: "Mærkeplade · " + part.id, from: part)
                    }
                }
                if let answer = part.plateAnswer {
                    LineRow(title: "Mærkeplade", value: answer, bold: true, source: "Angivet af registrant") { edit = part }
                }
            }.padding(.horizontal, 6)
        } footer: { ActionButton("Ret") { edit = part } }
        .sheet(isPresented: $surface) { SurfaceSheet(pid: pid, room: room, part: part) }
        .confirmationDialog("Vælg det kontrolmål, du vil rette", isPresented: $chooseWidthSource, titleVisibility: .visible) {
            ForEach(sources.filter { $0.widthState == .measured }) { source in
                Button(source.id + " · " + source.widthText + " · " + source.widthSource) { edit = source }
            }
        }
        .sheet(item: $edit) { source in
            PartEditor(room: room.name, part: source, creating: false, wallPhotos: editableWallPhotos(for: source)) { updated in
                let saved = book.updateRoom(pid, room.id) { stored in
                    if updated.kind != source.kind { stored.previousTypes.removeValue(forKey: updated.id) }
                    stored.changeSource(updated.id) { previous in
                        var revised = updated
                        if updated.plateAnswer != previous.plateAnswer { revised.plateConfirmationPhotoID = nil }
                        previous = revised
                    }
                }
                if !saved { throw MotorError(book.storageError ?? "Registreringen kunne ikke gemmes.") }
            }
        }
        .confirmingDeletion($deletion)
        .fullScreenCover(item: $photo) { selection in PhotoView(photo: selection) }
    }

    private func widthRow(_ visibleSources: [Part]) -> some View {
        let width = ResolvedWidth(sources: visibleSources)
        let source = visibleSources.first { $0.id == width.sourceID }
        let origin = [width.method, visibleSources.count > 1 ? width.sourceID : nil].compactMap { $0 }
        let hint = width.status == .conflicting ? "Vælg observation" : "Ikke målt"
        return LineRow(title: "Bredde", value: width.label, bold: true,
                       source: origin.isEmpty ? hint : origin.joined(separator: " · "), height: 71) {
            if width.status == .conflicting { chooseWidthSource = true }
            else { edit = source ?? part }
        }
    }

    private func documentationControls(_ status: PartDocumentationStatus, plateChecks: [Part]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(status.label).font(.headline).accessibilityLabel(status.accessibilityLabel)
                .accessibilityIdentifier("part-documentation-status")
            switch status {
            case .missingPhoto:
                if editableWallPhotos(for: part).isEmpty {
                    ActionButton("Åbn rumregistrering", .outline) { navigation.push(.scan(pid, room.id)) }
                } else {
                    ActionButton("Tilknyt vægfoto", .outline) { edit = part }
                }
            case .missingControlWidth:
                ActionButton("Angiv kontrolmål", .outline) { edit = part }
            case .conflictingControlWidth:
                ActionButton("Ret kontrolmål", .outline) { chooseWidthSource = true }
            case .missingCloseup:
                ActionButton("Tag nærfoto", .outline) {
                    let requested = plateChecks.first { question in sources.contains { $0.id == question.id } }
                    navigation.push(.closeup(pid, room.id, requested?.id ?? part.id))
                }
            case .readyToMark:
                ActionButton("Markér dokumenteret", .outline) { setDocumented(true) }
            case .documented:
                ActionButton("Fjern markering", .outline) { setDocumented(false) }
            }
        }
    }

    private func setDocumented(_ documented: Bool) {
        let saved = book.setPartDocumented(documented, projectID: pid, roomID: room.id, partID: part.id)
        documentationError = saved ? nil : (book.storageError ?? "Dokumentationsstatus kunne ikke gemmes.")
    }

    private func openWallPhoto(_ source: Part) {
        if let name = source.photo {
            let label = name.hasPrefix("originals/") ? "Vægfoto" : "Eksempelfoto"
            openPhoto(name, caption: label + " · " + source.shortLocation, from: source)
        }
    }

    private func openPhoto(_ name: String, caption: String, from source: Part) {
        if let job = book.photoJobs[room.id]?.first(where: { $0.photo.assetPath == name }) {
            photo = PhotoSelection(job: job, pid: pid, caption: caption)
        } else if name.hasPrefix("originals/") {
            photo = PhotoSelection(name: name, caption: caption, deletion: nil)
        } else {
            photo = PhotoSelection(example: name, caption: caption, source: source, roomID: room.id, pid: pid)
        }
    }
}

struct ManualPartSheet: View {
    let pid: UUID
    let room: Room
    var original: PhotoReviewTarget?
    @Environment(FieldBook.self) private var book
    var body: some View {
        let part = Part(id: book.nextPartID(prefix: "M"), name: "", wall: "", position: "", kind: "Ukendt",
                        typeSource: "Angivet af registrant", width: nil, condition: "Ikke vurderet",
                        photo: original.flatMap { book.original(for: $0)?.assetPath })
        PartEditor(room: room.name, part: part, creating: true,
                   wallPhotos: original != nil ? [] : PhotoJob.wallPhotos(in: book.photoJobs[room.id] ?? [])) { updated in
            if let original {
                try book.addManualPart(updated, from: original)
            } else if !book.updateRoom(pid, room.id, { $0.parts.append(updated) }) {
                throw MotorError(book.storageError ?? "Registreringen kunne ikke gemmes.")
            }
        }
    }
}

struct PartEditor: View {
    let room: String
    let creating: Bool
    let wallPhotos: [MotorPhoto]
    let initialPhoto: String?
    let originalEstimate: (width: Double, method: String)?
    let save: (Part) throws -> Void
    @State private var draft: Part
    @State private var width: String
    @State private var saveError: String?
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: String?
    init(room: String, part: Part, creating: Bool, wallPhotos: [MotorPhoto] = [], save: @escaping (Part) throws -> Void) {
        self.room = room
        self.creating = creating
        self.wallPhotos = wallPhotos
        initialPhoto = part.photo
        originalEstimate = ["Estimat · RoomPlan", Part.lidarWidthMethod].contains(part.widthSource)
            ? part.width.map { ($0, part.widthSource) } : nil
        self.save = save
        var initial = part
        if part.width == nil { initial.widthSource = Part.unspecifiedWidthMethod }
        _draft = State(initialValue: initial)
        _width = State(initialValue: part.width.map { $0.formatted(.number.locale(Locale(identifier: "da_DK")).grouping(.never)) } ?? "")
    }
    var body: some View {
        Page { EmptyView() } content: {
            PageTitle(title: creating ? "Tilføj del" : "Ret bygningsdel", subtitle: room + " · " + draft.id).padding(.top, 18)
            VStack(alignment: .leading, spacing: 14) {
                field("Navn", $draft.name)
                field("Væg", $draft.wall)
                field("Placering", $draft.position)
                if !wallPhotos.isEmpty {
                    Picker("Vægfoto", selection: $draft.photo) {
                        Text("Intet foto").tag(nil as String?)
                        if let initialPhoto, !wallPhotos.contains(where: { $0.assetPath == initialPhoto }) {
                            Text("Tidligere vægfoto").tag(Optional(initialPhoto))
                        }
                        ForEach(Array(wallPhotos.enumerated()), id: \.element.id) { index, photo in
                            Text("Vægfoto \(index + 1)").tag(Optional(photo.assetPath))
                        }
                    }
                }
                field("Bredde i cm", Binding(get: { width }, set: { value in
                    if parseWidth(value) != parsedWidth || value.isEmpty { draft.widthSource = Part.unspecifiedWidthMethod }
                    width = value
                })).keyboardType(.decimalPad)
                if !width.isEmpty {
                    Picker("Målemetode", selection: $draft.widthSource) {
                        Text(Part.unspecifiedWidthMethod).tag(Part.unspecifiedWidthMethod)
                        if let originalEstimate, parsedWidth == originalEstimate.width {
                            Text(originalEstimate.method).tag(originalEstimate.method)
                        }
                        ForEach(["Målt med målebånd", "Målt med laser", "Anslået af registrant"], id: \.self) { Text($0) }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("width-method")
                }
                Toggle("Kræv kontrolmål", isOn: Binding(get: { draft.requiresControlWidth == true },
                                                         set: { draft.requiresControlWidth = $0 ? true : nil }))
                    .tint(Palette.brown)
                field("Type", $draft.kind)
                field("Synlig farve", Binding(get: { draft.colorOverride ?? draft.photoColor ?? "" },
                                             set: { draft.colorOverride = $0 }))
                field("Synligt materiale", Binding(get: { draft.surface?.value ?? "" }, set: { draft.surface = .init(value: $0) }))
                field("Tilstand", $draft.condition)
                field("Note", $draft.note, axis: .vertical)
                if !creating || draft.needsPlate {
                    field("Mærkeplade", Binding(get: { draft.plateAnswer ?? "" }, set: { draft.plateAnswer = $0.isEmpty ? nil : $0 }))
                    Button(Part.unreadablePlateAnswer) { draft.plateAnswer = Part.unreadablePlateAnswer }
                        .foregroundStyle(Palette.brown).frame(minHeight: 44)
                }
            }
        } footer: {
            if let saveError { Text(saveError).font(.footnote) }
            ActionGroup {
                ActionButton("Annuller", .outline) { dismiss() }
                ActionButton("Gem") {
                    draft.name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
                    draft.colorOverride = draft.colorOverride?.trimmingCharacters(in: .whitespacesAndNewlines)
                    if let surface = draft.surface, surface.jobID == nil { draft.surface = .manual(surface.value ?? "") }
                    draft.width = parsedWidth
                    do { try save(draft); dismiss() }
                    catch { saveError = error.localizedDescription }
                }.disabled(!valid)
            }
        }
        .presentationBackground(Palette.paper)
        .onChange(of: draft.kind) { _, _ in draft.typeSource = "Bekræftet af registrant" }
    }

    private func field(_ label: String, _ value: Binding<String>, axis: Axis = .horizontal) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label).font(.subheadline.weight(.semibold))
            TextField(label, text: value, axis: axis).focused($focused, equals: label)
                .textInputAutocapitalization(.sentences).padding(10)
                .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(Palette.secondary.opacity(0.7), lineWidth: 0.8) }
                .accessibilityLabel(label)
        }
    }
    private func parseWidth(_ text: String) -> Double? {
        Double(text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: "."))
    }
    private var parsedWidth: Double? { parseWidth(width) }
    private var valid: Bool {
        !draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            (width.isEmpty || parsedWidth.map { $0 > 0 && $0.isFinite } == true)
    }
}

private struct NameplateResult: View {
    let job: PhotoJob
    let open: () -> Void
    let confirm: (String) -> Void
    @Environment(FieldBook.self) private var book
    var body: some View {
        let text = book.lines(for: job).map(\.text).joined(separator: "\n")
        LineRow(title: "Nærfoto", value: "Mærkeplade", bold: true) { open() }
        if job.state == .done {
            VStack(alignment: .leading, spacing: 6) {
                Text("Tekstforslag · Apple Vision").font(.caption).foregroundStyle(Palette.secondary)
                Text(text.isEmpty ? "Ingen tekst fundet" : text)
                if !text.isEmpty {
                    Button("Brug tekstforslag") { confirm(text) }
                        .foregroundStyle(Palette.brown).frame(minHeight: 44)
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 8)
            Divider()
        } else {
            PhotoJobState(job: job)
        }
    }
}

struct CloseupView: View {
    let pid: UUID
    let rid: UUID
    let part: Part
    @Environment(FieldBook.self) private var book
    @Environment(\.dismiss) private var dismiss
    private struct SelectedPhoto {
        let id = UUID()
        let bytes: Data
        let ext: String?
        let metadata: PhotoCaptureMetadata
        let preview: UIImage
    }
    @State private var selected: SelectedPhoto?
    @State private var saving = false
    @State private var error: String?
    private var canRequestPlateCheck: Bool {
        guard let room = book.room(pid, rid) else { return false }
        return room.sources(for: part.id).allSatisfy { $0.plateAnswer == nil && !$0.needsPlate }
    }
    var body: some View {
        VStack(spacing: 0) {
            BackBar(light: true).overlay { Text("Nærfoto").font(.headline) }
            Text("Mærkeplade · " + part.id).padding(.vertical, 11)
            if let selected {
                Image(uiImage: selected.preview).resizable().scaledToFit().frame(maxHeight: .infinity)
                    .accessibilityLabel("Valgt nærfoto")
            } else {
                Spacer()
                Image(systemName: "text.viewfinder").font(.system(size: 66)).foregroundStyle(.secondary)
                Text("Fyld billedet med teksten på mærkepladen.")
                    .multilineTextAlignment(.center).padding(20)
                Spacer()
            }
            VStack(spacing: 12) {
                if let error { Text(error).font(.footnote) }
                if selected != nil {
                    ActionButton(saving ? "Læser mærkeplade …" : "Brug foto", .camera) { Task { await finish() } }
                    ActionButton("Tag om", .cameraOutline) { selected = nil; error = nil }
                } else {
                    PhotoAcquisition { photo, ext in
                        guard let preview = UIImage(data: photo.bytes) else { throw MotorError("Fotoet kunne ikke vises.") }
                        selected = SelectedPhoto(bytes: photo.bytes, ext: ext, metadata: photo.metadata, preview: preview)
                    }
                    if canRequestPlateCheck {
                        ActionButton("Tjek ved udgangen", .cameraOutline) {
                            if book.updateRoom(pid, rid, { $0.changeSource(part.id) { $0.needsPlate = true } }) {
                                dismiss()
                            }
                        }
                    }
                }
                ActionButton(Part.unreadablePlateAnswer, .cameraOutline) { Task { await finish(unreadable: true) } }
            }.disabled(saving).padding(.horizontal, 18).padding(.vertical, 12)
        }.foregroundStyle(.white).background(Palette.tray.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
    }

    @MainActor private func finish(unreadable: Bool = false) async {
        saving = true
        defer { saving = false }
        do {
            if let selected {
                try await book.ingest(selected.bytes, photoID: selected.id, projectID: pid, roomID: rid, partID: part.id,
                                      fileExtension: selected.ext, metadata: selected.metadata)
            }
            if unreadable {
                guard book.updateRoom(pid, rid, { room in
                    room.changeSource(part.id) {
                        $0.plateAnswer = Part.unreadablePlateAnswer
                        $0.plateConfirmationPhotoID = selected?.id
                    }
                }) else { return }
            }
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}

struct PhotoView: View {
    let photo: PhotoSelection
    @State private var deletion: DeletionRequest?
    @State private var reviewing = false
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Button("Luk") { dismiss() }.frame(minWidth: 44, minHeight: 44)
                Spacer()
                if let request = photo.deletion {
                    TrashButton(label: "Slet foto") { deletion = request }
                }
            }.padding(.horizontal, 14)
            ZoomPhoto(name: photo.name).padding(.horizontal, 12).accessibilityLabel(photo.caption)
            Text(photo.caption).font(.body).frame(maxWidth: .infinity).padding(.vertical, 20)
            if photo.reviewTarget != nil {
                ActionButton("Find flere dele", .cameraOutline) { reviewing = true }
                    .padding(.horizontal, 18).padding(.bottom, 18)
            }
        }.foregroundStyle(.white).background(.black).preferredColorScheme(.dark)
        .confirmingDeletion($deletion) { dismiss() }
        .sheet(isPresented: $reviewing) {
            if let target = photo.reviewTarget { PhotoPartReviewSheet(target: target) }
        }
    }
}

private struct ZoomPhoto: UIViewRepresentable {
    let name: String
    @Environment(FieldBook.self) private var book
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIView(context: Context) -> UIScrollView {
        let scroll = UIScrollView()
        scroll.delegate = context.coordinator
        scroll.minimumZoomScale = 1
        scroll.maximumZoomScale = 5
        scroll.showsHorizontalScrollIndicator = false
        scroll.showsVerticalScrollIndicator = false
        scroll.backgroundColor = .black
        let image = context.coordinator.image
        if name.hasPrefix("originals/"), let url = try? book.motor?.assetURL(for: name) {
            image.image = UIImage(contentsOfFile: url.path)
        } else {
            image.image = UIImage(named: name + ".jpg")
        }
        image.contentMode = .scaleAspectFit
        image.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(image)
        NSLayoutConstraint.activate([
            image.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            image.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            image.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            image.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            image.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor),
            image.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor)
        ])
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.doubleTap(_:)))
        tap.numberOfTapsRequired = 2
        scroll.addGestureRecognizer(tap)
        return scroll
    }
    func updateUIView(_ uiView: UIScrollView, context: Context) {}
    final class Coordinator: NSObject, UIScrollViewDelegate {
        let image = UIImageView()
        func viewForZooming(in scrollView: UIScrollView) -> UIView? { image }
        @objc func doubleTap(_ tap: UITapGestureRecognizer) {
            guard let scroll = tap.view as? UIScrollView else { return }
            if scroll.zoomScale > 1 {
                scroll.setZoomScale(1, animated: true)
            } else {
                let point = tap.location(in: image)
                let size = CGSize(width: scroll.bounds.width / 2.5, height: scroll.bounds.height / 2.5)
                scroll.zoom(to: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2,
                                       width: size.width, height: size.height), animated: true)
            }
        }
    }
}

struct PhotoJobState: View {
    let job: PhotoJob
    @Environment(FieldBook.self) private var book
    @State private var error: String?
    var body: some View {
        if job.state == .retryable {
            VStack(alignment: .leading) {
                Text(error ?? job.error ?? "Analysen blev afbrudt.").font(.footnote)
                Button("Prøv analysen igen") {
                    Task {
                        do { try await book.retryPhoto(job) }
                        catch { self.error = error.localizedDescription }
                    }
                }.frame(minHeight: 44)
            }
        } else if job.state != .done {
            ProgressView("Afventer analyse").font(.footnote)
        }
    }
}
