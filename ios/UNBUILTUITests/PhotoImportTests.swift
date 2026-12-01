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

    private func importLatest() {
        tap("Vælg foto")
        let first = app.images.matching(identifier: "PXGGridLayout-Info").firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 8), app.debugDescription)
        first.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.navigationBars["Fotos"].wait(for: \.exists, toEqual: false, timeout: 8))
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
        tap("Åbn projekter")
        tap("Stationshuset")
        tap("Start rum")
        importLatest()
        XCTAssertTrue(app.staticTexts["Ingen fund på seneste foto"].waitForExistence(timeout: 15))
        tap("Gennemgå rum")
        XCTAssertTrue(app.staticTexts["Ingen dele registreret"].exists)
        app.buttons.containing(.staticText, identifier: "Rumfotos").firstMatch.tap()
        let original = app.buttons.containing(.staticText, identifier: "Ingen fund").firstMatch
        XCTAssertTrue(original.waitForExistence(timeout: 5))
        original.tap()
        XCTAssertTrue(app.buttons["Luk"].waitForExistence(timeout: 5))
    }

    @MainActor func testImportFindsObjectsReadsIndependentLabelAndReopensOriginals() throws {
        continueAfterFailure = false
        app.launchArguments = ["-ui-testing", "-reset-demo", "-AppleLanguages", "(da)", "-AppleLocale", "da_DK"]
        app.launch()
        let wall = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "music-room", withExtension: "jpg"))
        try addTestPhoto(Data(contentsOf: wall))
        tap("Åbn projekter")
        tap("Stationshuset")
        tap("Start rum")
        importLatest()
        XCTAssertTrue(app.staticTexts["3 mulige dele"].waitForExistence(timeout: 20), app.debugDescription)
        tap("Gennemgå rum")
        tap("part-F-001")
        tap("Åbn vægfoto")
        tap("Luk")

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
        tap("more")
        tap("Tag nærfoto")
        importLatest()
        tap("Brug foto")
        XCTAssertTrue(app.staticTexts["TYPE ZB 9137"].waitForExistence(timeout: 20), app.debugDescription)
        app.swipeUp()
        tap("Brug tekstforslag")
        app.terminate()
        app.launchArguments.removeAll { $0 == "-reset-demo" }
        app.launch()
        tap("Åbn projekter")
        tap("Stationshuset")
        let room = app.buttons.containing(.staticText, identifier: "Rum 1").firstMatch
        XCTAssertTrue(room.waitForExistence(timeout: 5))
        room.tap()
        tap("part-F-001")
        app.swipeUp()
        XCTAssertGreaterThanOrEqual(app.staticTexts.matching(identifier: "TYPE ZB 9137").count, 2)
        app.buttons.containing(.staticText, identifier: "Nærfoto").firstMatch.tap()
        XCTAssertTrue(app.buttons["Luk"].waitForExistence(timeout: 5))
    }
}
#endif
