import XCTest
import UIKit
import ImageIO
import UniformTypeIdentifiers
@testable import UNBUILT

final class PhotoAnalysisTests: XCTestCase {
    func testLatestPhotoStatusRequiresItsOwnCompletedResult() throws {
        let photo = MotorPhoto(photoID: UUID(), roomID: UUID(), assetPath: "originals/room.jpg")
        let other = MotorPhoto(photoID: UUID(), roomID: photo.roomID, assetPath: "originals/other.jpg")
        func job(_ state: PhotoJob.State, photo: MotorPhoto, id: Int64 = 10) -> PhotoJob {
            PhotoJob(id: id, photo: photo, task: PhotoAnalysis.detectionTask.task,
                     revision: PhotoAnalysis.detectionTask.revision, input: nil, state: state, attempt: 1, error: nil)
        }
        let door = Detection(index: 0, label: "door", confidence: 1, box: .zero)
        let result = try MotorPayload(schema: PhotoAnalysis.detectionsSchema, value: [door])
        let done = job(.done, photo: photo)
        let observation = PhotoObservation(job: done, result: result)
        XCTAssertEqual(done.latestPhotoSummary(observation: observation), "Seneste foto · Dør")
        XCTAssertEqual(job(.pending, photo: photo).latestPhotoSummary(observation: observation), "Seneste foto afventer analyse")
        XCTAssertEqual(job(.running, photo: photo).latestPhotoSummary(observation: observation), "Analyserer seneste foto …")
        XCTAssertEqual(job(.retryable, photo: photo).latestPhotoSummary(observation: observation), "Analyse afbrudt")
        for stale in [job(.done, photo: other), job(.done, photo: photo, id: 11)] {
            XCTAssertEqual(stale.latestPhotoSummary(observation: observation), "Resultatet for seneste foto er utilgængeligt")
        }
    }

    private func image(text: String) -> Data {
        let size = CGSize(width: 1050, height: 330)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).pngData { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            (text as NSString).draw(at: CGPoint(x: 50, y: 80), withAttributes: [
                .font: UIFont.monospacedSystemFont(ofSize: 64, weight: .semibold),
                .foregroundColor: UIColor.black
            ])
        }
    }

    @MainActor
    func testRoomCaptureReturnsBeforeAnalysisAndOtherRoomsCanFinishAndRetry() async throws {
        let held = UUID(), second = UUID(), failed = UUID()
        let gate = AsyncStream<Void>.makeStream()
        let otherGate = AsyncStream<Void>.makeStream()
        let timeout = Task {
            do { try await Task.sleep(for: .seconds(5)) } catch { return }
            gate.continuation.finish()
            otherGate.continuation.finish()
            XCTFail("Kameraet eller det andet rum ventede på den blokerede analyse.")
        }
        defer { timeout.cancel(); gate.continuation.finish(); otherGate.continuation.finish() }
        let door = Detection(index: 1, label: "door", confidence: 1, box: .zero)
        let result = try MotorPayload(schema: PhotoAnalysis.detectionsSchema, value: [door])
        let book = FieldBook(openMotor: { try LocalMotor.open(demoOnly: true, testing: false, reset: false) },
                             legacyDefaults: nil) { job, _ in
            if job.photo.id == held {
                for await _ in gate.stream { break }
            } else if job.photo.id == second {
                for await _ in otherGate.stream { break }
            } else if job.photo.id == failed, job.attempt == 1 {
                throw MotorError("Afbrudt analyse")
            }
            return result
        }
        let motor = try XCTUnwrap(book.motor)
        let pid = try XCTUnwrap(book.projects.last?.id)
        let rid = try XCTUnwrap(book.startRoom(pid)), other = try XCTUnwrap(book.startRoom(pid))
        let bytes = image(text: "")
        let camera = PhotoCaptureMetadata(source: PhotoCaptureMetadata.cameraSource)
        try await book.ingest(bytes, photoID: held, projectID: pid, roomID: rid, metadata: camera)
        let job = try XCTUnwrap(book.photoJobs[rid]?.first)
        XCTAssertEqual(job.state, .running)
        XCTAssertNil(book.photoResults[job.id])
        XCTAssertEqual(try Data(contentsOf: motor.assetURL(for: job.photo.assetPath)), bytes)
        XCTAssertTrue(book.updateRoom(pid, rid) { $0.name = "Min rettelse" })

        let middle = try XCTUnwrap(book.startRoom(pid))
        try await book.ingest(bytes, photoID: second, projectID: pid, roomID: middle, metadata: camera)
        let metadata = PhotoCaptureMetadata(source: "Fotos")
        let queued = Task {
            try await book.ingest(bytes, photoID: failed, projectID: pid, roomID: other, metadata: metadata)
        }
        let deadline = Date().addingTimeInterval(2)
        while book.photoJobs[other]?.first == nil && Date() < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertEqual(book.photoJobs[other]?.first?.state, .pending)
        otherGate.continuation.finish()
        try await queued.value
        XCTAssertEqual(book.photoJobs[middle]?.map(\.state), [.done])
        let retry = try XCTUnwrap(book.photoJobs[other]?.first)
        XCTAssertEqual(retry.state, .retryable)
        XCTAssertNil(book.storageError)
        try await book.ingest(bytes, photoID: failed, projectID: pid, roomID: other, metadata: metadata)
        XCTAssertEqual(book.photoJobs[other], [retry])
        try await book.retryPhoto(retry)
        try await book.ingest(bytes, photoID: failed, projectID: pid, roomID: other, metadata: metadata)
        XCTAssertEqual(book.room(pid, other)?.parts.compactMap { $0.detection?.photoID }, [failed])
        XCTAssertEqual(book.photoJobs[other]?.map(\.attempt), [2])
        XCTAssertTrue(try motor.observations(roomID: rid).isEmpty)
        gate.continuation.finish()
        try await book.resumePhotos()
        XCTAssertEqual(book.room(pid, rid)?.name, "Min rettelse")
        XCTAssertEqual(book.room(pid, rid)?.parts.compactMap { $0.detection?.photoID }, [held])
        XCTAssertEqual(book.photoJobs[rid]?.map(\.state), [.done])
    }

    @MainActor
    func testDeletingPhotoBeforeAnalysisFinishesDoesNotRestoreIt() async throws {
        let gate = AsyncStream<Void>.makeStream()
        defer { gate.continuation.finish() }
        let book = FieldBook(openMotor: { try LocalMotor.open(demoOnly: true, testing: false, reset: false) },
                             legacyDefaults: nil) { _, _ in
            for await _ in gate.stream { break }
            return try MotorPayload(schema: PhotoAnalysis.detectionsSchema,
                                    value: [Detection(index: 1, label: "door", confidence: 1, box: .zero)])
        }
        let pid = try XCTUnwrap(book.projects.last?.id), rid = try XCTUnwrap(book.startRoom(pid))
        let id = UUID()
        try await book.ingest(image(text: ""), photoID: id, projectID: pid, roomID: rid,
                              metadata: PhotoCaptureMetadata(source: PhotoCaptureMetadata.roomScanSource))
        let job = try XCTUnwrap(book.photoJobs[rid]?.first)
        try book.delete(.photo(pid, rid, id))
        gate.continuation.finish()
        try await book.resumePhotos()
        XCTAssertNil(book.photoResults[job.id])
        XCTAssertEqual(book.photoJobs[rid], [])
        XCTAssertEqual(book.room(pid, rid)?.parts, [])
        XCTAssertNil(book.storageError)
    }

    @MainActor
    func testSecondaryPlateSearchAndArchiveKeepTheOriginalVisionReading() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        func open() -> FieldBook {
            FieldBook(openMotor: { try LocalMotor(directory: directory) }, legacyDefaults: nil)
        }
        let photo = image(text: "TYPE ZB 9137"), photoID = UUID()
        var sources = Fixtures.radiators()
        sources[0].plateAnswer = "V-4210"
        let room = Room(name: "Vest", parts: sources, pair: sources.map(\.id), duplicateAnswer: .same)
        let project = Project(name: "Mærkeplader", rooms: [room])
        let raw = "TYPE ZB 9137", corrected = "TYPE ZB 9138"
        func check(_ book: FieldBook, answer: String?, name: String) throws {
            let saved = try XCTUnwrap(book.project(project.id))
            let catalogue = SearchCatalogue(project: saved)
            let hit = try XCTUnwrap(catalogue.parts.first)
            XCTAssertEqual(catalogue.parts.count, 1)
            XCTAssertTrue(SearchFilters("V-4210").matches(hit))
            XCTAssertEqual(SearchFilters("9137").matches(hit), answer == raw)
            XCTAssertEqual(SearchFilters("9138").matches(hit), answer == corrected)
            XCTAssertEqual(hit.details.contains("Kilde-ID · R-015"), answer == nil)
            let motor = try XCTUnwrap(book.motor)
            let staging = directory.appendingPathComponent(name + ".partial")
            let snapshot = try motor.beginExport(projectID: project.id, roomID: nil, staging: staging)
            var fixtures: [String: ExportFixture] = [:]
            let manifest = try ExportPackage.manifest(from: snapshot, registeredBy: "", fixtures: &fixtures)
            let record = try XCTUnwrap(manifest.rooms.first?.parts.first)
            XCTAssertEqual(record.sources.map(\.plateAnswer), ["V-4210", answer])
            XCTAssertEqual(record.sources.map(\.plateConfirmationPhotoID), [nil, answer == raw ? photoID : nil])
            XCTAssertEqual(record.ocr.map(\.sourceID), ["R-015"])
            XCTAssertEqual(record.ocr.first?.lines.map(\.text), [raw])
            let reports = try ExportPackage.reports(manifest, snapshot: snapshot, roomID: nil)
            XCTAssertTrue(reports.html.lowercased().contains("data-search=\"\(hit.text)\""))
            XCTAssertTrue(reports.html.contains("<li>\(raw)</li>"))
            XCTAssertEqual(reports.html.contains("Mærkeplade · bekræftet tekstforslag"), answer == raw)
            if answer == corrected {
                XCTAssertTrue(reports.html.contains("<dt>Mærkeplade · angivet af registrant</dt><dd>\(corrected)</dd>"))
                XCTAssertTrue(reports.csv.contains("R-015 · " + corrected))
            }
            let file = try XCTUnwrap(reports.navigation.first { $0.path.hasSuffix("/dele/R-014.json") })
            let passport = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(file.content.utf8)) as? [String: Any])
            let members = try XCTUnwrap(passport["sources"] as? [[String: Any]])
            let plate = try XCTUnwrap(members.last?["nameplate"] as? [String: String])
            XCTAssertEqual(plate["value"], answer)
            XCTAssertEqual(plate["status"], answer == nil ? "unknown" : answer == raw ? "human_confirmed" : "human_reported")
            XCTAssertEqual(plate["photoID"], answer == raw ? photoID.uuidString : nil)
            let zip = directory.appendingPathComponent(name + ".zip")
            try motor.finishExport(staging: staging, destination: zip, reports: reports, fixtures: Array(fixtures.values))
            let archive = try Data(contentsOf: zip)
            XCTAssertNotNil(archive.range(of: photo))
            XCTAssertNotNil(archive.range(of: Data(file.content.utf8)))
            let attachment = XCTAttachment(contentsOfFile: zip)
            attachment.name = zip.lastPathComponent
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        do {
            let motor = try LocalMotor(directory: directory)
            _ = try motor.saveCatalogue([project], imagePackReady: true, expectedRevision: 0)
            let book = FieldBook(openMotor: { motor }, legacyDefaults: nil)
            try await book.ingest(photo, photoID: photoID, projectID: project.id, roomID: room.id, partID: "R-015",
                                  metadata: PhotoCaptureMetadata(source: "Fotos"))
            let job = try XCTUnwrap(book.photoJobs[room.id]?.first)
            try check(book, answer: nil, name: "01-forslag")
            XCTAssertTrue(book.savePlate(raw, for: job, projectID: project.id))
            try check(book, answer: raw, name: "02-bekraeftet")
            XCTAssertTrue(book.savePlate(corrected, for: job, projectID: project.id))
        }
        try check(open(), answer: corrected, name: "03-rettet")
    }

    @MainActor
    func testRealDetectorOCRAndIdempotentRecovery() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        func open() -> FieldBook {
            FieldBook(openMotor: { try LocalMotor(directory: directory) }, legacyDefaults: nil)
        }
        let photoID = UUID(), plateID = UUID()
        let location = PhotoCaptureMetadata(source: "Filer", wall: "Vestvæg", position: "Depot")
        let bytes = try Data(contentsOf: XCTUnwrap(Bundle.main.url(forResource: "music-room", withExtension: "jpg")))
        var book: FieldBook? = open()
        let projectID = try XCTUnwrap(book?.projects.last?.id)
        let roomID = try XCTUnwrap(book?.startRoom(projectID))
        let partID: String
        do {
            let book = try XCTUnwrap(book)
            try await book.ingest(bytes, photoID: photoID, projectID: projectID, roomID: roomID, metadata: location)
            let parts = try XCTUnwrap(book.room(projectID, roomID)).parts
            let radiators = parts.filter { $0.detection?.detection.label == "radiator" }
            XCTAssertGreaterThanOrEqual(radiators.count, 2)
            XCTAssertTrue(parts.contains { $0.detection?.detection.label == "door" })
            let positions = radiators.compactMap { $0.detection?.detection.box.midX }
            XCTAssertTrue(positions.contains { $0 < 0.5 })
            XCTAssertTrue(positions.contains { $0 > 0.6 })
            XCTAssertEqual(Set(radiators.compactMap { $0.detection.map { NSCoder.string(for: $0.detection.box) } }).count, radiators.count)
            XCTAssertTrue(radiators.allSatisfy { $0.wall == "Vestvæg" && $0.position == "Depot" && $0.detection?.photoID == photoID })
            let radiator = try XCTUnwrap(radiators.first)
            partID = radiator.id
            let stored = try XCTUnwrap(book.motor?.assetURL(for: XCTUnwrap(radiator.photo)))
            XCTAssertEqual(try Data(contentsOf: stored), bytes)

            try await book.ingest(image(text: "SERIE KX 7842"), photoID: plateID, projectID: projectID, roomID: roomID,
                                  partID: partID, metadata: PhotoCaptureMetadata(source: "Kamera"))
            let plate = try XCTUnwrap(book.photoJobs[roomID]?.first { $0.photo.id == plateID })
            XCTAssertEqual(plate.state, .done, plate.error ?? "")
            XCTAssertTrue(book.lines(for: plate).map(\.text).joined(separator: " ").contains("7842"))
            XCTAssertNil(book.room(projectID, roomID)?.parts.first { $0.id == partID }?.plateAnswer)
            XCTAssertTrue(book.updateRoom(projectID, roomID) {
                let i = $0.parts.firstIndex { $0.id == partID }!
                $0.parts[i].name = "Registrants navn"
                $0.parts[i].kind = "Bekræftet radiatortype"
                $0.parts[i].typeSource = "Bekræftet af registrant"
                $0.parts[i].plateAnswer = "Bekræftet 7842"
            })
            try await book.ingest(bytes, photoID: photoID, projectID: projectID, roomID: roomID, metadata: location)
            XCTAssertEqual(book.room(projectID, roomID)?.parts.count, parts.count)

            let blank = image(text: "")
            try await book.ingest(blank, photoID: UUID(), projectID: projectID, roomID: roomID, metadata: location)
            try await book.ingest(blank, photoID: UUID(), projectID: projectID, roomID: roomID, partID: partID, metadata: location)
            let jobs = try XCTUnwrap(book.photoJobs[roomID])
            XCTAssertEqual(jobs.count, 4)
            XCTAssertTrue(jobs.allSatisfy { $0.state == .done }, jobs.compactMap(\.error).joined())
            XCTAssertTrue(book.lines(for: try XCTUnwrap(jobs.last)).isEmpty)
            XCTAssertEqual(book.room(projectID, roomID)?.parts.count, parts.count)
        }
        book = nil
        let reopened = open()
        let part = try XCTUnwrap(reopened.room(projectID, roomID)?.parts.first { $0.id == partID })
        XCTAssertEqual(part.name, "Registrants navn")
        XCTAssertEqual(part.kind, "Bekræftet radiatortype")
        XCTAssertEqual(part.plateAnswer, "Bekræftet 7842")
        XCTAssertEqual(reopened.photoJobs[roomID]?.count, 4)
        let plate = try XCTUnwrap(reopened.photoJobs[roomID]?.first { $0.photo.id == plateID })
        XCTAssertTrue(reopened.lines(for: plate).map(\.text).joined().contains("7842"))
    }

    @MainActor
    func testEXIFRotatedWallKeepsBoxesOnTheUprightParts() async throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "music-room", withExtension: "jpg"))
        let source = try XCTUnwrap(UIImage(contentsOfFile: url.path)?.cgImage)
        let rawSize = CGSize(width: source.height, height: source.width)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let rotated = UIGraphicsImageRenderer(size: rawSize, format: format).image { _ in
            UIImage(cgImage: source, scale: 1, orientation: .left).draw(in: CGRect(origin: .zero, size: rawSize))
        }
        let bytes = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(bytes, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(rotated.cgImage), [
            kCGImagePropertyOrientation: CGImagePropertyOrientation.right.rawValue,
            kCGImageDestinationLossyCompressionQuality: 0.98
        ] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        let book = FieldBook(demoOnly: true)
        let projectID = try XCTUnwrap(book.projects.last?.id)
        let roomID = try XCTUnwrap(book.startRoom(projectID))
        try await book.ingest(bytes as Data, photoID: UUID(), projectID: projectID, roomID: roomID,
                              metadata: PhotoCaptureMetadata(source: "Kamera"))
        try await book.resumePhotos()
        let boxes = try XCTUnwrap(book.room(projectID, roomID)).parts.compactMap(\.detection).map(\.detection)
        let radiators = boxes.filter { $0.label == "radiator" }.map(\.box)
        XCTAssertTrue(radiators.contains { $0.contains(CGPoint(x: 0.35, y: 0.62)) })
        XCTAssertTrue(radiators.contains { $0.contains(CGPoint(x: 0.78, y: 0.62)) })
        XCTAssertTrue(boxes.contains { $0.label == "door" && $0.box.contains(CGPoint(x: 0.10, y: 0.48)) })
    }

    @MainActor
    func testUnreadableResultAfterInterruptedAnalysisKeepsOtherFindsAndEditsAcrossRestarts() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = Room(name: "Vest"), later = Room(name: "Øst")
        let project = Project(name: "Prøve", rooms: [first, later])
        let task = PhotoAnalysis.detectionTask
        let original = image(text: "Vest")
        let metadata = try MotorPayload(schema: "field-photo/1", value: PhotoCaptureMetadata(source: "Fotos", wall: "Vestvæg"))
        let broken = try MotorPayload(schema: PhotoAnalysis.detectionsSchema, value: ["forkert": "format"])
        let door = Detection(index: 3, label: "door", confidence: 0.9, box: .zero)
        let good = try MotorPayload(schema: PhotoAnalysis.detectionsSchema, value: [door])
        let interrupted: PhotoJob
        do {
            let motor = try LocalMotor(directory: directory)
            _ = try motor.saveCatalogue([project], imagePackReady: true, expectedRevision: 0)
            try motor.captureOriginal(original, photoID: UUID(), roomID: first.id, fileExtension: "png",
                                      contentType: "public.png", metadata: metadata, tasks: [task])
            interrupted = try XCTUnwrap(motor.claim(task: task.task))
        }
        do {
            let book = FieldBook(openMotor: { try LocalMotor(directory: directory) }, legacyDefaults: nil) { _, _ in broken }
            let before = DeliveryVersion(book: book, projectID: project.id, roomID: first.id)
            XCTAssertEqual(before.analysis.pending, 1)
            try await book.resumePhotos()
            let job = try XCTUnwrap(book.photoJobs[first.id]?.first)
            XCTAssertEqual(job.id, interrupted.id)
            XCTAssertEqual(job.attempt, interrupted.attempt + 1)
            XCTAssertEqual(job.state, .done)
            let observation = try XCTUnwrap(book.photoResults[job.id])
            let issue = try XCTUnwrap(observation.unreadable)
            XCTAssertEqual(issue.photoID, job.photo.id)
            XCTAssertEqual(job.latestPhotoSummary(observation: observation, wall: first), issue.message)
            XCTAssertTrue(issue.message.contains("kan ikke læses"))
            XCTAssertEqual(observation.result, broken)
            XCTAssertNil(book.storageError)
            XCTAssertEqual(book.room(project.id, first.id)?.parts, [])
            let after = DeliveryVersion(book: book, projectID: project.id, roomID: first.id)
            XCTAssertNotEqual(before, after)
            XCTAssertEqual(after.analysis.unreadableResults, [issue])
            XCTAssertEqual(after.analysis.retryable, 0)
            let motor = try XCTUnwrap(book.motor)
            let zip = try ExportPackage.create(motor: motor, projectID: project.id, roomID: first.id, matching: after)
            try FileManager.default.removeItem(at: zip.deletingLastPathComponent())
            // These observations have committed, but have not yet been projected into the catalogue.
            for room in [first, later] {
                try motor.captureOriginal(original, photoID: UUID(), roomID: room.id, fileExtension: "png",
                                          contentType: "public.png", metadata: metadata, tasks: [task])
                try motor.complete(XCTUnwrap(motor.claim(task: task.task)), result: good)
            }
        }
        for launch in 1...2 {
            let book = FieldBook(openMotor: { try LocalMotor(directory: directory) }, legacyDefaults: nil)
            XCTAssertNil(book.storageError)
            let motor = try XCTUnwrap(book.motor)
            XCTAssertEqual(book.photoResults.count, 3)
            XCTAssertEqual(book.photoJobs[first.id]?.count, 2)
            XCTAssertEqual(book.photoJobs[later.id]?.count, 1)
            XCTAssertEqual(book.photoResults[interrupted.id]?.result, broken)
            XCTAssertEqual(book.photoResults[interrupted.id]?.job.photo.metadata, metadata)
            XCTAssertEqual(try Data(contentsOf: motor.assetURL(for: interrupted.photo.assetPath)), original)
            XCTAssertNil(DeliveryVersion(book: book, projectID: project.id, roomID: later.id).analysis.warning)
            for room in [first, later] {
                let parts = try XCTUnwrap(book.room(project.id, room.id)?.parts)
                XCTAssertEqual(parts.map(\.name), [launch == 1 ? "Dør" : "Rettet i " + room.name])
                XCTAssertEqual(parts.first?.wall, "Vestvæg")
                if launch == 1 {
                    let id = try XCTUnwrap(parts.first?.id)
                    XCTAssertTrue(book.updateRoom(project.id, room.id) { $0.changeSource(id) { $0.name = "Rettet i " + room.name } })
                }
            }
        }
    }

    func testProjectsAlreadyCompletedDetectionAtNextLaunch() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let room = Room(name: "Vest"), projectID = UUID()
        do {
            let motor = try LocalMotor(directory: directory)
            _ = try motor.saveCatalogue([Project(id: projectID, name: "Test", rooms: [room])], imagePackReady: false, expectedRevision: 0)
            let task = PhotoAnalysis.detectionTask
            try motor.captureOriginal(image(text: ""), photoID: UUID(), roomID: room.id, fileExtension: "png",
                                      contentType: "public.png", tasks: [task])
            let job = try XCTUnwrap(motor.claim(task: task.task))
            let detection = Detection(index: 3, label: "door", confidence: 0.88, box: CGRect(x: 0.2, y: 0.1, width: 0.2, height: 0.3))
            try motor.complete(job, result: MotorPayload(schema: PhotoAnalysis.detectionsSchema, value: [detection]))
        }
        for _ in 0..<2 {
            let book = FieldBook(openMotor: { try LocalMotor(directory: directory) }, legacyDefaults: nil)
            XCTAssertNil(book.storageError)
            XCTAssertEqual(book.room(projectID, room.id)?.parts.map(\.name), ["Dør"])
        }
    }
}
