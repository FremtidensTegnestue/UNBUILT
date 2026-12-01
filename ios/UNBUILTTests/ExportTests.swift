import XCTest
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
        let bytes = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(bytes, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        XCTAssertEqual(try OriginalImage.type(bytes as Data), type)
        return bytes as Data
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
        XCTAssertTrue(reports.csv.contains("R-014 · Hvid · Foreslået fra foto | R-015 · Grå · Angivet af registrant"))
        let file = try XCTUnwrap(reports.navigation.first { $0.path.hasSuffix("/dele/R-014.json") })
        let passport = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(file.content.utf8)) as? [String: Any])
        let records = try XCTUnwrap(passport["sources"] as? [[String: Any]])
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
        let files = try ArchiveNavigation.files(manifest, snapshot: snapshot, roomID: room.id)
        let passports = files.filter { $0.path.contains("/dele/") }
        XCTAssertEqual(passports.count, 2)
        for file in passports {
            let passport = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(file.content.utf8)) as? [String: Any])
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
