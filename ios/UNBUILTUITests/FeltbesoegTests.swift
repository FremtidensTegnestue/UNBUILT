import XCTest
import UIKit

final class FeltbesoegTests: XCTestCase {
    let app = XCUIApplication()

    override func setUpWithError() throws {
        continueAfterFailure = false
        app.launchEnvironment["UNBUILT_TEST_LIVE_PREFERENCES_SUITE"] = "unbuilt.ui-tests." + UUID().uuidString
        app.launchArguments = ["-ui-testing", "-reset-demo", "-AppleLanguages", "(da)", "-AppleLocale", "da_DK"]
        app.launch()
    }

    private func tap(_ name: String, file: StaticString = #filePath, line: UInt = #line) {
        let button = app.buttons[name].firstMatch
        XCTAssertTrue(button.exists || button.waitForExistence(timeout: 4), "Mangler " + name, file: file, line: line)
        button.tap()
    }

    private func capture(_ name: String) {
        let image = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        image.name = name
        image.lifetime = .keepAlways
        add(image)
    }

    private func menu(_ item: String) { tap("more"); tap(item) }

    private func partMenu(_ item: String, for name: String, file: StaticString = #filePath, line: UInt = #line) {
        let title = app.staticTexts[name].firstMatch
        let more = app.buttons["more"].firstMatch
        XCTAssertTrue(title.wait(for: \.isHittable, toEqual: true, timeout: 4),
                      "Delkortet er ikke klar: " + name, file: file, line: line)
        XCTAssertTrue(more.wait(for: \.isHittable, toEqual: true, timeout: 4),
                      "Flere handlinger er ikke klar", file: file, line: line)
        more.tap()
        tap(item, file: file, line: line)
    }

    private func startRoomForRegistration() {
        #if targetEnvironment(simulator)
        tap("Nyt rum")
        #else
        if app.buttons["Scan med LiDAR"].exists {
            tap("Scan med LiDAR")
        } else {
            tap(app.buttons["Uden kamera"].exists ? "Uden kamera" : "Nyt rum")
        }
        let cameraPermission = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts
            .containing(.staticText, identifier: "Fotografér rum og mærkeplader til den lokale feltbog.")
        let allowCamera = cameraPermission.buttons.matching(NSPredicate(format: "label IN %@", ["Tillad", "Allow", "OK"])).firstMatch
        if allowCamera.waitForExistence(timeout: 2) { allowCamera.tap() }
        let finish = app.buttons["Afslut scanning"].firstMatch
        let back = app.buttons["Tilbage til rummet"].firstMatch
        let room = app.buttons["Tilføj del"].firstMatch
        if finish.waitForExistence(timeout: 3) { finish.tap() }
        let resolved = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            room.isHittable || back.isHittable
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [resolved], timeout: 24), .completed)
        if !room.isHittable, back.isHittable { back.tap() }
        XCTAssertTrue(room.wait(for: \.isHittable, toEqual: true, timeout: 5))
        #endif
    }

    private func openReview() {
        tap("Skovvang Skole")
        app.buttons.containing(.staticText, identifier: "Musiklokale").firstMatch.tap()
        tap("Gennemgå rum")
    }

    private func shareZIPAndClose(named name: String, screenshot: String? = nil,
                                  file: StaticString = #filePath, line: UInt = #line) {
        tap("Klargør ZIP", file: file, line: line)
        tap("Del fil", file: file, line: line)
        let activityList = app.otherElements["ActivityListView"]
        // The native sheet can move its Close button as the file preview loads.
        let preview = app.otherElements["LP.CaptionBar.TopCaption"].firstMatch
        XCTAssertTrue(preview.wait(for: \.label, toEqual: name, timeout: 8),
                      "Mangler ZIP-forhåndsvisning for " + name, file: file, line: line)
        let close = activityList.buttons.matching(NSPredicate(format: "identifier == 'header.closeButton' OR label ==[c] 'Luk' OR label ==[c] 'Close'")).firstMatch
        XCTAssertTrue(close.wait(for: \.isHittable, toEqual: true, timeout: 5),
                      "Luk-knappen i iOS' delingsark kan ikke trykkes", file: file, line: line)
        if let screenshot { capture(screenshot) }
        close.tap()
        XCTAssertTrue(activityList.wait(for: \.exists, toEqual: false, timeout: 5),
                      "iOS' delingsark blev ikke lukket", file: file, line: line)
    }

    func testSamletDelViserBeggeObservationerOgKanOpdeles() {
        openReview()
        tap("review-duplicate-R-014-R-015")
        tap("Samme")
        tap("part-R-014")
        XCTAssertTrue(app.staticTexts["Observationer (2)"].exists)
        tap("Åbn foto · R-015")
        XCTAssertTrue(app.buttons["Luk"].waitForExistence(timeout: 3))
        tap("Luk")
        tap("Vis registrering")
        XCTAssertTrue(app.staticTexts["Ingen synlig skade"].exists)
        tap("back")
        tap("Registrér som en anden del")
        tap("back")
        XCTAssertTrue(app.buttons["part-R-014"].exists)
        XCTAssertTrue(app.buttons["part-R-015"].exists)
        tap("undo-duplicate")
        XCTAssertFalse(app.buttons["part-R-015"].exists)
    }

    func testModstridendeKontrolmaalKanRettesPaaDenValgteObservation() {
        openReview()
        tap("review-duplicate-R-014-R-015")
        tap("Samme")
        let conflict = app.buttons["review-part-R-014"]
        XCTAssertTrue(conflict.wait(for: \.isHittable, toEqual: true, timeout: 4))
        XCTAssertTrue(conflict.label.contains("Modstridende kontrolmål"))
        XCTAssertLessThan(conflict.frame.maxY, app.buttons["part-R-014"].frame.minY)
        conflict.tap()
        let status = app.staticTexts["part-documentation-status"]
        XCTAssertEqual(status.label, "Modstridende kontrolmål")
        XCTAssertFalse(app.buttons["Markér dokumenteret"].exists)
        XCTAssertTrue(app.staticTexts["Eksempelfoto · R-014"].isHittable)
        XCTAssertTrue(app.staticTexts["R-014 · 81 cm · Målt med målebånd"].isHittable)
        XCTAssertTrue(app.staticTexts["R-015 · 120 cm · Målt med målebånd"].isHittable)
        XCTAssertLessThan(app.buttons["Ret kontrolmål"].frame.maxY, app.staticTexts["Observationer (2)"].frame.minY)
        capture("Delkort med modstridende mål")
        tap("Ret kontrolmål")
        XCTAssertTrue(app.buttons["R-015 · 120 cm · Målt med målebånd"].waitForExistence(timeout: 4))
        capture("Kontrolmål fra begge observationer")
        tap("R-014 · 81 cm · Målt med målebånd")
        let width = app.textFields["Bredde i cm"]
        XCTAssertTrue(width.wait(for: \.isHittable, toEqual: true, timeout: 4))
        XCTAssertEqual(width.value as? String, "81")
        XCTAssertEqual(app.textFields["Navn"].value as? String, "Radiator ved døren")
        tap("width-method")
        tap("Anslået af registrant")
        tap("Gem")
        XCTAssertTrue(status.wait(for: \.label, toEqual: "Mangler nærfoto", timeout: 4))
        let row = app.buttons.containing(.staticText, identifier: "Bredde").firstMatch
        XCTAssertTrue(row.label.contains("120 cm"), row.label)
        XCTAssertTrue(row.label.contains("Målt med målebånd · R-015"), row.label)
        row.tap()
        XCTAssertTrue(width.wait(for: \.isHittable, toEqual: true, timeout: 4))
        XCTAssertEqual(width.value as? String, "120")
        XCTAssertEqual(app.textFields["Navn"].value as? String, "Radiator under vinduet")
        tap("width-method")
        tap("Målt med laser")
        tap("Gem")
        XCTAssertTrue(app.staticTexts["Målt med laser · R-015"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.staticTexts["81 cm · Anslået af registrant"].exists)
        capture("Kontrolmål fra den anden observation")
    }

    func testVaelgSynligOverfladeFraEtFotoudsnit() {
        openReview()
        tap("part-R-014")
        tap("examine-surface")
        XCTAssertTrue(app.staticTexts["Valgt udsnit"].waitForExistence(timeout: 4))
        tap("Analysér udsnit")
        let proposals = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'surface-option-'"))
        XCTAssertTrue(proposals.firstMatch.waitForExistence(timeout: 30))
        XCTAssertFalse(app.buttons["Gem angivelse"].isEnabled)
        #if targetEnvironment(simulator)
        XCTAssertEqual(proposals.count, 1)
        #endif
        capture("Overflade – billedforslag til radiator")
        tap("Luk")
        XCTAssertTrue(app.staticTexts["Den synlige overflade afventer registrantens vurdering."].waitForExistence(timeout: 4))
        tap("examine-surface")
        XCTAssertTrue(proposals.firstMatch.waitForExistence(timeout: 4))
        if app.buttons["Flere forslag og detaljer"].exists { tap("Flere forslag og detaljer") }
        let count = proposals.count
        let alternative = app.buttons[proposals.element(boundBy: count - 1).identifier]
        XCTAssertTrue(alternative.wait(for: \.isHittable, toEqual: true, timeout: 4))
        let name = String(alternative.label.dropFirst("Bekræft ".count))
        #if targetEnvironment(simulator)
        // DMS46 uses CPU on the simulator. Tiny classes can vary on a phone.
        XCTAssertEqual(count, 3)
        XCTAssertEqual(alternative.label, "Bekræft metal")
        #endif
        capture("Overflade – små billedandele og model")
        alternative.tap()
        let choice = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH[c] %@", "Bekræftet forslag · " + name)).firstMatch
        XCTAssertTrue(choice.waitForExistence(timeout: 4))
        XCTAssertEqual(choice.label.contains("Andre billedforslag"), count > 1)
        app.swipeUp()
        capture("Overflade – ét bekræftet forslag")
        tap("examine-surface")
        let field = app.textFields["Synligt materiale"]
        XCTAssertTrue(field.waitForExistence(timeout: 4))
        XCTAssertEqual((field.value as? String)?.lowercased(), name)
        XCTAssertEqual(alternative.label, "Bekræftet " + name)
        XCTAssertFalse(alternative.isEnabled)
        field.tap()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: name.count))
        XCTAssertFalse(app.buttons["Gem angivelse"].isEnabled)
        field.typeText("Lakeret metal")
        tap("Gem angivelse")
        XCTAssertTrue(app.staticTexts["Registranten har angivet den synlige overflade som Lakeret metal."].waitForExistence(timeout: 4))
        XCTAssertFalse(choice.exists)
        tap("examine-surface")
        tap("Angiv som ukendt")
        XCTAssertTrue(app.staticTexts["Registranten har angivet overfladen som ukendt."].waitForExistence(timeout: 4))
    }

    func testRetNoteBevarerTypeOgKontrolmaal() {
        openReview()
        tap("part-R-014")
        partMenu("Ret note", for: "Radiator ved døren")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 4))
        app.typeText("Kontrollér beslag")
        tap("Gem")
        tap("back")
        tap("part-R-014")
        for label in ["Kontrollér beslag", "Panelradiator", "Bekræftet af registrant", "81 cm",
                      "Målt med målebånd", "Lille bule", "Eksempelfoto"] {
            XCTAssertTrue(app.staticTexts[label].exists, label)
        }
        XCTAssertEqual(app.staticTexts["part-documentation-status"].label, "Mangler nærfoto")
    }

    func testVisAlleManglerOgAabnFotoregistrering() {
        tap("Skovvang Skole")
        app.buttons.containing(.staticText, identifier: "Sløjd").firstMatch.tap()
        XCTAssertTrue(app.buttons["review-part-D-001"].label.contains("Mangler foto"))
        XCTAssertFalse(app.buttons["review-part-D-004"].exists)
        tap("Vis alle 4")
        tap("review-part-D-004")
        XCTAssertEqual(app.staticTexts["part-documentation-status"].label, "Mangler foto")
        tap("Åbn rumregistrering")
        XCTAssertTrue(app.buttons["Vælg foto"].isHittable)
    }

    func testManglerNaerfotoSelvEfterSkrevetPladesvar() {
        openReview()
        tap("part-R-014")
        tap("Ret")
        let field = app.textFields["Mærkeplade"]
        field.tap()
        field.typeText("Type ZB")
        tap("Gem")
        tap("back")
        let plate = app.buttons["review-plate-R-014"]
        XCTAssertTrue(plate.label.contains("Mangler nærfoto af mærkepladen"))
        plate.tap()
        XCTAssertTrue(app.staticTexts["Mærkeplade · R-014"].waitForExistence(timeout: 4))
    }

    func testDokumentationMarkeresForEnDelOgGenfindesEfterGenstart() {
        openReview()
        let progress = app.staticTexts["room-documentation-progress"]
        XCTAssertEqual(progress.label, "0 af 2 fundne dele dokumenteret")
        XCTAssertTrue(app.buttons["part-R-014"].label.contains("Mangler nærfoto"))
        tap("part-R-015")
        let status = app.staticTexts["part-documentation-status"]
        XCTAssertEqual(status.label, "Klar til at markere")
        XCTAssertTrue(app.staticTexts["Eksempelfoto"].exists)
        tap("Markér dokumenteret")
        XCTAssertTrue(status.wait(for: \.label, toEqual: "Dokumenteret", timeout: 4))
        tap("back")
        XCTAssertEqual(progress.label, "1 af 2 fundne dele dokumenteret")
        XCTAssertTrue(app.buttons["part-R-014"].label.contains("Mangler nærfoto"))
        capture("Rumgennemgang · 1 af 2 dokumenteret")

        app.terminate()
        app.launchArguments.removeAll { $0 == "-reset-demo" }
        app.launch()
        tap("Skovvang Skole")
        app.buttons.containing(.staticText, identifier: "Musiklokale").firstMatch.tap()
        XCTAssertTrue(progress.wait(for: \.label, toEqual: "1 af 2 fundne dele dokumenteret", timeout: 4))
        tap("part-R-015")
        tap("Fjern markering")
        XCTAssertEqual(status.label, "Klar til at markere")
        tap("back")
        XCTAssertEqual(progress.label, "0 af 2 fundne dele dokumenteret")

        tap("part-R-014")
        XCTAssertEqual(status.label, "Mangler nærfoto")
        tap("Tag nærfoto")
        XCTAssertTrue(app.staticTexts["Mærkeplade · R-014"].exists)
        tap("Kan ikke aflæses")
        XCTAssertTrue(status.wait(for: \.label, toEqual: "Klar til at markere", timeout: 4))
    }

    func testStartsideOgRetur() {
        XCTAssertTrue(app.staticTexts["UNBUILT"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.staticTexts["by Fremtidens Tegnestue"].exists)
        XCTAssertTrue(app.staticTexts["Projekter"].exists)
        XCTAssertTrue(app.staticTexts["Eksempler"].exists)
        XCTAssertTrue(app.buttons["Opret projekt"].isHittable)
        XCTAssertFalse(app.buttons["Åbn projekter"].exists)
        XCTAssertFalse(app.buttons["resume-room"].exists)
        capture("00-startside")
        tap("Skovvang Skole")
        XCTAssertTrue(app.staticTexts["Eksempelprojekt"].exists)
        tap("Gennemgå rum")
        XCTAssertTrue(app.buttons["Musiklokale"].isHittable)
        XCTAssertTrue(app.buttons["part-R-014"].exists)
        XCTAssertTrue(app.buttons["part-R-015"].exists)
        tap("back")
        XCTAssertTrue(app.buttons["Nyt rum"].isHittable)
        tap("back")
        XCTAssertTrue(app.buttons["Opret projekt"].isHittable)
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(app.buttons["Skovvang Skole"].wait(for: \.isHittable, toEqual: true, timeout: 5))
    }

    func testProjektOgRumMedStorSkrift() {
        tap("Skovvang Skole")
        app.buttons.containing(.staticText, identifier: "Musiklokale").firstMatch.tap()
        tap("Musiklokale")
        let roomName = "Musiklokale mod skolegården"
        app.textFields["Rumnavn"].typeText(" mod skolegården")
        tap("Gem")
        let title = app.buttons[roomName]
        XCTAssertTrue(title.wait(for: \.isHittable, toEqual: true, timeout: 5))
        let originalHeight = title.frame.height

        app.terminate()
        app.launchArguments.removeAll { $0 == "-reset-demo" }
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", UIContentSizeCategory.accessibilityExtraLarge.rawValue]
        app.launch()
        tap("resume-room")
        XCTAssertTrue(title.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertGreaterThan(title.frame.height, originalHeight * 1.2, "Rumnavnet skal vises med større tekst")
        XCTAssertLessThanOrEqual(app.buttons["back"].frame.maxY, title.frame.minY)
        XCTAssertTrue(app.buttons["Vælg foto"].isHittable)
        XCTAssertTrue(app.buttons["Vælg billedfil"].isHittable)
        XCTAssertFalse(app.buttons["Vælg foto"].frame.intersects(app.buttons["Vælg billedfil"].frame))
        capture("03b-stor-skrift-rum")
        let review = app.buttons["Gennemgå rum"]
        for _ in 0..<4 where !review.isHittable { app.swipeUp() }
        XCTAssertTrue(review.isHittable)
        XCTAssertTrue(app.buttons["Tilføj del"].isHittable)
        XCTAssertLessThanOrEqual(review.frame.maxY, app.buttons["Vælg foto"].frame.minY)
        capture("03c-stor-skrift-handlinger")
        tap("Gennemgå rum")
        XCTAssertTrue(app.staticTexts["room-documentation-progress"].waitForExistence(timeout: 5))
        tap("review-duplicate-R-014-R-015")
        let first = app.staticTexts["81 cm"]
        let second = app.staticTexts["120 cm"]
        XCTAssertTrue(first.waitForExistence(timeout: 4))
        XCTAssertGreaterThan(second.frame.minY, first.frame.maxY)
        XCTAssertGreaterThan(app.buttons["Samme"].frame.minY, second.frame.maxY)
        capture("08b-stor-skrift-dublet")
        for _ in 0..<6 where !app.buttons["Samme"].isHittable { app.swipeUp() }
        XCTAssertTrue(app.buttons["Samme"].isHittable)
        tap("back")
        tap("back")
        XCTAssertTrue(app.buttons["Nyt rum"].wait(for: \.isHittable, toEqual: true, timeout: 5))
        capture("02b-stor-skrift-projekt")
    }

    func testFeltbesoegOgAflevering() {
        XCTAssertTrue(app.buttons["Skovvang Skole"].waitForExistence(timeout: 4))
        capture("01-projekter")
        tap("Skovvang Skole")
        XCTAssertTrue(app.buttons["Nyt rum"].isHittable)
        capture("02-projekt")
        app.buttons.containing(.staticText, identifier: "Musiklokale").firstMatch.tap()
        XCTAssertTrue(app.staticTexts["2 registreringer"].exists)
        XCTAssertTrue(app.staticTexts["0 af 2 dokumenteret"].exists)
        capture("03-scan-rum")
        tap("Gennemgå rum")
        let suggestion = app.buttons["review-duplicate-R-014-R-015"]
        XCTAssertTrue(suggestion.wait(for: \.isHittable, toEqual: true, timeout: 4))
        let partRow = app.buttons["part-R-014"]
        XCTAssertLessThan(suggestion.frame.maxY, partRow.frame.minY)
        XCTAssertLessThan(app.buttons["review-plate-R-014"].frame.maxY, partRow.frame.minY)
        XCTAssertTrue(partRow.label.contains("81 cm") && partRow.label.contains("Lille bule"))
        capture("04-rumgennemgang")
        tap("part-R-014")
        XCTAssertTrue(app.buttons["Åbn vægfoto"].wait(for: \.isHittable, toEqual: true, timeout: 4))
        for label in ["Radiator ved døren", "R-014", "Musiklokale · Vestvæg · Ved døren",
                      "81 cm", "Målt med målebånd", "Lille bule"] {
            XCTAssertTrue(app.staticTexts[label].isHittable, label)
        }
        XCTAssertEqual(app.staticTexts["part-documentation-status"].label, "Mangler nærfoto")
        XCTAssertTrue(app.buttons["Tag nærfoto"].isHittable)
        XCTAssertTrue(app.buttons["Ret"].isHittable)
        capture("05-bygningsdel")
        tap("Ret")
        XCTAssertTrue(app.buttons["Gem"].wait(for: \.isHittable, toEqual: true, timeout: 4))
        XCTAssertEqual(app.textFields["Navn"].value as? String, "Radiator ved døren")
        XCTAssertEqual(app.textFields["Bredde i cm"].value as? String, "81")
        capture("05b-ret-bygningsdel")
        tap("Annuller")
        tap("Åbn vægfoto")
        XCTAssertTrue(app.buttons["Luk"].waitForExistence(timeout: 3))
        capture("06-fotovisning")
        let unzoomed = app.screenshot().pngRepresentation
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).doubleTap()
        XCTAssertFalse(unzoomed == app.screenshot().pngRepresentation, "Dobbelttryk skal forstørre vægfotoet")
        tap("Luk")
        tap("back")
        let questions = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Kan mærkepladen aflæses?"))
        XCTAssertEqual(questions.count, 1)
        let question = questions.element(boundBy: 0)
        XCTAssertTrue(question.label.contains("Radiator ved døren"))
        XCTAssertTrue(question.label.contains("R-014"))
        question.tap()
        capture("07-naerfoto")
        XCTAssertTrue(app.staticTexts["Mærkeplade · R-014"].exists)
        XCTAssertTrue(app.buttons["Vælg foto"].exists)
        XCTAssertTrue(app.buttons["Vælg billedfil"].exists)
        tap("Kan ikke aflæses")
        tap("part-R-014")
        XCTAssertTrue(app.staticTexts["Kan ikke aflæses"].exists)
        tap("back")
        XCTAssertFalse(app.buttons["review-plate-R-014"].exists)
        suggestion.tap()
        XCTAssertTrue(app.staticTexts["Samme bygningsdel?"].waitForExistence(timeout: 4))
        for label in ["81 cm", "120 cm", "Vestvæg · Ved døren", "Nordvæg · Under vinduet",
                      "Lille bule", "Ingen synlig skade"] {
            XCTAssertTrue(app.staticTexts[label].isHittable, label)
            XCTAssertLessThan(app.staticTexts[label].frame.maxY, app.buttons["Samme"].frame.minY)
        }
        XCTAssertEqual(app.staticTexts.matching(identifier: "Målt med målebånd").count, 2)
        capture("08-mulig-dublet")
        tap("Forstør foto · R-015")
        XCTAssertTrue(app.staticTexts["Musiklokale · R-015"].waitForExistence(timeout: 4))
        let original = app.screenshot().pngRepresentation
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).doubleTap()
        XCTAssertNotEqual(original, app.screenshot().pngRepresentation)
        tap("Luk")
        tap("Samme")
        XCTAssertFalse(app.buttons["part-R-015"].exists)
        tap("undo-duplicate")
        XCTAssertTrue(app.buttons["part-R-015"].exists)
        menu("Ret fælles type")
        tap("select-R-014")
        app.textFields["Ny type"].tap()
        app.textFields["Ny type"].typeText("Lavtemperaturradiator\n")
        XCTAssertEqual(app.textFields["Ny type"].value as? String, "Lavtemperaturradiator")
        capture("09-faelles-type")
        tap("Gem type")
        tap("undo-type")
        tap("Del rumoversigt")
        let scope = app.staticTexts["delivery-scope"]
        XCTAssertTrue(scope.waitForExistence(timeout: 5))
        XCTAssertTrue(scope.label.contains("originalfotos og metadata") && scope.label.contains("afviste forslag"))
        XCTAssertTrue(app.staticTexts["Registreret af (valgfrit)"].isHittable)
        XCTAssertTrue(app.textFields["Registreret af (valgfrit)"].isHittable)
        capture("10-afleveringsark")
        shareZIPAndClose(named: "Musiklokale", screenshot: "11-ios-delingsark")
        let roomAction = app.buttons["Del rumoversigt"].firstMatch
        XCTAssertTrue(roomAction.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertFalse(app.buttons["Del fil"].exists)
        roomAction.tap()
        XCTAssertTrue(app.buttons["Klargør ZIP"].wait(for: \.isHittable, toEqual: true, timeout: 5))
    }

    func testDelProjektoversigtLukkerTilProjektet() {
        tap("Skovvang Skole")
        menu("Del projektoversigt")
        shareZIPAndClose(named: "Skovvang Skole")
        XCTAssertTrue(app.buttons["Nyt rum"].wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertFalse(app.buttons["Del fil"].exists)
        menu("Del projektoversigt")
        XCTAssertTrue(app.buttons["Klargør ZIP"].wait(for: \.isHittable, toEqual: true, timeout: 5))
    }

    func testAfgrænsetFællesTypeOgDubletsvar() {
        openReview()
        menu("Ret fælles type")
        XCTAssertTrue(app.staticTexts["0 dele valgt"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["select-R-014"].isSelected)
        XCTAssertFalse(app.buttons["select-R-015"].isSelected)
        XCTAssertFalse(app.buttons["Gem type"].isEnabled)
        tap("select-R-014")
        tap("select-R-015")
        XCTAssertTrue(app.staticTexts["2 dele valgt"].exists)
        tap("select-R-015")
        XCTAssertTrue(app.staticTexts["1 del valgt"].exists)
        XCTAssertFalse(app.buttons["Gem type"].isEnabled)
        app.textFields["Ny type"].tap()
        app.textFields["Ny type"].typeText("Søjleradiator\n")
        XCTAssertTrue(app.buttons["Gem type"].isEnabled)
        tap("Gem type")
        tap("part-R-014")
        XCTAssertTrue(app.staticTexts["Søjleradiator"].exists)
        XCTAssertTrue(app.staticTexts["Lille bule"].exists)
        tap("back")
        tap("part-R-015")
        XCTAssertTrue(app.staticTexts["Panelradiator"].exists)
        XCTAssertTrue(app.staticTexts["Ingen synlig skade"].exists)
        tap("back")
        tap("undo-type")
        tap("part-R-014")
        XCTAssertTrue(app.staticTexts["Panelradiator"].exists)
        tap("back")
        tap("review-duplicate-R-014-R-015")
        tap("Ved ikke")
        XCTAssertTrue(app.staticTexts["Dubletspørgsmålet står åbent"].exists)
        tap("Del rumoversigt")
        XCTAssertTrue(app.buttons["2 åbne spørgsmål"].exists)
        tap("close-delivery")
        tap("review-duplicate-R-014-R-015")
        tap("En anden")
        XCTAssertTrue(app.staticTexts["Registreret som to dele"].exists)
        XCTAssertTrue(app.buttons["part-R-014"].exists)
        XCTAssertTrue(app.buttons["part-R-015"].exists)
    }

    func testProjektOgNavngivningAfNytRum() {
        tap("Opret projekt")
        app.textFields["Projektnavn"].typeText("Prøvehus")
        tap("Gem")
        XCTAssertTrue(app.buttons["Nyt rum"].waitForExistence(timeout: 3))
        startRoomForRegistration()
        tap("Rum 1")
        let name = app.textFields["Rumnavn"]
        let renamed = "Rum 1 nord"
        XCTAssertTrue(name.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertEqual(name.value as? String, "Rum 1")
        name.typeText(" nord")
        XCTAssertEqual(name.value as? String, renamed)
        tap("Gem")
        XCTAssertTrue(name.wait(for: \.exists, toEqual: false, timeout: 5))
        XCTAssertTrue(app.buttons[renamed].wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertFalse(app.buttons["Registrér eksempel"].exists)
        for part in ["Radiator ved døren", "Håndvask"] {
            tap("Tilføj del")
            let field = app.textFields["Navn"]
            field.tap()
            field.typeText(part)
            tap("Gem")
        }
        tap("Gennemgå rum")
        let progress = app.staticTexts["room-documentation-progress"]
        XCTAssertTrue(progress.wait(for: \.label, toEqual: "0 af 2 fundne dele dokumenteret", timeout: 5))
        XCTAssertTrue(app.buttons["part-M-001"].label.contains("Radiator ved døren"))
        XCTAssertTrue(app.buttons["part-M-002"].label.contains("Håndvask"))
        tap("back")
        let room = app.buttons.containing(.staticText, identifier: renamed).firstMatch
        XCTAssertTrue(room.waitForExistence(timeout: 5))
        XCTAssertTrue(room.label.contains("Til gennemgang"))
        XCTAssertTrue(room.label.contains("0 af 2 dokumenteret"))
        menu("Del projektoversigt")
        XCTAssertTrue(app.buttons[renamed].exists)
        XCTAssertTrue(app.buttons["2 dele"].exists)
    }

    func testFortsaetISenestBesoegteRumEfterGenstart() {
        tap("Opret projekt")
        app.textFields["Projektnavn"].typeText("Nørregade 8")
        tap("Gem")
        startRoomForRegistration()
        tap("back")
        startRoomForRegistration()
        XCTAssertTrue(app.buttons["Rum 2"].isHittable)
        tap("back")
        let first = app.buttons.containing(.staticText, identifier: "Rum 1").firstMatch
        XCTAssertTrue(first.wait(for: \.isHittable, toEqual: true, timeout: 5))
        first.tap()
        tap("Rum 1")
        app.textFields["Rumnavn"].typeText(" øst")
        tap("Gem")
        XCTAssertTrue(app.buttons["Rum 1 øst"].wait(for: \.isHittable, toEqual: true, timeout: 5))
        tap("back")
        capture("Projekt med to igangværende rum")
        tap("back")
        app.terminate()
        app.launchArguments.removeAll { $0 == "-reset-demo" }
        app.launch()

        let resume = app.buttons["resume-room"]
        XCTAssertTrue(resume.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertTrue(resume.label.contains("Rum 1 øst"))
        XCTAssertTrue(resume.label.contains("Nørregade 8"))
        capture("Senest besøgt efter genstart")
        resume.tap()
        XCTAssertTrue(app.buttons["Rum 1 øst"].isHittable)
        XCTAssertTrue(app.buttons["Tilføj del"].isHittable)
        XCTAssertFalse(app.buttons["Afslut scanning"].exists)
        tap("back")
        XCTAssertTrue(app.buttons["Nørregade 8"].isHittable)
        XCTAssertTrue(app.buttons.containing(.staticText, identifier: "Rum 2").firstMatch.exists)
        tap("Gennemgå rum")
        XCTAssertTrue(app.buttons["Rum 1 øst"].exists)
        tap("back")
        tap("back")
        XCTAssertTrue(app.buttons["Opret projekt"].isHittable)
        XCTAssertFalse(resume.exists)
    }

    func testSoegningOgIndstillinger() {
        tap("Indstillinger")
        tap("Offlineklargøring")
        capture("12-offlineklargoering")
        XCTAssertTrue(app.staticTexts["Billedpakken er klar"].waitForExistence(timeout: 4))
        tap("Luk")
        tap("Indstillinger")
        tap("Om")
        capture("13-om")
        tap("Luk")
        tap("Opret projekt")
        let name = app.textFields["Projektnavn"]
        XCTAssertTrue(name.waitForExistence(timeout: 4))
        name.typeText("Skovvang Skole")
        capture("14-navn")
        tap("Annuller")
        XCTAssertEqual(app.buttons.matching(identifier: "Skovvang Skole").count, 1)
        tap("Skovvang Skole")
        tap("Søg i dele")
        let query = app.textFields["Søg i dele"]
        XCTAssertTrue(app.staticTexts["6 dele"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.buttons["part-R-014"].exists)
        XCTAssertTrue(app.buttons["part-R-015"].exists)
        XCTAssertFalse(app.buttons["Ryd søgning"].exists)
        capture("15-projektsoegning")
        query.tap()
        query.typeText("radiator ved døren\n")
        XCTAssertTrue(app.buttons["part-R-014"].label.contains("81 cm · Målt med målebånd"))
        XCTAssertFalse(app.buttons["part-R-015"].exists)
        capture("Radiator ved døren")
        tap("part-R-014")
        tap("back")
        tap("Ryd søgning")
        query.typeText("hvide døre over 80 cm\n")
        XCTAssertFalse(app.buttons["part-D-001"].exists)
        XCTAssertFalse(app.buttons["part-D-002"].exists)
        XCTAssertTrue(app.buttons["part-D-003"].exists)
        XCTAssertTrue(app.buttons["part-D-004"].exists)
        XCTAssertTrue(app.buttons["part-D-003"].label.contains("Hvid · Foreslået fra foto"))
        XCTAssertTrue(app.staticTexts["Ukendt eller ukontrolleret bredde"].exists)
        capture("Hvide døre over 80 cm")
    }

    func testProjektfiltreMedStorSkrift() {
        app.terminate()
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", UIContentSizeCategory.accessibilityExtraLarge.rawValue]
        app.launch()
        let project = app.buttons["Skovvang Skole"]
        for _ in 0..<4 where !project.exists || !project.isHittable { app.swipeUp() }
        tap("Skovvang Skole")
        tap("Søg i dele")
        XCTAssertTrue(app.buttons["Rum"].wait(for: \.isHittable, toEqual: true, timeout: 4))
        XCTAssertLessThanOrEqual(app.buttons["Rum"].frame.maxY, app.buttons["Type"].frame.minY)
        XCTAssertLessThanOrEqual(app.buttons["Type"].frame.maxY, app.buttons["Farve"].frame.minY)
        XCTAssertTrue(app.textFields["search-width"].isHittable)
        capture("Projektfiltre med stor skrift")
        tap("Rum")
        tap("Musiklokale")
        let row = app.buttons["part-R-014"]
        for _ in 0..<3 where !row.exists || !row.isHittable { app.swipeUp() }
        XCTAssertTrue(row.label.contains("81 cm · Målt med målebånd"))
        row.tap()
        XCTAssertTrue(app.staticTexts["Radiator ved døren"].waitForExistence(timeout: 4))
        tap("back")
        tap("Nulstil")
        XCTAssertTrue(app.staticTexts["6 dele"].exists)
    }

    func testDirekteProjektfiltreOgNulstilling() {
        tap("Skovvang Skole")
        tap("Søg i dele")
        tap("Rum")
        tap("Sløjd")
        XCTAssertTrue(app.staticTexts["4 dele"].exists)
        tap("Type")
        tap("Dør")
        tap("Farve")
        tap("Hvid")
        let width = app.textFields["search-width"]
        width.tap()
        width.typeText("80,5\n")
        XCTAssertTrue(app.staticTexts["1 målmatch"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["part-D-001"].exists)
        XCTAssertFalse(app.buttons["part-D-002"].exists)
        XCTAssertTrue(app.buttons["part-D-003"].label.contains("81 cm · Målt med målebånd"))
        XCTAssertTrue(app.buttons["part-D-004"].label.contains("Ikke målt"))
        capture("Kombinerede projektfiltre")
        let query = app.textFields["Søg i dele"]
        query.tap()
        query.typeText("D-003\n")
        XCTAssertFalse(app.buttons["part-D-004"].exists)
        tap("Nulstil")
        XCTAssertTrue(app.staticTexts["6 dele"].exists)
        XCTAssertTrue(app.buttons["part-R-014"].exists)
        XCTAssertFalse(app.buttons["Ryd søgning"].exists)
        XCTAssertFalse(app.buttons["Nulstil"].exists)
        capture("Alle dele efter nulstilling")
    }

    func testSoegningPaaAndetIDViserEnDelOgBeggeKilder() {
        openReview()
        tap("review-duplicate-R-014-R-015")
        tap("Samme")
        tap("back")
        tap("Søg i dele")
        let query = app.textFields["Søg i dele"]
        query.tap()
        query.typeText("R-015 over 80 cm\n")
        let result = app.buttons["part-R-014"]
        XCTAssertTrue(app.staticTexts["Ingen målmatch"].exists)
        XCTAssertFalse(app.buttons["part-R-015"].exists)
        XCTAssertTrue(result.label.contains("R-015"))
        XCTAssertTrue(result.label.contains("Modstridende kontrolmål"))
        XCTAssertFalse(result.label.contains("81 cm"))
        XCTAssertFalse(result.label.contains("120 cm"))
        capture("Kilde-ID og modstridende kontrolmål")
        result.tap()
        tap("Vis registrering")
        tap("Ret")
        let color = app.textFields["Synlig farve"]
        color.tap()
        color.typeText("Grå")
        tap("Gem")
        tap("back")
        let field = app.buttons.containing(.staticText, identifier: "Synlig farve").firstMatch
        XCTAssertTrue(field.label.contains("Angivet af registrant · R-015"), field.label)
        field.tap()
        XCTAssertEqual(app.textFields["Navn"].value as? String, "Radiator under vinduet")
        XCTAssertEqual(color.value as? String, "Grå")
        tap("Gem")
        tap("back")
        XCTAssertTrue(result.label.contains("R-015 · Grå · Angivet af registrant"), result.label)
        capture("Farve fra anden registrering")
    }

    func testEgneProjektfiltreOpdateresEfterRettelse() {
        tap("Opret projekt")
        app.textFields["Projektnavn"].typeText("Vandværket")
        tap("Gem")
        startRoomForRegistration()
        tap("Tilføj del")
        let name = app.textFields["Navn"]
        XCTAssertTrue(name.wait(for: \.isHittable, toEqual: true, timeout: 4))
        name.typeText("Hovedventil")
        for (field, value) in [("Placering", "Ved trappen"), ("Bredde i cm", "92"), ("Type", "Ventil"),
                               ("Synlig farve", "Blå"), ("Synligt materiale", "Messing")] {
            app.textFields[field].tap()
            app.textFields[field].typeText(value)
        }
        tap("width-method")
        tap("Målt med laser")
        tap("Gem")
        tap("back")
        tap("Søg i dele")
        tap("Rum")
        tap("Rum 1")
        tap("Type")
        tap("Ventil")
        tap("Farve")
        tap("Blå")
        let width = app.textFields["search-width"]
        width.tap()
        width.typeText("90\n")
        let query = app.textFields["Søg i dele"]
        query.tap()
        query.typeText("messing\n")
        let result = app.buttons["part-M-001"]
        XCTAssertTrue(result.label.contains("Ved trappen"))
        XCTAssertTrue(result.label.contains("92 cm · Målt med laser"))
        XCTAssertTrue(result.label.contains("Blå · Angivet af registrant"))
        capture("Vandværket med egne filtre og materiale")
        result.tap()
        tap("Ret")
        let color = app.textFields["Synlig farve"]
        color.doubleTap()
        color.typeText("Grøn")
        tap("Gem")
        tap("back")
        XCTAssertTrue(app.staticTexts["Ingen målmatch"].waitForExistence(timeout: 4))
        XCTAssertFalse(result.exists)
        tap("Farve")
        tap("Grøn")
        XCTAssertTrue(result.label.contains("Grøn · Angivet af registrant"))
        XCTAssertEqual(query.value as? String, "messing")
        capture("Vandværket efter rettelse")
        tap("Nulstil")
        XCTAssertTrue(app.staticTexts["1 del"].exists)
        XCTAssertTrue(result.exists)
    }

    func testSoegerensModellerOgTyperHuskesEfterGenstart() {
        tap("Indstillinger")
        tap("Offlineklargøring")
        let yoloE = app.switches["live-model-yoloe"]
        let yoloV8 = app.switches["live-model-yolov8"]
        let mirage = app.switches["live-model-mirage"]
        XCTAssertEqual(yoloE.value as? String, "1")
        XCTAssertEqual(yoloV8.value as? String, "1")
        XCTAssertEqual(mirage.value as? String, "0")
        XCTAssertTrue(app.buttons["live-mark-types"].label.contains("Alle typer"))
        yoloE.tap()
        yoloV8.tap()
        XCTAssertTrue(app.staticTexts["Ingen modeller valgt"].exists)
        mirage.tap()
        capture("soegermodeller")
        tap("live-mark-types")
        tap("Vælg typer")
        XCTAssertTrue(app.staticTexts["Ingen typer valgt"].exists)
        let search = app.textFields["Søg efter type"]
        XCTAssertTrue(search.waitForExistence(timeout: 4))
        search.tap()
        search.typeText("Radiator\n")
        let radiator = app.buttons["live-mark-type-radiator"]
        XCTAssertTrue(radiator.waitForExistence(timeout: 4))
        XCTAssertEqual(radiator.label, "Radiator")
        radiator.tap()
        XCTAssertTrue(app.staticTexts["1 valgt"].exists)
        capture("soegertyper-radiator")

        app.terminate()
        app.launch()
        tap("Indstillinger")
        tap("Offlineklargøring")
        XCTAssertEqual(yoloE.value as? String, "0")
        XCTAssertEqual(yoloV8.value as? String, "0")
        XCTAssertEqual(mirage.value as? String, "1")
        XCTAssertTrue(app.buttons["live-mark-types"].label.contains("Radiator"))
        tap("live-mark-types")
        XCTAssertTrue(app.staticTexts["1 valgt"].exists)
        tap("Alle typer")
        tap("Luk")
        XCTAssertTrue(app.buttons["live-mark-types"].label.contains("Alle typer"))
    }

    func testNytRumAnnullerGemOgGenstart() {
        tap("Stationshuset")
        startRoomForRegistration()
        #if targetEnvironment(simulator)
        XCTAssertFalse(app.buttons["Scan rum med LiDAR"].exists)
        XCTAssertTrue(app.buttons["Vælg foto"].isHittable)
        XCTAssertTrue(app.buttons["Vælg billedfil"].isHittable)
        #endif
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(app.buttons["Rum 1"].wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertTrue(app.staticTexts["Ingen dele registreret"].exists)
        tap("Tilføj del")
        app.textFields["Navn"].tap()
        app.textFields["Navn"].typeText("Armatur")
        tap("Annuller")
        XCTAssertTrue(app.staticTexts["Ingen dele registreret"].exists)
        tap("Tilføj del")
        app.textFields["Navn"].tap()
        app.textFields["Navn"].typeText("Ventil")
        tap("Gem")
        XCTAssertTrue(app.staticTexts["1 registrering"].exists)
        tap("Gennemgå rum")
        tap("part-M-001")
        tap("Ret")
        let name = app.textFields["Navn"]
        name.tap()
        name.typeText(" øst")
        tap("Annuller")
        XCTAssertTrue(app.staticTexts["Ventil"].exists)
        tap("Ret")
        name.tap()
        name.typeText(" vest")
        tap("Gem")
        XCTAssertTrue(app.staticTexts["Ventil vest"].exists)
        app.terminate()
        app.launchArguments.removeAll { $0 == "-reset-demo" }
        app.launch()
        tap("Stationshuset")
        app.buttons.containing(.staticText, identifier: "Rum 1").firstMatch.tap()
        tap("part-M-001")
        XCTAssertTrue(app.staticTexts["Ventil vest"].exists)
        tap("back")
        tap("back")
        tap("back")
        tap("Skovvang Skole")
        app.buttons.containing(.staticText, identifier: "Musiklokale").firstMatch.tap()
        XCTAssertTrue(app.staticTexts["2 registreringer"].exists)
    }

    func testRegistreretHvidDoerFindesEfterGenstart() {
        tap("Stationshuset")
        startRoomForRegistration()
        tap("Tilføj del")
        let name = app.textFields["Navn"]
        XCTAssertTrue(name.wait(for: \.isHittable, toEqual: true, timeout: 4))
        XCTAssertFalse(app.buttons["Gem"].isEnabled)
        capture("Opret del med navnefelt i fokus")
        name.typeText("Indgang til gården")
        XCTAssertTrue(app.buttons["Gem"].isEnabled)
        let width = app.textFields["Bredde i cm"]
        width.tap()
        width.typeText("0")
        XCTAssertTrue(app.staticTexts["width-error"].isHittable)
        XCTAssertFalse(app.buttons["Gem"].isEnabled)
        width.typeText(XCUIKeyboardKey.delete.rawValue)
        width.typeText("81")
        XCTAssertFalse(app.staticTexts["width-error"].exists)
        let kind = app.textFields["Type"]
        kind.tap()
        kind.typeText("Dør")
        XCTAssertEqual(kind.value as? String, "Dør")
        let color = app.textFields["Synlig farve"]
        color.tap()
        color.typeText("Hvid")
        tap("Gem")
        XCTAssertTrue(app.staticTexts["1 registrering"].waitForExistence(timeout: 4))

        app.terminate()
        app.launchArguments.removeAll { $0 == "-reset-demo" }
        app.launch()
        tap("Stationshuset")
        tap("Søg i dele")
        let query = app.textFields["Søg i dele"]
        query.tap()
        query.typeText("hvide døre over 80 cm\n")
        let result = app.buttons["part-M-001"]
        XCTAssertTrue(result.waitForExistence(timeout: 4))
        XCTAssertTrue(result.label.contains("Indgang til gården"))
        XCTAssertTrue(result.label.contains("Rum 1"))
        XCTAssertTrue(result.label.contains("Hvid · Angivet af registrant"))
        XCTAssertTrue(app.staticTexts["Ingen målmatch"].exists)
        XCTAssertTrue(app.staticTexts["Ukendt eller ukontrolleret bredde"].exists)
        XCTAssertTrue(result.label.contains("81 cm · Målemetode ikke angivet"))
        capture("Registreret bredde uden målemetode efter genstart")

        result.tap()
        tap("Ret")
        tap("width-method")
        tap("Målt med målebånd")
        tap("Gem")
        tap("back")
        XCTAssertTrue(result.label.contains("81 cm · Målt med målebånd"))
        XCTAssertFalse(app.staticTexts["Ukendt eller ukontrolleret bredde"].exists)
        capture("Registreret hvid dør i projektsøgning")

        result.tap()
        tap("Ret")
        XCTAssertEqual(app.textFields["Type"].value as? String, "Dør")
        XCTAssertEqual(color.value as? String, "Hvid")
        width.doubleTap()
        width.typeText(XCUIKeyboardKey.delete.rawValue)
        XCTAssertFalse(app.buttons["width-method"].exists)
        tap("Gem")
        tap("Ret")
        width.tap()
        width.typeText("81")
        XCTAssertEqual(width.value as? String, "81")
        tap("Gem")
        tap("back")
        XCTAssertTrue(result.label.contains("81 cm · Målemetode ikke angivet"), result.label)
        XCTAssertTrue(app.staticTexts["Ingen målmatch"].exists)
        result.tap()
        tap("Ret")
        color.doubleTap()
        color.typeText("Blå")
        tap("Gem")
        tap("back")
        XCTAssertTrue(app.staticTexts["Ingen målmatch"].waitForExistence(timeout: 4))
        XCTAssertFalse(result.exists)
    }

    func testEksempeldelsMaerkepladeKanAabnesFraRumregistrering() {
        tap("Stationshuset")
        startRoomForRegistration()
        tap("Registrér eksempel")
        tap("Vis dele i rummet")
        tap("Radiator under vinduet · R-017")
        partMenu("Tag nærfoto", for: "Radiator under vinduet")
        XCTAssertTrue(app.staticTexts["Mærkeplade · R-017"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.buttons["Vælg foto"].isHittable)
        tap("back")
        tap("back")
        XCTAssertTrue(app.buttons["Gennemgå rum"].isHittable)
    }

    func testEgenDelsMaerkepladeKanUdsaettesOgBesvaresVedUdgangen() {
        tap("Stationshuset")
        startRoomForRegistration()
        tap("Tilføj del")
        app.textFields["Navn"].tap()
        app.textFields["Navn"].typeText("Pumpe ved døren")
        tap("Gem")
        tap("Vis dele i rummet")
        tap("Pumpe ved døren · M-001")
        partMenu("Tag nærfoto", for: "Pumpe ved døren")
        tap("Tjek ved udgangen")
        tap("back")
        tap("Gennemgå rum")
        tap("Del rumoversigt")
        tap("1 åbent spørgsmål")
        XCTAssertTrue(app.staticTexts["Kan mærkepladen aflæses? · M-001"].exists)
        tap("Klargør ZIP")
        XCTAssertTrue(app.buttons["Del fil"].waitForExistence(timeout: 5))
        tap("close-delivery")

        app.terminate()
        app.launchArguments.removeAll { $0 == "-reset-demo" }
        app.launch()
        tap("Stationshuset")
        app.buttons.containing(.staticText, identifier: "Rum 1").firstMatch.tap()
        let questions = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Kan mærkepladen aflæses?"))
        XCTAssertEqual(questions.count, 1)
        XCTAssertTrue(questions.firstMatch.label.contains("Pumpe ved døren"))
        XCTAssertTrue(questions.firstMatch.label.contains("M-001"))
        questions.firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Mærkeplade · M-001"].exists)
        tap("Kan ikke aflæses")
        XCTAssertEqual(questions.count, 0)
        tap("part-M-001")
        XCTAssertTrue(app.staticTexts["Kan ikke aflæses"].exists)
    }
}
