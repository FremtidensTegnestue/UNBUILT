import XCTest
import Photos
import UIKit

#if targetEnvironment(simulator)
final class PhotoImportTests: XCTestCase {
    let app = XCUIApplication()

    @MainActor private func addTestPhoto(_ bytes: Data) throws {
        if PHPhotoLibrary.authorizationStatus(for: .addOnly) == .notDetermined {
            let response = expectation(description: "Adgang til simulatorens testfotos")
            PHPhotoLibrary.requestAuthorization(for: .addOnly) { _ in response.fulfill() }
            let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
            let allow = springboard.alerts.buttons.matching(NSPredicate(
                format: "label IN %@", ["Allow", "Tillad", "OK", "Allow Adding Photos Only", "Tillad kun tilføjelse af fotos"]
            )).firstMatch
            if allow.waitForExistence(timeout: 5) { allow.tap() }
            wait(for: [response], timeout: 8)
        }
        try PHPhotoLibrary.shared().performChangesAndWait {
            let asset = PHAssetCreationRequest.forAsset()
            asset.creationDate = Date()
            asset.addResource(with: .photo, data: bytes, options: nil)
        }
    }

    private func tap(_ id: String, file: StaticString = #filePath, line: UInt = #line) {
        let button = app.buttons[id].firstMatch
        XCTAssertTrue(button.wait(for: \.isHittable, toEqual: true, timeout: 6), "Mangler " + id, file: file, line: line)
        button.tap()
    }

    private func musicRoomSuggestionCount() throws -> Int {
        let total = app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", "^[0-9]+ registreringer$")).firstMatch
        XCTAssertTrue(total.waitForExistence(timeout: 20), app.debugDescription)
        let count = try XCTUnwrap(Int(total.label.prefix(while: \.isNumber)))
        XCTAssertGreaterThanOrEqual(count, 3) // The door and the two distinct radiators.
        return count
    }

    private func importLatest() {
        tap("Vælg foto")
        let first = app.images.matching(identifier: "PXGGridLayout-Info").firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 8), app.debugDescription)
        first.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.navigationBars["Fotos"].wait(for: \.exists, toEqual: false, timeout: 8))
    }

    private func captureComparison(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func launchDeletionTest() {
        continueAfterFailure = false
        app.launchArguments = ["-ui-testing", "-reset-demo", "-AppleLanguages", "(da)", "-AppleLocale", "da_DK"]
        app.launch()
    }

    private func menu(_ item: String) {
        tap("more")
        tap(item)
    }

    private func confirm(_ action: String) {
        let button = app.alerts.buttons[action]
        XCTAssertTrue(button.waitForExistence(timeout: 5))
        button.tap()
    }

    @MainActor func testSletProjektOgRumFraBeggeRumvisninger() {
        launchDeletionTest()
        tap("Stationshuset")
        tap("Nyt rum")
        menu("Slet rum")
        XCTAssertTrue(app.alerts["Slet »Rum 1«?"].exists)
        confirm("Annuller")
        tap("Gennemgå rum")
        menu("Slet rum")
        confirm("Slet rum")
        XCTAssertTrue(app.staticTexts["Ingen rum"].waitForExistence(timeout: 5))
        tap("Nyt rum")
        menu("Slet rum")
        confirm("Slet rum")
        XCTAssertTrue(app.buttons["Nyt rum"].waitForExistence(timeout: 5))
        menu("Slet projekt")
        confirm("Annuller")
        XCTAssertTrue(app.buttons["Nyt rum"].exists)
        menu("Slet projekt")
        confirm("Slet projekt")
        XCTAssertTrue(app.buttons["Opret projekt"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Stationshuset"].exists)
        XCTAssertFalse(app.buttons["resume-room"].exists)
        app.terminate()
        app.launchArguments.removeAll { $0 == "-reset-demo" }
        app.launch()
        XCTAssertTrue(app.buttons["Opret projekt"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Stationshuset"].exists)
        XCTAssertFalse(app.buttons["resume-room"].exists)
        XCTAssertTrue(app.buttons["Skovvang Skole"].exists)
    }

    private func openGroupedPart() {
        tap("Skovvang Skole")
        app.buttons.containing(.staticText, identifier: "Musiklokale").firstMatch.tap()
        tap("Gennemgå rum")
        tap("review-duplicate-R-014-R-015")
        tap("Samme")
        tap("part-R-014")
    }

    @MainActor func testSletEnObservationOgDensEksempelfoto() {
        launchDeletionTest()
        openGroupedPart()
        let trash = app.buttons["Slet observation · R-014"]
        if !trash.isHittable { app.swipeUp() }
        tap("Slet observation · R-014")
        confirm("Slet observation")
        XCTAssertTrue(app.staticTexts["Radiator under vinduet"].waitForExistence(timeout: 5))
        tap("Åbn vægfoto")
        tap("Slet foto")
        confirm("Slet foto")
        XCTAssertTrue(app.buttons["Åbn rumregistrering"].wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertFalse(app.buttons["Åbn vægfoto"].exists)
        XCTAssertEqual(app.staticTexts["part-documentation-status"].label, "Mangler foto")
        tap("back")
        XCTAssertTrue(app.buttons["part-R-015"].exists)
        XCTAssertFalse(app.buttons["part-R-014"].exists)
    }

    @MainActor func testSletHeleDenSamledeDel() {
        launchDeletionTest()
        openGroupedPart()
        if !app.buttons["Vis registrering"].isHittable { app.swipeUp() }
        tap("Vis registrering")
        menu("Slet observation")
        XCTAssertTrue(app.alerts["Slet »Radiator under vinduet · R-015«?"].exists)
        confirm("Annuller")
        tap("back")
        menu("Slet del")
        XCTAssertTrue(app.alerts.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "Delens 2 observationer")).firstMatch.exists)
        captureComparison("Bekræft sletning af begge observationer")
        confirm("Slet del")
        XCTAssertTrue(app.staticTexts["Ingen dele registreret"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Tilføj del"].exists)
        XCTAssertFalse(app.buttons["part-R-014"].exists)
        XCTAssertFalse(app.buttons["part-R-015"].exists)
    }

    @MainActor func testSletDelBevarerFaellesVaegfotoOgSletFotoFjernerResterendeForslag() throws {
        launchDeletionTest()
        let wall = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "music-room", withExtension: "jpg"))
        try addTestPhoto(Data(contentsOf: wall))
        tap("Stationshuset")
        tap("Nyt rum")
        importLatest()
        let count = try musicRoomSuggestionCount()
        tap("Gennemgå rum")
        tap("part-F-001")
        menu("Slet del")
        confirm("Slet del")
        let progress = app.staticTexts["room-documentation-progress"]
        XCTAssertTrue(progress.wait(for: \.label, toEqual: "0 af \(count - 1) fundne dele dokumenteret", timeout: 5))
        XCTAssertFalse(app.buttons["part-F-001"].exists)
        app.buttons.containing(.staticText, identifier: "Rumfotos").firstMatch.tap()
        app.buttons.containing(.staticText, identifier: "\(count - 1) fund").firstMatch.tap()
        tap("Slet foto")
        confirm("Annuller")
        tap("Luk")
        tap("Luk")
        tap("part-F-003")
        menu("Afvis forslag · F-003")
        // The rejected row follows every remaining suggestion, so a busy photo can put it below the fold.
        let deleteRejected = "Slet observation · F-003"
        if !app.buttons[deleteRejected].isHittable { app.swipeUp() }
        tap(deleteRejected)
        confirm("Slet observation")
        XCTAssertFalse(app.buttons["undo-reject-F-003"].exists)
        if !app.buttons["part-F-002"].isHittable { app.swipeDown() }
        tap("part-F-002")
        tap("Åbn vægfoto")
        tap("Slet foto")
        captureComparison("Slet vægfoto fra en bygningsdel")
        confirm("Slet foto")
        XCTAssertTrue(app.staticTexts["Ingen dele registreret"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons.containing(.staticText, identifier: "Rumfotos").firstMatch.exists)
        app.terminate()
        app.launchArguments.removeAll { $0 == "-reset-demo" }
        app.launch()
        tap("Stationshuset")
        app.buttons.containing(.staticText, identifier: "Rum 1").firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Ingen dele registreret"].exists)
        XCTAssertTrue(app.buttons["Tilføj del"].exists)
    }

    @MainActor func testNavigateOriginalByPositionRejectUndoAndAddPart() throws {
        launchDeletionTest()
        let wall = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "music-room", withExtension: "jpg"))
        let bytes = try Data(contentsOf: wall)
        let size = try XCTUnwrap(UIImage(data: bytes)?.size)
        try addTestPhoto(bytes)
        tap("Opret projekt")
        app.textFields["Projektnavn"].typeText("Musikhuset")
        tap("Gem")
        tap("Nyt rum")
        importLatest()
        let count = try musicRoomSuggestionCount()
        captureComparison("01 · Registrering med to radiatorer")

        let viewer = app.descendants(matching: .any)["photo-original"].firstMatch
        func point(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
            XCTAssertTrue(viewer.waitForExistence(timeout: 5), app.debugDescription)
            let frame = viewer.frame
            let scale = min(frame.width / size.width, frame.height / size.height)
            return viewer.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                .withOffset(CGVector(dx: (x - 0.5) * size.width * scale, dy: (y - 0.5) * size.height * scale))
        }
        func radiator() -> String {
            let title = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Radiator · F-")).firstMatch
            XCTAssertTrue(title.waitForExistence(timeout: 5), app.debugDescription)
            return String(title.label.dropFirst("Radiator · ".count))
        }
        tap("Åbn seneste gemte vægfoto")
        XCTAssertTrue(app.buttons["Skjul markeringer"].waitForExistence(timeout: 5))
        captureComparison("02 · Trykbare dele i musiklokalet")
        tap("Skjul markeringer")
        XCTAssertTrue(app.buttons["Vis markeringer"].waitForExistence(timeout: 5))
        captureComparison("03 · Original uden markeringer")
        tap("Vis markeringer")
        point(0.36, 0.62).doubleTap()
        XCTAssertFalse(app.buttons["Åbn delkort"].exists)
        captureComparison("04 · Zoom på radiatoren ved døren")
        // The left radiator now fills the centre, where the bare wall was before zooming.
        point(0.5, 0.5).tap()
        let left = radiator()
        captureComparison("05 · Valgt radiator ved døren")
        tap("Åbn delkort")
        XCTAssertTrue(app.staticTexts[left].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Radiator"].exists)
        tap("Åbn vægfoto")
        XCTAssertTrue(app.buttons["Find flere dele"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["photo-parts"].exists)
        tap("Luk")
        tap("back")

        tap("Åbn seneste gemte vægfoto")
        point(0.78, 0.62).tap()
        let right = radiator()
        XCTAssertNotEqual(left, right)
        tap("Afvis forslag · " + right)
        XCTAssertTrue(app.buttons["Åbn delkort"].wait(for: \.exists, toEqual: false, timeout: 5))
        XCTAssertTrue(app.buttons["photo-parts"].label.contains("(\(count - 1))"))
        captureComparison("06 · Kun radiatoren ved døren er stadig markeret")
        tap("Luk")
        let summary = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Billedforslag")).firstMatch
        XCTAssertTrue(summary.waitForExistence(timeout: 5))
        XCTAssertTrue(summary.label.contains("Radiator"))
        XCTAssertFalse(summary.label.contains("Radiator (2)"))
        tap("Gennemgå rum")
        let undo = "undo-reject-" + right
        for _ in 0..<4 where !app.buttons[undo].isHittable { app.swipeUp() }
        tap(undo)
        let gallery = app.buttons.containing(.staticText, identifier: "Rumfotos").firstMatch
        for _ in 0..<4 where !gallery.isHittable { app.swipeDown() }
        gallery.tap()
        app.buttons.containing(.staticText, identifier: "\(count) fund").firstMatch.tap()
        point(0.78, 0.62).tap()
        XCTAssertEqual(radiator(), right)
        tap("Åbn delkort")
        XCTAssertTrue(app.staticTexts[right].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Radiator"].exists)
        captureComparison("07 · Gendannet delkort fra Rumfotos")
        tap("back")
        tap("Fortsæt registrering i rummet")
        tap("Åbn seneste gemte vægfoto")
        tap("Tilføj del på foto")
        app.textFields["Navn"].tap()
        app.textFields["Navn"].typeText("Nodestativ")
        tap("Gem")
        tap("photo-parts")
        captureComparison("08 · Alle dele på samme foto inklusive nodestativet")
        tap("Nodestativ · M-001")
        XCTAssertTrue(app.staticTexts["Nodestativ"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Åbn vægfoto"].exists)
        captureComparison("09 · Ny manuel del med originalen bevaret")
    }

    @MainActor func testCorrectedTypeTitlesPhotoPartAndProjectResultWithoutEditingTheSourceName() throws {
        launchDeletionTest()
        let wall = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "music-room", withExtension: "jpg"))
        try addTestPhoto(Data(contentsOf: wall))
        tap("Stationshuset")
        tap("Nyt rum")
        importLatest()
        _ = try musicRoomSuggestionCount()
        tap("back")
        tap("Søg i dele")
        let query = app.textFields["Søg i dele"]
        query.tap()
        query.typeText("radiator\n")
        let radiator = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'part-F-' AND label BEGINSWITH 'Radiator'")).firstMatch
        XCTAssertTrue(radiator.waitForExistence(timeout: 5))
        let id = radiator.identifier
        radiator.tap()
        tap("Ret")
        let type = app.textFields["Type"]
        type.doubleTap()
        type.typeText("Søjleradiator")
        tap("Gem")
        XCTAssertTrue(app.staticTexts["Søjleradiator"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Radiator"].exists)
        captureComparison("Rettet type på delkortet")
        tap("Ret")
        XCTAssertEqual(app.textFields["Navn"].value as? String, "Radiator")
        tap("Annuller")
        tap("back")
        let result = app.buttons[id]
        XCTAssertTrue(result.waitForExistence(timeout: 5))
        XCTAssertTrue(result.label.hasPrefix("Søjleradiator"), result.label)
        captureComparison("Rettet type i projektets søgeresultat")
    }

    @MainActor func testNewPhotoRoomShowsOnlyFindsFromLatestOriginal() throws {
        continueAfterFailure = false
        app.launchArguments = ["-ui-testing", "-reset-demo", "-AppleLanguages", "(da)", "-AppleLocale", "da_DK"]
        app.launch()
        let wall = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "music-room", withExtension: "jpg"))
        try addTestPhoto(Data(contentsOf: wall))
        tap("Opret projekt")
        app.textFields["Projektnavn"].typeText("Vestby Skole")
        tap("Gem")
        tap("Nyt rum")
        XCTAssertTrue(app.buttons["Rum 1"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Vælg billedfil"].exists)
        XCTAssertTrue(app.buttons["Tilføj del"].exists)
        XCTAssertFalse(app.buttons["Tag foto"].exists)
        XCTAssertFalse(app.buttons["Afslut scanning"].exists)
        importLatest()
        let finds = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@ AND label CONTAINS %@ AND label CONTAINS %@",
                                                         "Billedforslag · Dør", "Radiator (2)", "Stol")).firstMatch
        XCTAssertTrue(finds.waitForExistence(timeout: 20), app.debugDescription)
        let count = try musicRoomSuggestionCount()
        XCTAssertTrue(app.staticTexts["Rumfotos (1)"].exists)
        XCTAssertTrue(app.staticTexts["0 af \(count) dokumenteret"].exists)
        captureComparison("Seneste rumfoto · musiklokalet")
        tap("Åbn seneste gemte vægfoto")
        XCTAssertTrue(app.staticTexts["Vægfoto · Foto 1 i Rum 1"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Find flere dele"].isHittable)
        captureComparison("Direkte fra registrering til vægfoto")
        tap("Luk")
        tap("back")
        let room = app.buttons.containing(.staticText, identifier: "Rum 1").firstMatch
        XCTAssertTrue(room.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertTrue(room.label.contains("0 af \(count) dokumenteret"))
        captureComparison("Projekt med eget rumfoto")
        tap("back")
        XCTAssertTrue(app.buttons["resume-room"].wait(for: \.isHittable, toEqual: true, timeout: 5))
        captureComparison("Fortsæt med eget rumfoto")
        tap("resume-room")
        XCTAssertTrue(finds.waitForExistence(timeout: 5))

        let size = CGSize(width: 350, height: 240)
        let blank = UIGraphicsImageRenderer(size: size).pngData { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
        try addTestPhoto(blank)
        importLatest()
        XCTAssertTrue(app.staticTexts["Ingen fund på seneste vægfoto"].waitForExistence(timeout: 20))
        XCTAssertFalse(finds.exists)
        XCTAssertTrue(app.staticTexts["Rumfotos (2)"].exists)
        XCTAssertTrue(app.staticTexts["\(count) registreringer"].exists)
        tap("Åbn seneste gemte vægfoto")
        XCTAssertTrue(app.staticTexts["Vægfoto · Foto 2 i Rum 1"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Find flere dele"].wait(for: \.isHittable, toEqual: true, timeout: 5))
        captureComparison("Seneste vægfoto uden fund")
        tap("Luk")
        tap("back")
        XCTAssertTrue(app.buttons.containing(.staticText, identifier: "Rum 1").firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons.containing(.staticText, identifier: "Rum 2").firstMatch.exists)
    }

    @MainActor func testRevisitSameRoomCompareTwoRegistrationsAndUndo() throws {
        continueAfterFailure = false
        app.launchArguments = ["-ui-testing", "-reset-demo", "-AppleLanguages", "(da)", "-AppleLocale", "da_DK"]
        app.launch()
        tap("Stationshuset")
        tap("Nyt rum")

        func register(_ name: String, on photoNumber: Int, shade: UIColor) throws {
            let size = CGSize(width: 350, height: 240)
            let bytes = UIGraphicsImageRenderer(size: size).pngData { context in
                shade.setFill()
                context.fill(CGRect(origin: .zero, size: size))
            }
            try addTestPhoto(bytes)
            importLatest()
            XCTAssertTrue(app.staticTexts["Ingen fund på seneste vægfoto"].waitForExistence(timeout: 20))
            tap("Tilføj del")
            let field = app.textFields["Navn"]
            field.tap()
            field.typeText(name)
            let position = app.textFields["Placering"]
            position.tap()
            position.typeText(photoNumber == 1 ? "Ved døren" : "Til venstre for døren")
            XCTAssertFalse(app.buttons["Vægfoto 2"].exists)
            tap("Vægfoto \(photoNumber)")
            XCTAssertTrue(app.buttons["Vægfoto \(photoNumber)"].isSelected)
            tap("Gem")
        }

        try register("Ventil ved døren", on: 1, shade: .white)
        tap("Gennemgå rum")
        tap("part-M-001")
        menu("Tag nærfoto")
        importLatest()
        tap("Brug foto")
        tap("back")
        tap("back")
        let room = app.buttons.containing(.staticText, identifier: "Rum 1").firstMatch
        XCTAssertTrue(room.waitForExistence(timeout: 5))
        room.tap()
        tap("Fortsæt registrering i rummet")
        XCTAssertTrue(app.buttons["Rum 1"].exists)
        XCTAssertTrue(app.staticTexts["1 registrering"].exists)
        try register("Ventil ved genbesøg", on: 3, shade: .lightGray)
        tap("Gennemgå rum")
        XCTAssertFalse(app.buttons.containing(.staticText, identifier: "Mulig dublet").firstMatch.exists)

        func compare() {
            tap("Sammenlign to dele")
            tap("part-M-002")
            tap("part-M-001")
            XCTAssertTrue(app.staticTexts["Samme bygningsdel?"].exists)
            XCTAssertTrue(app.staticTexts["M-001"].exists)
            XCTAssertTrue(app.staticTexts["M-002"].exists)
            XCTAssertTrue(app.staticTexts["Ved døren"].exists)
            XCTAssertTrue(app.staticTexts["Til venstre for døren"].exists)
        }

        compare()
        captureComparison("Genbesøg · to manuelle registreringer")
        XCTAssertEqual(app.staticTexts.matching(identifier: "Ikke målt").count, 2)
        tap("Forstør foto · M-002")
        XCTAssertTrue(app.staticTexts["Rum 1 · M-002"].waitForExistence(timeout: 5))
        tap("Luk")
        tap("back")
        XCTAssertTrue(app.buttons["part-M-001"].exists)
        XCTAssertTrue(app.buttons["part-M-002"].exists)
        XCTAssertFalse(app.buttons["undo-duplicate"].exists)
        compare()
        tap("Samme")
        XCTAssertFalse(app.buttons["part-M-002"].exists)
        tap("part-M-001")
        XCTAssertTrue(app.staticTexts["Observationer (2)"].exists)
        for id in ["M-001", "M-002"] {
            let photo = app.buttons["Åbn foto · " + id]
            if !photo.isHittable { app.swipeUp() }
            tap("Åbn foto · " + id)
            tap("Luk")
        }
        tap("back")
        tap("undo-duplicate")
        XCTAssertTrue(app.buttons["part-M-001"].exists)
        XCTAssertTrue(app.buttons["part-M-002"].exists)
        XCTAssertFalse(app.buttons["undo-duplicate"].exists)
        compare()
        tap("Ved ikke")
        let question = app.buttons.containing(.staticText, identifier: "Mulig dublet").firstMatch
        XCTAssertTrue(question.waitForExistence(timeout: 5))
        question.tap()
        tap("En anden")
        XCTAssertTrue(app.staticTexts["Registreret som to dele"].exists)
        XCTAssertFalse(question.exists)
        tap("more")
        tap("Fortsæt scanning")
        XCTAssertTrue(app.staticTexts["2 registreringer"].exists)
    }

    @MainActor func testExistingPartCanAttachWallPhotoAndRequestControlWidth() throws {
        launchDeletionTest()
        tap("Stationshuset")
        tap("Nyt rum")
        tap("Tilføj del")
        app.textFields["Navn"].tap()
        app.textFields["Navn"].typeText("Ventil ved døren")
        tap("Gem")
        tap("Gennemgå rum")
        tap("review-part-M-001")
        let status = app.staticTexts["part-documentation-status"]
        XCTAssertEqual(status.label, "Mangler foto")
        XCTAssertFalse(app.buttons["Åbn vægfoto"].exists)
        captureComparison("Delkort uden foto")
        tap("Åbn rumregistrering")

        let bytes = UIGraphicsImageRenderer(size: CGSize(width: 350, height: 240)).pngData { context in
            UIColor.lightGray.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 350, height: 240))
        }
        try addTestPhoto(bytes)
        importLatest()
        XCTAssertTrue(app.staticTexts["Ingen fund på seneste vægfoto"].waitForExistence(timeout: 20))
        tap("back")
        tap("Tilknyt vægfoto")
        tap("Vægfoto 1")
        XCTAssertTrue(app.buttons["Vægfoto 1"].isSelected)
        app.switches["Kræv kontrolmål"].tap()
        captureComparison("Ret del med vægfoto og krav om kontrolmål")
        tap("Gem")
        XCTAssertEqual(status.label, "Mangler kontrolmål")
        XCTAssertTrue(app.buttons["Angiv kontrolmål"].exists)
        tap("Ret")
        tap("Intet foto")
        tap("Gem")
        XCTAssertEqual(status.label, "Mangler foto og kontrolmål")
        XCTAssertTrue(app.buttons["Tilknyt vægfoto"].isHittable)
        XCTAssertTrue(app.buttons["Angiv kontrolmål"].isHittable)
        captureComparison("Delkort uden foto og kontrolmål")
        tap("Angiv kontrolmål")
        XCTAssertTrue(app.textFields["Bredde i cm"].isHittable)
        tap("Vægfoto 1")
        tap("Gem")
        XCTAssertEqual(status.label, "Mangler kontrolmål")
        tap("back")
        XCTAssertTrue(app.buttons["review-part-M-001"].label.contains("Mangler kontrolmål"))
        tap("review-part-M-001")
        tap("Angiv kontrolmål")
        XCTAssertTrue(app.textFields["Bredde i cm"].waitForExistence(timeout: 4))
    }

    @MainActor func testTwoDetectionsFromOnePhotoCannotBeMergedManually() throws {
        continueAfterFailure = false
        app.launchArguments = ["-ui-testing", "-reset-demo", "-AppleLanguages", "(da)", "-AppleLocale", "da_DK"]
        app.launch()
        let wall = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "music-room", withExtension: "jpg"))
        try addTestPhoto(Data(contentsOf: wall))
        tap("Stationshuset")
        tap("Nyt rum")
        importLatest()
        _ = try musicRoomSuggestionCount()
        tap("Gennemgå rum")
        tap("Sammenlign to dele")
        tap("part-F-001")
        tap("part-F-002")
        captureComparison("Sammenligning · to fund på samme foto")
        tap("Samme")
        XCTAssertTrue(app.alerts["Delene kan ikke samles"].waitForExistence(timeout: 5))
        tap("OK")
        tap("back")
        XCTAssertTrue(app.buttons["part-F-001"].exists)
        XCTAssertTrue(app.buttons["part-F-002"].exists)
        XCTAssertFalse(app.buttons["undo-duplicate"].exists)
    }

    @MainActor func testOriginalIsAvailableInAnEmptyRoomAfterNoFinds() throws {
        continueAfterFailure = false
        app.launchArguments = ["-ui-testing", "-reset-demo", "-AppleLanguages", "(da)", "-AppleLocale", "da_DK"]
        app.launch()
        let size = CGSize(width: 350, height: 240)
        let blank = UIGraphicsImageRenderer(size: size).pngData { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
        try addTestPhoto(blank)
        tap("Stationshuset")
        tap("Nyt rum")
        importLatest()
        XCTAssertTrue(app.staticTexts["Ingen fund på seneste vægfoto"].waitForExistence(timeout: 15))
        tap("Åbn seneste gemte vægfoto")
        XCTAssertTrue(app.buttons["Find flere dele"].wait(for: \.isHittable, toEqual: true, timeout: 5))
        tap("Luk")
        app.buttons.containing(.staticText, identifier: "Rumfotos (1)").firstMatch.tap()
        XCTAssertTrue(app.buttons.containing(.staticText, identifier: "Ingen fund").firstMatch.waitForExistence(timeout: 5))
        tap("Luk")
        tap("Gennemgå rum")
        XCTAssertTrue(app.staticTexts["Ingen dele registreret"].exists)
        app.buttons.containing(.staticText, identifier: "Rumfotos").firstMatch.tap()
        let original = app.buttons.containing(.staticText, identifier: "Ingen fund").firstMatch
        XCTAssertTrue(original.waitForExistence(timeout: 5))
        original.tap()
        XCTAssertTrue(app.buttons["Luk"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["photo-parts"].exists)
        tap("Tilføj del på foto")
        app.textFields["Navn"].tap()
        app.textFields["Navn"].typeText("Hylde")
        tap("Gem")
        XCTAssertTrue(app.buttons["photo-parts"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Skjul markeringer"].exists)
        captureComparison("Manuel del på vægfoto uden billedforslag")
        tap("Luk")
        tap("Luk")
        tap("Fortsæt registrering i rummet")
        XCTAssertTrue(app.staticTexts["Registreret på fotoet · Hylde"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Ingen fund på seneste vægfoto"].exists)
    }

    @MainActor func testSavedRoomPhotoOffersManualInventoryWithUnavailableLocalVision() throws {
        launchDeletionTest()
        let wall = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "music-room", withExtension: "jpg"))
        try addTestPhoto(Data(contentsOf: wall))
        tap("Stationshuset")
        tap("Nyt rum")
        importLatest()
        _ = try musicRoomSuggestionCount()
        tap("Gennemgå rum")
        tap("part-F-001")
        tap("Åbn vægfoto")
        tap("Find flere dele")
        if #unavailable(iOS 27) {
            XCTAssertTrue(app.staticTexts["Flere billedforslag kræver iOS 27 og Apple Intelligence."].waitForExistence(timeout: 5))
        }
        captureComparison("Fotogennemgang på simulator")
        tap("Tilføj del manuelt")
        let name = app.textFields["Navn"]
        name.tap()
        name.typeText("Nodestativ ved vinduet")
        tap("Gem")
        XCTAssertTrue(app.buttons["Tilføj del manuelt"].wait(for: \.isHittable, toEqual: true, timeout: 5))
        let closeReview = try XCTUnwrap(app.buttons.matching(identifier: "Luk").allElementsBoundByIndex.first(where: \.isHittable))
        closeReview.tap()
        tap("Luk")
        tap("back")
        for _ in 0..<3 where !app.buttons["part-M-001"].isHittable { app.swipeUp() }
        tap("part-M-001")
        XCTAssertTrue(app.staticTexts["Nodestativ ved vinduet"].exists)
        tap("Åbn vægfoto")
        XCTAssertTrue(app.buttons["Find flere dele"].exists)
    }

    @MainActor private func readNameplate() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let label = UIGraphicsImageRenderer(size: CGSize(width: 940, height: 255), format: format).pngData { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 940, height: 255))
            ("TYPE ZB 9137" as NSString).draw(at: CGPoint(x: 30, y: 56), withAttributes: [
                .font: UIFont.monospacedSystemFont(ofSize: 64, weight: .semibold), .foregroundColor: UIColor.black
            ])
        }
        try addTestPhoto(label)
        menu("Tag nærfoto")
        importLatest()
        tap("Brug foto")
        XCTAssertTrue(app.staticTexts["TYPE ZB 9137"].waitForExistence(timeout: 20), app.debugDescription)
    }

    @MainActor func testSecondaryPlateCorrectionSurvivesBothCancelledReplacementsAndRelaunch() throws {
        launchDeletionTest()
        openGroupedPart()
        if !app.buttons["Vis registrering"].isHittable { app.swipeUp() }
        tap("Vis registrering")
        try readNameplate()
        tap("back")
        let use = app.buttons["Brug tekstforslag"]
        for _ in 0..<3 where !use.isHittable { app.swipeUp() }
        tap("Brug tekstforslag")
        XCTAssertTrue(app.staticTexts["Bekræftet tekstforslag · R-015"].waitForExistence(timeout: 5))
        tap("Ret tekstforslag")
        let field = app.descendants(matching: .any)["plate-draft"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, "TYPE ZB 9137")
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        field.typeText(XCUIKeyboardKey.delete.rawValue + "8")
        captureComparison("01 · Ret ét ciffer ved nærfotoet på R-015")
        tap("Gem")
        confirm("Erstat svar")
        XCTAssertTrue(app.staticTexts["TYPE ZB 9138"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Angivet af registrant · R-015"].exists)
        XCTAssertFalse(app.staticTexts["Bekræftet tekstforslag · R-015"].exists)
        tap("Brug tekstforslag")
        XCTAssertTrue(app.alerts.buttons["Erstat svar"].waitForExistence(timeout: 5))
        captureComparison("02 · Tidligere svar og nyt forslag")
        confirm("Annuller")
        if !app.buttons["Vis registrering"].isHittable { app.swipeDown() }
        tap("Vis registrering")
        menu("Tag nærfoto")
        importLatest()
        tap("Kan ikke aflæses")
        confirm("Annuller")
        XCTAssertTrue(app.buttons["Brug foto"].exists)
        tap("back")
        XCTAssertTrue(app.staticTexts["TYPE ZB 9138"].waitForExistence(timeout: 5))

        app.terminate()
        app.launchArguments.removeAll { $0 == "-reset-demo" }
        app.launch()
        tap("Skovvang Skole")
        tap("Søg i dele")
        let query = app.textFields["Søg i dele"]
        query.tap()
        query.typeText("9137\n")
        XCTAssertTrue(app.staticTexts["Ingen dele fundet"].waitForExistence(timeout: 5))
        tap("Ryd søgning")
        query.typeText("9138\n")
        let result = app.buttons["part-R-014"]
        XCTAssertTrue(result.waitForExistence(timeout: 5))
        XCTAssertTrue(result.label.contains("Mærkeplade · R-015 · TYPE ZB 9138"), result.label)
        XCTAssertFalse(result.label.contains("Kilde-ID · R-015"), result.label)
        captureComparison("03 · Genfind R-014 på rettelsen fra R-015")
        result.tap()
        for _ in 0..<3 where !app.staticTexts["TYPE ZB 9138"].isHittable { app.swipeUp() }
        XCTAssertTrue(app.staticTexts["TYPE ZB 9137"].exists)
        XCTAssertTrue(app.staticTexts["Angivet af registrant · R-015"].exists)
        XCTAssertFalse(app.staticTexts["Angivet af registrant · R-014"].exists)
        captureComparison("04 · Tekstforslag og rettet svar efter genstart")
    }

    @MainActor func testImportFindsObjectsReadsIndependentLabelAndReopensOriginals() throws {
        launchDeletionTest()
        let wall = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "music-room", withExtension: "jpg"))
        try addTestPhoto(Data(contentsOf: wall))
        tap("Stationshuset")
        tap("Nyt rum")
        importLatest()
        let count = try musicRoomSuggestionCount()
        tap("Gennemgå rum")
        tap("part-F-001")
        tap("Åbn vægfoto")
        tap("Luk")
        try readNameplate()
        app.swipeUp()
        tap("Brug tekstforslag")
        app.terminate()
        app.launchArguments.removeAll { $0 == "-reset-demo" }
        app.launch()
        tap("Stationshuset")
        tap("Søg i dele")
        let query = app.textFields["Søg i dele"]
        query.tap()
        query.typeText("9137\n")
        XCTAssertTrue(app.buttons["part-F-001"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["part-F-001"].label.contains("TYPE ZB 9137"))
        tap("back")
        let room = app.buttons.containing(.staticText, identifier: "Rum 1").firstMatch
        XCTAssertTrue(room.waitForExistence(timeout: 5))
        room.tap()
        tap("Fortsæt registrering i rummet")
        XCTAssertTrue(app.staticTexts["Rumfotos (2)"].exists)
        XCTAssertTrue(app.staticTexts["Seneste foto · Mærkeplade"].exists)
        tap("Åbn seneste gemte vægfoto")
        XCTAssertTrue(app.staticTexts["Vægfoto · Foto 1 i Rum 1"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Find flere dele"].wait(for: \.isHittable, toEqual: true, timeout: 5))
        tap("Luk")
        tap("Gennemgå rum")
        tap("part-F-001")
        app.swipeUp()
        XCTAssertGreaterThanOrEqual(app.staticTexts.matching(identifier: "TYPE ZB 9137").count, 2)
        app.buttons.containing(.staticText, identifier: "Nærfoto").firstMatch.tap()
        XCTAssertTrue(app.buttons["Luk"].waitForExistence(timeout: 5))
        tap("Slet foto")
        confirm("Slet foto")
        XCTAssertTrue(app.buttons["Ret"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["TYPE ZB 9137"].exists)
        tap("back")
        tap("Fortsæt registrering i rummet")
        XCTAssertTrue(app.staticTexts["Rumfotos (1)"].exists)
        app.buttons.containing(.staticText, identifier: "Rumfotos (1)").firstMatch.tap()
        let wallPhoto = app.buttons.containing(.staticText, identifier: "\(count) fund").firstMatch
        XCTAssertTrue(wallPhoto.waitForExistence(timeout: 5))
        wallPhoto.tap()
        tap("Slet foto")
        confirm("Slet foto")
        XCTAssertTrue(app.staticTexts["Ingen rumfotos"].waitForExistence(timeout: 5))
        tap("Luk")
        XCTAssertTrue(app.staticTexts["Ingen dele registreret"].exists)
        XCTAssertFalse(app.staticTexts["Rumfotos (1)"].exists)
    }
}
#endif
