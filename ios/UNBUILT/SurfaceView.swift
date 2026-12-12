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
    @State private var preview: CGImage?
    @State private var text = ""
    @State private var busy = false
    @State private var showDetails = false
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
    private var unreadable: UnreadableResult? {
        guard let choice, let crop else { return nil }
        return book.unreadableSurface(for: choice, crop: crop)
    }

    var body: some View {
        Page { SheetHeading(title: "Synlig overflade") } content: {
            VStack(alignment: .leading, spacing: 12) {
                if let choice {
                    if choices.count > 1 {
                        Picker("Foto", selection: Binding(get: { choice.id }, set: { choiceID = $0 })) {
                            ForEach(choices) { Text($0.label).tag($0.id) }
                        }.pickerStyle(.menu)
                    } else { Text(choice.label).font(.subheadline.weight(.medium)).foregroundStyle(Palette.secondary) }
                    if let image, let crop {
                        Text("Tryk på fotoet for at flytte rammen.").font(.subheadline)
                        let layout = image.width > image.height ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 16))
                        layout {
                            photoPicker(image, crop, choice).frame(maxHeight: 226)
                            if let preview {
                                VStack(spacing: 6) {
                                    Image(decorative: preview, scale: 1).resizable().scaledToFit()
                                        .clipShape(RoundedRectangle(cornerRadius: 6))
                                    Text("Valgt udsnit").font(.footnote.weight(.medium))
                                }.frame(maxWidth: 132)
                            }
                        }.frame(maxWidth: .infinity)
                        if let selectedResult {
                            suggestions(selectedResult)
                        } else if let unreadable {
                            Label(unreadable.message + " Vælg et andet udsnit, eller angiv overfladen selv.",
                                  systemImage: "exclamationmark.triangle").font(.subheadline).foregroundStyle(Palette.brown)
                        } else {
                            if results.contains(where: { $0.crop == crop }) {
                                Text("Der findes en tidligere analyse. Du kan undersøge udsnittet igen uden at ændre din angivelse.")
                                    .font(.footnote).foregroundStyle(Palette.secondary)
                            }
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
                if let error, error != unreadable?.message { Text(error).font(.footnote).foregroundStyle(Palette.brown) }
                Divider()
                HStack {
                    Text("Din angivelse").font(.headline)
                    Spacer()
                    Button("Angiv som ukendt") { save(.manual("")) }
                        .font(.subheadline.weight(.medium)).frame(minHeight: 44).foregroundStyle(Palette.brown)
                }
                if let decision = owner.surface {
                    Text([decision.value, decision.status].compactMap { $0 }.joined(separator: " · "))
                        .font(.footnote).foregroundStyle(Palette.secondary)
                }
                TextField("Synligt materiale", text: $text).textFieldStyle(.roundedBorder)
                    .accessibilityLabel("Synligt materiale")
            }.disabled(busy).padding(.vertical, 12)
        } footer: {
            let manual = SurfaceDecision.manual(text)
            ActionButton("Gem angivelse") {
                guard manual.value != nil else { return }
                save(manual)
            }.disabled(busy || manual.value == nil || manual.value == owner.surface?.value)
        }
        .presentationBackground(Palette.paper)
        .onChange(of: choice?.id, initial: true) { _, _ in load() }
    }

    private func suggestions(_ result: SurfaceEvidence) -> some View {
        let small = result.materials.filter { $0.coverage < 0.01 && result.decision(for: $0) != owner.surface }
        return VStack(alignment: .leading, spacing: 6) {
            Text("Billedforslag").font(.headline)
            Text("Procenten viser andelen af udsnittet. Selv ved 100 % kan forslaget være forkert.")
                .font(.subheadline).foregroundStyle(Palette.secondary)
            ForEach(result.materials.filter { !small.contains($0) }, id: \.taxonomyID) { material in
                option(material, in: result)
            }
            DisclosureGroup(isExpanded: $showDetails) {
                ForEach(small, id: \.taxonomyID) { material in
                    option(material, in: result)
                }
                Text(result.revision + " · " + result.crop.description)
                    .frame(maxWidth: .infinity, alignment: .leading).font(.caption).foregroundStyle(Palette.secondary)
            } label: {
                Text(small.isEmpty ? "Om analysen" : "Flere forslag og detaljer")
                    .font(.subheadline.weight(.medium)).foregroundStyle(Palette.brown).frame(minHeight: 44)
            }.tint(Palette.brown)
        }
    }

    private func option(_ material: SurfaceMaterial, in result: SurfaceEvidence) -> some View {
        let decision = result.decision(for: material)
        let confirmed = decision == owner.surface
        return HStack(spacing: 10) {
            Text(material.name).fontWeight(.medium)
            Spacer(minLength: 0)
            Text(material.percent).font(.subheadline.monospacedDigit()).foregroundStyle(Palette.secondary)
            Button {
                save(decision)
            } label: {
                Text(confirmed ? "Bekræftet" : "Bekræft")
                    .foregroundStyle(Palette.brown).font(.subheadline.weight(.semibold))
                    .frame(minHeight: 44).contentShape(Rectangle())
            }
            .disabled(confirmed)
            .accessibilityLabel((confirmed ? "Bekræftet " : "Bekræft ") + material.name.lowercased())
            .accessibilityIdentifier("surface-option-\(material.taxonomyID)")
        }
    }

    private func photoPicker(_ image: CGImage, _ crop: SurfaceCrop, _ choice: SurfacePhoto) -> some View {
        Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fit)
            .overlay {
                GeometryReader { proxy in
                    let scale = proxy.size.width / CGFloat(image.width)
                    Path { path in
                        path.addRect(CGRect(origin: .zero, size: proxy.size))
                        path.addRect(crop.rect.applying(CGAffineTransform(scaleX: scale, y: scale)))
                    }.fill(.black.opacity(0.35), style: FillStyle(eoFill: true))
                    if let box = choice.box {
                        Rectangle().stroke(.white.opacity(0.9), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                            .frame(width: box.width * proxy.size.width, height: box.height * proxy.size.height)
                            .position(x: box.midX * proxy.size.width, y: box.midY * proxy.size.height)
                    }
                    Rectangle().strokeBorder(.black, lineWidth: 4).overlay { Rectangle().strokeBorder(.white, lineWidth: 2) }
                        .frame(width: CGFloat(crop.side) * scale, height: CGFloat(crop.side) * scale)
                        .position(x: crop.rect.midX * scale, y: crop.rect.midY * scale)
                    Color.clear.contentShape(Rectangle()).onTapGesture { location in
                        let point = CGPoint(x: location.x / proxy.size.width, y: location.y / proxy.size.height)
                        select(SurfaceCrop.select(in: image, box: choice.box, at: point), in: image)
                    }
                }
            }.clipShape(RoundedRectangle(cornerRadius: 6))
            .accessibilityLabel("Foto med valgt udsnit")
    }

    private func select(_ selection: SurfaceCrop?, in frame: CGImage) {
        crop = selection
        showDetails = false
        preview = nil
        error = nil
        guard let selection else {
            error = "Udsnittet er for lille. Du kan selv angive overfladen."
            return
        }
        do { preview = try SurfaceModel.sample(frame, crop: selection).makeImage() }
        catch { self.error = error.localizedDescription }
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
            select(previous?.crop ?? SurfaceCrop.select(in: frame, box: choice.box), in: frame)
        } catch { self.error = error.localizedDescription }
    }

    private func save(_ decision: SurfaceDecision) {
        if book.updateRoom(pid, room.id, { $0.changeSource(owner.id) { $0.surface = decision } }) { dismiss() }
        else { error = book.storageError ?? "Overfladen kunne ikke gemmes." }
    }
}
