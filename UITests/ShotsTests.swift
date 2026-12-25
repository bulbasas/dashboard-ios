import XCTest

/// Taps through the board and the projects with made-up data and takes a picture of every step.
@MainActor
final class ShotsTests: XCTestCase {
    private var app: XCUIApplication!

    private func launch(dark: Bool) {
        continueAfterFailure = true
        XCUIDevice.shared.appearance = dark ? .dark : .light
        app = XCUIApplication()
        app.launchArguments = ["-demo", "YES", "-AppleLanguages", "(lt)", "-AppleLocale", "lt_LT"]
        app.launch()
    }

    private func shot(_ name: String) {
        // Glass and springs come to rest.
        Thread.sleep(forTimeInterval: 1.2)
        let picture = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: picture, quality: .original)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let folder = ProcessInfo.processInfo.environment["SHOTS_DIR"] {
            try? picture.pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
        }
    }

    private func tap(_ element: XCUIElement, _ line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 15), "\(element)", line: line)
        if element.exists { element.tap() }
    }

    private func starting(_ text: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    private func openBoard() {
        tap(app.segmentedControls.buttons["Lenta"])
        XCTAssertTrue(starting("Daryti, kortelių").waitForExistence(timeout: 15))
    }

    /// The card is one element for VoiceOver, so its button is found by its place.
    private func openMenu(of title: String) {
        let card = starting(title)
        XCTAssertTrue(card.waitForExistence(timeout: 15))
        card.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 1)).withOffset(CGVector(dx: -60, dy: -24)).tap()
    }

    func testBoardLight() {
        launch(dark: false)
        openBoard()
        shot("01-lenta-mano")
        openMenu(of: "Nupirkti lentų")
        XCTAssertTrue(app.buttons["Laukiama"].waitForExistence(timeout: 5))
        shot("02-perkelti-meniu")
        tap(app.buttons["Laukiama"])
        XCTAssertTrue(app.navigationBars["Ko laukiama?"].waitForExistence(timeout: 5))
        shot("03-perkelti-laukiama")
        tap(app.navigationBars.buttons["Atšaukti"])
        openMenu(of: "Nupirkti lentų")
        tap(app.buttons["Daroma"])
        XCTAssertTrue(app.buttons["Atšaukti"].waitForExistence(timeout: 5))
        shot("04-perkelta-su-atsaukimu")
        tap(starting("Laukiama, kortelių"))
        shot("05-lenta-mano-laukiama")
        tap(app.segmentedControls.buttons["Claude"])
        XCTAssertTrue(starting("T-43").waitForExistence(timeout: 15))
        shot("06-lenta-claude")
        tap(starting("Laukiama, kortelių"))
        shot("07-lenta-claude-laukiama")
    }

    func testBoardDark() {
        launch(dark: true)
        openBoard()
        shot("20-lenta-mano-tamsi")
        tap(app.segmentedControls.buttons["Claude"])
        XCTAssertTrue(starting("T-43").waitForExistence(timeout: 15))
        shot("21-lenta-claude-tamsi")
    }

    func testProjects() {
        launch(dark: false)
        tap(app.segmentedControls.buttons["Sąrašai"])
        let all = app.buttons["Visi projektai"]
        for _ in 0..<5 where !(all.exists && all.isHittable) { app.swipeUp() }
        tap(all)
        XCTAssertTrue(app.navigationBars["Projektai"].waitForExistence(timeout: 5))
        shot("10-projektai")
        tap(starting("Sodo namelis"))
        XCTAssertTrue(app.buttons["Keisti"].waitForExistence(timeout: 10))
        shot("11-projektas")
        app.swipeUp()
        shot("12-projektas-apacia")
        tap(app.buttons["Keisti"])
        XCTAssertTrue(app.navigationBars.buttons["Išsaugoti"].waitForExistence(timeout: 5))
        shot("13-projekto-forma")
        app.swipeUp()
        shot("14-projekto-forma-apacia")
    }

    /// A card dragged onto the name of a column asks what a move there asks.
    func testDrag() {
        launch(dark: false)
        openBoard()
        let card = starting("Pasodinti serbentus")
        XCTAssertTrue(card.waitForExistence(timeout: 15))
        card.press(forDuration: 1, thenDragTo: starting("Daroma, kortelių"), withVelocity: .slow, thenHoldForDuration: 0.5)
        XCTAssertTrue(app.buttons["Atšaukti"].waitForExistence(timeout: 5), "the move is on the bar")
        shot("30-pertempta")
    }
}
