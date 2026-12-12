import XCTest
@testable import UNBUILT

final class SurfaceAnalysisTests: XCTestCase {
    @MainActor
    func testReanalysisKeepsEarlierAnswerAndFinishesPendingCropWithActualRevision() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let motor = try LocalMotor(directory: directory)
        let source = Fixtures.radiators()[0]
        let room = Room(name: "Vest", parts: [source])
        let project = Project(name: "Skole", rooms: [room])
        _ = try motor.saveCatalogue([project], imagePackReady: false, expectedRevision: 0)
        let name = try XCTUnwrap(source.photo)
        let photoID = SurfacePhoto.fixtureID(room: room.id, name: name)
        let original = try XCTUnwrap(Bundle.main.url(forResource: name, withExtension: "jpg"))
        let image = try OriginalImage.thumbnail(original, maxSize: SurfaceCrop.maxDimension)
        let center = try XCTUnwrap(SurfaceCrop.select(in: image, box: nil))
        let moved = try XCTUnwrap(SurfaceCrop.select(in: image, box: nil, at: CGPoint(x: 0.66, y: 0.59)))
        func request(_ crop: SurfaceCrop) throws -> MotorPayload {
            try MotorPayload(schema: SurfaceRequest.schema, value: SurfaceRequest(sourceID: source.id, crop: crop))
        }
        let prior = PhotoTask(task: SurfaceModel.task.task, revision: "apple-dms46-v1/coreml-1", input: try request(center))
        try motor.captureOriginal(Data(contentsOf: original), photoID: photoID, roomID: room.id, fileExtension: "jpg",
                                  contentType: "public.jpeg", tasks: [prior])
        let job = try XCTUnwrap(motor.claim(task: prior.task))
        let earlier = SurfaceEvidence(id: job.id, sourceID: source.id, photoID: photoID, path: job.photo.assetPath,
                                      crop: center, revision: prior.revision,
                                      materials: [.init(taxonomyID: 13, name: "Tekstil", coverage: 0.7),
                                                  .init(taxonomyID: 26, name: "Metal", coverage: 0.3)])
        try motor.complete(job, result: MotorPayload(schema: SurfaceEvidence.schema, value: earlier))
        let pending = try motor.enqueue(job.photo, task: prior.task, revision: prior.revision, input: request(moved))
        let book = FieldBook(openMotor: { motor }, legacyDefaults: nil)
        let selection = SurfaceDecision(value: "Tekstil", jobID: earlier.id)
        XCTAssertTrue(book.updateRoom(project.id, room.id) { $0.changeSource(source.id) { $0.surface = selection } })
        try await book.resumePhotos()
        let completed = try XCTUnwrap(book.photoJobs[room.id]?.first { $0.id == pending.id })
        XCTAssertEqual(completed.requestedRevision, prior.revision)
        XCTAssertEqual(completed.revision, SurfaceModel.task.revision)
        XCTAssertEqual(completed.state, .done)
        let choice = try XCTUnwrap(book.surfacePhotos(room: room, sources: [source]).first)
        let fresh = try await book.examine(choice, crop: center)
        XCTAssertNotEqual(fresh.id, earlier.id)
        XCTAssertEqual(fresh.revision, SurfaceModel.task.revision)
        let reloaded = try XCTUnwrap(book.room(project.id, room.id)?.parts.first)
        XCTAssertEqual(reloaded.surface, selection)
        let evidence = book.surfaceEvidence(roomID: room.id, sources: [reloaded])
        XCTAssertEqual(evidence.count, 3)
        XCTAssertEqual(evidence.first { $0.id == pending.id }?.revision, SurfaceModel.task.revision)
        let passport = SurfacePassport(source: reloaded, evidence: evidence)
        XCTAssertEqual(passport.reference, earlier)
        XCTAssertEqual(passport.confirmedTaxonomyID, 13)
        XCTAssertTrue(passport.description(of: earlier).hasPrefix("Bekræftet forslag · Tekstil"))
        XCTAssertTrue(passport.description(of: earlier).contains("Andre billedforslag · Metal"))
        XCTAssertTrue(passport.description(of: fresh).hasPrefix("Billedforslag"))
    }

    @MainActor
    func testAlternativeAndManualDecisionsInSourcePassportAndArchive() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let motor = try LocalMotor(directory: directory)
        let source = Fixtures.radiators()[0]
        let main = Part(id: "M-001", name: "Varmekilde", wall: "", position: "", kind: "Radiator", condition: "God")
        let room = Room(name: "Vest", parts: [main, source])
        let project = Project(name: "Skole", rooms: [room])
        _ = try motor.saveCatalogue([project], imagePackReady: false, expectedRevision: 0)
        let book = FieldBook(openMotor: { motor }, legacyDefaults: nil)
        XCTAssertTrue(book.updateRoom(project.id, room.id) { $0.decide(PartPair(main.id, source.id), .same) })
        let choice = try XCTUnwrap(book.surfacePhotos(room: room, sources: [source]).first)
        let image = try OriginalImage.thumbnail(choice.url, maxSize: SurfaceCrop.maxDimension)
        let result = try await book.examine(choice, crop: XCTUnwrap(SurfaceCrop.select(in: image, box: nil)))
        let first = try XCTUnwrap(result.materials.first)
        let other = try XCTUnwrap(result.materials.last)
        #if targetEnvironment(simulator)
        XCTAssertNotEqual(first, other)
        XCTAssertEqual(other.taxonomyID, 26)
        XCTAssertLessThan(other.coverage, 0.01)
        #endif
        let selected = result.decision(for: other)

        for decision in [selected, .manual("  Lakeret metal  "), .manual("   ")] {
            XCTAssertTrue(book.updateRoom(project.id, room.id) { $0.changeSource(source.id) { $0.surface = decision } })
            let staging = directory.appendingPathComponent(UUID().uuidString + ".partial")
            let snapshot = try motor.beginExport(projectID: project.id, roomID: room.id, staging: staging)
            var fixtures = [String: ExportFixture]()
            let manifest = try ExportPackage.manifest(from: snapshot, registeredBy: "", fixtures: &fixtures)
            let reports = try ExportPackage.reports(manifest, snapshot: snapshot, roomID: room.id)
            let file = try XCTUnwrap(reports.navigation.first { $0.path.hasSuffix("/dele/M-001.json") })
            struct Passport: Decodable {
                struct Source: Decodable { let id: String, visibleSurface: SurfacePassport }
                let sources: [Source]
            }
            let sources = try JSONDecoder().decode(Passport.self, from: Data(file.content.utf8)).sources
            XCTAssertEqual(sources.first { $0.id == main.id }?.visibleSurface.suggestions, [])
            let surface = try XCTUnwrap(sources.first { $0.id == source.id }?.visibleSurface)
            XCTAssertEqual(surface.sourceID, source.id)
            XCTAssertEqual(surface.suggestions, [result])
            XCTAssertEqual(surface.value, decision.value)
            XCTAssertEqual(surface.status, decision.status)
            XCTAssertEqual(surface.confirmedJobID, decision.jobID)
            XCTAssertEqual(surface.confirmedTaxonomyID, decision == selected ? other.taxonomyID : nil)
            for report in [reports.csv, reports.html] {
                XCTAssertTrue(report.contains(surface.summary))
                XCTAssertTrue(report.contains(surface.status))
                XCTAssertTrue(report.contains(result.photoID.uuidString))
                XCTAssertTrue(report.contains(result.crop.description))
                XCTAssertTrue(report.contains(first.description))
                XCTAssertTrue(report.contains(other.description))
                if first != other { XCTAssertFalse(report.contains("Bekræftet forslag · " + first.name)) }
                XCTAssertEqual(report.contains("Bekræftet forslag · " + other.name), decision == selected)
                XCTAssertEqual(report.contains("Andre billedforslag · " + first.name), first != other && decision == selected)
            }
            let zip = staging.deletingPathExtension().appendingPathExtension("zip")
            try motor.finishExport(staging: staging, destination: zip, reports: reports, fixtures: Array(fixtures.values))
            let bytes = try Data(contentsOf: zip)
            for content in [reports.csv, reports.html, file.content] { XCTAssertNotNil(bytes.range(of: Data(content.utf8))) }
            XCTAssertNotNil(try bytes.range(of: Data(contentsOf: choice.url)))
        }
    }

    @MainActor
    func testSurfaceEvidenceConfirmationAndExport() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        func open() -> FieldBook {
            FieldBook(openMotor: { try LocalMotor(directory: directory) }, legacyDefaults: nil)
        }
        let photoID = UUID(), rid = UUID()
        let manual = Part(id: "M-001", name: "Registreret del", wall: "", position: "", kind: "Radiator",
                          condition: "Ikke vurderet")
        let unpictured = Part(id: "M-002", name: "Skab", wall: "", position: "", kind: "Skab",
                              condition: "Ikke vurderet")
        let project = Project(name: "Materialepas", rooms: [Room(id: rid, name: "Vest", parts: [manual, unpictured])])
        let fixture = try XCTUnwrap(Bundle.main.url(forResource: "music-room", withExtension: "jpg"))
        let box = CGRect(x: 0.24, y: 0.49, width: 0.22, height: 0.27)
        do {
            let motor = try LocalMotor(directory: directory)
            _ = try motor.saveCatalogue([project], imagePackReady: false, expectedRevision: 0)
            try motor.captureOriginal(Data(contentsOf: fixture), photoID: photoID, roomID: rid, fileExtension: "jpg",
                                      contentType: "public.jpeg", tasks: [PhotoAnalysis.detectionTask])
            let job = try XCTUnwrap(motor.claim(task: PhotoAnalysis.detectionTask.task))
            let detection = Detection(index: 0, label: "radiator", confidence: 0.9, box: box)
            try motor.complete(job, result: MotorPayload(schema: PhotoAnalysis.detectionsSchema, value: [detection]))
        }

        let accepted: SurfaceEvidence
        do {
            let book = open()
            var room = try XCTUnwrap(book.room(project.id, rid))
            let source = try XCTUnwrap(room.parts.first { $0.detection?.photoID == photoID })
            let pair = PartPair(manual.id, source.id)
            XCTAssertTrue(book.updateRoom(project.id, rid) { $0.decide(pair, .same) })
            room = try XCTUnwrap(book.room(project.id, rid))
            let members = room.sources(for: manual.id)
            XCTAssertEqual(Set(members.map(\.id)), [manual.id, source.id])
            XCTAssertTrue(book.surfaceEvidence(roomID: rid, sources: members).isEmpty)
            let choice = try XCTUnwrap(book.surfacePhotos(room: room, sources: members).first)
            XCTAssertEqual(choice.sourceID, source.id)
            let image = try OriginalImage.thumbnail(choice.url, maxSize: SurfaceCrop.maxDimension)
            let crop = try XCTUnwrap(SurfaceCrop.select(in: image, box: choice.box))
            let detectionRect = CGRect(x: box.minX * CGFloat(image.width), y: box.minY * CGFloat(image.height),
                                       width: box.width * CGFloat(image.width), height: box.height * CGFloat(image.height))
            XCTAssertTrue(detectionRect.contains(crop.rect))
            accepted = try await book.examine(choice, crop: crop)
            XCTAssertEqual(accepted.photoID, photoID)
            XCTAssertEqual(accepted.sourceID, source.id)
            XCTAssertEqual(accepted.crop, crop)
            XCTAssertEqual(accepted.revision, SurfaceModel.task.revision)
            let first = try XCTUnwrap(accepted.materials.first)
            XCTAssertTrue((1...3).contains(accepted.materials.count))
            XCTAssertTrue(accepted.materials.allSatisfy { $0.coverage > 0 && $0.coverage <= 1 })
            // The upstream TorchScript model on these preprocessed pixels yields class 13 (fabric).
            // This checks the model/input/label wiring, not the physical material of the radiator.
            XCTAssertEqual(first.taxonomyID, 13)
            XCTAssertGreaterThan(first.coverage, 0.8)
            XCTAssertTrue(SurfaceModel.classes.contains { $0.0 == first.taxonomyID && $0.1 == first.name })
            XCTAssertNil(book.room(project.id, rid)?.allSources.first { $0.id == source.id }?.surface)
            XCTAssertEqual(SurfacePassport(source: source, evidence: [accepted]).status, "Afventer bekræftelse")

            XCTAssertTrue(book.updateRoom(project.id, rid) {
                $0.changeSource(source.id) { $0.surface = .init(value: first.name, jobID: accepted.id) }
                $0.changeSource(unpictured.id) { $0.surface = .manual("  Olieret træ  ") }
            })
            let repeated = try await book.examine(choice, crop: crop)
            XCTAssertEqual(repeated.id, accepted.id)
            let nextCrop = try XCTUnwrap(SurfaceCrop.select(in: image, box: choice.box, at: CGPoint(x: 0, y: 0)))
            XCTAssertNotEqual(crop, nextCrop)
            XCTAssertTrue(detectionRect.contains(nextCrop.rect))
            let second = try await book.examine(choice, crop: nextCrop)
            XCTAssertNotEqual(second.id, accepted.id)
            XCTAssertEqual(book.room(project.id, rid)?.allSources.first { $0.id == source.id }?.surface?.jobID, accepted.id)
        }
        do {
            let book = open()
            XCTAssertNil(book.storageError)
            let room = try XCTUnwrap(book.room(project.id, rid))
            let members = room.sources(for: manual.id)
            let source = try XCTUnwrap(members.first { $0.id == accepted.sourceID })
            XCTAssertEqual(source.surface?.status, "Bekræftet af registrant")
            XCTAssertEqual(source.surface?.value, accepted.materials.first?.name)
            XCTAssertEqual(book.surfaceEvidence(roomID: rid, sources: members).count, 2)
            let motor = try XCTUnwrap(book.motor)
            let snapshot = try motor.beginExport(projectID: project.id, roomID: rid, staging: directory.appendingPathComponent("test.partial"))
            var fixtures: [String: ExportFixture] = [:]
            let manifest = try ExportPackage.manifest(from: snapshot, registeredBy: "Test", fixtures: &fixtures)
            let record = try XCTUnwrap(manifest.rooms.first?.parts.first { $0.part.id == manual.id })
            let passport = try XCTUnwrap(record.surfaces?.first { $0.sourceID == source.id })
            XCTAssertEqual(passport.confirmedJobID, accepted.id)
            XCTAssertEqual(passport.suggestions.first { $0.id == accepted.id }, accepted)
            XCTAssertTrue(record.photos.contains { $0.photoID == photoID && $0.observationID == source.id })
            let manualRecord = try XCTUnwrap(manifest.rooms.first?.parts.first { $0.part.id == unpictured.id })
            XCTAssertEqual(manualRecord.surfaces?.first?.value, "Olieret træ")
            XCTAssertEqual(manualRecord.surfaces?.first?.status, "Angivet af registrant")
            XCTAssertTrue(book.surfacePhotos(room: room, sources: [unpictured]).isEmpty)
            let reports = try ExportPackage.reports(manifest, snapshot: snapshot, roomID: rid)
            for report in [reports.csv, reports.html] {
                for text in [photoID.uuidString, accepted.crop.description, accepted.revision, "Bekræftet af registrant", "Olieret træ"] {
                    XCTAssertTrue(report.contains(text), text)
                }
            }
            let json = try JSONDecoder().decode(ExportPackage.Manifest.self, from: Data(reports.json.utf8))
            XCTAssertEqual(json.rooms.first?.parts.first { $0.part.id == manual.id }?.surfaces?.last?.confirmedJobID, accepted.id)
            let zip = try ExportPackage.create(motor: motor, projectID: project.id, roomID: rid)
            defer { try? FileManager.default.removeItem(at: zip.deletingLastPathComponent()) }
            XCTAssertTrue(FileManager.default.fileExists(atPath: zip.path))
            let attachment = XCTAttachment(string: [accepted.revision, accepted.crop.description, accepted.description].joined(separator: "\n"))
            attachment.name = "DMS46 – første udsnit"
            attachment.lifetime = .keepAlways
            add(attachment)

            XCTAssertTrue(book.updateRoom(project.id, rid) {
                $0.splitSource(source.id)
                $0.changeSource(source.id) { $0.surface = .manual("") }
            })
        }
        let reopened = open()
        let room = try XCTUnwrap(reopened.room(project.id, rid))
        let split = try XCTUnwrap(room.parts.first { $0.id == accepted.sourceID })
        XCTAssertEqual(split.surface?.status, "Angivet som ukendt")
        XCTAssertNil(split.surface?.value)
        XCTAssertEqual(reopened.surfaceEvidence(roomID: rid, sources: [split]).count, 2)
        XCTAssertTrue(reopened.surfaceEvidence(roomID: rid, sources: room.sources(for: manual.id)).isEmpty)
    }
}
