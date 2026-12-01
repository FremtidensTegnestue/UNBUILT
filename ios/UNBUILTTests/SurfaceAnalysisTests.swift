import XCTest
@testable import UNBUILT

final class SurfaceAnalysisTests: XCTestCase {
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
