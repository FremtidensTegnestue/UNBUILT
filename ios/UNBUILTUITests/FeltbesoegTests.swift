import XCTest

final class FeltbesoegTests: XCTestCase {
    let app = XCUIApplication()

    override func setUpWithError() throws {
        continueAfterFailure = false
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

    private func startRoomForRegistration() {
        tap("Start rum")
        #if !targetEnvironment(simulator)
        let cameraPermission = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts
            .containing(.staticText, identifier: "Fotografér rum og mærkeplader til den lokale feltbog.")
        let allowCamera = cameraPermission.buttons.matching(NSPredicate(format: "label IN %@", ["Tillad", "Allow", "OK"])).firstMatch
        if allowCamera.waitForExistence(timeout: 2) { allowCamera.tap() }
        let finish = app.buttons.matching(NSPredicate(format: "label IN %@", ["Afslut scanning", "Tilbage til rummet"])).firstMatch
        if finish.waitForExistence(timeout: 2) { finish.tap() }
        #endif
    }

    private func openReview() {
        tap("Åbn projekter")
        tap("Skovvang Skole")
        tap("Genoptag rum")
        tap("Gennemgå rum")
    }

    func testSamletDelViserBeggeObservationerOgKanOpdeles() {
        openReview()
        menu("Mulig dublet")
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

    func testStartsideOgRetur() {
        XCTAssertTrue(app.staticTexts["UNBUILT"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.staticTexts["by Fremtidens Tegnestue"].exists)
        capture("00-startside")
        tap("Åbn projekter")
        XCTAssertTrue(app.staticTexts["Projekter"].exists)
        tap("back")
        XCTAssertTrue(app.buttons["Åbn projekter"].isHittable)
        tap("Åbn projekter")
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(app.buttons["Skovvang Skole"].wait(for: \.isHittable, toEqual: true, timeout: 5))
    }

    func testFeltbesoegOgAflevering() {
        tap("Åbn projekter")
        capture("01-projekter")
        tap("Skovvang Skole")
        capture("02-projekt")
        tap("Genoptag rum")
        XCTAssertTrue(app.staticTexts["2 mulige dele"].exists)
        capture("03-scan-rum")
        tap("Gennemgå rum")
        capture("04-rumgennemgang")
        tap("part-R-014")
        capture("05-bygningsdel")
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
        menu("Mulig dublet")
        capture("08-mulig-dublet")
        tap("Samme")
        XCTAssertFalse(app.buttons["part-R-015"].exists)
        tap("undo-duplicate")
        XCTAssertTrue(app.buttons["part-R-015"].exists)
        menu("Ret fælles type")
        capture("09-faelles-type")
        tap("select-R-015")
        tap("Gem type")
        tap("undo-type")
        tap("Del rumoversigt")
        capture("10-afleveringsark")
        tap("Klargør ZIP")
        tap("Del fil")
        let activityList = app.otherElements["ActivityListView"]
        XCTAssertTrue(activityList.waitForExistence(timeout: 4))
        capture("11-ios-delingsark")
        let close = activityList.buttons.matching(NSPredicate(format: "identifier == 'header.closeButton' OR label ==[c] 'Luk' OR label ==[c] 'Close'")).firstMatch
        if close.exists { close.tap() } else { activityList.swipeDown() }
        let closed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: activityList)
        XCTAssertEqual(XCTWaiter.wait(for: [closed], timeout: 5), .completed)
        XCTAssertTrue(app.buttons["Del rumoversigt"].isHittable)
        XCTAssertFalse(app.buttons["Del fil"].isHittable)
    }

    func testAfgrænsetFællesTypeOgDubletsvar() {
        openReview()
        menu("Ret fælles type")
        tap("select-R-015")
        app.buttons.containing(.staticText, identifier: "Type").firstMatch.tap()
        tap("Søjleradiator")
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
        menu("Mulig dublet")
        tap("Ved ikke")
        XCTAssertTrue(app.staticTexts["Dubletspørgsmålet står åbent"].exists)
        tap("Del rumoversigt")
        XCTAssertTrue(app.buttons["2 åbne spørgsmål"].exists)
        tap("close-delivery")
        menu("Mulig dublet")
        tap("En anden")
        XCTAssertTrue(app.staticTexts["Registreret som to dele"].exists)
        XCTAssertTrue(app.buttons["part-R-014"].exists)
        XCTAssertTrue(app.buttons["part-R-015"].exists)
    }

    func testProjektOgNavngivningAfNytRum() {
        tap("Åbn projekter")
        tap("Opret projekt")
        app.textFields["Projektnavn"].typeText("Prøvehus")
        tap("Gem")
        XCTAssertTrue(app.buttons["Start rum"].waitForExistence(timeout: 3))
        startRoomForRegistration()
        tap("Rum 1")
        let name = app.textFields["Rumnavn"]
        name.tap()
        name.typeText(" nord")
        tap("Gem")
        XCTAssertTrue(app.buttons["Rum 1 nord"].exists)
        tap("Registrér eksempel")
        tap("Gennemgå rum")
        XCTAssertTrue(app.buttons["part-R-016"].exists)
        XCTAssertTrue(app.buttons["part-R-017"].exists)
        tap("back")
        menu("Del projektoversigt")
        XCTAssertTrue(app.buttons["Rum 1 nord"].exists)
        XCTAssertTrue(app.buttons["2 dele"].exists)
    }

    func testSoegningOgIndstillinger() {
        tap("Åbn projekter")
        tap("Offlineklargøring")
        capture("12-offlineklargoering")
        XCTAssertTrue(app.staticTexts["Billedpakken er klar"].waitForExistence(timeout: 4))
        tap("Luk")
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
        capture("15-projektsoegning")
        XCTAssertTrue(app.buttons["part-R-014"].exists)
        XCTAssertFalse(app.buttons["part-R-015"].exists)
        tap("part-R-014")
        tap("back")
        tap("Ryd søgning")
        let query = app.textFields["Søg i dele"]
        query.typeText("hvide døre over 80 cm\n")
        XCTAssertFalse(app.buttons["part-D-001"].exists)
        XCTAssertFalse(app.buttons["part-D-002"].exists)
        XCTAssertTrue(app.buttons["part-D-003"].exists)
        XCTAssertTrue(app.buttons["part-D-004"].exists)
        XCTAssertTrue(app.staticTexts["Hvid · Foreslået fra foto"].firstMatch.exists)
        XCTAssertTrue(app.staticTexts["Ukendt eller ukontrolleret bredde"].exists)
    }

    func testNytRumAnnullerGemOgGenstart() {
        tap("Åbn projekter")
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
        XCTAssertTrue(app.staticTexts["1 mulig del"].exists)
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
        tap("Åbn projekter")
        tap("Stationshuset")
        app.buttons.containing(.staticText, identifier: "Rum 1").firstMatch.tap()
        tap("part-M-001")
        XCTAssertTrue(app.staticTexts["Ventil vest"].exists)
        tap("back")
        tap("back")
        tap("back")
        tap("Skovvang Skole")
        tap("Genoptag rum")
        XCTAssertTrue(app.staticTexts["2 mulige dele"].exists)
    }

    func testRegistreretHvidDoerFindesEfterGenstart() {
        tap("Åbn projekter")
        tap("Stationshuset")
        startRoomForRegistration()
        tap("Tilføj del")
        let name = app.textFields["Navn"]
        name.tap()
        name.typeText("Indgang til gården")
        let width = app.textFields["Bredde i cm"]
        width.tap()
        width.typeText("81")
        let kind = app.textFields["Type"]
        kind.doubleTap()
        kind.typeText("Dør")
        let color = app.textFields["Synlig farve"]
        color.tap()
        color.typeText("Hvid")
        tap("Gem")
        XCTAssertTrue(app.staticTexts["1 mulig del"].waitForExistence(timeout: 4))

        app.terminate()
        app.launchArguments.removeAll { $0 == "-reset-demo" }
        app.launch()
        tap("Åbn projekter")
        tap("Stationshuset")
        tap("Søg i dele")
        let query = app.textFields["Søg i dele"]
        query.tap()
        query.typeText("hvide døre over 80 cm\n")
        let result = app.buttons["part-M-001"]
        XCTAssertTrue(result.waitForExistence(timeout: 4))
        XCTAssertTrue(result.label.contains("Indgang til gården"))
        XCTAssertTrue(result.label.contains("Rum 1"))
        XCTAssertTrue(app.staticTexts["Hvid · Angivet af registrant"].exists)
        XCTAssertTrue(app.staticTexts["Ingen målmatch"].exists)
        XCTAssertTrue(app.staticTexts["Ukendt eller ukontrolleret bredde"].exists)
        XCTAssertTrue(app.staticTexts["81 cm · Målemetode ikke angivet"].exists)
        capture("Registreret bredde uden målemetode efter genstart")

        result.tap()
        tap("Ret")
        tap("width-method")
        tap("Målt med målebånd")
        tap("Gem")
        tap("back")
        XCTAssertTrue(app.staticTexts["81 cm · Målt med målebånd"].exists)
        XCTAssertFalse(app.staticTexts["Ukendt eller ukontrolleret bredde"].exists)
        capture("Registreret hvid dør i projektsøgning")

        result.tap()
        tap("Ret")
        XCTAssertEqual(app.textFields["Type"].value as? String, "Dør")
        XCTAssertEqual(color.value as? String, "Hvid")
        width.doubleTap()
        width.typeText(XCUIKeyboardKey.delete.rawValue)
        tap("Gem")
        tap("Ret")
        width.tap()
        width.typeText("81")
        tap("Gem")
        tap("back")
        XCTAssertTrue(app.staticTexts["81 cm · Målemetode ikke angivet"].exists)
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

    func testEgenDelsMaerkepladeKanUdsaettesOgBesvaresVedUdgangen() {
        tap("Åbn projekter")
        tap("Stationshuset")
        startRoomForRegistration()
        tap("Tilføj del")
        app.textFields["Navn"].tap()
        app.textFields["Navn"].typeText("Pumpe ved døren")
        tap("Gem")
        tap("Vis dele i rummet")
        tap("Pumpe ved døren · M-001")
        menu("Tag nærfoto")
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
        tap("Åbn projekter")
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
