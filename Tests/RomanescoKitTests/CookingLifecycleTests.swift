import XCTest
@testable import RomanescoKit

final class CookingLifecycleTests: XCTestCase {
    func testIdleTimerRequiresVisibleActiveCookingAndEnabledPreference() {
        var lifecycle = CookingKeepAwakeLifecycle()
        XCTAssertFalse(lifecycle.idleTimerDisabled)

        lifecycle.appear(preferenceEnabled: true, sceneIsActive: true)
        XCTAssertTrue(lifecycle.idleTimerDisabled)

        lifecycle.setSceneActive(false)
        XCTAssertFalse(lifecycle.idleTimerDisabled, "Backgrounding must release the idle-timer request")

        lifecycle.setSceneActive(true)
        XCTAssertTrue(lifecycle.idleTimerDisabled)
        lifecycle.setPreference(false)
        XCTAssertFalse(lifecycle.idleTimerDisabled)

        lifecycle.setPreference(true)
        lifecycle.disappear()
        XCTAssertFalse(lifecycle.idleTimerDisabled, "Closing cooking mode must always release the idle timer")
    }

    func testCookingProgressKeysAreStableAndRevisionScoped() {
        let recipeID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
        let firstRevision = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
        let nextRevision = UUID(uuidString: "00000000-0000-0000-0000-000000000003")!

        XCTAssertEqual(
            CookingProgressStorageKey.step(recipeID: recipeID, revisionID: firstRevision),
            CookingProgressStorageKey.step(recipeID: recipeID, revisionID: firstRevision)
        )
        XCTAssertNotEqual(
            CookingProgressStorageKey.step(recipeID: recipeID, revisionID: firstRevision),
            CookingProgressStorageKey.step(recipeID: recipeID, revisionID: nextRevision)
        )
        XCTAssertNotEqual(
            CookingProgressStorageKey.step(recipeID: recipeID, revisionID: firstRevision),
            CookingProgressStorageKey.ingredients(recipeID: recipeID, revisionID: firstRevision)
        )
    }
}
