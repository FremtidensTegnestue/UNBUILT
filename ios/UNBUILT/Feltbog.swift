import Foundation
import Observation
import UniformTypeIdentifiers

struct VisibleColor {
    enum Origin: String {
        case registrant = "human_reported", photo = "machine_proposal"
        var label: String { self == .registrant ? "Angivet af registrant" : "Foreslået fra foto" }
    }

    let value: String
    let origin: Origin
    var description: String { value + " · " + origin.label }
}

struct Part: Codable, Identifiable, Hashable {
    static let unspecifiedWidthMethod = "Målemetode ikke angivet"
    static let lidarWidthMethod = "Estimat · LiDAR"
    static let unreadablePlateAnswer = "Kan ikke aflæses"
    var id: String
    var name: String
    var wall: String
    var position: String
    var kind: String
    var typeSource = "Bekræftet af registrant"
    var width: Double?
    var widthSource = Self.unspecifiedWidthMethod
    var condition: String
    var note = ""
    var photo: String?
    var platePhoto = false
    var plateAnswer: String?
    var needsPlate = false
    var photoColor: String?
    // nil retains the original photo suggestion. An empty override explicitly clears it.
    var colorOverride: String?
    var detection: DetectionReference?
    var plateConfirmationPhotoID: UUID?
    var geometry: SpatialLocation?
    var geometryCategory: String?
    var surface: SurfaceDecision?
    var photoConfirmation: ConfirmedPhotoPart?
    var requiresControlWidth: Bool?

    var asksForPlate: Bool { needsPlate && plateAnswer == nil }
    var shortLocation: String { [wall, id].filter { !$0.isEmpty }.joined(separator: " · ") }
    var widthText: String { ResolvedWidth.text(width) }
    var widthStatus: String { widthState.rawValue }
    var widthState: ResolvedWidth.Status {
        guard let width else { return .unknown }
        guard width.isFinite && width > 0 else { return .invalid }
        switch widthSource {
        case "Målt med målebånd", "Målt med laser": return .measured
        case "Estimat · RoomPlan", Self.lidarWidthMethod, "Anslået af registrant": return .estimated
        default: return .methodUnverified
        }
    }
    var visibleColor: VisibleColor? {
        guard let value = (colorOverride ?? photoColor)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !value.isEmpty else { return nil }
        return VisibleColor(value: value, origin: colorOverride == nil ? .photo : .registrant)
    }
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
    var identity: RoomIdentity?
    var geometry: [RoomGeometryReference]?
    var deletedSurfaces: [RoomSurfaceID]?
    var retiredPartNumbers: [String: Int]?
    var photoPartReviews: [PhotoPartReview]?
    var documentationMarks: [DocumentationMark]?
    var previousTypes: [String: FormerType] = [:]
    var openQuestions: [String] { RoomSourceIndex(self).openQuestions }
    var countText: String { parts.count == 1 ? "1 del" : "\(parts.count) dele" }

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
        if var state = identity {
            for index in state.linkedSources.indices {
                if let previous = previousTypes[state.linkedSources[index].id] {
                    state.linkedSources[index].kind = previous.kind
                    state.linkedSources[index].typeSource = previous.source
                }
            }
            identity = state
        }
        previousTypes.removeAll()
    }
}

struct Project: Identifiable, Codable {
    var id = UUID()
    var name: String
    var rooms: [Room] = []
    // Older catalogues have no provenance. A name alone never makes a project a demo.
    var isExample: Bool?
    // The highest number per series from deleted rooms, including the last room.
    var retiredPartNumbers: [String: Int]?
}

enum Fixtures {
    static func radiators(_ first: String = "R-014", _ second: String = "R-015") -> [Part] {
        [Part(id: first, name: "Radiator ved døren", wall: "Vestvæg", position: "Ved døren",
              kind: "Panelradiator", width: 81, widthSource: "Målt med målebånd", condition: "Lille bule", photo: "radiator-door", needsPlate: true),
         Part(id: second, name: "Radiator under vinduet", wall: "Nordvæg", position: "Under vinduet",
              kind: "Panelradiator", width: 120, widthSource: "Målt med målebånd", condition: "Ingen synlig skade", photo: "radiator-window")]
    }
    static var projects: [Project] {
        let radiators = radiators()
        let music = Room(name: "Musiklokale", parts: radiators, pair: radiators.map(\.id))
        let doors = [79.0, 80.0, 81.0, nil].enumerated().map { index, width in
            Part(id: "D-00\(index + 1)", name: ["Dør til depot", "Dør mod gang", "Dør ved værksted", "Dør til gård"][index],
                 wall: ["Sydvæg", "Østvæg", "Vestvæg", "Nordvæg"][index], position: "Ved indgangen",
                 kind: "Dør", width: width, widthSource: width == nil ? Part.unspecifiedWidthMethod : "Målt med målebånd",
                 condition: "Brugsspor", photo: nil, photoColor: "Hvid")
        }
        return [Project(name: "Skovvang Skole", rooms: [music, Room(name: "Sløjd", ongoing: false, parts: doors)], isExample: true),
                Project(name: "Stationshuset", isExample: true)]
    }
}

@Observable final class FieldBook {
    private static let key = "unbuilt.fieldbook.v1"
    private static let packKey = "unbuilt.imagePack"
    private static let visitKey = "unbuilt.lastRoom"
    private let preferences: UserDefaults?
    private var lastVisit: [String: String]?
    private(set) var motor: LocalMotor?
    private(set) var revision: Int64 = 0
    private let captureLock = NSLock()
    private var removedEvidence: [UUID: RemovedEvidence] = [:]
    private(set) var projects: [Project] = []
    private(set) var imagePackReady = false
    var storageError: String?
    private(set) var pendingCaptures: [PendingCapture] = []
    private(set) var photoJobs: [UUID: [PhotoJob]] = [:]
    private(set) var photoResults: [Int64: PhotoObservation] = [:]
    private let analyze: (PhotoJob, LocalMotor) async throws -> MotorPayload
    @ObservationIgnored private var activeAnalyses = 0
    @ObservationIgnored private var photoWaiters: [CheckedContinuation<Void, Never>] = []

    convenience init(demoOnly: Bool = false, testing: Bool = false, reset: Bool = false) {
        let defaults = demoOnly ? nil : (testing ? UserDefaults(suiteName: "unbuilt.ui-tests") : .standard)
        if testing && reset {
            defaults?.removeObject(forKey: Self.key)
            defaults?.removeObject(forKey: Self.packKey)
            defaults?.removeObject(forKey: Self.visitKey)
        }
        self.init(openMotor: { try LocalMotor.open(demoOnly: demoOnly, testing: testing, reset: reset) }, legacyDefaults: defaults)
    }

    init(openMotor: () throws -> LocalMotor, legacyDefaults: UserDefaults?,
         analyze: @escaping (PhotoJob, LocalMotor) async throws -> MotorPayload = PhotoAnalysis.analyze) {
        self.analyze = analyze
        preferences = legacyDefaults
        lastVisit = preferences?.dictionary(forKey: Self.visitKey) as? [String: String]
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
            pendingCaptures = try motor.pendingCaptures()
            try refreshPhotos()
            try restoreRoomGeometry()
        } catch { storageError = error.localizedDescription }
    }

    func project(_ id: UUID) -> Project? { projects.first { $0.id == id } }
    func room(_ projectID: UUID, _ id: UUID) -> Room? { project(projectID)?.rooms.first { $0.id == id } }

    var lastOngoingRoom: (project: Project, room: Room)? {
        guard let lastVisit, let pid = lastVisit["project"].flatMap(UUID.init(uuidString:)),
              let rid = lastVisit["room"].flatMap(UUID.init(uuidString:)),
              let project = project(pid), let room = room(pid, rid), room.ongoing else { return nil }
        return (project, room)
    }

    func visitRoom(_ pid: UUID, _ rid: UUID) {
        guard room(pid, rid)?.ongoing == true else { return }
        let visit = ["project": pid.uuidString, "room": rid.uuidString]
        guard visit != lastVisit else { return }
        lastVisit = visit
        preferences?.set(visit, forKey: Self.visitKey)
    }

    @discardableResult
    func updateProject(_ id: UUID, _ change: (inout Project) -> Void) -> Bool {
        guard let index = projects.firstIndex(where: { $0.id == id }) else { return false }
        var updated = projects
        change(&updated[index])
        return save(updated, imagePackReady: imagePackReady)
    }
    @discardableResult
    func updateRoom(_ pid: UUID, _ rid: UUID, accepting: (Room) -> Bool = { _ in true },
                    _ change: (inout Room) -> Void) -> Bool {
        guard let motor, let projectIndex = projects.firstIndex(where: { $0.id == pid }),
              let roomIndex = projects[projectIndex].rooms.firstIndex(where: { $0.id == rid }) else { return false }
        var updated = projects
        change(&updated[projectIndex].rooms[roomIndex])
        if let removed = removedEvidence[rid], updated[projectIndex].rooms[roomIndex].allSources.contains(where: removed.references) {
            storageError = "Dokumentationen er blevet slettet. Åbn registreringen igen."
            return false
        }
        do {
            try updated[projectIndex].rooms[roomIndex].reconcile(using: motor)
            guard accepting(updated[projectIndex].rooms[roomIndex]) else { return false }
            return save(updated, imagePackReady: imagePackReady)
        } catch {
            storageError = error.localizedDescription
            return false
        }
    }
    func addProject(_ name: String) -> UUID? {
        let project = Project(name: name)
        return save(projects + [project], imagePackReady: imagePackReady) ? project.id : nil
    }
    func startRoom(_ pid: UUID) -> UUID? {
        let names = Set(project(pid)?.rooms.map(\.name) ?? [])
        var number = names.count + 1
        while names.contains("Rum \(number)") { number += 1 }
        let room = Room(name: "Rum \(number)")
        return updateProject(pid) { $0.rooms.append(room) } ? room.id : nil
    }
    func setImagePackReady(_ ready: Bool) {
        _ = save(projects, imagePackReady: ready)
    }
    func nextPartID(prefix: String) -> String {
        String(format: "%@-%03d", prefix, nextPartNumber(prefix: prefix))
    }
    private func nextPartNumber(prefix: String) -> Int {
        let series = prefix + "-"
        var maxID = 0
        func include(_ id: String) {
            if id.hasPrefix(series), let number = Int(id.dropFirst(series.count)) {
                maxID = max(maxID, number)
            }
        }
        for project in projects {
            maxID = max(maxID, project.retiredPartNumbers?[prefix] ?? 0)
            for room in project.rooms {
                maxID = max(maxID, room.retiredPartNumbers?[prefix] ?? 0)
                for part in room.parts { include(part.id) }
                for source in room.identity?.linkedSources ?? [] { include(source.id) }
                if let merged = room.mergedPart { include(merged.id) }
            }
        }
        return maxID + 1
    }
    func addExamples(_ pid: UUID, _ rid: UUID) {
        guard project(pid)?.isExample == true, room(pid, rid)?.parts.isEmpty == true else { return }
        let first = nextPartID(prefix: "R")
        let second = String(format: "R-%03d", (Int(first.dropFirst(2)) ?? 0) + 1)
        updateRoom(pid, rid) {
            $0.parts = Fixtures.radiators(first, second)
            $0.pair = $0.parts.map(\.id)
        }
    }
    @MainActor
    func delete(_ item: FieldBookItem) throws {
        guard let motor else { throw MotorError("Feltbogen kunne ikke åbnes.") }
        var updated = projects
        // A closeup that commits before the deletion decision is independent evidence for its source.
        let deletion = try captureLock.withLock {
            let deletion = try item.remove(from: &updated, using: motor)
            revision = try motor.saveCatalogue(updated, imagePackReady: imagePackReady, expectedRevision: revision, deleting: deletion)
            return deletion
        }
        projects = updated
        if !pendingCaptures.isEmpty {
            do { pendingCaptures = try motor.pendingCaptures() }
            catch { storageError = error.localizedDescription }
        }
        for roomID in deletion.roomIDs {
            removedEvidence.removeValue(forKey: roomID)
            photoJobs.removeValue(forKey: roomID)
        }
        let affected = Set(deletion.roomIDs + deletion.rooms.map(\.roomID))
        photoResults = photoResults.filter { !affected.contains($0.value.job.photo.roomID) }
        // Views can still hold an editor, crop or OCR callback from before the transaction.
        for scope in deletion.rooms {
            let previous = photoJobs.removeValue(forKey: scope.roomID) ?? []
            removedEvidence[scope.roomID, default: RemovedEvidence()].record(item, scope: scope, jobs: previous)
            // The transaction has committed. A cache read failure must not invite a second deletion.
            do {
                photoJobs[scope.roomID] = try motor.jobs(roomID: scope.roomID)
                for result in try motor.observations(roomID: scope.roomID) { photoResults[result.id] = result }
            } catch { storageError = error.localizedDescription }
        }
        notifyPhotoWaiters()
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
    case project(UUID), search(UUID), scan(UUID, UUID), roomScanner(UUID, UUID), review(UUID, UUID), compareParts(UUID, UUID)
    case part(UUID, UUID, String), duplicate(UUID, UUID, PartPair), closeup(UUID, UUID, String)
}

extension FieldBook {
    /// RoomPlan, the camera and the photo picker share this entry point.
    @MainActor
    func ingest(_ bytes: Data, photoID: UUID, projectID: UUID, roomID: UUID, partID: String? = nil,
                fileExtension: String? = nil, metadata: PhotoCaptureMetadata, depthSidecar: Data? = nil,
                geometrySidecar: Data? = nil) async throws {
        guard let motor else { throw MotorError("Feltbogen kunne ikke åbnes.") }
        func checkOwner() throws {
            guard removedEvidence[roomID]?.photos.contains(photoID) != true, let room = room(projectID, roomID),
                  partID.map({ id in room.allSources.contains { $0.id == id } }) ?? true else {
                throw FieldBookItem.missing
            }
        }
        let task = partID == nil ? PhotoAnalysis.detectionTask : PhotoAnalysis.ocrTask
        let source = try MotorPayload(schema: "field-photo/1", value: metadata)
        let type = try OriginalImage.type(bytes)
        let ext = fileExtension.flatMap { UTType(filenameExtension: $0) == type ? $0 : nil }
        if depthSidecar != nil || geometrySidecar != nil {
            let expectedSource = geometrySidecar == nil ? PhotoCaptureMetadata.cameraSource : PhotoCaptureMetadata.roomScanSource
            guard partID == nil, metadata.source == expectedSource else {
                throw MotorError("Kalibreringen tilhører et andet foto.")
            }
        }
        let captured: [PhotoJob]
        while true {
            try checkOwner()
            let expected = revision
            do {
                captured = try await Task.detached(priority: .userInitiated) { [captureLock] in
                    try captureLock.withLock {
                        try motor.captureOriginal(bytes, photoID: photoID, roomID: roomID, partID: partID,
                                                  fileExtension: ext ?? type.preferredFilenameExtension ?? "img",
                                                  contentType: type.identifier, metadata: source, tasks: [task],
                                                  expectedRevision: expected, depthSidecar: depthSidecar,
                                                  geometrySidecar: geometrySidecar)
                    }
                }.value
                break
            } catch let error as MotorError where error.isRevisionConflict && revision != expected {
                // A catalogue edit won the race. Check the original owner again before retrying.
                continue
            } catch {
                if let staged = try? motor.pendingCaptures() { pendingCaptures = staged }
                throw error
            }
        }
        try checkOwner()
        pendingCaptures.removeAll { $0.photoID == photoID }
        if partID == nil && (metadata.source == PhotoCaptureMetadata.cameraSource ||
                            metadata.source == PhotoCaptureMetadata.roomScanSource) {
            startPhotos(adding: captured)
            return
        }
        // Replaying an import also finishes queued detector upgrades for that room.
        let upgrades = (photoJobs[roomID] ?? []).filter {
            $0.task == task.task && ($0.requestedRevision ?? $0.revision) != task.revision
        }
        try await resumePhotos(waitingFor: captured + upgrades)
        try checkOwner()
    }

    @MainActor
    func resumePhotos(waitingFor jobs: [PhotoJob]? = nil) async throws {
        startPhotos(adding: jobs ?? [])
        while activeAnalyses > 0 {
            // A requested job can initially be behind two unrelated claims. Recheck on
            // every completion instead of waiting for a particular worker to become free.
            if let jobs, !jobs.contains(where: { requested in
                guard let job = photoJobs[requested.photo.roomID]?.first(where: { $0.id == requested.id }) else { return false }
                return job.state == .pending || job.state == .running
            }) { return }
            await withCheckedContinuation { photoWaiters.append($0) }
        }
    }

    @MainActor
    private func notifyPhotoWaiters() {
        for waiter in photoWaiters { waiter.resume() }
        photoWaiters.removeAll()
    }

    @MainActor
    func retryPhoto(_ job: PhotoJob) async throws {
        guard let motor else { return }
        let pending = try motor.retry(job.id)
        publish(pending)
        try await resumePhotos(waitingFor: [pending])
    }

    @MainActor
    func retryPendingCaptures() async throws {
        guard let motor else { return }
        let affected = try await Task.detached(priority: .userInitiated) { [captureLock] in
            try captureLock.withLock {
                let before = try motor.pendingCaptures()
                let remaining = try motor.retryCaptures()
                return Set(before.filter { !remaining.contains($0) }.map(\.roomID))
            }
        }.value
        // Captures or deletions may have committed between the retry and this continuation.
        pendingCaptures = try motor.pendingCaptures()
        for roomID in affected where projects.contains(where: { $0.rooms.contains { $0.id == roomID } }) {
            photoJobs[roomID] = try motor.jobs(roomID: roomID)
        }
        startPhotos()
    }

    @MainActor
    private func publish(_ job: PhotoJob) {
        let id = job.photo.roomID
        if let index = photoJobs[id]?.firstIndex(where: { $0.id == job.id }) {
            photoJobs[id]?[index] = job
        } else {
            photoJobs[id, default: []].append(job)
            photoJobs[id]?.sort { $0.id < $1.id }
        }
    }

    /// Keep a second slot available if one original is slow. The motor owns claim order,
    /// attempts and recovery on relaunch. Only the models themselves serialize predictions.
    @MainActor
    private func startPhotos(adding jobs: [PhotoJob] = []) {
        guard let motor else { return }
        // A running drain may already have claimed the job while the capture was returning.
        for job in jobs where photoJobs[job.photo.roomID]?.contains(where: { $0.id == job.id }) != true {
            publish(job)
        }
        do {
            for task in [PhotoAnalysis.ocrTask, SurfaceModel.task, PhotoAnalysis.detectionTask] {
                while activeAnalyses < 2,
                      let job = try motor.claim(task: task.task, revision: task.revision, supersedes: task.supersedes) {
                    publish(job)
                    activeAnalyses += 1
                    Task {
                        await self.process(job, task: task, motor: motor)
                        self.activeAnalyses -= 1
                        self.startPhotos()
                        self.notifyPhotoWaiters()
                    }
                }
            }
        } catch { storageError = error.localizedDescription }
    }

    @MainActor
    private func process(_ job: PhotoJob, task: PhotoTask, motor: LocalMotor) async {
        let roomID = job.photo.roomID
        let observation: PhotoObservation
        do {
            guard job.revision == task.revision else {
                throw MotorError("Analyseversionen " + job.revision + " er ikke tilgængelig.")
            }
            let result = try await analyze(job, motor)
            observation = try motor.complete(job, result: result)
        } catch {
            // Deleting an original or its source also retires a running claim.
            guard photoJobs[roomID]?.contains(where: { $0.id == job.id }) == true else { return }
            do { publish(try motor.fail(job, error: error.localizedDescription)) }
            catch { storageError = error.localizedDescription }
            return
        }
        guard let project = projects.first(where: { $0.rooms.contains { $0.id == roomID } }),
              let room = room(project.id, roomID) else { return }
        // Project into the latest room without suspending between commit and publication.
        photoResults[job.id] = observation
        publish(observation.job)
        guard case .detections = observation.analysis else { return }
        do {
            try projectDetections([observation], jobs: [job], room: room, projectID: project.id, motor: motor)
        } catch { storageError = error.localizedDescription }
    }

    func lines(for job: PhotoJob) -> [RecognizedLine] {
        guard case let .lines(lines) = photoResults[job.id]?.analysis else { return [] }
        return lines
    }

    func unreadableResults(in jobs: [PhotoJob]) -> [UnreadableResult] {
        jobs.compactMap { photoResults[$0.id]?.unreadable }
    }

    /// The completed motor result is authoritative. A catalogue write may have been interrupted after completion.
    private func refreshPhotos() throws {
        guard let motor else { return }
        var jobs: [UUID: [PhotoJob]] = [:]
        var results: [Int64: PhotoObservation] = [:]
        for project in projects {
            for room in project.rooms {
                let roomJobs = try motor.jobs(roomID: room.id)
                jobs[room.id] = roomJobs
                let observations = try motor.observations(roomID: room.id)
                for observation in observations { results[observation.id] = observation }
                try projectDetections(observations, jobs: roomJobs, room: room, projectID: project.id, motor: motor)
            }
        }
        photoJobs = jobs
        photoResults = results
    }

    private func projectDetections(_ observations: [PhotoObservation], jobs: [PhotoJob], room: Room, projectID: UUID, motor: LocalMotor) throws {
        struct Box: Hashable {
            let photoID: UUID
            let index: Int
        }
        var sources = room.allSources
        let existingCount = sources.count
        var candidates: [Box: [Int]] = [:]
        for index in sources.indices {
            if let ref = sources[index].detection {
                candidates[Box(photoID: ref.photoID, index: ref.detection.index), default: []].append(index)
            }
        }
        var next: Int?
        for observation in observations {
            guard case let .detections(detections) = observation.analysis else { continue }
            let photo = observation.job.photo
            for item in detections {
                // Older catalogues identify a box by photo and index. Adopt its original job once.
                let key = Box(photoID: photo.id, index: item.index)
                let index = candidates[key]?.first { index in
                    guard let ref = sources[index].detection else { return false }
                    return ref.jobID == observation.id || (ref.jobID == nil && ref.detection.matchesLegacyBox(item))
                }
                if let index {
                    if sources[index].detection?.jobID == nil { sources[index].detection?.jobID = observation.id }
                } else {
                    let number = next ?? nextPartNumber(prefix: "F")
                    let ref = DetectionReference(photoID: photo.id, detection: item, jobID: observation.id)
                    candidates[key, default: []].append(sources.count)
                    sources.append(.suggestion(id: String(format: "F-%03d", number), reference: ref, photo: photo))
                    next = number + 1
                }
            }
        }
        // A legacy catalogue may retain an edited box even if its model job is unavailable.
        // Derive geometry from the original capture metadata once for each affected photo.
        var byPhoto: [UUID: [Int]] = [:]
        for (index, source) in sources.enumerated() {
            if let ref = source.detection, ref.detection.projectionVersion != SpatialProjector.version {
                byPhoto[ref.photoID, default: []].append(index)
            }
        }
        var visited = Set<UUID>()
        for job in jobs {
            let photo = job.photo
            guard visited.insert(photo.id).inserted, let indices = byPhoto[photo.id],
                  let projector = try? motor.projector(for: photo) else { continue }
            for index in indices {
                guard var ref = sources[index].detection else { continue }
                ref.detection = projector.calibrated(ref.detection)
                sources[index].detection = ref
                if index >= existingCount, sources[index].wall.isEmpty {
                    sources[index].wall = ref.detection.spatial?.wallLabel ?? ""
                }
            }
        }
        // Reconcile legacy decisions even for rooms with no photo analysis jobs.
        var updated = room
        updated.replaceSources(sources)
        try updated.reconcile(using: motor)
        guard updated.parts != room.parts || updated.identity != room.identity || room.mergedPart != nil || room.duplicateAnswer != nil else { return }
        guard updateProject(projectID, { project in
            if let index = project.rooms.firstIndex(where: { $0.id == room.id }) { project.rooms[index] = updated }
        }) else { throw MotorError(storageError ?? "Billedforslagene kunne ikke gemmes.") }
    }
}
