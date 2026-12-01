import Foundation
import Observation
import UniformTypeIdentifiers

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
    var detection: DetectionReference?
    var plateConfirmationPhotoID: UUID?
    var geometry: SpatialLocation?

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
    var geometry: [RoomGeometryReference]?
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
    private static let packKey = "unbuilt.imagePack"
    private(set) var motor: LocalMotor?
    private var revision: Int64 = 0
    private(set) var projects: [Project] = []
    private(set) var imagePackReady = false
    var storageError: String?
    private(set) var photoJobs: [UUID: [PhotoJob]] = [:]
    private(set) var photoResults: [Int64: PhotoObservation] = [:]

    convenience init(demoOnly: Bool = false, testing: Bool = false, reset: Bool = false) {
        let defaults = demoOnly ? nil : (testing ? UserDefaults(suiteName: "unbuilt.ui-tests") : .standard)
        if testing && reset {
            defaults?.removeObject(forKey: Self.key)
            defaults?.removeObject(forKey: Self.packKey)
        }
        self.init(openMotor: { try LocalMotor.open(demoOnly: demoOnly, testing: testing, reset: reset) }, legacyDefaults: defaults)
    }

    init(openMotor: () throws -> LocalMotor, legacyDefaults: UserDefaults?) {
        do {
            let motor = try openMotor()
            if let stored = try motor.loadCatalogue() {
                projects = stored.projects
                imagePackReady = stored.imagePackReady
                revision = stored.revision
            } else {
                let initial: [Project]
                if let legacy = legacyDefaults?.object(forKey: Self.key) {
                    guard let data = legacy as? Data else { throw MotorError("Det tidligere katalog har et ukendt format.") }
                    initial = try JSONDecoder().decode([Project].self, from: data)
                } else {
                    initial = Fixtures.projects
                }
                let pack = legacyDefaults?.bool(forKey: Self.packKey) ?? false
                revision = try motor.saveCatalogue(initial, imagePackReady: pack, expectedRevision: 0)
                projects = initial
                imagePackReady = pack
            }
            self.motor = motor
            try refreshPhotos()
            try restoreRoomGeometry()
        } catch { storageError = error.localizedDescription }
    }

    func project(_ id: UUID) -> Project? { projects.first { $0.id == id } }
    func room(_ projectID: UUID, _ id: UUID) -> Room? { project(projectID)?.rooms.first { $0.id == id } }
    @discardableResult
    func updateProject(_ id: UUID, _ change: (inout Project) -> Void) -> Bool {
        guard let index = projects.firstIndex(where: { $0.id == id }) else { return false }
        var updated = projects
        change(&updated[index])
        return save(updated, imagePackReady: imagePackReady)
    }
    @discardableResult
    func updateRoom(_ pid: UUID, _ rid: UUID, _ change: (inout Room) -> Void) -> Bool {
        guard room(pid, rid) != nil else { return false }
        return updateProject(pid) { project in
            guard let index = project.rooms.firstIndex(where: { $0.id == rid }) else { return }
            change(&project.rooms[index])
        }
    }
    func addProject(_ name: String) -> UUID? {
        let project = Project(name: name)
        return save(projects + [project], imagePackReady: imagePackReady) ? project.id : nil
    }
    func startRoom(_ pid: UUID) -> UUID? {
        let room = Room(name: "Rum \((project(pid)?.rooms.count ?? 0) + 1)")
        return updateProject(pid) { $0.rooms.append(room) } ? room.id : nil
    }
    func setImagePackReady(_ ready: Bool) {
        _ = save(projects, imagePackReady: ready)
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
    private func save(_ updated: [Project], imagePackReady: Bool) -> Bool {
        guard let motor else { return false }
        do {
            revision = try motor.saveCatalogue(updated, imagePackReady: imagePackReady, expectedRevision: revision)
            projects = updated
            self.imagePackReady = imagePackReady
            return true
        } catch {
            storageError = error.localizedDescription
            return false
        }
    }
}

enum Route: Hashable {
    case projects
    case project(UUID), search(UUID), scan(UUID, UUID), review(UUID, UUID)
    case part(UUID, UUID, String), duplicate(UUID, UUID), closeup(UUID, UUID, String)
}

extension FieldBook {
    /// RoomPlan and the photo picker share this entry point. Keep the ID, metadata and bytes for a retried capture.
    @MainActor
    func ingest(_ bytes: Data, photoID: UUID, projectID: UUID, roomID: UUID, partID: String? = nil,
                fileExtension: String? = nil, metadata: PhotoCaptureMetadata) async throws {
        guard let motor, let room = room(projectID, roomID),
              partID.map({ id in room.parts.contains { $0.id == id } }) ?? true else {
            throw MotorError("Rummet eller bygningsdelen findes ikke længere.")
        }
        let task = partID == nil ? PhotoAnalysis.detectionTask : PhotoAnalysis.ocrTask
        try await Task.detached(priority: .userInitiated) {
            let type = try OriginalImage.type(bytes)
            let ext = fileExtension.flatMap { UTType(filenameExtension: $0) == type ? $0 : nil }
            let source = try MotorPayload(schema: "field-photo/1", value: metadata)
            try motor.captureOriginal(bytes, photoID: photoID, roomID: roomID, partID: partID,
                                      fileExtension: ext ?? type.preferredFilenameExtension ?? "img",
                                      contentType: type.identifier, metadata: source, tasks: [task])
        }.value
        try refreshPhotos()
        try await resumePhotos()
    }

    @MainActor
    func resumePhotos() async throws {
        guard let motor else { return }
        try await PhotoAnalysis.shared.drain(motor)
        try refreshPhotos()
    }

    @MainActor
    func retryPhoto(_ job: PhotoJob) async throws {
        guard let motor else { return }
        try motor.retry(job.id)
        try refreshPhotos()
        try await resumePhotos()
    }

    func lines(for job: PhotoJob) -> [RecognizedLine] {
        guard let observation = photoResults[job.id], observation.result.schema == PhotoAnalysis.textSchema else { return [] }
        return (try? observation.result.decode([RecognizedLine].self)) ?? []
    }

    /// The completed motor result is authoritative. A catalogue write may have been interrupted after completion.
    private func refreshPhotos() throws {
        guard let motor else { return }
        var jobs: [UUID: [PhotoJob]] = [:]
        var results: [Int64: PhotoObservation] = [:]
        for project in projects {
            for room in project.rooms {
                jobs[room.id] = try motor.jobs(roomID: room.id)
                for observation in try motor.observations(roomID: room.id) {
                    results[observation.id] = observation
                    if observation.result.schema == PhotoAnalysis.detectionsSchema {
                        try projectDetections(observation, projectID: project.id)
                    }
                }
            }
        }
        photoJobs = jobs
        photoResults = results
    }

    private func projectDetections(_ observation: PhotoObservation, projectID: UUID) throws {
        let photo = observation.job.photo
        guard let room = room(projectID, photo.roomID) else { return }
        let existing = (room.parts + [room.mergedPart].compactMap { $0 })
            .compactMap(\.detection).filter { $0.photoID == photo.id }
        let seen = Set(existing.map { $0.detection.index })
        let detections = try observation.result.decode([Detection].self).filter { !seen.contains($0.index) }
        guard !detections.isEmpty else { return }
        let metadata = try? photo.metadata?.decode(PhotoCaptureMetadata.self)
        let first = Int(nextPartID(prefix: "F").dropFirst(2)) ?? 1
        let parts = detections.enumerated().map { offset, item in
            Part(id: String(format: "F-%03d", first + offset), name: item.name, wall: metadata?.wall ?? item.spatial?.wallLabel ?? "",
                 position: metadata?.position ?? "", kind: item.name, typeSource: "Billedforslag · YOLOE",
                 condition: "Ikke vurderet", photo: photo.assetPath,
                 detection: DetectionReference(photoID: photo.id, detection: item))
        }
        guard updateRoom(projectID, room.id, { $0.parts.append(contentsOf: parts) }) else {
            throw MotorError(storageError ?? "Billedforslagene kunne ikke gemmes.")
        }
    }
}
