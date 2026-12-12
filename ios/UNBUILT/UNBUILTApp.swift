import SwiftUI

@main
struct UNBUILTApp: App {
    @State private var book = FieldBook(testing: ProcessInfo.processInfo.arguments.contains("-ui-testing") ||
                                        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil,
                                        reset: ProcessInfo.processInfo.arguments.contains("-reset-demo"))
    var body: some Scene {
        WindowGroup {
            if let error = book.storageError {
                ContentUnavailableView {
                    Label("Feltbogen kunne ikke åbnes eller gemmes", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(error)
                } actions: {
                    if book.motor != nil { Button("Tilbage til feltbogen") { book.storageError = nil } }
                }
            } else {
                FieldBookView(book: book)
                    .task {
                        do { try await book.resumePhotos() }
                        catch { book.storageError = error.localizedDescription }
                    }
            }
        }
    }
}

@Observable final class Navigation {
    private var requestedRoomCamera: Route?
    var path: [Route] = [] {
        didSet {
            if requestedRoomCamera != path.last { requestedRoomCamera = nil }
        }
    }
    func push(_ route: Route) { path.append(route) }
    func openNewRoom(projectID: UUID, roomID: UUID, startScanner: Bool) {
        push(.scan(projectID, roomID))
        if startScanner { push(.roomScanner(projectID, roomID)) }
    }
    func openNewRoomWithPhoto(projectID: UUID, roomID: UUID, canOpenCamera: Bool) {
        let room = Route.scan(projectID, roomID)
        requestedRoomCamera = canOpenCamera ? room : nil
        push(room)
    }
    func takeRoomCameraRequest(projectID: UUID, roomID: UUID) -> Bool {
        guard requestedRoomCamera == .scan(projectID, roomID) else { return false }
        requestedRoomCamera = nil
        return true
    }
    func replace(_ route: Route) {
        if !path.isEmpty { path.removeLast() }
        path.append(route)
    }

    @MainActor func delete(_ item: FieldBookItem, from book: FieldBook) throws {
        let previous = book.projects
        try book.delete(item)
        var surviving: [Route] = []
        for route in path {
            guard let next = route.afterDeletion(in: book, previous: previous) else { break }
            if surviving.last != next { surviving.append(next) }
        }
        if path != surviving { path = surviving }
    }
}

private extension Route {
    func afterDeletion(in book: FieldBook, previous: [Project]) -> Route? {
        switch self {
        case let .project(pid), let .search(pid):
            return book.project(pid) == nil ? nil : self
        case let .scan(pid, rid), let .review(pid, rid), let .roomScanner(pid, rid), let .compareParts(pid, rid):
            return book.room(pid, rid) == nil ? nil : self
        case let .duplicate(pid, rid, pair):
            let ids = Set(book.room(pid, rid)?.allSources.map(\.id) ?? [])
            return ids.contains(pair.first) && ids.contains(pair.second) ? self : nil
        case let .closeup(pid, rid, id):
            return book.room(pid, rid)?.allSources.contains { $0.id == id } == true ? self : nil
        case let .part(pid, rid, id):
            guard let room = book.room(pid, rid) else { return nil }
            if room.allSources.contains(where: { $0.id == id }) { return self }
            // A grouped card can survive the deletion of its representative observation.
            let oldRoom = previous.first { $0.id == pid }?.rooms.first { $0.id == rid }
            guard let oldRoom, oldRoom.canonicalID(for: id) == id,
                  let next = oldRoom.sources(for: id).compactMap({ room.canonicalID(for: $0.id) }).first else { return nil }
            return .part(pid, rid, next)
        }
    }
}

struct FieldBookView: View {
    let book: FieldBook
    @State var navigation = Navigation()
    var body: some View {
        NavigationStack(path: $navigation.path) {
            Startside()
                .navigationDestination(for: Route.self) { route in destination(route) }
        }
        .onChange(of: navigation.path.last, initial: true) { _, route in
            switch route {
            case let .scan(pid, rid), let .roomScanner(pid, rid), let .review(pid, rid),
                 let .part(pid, rid, _), let .closeup(pid, rid, _), let .duplicate(pid, rid, _), let .compareParts(pid, rid):
                book.visitRoom(pid, rid)
            default: break
            }
        }
        .preferredColorScheme(cameraActive ? .dark : nil)
        .environment(book).environment(navigation)
        .tint(Palette.brown).buttonStyle(.plain)
        .environment(\.locale, Locale(identifier: "da_DK"))
    }

    private var cameraActive: Bool {
        guard let last = navigation.path.last else { return false }
        switch last {
        case .scan, .roomScanner, .closeup: return true
        default: return false
        }
    }

    @ViewBuilder private func destination(_ route: Route) -> some View {
        switch route {
        case let .project(pid):
            if let project = book.project(pid) { ProjectView(project: project) }
        case let .search(pid):
            if let project = book.project(pid) { SearchView(project: project) }
        case let .scan(pid, rid):
            if let room = book.room(pid, rid) { ScanView(pid: pid, room: room) }
        case let .roomScanner(pid, rid):
            RoomScannerSheet(book: book, projectID: pid, roomID: rid)
                .toolbar(.hidden, for: .navigationBar)
        case let .review(pid, rid):
            if let room = book.room(pid, rid) { ReviewView(pid: pid, room: room) }
        case let .compareParts(pid, rid):
            if let room = book.room(pid, rid) { ComparePartsView(pid: pid, room: room) }
        case let .part(pid, rid, id):
            if let room = book.room(pid, rid), let part = room.allSources.first(where: { $0.id == id }) {
                PartView(pid: pid, room: room, part: part)
            }
        case let .duplicate(pid, rid, pair):
            if let room = book.room(pid, rid) { DuplicateView(pid: pid, room: room, pair: pair) }
        case let .closeup(pid, rid, id):
            if let room = book.room(pid, rid), let part = room.allSources.first(where: { $0.id == id }) {
                CloseupView(pid: pid, rid: rid, part: part)
            }
        }
    }
}

#Preview("Startside") { FieldBookView(book: FieldBook(demoOnly: true)) }
#Preview("Projekt") {
    let book = FieldBook(demoOnly: true)
    let nav = Navigation()
    nav.path = [.project(book.projects[0].id)]
    return FieldBookView(book: book, navigation: nav)
}
#Preview("Scanning") {
    let book = FieldBook(demoOnly: true)
    let project = book.projects[0], room = project.rooms[0]
    let nav = Navigation()
    nav.path = [.project(project.id), .scan(project.id, room.id)]
    return FieldBookView(book: book, navigation: nav)
}
#Preview("Rumgennemgang") {
    let book = FieldBook(demoOnly: true)
    let project = book.projects[0], room = project.rooms[0]
    let nav = Navigation()
    nav.path = [.project(project.id), .review(project.id, room.id)]
    return FieldBookView(book: book, navigation: nav)
}
#Preview("Bygningsdel · mørk") {
    let book = FieldBook(demoOnly: true)
    let project = book.projects[0], room = project.rooms[0]
    let nav = Navigation()
    nav.path = [.project(project.id), .review(project.id, room.id), .part(project.id, room.id, "R-014")]
    return FieldBookView(book: book, navigation: nav).preferredColorScheme(.dark)
}
