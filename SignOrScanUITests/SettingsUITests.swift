import XCTest

@MainActor
final class SettingsUITests: XCTestCase {
    func testLibraryShowsBrandAndPrimaryActions() {
        let app = XCUIApplication()
        app.launch()

        XCTAssertTrue(app.staticTexts["SignOrScan"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Menu"].exists)
        XCTAssertTrue(app.buttons["Import PDF"].exists)
        XCTAssertTrue(app.buttons["Scan"].exists)
    }

    func testMenuOpensSavedDetailsAndInformation() {
        let app = XCUIApplication()
        app.launch()

        app.buttons["Menu"].tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))

        app.staticTexts["Saved details"].tap()
        XCTAssertTrue(app.navigationBars["Saved details"].waitForExistence(timeout: 5))
        app.navigationBars["Saved details"].buttons["Done"].tap()

        app.staticTexts["Privacy & data"].tap()
        XCTAssertTrue(app.navigationBars["Privacy & data"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Your original PDF, signed copy, and editing values are stored with your documents. Device backups may include them."].exists)
        app.navigationBars.buttons["Settings"].tap()

        app.staticTexts["FAQ"].tap()
        XCTAssertTrue(app.navigationBars["FAQ"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["No. SignOrScan keeps the original and saves a separate signed copy. You can view and share either version."].exists)
        app.navigationBars.buttons["Settings"].tap()

        app.staticTexts["About"].tap()
        XCTAssertTrue(app.navigationBars["About"].waitForExistence(timeout: 5))
    }

    func testAppearanceSelectionPersistsAfterRelaunch() {
        let app = XCUIApplication()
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
