import XCTest
@testable import RomanescoKit

final class RecipeYieldScalingTests: XCTestCase {
    private typealias Scaled = RecipeYieldText.Scaled

    func testServingYieldsScaleWithoutAnAuthoredLabel() {
        XCTAssertEqual(RecipeYieldText.scaled("4 servings", by: 2), Scaled(lower: 8, upper: nil, label: nil))
        XCTAssertEqual(RecipeYieldText.scaled("Serves 4", by: 1.5), Scaled(lower: 6, upper: nil, label: nil))
        XCTAssertEqual(RecipeYieldText.scaled("4 Portionen", by: 0.25), Scaled(lower: 1, upper: nil, label: nil))
        XCTAssertEqual(RecipeYieldText.scaled("4", by: 2), Scaled(lower: 8, upper: nil, label: nil))
        XCTAssertEqual(RecipeYieldText.scaled("3, 3 Portionen", by: 2), Scaled(lower: 6, upper: nil, label: nil))
        XCTAssertEqual(RecipeYieldText.scaled("4 servings", by: 0.25)?.isSingular, true)
    }

    func testOtherYieldsScaleTheirCountAndKeepTheAuthoredWord() {
        XCTAssertEqual(RecipeYieldText.scaled("12 pancakes", by: 2), Scaled(lower: 24, upper: nil, label: "pancakes"))
        XCTAssertEqual(RecipeYieldText.scaled("  2 Bleche ", by: 1.5), Scaled(lower: 3, upper: nil, label: "Bleche"))
        XCTAssertEqual(RecipeYieldText.scaled("1 loaf", by: 2), Scaled(lower: 2, upper: nil, label: "loaf"))
        XCTAssertEqual(RecipeYieldText.scaled("1,5 Liter", by: 2), Scaled(lower: 3, upper: nil, label: "Liter"))
        XCTAssertEqual(RecipeYieldText.scaled("12–16 cookies", by: 0.5), Scaled(lower: 6, upper: 8, label: "cookies"))
        XCTAssertEqual(RecipeYieldText.scaled("12-16 large cookies", by: 2)?.label, "large cookies")    }

    func testYieldsWithoutALeadingCountOrWithASecondNumberStayUnscaled() {
        for yield in [
            "", "one 9-inch pie", "Makes 12", "about 12 pancakes",
            "4 servings (about 2 cups)", "1 cake, 24 cm", "12 pancakes à 10 cm",
        ] {
            XCTAssertNil(RecipeYieldText.scaled(yield, by: 2), yield)
        }
    }
}
