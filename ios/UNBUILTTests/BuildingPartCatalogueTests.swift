import CoreImage
import UIKit
import XCTest
@testable import UNBUILT

@MainActor
final class BuildingPartCatalogueTests: XCTestCase {
    private func fixture(_ name: String) throws -> URL {
        try XCTUnwrap(Bundle(for: Self.self).url(forResource: name, withExtension: "jpg"))
    }

    private func preview(_ url: URL) async throws -> [LivePartSegment] {
        let image = try OriginalImage.thumbnail(url, maxSize: 960)
        var buffer: CVPixelBuffer?
        XCTAssertEqual(CVPixelBufferCreate(nil, image.height, image.width, kCVPixelFormatType_32BGRA,
                                           [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer), kCVReturnSuccess)
        let pixels = try XCTUnwrap(buffer)
        CIContext().render(CIImage(cgImage: image).oriented(.left), to: pixels)
        return try await PhotoAnalysis.shared.liveSegments(pixels)
    }

    private func attachOverlay(_ parts: [LivePartSegment], photo url: URL, name: String) throws {
        let photo = UIImage(cgImage: try OriginalImage.thumbnail(url, maxSize: 760))
        let bounds = CGRect(origin: .zero, size: photo.size), overlay = LivePartOverlay()
        overlay.frame = bounds
        let frame = LivePartFrame(timestamp: 0, luminance: [0], viewport: bounds.size, portraitImageRect: bounds)
        _ = overlay.show(parts, frame: frame)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(bounds: bounds, format: format).image { context in
            photo.draw(in: bounds)
            overlay.layer.render(in: context.cgContext)
        }
        let attachment = XCTAttachment(image: image)
        attachment.name = "Kameraforslag – " + name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testRealPhotosReachPreviewFieldBookSearchAndExport() async throws {
        let catalogue = try XCTUnwrap(BuildingPartCatalogue.shared)
        XCTAssertEqual(catalogue.labels.count, 84)
        XCTAssertEqual(Array(catalogue.labels.prefix(8)), ["radiator", "door", "window", "sink", "toilet",
                                                           "light fixture", "electrical outlet", "cabinet"])
        XCTAssertEqual(Set(catalogue.names.values).count, catalogue.labels.count)
        let book = FieldBook(demoOnly: true), motor = try XCTUnwrap(book.motor)
        let projectID = try XCTUnwrap(book.projects.last?.id), roomID = try XCTUnwrap(book.startRoom(projectID))
        let targets: [String: [(id: String, name: String, center: CGPoint)]] = [
            "kitchen": [("faucet", "Vandhane", CGPoint(x: 0.34, y: 0.71)), ("oven", "Ovn", CGPoint(x: 0.70, y: 0.87))],
            "washroom": [("urinal", "Urinal", CGPoint(x: 0.11, y: 0.55)),
                         ("urinal", "Urinal", CGPoint(x: 0.29, y: 0.52)),
                         ("urinal", "Urinal", CGPoint(x: 0.42, y: 0.47))]
        ]
        var observations: [String] = []
        for name in ["kitchen", "washroom", "solar-roof", "extinguisher", "pallet", "christiansborg"] {
            let url = try fixture(name), id = UUID()
            let priorJobs = try motor.jobs(roomID: roomID)
            let live = try await preview(url)
            if targets[name] != nil { try attachOverlay(live, photo: url, name: name) }
            XCTAssertEqual(try motor.jobs(roomID: roomID), priorJobs)
            let bytes = try Data(contentsOf: url)
            try await book.ingest(bytes, photoID: id, projectID: projectID, roomID: roomID,
                                  metadata: PhotoCaptureMetadata(source: "Filer"))
            let room = try XCTUnwrap(book.room(projectID, roomID))
            let job = try XCTUnwrap(book.photoJobs[roomID]?.first { $0.photo.id == id })
            XCTAssertEqual(job.state, .done, job.error ?? "")
            XCTAssertEqual(job.revision, PhotoAnalysis.detectionTask.revision)
            let saved = room.allSources.filter { $0.detection?.jobID == job.id }
            let boxes = try XCTUnwrap(book.photoResults[job.id]?.result.decode([Detection].self))
            XCTAssertEqual(saved.count, boxes.count)
            for target in targets[name] ?? [] {
                let found = try XCTUnwrap(live.first { $0.detection.label == target.id && $0.detection.box.contains(target.center) })
                XCTAssertEqual(found.detection.name, target.name)
                XCTAssertFalse(try XCTUnwrap(found.mask).isEmpty)
                let part = try XCTUnwrap(saved.first { $0.detection?.detection.label == target.id &&
                                                      $0.detection?.detection.box.contains(target.center) == true })
                XCTAssertEqual(part.name, target.name)
                XCTAssertEqual(part.kind, target.name)
                XCTAssertEqual(SearchFilters(target.name).hit(part, in: room)?.part.id, part.id)
                XCTAssertEqual(part.typeSource, "Billedforslag · YOLOE")
            }
            XCTAssertEqual(Set(boxes.map(\.index)).count, boxes.count)
            if name == "kitchen" {
                let cabinet = try XCTUnwrap(saved.first { $0.detection?.detection.label == "cabinet" &&
                    $0.detection?.detection.box.contains(CGPoint(x: 0.70, y: 0.40)) == true })
                XCTAssertEqual(cabinet.typeSource, "Billedforslag · YOLOv8")
                XCTAssertEqual(cabinet.detection?.detection.modelRevision, OpenImagesDetector.revision)
                XCTAssertGreaterThanOrEqual(try XCTUnwrap(cabinet.detection?.detection.index), 300)
                XCTAssertEqual(SearchFilters("Skab").hit(cabinet, in: room)?.part.id, cabinet.id)
            }
            if name == "christiansborg" {
                let handles = saved.filter { $0.detection?.detection.label == "door handle" }
                XCTAssertEqual(handles.count, 1)
                let handle = try XCTUnwrap(handles.first?.detection?.detection)
                XCTAssertEqual(handle.typeSource, "Billedforslag · YOLOv8")
                XCTAssertTrue(handle.box.contains(CGPoint(x: 0.47, y: 0.40)))
            }
            func describe(_ items: [Detection]) -> String {
                items.map { "\($0.label) \(String(format: "%.2f", $0.confidence))" }.joined(separator: ", ")
            }
            observations.append("\(name): live [\(describe(live.map(\.detection)))] · saved [\(describe(boxes))]")
        }
        let log = observations.joined(separator: "\n")
        print(log)
        let proof = XCTAttachment(string: log)
        proof.name = "Lokale modelresultater på Wikimedia-fotos"
        proof.lifetime = .keepAlways
        add(proof)

        let staging = motor.directory.appendingPathComponent("kontrol.partial")
        let snapshot = try motor.beginExport(projectID: projectID, roomID: roomID, staging: staging)
        var fixtures: [String: ExportFixture] = [:]
        let manifest = try ExportPackage.manifest(from: snapshot, registeredBy: "", fixtures: &fixtures)
        let reports = try ExportPackage.reports(manifest, snapshot: snapshot, roomID: roomID)
        for target in ["Vandhane", "Ovn", "Urinal", "Skab"] {
            XCTAssertTrue(reports.html.contains(target))
            XCTAssertTrue(reports.csv.contains(target))
            let source = try XCTUnwrap(manifest.rooms.first?.parts.flatMap(\.sources).first { $0.kind == target })
            let passport = try XCTUnwrap(reports.navigation.first { $0.path.hasSuffix("/dele/\(source.id).json") })
            let data = Data(passport.content.utf8)
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            let record = try XCTUnwrap((json["sources"] as? [[String: Any]])?.first)
            let detection = try XCTUnwrap(record["detection"] as? [String: Any])
            XCTAssertEqual(detection["modelLabel"] as? String, source.detection?.detection.label)
            XCTAssertEqual(detection["modelRevision"] as? String, target == "Skab" ? OpenImagesDetector.revision : PhotoAnalysis.previewRevision)
            XCTAssertEqual((record["type"] as? [String: Any])?["status"] as? String, "machine_proposal")
            XCTAssertEqual((detection["analysis"] as? [String: Any])?["modelRevision"] as? String, PhotoAnalysis.detectionTask.revision)
        }
    }

    func testSourceNamesSurviveModelUpgradesAndLegacyPhotos() {
        var detection = Detection(index: 1, label: "door", confidence: 0.9, box: .zero)
        XCTAssertEqual(detection.typeSource, "Billedforslag · YOLOE")
        detection.modelRevision = "yolov8m-oiv7/2"
        XCTAssertEqual(detection.typeSource, "Billedforslag · YOLOv8")
        detection.modelRevision = "unknown-detector/1"
        XCTAssertEqual(detection.typeSource, "Billedforslag")
    }

    func testFusionPreservesFirstModelEvidenceAndNestedParts() throws {
        let door = Detection(index: 4, label: "door", confidence: 0.7,
                             box: CGRect(x: 0.1, y: 0.1, width: 0.6, height: 0.8))
        let mask = CGPath(rect: door.box, transform: nil)
        let primary = LivePartSegment(detection: door, mask: mask)
        let duplicate = Detection(index: 300, label: "door", confidence: 0.9,
                                  box: door.box.insetBy(dx: 0.06, dy: 0.06))
        let competing = Detection(index: 301, label: "cabinet", confidence: 0.8, box: door.box)
        let handle = Detection(index: 302, label: "door handle", confidence: 0.5,
                               box: CGRect(x: 0.12, y: 0.4, width: 0.06, height: 0.02))
        let otherDoor = Detection(index: 303, label: "door", confidence: 0.5,
                                  box: CGRect(x: 0.75, y: 0.1, width: 0.2, height: 0.3))
        let result = PhotoAnalysis.combine([primary], additional: [duplicate, competing, handle, otherDoor])
        XCTAssertEqual(result.map(\.detection), [door, handle, otherDoor])
        XCTAssertEqual(result.first?.mask, mask)
    }

    func testSameDeskAndChairBackDoNotDuplicateTheFurniture() {
        func part(_ index: Int, _ label: String, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> Detection {
            Detection(index: index, label: label, confidence: 0.8, box: CGRect(x: x, y: y, width: w, height: h))
        }
        let desk = part(0, "desk", 0, 0.3, 0.8, 0.5)
        let table = part(300, "table", 0.05, 0.32, 0.72, 0.40)
        let otherTable = part(301, "table", 0.6, 0.3, 0.35, 0.3)
        let chair = part(302, "chair", 0.15, 0.15, 0.22, 0.7)
        let back = part(303, "chair", 0.16, 0.16, 0.20, 0.22)
        let beside = part(304, "chair", 0.37, 0.15, 0.22, 0.7)
        let primaries = [desk, back].map { LivePartSegment(detection: $0, mask: nil) }
        let result = PhotoAnalysis.combine(primaries, additional: [table, otherTable, chair, beside])
        XCTAssertEqual(result.map(\.detection), [desk, back, otherTable, beside])
        XCTAssertTrue(table.overlapsProposal(desk))
        XCTAssertTrue(chair.overlapsProposal(back))
        XCTAssertFalse(chair.overlapsProposal(part(305, "chair", 0.17, 0.48, 0.2, 0.22)))
        XCTAssertFalse(chair.overlapsProposal(part(306, "chair", 0.17, 0.16, 0.11, 0.22)))
    }

    func testOneFittingAndBackplateDoNotHideSeparateFittings() {
        for label in ["door handle", "light switch", "electrical outlet"] {
            let assembly = Detection(index: 300, label: label, confidence: 0.87,
                                     box: CGRect(x: 0.1, y: 0.1, width: 0.4, height: 0.6))
            let fitting = Detection(index: 301, label: label, confidence: 0.47,
                                    box: CGRect(x: 0.1, y: 0.2, width: 0.4, height: 0.2))
            let separate = Detection(index: 302, label: label, confidence: 0.43,
                                     box: CGRect(x: 0.6, y: 0.2, width: 0.3, height: 0.2))
            XCTAssertEqual(PhotoAnalysis.combine([], additional: [assembly, fitting, separate]).map(\.detection),
                           [assembly, separate])
        }
    }

    func testCompletedAndInterruptedLegacyJobsKeepTheirIDsAndExecutedRevisions() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let room = Room(name: "Tidligere rum"), project = Project(name: "Test", rooms: [room])
        let current = PhotoAnalysis.detectionTask
        let oldRevisions = try XCTUnwrap(current.supersedes)
        XCTAssertEqual(oldRevisions, ["yoloe-26s+yolov8m-oiv7/1", PhotoAnalysis.previewRevision, "yoloe-26s-seg/1"])
        let earlier = PhotoTask(task: current.task, revision: try XCTUnwrap(oldRevisions.last))
        let recent = PhotoTask(task: current.task, revision: try XCTUnwrap(oldRevisions.first))
        let originalTasks = [earlier, recent, earlier]
        let ids = (0..<3).map { _ in UUID() }, bytes = try Data(contentsOf: fixture("kitchen"))
        let metadata = PhotoCaptureMetadata(source: "Filer")
        let payload = try MotorPayload(schema: "field-photo/1", value: metadata)
        var jobIDs: [Int64] = []
        do {
            let motor = try LocalMotor(directory: directory)
            _ = try motor.saveCatalogue([project], imagePackReady: true, expectedRevision: 0)
            for (id, task) in zip(ids, originalTasks) {
                let jobs = try motor.captureOriginal(bytes, photoID: id, roomID: room.id, fileExtension: "jpeg",
                                                     contentType: "public.jpeg", metadata: payload, tasks: [task])
                jobIDs.append(try XCTUnwrap(jobs.first?.id))
            }
            let old = try XCTUnwrap(motor.claim(task: current.task))
            let prior = Detection(index: 7, label: "sink", confidence: 0.8, box: CGRect(x: 0.3, y: 0.7, width: 0.3, height: 0.1))
            try motor.complete(old, result: MotorPayload(schema: PhotoAnalysis.detectionsSchema, value: [prior]))
            let retry = try XCTUnwrap(motor.claim(task: current.task))
            try motor.fail(retry, error: "Afbrudt")
            let interrupted = try XCTUnwrap(motor.claim(task: current.task, revision: recent.revision,
                                                       supersedes: [earlier.revision]))
            XCTAssertEqual(interrupted.requestedRevision, earlier.revision)
            XCTAssertEqual(interrupted.revision, recent.revision) // interrupted during an earlier upgrade
        }
        let book = FieldBook(openMotor: { try LocalMotor(directory: directory) }, legacyDefaults: nil)
        let motor = try XCTUnwrap(book.motor)
        let recovered = try XCTUnwrap(motor.claim(task: current.task, revision: current.revision, supersedes: current.supersedes))
        XCTAssertEqual(recovered.id, jobIDs[2])
        XCTAssertEqual(recovered.revision, current.revision)
        XCTAssertEqual(recovered.requestedRevision, earlier.revision)
        let failed = try motor.fail(recovered, error: "Udskudt")
        XCTAssertEqual(failed.revision, current.revision)
        try motor.retry(failed.id)
        let oldPart = try XCTUnwrap(book.room(project.id, room.id)?.parts.first)
        XCTAssertTrue(book.updateRoom(project.id, room.id) { $0.parts[0].name = "Min vask" })
        try await book.ingest(bytes, photoID: ids[0], projectID: project.id, roomID: room.id,
                              fileExtension: "jpeg", metadata: metadata)
        let retry = try XCTUnwrap(book.photoJobs[room.id]?.first { $0.id == jobIDs[1] })
        XCTAssertEqual(retry.state, .retryable)
        try await book.retryPhoto(retry)
        let jobs = try XCTUnwrap(book.photoJobs[room.id])
        XCTAssertEqual(jobs.map(\.id), jobIDs)
        XCTAssertEqual(jobs.map(\.requestedRevision), originalTasks.map(\.revision))
        XCTAssertEqual(jobs.map(\.revision), [earlier.revision, current.revision, current.revision])
        XCTAssertEqual(jobs.map(\.attempt), [1, 2, 3])
        XCTAssertTrue(jobs.allSatisfy { $0.state == .done })
        let sources = try XCTUnwrap(book.room(project.id, room.id)?.allSources)
        XCTAssertEqual(sources.first { $0.id == oldPart.id }?.name, "Min vask")
        XCTAssertEqual(sources.filter { $0.detection?.photoID == ids[0] }.map(\.id), [oldPart.id])
        for id in jobIDs.dropFirst() {
            XCTAssertTrue(sources.contains { $0.detection?.jobID == id && $0.detection?.detection.label == "faucet" })
        }
        try await book.ingest(bytes, photoID: ids[2], projectID: project.id, roomID: room.id,
                              fileExtension: "jpeg", metadata: metadata)
        XCTAssertEqual(book.photoJobs[room.id]?.map(\.id), jobIDs)
        XCTAssertEqual(book.room(project.id, room.id)?.allSources.map(\.id), sources.map(\.id))
    }
}
