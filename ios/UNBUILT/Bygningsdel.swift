import SwiftUI
import UIKit
import AVFoundation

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
    @Environment(\.dynamicTypeSize) private var size
    @State private var edit: Part?
    @State private var editField: String?
    @State private var chooseWidthSource = false
    @State private var surface = false
    @State private var photo: PhotoSelection?
    @State private var deletion: DeletionRequest?
    @State private var documentationError: String?
    private var sources: [Part] { room.sources(for: part.id) }
    private var isRepresentative: Bool { room.canonicalID(for: part.id) == part.id }
    private var visibleSources: [Part] { isRepresentative ? sources : [part] }
    private var cover: Part { part.photo == nil && isRepresentative ? sources.first { $0.photo != nil } ?? part : part }
    private var coverIsExample: Bool { cover.photo.map { !$0.hasPrefix("originals/") } == true }
    private func editableWallPhotos(for part: Part) -> [PhotoJob.WallPhoto] {
        guard part.detection == nil, part.photoConfirmation == nil,
              part.photo?.hasPrefix("originals/") != false else { return [] }
        return PhotoJob.wallPhotos(in: book.photoJobs[room.id] ?? [])
    }

    var body: some View {
        let documentation = book.documentation(for: room)
        let width = ResolvedWidth(sources: visibleSources)
        let facets = PartFacets(sources: visibleSources)
        Page {
            BackBar {
                Button { edit = part } label: {
                    Text("Ret").font(.headline).foregroundStyle(Palette.brown)
                        .frame(minWidth: 52, minHeight: 44).contentShape(Rectangle())
                }
                MoreMenu {
                    Button("Tag nærfoto") { navigation.push(.closeup(pid, room.id, part.id)) }
                    if cover.photo != nil { Button("Vis vægfoto") { openWallPhoto(cover) } }
                    Button("Ret note") { editField = "Note"; edit = part }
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
            ReviewHeading(title: isRepresentative ? facets.name : part.name)
            let location = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                                                   : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
            location {
                Text(part.id).font(.subheadline.weight(.semibold).monospacedDigit()).foregroundStyle(Palette.brown)
                Text([room.name, part.wall, part.position].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.subheadline).foregroundStyle(Palette.secondary)
            }.padding(.bottom, 14)
            if cover.photo != nil { coverPhoto }
            if let status = documentation.statuses[part.id] {
                documentationControls(status, width: width, plateChecks: documentation.outstandingPlateChecks)
            }
            if let documentationError { Text(documentationError).font(.footnote).foregroundStyle(Palette.brown) }
            readings(width)
            Divider()
            if visibleSources.count > 1 { observations }
            classification("Type", field: facets.kind)
            if let confirmation = part.photoConfirmation {
                Text(confirmation.description).font(.footnote).foregroundStyle(Palette.secondary).padding(.vertical, 8)
            }
            if !part.note.isEmpty { LineRow(title: "Note", value: part.note, bold: true) { editField = "Note"; edit = part } }
            ForEach(visibleSources) { source in
                plateDetails(source)
                if let ref = source.detection, let estimate = ref.detection.lidarFrontEstimate {
                    LineRow(title: "LiDAR-estimat", value: estimate.dimensions, bold: true,
                            source: "Bredde × højde · vis foto " + source.id) {
                        if let job = book.photoJobs[room.id]?.first(where: { $0.photo.id == ref.photoID }) {
                            photo = PhotoSelection(job: job, pid: pid, caption: "LiDAR-estimat · " + source.id)
                        }
                    }
                }
            }
            classification("Synlig farve", field: facets.color)
            surfaceDetails
        } footer: { EmptyView() }
        .sheet(isPresented: $surface) { SurfaceSheet(pid: pid, room: room, part: part) }
        .confirmationDialog("Vælg det kontrolmål, du vil rette", isPresented: $chooseWidthSource, titleVisibility: .visible) {
            ForEach(sources.filter { $0.widthState == .measured }) { source in
                Button(source.id + " · " + source.widthText + " · " + source.widthSource) { edit = source }
            }
        }
        .sheet(item: $edit, onDismiss: { editField = nil }) { source in
            PartEditor(room: room.name, part: source, creating: false, wallPhotos: editableWallPhotos(for: source),
                       focusOn: editField) { updated in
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

    private func classification(_ title: String, field: PartFacets.Field) -> some View {
        let origin = [field.origin, field.sourceID].compactMap { $0 }.joined(separator: " · ")
        return LineRow(title: title, value: field.value, bold: true,
                       source: origin.isEmpty ? nil : origin, height: title == "Type" ? 68 : 54) {
            editField = title
            edit = visibleSources.first { $0.id == field.sourceID } ?? part
        }
    }

    private var coverPhoto: some View {
        let source = cover
        return Button {
            openWallPhoto(source)
        } label: {
            Palette.search.aspectRatio(1.6, contentMode: .fit)
                .overlay {
                    DocPhoto(name: source.detailPhoto, box: source.detection?.detection.box)
                        .aspectRatio(contentMode: source.detection == nil ? .fill : .fit)
                }
                .clipShape(RoundedRectangle(cornerRadius: 9))
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: "arrow.up.left.and.arrow.down.right").font(.body.weight(.medium))
                        .foregroundStyle(.white).padding(10).background(Palette.tray.opacity(0.9), in: Circle()).padding(8)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel("Åbn vægfoto")
        .overlay(alignment: .bottomLeading) {
            let photoName = coverIsExample ? "Eksempelfoto" : "Vægfoto"
            if coverIsExample || visibleSources.count > 1 {
                Text(photoName + (visibleSources.count > 1 ? " · " + source.id : ""))
                    .font(.footnote.weight(.medium)).foregroundStyle(.white).padding(.horizontal, 9).padding(.vertical, 6)
                    .background(Palette.tray.opacity(0.9), in: RoundedRectangle(cornerRadius: 5))
                    .padding(10).padding(.trailing, 56).allowsHitTesting(false)
            }
        }
        .padding(.bottom, 14)
    }

    private func documentationControls(_ status: PartDocumentationStatus, width: ResolvedWidth,
                                       plateChecks: [Part]) -> some View {
        let requestedWidth = visibleSources.first { $0.requiresControlWidth == true }
        let missingBoth = status == .missingPhoto && requestedWidth != nil && width.status != .measured
        return VStack(alignment: .leading, spacing: 9) {
            Text(missingBoth ? "Mangler foto og kontrolmål" : status.label)
                .font(.headline)
                .accessibilityLabel(missingBoth ? "Mangler foto og kontrolmål" : status.accessibilityLabel)
                .accessibilityIdentifier("part-documentation-status")
            switch status {
            case .missingPhoto:
                photoAction(.primary)
                if let requestedWidth, missingBoth {
                    ActionButton("Angiv kontrolmål", .outline, systemImage: "ruler") { edit = requestedWidth }
                }
            case .missingControlWidth:
                ActionButton("Angiv kontrolmål", systemImage: "ruler") { edit = requestedWidth ?? part }
            case .conflictingControlWidth:
                ForEach(visibleSources.filter { $0.widthState == .measured }) { source in
                    Text(source.id + " · " + source.widthText + " · " + source.widthSource)
                        .font(.subheadline.monospacedDigit())
                }
                ActionButton("Ret kontrolmål", systemImage: "ruler") { chooseWidthSource = true }
                if cover.photo == nil { photoAction(.outline) }
            case .missingCloseup:
                let requested = plateChecks.first { question in sources.contains { $0.id == question.id } } ?? part
                if visibleSources.count > 1 {
                    Text("Mærkeplade · " + requested.id).font(.subheadline).foregroundStyle(Palette.secondary)
                }
                ActionButton("Tag nærfoto", systemImage: "text.viewfinder") {
                    navigation.push(.closeup(pid, room.id, requested.id))
                }
            case .readyToMark:
                ActionButton("Markér dokumenteret", systemImage: "checkmark") { setDocumented(true) }
            case .documented:
                ActionButton("Fjern markering", .outline) { setDocumented(false) }
            }
        }.padding(.bottom, 5)
    }

    @ViewBuilder private func photoAction(_ style: ActionButton.Style) -> some View {
        if let source = visibleSources.first(where: { !editableWallPhotos(for: $0).isEmpty }) {
            ActionButton("Tilknyt vægfoto", style, systemImage: "photo") { edit = source }
        } else {
            ActionButton("Åbn rumregistrering", style, systemImage: "camera") { navigation.push(.scan(pid, room.id)) }
        }
    }

    private func readings(_ width: ResolvedWidth) -> some View {
        let layout = size >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 14))
                                      : AnyLayout(HStackLayout(alignment: .top, spacing: 18))
        return layout {
            if width.status != .conflicting {
                let origin = [width.method, visibleSources.count > 1 ? width.sourceID : nil].compactMap { $0 }
                reading("Bredde", value: width.status == .unknown ? "Ikke målt" : width.label,
                        source: origin.joined(separator: " · ")) {
                    edit = visibleSources.first { $0.id == width.sourceID } ?? part
                }
            }
            reading("Tilstand", value: part.condition.isEmpty ? "Ikke vurderet" : part.condition,
                    source: visibleSources.count > 1 ? part.id : "") { editField = "Tilstand"; edit = part }
        }.padding(.vertical, 14)
    }

    private func reading(_ title: String, value: String, source: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(title).font(.subheadline).foregroundStyle(Palette.secondary)
                    Spacer(minLength: 4)
                    Chevron()
                }
                Text(value).font(.title3.weight(.semibold).monospacedDigit())
                if !source.isEmpty { Text(source).font(.subheadline).foregroundStyle(Palette.secondary) }
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private var observations: some View {
        let differences = room.differingFields(for: part.id)
        let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                                              : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
        return VStack(alignment: .leading, spacing: 10) {
            Text("Observationer (\(sources.count))").font(.headline).accessibilityAddTraits(.isHeader)
            if !differences.isEmpty {
                Text("Forskel i " + differences.joined(separator: ", ")).font(.subheadline).foregroundStyle(Palette.brown)
            }
            ForEach(sources) { source in
                layout {
                    if let image = source.photo {
                        Button { openWallPhoto(source) } label: {
                            Palette.search.frame(width: 84, height: 74).overlay {
                                DocPhoto(name: image, box: source.detection?.detection.box).scaledToFill()
                            }.clipShape(RoundedRectangle(cornerRadius: 5)).contentShape(Rectangle())
                        }.accessibilityLabel("Åbn foto · " + source.id)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(source.id + " · " + source.name).font(.headline)
                        Text(source.kind + " · " + source.typeSource).foregroundStyle(Palette.secondary)
                        Text(ResolvedWidth(sources: [source]).detail(includeSource: false))
                        if let color = source.visibleColor { Text(color.description) }
                    }.font(.subheadline).frame(maxWidth: .infinity, alignment: .leading)
                    TrashButton(label: "Slet observation · " + source.id) {
                        deletion = .observation(source, room: room, pid: pid)
                    }
                }
                if source.id != part.id {
                    Button("Vis registrering") { navigation.push(.part(pid, room.id, source.id)) }
                        .frame(minHeight: 44).foregroundStyle(Palette.brown)
                    Button("Registrér som en anden del") { book.updateRoom(pid, room.id) { $0.splitSource(source.id) } }
                        .frame(minHeight: 44).foregroundStyle(Palette.brown)
                }
                Divider()
            }
        }.padding(.top, 14)
    }

    @ViewBuilder private func plateDetails(_ source: Part) -> some View {
        let jobs = (book.photoJobs[room.id] ?? []).filter {
            $0.task == PhotoAnalysis.ocrTask.task && $0.photo.partID == source.id
        }
        let owner = visibleSources.count > 1 ? source.id : nil
        ForEach(jobs) { job in
            NameplateResult(job: job, source: source, owner: owner, open: {
                photo = PhotoSelection(job: job, pid: pid, caption: "Mærkeplade · " + source.id)
            }, save: { answer in
                book.savePlate(answer, for: job, projectID: pid)
            })
        }
        if source.platePhoto {
            LineRow(title: "Nærfoto", value: "Mærkeplade", bold: true, source: owner) {
                openPhoto("plate", caption: "Mærkeplade · " + source.id, from: source)
            }
        }
        if let answer = source.plateAnswer {
            let confirmed = jobs.contains { source.confirmsPlate(photoID: $0.photo.id, lines: book.lines(for: $0)) }
            let origin = confirmed ? "Bekræftet tekstforslag" : "Angivet af registrant"
            LineRow(title: "Mærkeplade", value: answer, bold: true,
                    source: [origin, owner].compactMap { $0 }.joined(separator: " · ")) { editField = "Mærkeplade"; edit = source }
        }
    }

    private var surfaceDetails: some View {
        let surfaces = book.surfaceEvidence(roomID: room.id, sources: visibleSources)
        let issues = book.unreadableResults(in: book.photoJobs[room.id] ?? [])
        return VStack(alignment: .leading, spacing: 6) {
            Text("Synlig overflade").font(.headline).accessibilityAddTraits(.isHeader)
            ForEach(visibleSources) { source in
                let passport = SurfacePassport(source: source, evidence: surfaces)
                Text((visibleSources.count > 1 ? source.id + " · " : "") + passport.summary)
                ForEach(issues.filter { $0.surfaceRequest?.sourceID == source.id }) { issue in
                    Label(issue.message, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(Palette.brown)
                }
                if let suggestion = passport.reference {
                    Text(passport.description(of: suggestion)).font(.footnote)
                    Text("DMS46 · Fotoudsnit · " + suggestion.crop.description).font(.caption).foregroundStyle(Palette.secondary)
                }
            }
            Button("Undersøg overflade") { surface = true }
                .frame(minHeight: 44).foregroundStyle(Palette.brown).accessibilityIdentifier("examine-surface")
        }.padding(.top, 14)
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
    let wallPhotos: [PhotoJob.WallPhoto]
    let original: Part
    let focusOn: String?
    let save: (Part) throws -> Void
    @State private var draft: Part
    @State private var width: String
    @State private var saveError: String?
    @State private var replacingPlate = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var size
    @FocusState private var focused: String?

    init(room: String, part: Part, creating: Bool, wallPhotos: [PhotoJob.WallPhoto] = [],
         focusOn: String? = nil, save: @escaping (Part) throws -> Void) {
        self.room = room
        self.creating = creating
        self.wallPhotos = wallPhotos
        self.original = part
        self.focusOn = focusOn
        self.save = save
        var initial = part
        if initial.kind == "Ukendt" { initial.kind = "" }
        if initial.condition == "Ikke vurderet" { initial.condition = "" }
        _draft = State(initialValue: initial)
        _width = State(initialValue: part.width.map {
            $0.formatted(.number.locale(Locale(identifier: "da_DK")).grouping(.never).precision(.fractionLength(0...15)))
        } ?? "")
    }

    var body: some View {
        let pair = size >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
                                    : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
        Page { EmptyView() } content: {
            ReviewHeading(title: creating ? "Tilføj del" : "Ret bygningsdel").padding(.top, 12)
            Text([room, draft.id, creating ? "Kun navnet er påkrævet." : nil].compactMap { $0 }.joined(separator: " · "))
                .font(.subheadline).foregroundStyle(Palette.secondary)
            VStack(alignment: .leading, spacing: 14) {
                field("Navn", $draft.name, prompt: "Fx ventil ved døren", next: "Væg")
                photoChoices
                pair {
                    field("Væg", $draft.wall, prompt: "Fx nordvæg", next: "Placering")
                    field("Placering", $draft.position, prompt: "Fx ved døren", next: "Bredde i cm")
                }
                measurement
                Divider()
                Text("Beskrivelse").font(.custom("Georgia", size: 24, relativeTo: .title2)).accessibilityAddTraits(.isHeader)
                pair {
                    field("Type", $draft.kind, prompt: "Ukendt", next: "Synlig farve")
                    field("Synlig farve", Binding(get: { draft.colorOverride ?? draft.photoColor ?? "" },
                                                  set: { draft.colorOverride = $0 }), prompt: "Ukendt", next: "Synligt materiale")
                }
                if let color = draft.visibleColor, color.origin == .photo {
                    Text(color.description).font(.footnote).foregroundStyle(Palette.secondary)
                }
                field("Synligt materiale", Binding(get: { draft.surface?.value ?? "" },
                                                      set: { draft.surface = .init(value: $0) }), prompt: "Ukendt", next: "Tilstand")
                field("Tilstand", $draft.condition, prompt: "Ikke vurderet", next: "Note")
                field("Note", $draft.note, prompt: "", axis: .vertical)
                if !creating || draft.needsPlate {
                    field("Mærkeplade", Binding(get: { draft.plateAnswer ?? "" },
                                                 set: { draft.plateAnswer = $0.isEmpty ? nil : $0 }), prompt: "Tekst fra mærkepladen")
                    Button(Part.unreadablePlateAnswer) { draft.plateAnswer = Part.unreadablePlateAnswer }
                        .foregroundStyle(Palette.brown).frame(minHeight: 44)
                }
            }.padding(.top, 16)
        } footer: {
            if let saveError { Text(saveError).font(.footnote).foregroundStyle(Palette.brown) }
            ActionGroup {
                ActionButton("Annuller", .outline) { dismiss() }
                ActionButton("Gem") {
                    if original.plateAnswer != nil && original.plateAnswer != draft.plateAnswer {
                        replacingPlate = true
                    } else { commit() }
                }.disabled(!valid)
            }.padding(.top, 12)
        }
        .presentationBackground(Palette.paper)
        .onAppear { focused = creating ? "Navn" : focusOn }
        .confirmingPlateChange($replacingPlate, source: original, replacement: draft.plateAnswer, save: commit)
    }

    @ViewBuilder private var photoChoices: some View {
        if !wallPhotos.isEmpty {
            Text("Vægfoto").font(.subheadline.weight(.semibold))
            ScrollViewReader { reader in
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 10) {
                        photoChoice("Intet foto", path: nil)
                        if let path = original.photo, !wallPhotos.contains(where: { $0.photo.assetPath == path }) {
                            photoChoice("Tidligere vægfoto", path: path)
                        }
                        ForEach(wallPhotos, id: \.photo.id) { number, photo in
                            photoChoice("Vægfoto \(number)", path: photo.assetPath)
                        }
                    }
                }
                .onAppear { if let path = draft.photo { reader.scrollTo(path, anchor: .center) } }
            }.padding(.top, -8)
        } else if let path = draft.photo {
            HStack(spacing: 10) {
                FieldPhoto(name: path).frame(width: 68, height: 50)
                Text(path.hasPrefix("originals/") ? "Vægfoto tilknyttet" : "Eksempelfoto").font(.subheadline)
            }
        }
    }

    private func photoChoice(_ title: String, path: String?) -> some View {
        let selected = path == draft.photo
        return Button {
            focused = nil
            draft.photo = path
        } label: {
            VStack(spacing: 5) {
                ZStack {
                    if let path {
                        FieldPhoto(name: path)
                    } else {
                        Palette.search
                        Image(systemName: "nosign").font(.title2).foregroundStyle(Palette.secondary)
                    }
                }
                .frame(width: 94, height: 64)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(selected ? Palette.brown : .clear, lineWidth: 3) }
                .overlay(alignment: .topTrailing) {
                    if selected {
                        Image(systemName: "checkmark.circle.fill").font(.body)
                            .foregroundStyle(Palette.buttonText, Palette.brown).padding(5)
                    }
                }
                Text(title).font(.footnote.weight(selected ? .semibold : .regular))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title).accessibilityAddTraits(selected ? .isSelected : [])
        .id(path ?? "")
    }

    private var measurement: some View {
        VStack(alignment: .leading, spacing: 6) {
            field("Bredde i cm", Binding(get: { width }, set: { value in
                let parsed = Double(value.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: "."))
                if parsed != draft.width || value.isEmpty { draft.widthSource = Part.unspecifiedWidthMethod }
                draft.width = parsed
                width = value
            }), prompt: "Fx 81,5").keyboardType(.decimalPad)
            if invalidWidth {
                Text("Angiv en bredde over 0 cm, eller lad feltet stå tomt.").font(.subheadline).foregroundStyle(Palette.brown)
                    .accessibilityIdentifier("width-error")
            } else if draft.width != nil {
                Picker("Målemetode", selection: $draft.widthSource) {
                    Text(Part.unspecifiedWidthMethod).tag(Part.unspecifiedWidthMethod)
                    if ["Estimat · RoomPlan", Part.lidarWidthMethod].contains(original.widthSource), draft.width == original.width {
                        Text(original.widthSource).tag(original.widthSource)
                    }
                    ForEach(["Målt med målebånd", "Målt med laser", "Anslået af registrant"], id: \.self) { Text($0) }
                }
                .tint(Palette.brown).frame(minHeight: 44)
                .accessibilityIdentifier("width-method")
            }
            Toggle("Kræv kontrolmål", isOn: Binding(get: { draft.requiresControlWidth == true },
                                                     set: { draft.requiresControlWidth = $0 ? true : nil }))
                .tint(Palette.brown).frame(minHeight: 44)
            if draft.requiresControlWidth == true && draft.widthState != .measured && !invalidWidth {
                Text("Et kontrolmål kræver en bredde målt med målebånd eller laser.")
                    .font(.footnote).foregroundStyle(Palette.secondary)
            }
        }
    }

    private func field(_ label: String, _ value: Binding<String>, prompt: String, next: String? = nil,
                       axis: Axis = .horizontal) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label).font(.subheadline.weight(.semibold))
            TextField(label, text: value, prompt: Text(prompt).foregroundStyle(Palette.secondary), axis: axis)
                .focused($focused, equals: label)
                .textInputAutocapitalization(label == "Mærkeplade" ? .never : .sentences)
                .autocorrectionDisabled(label == "Mærkeplade").submitLabel(next == nil ? .done : .next)
                .onSubmit { focused = next }
                .padding(.horizontal, 12).padding(.vertical, 9)
                .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                .background(Palette.search, in: RoundedRectangle(cornerRadius: 8))
                .overlay {
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(focused == label ? Palette.brown : Palette.secondary.opacity(0.5), lineWidth: focused == label ? 2 : 1)
                }
                .accessibilityLabel(label)
        }
    }

    private var invalidWidth: Bool {
        !width.isEmpty && (draft.width == nil || draft.widthState == .invalid)
    }

    private var valid: Bool {
        !draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !invalidWidth
    }

    private func commit() {
        guard valid else { return }
        var updated = draft
        if creating || draft.name != original.name {
            updated.name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if updated.kind.isEmpty && !original.kind.isEmpty { updated.kind = "Ukendt" }
        if updated.condition.isEmpty && !original.condition.isEmpty { updated.condition = "Ikke vurderet" }
        if updated.kind != original.kind { updated.typeSource = "Bekræftet af registrant" }
        if updated.colorOverride != original.colorOverride {
            updated.colorOverride = updated.colorOverride?.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if updated.surface != original.surface {
            updated.surface = .manual(updated.surface?.value ?? "")
        }
        do { try save(updated); dismiss() }
        catch { saveError = error.localizedDescription }
    }
}

extension FieldBook {
    func savePlate(_ answer: String, for job: PhotoJob, projectID: UUID) -> Bool {
        guard let id = job.photo.partID, !answer.isEmpty,
              case let .lines(lines) = photoResults[job.id]?.analysis else { return false }
        let suggestion = lines.map(\.text).joined(separator: "\n")
        return updateRoom(projectID, job.photo.roomID) { room in
            room.changeSource(id) {
                $0.plateAnswer = answer
                $0.plateConfirmationPhotoID = answer == suggestion ? job.photo.id : nil
            }
        }
    }
}

private extension View {
    func confirmingPlateChange(_ presented: Binding<Bool>, source: Part, replacement: String?,
                               save: @escaping () -> Void) -> some View {
        alert("Erstat mærkepladens svar · " + source.id + "?", isPresented: presented) {
            Button("Erstat svar", role: .destructive, action: save)
            Button("Annuller", role: .cancel) {}
        } message: {
            Text("Gemt svar\n" + (source.plateAnswer ?? "") + "\n\nNyt svar\n" + (replacement ?? "Intet svar"))
        }
    }
}

private struct NameplateResult: View {
    let job: PhotoJob
    let source: Part
    let owner: String?
    let open: () -> Void
    let save: (String) -> Bool
    @Environment(FieldBook.self) private var book
    @State private var draft = ""
    @State private var editing = false
    @State private var replacing = false
    @State private var replacingDraft = false

    var body: some View {
        LineRow(title: "Nærfoto", value: "Mærkeplade", bold: true, source: owner) { open() }
        if job.state == .done, case let .lines(lines) = book.photoResults[job.id]?.analysis {
            let text = lines.map(\.text).joined(separator: "\n")
            VStack(alignment: .leading, spacing: 6) {
                Text("Tekstforslag · Apple Vision").font(.caption).foregroundStyle(Palette.secondary)
                Text(text.isEmpty ? "Ingen tekst fundet" : text)
                ActionGroup {
                    if !text.isEmpty && !source.confirmsPlate(photoID: job.photo.id, lines: lines) {
                        Button("Brug tekstforslag") {
                            if source.plateAnswer != nil { replacing = true }
                            else { _ = save(text) }
                        }.frame(minHeight: 44)
                    }
                    Button(text.isEmpty ? "Skriv tekst" : "Ret tekstforslag") {
                        draft = text
                        editing = true
                    }.frame(minHeight: 44)
                }.foregroundStyle(Palette.brown)
            }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 8)
            .confirmingPlateChange($replacing, source: source, replacement: text) { _ = save(text) }
            .sheet(isPresented: $editing) { editor() }
            Divider()
        } else {
            PhotoJobState(job: job)
        }
    }

    private func editor() -> some View {
        let answer = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        func commit() {
            if save(answer) { editing = false }
        }
        return Page { EmptyView() } content: {
            ReviewHeading(title: "Mærkeplade · " + source.id).padding(.top, 12)
            ZoomPhoto(name: job.photo.assetPath, marks: []) { _ in }
                .frame(height: 190).accessibilityLabel("Nærfoto · " + source.id)
            Text("Dobbelttryk på fotoet for at zoome.").font(.footnote).foregroundStyle(Palette.secondary)
                .padding(.vertical, 8)
            Text("Tekst fra mærkepladen").font(.subheadline.weight(.semibold))
            TextField("Tekst fra mærkepladen", text: $draft, axis: .vertical)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .lineLimit(1...8).padding(12).background(Palette.search, in: RoundedRectangle(cornerRadius: 8))
                .accessibilityIdentifier("plate-draft")
            if let previous = source.plateAnswer {
                Text("Gemt svar · " + previous).font(.subheadline).foregroundStyle(Palette.secondary).padding(.top, 10)
            }
        } footer: {
            ActionGroup {
                ActionButton("Annuller", .outline) { editing = false }
                ActionButton("Gem") {
                    if source.plateAnswer != nil { replacingDraft = true }
                    else { commit() }
                }.disabled(answer.isEmpty || answer == source.plateAnswer)
            }
        }
        .confirmingPlateChange($replacingDraft, source: source, replacement: answer, save: commit)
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
    @State private var replacingPlate = false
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
                ActionButton(Part.unreadablePlateAnswer, .cameraOutline) {
                    if part.plateAnswer != nil { replacingPlate = true }
                    else { Task { await finish(unreadable: true) } }
                }
            }.disabled(saving).padding(.horizontal, 18).padding(.vertical, 12)
        }.foregroundStyle(.white).background(Palette.tray.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .confirmingPlateChange($replacingPlate, source: part, replacement: Part.unreadablePlateAnswer) {
            Task { await finish(unreadable: true) }
        }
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
    // Part cards already show this original. Only room views offer a route back into the catalogue.
    var openPart: ((String) -> Void)? = nil
    @State private var deletion: DeletionRequest?
    @State private var sheet: PhotoSheet?
    @State private var selected: PhotoPartLink?
    @State private var showMarks = true
    @Environment(FieldBook.self) private var book
    @Environment(\.dismiss) private var dismiss

    private enum PhotoSheet: String, Identifiable {
        case review, manual
        var id: String { rawValue }
    }

    var body: some View {
        let target = photo.reviewTarget
        let original = target.flatMap(book.original(for:))
        let room = target.flatMap { book.room($0.projectID, $0.roomID) }
        let links = original.flatMap { openPart == nil ? nil : room?.photoLinks(on: $0) } ?? []
        let marks = links.filter { $0.detection != nil }
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Button("Luk") { dismiss() }.frame(minWidth: 44, minHeight: 44)
                Text(photo.caption).font(.subheadline).multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                if let request = photo.deletion {
                    TrashButton(label: "Slet foto") { deletion = request }
                }
            }.padding(.horizontal, 14)
            ZoomPhoto(name: photo.name, marks: showMarks ? marks : []) { selected = $0 }
                .padding(.horizontal, 12).accessibilityLabel(photo.caption)
                .accessibilityIdentifier("photo-original")
            if !links.isEmpty {
                let parts = PhotoPartLink.distinctParts(links)
                ActionGroup {
                    Menu {
                        ForEach(parts) { item in
                            Button(item.title) { visit(item) }
                        }
                    } label: {
                        Label("Dele på fotoet (\(parts.count))", systemImage: "list.bullet")
                            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                    }.accessibilityIdentifier("photo-parts")
                    if !marks.isEmpty {
                        Button(showMarks ? "Skjul markeringer" : "Vis markeringer") {
                            showMarks.toggle()
                        }.frame(minHeight: 48)
                    }
                }.font(.subheadline.weight(.medium)).padding(.horizontal, 18)
            }
            if original != nil {
                ActionGroup {
                    ActionButton("Tilføj del", .cameraOutline, systemImage: "plus") { sheet = .manual }
                        .accessibilityLabel("Tilføj del på foto")
                    ActionButton("Find flere dele", .cameraOutline) { sheet = .review }
                }.padding(.horizontal, 18).padding(.vertical, 10)
            }
        }.foregroundStyle(.white).background(.black).preferredColorScheme(.dark)
        .confirmingDeletion($deletion) { dismiss() }
        .confirmationDialog(selected?.title ?? "", isPresented: Binding(
            get: { selected != nil }, set: { if !$0 { selected = nil } }
        ), titleVisibility: .visible, presenting: selected) { item in
            Button("Åbn delkort") { visit(item) }
            if let target {
                Button("Afvis forslag · " + item.id, role: .destructive) {
                    book.updateRoom(target.projectID, target.roomID) { $0.excludeSource(item.id, excluded: true) }
                }
            }
            Button("Annuller", role: .cancel) {}
        }
        .sheet(item: $sheet) { action in
            if let target, let room {
                switch action {
                case .manual: ManualPartSheet(pid: target.projectID, room: room, original: target)
                case .review: PhotoPartReviewSheet(target: target)
                }
            }
        }
    }

    private func visit(_ item: PhotoPartLink) {
        openPart?(item.id)
        dismiss()
    }
}

private struct ZoomPhoto: UIViewRepresentable {
    let name: String
    let marks: [PhotoPartLink]
    let select: (PhotoPartLink) -> Void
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
        let single = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.selectPart(_:)))
        single.require(toFail: tap)
        scroll.addGestureRecognizer(single)
        return scroll
    }
    func updateUIView(_ uiView: UIScrollView, context: Context) {
        context.coordinator.select = select
        context.coordinator.image.marks = marks
    }

    // Both drawing and hit testing use the unzoomed image view, including its letterboxing.
    final class MarkedImage: UIImageView {
        var marks: [PhotoPartLink] = [] { didSet { setNeedsLayout() } }
        var zoom: CGFloat = 1 { didSet { setNeedsLayout() } }
        private let dots = CAShapeLayer()
        private var targets: [(PhotoPartLink, CGRect)] = []

        override func layoutSubviews() {
            super.layoutSubviews()
            guard let image else { return }
            let frame = AVMakeRect(aspectRatio: image.size, insideRect: bounds)
            let transform = CGAffineTransform(translationX: frame.minX, y: frame.minY)
                .scaledBy(x: frame.width, y: frame.height)
            let path = CGMutablePath()
            targets = marks.compactMap { mark in
                guard let box = mark.detection?.detection.box.applying(transform), !box.isEmpty else { return nil }
                let radius = 8 / zoom
                path.addEllipse(in: CGRect(x: box.midX - radius, y: box.midY - radius,
                                           width: 2 * radius, height: 2 * radius))
                return (mark, box)
            }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            if dots.superlayer == nil {
                dots.fillColor = UIColor(red: 0.56, green: 0.28, blue: 0.09, alpha: 1).cgColor
                dots.strokeColor = UIColor.white.cgColor
                dots.shadowOpacity = 0.85
                dots.shadowOffset = .zero
                layer.addSublayer(dots)
            }
            dots.lineWidth = 2.5 / zoom
            dots.shadowRadius = 3 / zoom
            dots.path = path
            CATransaction.commit()
        }

        func part(at point: CGPoint) -> PhotoPartLink? {
            func distance(_ box: CGRect) -> CGFloat { hypot(point.x - box.midX, point.y - box.midY) }
            return targets.filter { $0.1.contains(point) || distance($0.1) <= 22 / zoom }
                .min { distance($0.1) < distance($1.1) }?.0
        }
    }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        let image = MarkedImage()
        var select: ((PhotoPartLink) -> Void)?
        func viewForZooming(in scrollView: UIScrollView) -> UIView? { image }
        func scrollViewDidZoom(_ scrollView: UIScrollView) { image.zoom = scrollView.zoomScale }
        @objc func selectPart(_ tap: UITapGestureRecognizer) {
            if let part = image.part(at: tap.location(in: image)) { select?(part) }
        }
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
        } else if job.state == .done {
            Label(book.photoResults[job.id]?.unreadable?.message ?? "Analysen er utilgængelig", systemImage: "exclamationmark.triangle")
                .font(.subheadline).foregroundStyle(Palette.brown).padding(.bottom, 8)
        } else {
            ProgressView("Afventer analyse").font(.footnote)
        }
    }
}
