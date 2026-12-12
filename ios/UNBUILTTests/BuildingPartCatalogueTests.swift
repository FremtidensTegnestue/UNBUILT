import CoreImage
import UIKit
import XCTest
@testable import UNBUILT

@MainActor
final class BuildingPartCatalogueTests: XCTestCase {
    private func colorFrame(_ strips: [(Int, Int, Int)]) throws -> DetectorFrame {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: 640, height: 320), format: format).image { context in
            let width = 640 / CGFloat(strips.count)
            for (index, rgb) in strips.enumerated() {
                UIColor(red: CGFloat(rgb.0) / 255, green: CGFloat(rgb.1) / 255, blue: CGFloat(rgb.2) / 255, alpha: 1).setFill()
                context.fill(CGRect(x: CGFloat(index) * width, y: 0, width: width, height: 320))
            }
        }
        return try DetectorFrame(XCTUnwrap(image.cgImage))
    }

    func testVisibleColorUsesTheMaskedSurfaceAndAbstainsInDifficultLight() throws {
        let box = CGRect(x: 0, y: 0, width: 1, height: 1)
        func mask(_ width: CGFloat) -> CGPath {
            CGPath(rect: CGRect(x: 0, y: 0, width: width, height: 1), transform: nil)
        }
        let white = (229, 228, 223), brown = (142, 99, 60), cream = (220, 202, 172)
        let samples: [(String, [(Int, Int, Int)], String?)] = [
            ("Hvid med let skygge", [white, (213, 214, 209), (237, 234, 231)], "Hvid"),
            ("Creme", [cream], "Creme"), ("Brun", [brown], "Brun"),
            ("Blandet", [white, brown], nil), ("Blå", [(52, 94, 146)], nil),
            ("Mørk", [(62, 42, 24)], nil), ("Grå", [(151, 152, 151)], nil),
            ("Lys grå", [(193, 195, 191)], nil), ("Udbrændt", [(255, 255, 255)], nil),
            ("Hård skygge", [(103, 72, 41), (159, 111, 66)], nil)
        ]
        for (name, strips, expected) in samples {
            XCTAssertEqual(try PhotoColor.suggestion(in: colorFrame(strips), box: box, mask: mask(1)), expected, name)
        }

        // Use the entire box as a baseline. Each known foreground covers 2/3 of the box.
        var comparison: [String] = []
        for (front, background, expected) in [(white, brown, "Hvid"), (brown, white, "Brun"), (cream, white, "Creme")] {
            let frame = try colorFrame([front, front, background])
            let masked = PhotoColor.suggestion(in: frame, box: box, mask: mask(2.0 / 3))
            let baseline = PhotoColor.suggestion(in: frame, box: box, mask: mask(1))
            XCTAssertEqual(masked, expected)
            XCTAssertNil(baseline)
            XCTAssertNil(PhotoColor.suggestion(in: frame, box: box, mask: nil))
            XCTAssertNil(PhotoColor.suggestion(in: frame, box: box, mask: mask(0.1)))
            comparison.append("\(expected) mod RGB \(background) · maske \(masked ?? "–") · hel ramme \(baseline ?? "–")")
        }
        let log = XCTAttachment(string: comparison.joined(separator: "\n"))
        log.name = "Kontrol af synlig farve med og uden afgrænsning"
        log.lifetime = .keepAlways
        add(log)
    }

    func testOnlyLargeConfidentOpaqueYOLOEInstancesUseColorBudget() throws {
        let frame = try colorFrame([(227, 229, 225)])
        func item(_ row: Int, label: String = "door", score: Double = 0.9,
                  height: CGFloat = 0.5, revision: String = PhotoAnalysis.previewRevision) -> Detection {
            Detection(index: row, label: label, confidence: score,
                      box: CGRect(x: 0, y: 0, width: 0.4, height: height), modelRevision: revision)
        }
        let skipped = [item(0, label: "window"), item(1, label: "mirror"), item(2, score: 0.55),
                       item(3, height: 0.1), item(300, revision: OpenImagesDetector.revision)]
        XCTAssertEqual(PhotoColor.candidates(skipped + (4..<20).map { item($0) }, in: frame), Set(4..<12))
        var door = item(4)
        door.photoColor = PhotoColor.suggestion(in: frame, box: door.box, mask: CGPath(rect: door.box, transform: nil))
        var room = Room(name: "Vest")
        let photo = MotorPhoto(photoID: UUID(), roomID: room.id, assetPath: "originals/vest.jpg")
        let ref = DetectionReference(photoID: photo.id, detection: door)
        let part = Part.suggestion(id: "F-001", reference: ref, photo: photo)
        room.parts = [part]
        XCTAssertEqual(SearchFilters("hvide døre").hit(part, in: room)?.colorDetail, "Hvid · Foreslået fra foto")
    }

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
        let frame = LivePartFrame(timestamp: 0, luminance: [0], viewport: bounds.size, imageRect: bounds)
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
            XCTAssertTrue(live.allSatisfy { $0.detection.photoColor == nil })
            for box in boxes where box.modelRevision == OpenImagesDetector.revision ||
                box.label == "window" || (name == "washroom" && box.label == "urinal") {
                XCTAssertNil(box.photoColor, name + " · " + box.label)
            }
            XCTAssertEqual(saved.compactMap(\.photoColor), boxes.compactMap(\.photoColor))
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
            let colors = saved.compactMap(\.photoColor)
            observations.append("\(name): live [\(describe(live.map(\.detection)))] · saved [\(describe(boxes))] · farver \(colors.count)/\(boxes.count)")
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

    func testMusicRoomColorsRetainEvidenceAfterEditingReopeningAndExport() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        func open() -> FieldBook {
            FieldBook(openMotor: { try LocalMotor(directory: directory) }, legacyDefaults: nil)
        }
        let url = try XCTUnwrap(Bundle.main.url(forResource: "music-room", withExtension: "jpg"))
        let photo = UUID(), bytes = try Data(contentsOf: url), metadata = PhotoCaptureMetadata(source: "Fotos")
        let live = try await preview(url)
        XCTAssertTrue(live.contains { $0.detection.label == "radiator" && $0.mask != nil })
        XCTAssertTrue(live.allSatisfy { $0.detection.photoColor == nil })
        var book: FieldBook! = open()
        let pid = try XCTUnwrap(book.projects.last?.id), rid = try XCTUnwrap(book.startRoom(pid))
        try await book.ingest(bytes, photoID: photo, projectID: pid, roomID: rid, metadata: metadata)
        let job = try XCTUnwrap(book.photoJobs[rid]?.first)
        let parts = try XCTUnwrap(book.room(pid, rid)?.allSources)
        func source(_ label: String, x: CGFloat, y: CGFloat) throws -> Part {
            try XCTUnwrap(parts.first { $0.detection?.detection.label == label &&
                $0.detection?.detection.box.contains(CGPoint(x: x, y: y)) == true })
        }
        let left = try source("radiator", x: 0.35, y: 0.62), right = try source("radiator", x: 0.76, y: 0.62)
        let door = try source("door", x: 0.10, y: 0.48)
        XCTAssertEqual(left.visibleColor?.description, "Creme · Foreslået fra foto")
        XCTAssertEqual(right.visibleColor?.description, "Creme · Foreslået fra foto")
        XCTAssertEqual(door.visibleColor?.description, "Brun · Foreslået fra foto")
        XCTAssertTrue(parts.filter { $0.detection?.detection.label == "window" }.allSatisfy { $0.photoColor == nil })
        let frame = try DetectorFrame(OriginalImage.thumbnail(url, maxSize: 640))
        let comparisons = try [left, right, door].map { part in
            let box = try XCTUnwrap(part.detection?.detection.box)
            let baseline = PhotoColor.suggestion(in: frame, box: box, mask: CGPath(rect: box, transform: nil))
            return "\(part.id) \(part.name) · maske \(part.photoColor ?? "–") · hel ramme \(baseline ?? "–")"
        }
        let log = XCTAttachment(string: comparisons.joined(separator: "\n"))
        log.name = "Musiklokale med og uden afgrænsning"
        log.lifetime = .keepAlways
        add(log)
        XCTAssertTrue(book.updateRoom(pid, rid) {
            $0.changeSource(left.id) { $0.colorOverride = "Hvid" }
            $0.changeSource(right.id) { $0.colorOverride = "" }
        })

        book = nil
        book = open()
        try await book.ingest(bytes, photoID: photo, projectID: pid, roomID: rid, metadata: metadata)
        XCTAssertEqual(book.photoJobs[rid], [job])
        let motor = try XCTUnwrap(book.motor)
        XCTAssertEqual(try Data(contentsOf: motor.assetURL(for: job.photo.assetPath)), bytes)
        let reopened = try XCTUnwrap(book.room(pid, rid)?.allSources)
        let boxes = try XCTUnwrap(book.photoResults[job.id]?.result.decode([Detection].self))
        XCTAssertEqual(reopened.map(\.id), parts.map(\.id))
        let snapshot = try motor.beginExport(projectID: pid, roomID: rid, staging: directory.appendingPathComponent("kontrol.partial"))
        var fixtures: [String: ExportFixture] = [:]
        let manifest = try ExportPackage.manifest(from: snapshot, registeredBy: "", fixtures: &fixtures)
        let reports = try ExportPackage.reports(manifest, snapshot: snapshot, roomID: rid)
        let expected: [(Part, String?, String)] = [
            (door, nil, "machine_proposal"), (left, "Hvid", "human_reported"), (right, "", "unknown")
        ]
        for (original, override, status) in expected {
            let item = try XCTUnwrap(reopened.first { $0.id == original.id })
            XCTAssertEqual(item.photoColor, original.photoColor)
            XCTAssertEqual(item.colorOverride, override)
            XCTAssertEqual(boxes.first { $0.index == item.detection?.detection.index }?.photoColor, original.photoColor)
            let file = try XCTUnwrap(reports.navigation.first { $0.path.hasSuffix("/dele/\(item.id).json") })
            let passport = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(file.content.utf8)) as? [String: Any])
            let record = try XCTUnwrap((passport["sources"] as? [[String: Any]])?.first)
            let color = try XCTUnwrap(record["visibleColor"] as? [String: String])
            XCTAssertEqual(color["status"], status)
            XCTAssertEqual(color["value"], override == "" ? nil : override ?? original.photoColor)
            let detection = try XCTUnwrap(record["detection"] as? [String: Any])
            XCTAssertEqual(detection["photoID"] as? String, photo.uuidString)
            XCTAssertEqual(detection["jobID"] as? Int64, job.id)
            XCTAssertEqual(detection["modelRevision"] as? String, PhotoAnalysis.previewRevision)
            XCTAssertTrue(reports.csv.contains(item.id + " · " + (item.visibleColor?.description ?? "Ukendt")))
        }
        XCTAssertFalse(reports.html.contains("Creme · Foreslået fra foto"))
        XCTAssertTrue(reports.html.contains("Hvid · Angivet af registrant"))
        XCTAssertTrue(reports.html.contains("Brun · Foreslået fra foto"))

        try book.delete(.photo(pid, rid, photo))
        let retained = try XCTUnwrap(book.room(pid, rid)?.allSources)
        XCTAssertEqual(Set(retained.map(\.id)), [left.id, right.id])
        XCTAssertTrue(retained.allSatisfy { $0.photoColor == nil && $0.detection == nil })
        XCTAssertEqual(retained.first { $0.id == left.id }?.visibleColor?.value, "Hvid")
        XCTAssertEqual(retained.first { $0.id == right.id }?.colorOverride, "")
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
        XCTAssertNil(oldPart.photoColor)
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
        XCTAssertNil(sources.first { $0.id == oldPart.id }?.photoColor)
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
