import XCTest

final class SyncSettingsUITests: XCTestCase {
    func testDefaultLocationAndAvailableProviders() throws {
        let app = XCUIApplication()
        app.launch()
        let settings = app.buttons["Sync Settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 20))
        let enabled = NSPredicate(format: "isEnabled == true")
        let ready = XCTNSPredicateExpectation(predicate: enabled, object: settings)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 60), .completed)
        settings.tap()
        XCTAssertTrue(app.navigationBars["Vault Sync"].waitForExistence(timeout: 10))
        let cloud = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "iCloud Drive")).firstMatch
        XCTAssertTrue(cloud.exists)
        XCTAssertTrue(cloud.label.contains("Selected"))
        for title in ["Google Drive", "Dropbox", "Git", "Other Files Location"] {
            XCTAssertTrue(app.buttons[title].exists, "Missing option: \(title)")
        }
        let choices = XCTAttachment(screenshot: app.screenshot())
        choices.name = "Vault sync providers"
        choices.lifetime = .keepAlways
        add(choices)
        app.buttons["Git"].tap()
        XCTAssertTrue(app.buttons["Git Working Copy in Files"].exists)
        app.buttons["GitHub Repository"].tap()
        XCTAssertTrue(app.textFields["Owner or organization"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.secureTextFields["Access token"].exists)
        XCTAssertFalse(app.buttons["Use Repository"].isEnabled)
    }

    func testCreateEditLockAndReopenVault() throws {
        let app = XCUIApplication()
        app.launchEnvironment["QMACS_TEST_WORKSPACE"] = UUID().uuidString
        app.launch()
        let password = "Cedar!Meadow-Strong48"
        let field = app.secureTextFields["Master password"]
        XCTAssertTrue(field.waitForExistence(timeout: 20))
        let size = app.descendants(matching: .any).matching(identifier: "vault-image-size").firstMatch
        XCTAssertTrue(size.exists)
        field.tap()
        field.typeText(password)
        let confirm = app.secureTextFields["Confirm master password"]
        confirm.tap()
        confirm.typeText(password + "\n")
        let addNote = app.buttons["New Note"].firstMatch
        XCTAssertTrue(addNote.waitForExistence(timeout: 20))
        addNote.tap()
        let body = app.textViews["Note text"]
        XCTAssertTrue(body.waitForExistence(timeout: 10))
        body.tap()
        body.typeText("Saved from the iOS editor")
        XCTAssertTrue(app.staticTexts["Saved"].firstMatch.waitForExistence(timeout: 20))
        app.buttons["Note Actions"].tap()
        app.buttons["Lock Vault"].firstMatch.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        XCTAssertFalse(size.exists)
        app.terminate()
        app.launch()
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText(password + "\n")
        let note = app.staticTexts["Saved from the iOS editor"].firstMatch
        XCTAssertTrue(note.waitForExistence(timeout: 15))
        note.tap()
        XCTAssertTrue(body.waitForExistence(timeout: 10))
        XCTAssertEqual(body.value as? String, "Saved from the iOS editor")
    }
}
