import simd
import XCTest
@testable import UNBUILT

final class FieldBookDeletionTests: XCTestCase {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let bytes = Data([0, 1, 2, 3])
    let crop = SurfaceCrop(x: 0, y: 0, side: 16, imageWidth: 32, imageHeight: 32)

    private var book: FieldBook!
    private var motor: LocalMotor!

    override func tearDownWithError() throws {
        book = nil
        motor = nil
        if FileManager.default.fileExists(atPath: directory.path) { try FileManager.default.removeItem(at: directory) }
    }

    private func launch() throws {
        book = nil
        motor = nil
        motor = try LocalMotor(directory: directory)
        book = FieldBook(openMotor: { motor }, legacyDefaults: nil)
        XCTAssertNil(book.storageError)
    }

    private func seed(_ project: Project) throws {
        motor = try LocalMotor(directory: directory)
        _ = try motor.saveCatalogue([project], imagePackReady: false, expectedRevision: 0)
    }

    private func path(_ photo: UUID) -> String { "originals/" + photo.uuidString + ".jpg" }

    private func original(_ motor: LocalMotor, _ roomID: UUID, _ photoID: UUID, _ labels: [String],
                          color: String? = nil) throws -> PhotoJob {
        try motor.captureOriginal(bytes, photoID: photoID, roomID: roomID, fileExtension: "jpg",
                                  contentType: "public.jpeg", tasks: [PhotoAnalysis.detectionTask])
        let boxes = labels.enumerated().map { Detection(index: $0.offset, label: $0.element, confidence: 0.9,
                                                         box: CGRect(x: 0.1 * Double($0.offset), y: 0, width: 0.2, height: 0.3),
                                                         photoColor: color) }
        let job = try XCTUnwrap(motor.claim(task: PhotoAnalysis.detectionTask.task))
        return try motor.complete(job, result: MotorPayload(schema: PhotoAnalysis.detectionsSchema, value: boxes)).job
    }

    @discardableResult
    private func closeup(_ motor: LocalMotor, _ roomID: UUID, _ source: String, _ photoID: UUID) throws -> PhotoJob {
        try motor.captureOriginal(bytes, photoID: photoID, roomID: roomID, partID: source, fileExtension: "jpg",
                                  contentType: "public.jpeg", tasks: [PhotoAnalysis.ocrTask])
        let job = try XCTUnwrap(motor.claim(task: PhotoAnalysis.ocrTask.task))
        let lines = [RecognizedLine(text: "DK 3701", confidence: 0.95, box: .zero)]
        return try motor.complete(job, result: MotorPayload(schema: PhotoAnalysis.textSchema, value: lines)).job
    }

    @discardableResult
    private func surface(_ motor: LocalMotor, _ source: String, _ photo: MotorPhoto) throws -> PhotoJob {
        let input = try MotorPayload(schema: SurfaceRequest.schema, value: SurfaceRequest(sourceID: source, crop: crop))
        try motor.enqueue(photo, task: SurfaceModel.task.task, revision: SurfaceModel.task.revision, input: input)
        let job = try XCTUnwrap(motor.claim(task: SurfaceModel.task.task))
        let result = SurfaceEvidence(id: job.id, sourceID: source, photoID: photo.id, path: photo.assetPath,
                                     crop: crop, revision: job.revision, materials: [])
        return try motor.complete(job, result: MotorPayload(schema: SurfaceEvidence.schema, value: result)).job
    }

    private func part(_ id: String, _ name: String = "Registrantens del", photo: String? = nil) -> Part {
        Part(id: id, name: name, wall: "Vest", position: "", kind: "Skab", condition: "Brugsspor", photo: photo)
    }

    private func export(_ motor: LocalMotor, _ pid: UUID) throws -> (ExportSnapshot, ExportPackage.Manifest) {
        let staging = directory.appendingPathComponent(UUID().uuidString + ".partial")
        let snapshot = try motor.beginExport(projectID: pid, roomID: nil, staging: staging)
        var fixtures = [String: ExportFixture]()
        let manifest = try ExportPackage.manifest(from: snapshot, registeredBy: "Test", fixtures: &fixtures)
        let reports = try ExportPackage.reports(manifest, snapshot: snapshot, roomID: nil)
        let zip = directory.appendingPathComponent(UUID().uuidString + ".zip")
        try motor.finishExport(staging: staging, destination: zip, reports: reports, fixtures: Array(fixtures.values))
        XCTAssertGreaterThan(try Data(contentsOf: zip).count, 0)
        return (snapshot, manifest)
    }

    @MainActor
    func testObservationAndGroupedRegistrationPruneOnlyTheirOwnEvidence() throws {
        let shared = UUID(), otherWall = UUID(), firstCloseup = UUID(), groupCloseup = UUID(), otherRoomCloseup = UUID()
        let manual = part("M-014", photo: path(shared))
        let room = Room(name: "Vest", parts: [manual])
        let other = Room(name: "Øst", parts: [part("F-001")])
        let project = Project(name: "Registrering", rooms: [room, other])
        let pid = project.id, rid = room.id
        try seed(project)
        // F-001 is already used in the other room. Find IDs from stable photo and box references.
        let wallJob = try original(motor, rid, shared, ["door", "window"])
        _ = try original(motor, rid, otherWall, ["sink"])
        try launch()
        let sources = try XCTUnwrap(book.room(pid, rid)).allSources
        let first = try XCTUnwrap(sources.first { $0.detection?.detection.label == "door" })
        let survivor = try XCTUnwrap(sources.first { $0.detection?.detection.label == "window" })
        let third = try XCTUnwrap(sources.first { $0.detection?.detection.label == "sink" })
        let a = try closeup(motor, rid, first.id, firstCloseup)
        let b = try closeup(motor, rid, manual.id, groupCloseup)
        try closeup(motor, other.id, "F-001", otherRoomCloseup)
        let firstCrop = try surface(motor, first.id, wallJob.photo)
        let survivorCrop = try surface(motor, survivor.id, wallJob.photo)
        let pair = PartPair(first.id, manual.id)
        XCTAssertTrue(book.updateRoom(pid, rid) {
            $0.pair = [first.id, manual.id]
            $0.decide(pair, .unknown)
            $0.decide(pair, .same)
            $0.applyType("Kontrolleret dør", to: [first.id])
            $0.changeSource(manual.id) { $0.note = "Bevar min note på den anden observation" }
            $0.changeSource(survivor.id) { $0.width = 93; $0.colorOverride = "Blå" }
        })
        try book.delete(.observation(pid, rid, first.id))
        let split = try XCTUnwrap(book.room(pid, rid))
        XCTAssertEqual(split.canonicalID(for: manual.id), manual.id)
        XCTAssertTrue(split.pair.isEmpty)
        XCTAssertTrue(split.identity?.decisions.isEmpty == true)
        XCTAssertNil(split.previousTypes[first.id])
        XCTAssertNil(book.photoResults[a.id])
        XCTAssertNil(book.photoResults[firstCrop.id])
        XCTAssertNotNil(book.photoResults[survivorCrop.id])
        XCTAssertEqual(try book.photoResults[wallJob.id]?.result.decode([Detection].self).map(\.index), [1])
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent(path(firstCloseup)).path))
        XCTAssertEqual(split.parts.first { $0.id == manual.id }?.note, "Bevar min note på den anden observation")

        XCTAssertTrue(book.updateRoom(pid, rid) { $0.decide(PartPair(manual.id, third.id), .same) })
        let canonical = try XCTUnwrap(book.room(pid, rid)?.canonicalID(for: manual.id))
        try book.delete(.registration(pid, rid, canonical))
        try launch()
        let remaining = try XCTUnwrap(book.room(pid, rid))
        XCTAssertEqual(remaining.allSources.map(\.id), [survivor.id])
        XCTAssertEqual(remaining.parts.first?.width, 93)
        XCTAssertEqual(remaining.parts.first?.colorOverride, "Blå")
        XCTAssertNil(book.photoResults[b.id])
        XCTAssertEqual(try Data(contentsOf: directory.appendingPathComponent(path(shared))), bytes)
        XCTAssertEqual(try Data(contentsOf: directory.appendingPathComponent(path(otherRoomCloseup))), bytes)
        XCTAssertEqual(book.nextPartID(prefix: "M"), "M-015")
        XCTAssertGreaterThan(book.nextPartID(prefix: "F"), third.id)
        let (snapshot, manifest) = try export(motor, pid)
        let evidence = try XCTUnwrap(snapshot.rooms.first { $0.roomId == rid })
        XCTAssertEqual(Set(evidence.photos.map(\.id)), [shared, otherWall])
        XCTAssertEqual(evidence.observations.filter { $0.result.schema == SurfaceEvidence.schema }.map(\.id), [survivorCrop.id])
        XCTAssertEqual(manifest.rooms.first?.parts.flatMap(\.sources).map(\.id), [survivor.id])
        XCTAssertTrue(manifest.rooms.first?.parts.first?.ocr.isEmpty == true)
        XCTAssertEqual(manifest.rooms.last?.parts.first?.photos.first?.photoID, otherRoomCloseup)
    }

    @MainActor
    func testPhotoColorFollowsTheDetectionWhenCoverPhotosChange() throws {
        let room = Room(name: "Vest"), first = UUID(), second = UUID()
        let project = Project(name: "Farver", rooms: [room])
        try seed(project)
        let a = try original(motor, room.id, first, ["door"], color: "Hvid")
        let b = try original(motor, room.id, second, ["radiator"], color: "Creme")
        try launch()
        let parts = try XCTUnwrap(book.room(project.id, room.id)?.parts)
        let door = try XCTUnwrap(parts.first { $0.detection?.photoID == first })
        let radiator = try XCTUnwrap(parts.first { $0.detection?.photoID == second })
        XCTAssertEqual(door.photoColor, "Hvid")
        XCTAssertTrue(book.updateRoom(project.id, room.id) {
            $0.changeSource(door.id) { $0.photo = b.photo.assetPath; $0.colorOverride = "Grøn" }
            $0.changeSource(radiator.id) { $0.photo = a.photo.assetPath }
        })
        try book.delete(.photo(project.id, room.id, first))
        try launch()
        let saved = try XCTUnwrap(book.room(project.id, room.id)?.parts)
        let edited = try XCTUnwrap(saved.first { $0.id == door.id })
        XCTAssertNil(edited.detection)
        XCTAssertNil(edited.photoColor)
        XCTAssertEqual(edited.photo, b.photo.assetPath)
        XCTAssertEqual(edited.visibleColor?.description, "Grøn · Angivet af registrant")
        let kept = try XCTUnwrap(saved.first { $0.id == radiator.id })
        XCTAssertNil(kept.photo)
        XCTAssertEqual(kept.detection?.photoID, second)
        XCTAssertEqual(kept.visibleColor?.description, "Creme · Foreslået fra foto")
    }

    @MainActor
    func testWallDeletionKeepsManualEditsAndOtherOriginalsWhileClearingProvenance() async throws {
        let wall = UUID(), keptWall = UUID(), detail = UUID(), editedDetail = UUID()
        let manual = part("M-001", photo: path(wall))
        let room = Room(name: "Loft", parts: [manual])
        let project = Project(name: "A", rooms: [room])
        let pid = project.id, rid = room.id
        try seed(project)
        let wallJob = try original(motor, rid, wall, ["sink", "window", "door"])
        _ = try original(motor, rid, keptWall, ["cabinet"])
        try launch()
        let sources = try XCTUnwrap(book.room(pid, rid)).allSources
        func source(_ label: String) throws -> Part { try XCTUnwrap(sources.first { $0.detection?.detection.label == label }) }
        let auto = try source("sink"), edited = try source("window"), pictured = try source("door"), kept = try source("cabinet")
        let detailJob = try closeup(motor, rid, pictured.id, detail)
        let cropJob = try surface(motor, pictured.id, detailJob.photo)
        try closeup(motor, rid, manual.id, editedDetail)
        XCTAssertTrue(book.updateRoom(pid, rid) { room in
            room.changeSource(edited.id) {
                $0.note = "Gem min måling"
                $0.name = "Vinduet mod gården"
                $0.width = 132
                $0.widthSource = "Målt med laser"
                $0.surface = .manual("Fyrretræ")
            }
            room.changeSource(manual.id) { $0.plateAnswer = "Egen afskrift" }
        })
        try book.delete(.photo(pid, rid, wall))
        let projected = try XCTUnwrap(book.room(pid, rid))
        XCTAssertNil(projected.canonicalID(for: auto.id))
        let saved = try XCTUnwrap(projected.parts.first { $0.id == edited.id })
        XCTAssertNil(saved.detection)
        XCTAssertNil(saved.photo)
        XCTAssertEqual(saved.kind, "Ukendt")
        XCTAssertEqual(saved.note, "Gem min måling")
        XCTAssertEqual(saved.name, "Vinduet mod gården")
        XCTAssertEqual(saved.width, 132)
        XCTAssertEqual(saved.widthSource, "Målt med laser")
        XCTAssertEqual(saved.surface?.value, "Fyrretræ")
        XCTAssertEqual(projected.parts.first { $0.id == kept.id }, kept)
        XCTAssertNil(projected.parts.first { $0.id == manual.id }?.photo)
        XCTAssertNotNil(projected.parts.first { $0.id == pictured.id })
        XCTAssertNil(book.photoResults[wallJob.id])
        XCTAssertNotNil(book.photoResults[detailJob.id])
        let staleChoice = SurfacePhoto(sourceID: pictured.id, url: directory.appendingPathComponent(path(wall)),
                                      photo: wallJob.photo, box: nil, label: "", isExample: false)
        do { _ = try await book.examine(staleChoice, crop: crop); XCTFail("Slettet foto kunne undersøges") } catch { }
        let fixture = try XCTUnwrap(Bundle.main.url(forResource: "plate", withExtension: "jpg"))
        do {
            try await book.ingest(Data(contentsOf: fixture), photoID: wall, projectID: pid, roomID: rid,
                                  metadata: PhotoCaptureMetadata(source: "Gentaget import"))
            XCTFail("Den gamle import genskabte fotoet")
        } catch { }
        XCTAssertTrue(book.updateRoom(pid, rid) { room in
            room.changeSource(pictured.id) {
                $0.surface = SurfaceDecision(value: "Træ", jobID: cropJob.id)
                $0.plateAnswer = "DK 3701"
                $0.plateConfirmationPhotoID = detail
            }
        })
        try book.delete(.photo(pid, rid, detail))
        try book.delete(.photo(pid, rid, editedDetail))
        XCTAssertFalse(book.updateRoom(pid, rid) {
            $0.changeSource(pictured.id) { $0.plateConfirmationPhotoID = detail; $0.plateAnswer = "Forældet svar" }
        })
        XCTAssertFalse(book.updateRoom(pid, rid) {
            $0.changeSource(pictured.id) { $0.surface = SurfaceDecision(value: "Træ", jobID: cropJob.id) }
        })
        XCTAssertFalse(book.updateRoom(pid, rid) { $0.changeSource(manual.id) { $0.photo = self.path(wall) } })
        XCTAssertTrue(book.updateRoom(pid, rid) { $0.changeSource(manual.id) { $0.note = "En ny note" } })
        try launch()
        let remaining = try XCTUnwrap(book.room(pid, rid))
        let prior = try XCTUnwrap(remaining.parts.first { $0.id == pictured.id })
        XCTAssertNil(prior.surface)
        XCTAssertNil(prior.plateAnswer)
        XCTAssertNil(prior.plateConfirmationPhotoID)
        XCTAssertEqual(remaining.parts.first { $0.id == manual.id }?.plateAnswer, "Egen afskrift")
        XCTAssertEqual(remaining.parts.first { $0.id == edited.id }?.surface?.value, "Fyrretræ")
        let (snapshot, manifest) = try export(motor, pid)
        XCTAssertEqual(snapshot.rooms.first?.photos.map(\.id), [keptWall])
        XCTAssertTrue(manifest.rooms[0].parts.flatMap(\.ocr).isEmpty)
        XCTAssertEqual(Set(manifest.rooms[0].parts.flatMap(\.photos).compactMap(\.photoID)), [keptWall])
    }

    @MainActor
    func testSharedExampleUnlinksOnlyThisSourceAndItsCrop() async throws {
        let name = "radiator-door"
        var a = part("R-001", photo: name)
        a.platePhoto = true
        let b = part("R-002", photo: name)
        let room = Room(name: "Vest", parts: [a, b])
        let project = Project(name: "B", rooms: [room])
        let pid = project.id, rid = room.id
        try seed(project)
        let id = SurfacePhoto.fixtureID(room: rid, name: name)
        var task = SurfaceModel.task
        task.input = try MotorPayload(schema: SurfaceRequest.schema, value: SurfaceRequest(sourceID: a.id, crop: crop))
        let photo = try XCTUnwrap(motor.captureOriginal(bytes, photoID: id, roomID: rid, fileExtension: "jpg",
                                                        contentType: "public.jpeg", tasks: [task]).first?.photo)
        let aCrop = try surface(motor, a.id, photo)
        let bCrop = try surface(motor, b.id, photo)
        let closeupID = UUID()
        let otherPhoto = try closeup(motor, rid, a.id, closeupID)
        let otherCrop = try surface(motor, a.id, otherPhoto.photo)
        try launch()
        let example = try XCTUnwrap(book.surfacePhotos(room: room, sources: [a]).first(where: \.isExample))
        XCTAssertTrue(book.updateRoom(pid, rid) {
            $0.changeSource(a.id) { $0.surface = SurfaceDecision(value: "Træ", jobID: aCrop.id) }
            $0.changeSource(b.id) { $0.surface = SurfaceDecision(value: "Metal", jobID: bCrop.id) }
        })
        try book.delete(.examplePhoto(pid, rid, a.id, name))
        try book.delete(.examplePhoto(pid, rid, a.id, "plate"))
        let sources = try XCTUnwrap(book.room(pid, rid)).parts
        XCTAssertNil(sources[0].photo)
        XCTAssertNil(sources[0].surface)
        XCTAssertFalse(sources[0].platePhoto)
        XCTAssertEqual(sources[1].surface?.jobID, bCrop.id)
        XCTAssertEqual(sources[1].photo, name)
        XCTAssertNil(book.photoResults[aCrop.id])
        XCTAssertNotNil(book.photoResults[bCrop.id])
        XCTAssertNotNil(book.photoResults[otherCrop.id])
        XCTAssertTrue(FileManager.default.fileExists(atPath: example.url.path))
        XCTAssertFalse(book.updateRoom(pid, rid) { $0.changeSource(a.id) { $0.photo = name } })
        do { _ = try await book.examine(example, crop: crop); XCTFail("Slettet eksempel blev genoprettet") } catch { }
        let (_, delivery) = try export(motor, pid)
        let records = try XCTUnwrap(delivery.rooms.first?.parts)
        XCTAssertEqual(Set(records[0].photos.compactMap(\.photoID)), [closeupID])
        XCTAssertTrue(records[1].photos.contains { $0.path == "fotos/radiator-door.jpg" })
        try launch()
        try book.delete(.examplePhoto(pid, rid, b.id, name))
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent(photo.assetPath).path))
        XCTAssertNotNil(book.photoResults[otherCrop.id])
        XCTAssertTrue(FileManager.default.fileExists(atPath: example.url.path))
    }

    @MainActor
    func testGeometryRemovalIsScopedToEpochAndSurvivesRefinementAndReopen() throws {
        let room = Room(name: "Scannet")
        let project = Project(name: "C", rooms: [room])
        try seed(project)
        let pid = project.id, rid = room.id
        let epoch = UUID(), door = UUID(), window = UUID()
        func surface(_ id: UUID, _ label: String, _ x: Float) -> ScanSurface {
            var transform = matrix_identity_float4x4
            transform.columns.3.x = x
            return ScanSurface(id: id, category: label, parentID: nil, confidence: "high",
                               dimensionsMeters: SIMD3(1, 2, 0), transform: transform.columnMajor, isCurved: false)
        }
        let surfaces = [surface(door, "door", 0), surface(window, "window", 3)]
        func scan(_ epochID: UUID, _ items: [ScanSurface]) -> RoomGeometry {
            RoomGeometry(schema: "roomplan-surfaces/1", epochID: epochID, roomID: rid, updatedAt: Date(), surfaces: items)
        }
        try launch()
        try book.saveRoomGeometry(scan(epoch, surfaces), projectID: pid)
        let proposed = try XCTUnwrap(book.room(pid, rid)).parts
        let deleted = try XCTUnwrap(proposed.first { $0.geometry?.surfaceID == door })
        let other = try XCTUnwrap(proposed.first { $0.geometry?.surfaceID == window })
        XCTAssertTrue(book.updateRoom(pid, rid) { $0.changeSource(other.id) { $0.note = "Registranten har rettet vinduet" } })
        try book.delete(.registration(pid, rid, deleted.id))
        try book.saveRoomGeometry(scan(epoch, surfaces), projectID: pid)
        try launch()
        XCTAssertEqual(book.room(pid, rid)?.parts.map(\.id), [other.id])
        let secondEpoch = UUID()
        try book.saveRoomGeometry(scan(secondEpoch, [surfaces[0]]), projectID: pid)
        try launch()
        let remaining = try XCTUnwrap(book.room(pid, rid))
        XCTAssertEqual(remaining.parts.count, 2)
        XCTAssertEqual(remaining.parts.first { $0.id == other.id }?.note, "Registranten har rettet vinduet")
        XCTAssertFalse(remaining.allSources.contains { $0.geometry?.surfaceID == door && $0.geometry?.epochID == epoch })
        XCTAssertTrue(remaining.parts.contains { $0.geometry?.surfaceID == door && $0.geometry?.epochID == secondEpoch })
        let (_, manifest) = try export(motor, pid)
        XCTAssertFalse(manifest.rooms[0].parts.flatMap(\.sources).contains { $0.id == deleted.id })
    }

    @MainActor
    func testDeletedRoomsPreserveHighestRemovedGroupedAndExcludedPartNumbersAcrossRelaunch() throws {
        let room = Room(name: "Vest", parts: [part("M-999"), part("G-002"), part("G-023"),
                                              part("F-055"), part("R-015"), part("Privat navn-004")])
        let other = Room(name: "Øst", parts: [part("M-003"), part("G-004"), part("R-001")])
        let project = Project(name: "Feltbog", rooms: [room, other], isExample: true)
        let pid = project.id
        try seed(project)
        try launch()
        XCTAssertTrue(book.updateRoom(pid, room.id) {
            $0.decide(PartPair("G-002", "G-023"), .same)
            $0.excludeSource("F-055", excluded: true)
        })
        try book.delete(.registration(pid, room.id, "M-999"))
        try launch()
        let saved = try XCTUnwrap(book.room(pid, room.id))
        XCTAssertEqual(saved.canonicalID(for: "G-023"), "G-002")
        XCTAssertNil(saved.canonicalID(for: "F-055"))
        XCTAssertEqual(saved.retiredPartNumbers, ["M": 999])
        try book.delete(.room(pid, room.id))
        XCTAssertEqual(book.room(pid, other.id)?.parts.map(\.id), other.parts.map(\.id))
        XCTAssertEqual(book.nextPartID(prefix: "M"), "M-1000")
        try book.delete(.room(pid, other.id))
        try launch()
        let empty = try XCTUnwrap(book.project(pid))
        XCTAssertTrue(empty.rooms.isEmpty)
        XCTAssertEqual(empty.retiredPartNumbers, ["M": 999, "G": 23, "F": 55, "R": 15])

        let replacement = try XCTUnwrap(book.startRoom(pid))
        book.addExamples(pid, replacement)
        let manual = part(book.nextPartID(prefix: "M"))
        XCTAssertTrue(book.updateRoom(pid, replacement) { $0.parts.append(manual) })
        let door = ScanSurface(id: UUID(), category: "door", parentID: nil, confidence: "high",
                               dimensionsMeters: SIMD3(1, 2, 0), transform: matrix_identity_float4x4.columnMajor, isCurved: false)
        try book.saveRoomGeometry(RoomGeometry(schema: "roomplan-surfaces/1", epochID: UUID(), roomID: replacement,
                                               updatedAt: Date(), surfaces: [door]), projectID: pid)
        _ = try original(motor, replacement, UUID(), ["sink"])
        try launch()
        let created = try XCTUnwrap(book.room(pid, replacement))
        XCTAssertEqual(Set(created.allSources.map(\.id)), ["M-1000", "G-024", "F-056", "R-016", "R-017"])
    }

    @MainActor
    func testRoomAndFinalProjectDeletionRetireAllDescendantsAcrossRelaunch() throws {
        let a = Room(name: "Rum 1", parts: [part("M-001")]), b = Room(name: "Rum 3", parts: [part("M-001")])
        let c = Room(name: "Rum 2")
        let project = Project(name: "Feltbog", rooms: [a, b, c])
        try seed(project)
        let selected = UUID(), kept = UUID()
        let erasedJob = try closeup(motor, a.id, "M-001", selected)
        let keptJob = try closeup(motor, b.id, "M-001", kept)
        try launch()
        try book.delete(.room(project.id, a.id))
        XCTAssertNil(book.photoJobs[a.id])
        XCTAssertNil(book.photoResults[erasedJob.id])
        XCTAssertNotNil(book.photoResults[keptJob.id])
        let newRoom = try XCTUnwrap(book.startRoom(project.id))
        XCTAssertEqual(book.room(project.id, newRoom)?.name, "Rum 4")
        try launch()
        XCTAssertNil(book.room(project.id, a.id))
        let (snapshot, _) = try export(motor, project.id)
        XCTAssertEqual(Set(snapshot.rooms.map(\.roomId)), [b.id, c.id, newRoom])
        XCTAssertEqual(snapshot.rooms.flatMap(\.photos).map(\.id), [kept])
        try book.delete(.project(project.id))
        XCTAssertTrue(book.photoJobs.isEmpty)
        XCTAssertTrue(book.photoResults.isEmpty)
        try launch()
        XCTAssertTrue(book.projects.isEmpty)
        XCTAssertTrue(try motor.jobs(roomID: b.id).isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent(path(kept)).path))
    }

    @MainActor
    func testConcurrentImportAndDeletionKeepOtherRoomsJobAndPreventLateCloseup() async throws {
        let owner = part("M-001")
        let a = Room(name: "A", parts: [owner]), b = Room(name: "B", parts: [owner])
        let project = Project(name: "Samtidige fotos", rooms: [a, b])
        try seed(project)
        try launch()
        let fixture = try XCTUnwrap(Bundle.main.url(forResource: "plate", withExtension: "jpg"))
        let image = try Data(contentsOf: fixture)
        let deletedID = UUID(), keptID = UUID()
        func capture(_ room: Room, _ id: UUID) async throws {
            try await book.ingest(image, photoID: id, projectID: project.id, roomID: room.id, partID: owner.id,
                                  metadata: PhotoCaptureMetadata(source: "Kamera"))
        }
        let removed = Task { try await capture(a, deletedID) }
        let kept = Task { try await capture(b, keptID) }
        await Task.yield()
        try book.delete(.observation(project.id, a.id, owner.id))
        // A newly registered part cannot acquire the deleted source's ID while capture is suspended.
        let replacement = part(book.nextPartID(prefix: "M"))
        XCTAssertNotEqual(replacement.id, owner.id)
        XCTAssertTrue(book.updateRoom(project.id, a.id) { $0.parts.append(replacement) })
        _ = await removed.result
        try await kept.value
        XCTAssertTrue(try motor.jobs(roomID: a.id).isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent(path(deletedID)).path))
        let remaining = try XCTUnwrap(motor.jobs(roomID: b.id).first)
        XCTAssertEqual(remaining.photo.id, keptID)
        XCTAssertEqual(remaining.state, .done)
    }
}
