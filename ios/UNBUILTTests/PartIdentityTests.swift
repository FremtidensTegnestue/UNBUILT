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

    // Saved, independent catalogue with 120 wall photos, 9 closeups and 120 corrected pairs.
    // Time only the user operations. Compare the median of the three runs on the same simulator.
    func testLargeFieldBookReopensSearchesAndChecksDocumentation() throws {
        let projectID = UUID()
        do {
            let motor = try LocalMotor(directory: directory)
            let wall = try Data(contentsOf: XCTUnwrap(Bundle.main.url(forResource: "radiator-door-thumb", withExtension: "jpg")))
            let plate = try Data(contentsOf: XCTUnwrap(Bundle.main.url(forResource: "plate", withExtension: "jpg")))
            var project = Project(id: projectID, name: "Rådhuset")
            var number = 0
            for (floor, count) in ([56] + Array(repeating: 8, count: 8)).enumerated() {
                var room = Room(name: floor == 0 ? "Rådhushallen" : "Etage \(floor)", documentationMarks: [])
                for photo in 0..<count {
                    try motor.captureOriginal(wall, photoID: UUID(), roomID: room.id, fileExtension: "jpg",
                                              contentType: "public.jpeg", tasks: [PhotoAnalysis.detectionTask])
                    let job = try XCTUnwrap(motor.claim(task: PhotoAnalysis.detectionTask.task))
                    let boxes = ["radiator", "radiator", "door", "window", "window"].enumerated().map { index, label in
                        Detection(index: index, label: label, confidence: 0.9,
                                  box: CGRect(x: Double(index) * 0.2, y: 0.1, width: 0.15, height: 0.3),
                                  projectionVersion: SpatialProjector.version, photoColor: "Grå")
                    }
                    try motor.complete(job, result: MotorPayload(schema: PhotoAnalysis.detectionsSchema, value: boxes))
                    for box in boxes {
                        number += 1
                        let id = String(format: "F-%03d", number)
                        let ref = DetectionReference(photoID: job.photo.id, detection: box, jobID: job.id)
                        var source = Part.suggestion(id: id, reference: ref, photo: job.photo)
                        let manual = Part(id: String(format: "M-%03d", number), name: "Fag \(number)", wall: "Vest",
                                          position: "Ved vinduet", kind: box.index == 0 ? "Panelradiator" : "Ventil",
                                          width: 90, widthSource: "Målt med laser", condition: "God")
                        if box.index == 0 {
                            room.decide(PartPair(manual.id, id), .same)
                            source.colorOverride = "Hvid"
                        }
                        if box.index == 0 || box.index == 3 {
                            let original = DocumentationPhoto(sourceID: id, photoID: job.photo.id)
                            room.documentationMarks?.append(DocumentationMark(partID: id, original: original,
                                                                             controlWidth: nil, plate: nil))
                        }
                        source.needsPlate = box.index == 1
                        source.requiresControlWidth = box.index == 2
                        if source.needsPlate && photo == 0 {
                            try motor.captureOriginal(plate, photoID: UUID(), roomID: room.id, partID: id,
                                                      fileExtension: "jpg", contentType: "public.jpeg", tasks: [PhotoAnalysis.ocrTask])
                        }
                        room.parts += [manual, source]
                    }
                }
                try room.reconcile(using: motor)
                project.rooms.append(room)
            }
            _ = try motor.saveCatalogue([project], imagePackReady: false, expectedRevision: 0)
        }

        func timed<T>(_ operation: String, _ body: () -> T) -> T {
            let start = DispatchTime.now().uptimeNanoseconds
            let value = body()
            let ms = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
            print("LargeFieldBook \(operation) \(ms) ms")
            return value
        }
        for _ in 0..<3 {
            let book = timed("reopen", open)
            XCTAssertNil(book.storageError)
            XCTAssertEqual(book.revision, 1)
            let project = try XCTUnwrap(book.project(projectID))
            XCTAssertEqual(project.rooms.first?.allSources.count, 560)
            XCTAssertEqual(project.rooms.reduce(0) { $0 + $1.allSources.count }, 1_200)
            XCTAssertEqual(timed("nextID") { book.nextPartID(prefix: "F") }, "F-601")
            let hits = timed("search") {
                SearchCatalogue(project: project).parts.filter(SearchFilters("hvide radiatorer over 80 cm").matches)
            }
            XCTAssertEqual(hits.count, 120)
            XCTAssertEqual(hits.first?.sourceIDs, ["M-001", "F-001"])
            XCTAssertEqual(hits.last?.facets.color.sourceID, "F-596")
            let results = timed("documentation") { project.rooms.map(book.documentation(for:)) }
            XCTAssertEqual(results.reduce(0) { $0 + $1.totalCount }, 1_080)
            XCTAssertEqual(results.reduce(0) { $0 + $1.documentedCount }, 240)
            XCTAssertEqual(results.reduce(0) { $0 + $1.outstandingPlateChecks.count }, 111)
            XCTAssertEqual(results.first?.statuses["M-001"], .documented)
            XCTAssertEqual(results.first?.statuses["F-002"], .readyToMark)
            XCTAssertEqual(results.first?.statuses["F-003"], .missingControlWidth)
            XCTAssertEqual(results.first?.statuses["M-002"], .missingPhoto)
            let questions = timed("questions") { project.rooms.flatMap(\.openQuestions) }
            XCTAssertEqual(questions.count, 240)
            XCTAssertEqual(questions.first, "Kan mærkepladen aflæses? · F-002")
        }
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

    func testOwnFiltersUseRoomIdentityAndExactAliasesWithAllSources() throws {
        let visible = Part(id: "F-103", name: "Ventil", wall: "Nord", position: "", kind: "Ventil",
                           width: 120, widthSource: Part.lidarWidthMethod, condition: "God")
        let alias = Part(id: "M-100", name: "Ventil", wall: "Syd", position: "Ved trappen", kind: "ventil",
                         width: 81, widthSource: "Målt med laser", condition: "God", note: "Smurt i marts",
                         photo: "skolestue", colorOverride: "Blå", surface: .manual("Messing"))
        var longer = visible
        longer.id = "M-1000"
        longer.colorOverride = "blå"
        let first = Room(name: "Sal", parts: [visible, longer], identity: RoomIdentity(
            groups: [[visible.id, alias.id]], linkedSources: [alias]))
        let second = Room(name: "Sal", parts: [visible])
        let index = SearchCatalogue(project: Project(name: "Vandværket", rooms: [first, second]))
        XCTAssertEqual(index.rooms.map(\.1), ["Sal · rum 1", "Sal · rum 2"])
        XCTAssertEqual(index.parts.count, 3)
        XCTAssertEqual(index.kinds, ["Ventil"])
        XCTAssertEqual(Set(index.colors), ["Blå", "Ukendt"])
        let options = SearchFilters.Selection(roomID: first.id, kind: "VENTIL", color: "blå", width: "80,5")
        func search(_ text: String) -> [SearchFilters.Hit] {
            index.parts.filter(SearchFilters(text, selection: options).matches)
        }
        let hits = search("m-100")
        XCTAssertEqual(hits.map(\.part.id), [visible.id])
        XCTAssertEqual(hits.first?.widthDetail, "81 cm · Målt med laser · M-100")
        XCTAssertFalse(try XCTUnwrap(hits.first).details.contains("Kilde-ID · M-100"))
        XCTAssertEqual(hits.first?.photoSource?.id, alias.id)
        XCTAssertEqual(search("NORD ved trappen smurt messing over 80,6 cm").map(\.id), hits.map(\.id))
        XCTAssertTrue(search("M-100 over 81 cm").isEmpty)
        XCTAssertEqual(search("m-10").map(\.part.id), [visible.id, longer.id])
        XCTAssertNil(SearchFilters("M-100").hit(alias, in: first))
        XCTAssertEqual(index.parts.filter(SearchFilters("F-103").matches).map(\.roomID), [first.id, second.id])
        for invalid in ["NaN", "1e2", "80.5,2", "-1", "8,", "30 cm"] {
            XCTAssertTrue(SearchFilters("", selection: .init(width: invalid)).invalidWidth)
        }
        XCTAssertEqual(first.allSources, [visible, longer, alias])
    }

    func testCorrectionsAndConflictsDoNotMatchStaleGuessesOrNotes() {
        var primary = Part(id: "F-100", name: "Dørgreb", wall: "Syd", position: "", kind: "Dørgreb",
                           typeSource: "Billedforslag", condition: "", note: "Tidligere blå", photoColor: "Blå")
        var other = Part(id: "M-100", name: "Indgang", wall: "Nord", position: "", kind: "Indvendig dør",
                         typeSource: "Rumforslag · RoomPlan", condition: "", photoColor: "Hvid")
        func match(_ text: String) -> SearchFilters.Hit? {
            let identity = RoomIdentity(groups: [[primary.id, other.id]], linkedSources: [other])
            return SearchFilters(text).hit(primary, in: Room(name: "Sal", parts: [primary], identity: identity))
        }
        XCTAssertEqual(match("")?.facets.kind.value, "Flere typer")
        XCTAssertEqual(match("")?.facets.name, primary.name)
        XCTAssertEqual(match("")?.facets.color.value, "Flere farver")
        XCTAssertNil(match("hvid"))
        XCTAssertNil(match("dør"))
        other.typeSource = "Bekræftet af registrant"
        other.colorOverride = "Hvid"
        XCTAssertEqual(match("hvide døre")?.facets.kind.sourceID, other.id)
        XCTAssertEqual(match("hvide døre")?.facets.name, "Indvendig dør")
        XCTAssertEqual(match("Indgang")?.part.name, "Dørgreb")
        primary.name = "Adgang fra gården"
        XCTAssertEqual(match("hvide døre")?.facets.name, primary.name)
        XCTAssertNotNil(match("døren"))
        XCTAssertNil(match("blå døre"))
        XCTAssertNil(match("dørgreb"))
        other.colorOverride = ""
        XCTAssertNil(match("hvide døre"))
        XCTAssertNil(match("blå døre"))
        XCTAssertEqual(match("")?.facets.color.value, "Ukendt")
        XCTAssertEqual(match("")?.facets.color.sourceID, other.id)
        other.colorOverride = "Grøn"
        XCTAssertNotNil(match("grønne døre"))
        other.colorOverride = "Creme"
        XCTAssertNotNil(match("creme dør"))
        primary.colorOverride = "Grøn"
        primary.typeSource = "Angivet af registrant"
        XCTAssertNil(match("creme"))
        XCTAssertNil(match("grønne døre"))
        XCTAssertNil(match("dør"))
    }

    func testOnlyAnUnchangedAutomaticTitleFollowsTheConfirmedType() {
        var part = Part(id: "M-001", name: "Dør", wall: "", position: "", kind: "Indvendig dør",
                        condition: "God")
        func title() -> String { PartFacets(sources: [part]).name }
        XCTAssertEqual(title(), "Dør")
        part.id = "F-103" // Older entries may have a photo ID but no surviving proposal.
        XCTAssertEqual(title(), "Dør")
        part.geometryCategory = "door"
        XCTAssertEqual(title(), "Indvendig dør")
        part.name = "Hovedindgang"
        XCTAssertEqual(title(), "Hovedindgang")
        part.geometryCategory = nil
        let suggestion = PhotoPartSuggestion(name: "Hovedindgang", location: "Til højre")
        part.photoConfirmation = ConfirmedPhotoPart(photoID: UUID(), model: "Test", suggestion: suggestion, confirmedAt: Date())
        XCTAssertEqual(title(), "Indvendig dør")
        part.typeSource = "Tidligere registrering"
        XCTAssertEqual(title(), suggestion.name)
        part.typeSource = "Bekræftet af registrant"
        part.kind = "Ukendt"
        XCTAssertEqual(title(), suggestion.name)
    }

    @MainActor
    func testCorrectedPhotoTitleInRoomSearchAndPhotoLinksSurvivesReopeningAndUndo() throws {
        let pid: UUID, rid: UUID, id: String
        do {
            let book = open()
            pid = try XCTUnwrap(book.projects.last?.id)
            rid = try XCTUnwrap(book.startRoom(pid))
            try capture(XCTUnwrap(book.motor), roomID: rid, xs: [0])
        }
        do {
            let book = open()
            id = try XCTUnwrap(book.room(pid, rid)?.parts.first?.id)
            XCTAssertTrue(book.updateRoom(pid, rid) { $0.applyType("Søjleradiator", to: [id]) })
        }
        do {
            let book = open()
            let room = try XCTUnwrap(book.room(pid, rid))
            let photo = try XCTUnwrap(book.photoJobs[rid]?.first?.photo)
            let catalogue = SearchCatalogue(project: try XCTUnwrap(book.project(pid)))
            let hits = catalogue.parts.filter(SearchFilters("søjleradiator").matches)
            XCTAssertEqual(hits.map(\.facets.name), ["Søjleradiator"])
            XCTAssertEqual(hits.first?.part.name, "Radiator")
            XCTAssertEqual(room.facets(for: id).name, "Søjleradiator")
            XCTAssertEqual(RoomSourceIndex(room).title(for: id), "Søjleradiator · " + id)
            let checklist = RoomScanChecklist(book: book, projectID: pid, roomID: rid, epochID: epoch)
            XCTAssertTrue(checklist.refreshCatalogue())
            XCTAssertEqual(checklist.physicalItems.map(\.name), ["Søjleradiator"])
            XCTAssertEqual(room.photoLinks(on: photo).first?.title, "Søjleradiator · " + id)
            XCTAssertEqual(room.photoLinks(on: photo).first?.detection?.detection.label, "radiator")
            XCTAssertTrue(book.updateRoom(pid, rid) { $0.undoType() })
            XCTAssertEqual(book.room(pid, rid)?.facets(for: id).name, "Radiator")
            XCTAssertTrue(checklist.refreshCatalogue())
            XCTAssertEqual(checklist.physicalItems.map(\.name), ["Radiator"])
            XCTAssertTrue(book.updateRoom(pid, rid) { room in
                room.changeSource(id) { $0.name = "Ved trappen" }
                room.applyType("Panelradiator", to: [id])
            })
            XCTAssertEqual(book.room(pid, rid)?.facets(for: id).name, "Ved trappen")
            XCTAssertTrue(book.updateRoom(pid, rid) { $0.undoType() })
        }
        let room = try XCTUnwrap(open().room(pid, rid))
        XCTAssertEqual(room.facets(for: id).name, "Ved trappen")
        XCTAssertEqual(room.parts.first?.kind, "Radiator")
    }

    func testUnspecifiedTypeOnlyUsesTheSubjectOfTheName() {
        var part = Part(id: "M-001", name: "Stor hvid dør til loft", wall: "", position: "", kind: "Ukendt",
                        condition: "", colorOverride: "Hvid")
        func found(_ text: String) -> Bool {
            SearchFilters(text).hit(part, in: Room(name: "Depot", parts: [part])) != nil
        }
        XCTAssertTrue(found("hvide døre"))
        part.name = "Dørgreb ved døren"
        XCTAssertFalse(found("døren"))
        XCTAssertTrue(found("dørgreb"))
        part.name = "Radiator ved døren"
        XCTAssertFalse(found("dør"))
        XCTAssertTrue(found("radiator ved døren"))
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
        for replay in 0..<2 {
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
            let links = RoomSourceIndex(room).photoLinks(on: originals.map(\.photo))
            XCTAssertEqual(links[photoID]?.map(\.id), room.parts.map(\.id))
            XCTAssertNil(links[nextPhotoID])
            if replay == 0 {
                // Earlier versions stored an edited box without the detector job ID.
                XCTAssertTrue(book.updateRoom(pid, rid) {
                    $0.parts[0].detection?.jobID = nil
                    $0.parts[0].note = "Rettet i hallen"
                })
            } else {
                XCTAssertEqual(room.parts.first?.note, "Rettet i hallen")
            }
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
        let legacy = RoomSourceIndex(rooms[0])
        XCTAssertEqual(legacy.allSources, [fixtures[0], hidden])
        XCTAssertEqual(legacy.sources(for: hidden.id), [hidden])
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
            let index = RoomSourceIndex(book.projects[0].rooms[0])
            XCTAssertEqual(index.sources(for: hidden.id), [fixtures[0], hidden])
            XCTAssertEqual(index.canonicalID(for: hidden.id), ids[0])
        }
    }
}
