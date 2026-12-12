import XCTest

final class ProbeTests: XCTestCase {
    func testIndependentEditsAndAdditionsSurviveRelaunch() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--local"]
        app.launchEnvironment["PROBE_STORE_ID"] = UUID().uuidString
        app.launch()
        app.buttons["Create synthetic recipe"].tap()
        XCTAssertTrue(app.staticTexts["Soup"].exists)
        app.buttons["Change title"].tap()
        app.buttons["Change directions"].tap()
        app.buttons["Add one milk"].tap()
        app.buttons["Add one milk"].tap()
        app.terminate()
        app.launch()
        XCTAssertTrue(app.staticTexts["Soup with beans"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Stir twice"].exists)
        XCTAssertTrue(app.staticTexts["Milk units: 2"].exists)
        XCTAssertTrue(app.staticTexts["Photo SHA-256: 677bb1ab49d29a53b5c9665c547c3302fa0f1cb29c084448e56ba5235c1b4581"].exists)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Apple-local-reopened"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }
}
