import XCTest
@testable import UNBUILT

private struct PhotoReviewDouble: PhotoPartSuggesting {
    let modelName = "Testmodel"
    var unavailableReason: String?
    var run: (URL, [String]) async throws -> [PhotoPartSuggestion] = { _, _ in
        XCTFail("Modellen skulle ikke kaldes")
        return []
    }

    func suggestions(for original: URL, excluding names: [String]) async throws -> [PhotoPartSuggestion] {
        try await run(original, names)
    }
}

@MainActor
final class PhotoPartReviewTests: XCTestCase {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: directory.path) { try FileManager.default.removeItem(at: directory) }
    }

    private func open() throws -> FieldBook {
        let book = FieldBook(openMotor: { try LocalMotor(directory: directory) }, legacyDefaults: nil)
        XCTAssertNil(book.storageError)
        return book
    }

    private func image() throws -> Data {
        try Data(contentsOf: XCTUnwrap(Bundle.main.url(forResource: "music-room", withExtension: "jpg")))
    }

    func testPhotoLinksFollowEditedCardButOnlyUseAndRejectTheOriginalBox() throws {
        var room = Room(name: "Vest")
        let photo = MotorPhoto(photoID: UUID(), roomID: room.id, assetPath: "originals/vest.jpg")
        let other = MotorPhoto(photoID: UUID(), roomID: room.id, assetPath: "originals/nord.jpg")
        let job = PhotoJob(id: 5, photo: photo, task: PhotoAnalysis.detectionTask.task,
                           revision: PhotoAnalysis.detectionTask.revision, input: nil, state: .done, attempt: 1, error: nil)
        let box = Detection(index: 0, label: "radiator", confidence: 1,
                            box: CGRect(x: 0.26, y: 0.52, width: 0.2, height: 0.16))
        let result = PhotoObservation(job: job, result: try MotorPayload(schema: PhotoAnalysis.detectionsSchema, value: [box]))
        let ref = DetectionReference(photoID: photo.id, detection: box, jobID: job.id)
        var source = Part.suggestion(id: "F-003", reference: ref, photo: photo)
        source.photo = other.assetPath
        let card = Part(id: "M-001", name: "Ribberadiator", wall: "", position: "", kind: "Radiator",
                        width: nil, condition: "Ikke vurderet", photo: other.assetPath)
        room.parts = [card]
        room.changeSource(card.id) { $0.name = "Radiator ved døren" }
        room.identity = RoomIdentity(groups: [[card.id, source.id]], linkedSources: [source])

        let link = try XCTUnwrap(room.photoLinks(on: photo).first)
        XCTAssertEqual(link.id, source.id)
        XCTAssertEqual(link.title, "Radiator ved døren · M-001")
        XCTAssertEqual(link.detection, ref)
        XCTAssertEqual(job.latestPhotoSummary(observation: result, wall: room), "Billedforslag · Radiator ved døren")
        let elsewhere = room.photoLinks(on: other)
        XCTAssertEqual(Set(elsewhere.map(\.id)), [source.id, card.id])
        XCTAssertTrue(elsewhere.allSatisfy { $0.detection == nil })
        XCTAssertEqual(PhotoPartLink.distinctParts(elsewhere).map(\.partID), [card.id])
        room.excludeSource(link.id, excluded: true)
        XCTAssertTrue(room.photoLinks(on: photo).isEmpty)
        XCTAssertEqual(room.photoLinks(on: other).map(\.id), [card.id])
        XCTAssertEqual(job.latestPhotoSummary(observation: result, wall: room), "Ingen fund på seneste vægfoto")
        room.excludeSource(link.id, excluded: false)
        XCTAssertEqual(room.photoLinks(on: photo).first?.detection, ref)
    }

    func testImportConfirmEditReopenExportAndDeleteOriginal() async throws {
        var book: FieldBook! = try open()
        let pid = try XCTUnwrap(book.projects.last?.id), rid = try XCTUnwrap(book.startRoom(pid))
        let id = UUID(), bytes = try image()
        try await book.ingest(bytes, photoID: id, projectID: pid, roomID: rid, metadata: PhotoCaptureMetadata(source: "Fotos"))
        let job = try XCTUnwrap(book.photoJobs[rid]?.first { $0.photo.id == id })
        let target = try XCTUnwrap(PhotoSelection(job: job, pid: pid, caption: "Rumfoto").reviewTarget)
        let candidate = PhotoPartSuggestion(name: "Nodestativ", location: "Til højre ved vinduet")
        XCTAssertFalse(try XCTUnwrap(BuildingPartCatalogue.shared).names.values.contains(candidate.name))
        let sameNameElsewhere = Part(id: "M-001", name: candidate.name, wall: "", position: "Andet sted",
                                     kind: candidate.name, width: nil, condition: "Ikke vurderet")
        XCTAssertTrue(book.updateRoom(pid, rid) { $0.parts.append(sameNameElsewhere) })
        let initialCount = try XCTUnwrap(book.room(pid, rid)?.parts.count)
        let second = PhotoPartSuggestion(name: "Tromme", location: "Nederst til højre")
        try await book.reviewPhoto(target, using: PhotoReviewDouble { url, known in
            XCTAssertEqual(try Data(contentsOf: url), bytes)
            XCTAssertTrue(known.contains("Radiator"))
            XCTAssertTrue(known.contains("Dør"))
            XCTAssertFalse(known.contains(candidate.name))
            return [.init(name: "  Nodestativ ", location: candidate.location), second,
                    .init(name: "NODESTATIV.", location: "Samme placering"),
                    .init(name: "DØR", location: "Til venstre"), .init(name: " ", location: "Midtfor"),
                    .init(name: "Klaver", location: " ")]
        })
        XCTAssertEqual(book.room(pid, rid)?.parts.count, initialCount)
        XCTAssertEqual(book.room(pid, rid)?.remainingPhotoSuggestions(for: job.photo), [candidate, second])
        let registeredID = try book.confirmPhotoSuggestion(candidate, for: target)
        XCTAssertThrowsError(try book.confirmPhotoSuggestion(candidate, for: target))
        var confirmed = try XCTUnwrap(book.room(pid, rid)?.parts.first { $0.id == registeredID })
        XCTAssertEqual(confirmed.name, candidate.name)
        XCTAssertEqual(confirmed.position, candidate.location)
        XCTAssertEqual(confirmed.photo, job.photo.assetPath)
        XCTAssertEqual(confirmed.photoConfirmation?.photoID, id)
        XCTAssertEqual(confirmed.photoConfirmation?.model, "Testmodel")
        XCTAssertEqual(confirmed.photoConfirmation?.suggestion, candidate)
        XCTAssertNotNil(confirmed.photoConfirmation?.confirmedAt)
        XCTAssertNil(confirmed.width)
        XCTAssertNil(confirmed.detection)
        XCTAssertNil(confirmed.surface)
        confirmed.name = "Nodeholder ved vinduet"
        confirmed.kind = "Foldbart nodestativ"
        XCTAssertTrue(book.updateRoom(pid, rid) { $0.changeSource(registeredID) { $0 = confirmed } })

        book = nil
        book = try open()
        try await book.reviewPhoto(target, using: PhotoReviewDouble(unavailableReason: "Utilgængelig"))
        XCTAssertEqual(book.room(pid, rid)?.remainingPhotoSuggestions(for: job.photo), [second])
        XCTAssertEqual(book.room(pid, rid)?.parts.first { $0.id == registeredID }, confirmed)
        let linked = try XCTUnwrap(book.room(pid, rid)?.photoLinks(on: job.photo).first { $0.id == registeredID })
        XCTAssertEqual(linked.name, confirmed.name)
        XCTAssertNil(linked.detection)
        XCTAssertThrowsError(try book.confirmPhotoSuggestion(candidate, for: target))
        let motor = try XCTUnwrap(book.motor)
        let snapshot = try motor.beginExport(projectID: pid, roomID: rid, staging: directory.appendingPathComponent("snapshot.partial"))
        var fixtures: [String: ExportFixture] = [:]
        let manifest = try ExportPackage.manifest(from: snapshot, registeredBy: "", fixtures: &fixtures)
        let report = try ExportPackage.reports(manifest, snapshot: snapshot, roomID: rid)
        let file = try XCTUnwrap(report.navigation.first { $0.path.hasSuffix("/dele/" + registeredID + ".json") })
        let passport = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(file.content.utf8)) as? [String: Any])
        let source = try XCTUnwrap((passport["sources"] as? [[String: Any]])?.first)
        XCTAssertEqual(source["name"] as? String, confirmed.name)
        let evidence = try XCTUnwrap(source["photoConfirmation"] as? [String: Any])
        XCTAssertEqual(evidence["photoID"] as? String, id.uuidString)
        XCTAssertEqual(evidence["model"] as? String, "Testmodel")
        XCTAssertEqual((evidence["suggestion"] as? [String: String])?["name"], candidate.name)
        XCTAssertNotNil(evidence["confirmedAt"])
        let photo = try XCTUnwrap((source["photos"] as? [[String: Any]])?.first)
        XCTAssertEqual(photo["photoID"] as? String, id.uuidString)
        XCTAssertEqual(photo["path"] as? String, job.photo.assetPath)
        XCTAssertTrue(report.html.contains("href=\"" + job.photo.assetPath + "\""))
        XCTAssertTrue(report.html.contains(candidate.location))
        XCTAssertTrue(report.csv.contains("Testmodel"))
        let zip = try ExportPackage.create(motor: motor, projectID: pid, roomID: rid)
        defer { try? FileManager.default.removeItem(at: zip.deletingLastPathComponent()) }
        let attachment = XCTAttachment(contentsOfFile: zip)
        attachment.name = "Bekræftet-fotoforslag.zip"
        attachment.lifetime = .keepAlways
        add(attachment)

        try book.delete(.photo(pid, rid, id))
        let remaining = try XCTUnwrap(book.room(pid, rid))
        let detached = try XCTUnwrap(remaining.parts.first { $0.id == registeredID })
        XCTAssertEqual(detached.name, confirmed.name)
        XCTAssertEqual(detached.kind, confirmed.kind)
        XCTAssertNil(detached.photo)
        XCTAssertNil(detached.photoConfirmation)
        XCTAssertNil(remaining.remainingPhotoSuggestions(for: job.photo))
        XCTAssertThrowsError(try book.confirmPhotoSuggestion(second, for: target))
        XCTAssertFalse(book.updateRoom(pid, rid) { $0.changeSource(registeredID) { $0 = confirmed } })
        let clean = try motor.beginExport(projectID: pid, roomID: rid, staging: directory.appendingPathComponent("clean.partial"))
        let cleanReport = try ExportPackage.manifest(from: clean, registeredBy: "", fixtures: &fixtures)
        XCTAssertTrue(try XCTUnwrap(cleanReport.rooms.first).originals.isEmpty)
        XCTAssertFalse(try ExportPackage.reports(cleanReport, snapshot: clean, roomID: rid).json.contains(id.uuidString))
    }

    func testPendingUnavailableFailureRetryEmptyManualAndMissingOriginal() async throws {
        let room = Room(name: "Rum"), project = Project(name: "Test", rooms: [room])
        let motor = try LocalMotor(directory: directory)
        _ = try motor.saveCatalogue([project], imagePackReady: false, expectedRevision: 0)
        let jobs = try motor.captureOriginal(image(), photoID: UUID(), roomID: room.id, fileExtension: "jpg",
                                             contentType: "public.jpeg", tasks: [PhotoAnalysis.detectionTask])
        let job = try XCTUnwrap(jobs.first)
        let target = try XCTUnwrap(PhotoReviewTarget(job: job, projectID: project.id))
        let book = FieldBook(openMotor: { motor }, legacyDefaults: nil)
        let unavailable = PhotoReviewDouble(unavailableReason: "Lokal model er slået fra")
        do {
            try await book.reviewPhoto(target, using: unavailable)
            XCTFail("En utilgængelig model gav et resultat")
        } catch { XCTAssertEqual(error.localizedDescription, unavailable.unavailableReason) }
        do {
            try await book.reviewPhoto(target, using: PhotoReviewDouble { _, _ in throw MotorError("Afbrudt") })
            XCTFail("En afbrudt analyse gav et resultat")
        } catch { XCTAssertEqual(error.localizedDescription, "Afbrudt") }
        XCTAssertNil(book.room(project.id, room.id)?.photoPartReviews)
        let item = PhotoPartSuggestion(name: "Dørgreb", location: "På døren")
        XCTAssertEqual(PhotoPartSuggestion.filtered([item], excluding: ["Dør"]), [item])
        try await book.reviewPhoto(target, using: PhotoReviewDouble { _, _ in [item] })
        XCTAssertTrue(book.waitingForDetections(on: target))
        XCTAssertThrowsError(try book.confirmPhotoSuggestion(item, for: target))
        let manual = Part(id: "M-001", name: "Dørgreb ved vindfang", wall: "", position: "", kind: "Dørgreb",
                          typeSource: "Angivet af registrant", width: nil, condition: "Ikke vurderet")
        try book.addManualPart(manual, from: target)
        let added = try XCTUnwrap(book.room(project.id, room.id)?.parts.first)
        XCTAssertEqual(added.photo, job.photo.assetPath)
        XCTAssertNil(added.photoConfirmation)
        try await book.resumePhotos()
        XCTAssertFalse(book.waitingForDetections(on: target))
        XCTAssertThrowsError(try book.confirmPhotoSuggestion(item, for: target))
        XCTAssertEqual(book.room(project.id, room.id)?.remainingPhotoSuggestions(for: job.photo), [])
        try await book.reviewPhoto(target, using: PhotoReviewDouble())

        let otherJobs = try motor.captureOriginal(image(), photoID: UUID(), roomID: room.id, fileExtension: "jpg",
                                                   contentType: "public.jpeg", tasks: [PhotoAnalysis.detectionTask])
        try await book.resumePhotos()
        let other = try XCTUnwrap(otherJobs.first), emptyTarget = try XCTUnwrap(PhotoReviewTarget(job: other, projectID: project.id))
        try await book.reviewPhoto(emptyTarget, using: PhotoReviewDouble { _, _ in [] })
        XCTAssertEqual(book.room(project.id, room.id)?.remainingPhotoSuggestions(for: other.photo), [])
        try await book.reviewPhoto(emptyTarget, using: PhotoReviewDouble())
        try FileManager.default.removeItem(at: motor.assetURL(for: other.photo.assetPath))
        do {
            try await book.reviewPhoto(emptyTarget, using: PhotoReviewDouble())
            XCTFail("En manglende original blev gennemgået")
        } catch { XCTAssertTrue(error.localizedDescription.contains("Originalfotoet")) }
        XCTAssertThrowsError(try book.addManualPart(manual, from: emptyTarget))
    }

    func testDeletionDuringInferenceAndIneligiblePhotos() async throws {
        let book = try open()
        let pid = try XCTUnwrap(book.projects.last?.id), rid = try XCTUnwrap(book.startRoom(pid))
        let id = UUID()
        try await book.ingest(image(), photoID: id, projectID: pid, roomID: rid, metadata: PhotoCaptureMetadata(source: "Filer"))
        let job = try XCTUnwrap(book.photoJobs[rid]?.first { $0.photo.id == id })
        let target = try XCTUnwrap(PhotoReviewTarget(job: job, projectID: pid))
        do {
            try await book.reviewPhoto(target, using: PhotoReviewDouble { _, _ in
                try await MainActor.run { try book.delete(.photo(pid, rid, id)) }
                return [.init(name: "Tromme", location: "Til højre")]
            })
            XCTFail("Analysen genskabte et slettet foto")
        } catch { XCTAssertEqual(error.localizedDescription, FieldBookItem.missing.localizedDescription) }
        XCTAssertNil(book.original(for: target))
        XCTAssertNil(book.room(pid, rid)?.photoPartReviews)
        let motor = try XCTUnwrap(book.motor)
        let fixtureJob = try XCTUnwrap(motor.captureOriginal(image(), photoID: UUID(), roomID: rid, fileExtension: "jpg",
                                                              contentType: "public.jpeg", tasks: [SurfaceModel.task]).first)
        let plate = try XCTUnwrap(motor.captureOriginal(image(), photoID: UUID(), roomID: rid, partID: "M-001", fileExtension: "jpg",
                                                         contentType: "public.jpeg", tasks: [PhotoAnalysis.ocrTask]).first)
        XCTAssertNil(PhotoSelection(job: fixtureJob, pid: pid, caption: "").reviewTarget)
        XCTAssertNil(PhotoSelection(job: plate, pid: pid, caption: "").reviewTarget)
        XCTAssertNil(PhotoSelection(name: "plate", caption: "", deletion: nil).reviewTarget)
    }

    func testOnDeviceVisionFindsVisibleInventoryInKitchen() async throws {
        #if targetEnvironment(simulator)
        throw XCTSkip("Kræver Apples billedmodel på en fysisk iPhone.")
        #else
        try XCTSkipUnless(ProcessInfo.processInfo.environment["UNBUILT_DEVICE_PHOTO_REVIEW"] == "1", "Fysisk billedtest vælges særskilt.")
        let model = LocalPhotoPartModel()
        if let reason = model.unavailableReason { throw XCTSkip(reason) }
        let book = try open(), pid = try XCTUnwrap(book.projects.last?.id), rid = try XCTUnwrap(book.startRoom(pid))
        let id = UUID()
        let kitchen = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "kitchen", withExtension: "jpg"))
        try await book.ingest(Data(contentsOf: kitchen), photoID: id, projectID: pid, roomID: rid, metadata: PhotoCaptureMetadata(source: "Filer"))
        let job = try XCTUnwrap(book.photoJobs[rid]?.first { $0.photo.id == id })
        let target = try XCTUnwrap(PhotoReviewTarget(job: job, projectID: pid))
        try await book.reviewPhoto(target, using: model)
        let suggestions = try XCTUnwrap(book.room(pid, rid)?.remainingPhotoSuggestions(for: job.photo))
        let evidence = XCTAttachment(string: suggestions.map { $0.name + " · " + $0.location }.joined(separator: "\n"))
        evidence.name = "Apple Intelligence · køkkenets faktiske forslag"
        evidence.lifetime = .keepAlways
        add(evidence)
        // Visually identifiable after excluding the tap, oven and any other detections made on this device.
        let visible = ["kaffe", "kedel", "tekande", "skab", "emhætte", "vægflise", "skuffe", "greb",
                       "knop", "skål", "kurv", "viskestykke", "håndklæde", "pande", "gryde", "vægur"]
        let item = try XCTUnwrap(suggestions.first { suggestion in
            visible.contains { suggestion.name.localizedCaseInsensitiveContains($0) }
        }, String(describing: suggestions))
        XCTAssertFalse(item.location.isEmpty)
        let partID = try book.confirmPhotoSuggestion(item, for: target)
        XCTAssertEqual(book.room(pid, rid)?.parts.first { $0.id == partID }?.photoConfirmation?.photoID, id)
        #endif
    }
}
