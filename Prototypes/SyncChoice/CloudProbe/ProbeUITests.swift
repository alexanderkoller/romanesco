import XCTest

final class ProbeUITests: XCTestCase {
    func testFirstAttachmentPublishesAndFreshReplicaRecoversPhoto() {
        let app = XCUIApplication()
        app.launchEnvironment["PROBE_TEST_RUN"] = UUID().uuidString
        app.launchEnvironment["PROBE_TEST_REPLICA"] = UUID().uuidString
        app.launch()
        app.buttons["Open owner collection"].tap()
        app.buttons["Seed owner recipe and photo"].tap()
        app.buttons["Add one milk"].tap()
        app.buttons["Sync now"].tap()
        let completed = NSPredicate(format: "value CONTAINS %@", "Sync completed.")
        expectation(for: completed, evaluatedWith: app.textViews.firstMatch)
        waitForExpectations(timeout: 15)
        let ownerResult = (app.textViews.firstMatch.value as? String)?.components(separatedBy: "Sync completed.").last
        XCTAssertTrue(ownerResult?.contains("1 recipes, 1 milk") == true)
        XCTAssertTrue(ownerResult?.contains("verified JPEG") == true)

        app.terminate()
        app.launchEnvironment["PROBE_TEST_REPLICA"] = UUID().uuidString
        app.launch()
        app.buttons["Open owner collection"].tap()
        XCTAssertTrue((app.textViews.firstMatch.value as? String)?.contains("0 recipes, 0 milk") == true)
        app.buttons["Sync now"].tap()
        expectation(for: completed, evaluatedWith: app.textViews.firstMatch)
        waitForExpectations(timeout: 15)
        let recovered = (app.textViews.firstMatch.value as? String)?.components(separatedBy: "Sync completed.").last
        XCTAssertEqual(recovered, ownerResult)
    }

    func testOwnerFixturePersistsOffline() {
        let app = XCUIApplication()
        app.launchEnvironment["PROBE_TEST_RUN"] = UUID().uuidString
        app.launchEnvironment["PROBE_TEST_REPLICA"] = UUID().uuidString
        app.launch()
        app.buttons["Open owner collection"].tap()
        app.buttons["Seed owner recipe and photo"].tap()
        app.buttons["Edit title"].tap()
        app.buttons["Add one milk"].tap()
        let log = app.textViews.firstMatch
        let edited = NSPredicate(format: "value CONTAINS %@ AND value CONTAINS %@", "title-", "verified JPEG")
        expectation(for: edited, evaluatedWith: log)
        waitForExpectations(timeout: 5)
        let before = (log.value as? String)?.split(separator: "\n").suffix(2).map(String.init)
        XCTAssertEqual(before?.count, 2)
        app.terminate()
        app.launch()
        let after = (app.textViews.firstMatch.value as? String)?.split(separator: "\n").suffix(2).map(String.init)
        XCTAssertEqual(before, after)
    }
}
