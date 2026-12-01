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
    private var current: Room? { project.rooms.last(where: \.ongoing) }
    var body: some View {
        Page {
            BackBar {
                MoreMenu {
                    Button("Omdøb projekt") { sheet = .name }
                    Button("Del projektoversigt") { sheet = .delivery }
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
            ForEach(project.rooms) { room in
                LineRow(title: room.name, value: room.ongoing ? "Registrering i gang" : "Gennemgået", bold: true, height: 61) {
                    navigation.push(room.ongoing ? .scan(project.id, room.id) : .review(project.id, room.id))
                }.contextMenu {
                    Button("Gennemgå rum") { navigation.push(.review(project.id, room.id)) }
                    Button("Åbn scanning") { resume(room) }
                }
            }
        } footer: {
            if let current { ActionButton("Genoptag rum") { resume(current) } }
            ActionButton("Start rum", current == nil ? .primary : .outline) {
                if let id = book.startRoom(project.id) { navigation.push(.scan(project.id, id)) }
            }
        }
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
    @Environment(FieldBook.self) private var book
    @State private var details: String?
    @State private var preparing = false
    var body: some View {
        Page {
            SheetHeading(title: "Offlineklargøring")
        } content: {
            Divider().padding(.top, 18)
            LineRow(title: "Dansk tale", value: "Klar på telefonen", bold: true) {
                details = "Dansk tale er vist som klar i prøveprojektet. Du kan skrive noter med tastaturet."
            }
            LineRow(title: "Billedforslag", value: book.imagePackReady ? "Klar på telefonen" : "Mangler", bold: true) {
                details = "Eksempelpakken viser lokale billedforslag fra Musiklokale."
            }
        } footer: {
            if book.imagePackReady {
                Label("Billedpakken er klar", systemImage: "checkmark").font(.headline).frame(minHeight: 52)
            } else {
                ActionButton(preparing ? "Klargør billedpakke …" : "Hent billedpakke") { preparing = true }
                    .disabled(preparing)
            }
        }
        .task(id: preparing) {
            guard preparing else { return }
            do {
                try await Task.sleep(for: .milliseconds(650))
                book.setImagePackReady(true)
                preparing = false
            } catch { }
        }
        .alert("Offlineklargøring", isPresented: Binding(get: { details != nil }, set: { if !$0 { details = nil } })) {
            Button("Luk", role: .cancel) {}
        } message: { Text(details ?? "") }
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
