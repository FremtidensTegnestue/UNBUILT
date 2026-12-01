import SwiftUI

struct SurfaceSheet: View {
    let pid: UUID
    let room: Room
    let part: Part
    @Environment(FieldBook.self) private var book
    @Environment(\.dismiss) private var dismiss
    @State private var choiceID: String?
    @State private var image: CGImage?
    @State private var crop: SurfaceCrop?
    @State private var text = ""
    @State private var busy = false
    @State private var error: String?
    private var sources: [Part] { room.canonicalID(for: part.id) == part.id ? room.sources(for: part.id) : [part] }
    private var choices: [SurfacePhoto] { book.surfacePhotos(room: room, sources: sources) }
    private var choice: SurfacePhoto? {
        let options = choices
        if let choiceID { return options.first { $0.id == choiceID } }
        let evidence = book.surfaceEvidence(roomID: room.id, sources: sources)
        let confirmed = Set(sources.compactMap { $0.surface?.jobID })
        if let previous = evidence.first(where: { confirmed.contains($0.id) }) ?? evidence.first,
           let saved = options.first(where: { $0.photo.id == previous.photoID && $0.sourceID == previous.sourceID }) {
            return saved
        }
        return options.first
    }
    private var owner: Part { sources.first { $0.id == choice?.sourceID } ?? part }
    private var results: [SurfaceEvidence] {
        book.surfaceEvidence(roomID: room.id, sources: [owner]).filter { $0.photoID == choice?.photo.id }
    }
    private var selectedResult: SurfaceEvidence? { results.first { $0.crop == crop && $0.revision == SurfaceModel.task.revision } }

    var body: some View {
        Page { SheetHeading(title: "Synlig overflade") } content: {
            VStack(alignment: .leading, spacing: 12) {
                if let choice {
                    if choices.count > 1 {
                        Picker("Foto", selection: Binding(get: { choice.id }, set: { choiceID = $0 })) {
                            ForEach(choices) { Text($0.label).tag($0.id) }
                        }.pickerStyle(.menu)
                    } else { Text(choice.label).font(.subheadline) }
                    if let image, let crop {
                        Text("Tryk på overfladen for at placere udsnittet.").font(.footnote)
                        photoPicker(image, crop, choice).frame(maxHeight: 330)
                        if let selectedResult {
                            Text("Billedforslag · DMS46").font(.headline)
                            Text(selectedResult.description)
                            if let first = selectedResult.materials.first {
                                Button("Bekræft " + first.name.lowercased()) {
                                    save(SurfaceDecision(value: first.name, jobID: selectedResult.id))
                                }.buttonStyle(.bordered)
                            }
                            Text(selectedResult.revision + " · " + crop.description)
                                .font(.caption).foregroundStyle(Palette.secondary)
                        } else {
                            ActionButton(busy ? "Undersøger udsnit …" : "Analysér udsnit") {
                                busy = true
                                error = nil
                                Task {
                                    defer { busy = false }
                                    do { _ = try await book.examine(choice, crop: crop) }
                                    catch { self.error = error.localizedDescription }
                                }
                            }
                        }
                    }
                } else {
                    Text("Der er intet foto til denne del. Du kan selv angive overfladen.").font(.subheadline)
                }
                if let error { Text(error).font(.footnote).foregroundStyle(Palette.brown) }
                Divider()
                Text("Registrantens angivelse").font(.headline)
                if let decision = owner.surface { Text(decision.status).font(.footnote) }
                TextField("Synligt materiale", text: $text).textFieldStyle(.roundedBorder)
                    .accessibilityLabel("Synligt materiale")
                Button("Angiv som ukendt") { save(.manual("")) }.frame(minHeight: 44)
            }.disabled(busy).padding(.vertical, 12)
        } footer: {
            ActionButton("Gem angivelse") {
                if let existing = owner.surface, existing.value == text {
                    save(existing)
                } else {
                    save(.manual(text))
                }
            }.disabled(busy)
        }
        .presentationBackground(Palette.paper)
        .onChange(of: choice?.id, initial: true) { _, _ in load() }
    }

    private func photoPicker(_ image: CGImage, _ crop: SurfaceCrop, _ choice: SurfacePhoto) -> some View {
        Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fit)
            .overlay {
                GeometryReader { proxy in
                    let scale = proxy.size.width / CGFloat(image.width)
                    if let box = choice.box {
                        Rectangle().stroke(.white.opacity(0.9), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                            .frame(width: box.width * proxy.size.width, height: box.height * proxy.size.height)
                            .position(x: box.midX * proxy.size.width, y: box.midY * proxy.size.height)
                    }
                    Rectangle().strokeBorder(.black, lineWidth: 4).overlay { Rectangle().strokeBorder(.white, lineWidth: 2) }
                        .frame(width: CGFloat(crop.side) * scale, height: CGFloat(crop.side) * scale)
                        .position(x: crop.rect.midX * scale, y: crop.rect.midY * scale)
                    Color.clear.contentShape(Rectangle()).onTapGesture { location in
                        self.crop = SurfaceCrop.select(in: image, box: choice.box,
                                                       at: CGPoint(x: location.x / proxy.size.width, y: location.y / proxy.size.height))
                        error = nil
                    }
                }
            }.accessibilityLabel("Foto med valgt udsnit")
    }

    private func load() {
        image = nil
        crop = nil
        error = nil
        text = owner.surface?.value ?? ""
        guard let choice else { return }
        do {
            let frame = try OriginalImage.thumbnail(choice.url, maxSize: SurfaceCrop.maxDimension)
            image = frame
            let previous = results.first { $0.id == owner.surface?.jobID } ?? results.first
            crop = previous?.crop ?? SurfaceCrop.select(in: frame, box: choice.box)
            if crop == nil { error = "Udsnittet er for lille. Du kan selv angive overfladen." }
        } catch { self.error = error.localizedDescription }
    }

    private func save(_ decision: SurfaceDecision) {
        if book.updateRoom(pid, room.id, { $0.changeSource(owner.id) { $0.surface = decision } }) { dismiss() }
        else { error = book.storageError ?? "Overfladen kunne ikke gemmes." }
    }
}
