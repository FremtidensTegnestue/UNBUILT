import XCTest
@testable import UNBUILT

final class PartDocumentationTests: XCTestCase {
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: directory.path) { try FileManager.default.removeItem(at: directory) }
    }

    private func open(using motor: LocalMotor? = nil) -> FieldBook {
        let book = FieldBook(openMotor: { try motor ?? LocalMotor(directory: directory) }, legacyDefaults: nil)
        XCTAssertNil(book.storageError)
        return book
    }

    private func seed(_ project: Project) throws -> LocalMotor {
        let motor = try LocalMotor(directory: directory)
        _ = try motor.saveCatalogue([project], imagePackReady: false, expectedRevision: 0)
        return motor
    }

    private func original(_ motor: LocalMotor, roomID: UUID, id: UUID, owner: String? = nil,
                          detections: [String]? = nil, task: PhotoTask? = nil,
                          configure: (inout Detection) -> Void = { _ in }) throws {
        let task = task ?? (owner == nil ? PhotoAnalysis.detectionTask : PhotoAnalysis.ocrTask)
        try motor.captureOriginal(Data([1, 2, 3]), photoID: id, roomID: roomID, partID: owner, fileExtension: "jpg",
                                  contentType: "public.jpeg", tasks: [task])
        if let detections {
            let boxes = detections.enumerated().map { index, label in
                var detection = Detection(index: index, label: label, confidence: 0.9,
                                          box: CGRect(x: Double(index) * 0.3, y: 0, width: 0.2, height: 0.3))
                configure(&detection)
                return detection
            }
            let job = try XCTUnwrap(motor.claim(task: task.task))
            try motor.complete(job, result: MotorPayload(schema: PhotoAnalysis.detectionsSchema, value: boxes))
        }
    }

    private func documentation(_ book: FieldBook, _ project: Project, _ room: Room) throws -> RoomDocumentation {
        book.documentation(for: try XCTUnwrap(book.room(project.id, room.id)))
    }

    @MainActor
    func testLegacyExamplesStayOpenUntilMarkedAndSurviveReopen() throws {
        let data = try JSONEncoder().encode(Fixtures.projects)
        let json = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(json.contains("documentationMarks"))
        XCTAssertFalse(json.contains("requiresControlWidth"))
        let projects = try JSONDecoder().decode([Project].self, from: data)
        let project = projects[0], room = project.rooms[0]
        let unmarked: [String: PartDocumentationStatus] = ["R-014": .missingCloseup, "R-015": .readyToMark]
        do {
            let first = open(using: try seed(project))
            let check = try documentation(first, project, room)
            XCTAssertEqual(check.statuses, unmarked)
            XCTAssertEqual(check.progressLabel, "0 af 2 fundne dele dokumenteret")
            XCTAssertEqual(try XCTUnwrap(first.room(project.id, room.id)).identity?.reviews, [PartPair("R-014", "R-015")])
            XCTAssertTrue(first.setPartDocumented(true, projectID: project.id, roomID: room.id, partID: "R-015"))
        }
        do {
            let reopened = open()
            let marked = try documentation(reopened, project, room)
            XCTAssertEqual(marked.statuses, ["R-014": .missingCloseup, "R-015": .documented])
            XCTAssertEqual(marked.progressLabel, "1 af 2 fundne dele dokumenteret")
            XCTAssertTrue(reopened.setPartDocumented(false, projectID: project.id, roomID: room.id, partID: "R-015"))
        }
        XCTAssertEqual(try documentation(open(), project, room).statuses, unmarked)
    }

    @MainActor
    func testLinkedControlWidthKeepsItsProvenanceAndConflictsBlockExistingAndNewMarks() throws {
        let first = Part(id: "M-001", name: "Dør", wall: "Vest", position: "", kind: "Dør",
                         width: 78, widthSource: "Estimat · RoomPlan", condition: "", photo: "skolestue",
                         requiresControlWidth: true)
        let second = Part(id: "M-002", name: "Dør", wall: "Vest", position: "", kind: "Dør",
                          width: 81, widthSource: "Målt med laser", condition: "")
        let room = Room(name: "Gang", parts: [first, second], pair: [first.id, second.id], duplicateAnswer: .same)
        let project = Project(name: "Ejendom", rooms: [room])
        let motor = try seed(project)
        var book = open(using: motor)
        func current() throws -> Room { try XCTUnwrap(book.room(project.id, room.id)) }
        func mark() -> Bool { book.setPartDocumented(true, projectID: project.id, roomID: room.id, partID: second.id) }

        XCTAssertEqual(try documentation(book, project, room).statuses, [first.id: .readyToMark])
        XCTAssertTrue(mark())
        let control = try XCTUnwrap(current().documentationMarks?.first?.controlWidth)
        XCTAssertEqual(control.sourceID, second.id)
        XCTAssertEqual(control.method, "Målt med laser")
        XCTAssertEqual(control.centimeters, 81)
        XCTAssertEqual(try current().sources(for: first.id), [first, second])
        XCTAssertTrue(try current().openQuestions.isEmpty)
        XCTAssertTrue(book.updateRoom(project.id, room.id) { stored in
            stored.changeSource(first.id) { $0.widthSource = "Målt med målebånd" }
        })
        book = open(using: motor)
        let conflict = try documentation(book, project, room)
        XCTAssertEqual(conflict.statuses[first.id]?.label, "Modstridende kontrolmål")
        XCTAssertEqual(conflict.documentedCount, 0)
        XCTAssertEqual(try current().openQuestions, ["Modstridende kontrolmål · M-001"])
        XCTAssertFalse(mark())
        XCTAssertTrue(book.updateRoom(project.id, room.id) { stored in
            stored.changeSource(first.id) { $0.width = 81 }
        })
        XCTAssertEqual(try documentation(book, project, room).documentedCount, 1)
        XCTAssertTrue(try current().openQuestions.isEmpty)
        XCTAssertTrue(book.updateRoom(project.id, room.id) { stored in
            stored.changeSource(second.id) { $0.widthSource = Part.unspecifiedWidthMethod }
        })
        XCTAssertEqual(try documentation(book, project, room).statuses, [first.id: .readyToMark])
        XCTAssertTrue(book.updateRoom(project.id, room.id) { stored in
            stored.changeSource(first.id) { $0.widthSource = "Anslået af registrant" }
        })
        XCTAssertEqual(try documentation(book, project, room).statuses, [first.id: .missingControlWidth])
        XCTAssertEqual(try current().openQuestions, ["Mangler kontrolmål · M-001"])
        XCTAssertFalse(mark())
    }

    @MainActor
    func testOriginalMeasuredWidthAndExplicitPlateEvidenceAreIndependent() throws {
        let photo = UUID(), nearPhoto = UUID(), nearOther = UUID(), surfaceCopy = UUID()
        let first = Part(id: "M-001", name: "Dør", wall: "Vest", position: "Ved trappen", kind: "Dør",
                         width: 81, widthSource: Part.lidarWidthMethod, condition: "Brugsspor", needsPlate: true,
                         photoColor: "Hvid", requiresControlWidth: true)
        let second = Part(id: "M-002", name: "Greb", wall: "Vest", position: "Ved trappen", kind: "Dørgreb",
                          condition: "Brugsspor", photo: "originals/\(surfaceCopy.uuidString).jpg")
        let room = Room(name: "Gang", parts: [first, second])
        let project = Project(name: "Ejendom", rooms: [room])
        let motor = try seed(project)
        try original(motor, roomID: room.id, id: photo)
        try original(motor, roomID: room.id, id: surfaceCopy, task: SurfaceModel.task)
        try original(motor, roomID: room.id, id: nearOther, owner: second.id)
        var book = open(using: motor)
        func status(_ sourceID: String) throws -> PartDocumentationStatus? {
            try documentation(book, project, room).statuses[sourceID]
        }
        func mark(_ sourceID: String) -> Bool {
            book.setPartDocumented(true, projectID: project.id, roomID: room.id, partID: sourceID)
        }
        XCTAssertEqual(try status(first.id), .missingPhoto)
        XCTAssertEqual(try status(second.id), .missingPhoto)
        XCTAssertFalse(mark(first.id))
        XCTAssertTrue(book.updateRoom(project.id, room.id) { stored in
            for id in [first.id, second.id] {
                stored.changeSource(id) { $0.photo = "originals/\(photo.uuidString).jpg" }
            }
        })
        XCTAssertEqual(try status(first.id), .missingControlWidth)
        XCTAssertFalse(mark(first.id))
        XCTAssertEqual(try status(second.id), .readyToMark)
        XCTAssertTrue(mark(second.id))
        XCTAssertTrue(book.updateRoom(project.id, room.id) { stored in
            stored.changeSource(first.id) {
                $0.width = 82
                $0.widthSource = "Målt med målebånd"
                $0.plateAnswer = "Afskrevet tekst"
            }
        })
        XCTAssertEqual(try status(first.id), .missingCloseup)
        XCTAssertFalse(mark(first.id))
        try original(motor, roomID: room.id, id: nearPhoto, owner: first.id)
        book = open(using: motor)
        XCTAssertEqual(try status(first.id), .readyToMark)
        XCTAssertTrue(mark(first.id))
        XCTAssertEqual(try documentation(book, project, room).documentedCount, 2)

        try book.delete(.photo(project.id, room.id, nearPhoto))
        XCTAssertEqual(try status(first.id), .missingCloseup)
        XCTAssertEqual(try status(second.id), .documented)
        XCTAssertTrue(book.updateRoom(project.id, room.id) { stored in
            stored.changeSource(first.id) { $0.plateAnswer = Part.unreadablePlateAnswer }
        })
        XCTAssertEqual(try status(first.id), .readyToMark)
        XCTAssertTrue(mark(first.id))
        XCTAssertEqual(try documentation(open(using: motor), project, room).documentedCount, 2)
    }

    @MainActor
    func testGroupedGeometryCannotKeepOrTransferMarkAfterUndoOrSourceDeletion() throws {
        let geometry = Part(id: "G-001", name: "Dør", wall: "Vest", position: "Ved gangen", kind: "Dør",
                            typeSource: "Rumforslag · RoomPlan", width: 81, widthSource: "Estimat · RoomPlan",
                            condition: "Ikke vurderet", geometryCategory: "door")
        let room = Room(name: "Gang", parts: [geometry])
        let project = Project(name: "Ejendom", rooms: [room])
        let motor = try seed(project)
        try original(motor, roomID: room.id, id: UUID(), detections: ["door"])
        let book = open(using: motor)
        let detected = try XCTUnwrap(book.room(project.id, room.id)?.parts.first(where: { $0.detection != nil }))
        let pair = PartPair(geometry.id, detected.id)
        XCTAssertTrue(book.updateRoom(project.id, room.id) { $0.decide(pair, .unknown) })
        XCTAssertEqual(try documentation(book, project, room).statuses, [geometry.id: .missingPhoto, detected.id: .readyToMark])
        XCTAssertTrue(book.updateRoom(project.id, room.id) { $0.decide(pair, .same) })
        XCTAssertEqual(try documentation(book, project, room).statuses, [geometry.id: .readyToMark])
        XCTAssertTrue(book.setPartDocumented(true, projectID: project.id, roomID: room.id, partID: geometry.id))
        XCTAssertEqual(try documentation(book, project, room).statuses, [geometry.id: .documented])

        XCTAssertTrue(book.updateRoom(project.id, room.id) { $0.decide(pair, nil) })
        XCTAssertEqual(try documentation(book, project, room).statuses, [geometry.id: .missingPhoto, detected.id: .readyToMark])
        XCTAssertTrue(book.updateRoom(project.id, room.id) { $0.decide(pair, .same) })
        XCTAssertTrue(book.updateRoom(project.id, room.id) { $0.splitSource(detected.id) })
        XCTAssertEqual(try documentation(book, project, room).statuses, [geometry.id: .missingPhoto, detected.id: .readyToMark])
        XCTAssertTrue(book.updateRoom(project.id, room.id) { $0.decide(pair, nil) })
        XCTAssertEqual(try documentation(book, project, room).statuses, [geometry.id: .documented])

        try book.delete(.observation(project.id, room.id, detected.id))
        XCTAssertEqual(try documentation(open(using: motor), project, room).statuses, [geometry.id: .missingPhoto])
        XCTAssertNil(book.room(project.id, room.id)?.documentationMarks)
    }

    @MainActor
    func testDeletingOriginalKeepsMarkedPartsAndIndependentEdits() throws {
        let photo = UUID()
        let room = Room(name: "Gang")
        let project = Project(name: "Ejendom", rooms: [room])
        let door: Part
        let radiator: Part
        do {
            let motor = try seed(project)
            try original(motor, roomID: room.id, id: photo, detections: ["door", "radiator", "window"]) { detection in
                if detection.label == "radiator" {
                    detection.lidarFrontEstimate = RadiatorFrontEstimate(widthCM: 84, heightCM: 58, depthMethod: "LiDAR")
                }
            }
            let book = open(using: motor)
            let parts = try XCTUnwrap(book.room(project.id, room.id)).parts
            door = try XCTUnwrap(parts.first { $0.detection?.detection.label == "door" })
            radiator = try XCTUnwrap(parts.first { $0.detection?.detection.label == "radiator" })
            XCTAssertEqual(radiator.width, 84)
            XCTAssertTrue(book.setPartDocumented(true, projectID: project.id, roomID: room.id, partID: door.id))
            XCTAssertTrue(book.setPartDocumented(true, projectID: project.id, roomID: room.id, partID: radiator.id))
            XCTAssertTrue(book.updateRoom(project.id, room.id) { stored in
                stored.changeSource(door.id) {
                    $0.note = "Bevar min note"
                    $0.width = 93
                    $0.widthSource = "Målt med målebånd"
                }
            })
            XCTAssertEqual(try documentation(book, project, room).progressLabel, "2 af 3 fundne dele dokumenteret")
            try book.delete(.photo(project.id, room.id, photo))
        }

        let reopened = open()
        let motor = try XCTUnwrap(reopened.motor)
        let remaining = try XCTUnwrap(reopened.room(project.id, room.id))
        XCTAssertEqual(reopened.documentation(for: remaining).statuses, [door.id: .missingPhoto, radiator.id: .missingPhoto])
        XCTAssertEqual(Set(remaining.allSources.map(\.id)), [door.id, radiator.id])
        let savedDoor = try XCTUnwrap(remaining.parts.first { $0.id == door.id })
        XCTAssertEqual(savedDoor.name, door.name)
        XCTAssertEqual(savedDoor.note, "Bevar min note")
        XCTAssertEqual(savedDoor.width, 93)
        XCTAssertEqual(savedDoor.widthStatus, "measured")
        let savedRadiator = try XCTUnwrap(remaining.parts.first { $0.id == radiator.id })
        XCTAssertEqual(savedRadiator.name, radiator.name)
        XCTAssertNil(savedRadiator.width)
        XCTAssertEqual(savedRadiator.widthSource, Part.unspecifiedWidthMethod)
        XCTAssertTrue(remaining.parts.allSatisfy { $0.photo == nil && $0.detection == nil && $0.kind == "Ukendt" })
        XCTAssertNil(remaining.documentationMarks)
        XCTAssertTrue(try motor.jobs(roomID: room.id).isEmpty)

        let zip = try ExportPackage.create(motor: motor, projectID: project.id, roomID: room.id)
        defer { try? FileManager.default.removeItem(at: zip.deletingLastPathComponent()) }
        let attachment = XCTAttachment(contentsOfFile: zip)
        attachment.name = "Vægfoto slettet.zip"
        attachment.lifetime = .keepAlways
        add(attachment)

        try reopened.delete(.registration(project.id, room.id, radiator.id))
        XCTAssertEqual(try documentation(reopened, project, room).statuses, [door.id: .missingPhoto])
    }

    @MainActor
    func testDeletingMarkedOriginalKeepsOtherObservationOfSamePart() throws {
        let first = UUID(), second = UUID()
        let room = Room(name: "Gang")
        let project = Project(name: "Ejendom", rooms: [room])
        let survivor: Part
        do {
            let motor = try seed(project)
            let location = SpatialLocation(epochID: UUID(), worldMeters: .zero, method: "RoomPlan", surfaceID: UUID())
            for id in [first, second] {
                try original(motor, roomID: room.id, id: id, detections: ["door"]) { $0.spatial = location }
            }
            let book = open(using: motor)
            let grouped = try XCTUnwrap(book.room(project.id, room.id))
            let representative = try XCTUnwrap(grouped.parts.first)
            survivor = try XCTUnwrap(grouped.allSources.first { $0.detection?.photoID == second })
            XCTAssertEqual(grouped.parts.count, 1)
            XCTAssertEqual(representative.detection?.photoID, first)
            XCTAssertTrue(book.setPartDocumented(true, projectID: project.id, roomID: room.id, partID: representative.id))
            try book.delete(.photo(project.id, room.id, first))
        }

        let reopened = open()
        let remaining = try XCTUnwrap(reopened.room(project.id, room.id))
        XCTAssertEqual(remaining.allSources, [survivor])
        XCTAssertEqual(reopened.documentation(for: remaining).statuses, [survivor.id: .readyToMark])
        XCTAssertNil(remaining.documentationMarks)
    }
}
