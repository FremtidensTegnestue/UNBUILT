import SwiftUI

private enum ProjectSheet: String, Identifiable {
    case name, offline, about, delivery
    var id: String { rawValue }
}

struct ProjectsView: View {
    @Environment(FieldBook.self) private var book
    @Environment(Navigation.self) private var navigation
    @State private var sheet: ProjectSheet?
    var body: some View {
        Page {
            BackBar("Forside")
        } content: {
            PageTitle(title: "Projekter")
            if book.projects.isEmpty {
                Text("Ingen projekter").foregroundStyle(Palette.secondary).padding(.vertical, 16)
            }
            ForEach(book.projects) { project in
                LineRow(title: project.name, bold: true, height: 58) { navigation.push(.project(project.id)) }
            }
            Divider().padding(.top, 34)
            LineRow(title: "Offlineklargøring", height: 49) { sheet = .offline }
            LineRow(title: "Om", height: 49) { sheet = .about }
        } footer: {
            ActionButton("Opret projekt") { sheet = .name }
        }.sheet(item: $sheet) { sheet in
            switch sheet {
            case .name:
                NameSheet(title: "Projektnavn", name: "") { name in
                    if let id = book.addProject(name) { navigation.push(.project(id)) }
                }
            case .offline: OfflineView()
            case .about: AboutView()
            case .delivery: EmptyView()
            }
        }
    }
}

struct ProjectView: View {
    let project: Project
    @Environment(FieldBook.self) private var book
    @Environment(Navigation.self) private var navigation
    @State private var sheet: ProjectSheet?
    @State private var deletion: DeletionRequest?
    private var current: Room? { project.rooms.last(where: \.ongoing) }
    var body: some View {
        Page {
            BackBar {
                MoreMenu {
                    Button("Omdøb projekt") { sheet = .name }
                    Button("Del projektoversigt") { sheet = .delivery }
                    Button("Slet projekt", systemImage: "trash", role: .destructive) { deletion = .project(project) }
                }
            }
        } content: {
            Button { sheet = .name } label: { PageTitle(title: project.name) }
                .accessibilityHint("Rediger projektnavn")
            Button { navigation.push(.search(project.id)) } label: {
                HStack(spacing: 12) {
                    Image(systemName: "magnifyingglass")
                    Text("Søg i dele")
                    Spacer()
                }.foregroundStyle(Palette.secondary).padding(.horizontal, 12).frame(minHeight: 44)
                    .background(Palette.search, in: RoundedRectangle(cornerRadius: 9))
            }.padding(.top, 4).padding(.bottom, 26)
            Divider()
            if project.rooms.isEmpty {
                Text("Ingen rum").foregroundStyle(Palette.secondary).padding(.vertical, 16)
            }
            ForEach(project.rooms) { room in
                LineRow(title: room.name, value: room.ongoing ? "Registrering i gang" : "Til gennemgang", bold: true, height: 61) {
                    navigation.push(room.ongoing ? .scan(project.id, room.id) : .review(project.id, room.id))
                }.contextMenu {
                    Button("Gennemgå rum") { navigation.push(.review(project.id, room.id)) }
                    Button("Åbn scanning") { resume(room) }
                }
            }
        } footer: {
            if let current { ActionButton("Genoptag rum") { resume(current) } }
            ActionButton("Start rum", current == nil ? .primary : .outline) {
                if let id = book.startRoom(project.id) {
                    navigation.openNewRoom(projectID: project.id, roomID: id, startScanner: RoomScannerSheet.canOpen)
                }
            }
            ActionButton("Nyt rum med foto", .outline) {
                if navigation.path.last == .project(project.id), let id = book.startRoom(project.id) {
                    navigation.openNewRoomWithPhoto(projectID: project.id, roomID: id,
                                                    canOpenCamera: PhotoAcquisition.canOpenCamera())
                }
            }
        }
        .confirmingDeletion($deletion)
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .name:
                NameSheet(title: "Projektnavn", name: project.name) { name in book.updateProject(project.id) { $0.name = name } }
            case .delivery: DeliveryView(project: project, roomID: nil)
            default: EmptyView()
            }
        }
    }
    private func resume(_ room: Room) {
        book.updateRoom(project.id, room.id) { $0.ongoing = true }
        navigation.push(.scan(project.id, room.id))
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
