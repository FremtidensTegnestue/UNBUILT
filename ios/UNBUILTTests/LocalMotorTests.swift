import XCTest
@testable import UNBUILT

final class LocalMotorTests: XCTestCase {
    private var directory: URL!
    private var suite: String!
    private var legacy: UserDefaults!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        suite = "unbuilt.unit-tests." + UUID().uuidString
        legacy = try XCTUnwrap(UserDefaults(suiteName: suite))
    }

    override func tearDownWithError() throws {
        legacy.removePersistentDomain(forName: suite)
        if FileManager.default.fileExists(atPath: directory.path) { try FileManager.default.removeItem(at: directory) }
    }

    private func openBook() -> FieldBook {
        FieldBook(openMotor: { try LocalMotor(directory: directory) }, legacyDefaults: legacy)
    }

    func testOnlyExplicitExamplesPermitSampleParts() throws {
        let project = Project(name: "Skovvang Skole", rooms: [Room(name: "Musiklokale")])
        legacy.set(try JSONEncoder().encode([project]), forKey: "unbuilt.fieldbook.v1")
        let roomID = project.rooms[0].id
        let own: UUID
        do {
            let book = openBook()
            book.addExamples(project.id, roomID)
            XCTAssertTrue(try XCTUnwrap(book.room(project.id, roomID)).parts.isEmpty)
            own = try XCTUnwrap(book.addProject("Stationshuset"))
            let ownRoom = try XCTUnwrap(book.startRoom(own))
            book.addExamples(own, ownRoom)
            XCTAssertTrue(try XCTUnwrap(book.room(own, ownRoom)).parts.isEmpty)
        }
        let reopened = openBook()
        XCTAssertNil(reopened.storageError)
        XCTAssertEqual(reopened.projects.map(\.id), [project.id, own])
        XCTAssertTrue(reopened.projects.allSatisfy { $0.isExample != true })
        XCTAssertEqual(reopened.room(project.id, roomID)?.name, "Musiklokale")
    }

    @MainActor
    func testRecentRoomUsesIDsAndStopsAfterReviewOrDeletion() throws {
        let demo: Project, own: UUID, first: UUID, second: UUID
        do {
            let book = openBook()
            demo = try XCTUnwrap(book.projects.last)
            own = try XCTUnwrap(book.addProject(demo.name))
            first = try XCTUnwrap(book.startRoom(own))
            second = try XCTUnwrap(book.startRoom(own))
            XCTAssertTrue(book.updateRoom(own, second) { $0.name = "Rum 1" })
            book.visitRoom(own, second)
            book.visitRoom(own, first)
        }
        do {
            let book = openBook()
            XCTAssertNil(book.storageError)
            XCTAssertEqual(book.lastOngoingRoom?.project.id, own)
            XCTAssertEqual(book.lastOngoingRoom?.room.id, first)
            XCTAssertTrue(book.project(demo.id)?.isExample == true)
            XCTAssertTrue(book.updateProject(own) { $0.name = "Nyt projektnavn" })
            XCTAssertEqual(book.lastOngoingRoom?.project.name, "Nyt projektnavn")
            XCTAssertTrue(book.updateRoom(own, first) { $0.ongoing = false })
            XCTAssertNil(book.lastOngoingRoom)
            book.visitRoom(own, second)
            XCTAssertEqual(book.lastOngoingRoom?.room.id, second)
            try book.delete(.room(own, second))
            XCTAssertNil(book.lastOngoingRoom)
        }
        let reopened = openBook()
        XCTAssertNil(reopened.storageError)
        XCTAssertNil(reopened.lastOngoingRoom)
    }

    func testImportsLegacyOnceAndPreservesCommittedEdits() throws {
        let room = Room(name: "Rum fra tidligere version", parts: Fixtures.radiators())
        let project = Project(name: "Tidligere registrering", rooms: [room])
        legacy.set(try JSONEncoder().encode([project]), forKey: "unbuilt.fieldbook.v1")
        legacy.set(true, forKey: "unbuilt.imagePack")
        do {
            let book = openBook()
            XCTAssertNil(book.storageError)
            XCTAssertEqual(book.room(project.id, room.id)?.parts.map(\.id), ["R-014", "R-015"])
            XCTAssertTrue(book.imagePackReady)
            XCTAssertTrue(book.updateProject(project.id) { $0.name = "Opdateret" })
            book.setImagePackReady(false)
        }
        legacy.set(Data("broken".utf8), forKey: "unbuilt.fieldbook.v1")
        let reopened = openBook()
        XCTAssertNil(reopened.storageError)
        XCTAssertEqual(reopened.project(project.id)?.name, "Opdateret")
        XCTAssertFalse(reopened.imagePackReady)
    }

    @MainActor
    func testLegacyRoomCountersSurviveDeletionWithoutRetainingFreeTextPrefixes() throws {
        let pid = UUID(), rid = UUID()
        let old = """
        [{"id":"\(pid)","name":"Tidligere projekt","rooms":[
          {"id":"\(rid)","name":"Vest","ongoing":true,"parts":[],"pair":[],"previousTypes":{},
           "retiredPartNumbers":{"M":47,"Privat tekst":80}}
        ]}]
        """
        legacy.set(Data(old.utf8), forKey: "unbuilt.fieldbook.v1")
        do {
            let book = openBook()
            XCTAssertNil(book.storageError)
            XCTAssertEqual(book.nextPartID(prefix: "M"), "M-048")
            try book.delete(.room(pid, rid))
        }
        let reopened = openBook()
        XCTAssertNil(reopened.storageError)
        XCTAssertEqual(reopened.project(pid)?.retiredPartNumbers, ["M": 47])
        XCTAssertEqual(reopened.nextPartID(prefix: "M"), "M-048")
        XCTAssertEqual(reopened.nextPartID(prefix: "F"), "F-001")
    }

    func testCorruptLegacyDoesNotSeedOrOverwrite() throws {
        let broken = Data("{".utf8)
        legacy.set(broken, forKey: "unbuilt.fieldbook.v1")
        let book = openBook()
        XCTAssertNotNil(book.storageError)
        XCTAssertNil(book.motor)
        XCTAssertNil(book.addProject("Ugyldig lagring"))
        XCTAssertTrue(book.projects.isEmpty)
        XCTAssertEqual(legacy.data(forKey: "unbuilt.fieldbook.v1"), broken)
        XCTAssertNil(try LocalMotor(directory: directory).loadCatalogue())
    }

    func testCannotReplaceUnreadableDatabase() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent("catalogue.sqlite")
        let broken = Data("unreadable field book".utf8)
        try broken.write(to: file)
        let book = openBook()
        XCTAssertNotNil(book.storageError)
        XCTAssertNil(book.addProject("Eksempel"))
        XCTAssertTrue(book.projects.isEmpty)
        XCTAssertEqual(try Data(contentsOf: file), broken)
    }

    func testWriteFailureDoesNotPublishUnsavedCatalogue() throws {
        let book = openBook()
        let motor = try XCTUnwrap(book.motor)
        let snapshot = try XCTUnwrap(motor.loadCatalogue())
        _ = try motor.saveCatalogue([], imagePackReady: false, expectedRevision: snapshot.revision)
        XCTAssertNil(book.addProject("Ikke gemt"))
        XCTAssertNotNil(book.storageError)
        XCTAssertEqual(book.projects.map(\.id), snapshot.projects.map(\.id))
        XCTAssertTrue(try XCTUnwrap(motor.loadCatalogue()).projects.isEmpty)
    }

    func testOriginalKeepsBytesTypeAndSourceAfterReopening() throws {
        let room = UUID(), id = UUID()
        let original = Data([0, 0xff, 1, 0x7f])
        let tasks = [PhotoTask(task: "detection", revision: "test/1"), PhotoTask(task: "ocr", revision: "1")]
        let metadata = try MotorPayload(schema: "capture/1", value: ["frame": "floor-A"])
        do {
            let motor = try LocalMotor(directory: directory)
            let jobs = try motor.captureOriginal(original, photoID: id, roomID: room, partID: "D-001", fileExtension: "HEIC",
                                                 contentType: "public.heic", metadata: metadata, tasks: tasks)
            XCTAssertEqual(jobs.map(\.task), ["detection", "ocr"])
        }
        let motor = try LocalMotor(directory: directory)
        let job = try XCTUnwrap(motor.claim(task: "detection"))
        XCTAssertEqual(job.photo.photoID, id)
        XCTAssertEqual(job.photo.contentType, "public.heic")
        XCTAssertEqual(job.photo.metadata, metadata)
        XCTAssertEqual(job.photo.partID, "D-001")
        XCTAssertTrue(job.photo.assetPath.hasSuffix(".HEIC"))
        XCTAssertEqual(try Data(contentsOf: motor.assetURL(for: job.photo.assetPath)), original)
    }

    func testTypedPhotoJobSurvivesReopeningAndReturnsTheCommittedPayload() throws {
        let room = UUID()
        let photo = MotorPhoto(photoID: UUID(), roomID: room, assetPath: "originals/wall.jpg", partID: "R-014",
                              metadata: try MotorPayload(schema: "capture/1", value: ["pose": [1, 0, 0, 1]]))
        let result = try MotorPayload(schema: "ocr/1", value: ["text": ["Danfoss", "RA-N"]])
        let id: Int64
        do {
            let motor = try LocalMotor(directory: directory)
            XCTAssertThrowsError(try motor.assetURL(for: "../catalogue.sqlite"))
            XCTAssertEqual(try motor.assetURL(for: photo.assetPath), directory.appendingPathComponent(photo.assetPath))
            let url = try motor.assetURL(for: photo.assetPath)
            XCTAssertThrowsError(try motor.enqueue(photo, task: "ocr", revision: "1"))
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data([0, 1, 2]).write(to: url)
            id = try motor.enqueue(photo, task: "ocr", revision: "1").id
            XCTAssertEqual(try motor.enqueue(photo, task: "ocr", revision: "1").id, id)
            XCTAssertEqual(try motor.claim(task: "ocr")?.state, .running)
        }
        do {
            let motor = try LocalMotor(directory: directory)
            let reclaimed = try XCTUnwrap(motor.claim(task: "ocr"))
            XCTAssertEqual(reclaimed.id, id)
            XCTAssertEqual(reclaimed.photo, photo)
            XCTAssertEqual(try motor.fail(reclaimed, error: "Prøv igen").state, .retryable)
            XCTAssertNil(try motor.claim(task: "ocr"))
            XCTAssertEqual(try motor.retry(id).state, .pending)
            let job = try XCTUnwrap(motor.claim(task: "ocr"))
            let observation = try motor.complete(job, result: result)
            XCTAssertEqual(try motor.complete(job, result: MotorPayload(schema: "ignored", value: 0)), observation)
        }
        let motor = try LocalMotor(directory: directory)
        let observations = try motor.observations(roomID: room)
        XCTAssertEqual(observations.count, 1)
        let observation = try XCTUnwrap(observations.first)
        XCTAssertEqual(observation.job.photo.partID, "R-014")
        XCTAssertEqual(try observation.result.decode([String: [String]].self), ["text": ["Danfoss", "RA-N"]])
        XCTAssertEqual(try motor.jobs(roomID: room).first?.state, .done)
    }
}
