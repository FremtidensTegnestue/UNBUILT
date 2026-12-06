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
    @AppStorage(MiragePreview.preference) private var mirageEnabled = false
    @State private var ready = false
    @State private var checking = false
    @State private var error: String?
    var body: some View {
        Page {
            SheetHeading(title: "Offlineklargøring")
        } content: {
            Divider().padding(.top, 18)
            VStack(alignment: .leading, spacing: 10) {
                Text("Billedforslag").font(.headline)
                Text("YOLOE markerer bygningsdele og inventar i søgeren. Når du gemmer et rumfoto, søger YOLOv8 også efter dele, for eksempel dørgreb og lyskontakter. Apple Vision læser mærkeplader, og DMS46 foreslår overflader i et valgt fotoudsnit. Analysen kører på telefonen.")
                if let error { Text(error).font(.footnote) }
            }.padding(.vertical, 14)
            Divider()
            Toggle("Mirage i søgeren (forsøg)", isOn: $mirageEnabled)
                .frame(minHeight: 44)
                .accessibilityHint("Viser ekstra billedforslag, når du holder kameraet stille.")
        } footer: {
            if ready {
                Label("Billedpakken er klar", systemImage: "checkmark").font(.headline).frame(minHeight: 52)
            } else if checking {
                ProgressView("Kontrollerer billedmodellen …")
            } else {
                ActionButton("Kontrollér billedmodel") { Task { await check() } }
            }
        }
        .task { await check() }
        .presentationBackground(Palette.paper).presentationCornerRadius(16)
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
