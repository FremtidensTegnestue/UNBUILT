import XCTest
import CoreImage
import CoreML
import ImageIO
import UniformTypeIdentifiers
@testable import UNBUILT

final class ExportTests: XCTestCase {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: directory.path) { try FileManager.default.removeItem(at: directory) }
    }

    private func imageBytes(_ type: UTType) throws -> Data {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "radiator-door", withExtension: "jpg"))
        let image = try OriginalImage.thumbnail(url, maxSize: 64)
        return try encode(image, as: type)
    }

    private func encode(_ image: CGImage, as type: UTType, orientation: CGImagePropertyOrientation = .up) throws -> Data {
        let bytes = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(bytes, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, [kCGImagePropertyOrientation: orientation.rawValue] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        XCTAssertEqual(try OriginalImage.type(bytes as Data), type)
        return bytes as Data
    }

    func testAnalysisWarningsAndUnmatchedOriginalsInProjectAndRoomZIPs() throws {
        let motor = try LocalMotor(directory: directory)
        let clean = Room(name: "Kontor"), failed = Room(name: "Depot"), waiting = Room(name: "Gang")
        let project = Project(name: "Værksted", rooms: [clean, failed, waiting])
        _ = try motor.saveCatalogue([project], imagePackReady: false, expectedRevision: 0)
        let task = PhotoAnalysis.detectionTask
        let empty = try MotorPayload(schema: PhotoAnalysis.detectionsSchema, value: [Detection]())
        func capture(_ room: Room, _ type: UTType) throws -> PhotoJob {
            let jobs = try motor.captureOriginal(imageBytes(type), photoID: UUID(), roomID: room.id,
                                                 fileExtension: XCTUnwrap(type.preferredFilenameExtension),
                                                 contentType: type.identifier, tasks: [task])
            return try XCTUnwrap(jobs.first)
        }
        let completed = try capture(clean, .png)
        try motor.complete(XCTUnwrap(motor.claim(task: task.task)), result: empty)
        let interrupted = try capture(failed, .heic)
        try motor.fail(XCTUnwrap(motor.claim(task: task.task)), error: "Afbrudt analyse")
        _ = try capture(waiting, .jpeg)
        let running = try XCTUnwrap(motor.claim(task: task.task))
        let pending = try capture(waiting, .png)
        let book = FieldBook(openMotor: { motor }, legacyDefaults: nil)

        for id in [nil, Optional(clean.id)] {
            let version = DeliveryVersion(book: book, projectID: project.id, roomID: id)
            let zip = try ExportPackage.create(motor: motor, projectID: project.id, roomID: id, matching: version)
            defer { try? FileManager.default.removeItem(at: zip.deletingLastPathComponent()) }
            let attachment = XCTAttachment(contentsOfFile: zip)
            attachment.name = id == nil ? "Fotoanalyse-projekt.zip" : "Fotoanalyse-kontor.zip"
            attachment.lifetime = .keepAlways
            add(attachment)

            let snapshot = try motor.beginExport(projectID: project.id, roomID: id,
                                                 staging: directory.appendingPathComponent(UUID().uuidString))
            if id == nil {
                // Later job transitions must not change either frozen report.
                try motor.complete(running, result: empty)
                try motor.retry(interrupted.id)
            }
            var fixtures: [String: ExportFixture] = [:]
            let manifest = try ExportPackage.manifest(from: snapshot, registeredBy: "", fixtures: &fixtures)
            let reports = try ExportPackage.reports(manifest, snapshot: snapshot, roomID: id)
            let archive = try Data(contentsOf: zip)
            // Stored ZIP entries are byte-for-byte copies of the reports and originals.
            XCTAssertNotNil(archive.range(of: Data(reports.html.utf8)))
            XCTAssertNotNil(archive.range(of: Data(reports.json.utf8)))
            let decoded = try JSONDecoder().decode(ExportPackage.Manifest.self, from: Data(reports.json.utf8))
            XCTAssertEqual(decoded.photoAnalysis, version.analysis)
            XCTAssertEqual(decoded.rooms.first?.photoAnalysis?.done, 1)
            XCTAssertNil(decoded.rooms.first?.photoAnalysis?.warning)
            XCTAssertEqual(decoded.rooms.flatMap(\.originals).count, id == nil ? 4 : 1)
            XCTAssertTrue(decoded.rooms.flatMap(\.parts).isEmpty)
            for job in [completed, interrupted, pending, running] {
                let path = job.photo.assetPath
                let included = id == nil || job.photo.roomID == id
                XCTAssertEqual(reports.html.contains("href=\"\(path)\""), included)
                XCTAssertEqual(archive.range(of: Data(path.utf8)) != nil, included)
                if included {
                    let original = try Data(contentsOf: motor.assetURL(for: path))
                    XCTAssertNotNil(archive.range(of: original))
                }
            }
            if id == nil {
                let warning = try XCTUnwrap(version.analysis.warning)
                XCTAssertEqual(warning, "1 fotoanalyse venter. 1 fotoanalyse er i gang. 1 fotoanalyse mislykkedes. Der kan mangle fund i oversigten.")
                XCTAssertTrue(reports.html.contains("<strong>Ved aflevering</strong> · " + warning))
                XCTAssertTrue(reports.html.contains("<details open><summary><span>Depot</span>"))
                XCTAssertTrue(reports.html.contains("<details open><summary><span>Gang</span>"))
                XCTAssertTrue(reports.html.contains("<h3>Øvrige rum</h3><details><summary><span>Kontor</span>"))
                XCTAssertEqual(decoded.rooms[1].photoAnalysis?.retryable, 1)
                XCTAssertEqual(decoded.rooms[2].photoAnalysis?.running, 1)
                XCTAssertEqual(decoded.rooms[2].photoAnalysis?.pending, 1)
            } else {
                XCTAssertNil(version.analysis.warning)
                XCTAssertFalse(reports.html.contains("Der kan mangle fund"))
                XCTAssertFalse(reports.json.contains(failed.id.uuidString))
            }
        }
    }

    func testUnreadableWallWithoutPartsLinksToAnOpenRoomAndItsOriginal() throws {
        let motor = try LocalMotor(directory: directory)
        let room = Room(name: "Vest")
        let project = Project(name: "Tomt rum", rooms: [Room(name: "Øst"), room])
        let task = PhotoAnalysis.detectionTask
        try motor.captureOriginal(imageBytes(.png), photoID: UUID(), roomID: room.id, fileExtension: "png",
                                  contentType: "public.png", tasks: [task])
        let job = try XCTUnwrap(motor.claim(task: task.task))
        try motor.complete(job, result: MotorPayload(schema: PhotoAnalysis.detectionsSchema, value: "raw-boxes"))
        let reports = try archivedReports(project, roomID: nil, motor: motor, name: "Analysefejl-uden-dele")
        XCTAssertTrue(reports.html.contains("Ingen dele registreret."))
        XCTAssertTrue(reports.html.contains("href=\"#analysis-rooms\">Se rum med forbehold og originalfotos</a>"))
        XCTAssertTrue(reports.html.contains("<h3 id=\"analysis-rooms\">Rum med forbehold</h3><details open><summary><span>Vest</span>"))
        XCTAssertTrue(reports.html.contains("<strong>1 analyse med forbehold</strong></summary>"))
        XCTAssertTrue(reports.html.contains("job \(job.id) kan ikke læses. <a href=\"\(job.photo.assetPath)\""))
        XCTAssertTrue(reports.html.contains("<h3>Øvrige rum</h3><details><summary><span>Øst</span>"))
    }

    @MainActor
    func testUnreadableResultsStayWithTheirOriginalsInProjectAndRoomZIPs() async throws {
        let motor = try LocalMotor(directory: directory)
        let part = Part(id: "M-001", name: "Ventil", wall: "", position: "", kind: "Ventil", condition: "God")
        let room = Room(name: "Vest", parts: [part]), clean = Room(name: "Øst")
        let project = Project(name: "Testbygning", rooms: [room, clean])
        _ = try motor.saveCatalogue([project], imagePackReady: true, expectedRevision: 0)
        let bytes = try imageBytes(.png)
        let metadata = try MotorPayload(schema: "field-photo/1", value: PhotoCaptureMetadata(source: "Fotos", wall: "Nord"))
        func capture(_ room: Room, task: PhotoTask, payload: MotorPayload, owner: String? = nil) throws -> PhotoObservation {
            try motor.captureOriginal(bytes, photoID: UUID(), roomID: room.id, partID: owner, fileExtension: "png",
                                      contentType: "public.png", metadata: metadata, tasks: [task])
            return try motor.complete(XCTUnwrap(motor.claim(task: task.task)), result: payload)
        }
        let wall = try capture(room, task: PhotoAnalysis.detectionTask,
                               payload: MotorPayload(schema: PhotoAnalysis.detectionsSchema, value: "raw-boxes"))
        let plate = try capture(room, task: PhotoAnalysis.ocrTask,
                                payload: MotorPayload(schema: PhotoAnalysis.textSchema, value: "raw-ocr"), owner: part.id)
        let goodLines = [RecognizedLine(text: "Serie 452", confidence: 1, box: .zero)]
        let valid = try capture(room, task: PhotoAnalysis.ocrTask,
                                payload: MotorPayload(schema: PhotoAnalysis.textSchema, value: goodLines), owner: part.id)
        let future = try capture(room, task: PhotoAnalysis.ocrTask,
                                 payload: MotorPayload(schema: "nameplate-lines/2", value: "future-ocr"), owner: part.id)
        let empty = try capture(clean, task: PhotoAnalysis.detectionTask,
                                payload: MotorPayload(schema: PhotoAnalysis.detectionsSchema, value: [Detection]()))
        XCTAssertEqual(empty.job.latestPhotoSummary(observation: empty), "Ingen fund på seneste foto")
        let badCrop = SurfaceCrop(x: 0, y: 0, side: 10, imageWidth: 64, imageHeight: 40)
        let goodCrop = SurfaceCrop(x: 10, y: 0, side: 10, imageWidth: 64, imageHeight: 40)
        let book = FieldBook(openMotor: { motor }, legacyDefaults: nil) { job, _ in
            let request = try XCTUnwrap(job.input).decode(SurfaceRequest.self)
            if request.crop == badCrop { return try MotorPayload(schema: SurfaceEvidence.schema, value: "raw-surface") }
            let evidence = SurfaceEvidence(id: job.id, sourceID: request.sourceID, photoID: job.photo.id,
                                           path: job.photo.assetPath, crop: request.crop, revision: job.revision,
                                           materials: [.init(taxonomyID: 26, name: "Metal", coverage: 1)])
            return try MotorPayload(schema: SurfaceEvidence.schema, value: evidence)
        }
        let choice = try XCTUnwrap(book.surfacePhotos(room: room, sources: [part]).first { $0.photo.id == plate.job.photo.id })
        do {
            _ = try await book.examine(choice, crop: badCrop)
            XCTFail("Et ulæseligt udsnit må ikke vises som et resultat.")
        } catch {
            XCTAssertEqual(error.localizedDescription, book.unreadableSurface(for: choice, crop: badCrop)?.message)
        }
        let surfaceIssue = try XCTUnwrap(book.unreadableSurface(for: choice, crop: badCrop))
        XCTAssertNil(book.unreadableSurface(for: choice, crop: goodCrop))
        let surface = try await book.examine(choice, crop: goodCrop)
        XCTAssertTrue(book.updateRoom(project.id, room.id) { updated in
            updated.changeSource(part.id) {
                $0.photo = wall.job.photo.assetPath
                $0.surface = .manual("Stål")
                $0.plateAnswer = "Rettet nummer 453"
                $0.plateConfirmationPhotoID = plate.job.photo.id
            }
        })
        let reopened = FieldBook(openMotor: { motor }, legacyDefaults: nil)
        XCTAssertNil(reopened.storageError)
        XCTAssertEqual(reopened.lines(for: valid.job), goodLines)
        XCTAssertEqual(reopened.photoResults[future.id]?.analysis, .unsupported)
        XCTAssertEqual(reopened.unreadableSurface(for: choice, crop: badCrop), surfaceIssue)
        XCTAssertEqual(reopened.surfaceEvidence(roomID: room.id, sources: [part]), [surface])
        let issues = try [XCTUnwrap(wall.unreadable), XCTUnwrap(plate.unreadable), surfaceIssue]
        for scope in [nil, Optional(room.id), Optional(clean.id)] {
            let version = DeliveryVersion(book: reopened, projectID: project.id, roomID: scope)
            let zip = try ExportPackage.create(motor: motor, projectID: project.id, roomID: scope, matching: version)
            defer { try? FileManager.default.removeItem(at: zip.deletingLastPathComponent()) }
            let attachment = XCTAttachment(contentsOfFile: zip)
            attachment.name = "Analysefejl-" + zip.lastPathComponent
            attachment.lifetime = .keepAlways
            add(attachment)
            let archive = try Data(contentsOf: zip)
            let snapshot = try motor.beginExport(projectID: project.id, roomID: scope,
                                                 staging: directory.appendingPathComponent(UUID().uuidString))
            XCTAssertEqual(snapshot.deliveryVersion, version)
            var fixtures: [String: ExportFixture] = [:]
            let manifest = try ExportPackage.manifest(from: snapshot, registeredBy: "", fixtures: &fixtures)
            let reports = try ExportPackage.reports(manifest, snapshot: snapshot, roomID: scope)
            XCTAssertNotNil(archive.range(of: Data(reports.json.utf8)))
            let decoded = try JSONDecoder().decode(ExportPackage.Manifest.self, from: Data(reports.json.utf8))
            XCTAssertEqual(decoded.photoAnalysis, version.analysis)
            XCTAssertNil(decoded.rooms.first { $0.id == clean.id }?.photoAnalysis?.warning)
            for value in ["raw-boxes", "raw-ocr", "raw-surface", "future-ocr"] + issues.map(\.message) {
                XCTAssertEqual(archive.range(of: Data(value.utf8)) != nil, scope != clean.id, value)
            }
            if scope == clean.id {
                XCTAssertNil(version.analysis.warning)
                XCTAssertFalse(reports.json.contains(room.id.uuidString))
                XCTAssertFalse(reports.html.contains("analysis-rooms"))
                continue
            }
            XCTAssertEqual(version.analysis.unreadableResults, issues)
            XCTAssertEqual(version.analysis.retryable, 0)
            XCTAssertTrue(reports.html.contains("3 analyseresultater kan ikke læses."))
            XCTAssertTrue(reports.html.contains("<strong>3 analyser med forbehold</strong></summary>"))
            let affected = try XCTUnwrap(decoded.rooms.first { $0.id == room.id })
            XCTAssertEqual(affected.photoAnalysis?.unreadableResults, issues)
            XCTAssertEqual(affected.originals.count, 4)
            XCTAssertTrue(affected.originals.allSatisfy { $0.metadata == metadata })
            XCTAssertNotNil(archive.range(of: bytes))
            let record = try XCTUnwrap(affected.parts.first)
            XCTAssertEqual(record.ocr.map(\.lines), [goodLines])
            XCTAssertEqual(record.surfaces?.first?.suggestions, [surface])
            XCTAssertEqual(record.surfaces?.first?.value, "Stål")
            XCTAssertEqual(record.part.plateAnswer, "Rettet nummer 453")
            XCTAssertEqual(record.part.plateConfirmationPhotoID, plate.job.photo.id)
        }

        // A bad analysis must never relax the ownership or existence checks on original files.
        XCTAssertTrue(reopened.updateRoom(project.id, room.id) { $0.changeSource(part.id) { $0.photo = empty.job.photo.assetPath } })
        XCTAssertThrowsError(try ExportPackage.create(motor: motor, projectID: project.id, roomID: room.id)) {
            XCTAssertTrue($0.localizedDescription.contains("tilhører ikke"))
        }
        XCTAssertTrue(reopened.updateRoom(project.id, room.id) { $0.changeSource(part.id) { $0.photo = wall.job.photo.assetPath } })
        try FileManager.default.removeItem(at: motor.assetURL(for: plate.job.photo.assetPath))
        XCTAssertThrowsError(try ExportPackage.create(motor: motor, projectID: project.id, roomID: room.id)) {
            XCTAssertTrue($0.localizedDescription.contains(plate.job.photo.assetPath))
        }
    }

    @MainActor
    func testDeliveryRechecksAtSnapshotCompletionAndShareWhileKeepingRegistrantAndOpenSheet() async throws {
        let motor = try LocalMotor(directory: directory)
        let room = Room(name: "Depot"), other = Room(name: "Kontor")
        let project = Project(name: "Prøve", rooms: [room, other])
        _ = try motor.saveCatalogue([project], imagePackReady: false, expectedRevision: 0)
        try motor.captureOriginal(imageBytes(.png), photoID: UUID(), roomID: room.id,
                                  fileExtension: "png", contentType: "public.png", tasks: [PhotoAnalysis.detectionTask])
        let book = FieldBook(openMotor: { motor }, legacyDefaults: nil) { _, _ in
            try MotorPayload(schema: PhotoAnalysis.detectionsSchema, value: [Detection]())
        }
        var draft = DeliveryDraft(registrant: "Anne")
        func version() -> DeliveryVersion { DeliveryVersion(book: book, projectID: project.id, roomID: room.id) }
        func makeZIP(_ expected: DeliveryVersion) throws -> URL {
            try ExportPackage.create(motor: motor, projectID: project.id, roomID: room.id,
                                     registeredBy: draft.registrant, matching: expected)
        }
        let requested = version(), revision = book.revision
        let unaffected = DeliveryVersion(book: book, projectID: project.id, roomID: other.id)
        let first = try makeZIP(requested)
        try await book.resumePhotos()
        XCTAssertEqual(book.revision, revision) // No new parts, but a job finished.
        XCTAssertEqual(unaffected, DeliveryVersion(book: book, projectID: project.id, roomID: other.id))
        XCTAssertThrowsError(try makeZIP(requested)) { XCTAssertEqual($0.localizedDescription, DeliveryVersion.changed) }
        draft.receive(ShareFile(first, version: requested), current: version())
        XCTAssertNil(draft.prepared)
        XCTAssertEqual(draft.error, DeliveryVersion.changed)
        XCTAssertFalse(FileManager.default.fileExists(atPath: first.deletingLastPathComponent().path))

        let second = try makeZIP(version())
        draft.receive(ShareFile(second, version: version()), current: version())
        XCTAssertNil(draft.error)
        XCTAssertTrue(book.updateRoom(project.id, room.id) { $0.parts.append(Fixtures.radiators()[0]) })
        XCTAssertNil(draft.validate(version()))
        XCTAssertEqual(draft.error, DeliveryVersion.changed)
        XCTAssertFalse(FileManager.default.fileExists(atPath: second.path))
        XCTAssertEqual(draft.registrant, "Anne")

        let third = try makeZIP(version())
        draft.receive(ShareFile(third, version: version()), current: version())
        var openSheet = draft.validate(version())
        XCTAssertEqual(openSheet?.url, third)
        XCTAssertTrue(book.updateRoom(project.id, room.id) { $0.name = "Nyt navn" })
        XCTAssertNil(draft.validate(version()))
        XCTAssertNotNil(try Data(contentsOf: third).range(of: Data("Registreret af Anne".utf8)))
        openSheet = nil
        XCTAssertFalse(FileManager.default.fileExists(atPath: third.path))
    }

    func testUnpublishedCaptureLocksOnlyItsRoomAndProject() throws {
        let motor = try LocalMotor(directory: directory)
        let blocked = Room(name: "Depot"), clean = Room(name: "Kontor")
        let project = Project(name: "Prøve", rooms: [blocked, clean])
        _ = try motor.saveCatalogue([project], imagePackReady: false, expectedRevision: 0)
        let id = UUID(), barrier = directory.appendingPathComponent("originals/.\(id.uuidString).partial")
        try FileManager.default.createDirectory(at: barrier, withIntermediateDirectories: true)
        XCTAssertThrowsError(try motor.captureOriginal(imageBytes(.png), photoID: id, roomID: blocked.id,
                                                      fileExtension: "png", contentType: "public.png", tasks: [PhotoAnalysis.detectionTask]))
        let book = FieldBook(openMotor: { motor }, legacyDefaults: nil)
        for scope in [nil, Optional(blocked.id)] {
            let version = DeliveryVersion(book: book, projectID: project.id, roomID: scope)
            XCTAssertTrue(version.hasPendingCaptures)
            XCTAssertThrowsError(try ExportPackage.create(motor: motor, projectID: project.id, roomID: scope, matching: version)) {
                XCTAssertTrue($0.localizedDescription.contains("endnu ikke gemt"))
            }
        }
        let version = DeliveryVersion(book: book, projectID: project.id, roomID: clean.id)
        XCTAssertFalse(version.hasPendingCaptures)
        let zip = try ExportPackage.create(motor: motor, projectID: project.id, roomID: clean.id, matching: version)
        try FileManager.default.removeItem(at: zip.deletingLastPathComponent())
    }

    func testMergedEvidenceAndSecondaryOCRRemainAttachedToOnePhysicalPart() throws {
        let motor = try LocalMotor(directory: directory)
        var sources = Fixtures.radiators()
        sources[0].photoColor = "Hvid"
        let secondary = sources[1].id
        let photoID = UUID(), zeroID = UUID()
        var rejected = sources[0]
        rejected.id = "X-001"
        rejected.photo = "skolestue"
        rejected.plateAnswer = "AFVIST-729"
        var formerSecondary = sources[1]
        formerSecondary.photoColor = "Hvid"
        formerSecondary.colorOverride = "Grå"
        formerSecondary.plateAnswer = "Registranten har rettet teksten"
        formerSecondary.plateConfirmationPhotoID = photoID
        var room = Room(name: "Vest / øst", parts: [sources[0], rejected], pair: sources.map(\.id),
                        duplicateAnswer: .same, mergedPart: formerSecondary, mergedIndex: 1)
        room.excludeSource(rejected.id, excluded: true)
        let project = Project(name: "Et & andet projekt", rooms: [room, Room(name: "Udeladt rum")])
        _ = try motor.saveCatalogue([project], imagePackReady: true, expectedRevision: 0)
        let book = FieldBook(openMotor: { motor }, legacyDefaults: nil)
        XCTAssertNil(book.storageError)
        XCTAssertEqual(book.room(project.id, room.id)?.parts.map(\.id), [sources[0].id])
        let tasks = [PhotoAnalysis.ocrTask]
        try motor.captureOriginal(imageBytes(.heic), photoID: photoID, roomID: room.id, partID: secondary,
                                  fileExtension: "HEIC", contentType: "public.heic", tasks: tasks)
        let job = try XCTUnwrap(motor.claim(task: tasks[0].task))
        let lines = [RecognizedLine(text: "Maskinens tekst", confidence: 0.9, box: .zero)]
        try motor.complete(job, result: MotorPayload(schema: PhotoAnalysis.textSchema, value: lines))
        try motor.captureOriginal(imageBytes(.png), photoID: zeroID, roomID: room.id,
                                  fileExtension: "png", contentType: "public.png", tasks: [PhotoAnalysis.detectionTask])
        let zero = try XCTUnwrap(motor.claim(task: PhotoAnalysis.detectionTask.task))
        try motor.complete(zero, result: MotorPayload(schema: PhotoAnalysis.detectionsSchema, value: [Detection]()))
        let snapshot = try motor.beginExport(projectID: project.id, roomID: room.id, staging: directory.appendingPathComponent("test.partial"))
        var fixtures: [String: ExportFixture] = [:]
        let manifest = try ExportPackage.manifest(from: snapshot, registeredBy: "  Anna  ", fixtures: &fixtures)
        XCTAssertEqual(manifest.registeredBy, "Anna")
        XCTAssertEqual(manifest.rooms.count, 1)
        let exported = try XCTUnwrap(manifest.rooms.first)
        XCTAssertEqual(exported.parts.count, 1)
        XCTAssertEqual(exported.originals.count, 2)
        let part = try XCTUnwrap(exported.parts.first)
        XCTAssertEqual(part.sources.map(\.id), sources.map(\.id))
        XCTAssertEqual(part.sources.last?.plateAnswer, "Registranten har rettet teksten")
        XCTAssertEqual(part.ocr.first?.sourceID, secondary)
        XCTAssertEqual(part.ocr.first?.lines, lines)
        XCTAssertEqual(part.photos.first { $0.photoID == photoID }?.path, job.photo.assetPath)
        XCTAssertEqual(Set(fixtures.keys), ["radiator-door.jpg", "radiator-window.jpg", "skolestue.jpg"])
        XCTAssertEqual(exported.excludedSources.map(\.id), [rejected.id])
        XCTAssertEqual(exported.excludedPhotos.map(\.path), ["fotos/skolestue.jpg"])
        XCTAssertFalse(part.uncheckedFields.contains { $0.contains("Mærkeplade") })
        XCTAssertTrue(part.differingFields.contains("bredde"))
        XCTAssertTrue(part.differingFields.contains("farve"))
        let reports = try ExportPackage.reports(manifest, snapshot: snapshot, roomID: room.id)
        XCTAssertTrue(reports.html.contains("<dt>Synlig farve</dt><dd>Hvid · Foreslået fra foto</dd>"))
        XCTAssertTrue(reports.html.contains("<summary>Kilderegistrering · " + secondary + "</summary>"))
        XCTAssertTrue(reports.html.contains("<dt>Synlig farve</dt><dd>Grå · Angivet af registrant</dd>"))
        let grouped = try article(in: reports.html, room: room.id, id: part.part.id)
        XCTAssertTrue(grouped.contains("data-color=\"Grå\""))
        XCTAssertTrue(grouped.contains("Forskelle mellem kilder"))
        XCTAssertTrue(grouped.contains("Tekstforslag · OCR · \(secondary)"))
        XCTAssertTrue(grouped.contains("<li>Maskinens tekst</li>"))
        let search = try XCTUnwrap(grouped.components(separatedBy: "data-search=\"").last?.components(separatedBy: "\"").first)
        XCTAssertTrue(search.contains("Registranten har rettet teksten"))
        XCTAssertFalse(search.contains("Maskinens tekst"))
        XCTAssertFalse(search.contains("AFVIST-729"))
        XCTAssertTrue(grouped.contains("Mærkeplade · angivet af registrant"))
        XCTAssertFalse(grouped.contains("Mærkeplade · bekræftet tekstforslag"))
        XCTAssertTrue(reports.html.contains("Afviste forslag"))
        XCTAssertTrue(reports.html.contains("href=\"fotos/skolestue.jpg\""))
        XCTAssertTrue(reports.csv.contains("R-014 · Hvid · Foreslået fra foto | R-015 · Grå · Angivet af registrant"))
        let file = try XCTUnwrap(reports.navigation.first { $0.path.hasSuffix("/dele/R-014.json") })
        let passport = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(file.content.utf8)) as? [String: Any])
        let records = try XCTUnwrap(passport["sources"] as? [[String: Any]])
        // Older edits can still carry the ID of the photo they disagree with.
        let answer = try XCTUnwrap(records.last?["nameplate"] as? [String: String])
        XCTAssertEqual(answer["status"], "human_reported")
        XCTAssertNil(answer["photoID"])
        for (id, value, status) in [("R-014", "Hvid", "machine_proposal"), (secondary, "Grå", "human_reported")] {
            let source = try XCTUnwrap(records.first { $0["id"] as? String == id })
            let color = try XCTUnwrap(source["visibleColor"] as? [String: String])
            XCTAssertEqual(color["value"], value)
            XCTAssertEqual(color["status"], status)
        }
        XCTAssertEqual(exported.decisions.first?.answer, .same)
        let zip = try ExportPackage.create(motor: motor, projectID: project.id, roomID: room.id)
        defer { try? FileManager.default.removeItem(at: zip.deletingLastPathComponent()) }
        XCTAssertEqual(zip.lastPathComponent, "Vest - øst.zip")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: zip.deletingLastPathComponent().path), [zip.lastPathComponent])
        XCTAssertNotNil(try Data(contentsOf: zip).range(of: Data("fotos/visning-".utf8)))
        try FileManager.default.removeItem(at: motor.assetURL(for: zero.photo.assetPath))
        XCTAssertThrowsError(try ExportPackage.create(motor: motor, projectID: project.id, roomID: room.id)) {
            XCTAssertTrue($0.localizedDescription.contains(zero.photo.assetPath), $0.localizedDescription)
        }
    }

    func testWidthWithoutMethodIsUnverifiedInEveryReport() throws {
        let motor = try LocalMotor(directory: directory)
        let door = Part(id: "M-001", name: "Dør mod gården", wall: "Vest", position: "", kind: "Dør",
                        width: 81, condition: "Brugsspor", colorOverride: "Hvid")
        let room = Room(name: "Depot", parts: [door])
        let project = Project(name: "Test", rooms: [room])
        _ = try motor.saveCatalogue([project], imagePackReady: false, expectedRevision: 0)
        let snapshot = try motor.beginExport(projectID: project.id, roomID: room.id, staging: directory.appendingPathComponent("door.partial"))
        var fixtures: [String: ExportFixture] = [:]
        let manifest = try ExportPackage.manifest(from: snapshot, registeredBy: "", fixtures: &fixtures)
        let reports = try ExportPackage.reports(manifest, snapshot: snapshot, roomID: room.id)
        let unresolved = "M-001 · Breddens målemetode er uafklaret"
        XCTAssertTrue(reports.html.contains("<dd>81 cm · Målemetode ikke angivet</dd>"))
        XCTAssertTrue(reports.html.contains(unresolved))
        XCTAssertTrue(reports.html.contains("data-width=\"method_unverified\" data-cm=\"\""))
        XCTAssertTrue(reports.csv.contains("\"81.0\",\"Målemetode ikke angivet\""))
        XCTAssertTrue(reports.csv.contains(unresolved))
        let file = try XCTUnwrap(reports.navigation.first { $0.path.hasSuffix("/dele/M-001.json") })
        let passport = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(file.content.utf8)) as? [String: Any])
        XCTAssertTrue((passport["unresolvedFields"] as? [String])?.contains(unresolved) == true)
        let sources = try XCTUnwrap(passport["sources"] as? [[String: Any]])
        let width = try XCTUnwrap(sources.first?["width"] as? [String: Any])
        XCTAssertEqual(width["value"] as? Double, 81)
        XCTAssertEqual(width["method"] as? String, "Målemetode ikke angivet")
        XCTAssertEqual(width["status"] as? String, "method_unverified")
        let zip = try ExportPackage.create(motor: motor, projectID: project.id, roomID: room.id)
        defer { try? FileManager.default.removeItem(at: zip.deletingLastPathComponent()) }
        let attachment = XCTAttachment(contentsOfFile: zip)
        attachment.name = "Depot-uden-målemetode.zip"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func article(in html: String, room: UUID, id: String) throws -> String {
        let articles = html.components(separatedBy: "<article ").dropFirst().map {
            $0.components(separatedBy: "</article>")[0]
        }
        let matches = articles.filter {
            $0.contains("data-room-id=\"\(room.uuidString)\"") && $0.contains("data-id=\"\(id)\"")
        }
        XCTAssertEqual(matches.count, 1, id)
        return try XCTUnwrap(matches.first)
    }

    private func archivedReports(_ project: Project, roomID: UUID?, motor: LocalMotor,
                                 name: String, registeredBy: String = "") throws -> ExportReports {
        _ = try motor.saveCatalogue([project], imagePackReady: false, expectedRevision: 0)
        let staging = directory.appendingPathComponent(name + ".partial")
        let snapshot = try motor.beginExport(projectID: project.id, roomID: roomID, staging: staging, registeredBy: registeredBy)
        var fixtures: [String: ExportFixture] = [:]
        let manifest = try ExportPackage.manifest(from: snapshot, registeredBy: registeredBy, fixtures: &fixtures)
        let previews = ExportPackage.previews(manifest, motor: motor, folder: directory.appendingPathComponent(name + "-visninger"),
                                              fixtures: &fixtures)
        let reports = try ExportPackage.reports(manifest, snapshot: snapshot, roomID: roomID, previews: previews)
        let zip = staging.deletingPathExtension().appendingPathExtension("zip")
        try motor.finishExport(staging: staging, destination: zip, reports: reports, fixtures: Array(fixtures.values))
        let attachment = XCTAttachment(contentsOfFile: zip)
        attachment.name = zip.lastPathComponent
        attachment.lifetime = .keepAlways
        add(attachment)
        return reports
    }

    func testTwoDetectionsShareAnUprightHEICPreviewButHaveSeparateCardCrops() throws {
        let motor = try LocalMotor(directory: directory)
        let roomID = UUID(), wallID = UUID()
        let original = try XCTUnwrap(Bundle.main.url(forResource: "skolestue", withExtension: "jpg"))
        let wall = try OriginalImage.thumbnail(original, maxSize: 1600)
        // Store the pixels sideways, as on a phone. Boxes refer to the upright image.
        let sideways = CIImage(cgImage: wall).oriented(.left)
        let bytes = try encode(XCTUnwrap(CIContext().createCGImage(sideways, from: sideways.extent)), as: .heic, orientation: .right)
        let doorBox = Detection(index: 0, label: "door", confidence: 0.9,
                                box: CGRect(x: 0.543, y: 0.125, width: 0.379, height: 0.663))
        let radiatorBox = Detection(index: 1, label: "radiator", confidence: 0.9,
                                    box: CGRect(x: 0.105, y: 0.573, width: 0.369, height: 0.224))
        try motor.captureOriginal(bytes, photoID: wallID, roomID: roomID, fileExtension: "HEIC",
                                  contentType: "public.heic", tasks: [PhotoAnalysis.detectionTask])
        let job = try XCTUnwrap(motor.claim(task: PhotoAnalysis.detectionTask.task))
        try motor.complete(job, result: MotorPayload(schema: PhotoAnalysis.detectionsSchema, value: [doorBox, radiatorBox]))
        let path = job.photo.assetPath
        let door = Part(id: "D-001", name: "Fyldningsdør", wall: "Vest", position: "Til højre", kind: "Dør",
                        condition: "God", photo: path, detection: DetectionReference(photoID: wallID, detection: doorBox, jobID: job.id))
        let radiator = Part(id: "R-001", name: "Radiator", wall: "Vest", position: "Under vinduet", kind: "Panelradiator",
                            condition: "Brugsspor", photo: path,
                            detection: DetectionReference(photoID: wallID, detection: radiatorBox, jobID: job.id))
        // The first photo on the canonical record is a close-up. The box belongs to its alias.
        let handle = try XCTUnwrap(wall.cropping(to: CGRect(x: 885, y: 614, width: 142, height: 143)))
        let closeup = try motor.captureOriginal(encode(handle, as: .jpeg), photoID: UUID(), roomID: roomID, partID: "M-001",
                                               fileExtension: "jpg", contentType: "public.jpeg", tasks: [PhotoAnalysis.ocrTask])
        var manual = door
        manual.id = "M-001"
        manual.detection = nil
        manual.photo = try XCTUnwrap(closeup.first?.photo.assetPath)
        let identity = RoomIdentity(groups: [[manual.id, door.id]], linkedSources: [door])
        let room = Room(id: roomID, name: "Skolestue", parts: [manual, radiator], identity: identity)
        let project = Project(name: "Vestfløjen", rooms: [room])
        let name = "Skolestue-HEIC"
        let reports = try archivedReports(project, roomID: roomID, motor: motor, name: name)
        let zip = try Data(contentsOf: directory.appendingPathComponent(name + ".zip"))
        XCTAssertNotNil(zip.range(of: bytes)) // The ZIP stores originals byte for byte.
        XCTAssertFalse(reports.html.contains("base64"))
        XCTAssertFalse(reports.html.contains("src=\"\(path)\""))
        for raw in [reports.csv, reports.json] + reports.navigation.map(\.content) {
            XCTAssertFalse(raw.contains("fotos/visning-"))
        }

        // Compare small colour grids, allowing for the two lossy encodings.
        func pixels(_ image: CGImage) throws -> [UInt8] {
            var bytes = [UInt8](repeating: 0, count: 8 * 8 * 4)
            try bytes.withUnsafeMutableBytes { buffer in
                let context = try XCTUnwrap(CGContext(data: buffer.baseAddress, width: 8, height: 8, bitsPerComponent: 8,
                                                      bytesPerRow: 32, space: CGColorSpaceCreateDeviceRGB(),
                                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                context.interpolationQuality = .high
                context.draw(image, in: CGRect(x: 0, y: 0, width: 8, height: 8))
            }
            return bytes
        }
        let url = try motor.assetURL(for: path)
        // The app shows the unpadded box. Use a separate, upright JPEG as the pixel reference.
        var differences = [String]()
        for (box, rect) in [(doorBox.box, CGRect(x: 609, y: 175, width: 426, height: 930)),
                            (radiatorBox.box, CGRect(x: 117, y: 803, width: 415, height: 315))] {
            let shown = try XCTUnwrap(DocPhoto.thumbnail(url, box: box)?.cgImage)
            let reference = try XCTUnwrap(wall.cropping(to: rect))
            XCTAssertEqual(Double(shown.width) / Double(shown.height), Double(rect.width / rect.height), accuracy: 0.02)
            let delta = try Swift.zip(pixels(shown), pixels(reference)).map { abs(Int($0) - Int($1)) }
            let mean = Double(delta.reduce(0, +)) / Double(delta.count)
            differences.append("DocPhoto \(rect) · \(mean)")
            XCTAssertLessThan(mean, 12, "DocPhoto \(rect)")
        }

        // Tap near the lower left of the radiator. Verify RGB at the actual DMS46 input,
        // independently of the model's classification and of the HEIC's EXIF transform.
        let frame = try OriginalImage.thumbnail(url, maxSize: SurfaceCrop.maxDimension)
        let crop = try XCTUnwrap(SurfaceCrop.select(in: frame, box: radiatorBox.box, at: CGPoint(x: 0.11, y: 0.79)))
        XCTAssertEqual(crop, SurfaceCrop(x: 118, y: 961, side: 156, imageWidth: 1122, imageHeight: 1402))
        let reference = try XCTUnwrap(wall.cropping(to: crop.rect))
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let bitmap = try XCTUnwrap(CGContext(data: nil, width: 512, height: 512, bitsPerComponent: 8, bytesPerRow: 2048,
                                             space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue))
        bitmap.interpolationQuality = .high
        bitmap.draw(reference, in: CGRect(x: 0, y: 0, width: 512, height: 512))
        let expected = try XCTUnwrap(bitmap.data?.assumingMemoryBound(to: UInt8.self))
        let tensor = try SurfaceModel.normalizedRGB(url, crop: crop)
        XCTAssertEqual(tensor.shape.map(\.intValue), [1, 3, 512, 512])
        defer { withExtendedLifetime(bitmap) {} }
        tensor.withUnsafeBufferPointer(ofType: Float16.self) { values in
            let means: [Double] = [0.485, 0.456, 0.406], stds: [Double] = [0.229, 0.224, 0.225]
            for channel in 0..<3 {
                var error = 0.0
                for i in 0..<(512 * 512) {
                    let value = Double(values[channel * 512 * 512 + i])
                    error += abs((value * stds[channel] + means[channel]) * 255 - Double(expected[i * 4 + channel]))
                }
                let mean = error / (512 * 512)
                differences.append("DMS46 · RGB \(channel) · \(mean)")
                XCTAssertLessThan(mean, 12, "DMS46 · RGB \(channel)")
            }
        }
        let measurements = XCTAttachment(string: differences.joined(separator: "\n"))
        measurements.name = "HEIC – gennemsnitlig afvigelse fra opret reference"
        measurements.lifetime = .keepAlways
        add(measurements)
        func checkImage(_ path: String, against reference: CGImage) throws {
            XCTAssertTrue(path.hasPrefix("fotos/visning-") && path.hasSuffix(".jpg"))
            let file = directory.appendingPathComponent(name + "-visninger").appendingPathComponent((path as NSString).lastPathComponent)
            let data = try Data(contentsOf: file)
            XCTAssertEqual(try OriginalImage.type(data), .jpeg)
            XCTAssertNotNil(zip.range(of: data))
            let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
            let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
            XCTAssertLessThanOrEqual(max(image.width, image.height), 768)
            XCTAssertEqual(Double(image.width) / Double(image.height), Double(reference.width) / Double(reference.height), accuracy: 0.02)
            let delta = try Swift.zip(pixels(image), pixels(reference)).map { abs(Int($0) - Int($1)) }
            XCTAssertLessThan(delta.reduce(0, +) / delta.count, 12, path)
        }
        let manifest = try JSONDecoder().decode(ExportPackage.Manifest.self, from: Data(reports.json.utf8))
        let corrected = try XCTUnwrap(manifest.rooms.first?.parts.first { $0.part.id == radiator.id })
        XCTAssertEqual(corrected.part.name, "Panelradiator")
        XCTAssertEqual(corrected.sources, [radiator])
        let correctedCard = try article(in: reports.html, room: roomID, id: radiator.id)
        XCTAssertTrue(correctedCard.contains("<h3>Panelradiator</h3>"))
        XCTAssertTrue(correctedCard.contains("<dt>Navn</dt><dd>Radiator</dd>"))
        var covers = Set<String>(), full = Set<String>()
        let expectedDoor = CGRect(x: 566, y: 82, width: 512, height: 1116)
        let expectedRadiator = CGRect(x: 76, y: 771, width: 498, height: 378)
        for (id, source, rect) in [(manual.id, door.id, expectedDoor), (radiator.id, radiator.id, expectedRadiator)] {
            let record = try XCTUnwrap(manifest.rooms.first?.parts.first { $0.part.id == id })
            let photo = try XCTUnwrap(record.photos.first { $0.observationID == source })
            XCTAssertEqual(photo.photoID, wallID)
            XCTAssertEqual(photo.path, path)
            let card = try article(in: reports.html, room: roomID, id: id)
            let linked = card.components(separatedBy: "href=\"\(path)\" target=\"_blank\" rel=\"noopener\"><img loading=\"lazy\" src=\"")
            XCTAssertEqual(linked.count, 3)
            let images = linked.dropFirst().map { $0.components(separatedBy: "\"")[0] }
            let cover = try XCTUnwrap(images.first)
            covers.insert(cover)
            full.insert(try XCTUnwrap(images.last))
            try checkImage(cover, against: XCTUnwrap(wall.cropping(to: rect)))
        }
        XCTAssertEqual(covers.count, 2)
        XCTAssertEqual(full.count, 1)
        try checkImage(XCTUnwrap(full.first), against: wall)
    }

    func testOfflineCatalogueScopesIdenticalIDsAndSeparatesUnverifiedWidths() throws {
        let motor = try LocalMotor(directory: directory)
        func door(_ id: String, _ name: String, _ width: Double?, _ method: String = "Målt med målebånd") -> Part {
            Part(id: id, name: name, wall: "Sydvæg", position: "Ved gangen", kind: "Dør", width: width,
                 widthSource: method, condition: "Slid ved grebet", colorOverride: "Hvid", requiresControlWidth: true)
        }
        let roomID = UUID(), photoID = UUID()
        let original = try XCTUnwrap(Bundle.main.url(forResource: "skolestue", withExtension: "jpg"))
        try motor.captureOriginal(Data(contentsOf: original), photoID: photoID, roomID: roomID,
                                  fileExtension: "jpg", contentType: "public.jpeg", tasks: [PhotoAnalysis.detectionTask])
        let path = try XCTUnwrap(motor.jobs(roomID: roomID).first?.photo.assetPath)
        let wood = Part(id: "D-003", name: "Fyldningsdør", wall: "Vestvæg", position: "Til højre for vinduet",
                        kind: "Dør", width: 89.5, widthSource: "Målt med laser", condition: "Små ridser",
                        photo: path, colorOverride: "Brun")
        let marked = DocumentationMark(partID: wood.id, original: DocumentationPhoto(sourceID: wood.id, photoID: photoID),
                                       controlWidth: nil, plate: nil)
        let radiator = Part(id: "R-001", name: "Radiator under vinduet", wall: "Vestvæg", position: "Ved fyldningsdøren",
                            kind: "Radiator", typeSource: "Billedforslag", condition: "Ikke vurderet",
                            photo: path, needsPlate: true, photoColor: "Hvid")
        let handle = Part(id: "G-001", name: "Greb ved døren", wall: "Sydvæg", position: "Mod depot",
                          kind: "Dørgreb", condition: "God", colorOverride: "Hvid")
        let narrow = door("D-001", "Dør til depot", 79)
        var exact = door("D-002", "Dør til café", 80)
        exact.note = "Karm \"A\" & B · </script><img src=x onerror=alert(1)>"
        let hall = Room(id: roomID, name: "Sal & foyer", parts: [wood, radiator, narrow, exact, handle],
                        documentationMarks: [marked])
        let wide = door("D-001", "Dør til møderum", 81, "Målt med laser")
        let estimate = door("D-002", "Dør til kontor", 94, "Estimat · RoomPlan")
        let unknown = door("D-003", "Dør ved trappen", nil, Part.unspecifiedWidthMethod)
        let conflict = door("D-004", "Dør til arkiv", 87)
        let alias = door("M-401", "Arkivdør", 86, "Målt med laser")
        let linked = RoomIdentity(groups: [[conflict.id, alias.id]], linkedSources: [alias])
        let office = Room(name: "Administration", parts: [wide, estimate, unknown, conflict], identity: linked)
        let project = Project(name: "Kastaniegården · hus B", rooms: [hall, office])
        let reports = try archivedReports(project, roomID: nil, motor: motor, name: "Kastaniegaarden",
                                          registeredBy: "Ida Møller")
        let html = reports.html
        XCTAssertEqual(html.components(separatedBy: "<article ").count - 1, 9)
        XCTAssertEqual(html.components(separatedBy: "<script>").count - 1, 1)
        XCTAssertFalse(html.contains("<img src=x"))
        XCTAssertTrue(html.contains("Karm &quot;A&quot; &amp; B · &lt;/script&gt;&lt;img src=x onerror=alert(1)&gt;"))
        XCTAssertTrue(html.contains("Sal &amp; foyer"))
        XCTAssertTrue(html.contains("Registreret af Ida Møller"))
        let brown = try article(in: html, room: hall.id, id: wood.id)
        XCTAssertTrue(brown.contains("data-status=\"documented\""))
        XCTAssertTrue(brown.contains("href=\"\(path)\""))
        XCTAssertTrue(brown.contains("src=\"fotos/visning-"))
        XCTAssertFalse(brown.contains("src=\"\(path)\""))
        for (room, part) in [(hall, narrow), (hall, exact), (office, wide)] {
            let card = try article(in: html, room: room.id, id: part.id)
            XCTAssertTrue(card.contains("data-kind=\"Dør\" data-color=\"Hvid\""))
            XCTAssertTrue(card.contains("data-width=\"measured\" data-cm=\"\(try XCTUnwrap(part.width))\""))
            XCTAssertTrue(card.contains("Intet foto"))
        }
        for (part, status) in [(estimate, "estimated"), (unknown, "unknown"), (conflict, "conflicting")] {
            let card = try article(in: html, room: office.id, id: part.id)
            XCTAssertTrue(card.contains("data-width=\"\(status)\" data-cm=\"\""))
        }
        let grouped = try article(in: html, room: office.id, id: conflict.id)
        XCTAssertTrue(grouped.components(separatedBy: "<div class=\"frame\">")[0].contains(alias.id))
        XCTAssertTrue(grouped.contains("M-401 · 86 cm · Målt med laser"))
        XCTAssertTrue(grouped.contains("D-004 · 87 cm · Målt med målebånd"))
    }

    func testOfflineFacetsFollowTheSameCorrectionsAsSearchAndKeepSourceValues() throws {
        let motor = try LocalMotor(directory: directory)
        let initial = Part(id: "F-103", name: "Dørgreb", wall: "Syd", position: "", kind: "Dørgreb",
                           typeSource: "Billedforslag", width: 120, widthSource: Part.lidarWidthMethod,
                           condition: "God", note: "Tidligere blå", photoColor: "Blå")
        let corrected = Part(id: "M-100", name: "Indgang til salen", wall: "Syd", position: "Ved trappen",
                             kind: "Indvendig dør", width: 81, widthSource: "Målt med laser", condition: "God",
                             colorOverride: "Hvid", surface: .manual("Messing"))
        var old = initial
        old.id = "F-104"
        var cleared = corrected
        cleared.id = "M-102"
        cleared.colorOverride = ""
        var uncertain = initial
        uncertain.id = "F-105"
        var different = corrected
        different.id = "M-103"
        different.typeSource = "Rumforslag · RoomPlan"
        different.colorOverride = nil
        different.photoColor = "Hvid"
        let identity = RoomIdentity(groups: [[initial.id, corrected.id], [old.id, cleared.id], [uncertain.id, different.id]],
                                    linkedSources: [corrected, cleared, different])
        let first = Room(name: "Sal", parts: [initial, old, uncertain], identity: identity)
        let unnamed = Part(id: "M-1000", name: "Stor hvid dør til loft", wall: "Nord", position: "",
                           kind: "Ukendt", condition: "God", photoColor: "Hvid")
        let radiator = Part(id: "F-103", name: "Radiator ved døren", wall: "Vest", position: "Ved døren",
                            kind: "Panelradiator", condition: "God", photoColor: "Creme")
        let handle = Part(id: "M-101", name: "Greb ved døren", wall: "Nord", position: "Ved døren",
                          kind: "Dørgreb", condition: "", colorOverride: "Hvid")
        let second = Room(name: "Sal", parts: [unnamed, radiator, handle])
        let project = Project(name: "Vandværket", rooms: [first, second])
        let reports = try archivedReports(project, roomID: nil, motor: motor, name: "Kildevalg")
        let html = reports.html
        XCTAssertEqual(html.components(separatedBy: "<article ").count - 1, 6)
        XCTAssertTrue(html.contains("Sal · rum 1"))
        XCTAssertTrue(html.contains("Sal · rum 2"))
        let card = try article(in: html, room: first.id, id: initial.id)
        XCTAssertTrue(card.contains("<h3>Indvendig dør</h3>"))
        XCTAssertTrue(card.contains("Vælg Indvendig dør · F-103 · Sal · rum 1"))
        XCTAssertFalse(card.contains("<h3>Dørgreb</h3>"))
        XCTAssertTrue(card.contains("<dt>Navn</dt><dd>Dørgreb</dd>"))
        XCTAssertTrue(card.contains("<dt>Navn</dt><dd>Indgang til salen</dd>"))
        XCTAssertTrue(card.contains(#"data-kind="Indvendig dør" data-color="Hvid""#))
        XCTAssertTrue(card.contains("M-100 · Indvendig dør · Bekræftet af registrant"))
        XCTAssertTrue(card.contains("M-100 · Hvid · Angivet af registrant"))
        XCTAssertTrue(card.contains("81 cm · Målt med laser · M-100"))
        XCTAssertTrue(card.contains("Dørgreb · Billedforslag"))
        XCTAssertTrue(card.contains("Blå · Foreslået fra foto"))
        XCTAssertTrue(try article(in: html, room: first.id, id: old.id).contains(#"data-color="Ukendt""#))
        XCTAssertTrue(try article(in: html, room: first.id, id: uncertain.id).contains(#"data-kind="Flere typer" data-color="Flere farver""#))
        let catalogue = SearchCatalogue(project: project)
        let measured = catalogue.parts.filter(SearchFilters("hvide døre over 80 cm").matches).filter { !$0.needsMeasurement }
        XCTAssertEqual(measured.map(\.facets.name), ["Indvendig dør"])
        XCTAssertEqual(catalogue.parts.filter(SearchFilters("Indgang til salen").matches).first?.facets.name, "Indvendig dør")
        for item in catalogue.parts {
            let html = try article(in: html, room: item.roomID, id: item.part.id)
            XCTAssertTrue(html.contains("<h3>\(item.facets.name)</h3>"))
            XCTAssertTrue(html.contains("data-keywords=\"\(item.keywords.joined(separator: " "))\""))
        }
        XCTAssertTrue(reports.csv.contains("F-103 · Blå · Foreslået fra foto | M-100 · Hvid · Angivet af registrant"))
        XCTAssertTrue(reports.csv.contains("type: F-103 = Dørgreb / M-100 = Indvendig dør"))
        let archive = try Data(contentsOf: directory.appendingPathComponent("Kildevalg.zip"))
        XCTAssertNotNil(archive.range(of: Data(reports.csv.utf8)))
        let delivery = try JSONDecoder().decode(ExportPackage.Manifest.self, from: Data(reports.json.utf8))
        let rows = String(reports.csv.dropFirst()).components(separatedBy: "\r\n").map {
            String($0.dropFirst().dropLast()).components(separatedBy: "\",\"")
        }
        XCTAssertEqual(rows.count, 7)
        XCTAssertEqual(Set(rows[0]).count, rows[0].count)
        XCTAssertEqual(Array(rows[0].dropFirst(31)), ["Dokumentationsstatus", "Projekt-ID", "Rum-ID",
                                                     "Typens kilde-ID", "Farve", "Farvekilde", "Farvens kilde-ID"])
        let records = try XCTUnwrap(delivery.rooms.first?.parts)
        let record = try XCTUnwrap(records.first)
        XCTAssertEqual(record.part.name, "Indvendig dør")
        XCTAssertEqual(record.part.kind, "Indvendig dør")
        XCTAssertEqual(record.part.typeSource, "Bekræftet af registrant")
        XCTAssertEqual(record.resolvedType, ResolvedFacet(status: .confirmed, value: "Indvendig dør",
                                                         method: "Bekræftet af registrant", sourceID: corrected.id))
        XCTAssertEqual(record.resolvedColor, ResolvedFacet(status: .reported, value: "Hvid",
                                                          method: "Angivet af registrant", sourceID: corrected.id))
        XCTAssertNil(record.part.photoColor)
        XCTAssertNil(record.part.colorOverride)
        XCTAssertEqual(record.sources, [initial, corrected])
        XCTAssertEqual(records[1].resolvedColor, ResolvedFacet(status: .unknown, method: "Fjernet af registrant", sourceID: cleared.id))
        XCTAssertEqual(records[2].resolvedType, ResolvedFacet(status: .conflicting))
        XCTAssertEqual(records[2].resolvedColor, ResolvedFacet(status: .conflicting))
        XCTAssertEqual(records[2].part.typeSource, "Se kilder")
        XCTAssertEqual(delivery.rooms.last?.parts.first?.resolvedType, ResolvedFacet(status: .unknown))
        XCTAssertEqual(delivery.rooms.last?.parts.first?.part.typeSource, "Ikke angivet")
        struct Passport: Decodable {
            let name: String, resolvedType: ResolvedFacet, resolvedColor: ResolvedFacet
        }
        for room in delivery.rooms {
            for record in room.parts {
                let part = record.part
                let matches = rows.filter { $0.count > 33 && $0[2] == part.id && $0[33] == room.id.uuidString }
                XCTAssertEqual(matches.count, 1, part.name)
                let row = try XCTUnwrap(matches.first)
                XCTAssertEqual(row.count, rows[0].count)
                let fields = Dictionary(zip(rows[0], row), uniquingKeysWith: { first, _ in first })
                XCTAssertEqual(fields["Projekt-ID"], delivery.projectID.uuidString)
                XCTAssertEqual(fields["Navn"], part.name)
                XCTAssertEqual(fields["Type"], part.kind)
                XCTAssertEqual(fields["Typekilde"], part.typeSource)
                XCTAssertEqual(fields["Typens kilde-ID"], record.resolvedType?.sourceID ?? "")
                let color = try XCTUnwrap(record.resolvedColor)
                XCTAssertEqual(fields["Farve"], color.value ?? (color.status == .conflicting ? "Flere farver" : "Ukendt"))
                XCTAssertEqual(fields["Farvekilde"], color.method ?? (color.status == .conflicting ? "Se kilder" : "Ikke angivet"))
                XCTAssertEqual(fields["Farvens kilde-ID"], color.sourceID ?? "")
                let path = "rum/\(room.id.uuidString.lowercased())/dele/\(part.id).json"
                let file = try XCTUnwrap(reports.navigation.first { $0.path == path })
                let pass = try JSONDecoder().decode(Passport.self, from: Data(file.content.utf8))
                XCTAssertEqual(pass.name, part.name)
                XCTAssertEqual(pass.resolvedType, record.resolvedType)
                XCTAssertEqual(pass.resolvedColor, color)
                XCTAssertNotNil(archive.range(of: Data(file.content.utf8)))
            }
        }
        let file = try XCTUnwrap(reports.navigation.first { $0.path == "rum/\(first.id.uuidString.lowercased())/dele/F-103.json" })
        let pass = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(file.content.utf8)) as? [String: Any])
        let sources = try XCTUnwrap(pass["sources"] as? [[String: Any]])
        XCTAssertEqual(sources.compactMap { $0["name"] as? String }, [initial.name, corrected.name])
        XCTAssertEqual(sources.compactMap { ($0["type"] as? [String: Any])?["value"] as? String }, ["Dørgreb", "Indvendig dør"])
        XCTAssertEqual(sources.compactMap { ($0["visibleColor"] as? [String: Any])?["value"] as? String }, ["Blå", "Hvid"])
    }

    func testLinkedWidthsInDeliveryAndPassportsKeepBothSourcesAndOnlySettleAgreedControls() throws {
        let motor = try LocalMotor(directory: directory)
        func door(_ id: String, _ width: Double?, _ method: String) -> Part {
            Part(id: id, name: "Dør", wall: "Vest", position: "", kind: "Dør", width: width,
                 widthSource: method, condition: "Brugsspor", photo: "skolestue")
        }
        let primary = [door("M-001", 79, "Estimat · RoomPlan"), door("M-003", 80, "Målt med målebånd"),
                       door("M-005", nil, Part.unspecifiedWidthMethod)]
        let linked = ["M-002", "M-004", "M-006"].map { door($0, 81, "Målt med laser") }
        let groups = zip(primary, linked).map { [$0.id, $1.id] }
        let identity = RoomIdentity(groups: groups, linkedSources: linked)
        let marks = primary.map { part in
            DocumentationMark(partID: part.id, original: DocumentationPhoto(sourceID: part.id, example: "skolestue"),
                              controlWidth: nil, plate: nil)
        }
        let room = Room(name: "Vest", parts: primary, identity: identity, documentationMarks: marks)
        let project = Project(name: "Ejendom", rooms: [room])
        let reports = try archivedReports(project, roomID: room.id, motor: motor, name: "Kontrolmål")
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(reports.json.utf8)) as? [String: Any])
        let exported = try XCTUnwrap((json["rooms"] as? [[String: Any]])?.first)
        let records = try XCTUnwrap(exported["parts"] as? [[String: Any]])
        XCTAssertEqual(records.count, 3)
        let question = "Modstridende kontrolmål · M-003"
        XCTAssertEqual(exported["openQuestions"] as? [String], [question])
        XCTAssertTrue(reports.html.contains("<li>\(question)</li>"))
        let guide = try XCTUnwrap(reports.navigation.first { $0.path.hasSuffix("/README.md") })
        XCTAssertTrue(guide.content.contains(question))
        let rows = reports.csv.components(separatedBy: "\r\n").map { $0.components(separatedBy: "\",\"") }
        XCTAssertEqual(rows.count, 4)
        for (main, other) in zip(primary, linked) {
            let conflict = main.id == "M-003"
            let record = try XCTUnwrap(records.first { ($0["part"] as? [String: Any])?["id"] as? String == main.id })
            let summary = try XCTUnwrap(record["part"] as? [String: Any])
            XCTAssertEqual(summary["width"] as? Double, conflict ? nil : 81)
            let sources = try XCTUnwrap(record["sources"] as? [[String: Any]])
            XCTAssertEqual(sources.compactMap { $0["id"] as? String }, [main.id, other.id])
            XCTAssertEqual(sources.first?["width"] as? Double, main.width)
            XCTAssertEqual(sources.first?["widthSource"] as? String, main.widthSource)
            XCTAssertEqual(sources.last?["width"] as? Double, 81)
            let file = try XCTUnwrap(reports.navigation.first { $0.path.hasSuffix("/dele/\(main.id).json") })
            let passport = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(file.content.utf8)) as? [String: Any])
            XCTAssertEqual(passport["aliases"] as? [String], [other.id])
            let raw = try XCTUnwrap(passport["sources"] as? [[String: Any]])
            XCTAssertEqual((raw.first?["width"] as? [String: Any])?["value"] as? Double, main.width)
            XCTAssertEqual((raw.last?["width"] as? [String: Any])?["value"] as? Double, 81)
            for entry in [record, passport] {
                let width = try XCTUnwrap(entry["resolvedWidth"] as? [String: Any])
                XCTAssertEqual(width["status"] as? String, conflict ? "conflicting" : "measured")
                XCTAssertEqual(width["value"] as? Double, conflict ? nil : 81)
                XCTAssertEqual(width["sourceID"] as? String, conflict ? nil : other.id)
                XCTAssertEqual(width["method"] as? String, conflict ? nil : "Målt med laser")
                XCTAssertEqual(entry["documentationStatus"] as? String, conflict ? "conflicting_control_width" : "documented")
            }
            let row = try XCTUnwrap(rows.first { $0[2] == main.id })
            func cell(_ field: String) throws -> String { row[try XCTUnwrap(rows[0].firstIndex(of: field))] }
            XCTAssertEqual(try cell("Bredde (cm)"), conflict ? "" : "81.0")
            XCTAssertEqual(try cell("Målemetode"), conflict ? "" : "Målt med laser")
            XCTAssertEqual(try cell("Breddens kilde-ID"), conflict ? "" : other.id)
            XCTAssertEqual(try cell("Åbne spørgsmål"), conflict ? question : "")
            XCTAssertEqual(try cell("Uafklarede felter").contains("Modstridende kontrolmål"), conflict)
            XCTAssertFalse(try cell("Uafklarede felter").contains("Bredde "))
            let article = try article(in: reports.html, room: room.id, id: main.id)
            XCTAssertTrue(article.contains("<h3>Dør</h3>"))
            let text = conflict ? "Modstridende kontrolmål" : "81 cm · Målt med laser · \(other.id)"
            XCTAssertTrue(article.components(separatedBy: "<details")[0].contains("<dt>Bredde</dt><dd>\(text)</dd>"))
            XCTAssertTrue(article.contains("<summary>Kilderegistrering · \(main.id)</summary>"))
            XCTAssertTrue(article.contains("<summary>Kilderegistrering · \(other.id)</summary>"))
        }
    }

    func testCSVQuestionsFollowExactPartIDsAndGroupedAliases() throws {
        let motor = try LocalMotor(directory: directory)
        let radiator = Part(id: "M-1000", name: "Radiator", wall: "Vest", position: "", kind: "Radiator",
                            condition: "Brugsspor", needsPlate: true)
        var alias = radiator
        alias.id = "M-1001"
        let shorter = Part(id: "M-100", name: "Dør", wall: "Øst", position: "", kind: "Dør", condition: "Brugsspor")
        var possibleDuplicate = radiator
        possibleDuplicate.id = "M-200"
        possibleDuplicate.needsPlate = false
        let review = PartPair(alias.id, possibleDuplicate.id)
        let decision = PartDecision(pair: PartPair(radiator.id, alias.id), answer: .same)
        let identity = RoomIdentity(groups: [[radiator.id, alias.id]], reviews: [review], decisions: [decision], linkedSources: [alias])
        let room = Room(name: "Depot", parts: [shorter, radiator, possibleDuplicate], identity: identity)
        let project = Project(name: "Prøve", rooms: [room])
        let reports = try archivedReports(project, roomID: room.id, motor: motor, name: "CSV-spørgsmål")
        let rows = reports.csv.components(separatedBy: "\r\n").map { $0.components(separatedBy: "\",\"") }
        let column = try XCTUnwrap(rows.first?.firstIndex(of: "Åbne spørgsmål"))
        let plateQuestion = "Kan mærkepladen aflæses? · M-1000"
        let duplicateQuestion = "Samme del? · " + review.display
        for (id, expected) in [(shorter.id, ""), (radiator.id, plateQuestion + " | " + duplicateQuestion),
                               (possibleDuplicate.id, duplicateQuestion)] {
            let row = try XCTUnwrap(rows.first { $0.count > column && $0[2] == id })
            XCTAssertEqual(row[column], expected, id)
        }
        let delivery = try JSONDecoder().decode(ExportPackage.Manifest.self, from: Data(reports.json.utf8))
        XCTAssertEqual(delivery.rooms.first?.openQuestions, [plateQuestion, duplicateQuestion])
        let guide = try XCTUnwrap(reports.navigation.first { $0.path.hasSuffix("/README.md") })
        for question in [plateQuestion, duplicateQuestion] {
            XCTAssertTrue(reports.html.contains("<li>\(question)</li>"))
            XCTAssertTrue(guide.content.contains(question))
        }
    }

    func testCSVMarksFormulaLikeTextAndPreservesMeasurementsAndSourceValues() throws {
        let motor = try LocalMotor(directory: directory)
        let note = " \u{0001}\t=Notat \"A\", linje 1\r\nlinje 2"
        let plate = "  -Mærkeplade"
        let part = Part(id: "M-010", name: "+Katalog", wall: "－Væg", position: "@Placering", kind: "＠Typeforslag",
                        typeSource: "＝Kilde", width: -82.5, widthSource: "Målt med målebånd", condition: "\r\nTilstand",
                        note: note, plateAnswer: plate)
        let room = Room(name: " \u{200B}＋Øst", parts: [part])
        let project = Project(name: "=Prøve", rooms: [room])
        let author = "@Registreret"
        let photoID = UUID(), text = "＝Modelforslag"
        try motor.captureOriginal(imageBytes(.png), photoID: photoID, roomID: room.id, partID: part.id,
                                  fileExtension: "png", contentType: "public.png", tasks: [PhotoAnalysis.ocrTask])
        let job = try XCTUnwrap(motor.claim(task: PhotoAnalysis.ocrTask.task))
        let lines = [RecognizedLine(text: text, confidence: 0.9, box: .zero)]
        try motor.complete(job, result: MotorPayload(schema: PhotoAnalysis.textSchema, value: lines))
        let reports = try archivedReports(project, roomID: room.id, motor: motor, name: "CSV-tekst", registeredBy: author)

        for value in [project.name, room.name, part.name, part.wall, part.position, part.kind, part.typeSource, part.condition, plate, author] {
            XCTAssertTrue(reports.csv.contains("\"Tekst · \(value)\""), value.debugDescription)
        }
        XCTAssertTrue(reports.csv.contains(",\"Tekst ·  \u{0001}\t=Notat \"\"A\"\", linje 1\r\nlinje 2\","))
        XCTAssertTrue(reports.csv.contains(",\"-82.5\",\"Målt med målebånd\","))
        XCTAssertTrue(reports.csv.contains(",\"\(part.id) · \(text)\","))
        let delivery = try JSONDecoder().decode(ExportPackage.Manifest.self, from: Data(reports.json.utf8))
        XCTAssertEqual(delivery.project, project.name)
        XCTAssertEqual(delivery.registeredBy, author)
        let exported = try XCTUnwrap(delivery.rooms.first)
        XCTAssertEqual(exported.name, room.name)
        let record = try XCTUnwrap(exported.parts.first)
        XCTAssertEqual(record.part, part)
        XCTAssertEqual(record.sources, [part])
        XCTAssertEqual(record.ocr.first?.lines, lines)
    }

    @MainActor
    func testDocumentationStatusStaysWithTheFrozenPartsAndOriginal() throws {
        let motor = try LocalMotor(directory: directory)
        let wallID = UUID(), copyID = UUID()
        var door = Part(id: "M-001", name: "Dør mod gården", wall: "Vest", position: "", kind: "Dør",
                        width: 82, widthSource: "Målt med målebånd", condition: "Ikke vurderet", requiresControlWidth: true)
        var handle = Part(id: "M-002", name: "Greb ved døren", wall: "Vest", position: "", kind: "Dørgreb", condition: "Brugsspor")
        let roomID = UUID(), wallBytes = try imageBytes(.heic)
        try motor.captureOriginal(wallBytes, photoID: wallID, roomID: roomID, fileExtension: "heic",
                                  contentType: "public.heic", tasks: [PhotoAnalysis.detectionTask])
        try motor.captureOriginal(imageBytes(.png), photoID: copyID, roomID: roomID, fileExtension: "png",
                                  contentType: "public.png", tasks: [SurfaceModel.task])
        let jobs = try motor.jobs(roomID: roomID)
        let wallPhoto = try XCTUnwrap(jobs.first { $0.photo.id == wallID }?.photo)
        let surfaceCopy = try XCTUnwrap(jobs.first { $0.photo.id == copyID }?.photo)
        door.photo = wallPhoto.assetPath
        handle.photo = surfaceCopy.assetPath
        let room = Room(id: roomID, name: "Depot", parts: [door, handle])
        let project = Project(name: "Ejendom", rooms: [room])
        _ = try motor.saveCatalogue([project], imagePackReady: false, expectedRevision: 0)
        let book = FieldBook(openMotor: { motor }, legacyDefaults: nil)
        XCTAssertTrue(book.setPartDocumented(true, projectID: project.id, roomID: room.id, partID: door.id))

        let oldStage = directory.appendingPathComponent("før-sletning.partial")
        let frozen = try motor.beginExport(projectID: project.id, roomID: room.id, staging: oldStage)
        try book.delete(.photo(project.id, room.id, wallID))
        XCTAssertFalse(FileManager.default.fileExists(atPath: try motor.assetURL(for: wallPhoto.assetPath).path))
        let newStage = directory.appendingPathComponent("efter-sletning.partial")
        let current = try motor.beginExport(projectID: project.id, roomID: room.id, staging: newStage)
        XCTAssertGreaterThan(current.revision, frozen.revision)

        for (snapshot, staging, marked) in [(frozen, oldStage, true), (current, newStage, false)] {
            var fixtures: [String: ExportFixture] = [:]
            let manifest = try ExportPackage.manifest(from: snapshot, registeredBy: "", fixtures: &fixtures)
            let previews = ExportPackage.previews(manifest, motor: motor, folder: staging.deletingPathExtension(), fixtures: &fixtures)
            XCTAssertNil(previews.full[wallPhoto.assetPath])
            XCTAssertNotNil(previews.full[surfaceCopy.assetPath])
            let reports = try ExportPackage.reports(manifest, snapshot: snapshot, roomID: room.id, previews: previews)
            XCTAssertEqual(reports.html.contains("Åbn originalfoto"), marked)
            let progress = "\(marked ? 1 : 0) af 2 registrerede dele dokumenteret"
            let notice = marked ? "2 analyser med forbehold" : "1 analyse med forbehold"
            XCTAssertTrue(reports.html.contains("<summary><span>Depot</span> · \(progress) · <strong>\(notice)</strong></summary>"))
            let rows = reports.csv.components(separatedBy: "\r\n")
            XCTAssertTrue(rows[0].contains("\"Bekræftede billedforslag fra rumfoto\",\"Dokumentationsstatus\",\"Projekt-ID\",\"Rum-ID\","))
            let decoded = try JSONDecoder().decode(ExportPackage.Manifest.self, from: Data(reports.json.utf8))
            let records = try XCTUnwrap(decoded.rooms.first?.parts)
            XCTAssertEqual(Set(records.map(\.part.id)), [door.id, handle.id])
            let expected: [(Part, PartDocumentationStatus, String, MotorPhoto?)] = [
                (door, marked ? .documented : .missingPhoto, marked ? "Dokumenteret" : "Mangler foto", marked ? wallPhoto : nil),
                (handle, .missingPhoto, "Mangler foto", surfaceCopy)
            ]
            for (part, status, label, photo) in expected {
                let article = try article(in: reports.html, room: roomID, id: part.id)
                let row = try XCTUnwrap(rows.first { $0.hasPrefix("\"Ejendom\",\"Depot\",\"\(part.id)\",") })
                let record = try XCTUnwrap(records.first { $0.part.id == part.id })
                let summary = article.components(separatedBy: "<details")[0]
                XCTAssertTrue(summary.contains("<h3>\(part.name)</h3>"))
                XCTAssertTrue(summary.contains("<code>\(part.id)</code><strong>\(label)</strong>"))
                XCTAssertTrue(row.contains(",\"\(label)\",\"\(project.id.uuidString)\",\"\(roomID.uuidString)\","))
                XCTAssertEqual(record.documentationStatus, status)
                XCTAssertEqual(record.photos.compactMap(\.photoID), photo.map { [$0.id] } ?? [])
                let file = try XCTUnwrap(reports.navigation.first { $0.path.hasSuffix("/dele/\(part.id).json") })
                let passport = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(file.content.utf8)) as? [String: Any])
                XCTAssertEqual(passport["canonicalID"] as? String, part.id)
                XCTAssertEqual(passport["documentationStatus"] as? String, status.rawValue)
                if let photo {
                    XCTAssertTrue(summary.contains("<a class=\"photo\" href=\"\(photo.assetPath)\""))
                    XCTAssertTrue(row.contains("\"\(photo.assetPath)\""))
                    let sources = try XCTUnwrap(passport["sources"] as? [[String: Any]])
                    let photos = try XCTUnwrap(sources.first?["photos"] as? [[String: Any]])
                    XCTAssertEqual(photos.first?["photoID"] as? String, photo.id.uuidString)
                    XCTAssertEqual(photos.first?["path"] as? String, photo.assetPath)
                }
            }
            XCTAssertTrue(reports.html.contains("M-001 · Tilstand ikke vurderet"))
            XCTAssertEqual(reports.html.contains(wallPhoto.assetPath), marked)
            let zip = staging.deletingPathExtension().appendingPathExtension("zip")
            try motor.finishExport(staging: staging, destination: zip, reports: reports, fixtures: Array(fixtures.values))
            let attachment = XCTAttachment(contentsOfFile: zip)
            attachment.name = "Tjekliste-" + zip.lastPathComponent
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    func testNavigationResolvesUnsafeIDsAliasesAndScopesDuplicateRoomNames() throws {
        let motor = try LocalMotor(directory: directory)
        let sources = Fixtures.radiators("A/../Æ`del\n", "R-099")
        let name = "Musik [øst](../)\n# titel"
        var grouped = Room(name: name, parts: [sources[0]], pair: sources.map(\.id), duplicateAnswer: .same,
                           mergedPart: sources[1], mergedIndex: 1)
        var estimated = sources[0]
        estimated.widthSource = "Anslået af registrant"
        estimated.note = "privat i andet rum"
        let other = Room(name: name, parts: [estimated])
        try grouped.reconcile(using: motor)
        let project = Project(name: "Test", rooms: [grouped, other])
        _ = try motor.saveCatalogue([project], imagePackReady: false, expectedRevision: 0)
        for scope in [nil, Optional(grouped.id)] {
            let stage = directory.appendingPathComponent(UUID().uuidString)
            let snapshot = try motor.beginExport(projectID: project.id, roomID: scope, staging: stage)
            var fixtures: [String: ExportFixture] = [:]
            let manifest = try ExportPackage.manifest(from: snapshot, registeredBy: "", fixtures: &fixtures)
            let files = Dictionary(uniqueKeysWithValues: try ArchiveNavigation.files(manifest, snapshot: snapshot, roomID: scope)
                .map { ($0.path, $0.content) })
            func data(_ path: String) throws -> [String: Any] {
                let text = try XCTUnwrap(files[path])
                return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
            }
            let map = try data("manifest.json")
            XCTAssertEqual(map["scope"] as? String, scope == nil ? "project" : "room")
            XCTAssertEqual(map["physicalPartCount"] as? Int, scope == nil ? 2 : 1)
            let ids = try data("del-id.json")
            XCTAssertEqual((ids[sources[0].id] as? [[String: Any]])?.count, scope == nil ? 2 : 1)
            let alias = try XCTUnwrap((ids[sources[1].id] as? [[String: Any]])?.first)
            XCTAssertEqual(alias["canonicalID"] as? String, sources[0].id)
            let path = try XCTUnwrap(alias["passport"] as? String)
            XCTAssertFalse(path.contains(".."))
            let passport = try data(path)
            XCTAssertEqual(passport["aliases"] as? [String], [sources[1].id])
            XCTAssertEqual(passport["humanIdentityStatus"] as? String, "see_confirmed_pairs")
            let observations = try XCTUnwrap(passport["sources"] as? [[String: Any]])
            XCTAssertEqual(observations.count, 2)
            let photoPaths = observations.flatMap { ($0["photos"] as? [[String: Any]]) ?? [] }.compactMap { $0["path"] as? String }
            XCTAssertEqual(Set(photoPaths), Set(fixtures.keys.map { "fotos/" + $0 }))
            let roomGuide = "rum/" + grouped.id.uuidString.lowercased() + "/README.md"
            let content = try XCTUnwrap(files[roomGuide])
            let localPath = "dele/" + URL(fileURLWithPath: path).lastPathComponent
            XCTAssertTrue(content.contains("](\(localPath))"))
            let url = URL(fileURLWithPath: "/" + roomGuide).deletingLastPathComponent().appendingPathComponent(localPath)
            XCTAssertEqual(url.standardizedFileURL.path, "/" + path)
            let all = files.values.joined()
            XCTAssertEqual(all.contains(estimated.note), scope == nil)
            XCTAssertEqual(all.contains(other.id.uuidString), scope == nil)
            XCTAssertEqual(all.contains("\"status\" : \"estimated\""), scope == nil)
        }
    }

    func testBundledMusicRoomPassportsHaveExamplePhotos() throws {
        let book = FieldBook(openMotor: { try LocalMotor(directory: directory) }, legacyDefaults: nil)
        let project = try XCTUnwrap(book.projects.first)
        let room = try XCTUnwrap(project.rooms.first)
        let motor = try XCTUnwrap(book.motor)
        let snapshot = try motor.beginExport(projectID: project.id, roomID: room.id, staging: directory.appendingPathComponent("demo.partial"))
        var fixtures: [String: ExportFixture] = [:]
        let manifest = try ExportPackage.manifest(from: snapshot, registeredBy: "", fixtures: &fixtures)
        let reports = try ExportPackage.reports(manifest, snapshot: snapshot, roomID: room.id)
        XCTAssertTrue(reports.html.contains("<strong>Afventer markering</strong>"))
        XCTAssertFalse(reports.html.contains("Registreret af Ikke angivet"))
        XCTAssertTrue(reports.html.contains("href=\"#sources\">\(room.openQuestions.count) åbne spørgsmål</a>"))
        XCTAssertTrue(reports.csv.contains(",\"Afventer markering\""))
        let files = reports.navigation
        let passports = files.filter { $0.path.contains("/dele/") }
        XCTAssertEqual(passports.count, 2)
        for file in passports {
            let passport = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(file.content.utf8)) as? [String: Any])
            let id = try XCTUnwrap(passport["canonicalID"] as? String)
            let status = id == "R-014" ? PartDocumentationStatus.missingCloseup : .readyToMark
            XCTAssertEqual(passport["documentationStatus"] as? String, status.rawValue)
            let sources = try XCTUnwrap(passport["sources"] as? [[String: Any]])
            let photos = try XCTUnwrap(sources.first?["photos"] as? [[String: Any]])
            XCTAssertEqual(photos.first?["kind"] as? String, "example")
            let path = try XCTUnwrap(photos.first?["path"] as? String)
            XCTAssertTrue(fixtures.keys.contains(String(path.dropFirst("fotos/".count))))
        }
        let zip = try ExportPackage.create(motor: motor, projectID: project.id, roomID: room.id)
        defer { try? FileManager.default.removeItem(at: zip.deletingLastPathComponent()) }
        XCTAssertEqual(zip.lastPathComponent, "Musiklokale.zip")
        let attachment = XCTAttachment(contentsOfFile: zip)
        attachment.name = "Musiklokale-demo.zip"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// The standard fixture is always exercised. An explicitly supplied local catalogue can be
    /// replayed from a disposable copy and its ZIP attachments inspected outside the simulator.
    func testReopenedCatalogueDeliversProjectAndIndividualRooms() throws {
        let fm = FileManager.default
        let input = ProcessInfo.processInfo.environment["UNBUILT_TEST_DELIVERY_INPUT"]
        if let input { try fm.copyItem(at: URL(fileURLWithPath: input, isDirectory: true), to: directory) }
        let book = FieldBook(openMotor: { try LocalMotor(directory: directory) }, legacyDefaults: nil)
        XCTAssertNil(book.storageError)
        let motor = try XCTUnwrap(book.motor)
        for project in book.projects {
            for id in [nil] + project.rooms.map({ Optional($0.id) }) {
                let zip = try ExportPackage.create(motor: motor, projectID: project.id, roomID: id)
                defer { try? fm.removeItem(at: zip.deletingLastPathComponent()) }
                XCTAssertGreaterThan(try zip.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0, 0)
                if input != nil {
                    let attachment = XCTAttachment(contentsOfFile: zip)
                    attachment.name = zip.lastPathComponent
                    attachment.lifetime = .keepAlways
                    add(attachment)
                }
            }
        }
    }
}
