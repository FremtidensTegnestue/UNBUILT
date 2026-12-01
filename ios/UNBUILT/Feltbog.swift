import Foundation
import Observation

struct Part: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    var wall: String
    var position: String
    var kind: String
    var typeSource = "Bekræftet af registrant"
    var width: Double?
    var widthSource = "Målt med målebånd"
    var condition: String
    var note = ""
    var photo: String?
    var platePhoto = false
    var plateAnswer: String?
    var needsPlate = false
    var photoColor: String?

    var asksForPlate: Bool { needsPlate && plateAnswer == nil }
    var shortLocation: String { [wall, id].filter { !$0.isEmpty }.joined(separator: " · ") }
    var widthText: String { width.map { $0.formatted(.number.locale(Locale(identifier: "da_DK"))) + " cm" } ?? "Ukendt" }
    var listPhoto: String? {
        photo == "radiator-door" ? "radiator-door-thumb" : (photo == "radiator-window" ? "radiator-window-detail" : photo)
    }
    var comparisonPhoto: String? { photo == "radiator-door" ? "radiator-door-compare" : photo }
    var detailPhoto: String? {
        switch photo {
        case "radiator-door": "radiator-door-detail"
        default: photo
        }
    }
}

enum DuplicateAnswer: String, Codable { case same, different, unknown }
struct FormerType: Codable {
    let kind: String
    let source: String
}
struct Room: Identifiable, Codable {
    var id = UUID()
    var name: String
    var ongoing = true
    var parts: [Part] = []
    var pair: [String] = []
    var duplicateAnswer: DuplicateAnswer?
    var mergedPart: Part?
    var mergedIndex: Int?
    var previousTypes: [String: FormerType] = [:]
    var openQuestions: [String] {
        var result = parts.filter(\.asksForPlate).map { "Kan mærkepladen aflæses? · " + $0.id }
        if duplicateAnswer == .unknown { result.append("Samme radiator? · " + pair.joined(separator: " / ")) }
        return result
    }
    var countText: String { parts.count == 1 ? "1 del" : "\(parts.count) dele" }

    mutating func answerDuplicate(_ answer: DuplicateAnswer) {
        guard pair.count == 2, parts.contains(where: { $0.id == pair[0] }),
              let index = parts.firstIndex(where: { $0.id == pair[1] }) else { return }
        if answer == .same {
            mergedIndex = index
            mergedPart = parts.remove(at: index)
        }
        duplicateAnswer = answer
    }

    mutating func undoDuplicate() {
        if let mergedPart, !parts.contains(where: { $0.id == mergedPart.id }) {
            parts.insert(mergedPart, at: min(mergedIndex ?? parts.count, parts.count))
        }
        mergedPart = nil
        mergedIndex = nil
        duplicateAnswer = nil
    }

    mutating func applyType(_ kind: String, to selection: Set<String>) {
        previousTypes.removeAll()
        for index in parts.indices where selection.contains(parts[index].id) {
            previousTypes[parts[index].id] = FormerType(kind: parts[index].kind, source: parts[index].typeSource)
            parts[index].kind = kind
            parts[index].typeSource = "Bekræftet af registrant"
        }
    }

    mutating func undoType() {
        for index in parts.indices {
            if let previous = previousTypes[parts[index].id] {
                parts[index].kind = previous.kind
                parts[index].typeSource = previous.source
            }
        }
        if var mergedPart, let previous = previousTypes[mergedPart.id] {
            mergedPart.kind = previous.kind
            mergedPart.typeSource = previous.source
            self.mergedPart = mergedPart
        }
        previousTypes.removeAll()
    }
}

struct Project: Identifiable, Codable {
    var id = UUID()
    var name: String
    var rooms: [Room] = []
}

enum Fixtures {
    static func radiators(_ first: String = "R-014", _ second: String = "R-015") -> [Part] {
        [Part(id: first, name: "Radiator ved døren", wall: "Vestvæg", position: "Ved døren",
              kind: "Panelradiator", width: 81, condition: "Lille bule", photo: "radiator-door", needsPlate: true),
         Part(id: second, name: "Radiator under vinduet", wall: "Nordvæg", position: "Under vinduet",
              kind: "Panelradiator", width: 120, condition: "Ingen synlig skade", photo: "radiator-window")]
    }
    static var projects: [Project] {
        let radiators = radiators()
        let music = Room(name: "Musiklokale", parts: radiators, pair: radiators.map(\.id))
        let doors = [79.0, 80.0, 81.0, nil].enumerated().map { index, width in
            Part(id: "D-00\(index + 1)", name: ["Dør til depot", "Dør mod gang", "Dør ved værksted", "Dør til gård"][index],
                 wall: ["Sydvæg", "Østvæg", "Vestvæg", "Nordvæg"][index], position: "Ved indgangen",
                 kind: "Dør", width: width, condition: "Brugsspor", photo: nil, photoColor: "Hvid")
        }
        return [Project(name: "Skovvang Skole", rooms: [music, Room(name: "Sløjd", ongoing: false, parts: doors)]),
                Project(name: "Stationshuset")]
    }
}

@Observable final class FieldBook {
    private static let key = "unbuilt.fieldbook.v1"
    private let defaults: UserDefaults?
    private(set) var projects: [Project]
    var imagePackReady: Bool {
        didSet { defaults?.set(imagePackReady, forKey: "unbuilt.imagePack") }
    }

    init(demoOnly: Bool = false, testing: Bool = false, reset: Bool = false) {
        let defaults = demoOnly ? nil : (testing ? UserDefaults(suiteName: "unbuilt.ui-tests") : .standard)
        self.defaults = defaults
        if reset {
            defaults?.removeObject(forKey: Self.key)
            defaults?.removeObject(forKey: "unbuilt.imagePack")
        }
        let stored = defaults?.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([Project].self, from: $0) }
        projects = stored ?? Fixtures.projects
        imagePackReady = defaults?.bool(forKey: "unbuilt.imagePack") ?? false
        if stored == nil { save() }
    }

    func project(_ id: UUID) -> Project? { projects.first { $0.id == id } }
    func room(_ projectID: UUID, _ id: UUID) -> Room? { project(projectID)?.rooms.first { $0.id == id } }
    func updateProject(_ id: UUID, _ change: (inout Project) -> Void) {
        guard let index = projects.firstIndex(where: { $0.id == id }) else { return }
        change(&projects[index])
        save()
    }
    func updateRoom(_ pid: UUID, _ rid: UUID, _ change: (inout Room) -> Void) {
        updateProject(pid) { project in
            guard let index = project.rooms.firstIndex(where: { $0.id == rid }) else { return }
            change(&project.rooms[index])
        }
    }
    func addProject(_ name: String) -> UUID {
        let project = Project(name: name)
        projects.append(project)
        save()
        return project.id
    }
    func startRoom(_ pid: UUID) -> UUID {
        let room = Room(name: "Rum \((project(pid)?.rooms.count ?? 0) + 1)")
        updateProject(pid) { $0.rooms.append(room) }
        return room.id
    }
    func nextPartID(prefix: String) -> String {
        let parts = projects.flatMap(\.rooms).flatMap { $0.parts + [$0.mergedPart].compactMap { $0 } }
        let maxID = parts.filter { $0.id.hasPrefix(prefix + "-") }.compactMap { Int($0.id.dropFirst(prefix.count + 1)) }.max() ?? 0
        return String(format: "%@-%03d", prefix, maxID + 1)
    }
    func addExamples(_ pid: UUID, _ rid: UUID) {
        guard room(pid, rid)?.parts.isEmpty == true else { return }
        let first = nextPartID(prefix: "R")
        let second = String(format: "R-%03d", (Int(first.dropFirst(2)) ?? 0) + 1)
        updateRoom(pid, rid) {
            $0.parts = Fixtures.radiators(first, second)
            $0.pair = $0.parts.map(\.id)
        }
    }
    private func save() {
        if let data = try? JSONEncoder().encode(projects) { defaults?.set(data, forKey: Self.key) }
    }
}

enum Route: Hashable {
    case projects
    case project(UUID), search(UUID), scan(UUID, UUID), review(UUID, UUID)
    case part(UUID, UUID, String), duplicate(UUID, UUID), closeup(UUID, UUID, String)
}
