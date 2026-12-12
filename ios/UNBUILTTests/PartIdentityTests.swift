import XCTest
@testable import UNBUILT

final class PartIdentityTests: XCTestCase {
    private var directory: URL!
    private let epoch = UUID()
    private let wall = UUID()

    override func setUp() {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }
    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
    }
    private func open() -> FieldBook {
        FieldBook(openMotor: { try LocalMotor(directory: directory) }, legacyDefaults: nil)
    }

    func testWhiteDoorSearchSeparatesColorOriginsAndUnverifiedWidths() throws {
        let query = SearchFilters("hvide døre over 80 cm")
        var door = try XCTUnwrap(Fixtures.projects.first?.rooms.last?.parts.first)
        func search(_ part: Part) -> SearchFilters.Hit? { query.hit(part, in: Room(name: "Depot", parts: [part])) }

        for width in [79.0, 80.0] {
            door.width = width
            XCTAssertNil(search(door))
        }
        door.width = 81
        let photo = try XCTUnwrap(search(door))
        XCTAssertFalse(photo.needsMeasurement)
        XCTAssertEqual(photo.colorDetail, "Hvid · Foreslået fra foto")
        door.colorOverride = "Grøn"
        XCTAssertNil(search(door))
        door.colorOverride = " "
        let cleared = try JSONDecoder().decode(Part.self, from: JSONEncoder().encode(door))
        XCTAssertNil(search(cleared))
        XCTAssertEqual(cleared.photoColor, "Hvid")
        door.colorOverride = " hViD "
        XCTAssertEqual(search(door)?.colorDetail, "hViD · Angivet af registrant")
        for (method, status) in [("Målt med målebånd", "measured"), ("Målt med laser", "measured"),
                                 ("Anslået af registrant", "estimated"), ("Estimat · RoomPlan", "estimated"),
                                 ("Målt?", "method_unverified")] {
            door.widthSource = method
            let saved = try JSONDecoder().decode(Part.self, from: JSONEncoder().encode(door))
            XCTAssertEqual(saved.widthSource, method)
            XCTAssertEqual(saved.widthStatus, status)
            XCTAssertEqual(search(saved)?.needsMeasurement, status != "measured")
        }
        door.width = nil
        XCTAssertEqual(search(door)?.widthDetail, "Ikke målt")
        door.kind = "Radiator"
        XCTAssertNil(search(door))
        door.kind = "Ukendt"
        XCTAssertNotNil(search(door))
    }

    func testWhiteDoorSearchUsesAllLinkedMeasurementsAndColorCorrections() throws {
        let query = SearchFilters("hvide døre over 80 cm")
        let doors = Fixtures.projects[0].rooms[1].parts
        var main = doors[0], second = doors[2]
        main.width = nil
        func search() -> SearchFilters.Hit? {
            let identity = RoomIdentity(groups: [[main.id, second.id]], linkedSources: [second])
            return query.hit(main, in: Room(name: "Depot", parts: [main], identity: identity))
        }
        XCTAssertEqual(search()?.needsMeasurement, false)
        XCTAssertEqual(search()?.widthDetail, "81 cm · Målt med målebånd · D-003")
        main.width = 80
        XCTAssertEqual(search()?.needsMeasurement, true)
        XCTAssertEqual(search()?.widthDetail, "Modstridende kontrolmål")
        second.colorOverride = "Blå"
        XCTAssertNil(search())
        second.colorOverride = "Hvid"
        XCTAssertEqual(search()?.colorDetail, second.id + " · Hvid · Angivet af registrant")
        main.colorOverride = "Grøn"
        XCTAssertNil(search())
    }

    func testWhiteDoorThresholdExcludesHandlesAndInvalidOrInferredMeasurements() throws {
        var parts = Fixtures.projects[0].rooms[1].parts
        let handle = Part(id: "M-001", name: "Dørgreb", wall: "", position: "", kind: "Dørgreb",
                          width: 84, widthSource: "Målt med laser", condition: "", colorOverride: "Hvid")
        parts.append(handle)
        for (index, method) in [Part.lidarWidthMethod, "Estimat · RoomPlan", "Anslået af registrant", "Ukendt"].enumerated() {
            var candidate = parts[2]
            candidate.id = "E-\(index)"
            candidate.widthSource = method
            parts.append(candidate)
        }
        let room = Room(name: "Vest", parts: parts)
        let filter = SearchFilters("hvide døre over 80 cm")
        let hits = parts.compactMap { filter.hit($0, in: room) }
        XCTAssertEqual(hits.filter { !$0.needsMeasurement }.map(\.part.id), ["D-003"])
        XCTAssertEqual(hits.filter(\.needsMeasurement).map(\.part.id), ["D-004", "E-0", "E-1", "E-2", "E-3"])
        XCTAssertNotNil(SearchFilters("dørgreb").hit(handle, in: room))

        var main = parts[0]
        var linked = parts[2]
        linked.widthSource = "Målt med laser"
        for value in [Double.nan, .infinity, -1, 0] {
            main.width = value
            let identity = RoomIdentity(groups: [[main.id, linked.id]], linkedSources: [linked])
            let room = Room(name: "Vest", parts: [main], identity: identity)
            let hit = try XCTUnwrap(filter.hit(main, in: room))
            XCTAssertFalse(hit.needsMeasurement)
            XCTAssertEqual(hit.widthDetail, "81 cm · Målt med laser · D-003")
        }
    }

    func testSearchResultIDsDistinguishTheSameSourceIDInTwoRooms() throws {
        let door = Fixtures.projects[0].rooms[1].parts[2]
        let query = SearchFilters("hvide døre over 80 cm")
        let first = try XCTUnwrap(query.hit(door, in: Room(name: "Vest", parts: [door])))
        let second = try XCTUnwrap(query.hit(door, in: Room(name: "Øst", parts: [door])))
        XCTAssertNotEqual(first.id, second.id)
    }

    private func capture(_ motor: LocalMotor, roomID: UUID, xs: [Float], photoID: UUID = UUID(),
                         revision: String = "fixture/1") throws {
        let task = PhotoTask(task: "detect.building-parts", revision: revision)
        try motor.captureOriginal(Data([1, 2, 3]), photoID: photoID, roomID: roomID, fileExtension: "jpg",
                                  contentType: "public.jpeg", tasks: [task])
        let boxes = xs.enumerated().map { index, x in
            Detection(index: index, label: "radiator", confidence: 0.9,
                      box: CGRect(x: Double(index) * 0.3, y: 0.1, width: 0.2, height: 0.3),
                      spatial: SpatialLocation(epochID: epoch, worldMeters: SIMD3(x, 0.5, -2),
                                               method: "scene-depth", wallID: wall))
        }
        let job = try XCTUnwrap(motor.claim(task: task.task))
        try motor.complete(job, result: MotorPayload(schema: PhotoAnalysis.detectionsSchema, value: boxes))
    }

    func testTwoRadiatorsRemainTwoAcrossReplaySplitUndoAndRejection() throws {
        let pid: UUID, rid: UUID
        do {
            let book = open()
            pid = try XCTUnwrap(book.projects.last?.id)
            rid = try XCTUnwrap(book.startRoom(pid))
            let motor = try XCTUnwrap(book.motor)
            try capture(motor, roomID: rid, xs: [0, 1.4])
            try capture(motor, roomID: rid, xs: [0.05, 1.38])
        }
        let pair: PartPair
        let rejectedID: String
        do {
            let book = open()
            let room = try XCTUnwrap(book.room(pid, rid))
            XCTAssertEqual(room.parts.count, 2)
            XCTAssertEqual(room.allSources.count, 4)
            XCTAssertTrue(room.parts.allSatisfy { Set(room.sources(for: $0.id).compactMap { $0.detection?.photoID }).count == 2 })
            let sources = room.sources(for: room.parts[0].id)
            pair = PartPair(sources[0].id, sources[1].id)
            rejectedID = room.sources(for: room.parts[1].id)[1].id
            XCTAssertTrue(book.updateRoom(pid, rid) {
                $0.changeSource(pair.second) { $0.note = "Registranten har rettet denne observation" }
            })
            XCTAssertTrue(book.updateRoom(pid, rid) { $0.splitSource(pair.second) })
            XCTAssertTrue(book.updateRoom(pid, rid) { $0.excludeSource(rejectedID, excluded: true) })
        }
        do {
            let book = open()
            let room = try XCTUnwrap(book.room(pid, rid))
            XCTAssertEqual(room.parts.count, 3)
            XCTAssertEqual(room.allSources.count, 4)
            XCTAssertEqual(room.allSources.first { $0.id == pair.second }?.note, "Registranten har rettet denne observation")
            XCTAssertNil(room.canonicalID(for: rejectedID))
            XCTAssertEqual(room.identity?.decisions, [PartDecision(pair: pair, answer: .different)])
            XCTAssertTrue(book.updateRoom(pid, rid) { $0.decide(pair, nil); $0.excludeSource(rejectedID, excluded: false) })
        }
        let book = open()
        let room = try XCTUnwrap(book.room(pid, rid))
        XCTAssertEqual(room.parts.count, 2)
        XCTAssertEqual(room.allSources.count, 4)
        XCTAssertEqual(room.canonicalID(for: pair.second), pair.first)
        XCTAssertEqual(try book.motor?.observations(roomID: rid).count, 2)
        XCTAssertNil(book.storageError)
    }

    func testAmbiguityUnknownConfirmationAndUndoSurviveReopen() throws {
        let pid: UUID, rid: UUID
        do {
            let book = open()
            pid = try XCTUnwrap(book.projects.last?.id)
            rid = try XCTUnwrap(book.startRoom(pid))
            let motor = try XCTUnwrap(book.motor)
            try capture(motor, roomID: rid, xs: [0, 0.26])
            try capture(motor, roomID: rid, xs: [0.13])
        }
        let pair: PartPair
        do {
            let book = open()
            let room = try XCTUnwrap(book.room(pid, rid))
            XCTAssertEqual(room.parts.count, 3)
            XCTAssertEqual(room.identity?.reviews.count, 2)
            pair = try XCTUnwrap(room.identity?.reviews.first)
            XCTAssertTrue(book.updateRoom(pid, rid) { $0.decide(pair, .unknown) })
        }
        do {
            let book = open()
            let room = try XCTUnwrap(book.room(pid, rid))
            XCTAssertTrue(room.openQuestions.contains { $0.contains(pair.display) })
            XCTAssertEqual(room.parts.count, 3)
            XCTAssertTrue(book.updateRoom(pid, rid) { $0.decide(pair, .same) })
        }
        do {
            let book = open()
            XCTAssertEqual(book.room(pid, rid)?.parts.count, 2)
            XCTAssertTrue(book.updateRoom(pid, rid) { $0.decide(pair, nil) })
        }
        let book = open()
        XCTAssertEqual(book.room(pid, rid)?.parts.count, 3)
        XCTAssertEqual(book.room(pid, rid)?.identity?.reviews.count, 2)
        XCTAssertEqual(book.room(pid, rid)?.identity?.decisions.first?.answer, .unknown)
    }

    func testSplittingOneOfFourViewsKeepsTheThreeOtherViewsTogether() throws {
        let pid: UUID, rid: UUID
        do {
            let book = open()
            pid = try XCTUnwrap(book.projects.last?.id)
            rid = try XCTUnwrap(book.startRoom(pid))
            let motor = try XCTUnwrap(book.motor)
            try capture(motor, roomID: rid, xs: [0])
            try capture(motor, roomID: rid, xs: [0.01])
        }
        for x: Float in [0.02, 0.03] {
            let book = open()
            XCTAssertEqual(book.room(pid, rid)?.parts.count, 1)
            try capture(try XCTUnwrap(book.motor), roomID: rid, xs: [x])
        }
        let book = open()
        let room = try XCTUnwrap(book.room(pid, rid))
        let sources = room.sources(for: try XCTUnwrap(room.parts.first?.id))
        XCTAssertEqual(sources.count, 4)
        let last = try XCTUnwrap(sources.last?.id)
        XCTAssertTrue(book.updateRoom(pid, rid) { $0.splitSource(last) })
        let split = try XCTUnwrap(book.room(pid, rid))
        XCTAssertEqual(split.parts.count, 2)
        XCTAssertEqual(split.identity?.groups.first?.count, 3)
        XCTAssertEqual(split.canonicalID(for: last), last)
    }

    func testDifferentModelJobsWithSamePhotoAndIndexRetainAllRawProposals() throws {
        let photoID = UUID()
        let nextPhotoID = UUID()
        let pid: UUID, rid: UUID
        do {
            let book = open()
            pid = try XCTUnwrap(book.projects.last?.id)
            rid = try XCTUnwrap(book.startRoom(pid))
            let motor = try XCTUnwrap(book.motor)
            try capture(motor, roomID: rid, xs: [0], photoID: photoID, revision: "fixture/1")
            try capture(motor, roomID: rid, xs: [], photoID: nextPhotoID)
            try capture(motor, roomID: rid, xs: [1.4], photoID: photoID, revision: "fixture/2")
        }
        for _ in 0..<2 {
            let book = open()
            let room = try XCTUnwrap(book.room(pid, rid))
            let refs = room.allSources.compactMap(\.detection)
            XCTAssertEqual(Set(refs.compactMap(\.jobID)).count, 2)
            XCTAssertEqual(room.parts.count, 2)
            XCTAssertTrue(refs.allSatisfy { $0.photoID == photoID && $0.detection.index == 0 })
            XCTAssertEqual(try book.motor?.observations(roomID: rid).filter { $0.job.photo.id == photoID }.count, 2)
            let originals = PhotoJob.originals(in: book.photoJobs[rid] ?? [])
            XCTAssertEqual(originals.map(\.photo.id), [photoID, nextPhotoID])
            XCTAssertEqual(originals.first?.revision, "fixture/2")
        }
    }

    func testImportsEveryLegacyAnswerAndRetainsEditedSecondary() throws {
        let fixtures = Fixtures.radiators()
        let ids = fixtures.map(\.id)
        var hidden = fixtures[1]
        hidden.note = "Historisk rettelse"
        let rooms = [Room(name: "Samme", parts: [fixtures[0]], pair: ids, duplicateAnswer: .same, mergedPart: hidden, mergedIndex: 1),
                     Room(name: "To", parts: fixtures, pair: ids, duplicateAnswer: .different),
                     Room(name: "Åben", parts: fixtures, pair: ids, duplicateAnswer: .unknown)]
        let project = Project(name: "Tidligere svar", rooms: rooms)
        do {
            let motor = try LocalMotor(directory: directory)
            _ = try motor.saveCatalogue([project], imagePackReady: false, expectedRevision: 0)
        }
        for _ in 0..<2 {
            let book = open()
            XCTAssertEqual(book.projects[0].rooms.map { $0.parts.count }, [1, 2, 2])
            for (index, answer) in [DuplicateAnswer.same, .different, .unknown].enumerated() {
                let room = try XCTUnwrap(book.room(project.id, rooms[index].id))
                XCTAssertEqual(room.identity?.decisions.first?.answer, answer)
            }
            XCTAssertEqual(book.projects[0].rooms[0].sources(for: ids[0]).last?.note, hidden.note)
        }
    }
}
