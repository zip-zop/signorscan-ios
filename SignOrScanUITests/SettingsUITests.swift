import XCTest

@MainActor
final class SettingsUITests: XCTestCase {
    /// Answers the usage prompt in advance, so it never covers the screen under test.
    private func makeApp() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-usageConsent", "declined"]
        return app
    }

    func testUsagePromptCanBeDeclinedOnFirstLaunch() {
        let app = XCUIApplication()
        app.launchArguments = ["-usageConsent", "undecided"]
        app.launch()

        XCTAssertTrue(app.staticTexts["Help improve SignOrScan?"].waitForExistence(timeout: 10))
        tapWhenReady(app.buttons["Don't share"])
        XCTAssertTrue(app.staticTexts["Help improve SignOrScan?"].waitForNonExistence(timeout: 5))
        tapWhenReady(app.buttons["Menu"])
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.switches["Share anonymous usage"].exists)
    }

    func testLibraryShowsBrandAndPrimaryActions() {
        let app = makeApp()
        app.launch()

        XCTAssertTrue(app.staticTexts["SignOrScan"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Menu"].exists)
        XCTAssertTrue(app.buttons["Import"].exists)
        XCTAssertTrue(app.buttons["Scan"].exists)
    }

    func testMenuOpensSavedDetailsAndInformation() {
        let app = makeApp()
        app.launch()

        app.buttons["Menu"].tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))

        tapWhenReady(app.staticTexts["Saved details"])
        XCTAssertTrue(app.navigationBars["Saved details"].waitForExistence(timeout: 5))
        tapWhenReady(app.navigationBars["Saved details"].buttons["Done"])

        tapWhenReady(app.staticTexts["Privacy & data"])
        XCTAssertTrue(app.navigationBars["Privacy & data"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Your original PDF, signed copy, and editing values are stored with your documents. Device backups may include them."].exists)
        app.swipeUp()
        XCTAssertTrue(app.buttons["Read the privacy policy"].waitForExistence(timeout: 5)
                      || app.links["Read the privacy policy"].exists)
        tapWhenReady(app.navigationBars.buttons["Settings"])

        tapWhenReady(app.staticTexts["FAQ"])
        XCTAssertTrue(app.navigationBars["FAQ"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["No. SignOrScan keeps the original and saves a separate signed copy. You can view and share either version."].exists)
        tapWhenReady(app.navigationBars.buttons["Settings"])

        tapWhenReady(app.staticTexts["About"])
        XCTAssertTrue(app.navigationBars["About"].waitForExistence(timeout: 5))
    }

    /// Waits out screen transitions, which otherwise swallow taps.
    private func tapWhenReady(_ element: XCUIElement) {
        let hittable = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND isHittable == true"),
                                                 object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [hittable], timeout: 10), .completed, element.debugDescription)
        element.tap()
    }

    func testAppearanceSelectionPersistsAfterRelaunch() {
        let app = makeApp()
        app.launch()

        app.buttons["Menu"].tap()
        app.staticTexts["Appearance"].tap()
        app.buttons["Dark"].tap()
        app.terminate()
        app.launch()

        app.buttons["Menu"].tap()
        app.staticTexts["Appearance"].tap()
        XCTAssertTrue(app.buttons["Dark"].isSelected)
        app.buttons["System"].tap()
    }
}
