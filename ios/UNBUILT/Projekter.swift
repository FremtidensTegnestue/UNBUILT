import SwiftUI

private enum ProjectSheet: String, Identifiable {
    case name, delivery
    var id: String { rawValue }
}

struct ProjectView: View {
    let project: Project
    @Environment(FieldBook.self) private var book
    @Environment(Navigation.self) private var navigation
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var size
    @State private var sheet: ProjectSheet?
    @State private var deletion: DeletionRequest?
    @State private var cameraAvailable = PhotoAcquisition.canOpenCamera()
    @State private var scanAvailable = RoomScannerSheet.canOpen

    var body: some View {
        Page {
            BackBar("Projekter") {
                MoreMenu {
                    Button("Omdøb projekt") { sheet = .name }
                    Button("Del projektoversigt") { sheet = .delivery }
                    Button("Slet projekt", systemImage: "trash", role: .destructive) { deletion = .project(project) }
                }
            }
        } content: {
            if project.isExample == true {
                Text("Eksempelprojekt").font(.subheadline.weight(.semibold))
                    .foregroundStyle(Palette.brown).padding(.top, 12)
            }
            Button { sheet = .name } label: {
                Text(project.name)
                    .font(.custom("Georgia", size: 36, relativeTo: .largeTitle))
                    .multilineTextAlignment(.leading).accessibilityAddTraits(.isHeader)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .padding(.top, 6).padding(.bottom, 16)
            }.accessibilityHint("Rediger projektnavn")
            Button { navigation.push(.search(project.id)) } label: {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").accessibilityHidden(true)
                    Text("Søg i dele")
                    Spacer()
                }.foregroundStyle(Palette.secondary).padding(.horizontal, 12).frame(minHeight: 46)
                    .background(Palette.search, in: RoundedRectangle(cornerRadius: 9))
            }.padding(.bottom, 24)
            if project.rooms.isEmpty {
                Text("Ingen rum").font(.title3.weight(.semibold)).padding(.bottom, 6)
                Text("Opret et rum for at tilføje fotos eller registrere dele manuelt.")
                    .foregroundStyle(Palette.secondary)
            } else {
                LazyVStack(spacing: 0) {
                    Divider()
                    ForEach(project.rooms) { room in
                        RoomRow(pid: project.id, room: room)
                        Divider()
                    }
                }
            }
            if size.isAccessibilitySize { otherStarts }
        } footer: {
            if !size.isAccessibilitySize { otherStarts }
            ActionButton("Nyt rum", systemImage: cameraAvailable ? "camera" : "plus") {
                startRoom(photo: cameraAvailable)
            }
            .accessibilityHint(cameraAvailable ? "Åbner kameraet i det nye rum" : "Åbner rummet til manuel registrering eller import af fotos")
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                cameraAvailable = PhotoAcquisition.canOpenCamera()
                scanAvailable = RoomScannerSheet.canOpen
            }
        }
        .confirmingDeletion($deletion)
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .name:
                NameSheet(title: "Projektnavn", name: project.name) { name in book.updateProject(project.id) { $0.name = name } }
            case .delivery: DeliveryView(project: project, roomID: nil)
            }
        }
    }

    @ViewBuilder private var otherStarts: some View {
        if cameraAvailable || scanAvailable {
            ActionGroup {
                if cameraAvailable {
                    Button { startRoom() } label: {
                        Label("Uden kamera", systemImage: "square.and.pencil")
                            .frame(maxWidth: .infinity, minHeight: 48).contentShape(Rectangle())
                    }.accessibilityHint("Opret et rum til manuel registrering eller import af fotos")
                }
                if scanAvailable {
                    Button { startRoom(scan: true) } label: {
                        Label("Scan med LiDAR", systemImage: "viewfinder")
                            .frame(maxWidth: .infinity, minHeight: 48).contentShape(Rectangle())
                    }.accessibilityHint("Opret et rum og start scanning")
                }
            }
            .font(.subheadline.weight(.semibold)).foregroundStyle(Palette.brown)
        }
    }

    private func startRoom(photo: Bool = false, scan: Bool = false) {
        guard navigation.path.last == .project(project.id), let id = book.startRoom(project.id) else { return }
        if photo {
            navigation.openNewRoomWithPhoto(projectID: project.id, roomID: id, canOpenCamera: PhotoAcquisition.canOpenCamera())
        } else {
            navigation.openNewRoom(projectID: project.id, roomID: id, startScanner: scan && RoomScannerSheet.canOpen)
        }
    }
}

private struct RoomRow: View {
    let pid: UUID
    let room: Room
    @Environment(FieldBook.self) private var book
    @Environment(Navigation.self) private var navigation
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        let photo = book.coverPhoto(for: room)
        VStack(alignment: .leading, spacing: 0) {
            Button {
                navigation.push(room.ongoing ? .scan(pid, room.id) : .review(pid, room.id))
            } label: {
                let layout = size.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
                    : AnyLayout(HStackLayout(spacing: 14))
                layout {
                    if let photo {
                        FieldPhoto(name: photo).frame(width: 104, height: 96)
                    } else if !size.isAccessibilitySize {
                        Image(systemName: "door.left.hand.open").font(.title)
                            .foregroundStyle(Palette.secondary).frame(width: 104, height: 96)
                            .background(Palette.search, in: RoundedRectangle(cornerRadius: 5))
                            .accessibilityHidden(true)
                    }
                    VStack(alignment: .leading, spacing: 5) {
                        Text(room.name).font(.title3.weight(.semibold))
                        Text(room.ongoing ? "I gang" : "Til gennemgang")
                            .font(.subheadline.weight(.medium)).foregroundStyle(Palette.brown)
                        if room.parts.isEmpty {
                            Text("Ingen dele endnu").font(.subheadline).foregroundStyle(Palette.secondary)
                        } else {
                            let status = book.documentation(for: room)
                            Text("\(status.documentedCount) af \(status.totalCount) dokumenteret")
                                .font(.subheadline.monospacedDigit()).foregroundStyle(Palette.secondary)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    if !size.isAccessibilitySize { Chevron() }
                }
                .multilineTextAlignment(.leading).contentShape(Rectangle())
            }
            .accessibilityHint(room.ongoing ? "Fortsæt registrering" : "Gennemgå rum")
            .contextMenu {
                Button("Gennemgå rum", action: review)
                Button("Åbn scanning") {
                    if room.ongoing || book.updateRoom(pid, room.id, { $0.ongoing = true }) {
                        navigation.push(.scan(pid, room.id))
                    }
                }
            }
            if room.ongoing {
                Button(action: review) {
                    Text("Gennemgå rum").font(.subheadline.weight(.semibold))
                        .foregroundStyle(Palette.brown).frame(minHeight: 44)
                }
                .accessibilityHint(room.name)
                .padding(.leading, size.isAccessibilitySize ? 0 : 118)
            }
        }
        .padding(.top, 16).padding(.bottom, room.ongoing ? 6 : 16)
    }

    private func review() {
        if !room.ongoing || book.updateRoom(pid, room.id, { $0.ongoing = false }) {
            navigation.push(.review(pid, room.id))
        }
    }
}

struct OfflineView: View {
    @AppStorage(LivePartPreferences.yoloEKey, store: LivePartPreferences.store) private var yoloEEnabled = true
    @AppStorage(LivePartPreferences.yoloV8Key, store: LivePartPreferences.store) private var yoloV8Enabled = true
    @AppStorage(MiragePreview.preference, store: LivePartPreferences.store) private var mirageEnabled = false
    @AppStorage(LivePartPreferences.typesKey, store: LivePartPreferences.store) private var typeSelection: String?
    @State private var choosingTypes = false
    @State private var ready = false
    @State private var checking = false
    @State private var error: String?

    private var typeSummary: String {
        guard let labels = LivePartPreferences.selectedLabels(typeSelection) else { return "Alle typer" }
        if labels.isEmpty { return "Ingen typer valgt" }
        if labels.count == 1, let label = labels.first, let name = BuildingPartCatalogue.shared?.names[label] { return name }
        return "\(labels.count) typer"
    }

    var body: some View {
        Page {
            SheetHeading(title: "Offlineklargøring")
        } content: {
            Divider().padding(.top, 18)
            Text("Modeller i søgeren").font(.headline).accessibilityAddTraits(.isHeader).padding(.top, 14)
            Text("Valgene gælder fotokameraet og rumscanneren.")
                .font(.subheadline).foregroundStyle(Palette.secondary).padding(.vertical, 6)
            modelToggle("Hurtige masker · YOLOE", isOn: $yoloEEnabled,
                        explanation: "Markerer hurtigt omridset af fx radiatorer og døre.",
                        identifier: "live-model-yoloe")
            modelToggle("Ekstra fund · YOLOv8", isOn: $yoloV8Enabled,
                        explanation: "Finder detaljer som dørhåndtag og lyskontakter, når du holder kameraet roligt.",
                        identifier: "live-model-yolov8")
            modelToggle("Mirage", isOn: $mirageEnabled,
                        explanation: "Kan give et ekstra bud på en del i billedet, fx et vindue. Hold kameraet stille et øjeblik.",
                        identifier: "live-model-mirage")
            if !yoloEEnabled && !yoloV8Enabled && !mirageEnabled {
                Text("Ingen modeller valgt").font(.subheadline).foregroundStyle(Palette.secondary).padding(.bottom, 8)
            }
            Divider()
            LineRow(title: "Markér typer", value: typeSummary, height: 49) { choosingTypes = true }
                .accessibilityIdentifier("live-mark-types")
            Text("På telefonen analyserer appen gemte rumfotos, læser mærkeplader og foreslår overflader i valgte fotoudsnit.")
                .font(.subheadline).foregroundStyle(Palette.secondary).padding(.top, 14)
            if let error { Text(error).font(.footnote).padding(.top, 8) }
        } footer: {
            if ready {
                Label("Billedpakken er klar", systemImage: "checkmark").font(.headline).frame(minHeight: 52)
            } else if checking {
                ProgressView("Kontrollerer billedmodellen …")
            } else {
                ActionButton("Kontrollér billedmodel") { Task { await check() } }
            }
        }
        .sheet(isPresented: $choosingTypes) { LiveTypePicker(selection: $typeSelection) }
        .task { await check() }
        .presentationBackground(Palette.paper).presentationCornerRadius(16)
    }

    private func modelToggle(_ title: LocalizedStringKey, isOn: Binding<Bool>,
                             explanation: LocalizedStringKey, identifier: String) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                Text(explanation)
                    .font(.subheadline)
                    .foregroundStyle(Palette.secondary)
                    .accessibilityHidden(true)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 8)
        }
        .frame(minHeight: 44)
        .accessibilityLabel(Text(title))
        .accessibilityHint(Text(explanation))
        .accessibilityIdentifier(identifier)
    }

    private func check() async {
        checking = true
        defer { checking = false }
        do {
            try await PhotoAnalysis.shared.checkAvailability()
            ready = true
        } catch { self.error = error.localizedDescription }
    }
}

private struct LiveTypePicker: View {
    @Binding var selection: String?
    @State private var query = ""
    @FocusState private var searching: Bool

    private var mode: Binding<Bool> {
        Binding(get: { selection == nil }, set: { all in
            selection = all ? nil : ""
            query = ""
            searching = false
        })
    }

    var body: some View {
        let selected = LivePartPreferences.selectedLabels(selection)
        Page {
            SheetHeading(title: "Markér typer")
        } content: {
            Picker("Typer i søgeren", selection: mode) {
                Text("Alle typer").tag(true)
                Text("Vælg typer").tag(false)
            }.pickerStyle(.segmented).padding(.vertical, 10)
            if let selected {
                Text(selected.isEmpty ? "Ingen typer valgt" : "\(selected.count) valgt")
                    .font(.subheadline).foregroundStyle(Palette.secondary).padding(.vertical, 8)
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Palette.secondary).accessibilityHidden(true)
                    TextField("Søg efter type", text: $query).focused($searching)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.search)
                        .onSubmit { searching = false }
                    if !query.isEmpty {
                        Button { query = "" } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(Palette.secondary)
                        }.accessibilityLabel("Ryd søgning").frame(minWidth: 44, minHeight: 44)
                    }
                }.padding(.horizontal, 12).frame(minHeight: 44)
                    .background(Palette.search, in: RoundedRectangle(cornerRadius: 9))
                    .padding(.bottom, 12)
                let types = (BuildingPartCatalogue.shared?.names ?? [:])
                    .filter { query.isEmpty || $0.value.localizedStandardContains(query) }
                    .sorted { $0.value.localizedStandardCompare($1.value) == .orderedAscending }
                if types.isEmpty {
                    Text("Ingen typer fundet").foregroundStyle(Palette.secondary).padding(.vertical, 12)
                }
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(types, id: \.key) { type in
                        let isSelected = selected.contains(type.key)
                        Button {
                            var updated = selected
                            if isSelected { updated.remove(type.key) } else { updated.insert(type.key) }
                            selection = updated.sorted().joined(separator: "\n")
                        } label: {
                            HStack {
                                Text(type.value)
                                Spacer()
                                if isSelected { Image(systemName: "checkmark").foregroundStyle(Palette.brown).accessibilityHidden(true) }
                            }.frame(minHeight: 44).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                            .accessibilityIdentifier("live-mark-type-" + type.key)
                            .accessibilityAddTraits(isSelected ? .isSelected : [])
                        Divider()
                    }
                }
            }
        } footer: { EmptyView() }
        .presentationBackground(Palette.paper).presentationCornerRadius(16)
    }
}

struct AboutView: View {
    @ScaledMetric(relativeTo: .largeTitle) private var wordmarkSize: CGFloat = 40
    var body: some View {
        Page {
            SheetHeading(title: "Om")
        } content: {
            VStack(alignment: .leading, spacing: 0) {
                Text("UNBUILT").font(.system(size: wordmarkSize, weight: .black))
                Text("by Fremtidens Tegnestue").font(.title2).foregroundStyle(Palette.secondary)
            }.padding(.top, 14).padding(.bottom, 34)
            Divider()
            Link(destination: URL(string: "https://fremtidenstegnestue.dk")!) {
                HStack { Text("fremtidenstegnestue.dk").underline().foregroundStyle(Palette.brown); Spacer(); Chevron() }
                    .frame(minHeight: 54)
            }
            Divider()
        } footer: { EmptyView() }
        .presentationBackground(Palette.paper).presentationCornerRadius(16)
    }
}
