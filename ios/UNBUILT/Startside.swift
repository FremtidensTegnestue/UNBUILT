import SwiftUI

private enum StartSheet: String, Identifiable {
    case name, offline, about
    var id: String { rawValue }
}

struct Startside: View {
    @Environment(FieldBook.self) private var book
    @Environment(Navigation.self) private var navigation
    @ScaledMetric(relativeTo: .largeTitle) private var wordmarkSize = 46.0
    @State private var sheet: StartSheet?

    var body: some View {
        let own = book.projects.filter { $0.isExample != true }
        let examples = book.projects.filter { $0.isExample == true }
        Page {
            EmptyView()
        } content: {
            masthead
            if let visit = book.lastOngoingRoom {
                resumeButton(project: visit.project, room: visit.room)
            } else if own.isEmpty {
                FieldPhoto(name: "skolestue")
                    .aspectRatio(1.65, contentMode: .fit)
            }

            Text("Projekter")
                .font(.title2.bold()).accessibilityAddTraits(.isHeader)
                .padding(.top, 24).padding(.bottom, 8)
            if own.isEmpty {
                Text("Opret dit første projekt, og registrér bygningsdele til genbrug rum for rum.")
                    .foregroundStyle(Palette.secondary)
            } else {
                projectList(own)
            }
            if !examples.isEmpty {
                Text("Eksempler")
                    .font(.headline).foregroundStyle(Palette.brown).accessibilityAddTraits(.isHeader)
                    .padding(.top, 28).padding(.bottom, 8)
                projectList(examples)
            }
        } footer: {
            ActionButton("Opret projekt", systemImage: "plus") { sheet = .name }
                .padding(.top, 8)
        }
        .sheet(item: $sheet) { item in
            switch item {
            case .name:
                NameSheet(title: "Projektnavn", name: "") { name in
                    if let id = book.addProject(name) { navigation.push(.project(id)) }
                }
            case .offline: OfflineView()
            case .about: AboutView()
            }
        }
    }

    private var masthead: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 0) {
                Text("UNBUILT")
                    .font(.system(size: wordmarkSize, weight: .black))
                    .tracking(-wordmarkSize * 0.035).lineLimit(1).minimumScaleFactor(0.35)
                    .accessibilityAddTraits(.isHeader)
                Text("by Fremtidens Tegnestue")
                    .font(.subheadline.weight(.medium)).foregroundStyle(Palette.brown)
            }
            Spacer(minLength: 4)
            Menu {
                Button("Offlineklargøring", systemImage: "slider.horizontal.3") { sheet = .offline }
                Button("Om", systemImage: "info.circle") { sheet = .about }
            } label: {
                Image(systemName: "gearshape").font(.title2)
                    .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("Indstillinger")
        }
        .padding(.top, 10).padding(.bottom, 22)
    }

    private func resumeButton(project: Project, room: Room) -> some View {
        Button {
            navigation.path = [.project(project.id), .scan(project.id, room.id)]
        } label: {
            VStack(alignment: .leading, spacing: 14) {
                if let name = book.coverPhoto(for: room) {
                    FieldPhoto(name: name).aspectRatio(2, contentMode: .fit)
                }
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Fortsæt i \(room.name)").font(.title2.bold()).foregroundStyle(Palette.brown)
                        Text(project.isExample == true ? "Eksempel · \(project.name)" : project.name)
                            .foregroundStyle(Palette.secondary)
                    }
                    Spacer()
                    Image(systemName: "arrow.right").font(.title3.weight(.medium))
                        .foregroundStyle(Palette.brown).accessibilityHidden(true)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
            .multilineTextAlignment(.leading).contentShape(Rectangle())
        }
        .accessibilityIdentifier("resume-room")
    }

    private func projectList(_ projects: [Project]) -> some View {
        LazyVStack(spacing: 0) {
            Divider()
            ForEach(projects) { project in
                ProjectRow(project: project) { navigation.push(.project(project.id)) }
                Divider()
            }
        }
    }
}

private struct ProjectRow: View {
    let project: Project
    let open: () -> Void
    @Environment(FieldBook.self) private var book
    @Environment(\.dynamicTypeSize) private var size

    private var summary: String {
        if project.rooms.isEmpty { return "Ingen rum endnu" }
        let count = project.rooms.reduce(0) { $0 + $1.parts.count }
        return "\(project.rooms.count) rum · " + (count == 1 ? "1 del" : "\(count) dele")
    }

    var body: some View {
        Button(action: open) {
            HStack(spacing: 14) {
                if !size.isAccessibilitySize, let cover = project.rooms.reversed().lazy.compactMap(book.coverPhoto).first {
                    FieldPhoto(name: cover).frame(width: 72, height: 60)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(project.name).font(.custom("Georgia", size: 23, relativeTo: .title3))
                    Text(summary).font(.subheadline).foregroundStyle(Palette.secondary)
                }
                Spacer(minLength: 0)
                Chevron()
            }
            .padding(.vertical, 13).multilineTextAlignment(.leading).contentShape(Rectangle())
        }
        .accessibilityLabel(project.name)
        .accessibilityValue(summary)
    }
}
