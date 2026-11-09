import XCTest

@MainActor
final class SaffronUITests: XCTestCase {
    private var app: XCUIApplication!
    // XCTest invokes setUpWithError outside the main-actor context it infers
    // for UI-querying test methods. Each XCTestCase instance owns this value.
    private nonisolated(unsafe) var storeID: String!

    override func setUpWithError() throws {
        continueAfterFailure = false
        storeID = "ui-\(UUID().uuidString.lowercased())"
    }

    func testCriticalLocalWorkflow() throws {
        launch(reset: true, seed: "empty")
        createHouseholdIfNeeded()

        XCTAssertTrue(tab("Rezepte", id: "tab.recipes").exists)
        XCTAssertTrue(tab("Wochenplan", id: "tab.planning").exists)
        XCTAssertTrue(tab("Einkauf", id: "tab.shopping").exists)
        XCTAssertTrue(tab("Einstellungen", id: "tab.settings").exists)

        tab("Rezepte", id: "tab.recipes").tap()
        let emptyCreate = app.buttons["recipes.empty.create"]
        if emptyCreate.waitForExistence(timeout: 3) {
            emptyCreate.tap()
        } else {
            app.buttons["recipes.addMenu"].tap()
            app.buttons["Neues Rezept"].tap()
        }
        let name = app.textFields["recipeEditor.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 3))
        name.tap()
        name.typeText("UI Testsuppe")
        let ingredients = app.textViews["recipeEditor.ingredients"]
        XCTAssertTrue(ingredients.exists)
        ingredients.tap()
        ingredients.typeText("1 EL Öl")
        app.buttons["recipeEditor.save"].tap()

        let recipe = app.staticTexts["UI Testsuppe"]
        XCTAssertTrue(recipe.waitForExistence(timeout: 5))
        recipe.tap()
        XCTAssertTrue(app.staticTexts["recipe.title"].waitForExistence(timeout: 3))
        app.buttons["recipe.edit"].tap()
        let editedName = app.textFields["recipeEditor.name"]
        XCTAssertTrue(editedName.waitForExistence(timeout: 3))
        replaceText(in: editedName, with: "UI Testsuppe bearbeitet")
        app.buttons["recipeEditor.save"].tap()
        XCTAssertTrue(app.staticTexts["UI Testsuppe bearbeitet"].waitForExistence(timeout: 5), "Detail must update after editing")
        app.buttons["recipe.addToShopping"].tap()
        let addIngredients = app.buttons["ingredients.addSelected"]
        XCTAssertTrue(addIngredients.waitForExistence(timeout: 3))
        addIngredients.tap()

        tab("Einkauf", id: "tab.shopping").tap()
        let importedIngredient = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'Öl'" )).firstMatch
        XCTAssertTrue(importedIngredient.waitForExistence(timeout: 5), "Selected recipe ingredients must reach the shopping list")
        let item = app.textFields["shopping.newItem"]
        XCTAssertTrue(item.waitForExistence(timeout: 3))
        item.tap()
        item.typeText("Hafermilch")
        app.buttons["shopping.add"].tap()
        let row = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND label CONTAINS[c] %@",
            "shopping.item.", "Hafermilch"
        )).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertTrue(row.label.contains("nicht gekauft"))
        row.tap()
        XCTAssertTrue(waitUntil(timeout: 3) { row.label.contains("gekauft") })
        if app.keyboards.firstMatch.exists {
            let done = app.buttons["shopping.keyboardDone"]
            if done.exists { done.tap() } else { app.keyboards.firstMatch.swipeDown() }
        }

        tab("Wochenplan", id: "tab.planning").tap()
        let addMeal = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'planning.add.'")).firstMatch
        XCTAssertTrue(addMeal.waitForExistence(timeout: 3))
        addMeal.tap()
        let mealTitle = app.textFields["mealEditor.title"]
        XCTAssertTrue(mealTitle.waitForExistence(timeout: 3))
        mealTitle.tap()
        mealTitle.typeText("Abendbrot")
        app.buttons["mealEditor.save"].tap()
        XCTAssertTrue(app.staticTexts["Abendbrot"].waitForExistence(timeout: 5))

        let addLinkedMeal = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'planning.add.'")).firstMatch
        addLinkedMeal.tap()
        app.buttons["mealEditor.recipePicker"].tap()
        XCTAssertTrue(app.navigationBars["Rezept auswählen"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["Freier Eintrag"].exists)
        let plannedRecipe = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier BEGINSWITH %@",
            "mealRecipe."
        )).firstMatch
        XCTAssertTrue(plannedRecipe.waitForExistence(timeout: 3))
        XCTAssertTrue(plannedRecipe.label.localizedCaseInsensitiveContains("UI Testsuppe bearbeitet"))
        plannedRecipe.tap()
        app.buttons["mealEditor.save"].tap()
        let linkedMeal = app.staticTexts["UI Testsuppe bearbeitet"]
        XCTAssertTrue(linkedMeal.waitForExistence(timeout: 5))
        let freeMeal = app.staticTexts["Abendbrot"]
        let linkedRow = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND label CONTAINS[c] %@",
            "planning.meal.", "UI Testsuppe bearbeitet"
        )).firstMatch
        XCTAssertTrue(linkedRow.exists)
        linkedRow.swipeRight()
        let moveUp = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "planning.moveUp.")).firstMatch
        XCTAssertTrue(moveUp.waitForExistence(timeout: 3))
        moveUp.tap()
        XCTAssertTrue(waitUntil(timeout: 5) { linkedMeal.frame.minY < freeMeal.frame.minY },
                      "Moving a meal up must update the visible order")
        linkedMeal.tap()
        let plannedIngredients = app.buttons["mealEditor.addIngredients"]
        XCTAssertTrue(plannedIngredients.waitForExistence(timeout: 3))
        plannedIngredients.tap()
        XCTAssertTrue(app.buttons["ingredients.addSelected"].waitForExistence(timeout: 3))
        app.buttons["ingredients.addSelected"].tap()
        XCTAssertTrue(app.navigationBars["Mahlzeit bearbeiten"].waitForExistence(timeout: 3))
        app.buttons["Abbrechen"].tap()

        app.buttons["planning.nextWeek"].tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'planning.add.'")).firstMatch.waitForExistence(timeout: 3))
        app.buttons["planning.today"].tap()

        tab("Einstellungen", id: "tab.settings").tap()
        XCTAssertTrue(app.buttons["household.members"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["household.sync"].exists)
        XCTAssertTrue(app.buttons["household.settings"].exists)
        let paprikaImport = app.buttons["household.importPaprika"]
        if !paprikaImport.waitForExistence(timeout: 1) { app.swipeUp() }
        XCTAssertTrue(paprikaImport.waitForExistence(timeout: 3))

        relaunch()
        tab("Wochenplan", id: "tab.planning").tap()
        let persistedLinked = app.staticTexts["UI Testsuppe bearbeitet"]
        let persistedFree = app.staticTexts["Abendbrot"]
        XCTAssertTrue(persistedLinked.waitForExistence(timeout: 5))
        XCTAssertTrue(persistedFree.exists)
        XCTAssertLessThan(persistedLinked.frame.minY, persistedFree.frame.minY,
                          "Meal order must survive termination and relaunch")
        tab("Rezepte", id: "tab.recipes").tap()
        XCTAssertTrue(app.staticTexts["UI Testsuppe bearbeitet"].waitForExistence(timeout: 5),
                      "A saved recipe must survive app termination and relaunch")
        attachScreenshot(named: "critical-local-workflow")
    }

    func testLightModeHierarchy() throws {
        if #available(iOS 15.0, *) { XCUIDevice.shared.appearance = .light }
        launch(reset: true, seed: "demo")
        XCTAssertTrue(tab("Rezepte", id: "tab.recipes").waitForExistence(timeout: 8))
        tab("Rezepte", id: "tab.recipes").tap()
        XCTAssertTrue(app.navigationBars["Rezepte"].waitForExistence(timeout: 3))
        let compactRecipeRow = app.buttons["recipes.row.20000000-0000-0000-0000-000000000001"]
        XCTAssertTrue(compactRecipeRow.waitForExistence(timeout: 3))
        XCTAssertLessThanOrEqual(compactRecipeRow.frame.height, 106,
                                 "A regular recipe row should not regain excessive vertical padding")
        attachScreenshot(named: "light-mode-recipes")
        tab("Wochenplan", id: "tab.planning").tap()
        XCTAssertTrue(app.buttons["planning.today"].waitForExistence(timeout: 3))
        attachScreenshot(named: "light-mode-planning")
    }

    func testMeasurementConversionAndAisleOrderingControls() throws {
        launch(reset: true, seed: "empty")
        createHouseholdIfNeeded()

        tab("Einstellungen", id: "tab.settings").tap()
        let settings = app.buttons["household.settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 3))
        settings.tap()
        XCTAssertTrue(app.segmentedControls["settings.measurementSystem"].waitForExistence(timeout: 3))
        let metric = app.segmentedControls["settings.measurementSystem"].buttons["Metrisch"]
        XCTAssertTrue(metric.exists)
        metric.tap()
        app.navigationBars.buttons.firstMatch.tap()

        tab("Rezepte", id: "tab.recipes").tap()
        app.buttons["recipes.addMenu"].tap()
        app.buttons["Neues Rezept"].tap()
        let recipeTitle = "Umrechnungstest \(UUID().uuidString.prefix(6))"
        let uncertainIngredient = "sifted flour \(UUID().uuidString.prefix(6))"
        let name = app.textFields["recipeEditor.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 3))
        name.tap(); name.typeText(recipeTitle)
        let ingredients = app.textViews["recipeEditor.ingredients"]
        ingredients.tap(); ingredients.typeText("1 cup Mehl\n1 cup \(uncertainIngredient)")
        if app.keyboards.firstMatch.exists && app.keyboards.firstMatch.isHittable {
            app.keyboards.firstMatch.swipeDown()
        }
        app.swipeUp()
        let servings = app.textFields["recipeEditor.servings"]
        XCTAssertTrue(servings.waitForExistence(timeout: 3))
        servings.tap(); servings.typeText("4 Portionen")
        app.buttons["recipeEditor.save"].tap()

        let recipe = app.staticTexts[recipeTitle]
        XCTAssertTrue(recipe.waitForExistence(timeout: 5))
        recipe.tap()
        let scale = app.steppers["recipe.scale"]
        XCTAssertTrue(scale.waitForExistence(timeout: 3))
        let conversion = app.descendants(matching: .any)["recipe.convertMeasurements"]
        XCTAssertTrue(conversion.exists)
        let convertedIngredient = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH %@", "120 g Mehl"))
            .firstMatch
        XCTAssertTrue(convertedIngredient.waitForExistence(timeout: 3))
        conversion.tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "1 cup Mehl")).firstMatch.waitForExistence(timeout: 3),
                      "The compact toggle must allow checking original units")
        conversion.tap()
        XCTAssertTrue(convertedIngredient.waitForExistence(timeout: 3))
        let uncertain = app.buttons.matching(NSPredicate(
            format: "label BEGINSWITH %@", "Unsichere Umrechnung für \(uncertainIngredient)"
        )).firstMatch
        XCTAssertTrue(uncertain.waitForExistence(timeout: 3))
        uncertain.tap()
        XCTAssertTrue(app.navigationBars["Umrechnung prüfen"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "vorläufig")).firstMatch.exists)
        XCTAssertTrue(app.staticTexts["Anderes Gewicht"].exists)
        XCTAssertTrue(app.textFields["Eigenes Gewicht in Gramm pro Cup"].exists,
                      "The correction field needs an unambiguous, fully readable accessibility label")
        XCTAssertTrue(app.buttons["measurementReview.correct"].exists)
        XCTAssertTrue(app.buttons["measurementReview.keepOriginal"].exists)
        let confirm = app.buttons["measurementReview.confirm"]
        XCTAssertTrue(confirm.exists)
        attachScreenshot(named: "measurement-review")
        confirm.tap()
        XCTAssertFalse(uncertain.waitForExistence(timeout: 1))
        XCTAssertGreaterThanOrEqual(scale.buttons.count, 2)
        scale.buttons.element(boundBy: 1).tap()
        scale.buttons.element(boundBy: 1).tap()
        XCTAssertTrue(app.staticTexts["6 Portionen (1,5×)"].waitForExistence(timeout: 3))

        tab("Einkauf", id: "tab.shopping").tap()
        let reorder = app.buttons["shopping.reorderAisles"]
        XCTAssertTrue(reorder.waitForExistence(timeout: 3))
        reorder.tap()
        XCTAssertTrue(app.navigationBars["Reihenfolge im Supermarkt"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["Obst & Gemüse"].exists)
        XCTAssertTrue(app.staticTexts["Verschiedenes"].exists)
        XCTAssertTrue(app.buttons["Standardreihenfolge wiederherstellen"].exists)
        XCTAssertTrue(app.buttons["shopping.saveAisleOrder"].exists)
        attachScreenshot(named: "measurement-and-aisle-controls")
    }

    func testCategoryAssignmentRenameAndRelaunch() throws {
        launch(reset: true, seed: "empty")
        createHouseholdIfNeeded()

        tab("Rezepte", id: "tab.recipes").tap()
        app.buttons["recipes.empty.create"].tap()
        let name = app.textFields["recipeEditor.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 3))
        name.tap(); name.typeText("Kategorietest")
        let categories = app.buttons["recipeEditor.categories"]
        for _ in 0..<3 where !categories.exists { app.swipeUp() }
        XCTAssertTrue(categories.waitForExistence(timeout: 3))
        categories.tap()
        let categoryName = app.textFields["recipeCategories.newName"]
        XCTAssertTrue(categoryName.waitForExistence(timeout: 3))
        categoryName.tap(); categoryName.typeText("Schnell")
        app.buttons["recipeCategories.add"].tap()
        XCTAssertTrue(app.staticTexts["Schnell"].waitForExistence(timeout: 3))
        app.buttons["Fertig"].tap()
        app.buttons["recipeEditor.save"].tap()

        let recipe = app.staticTexts["Kategorietest"]
        XCTAssertTrue(recipe.waitForExistence(timeout: 5))
        recipe.tap()
        XCTAssertTrue(app.buttons["recipe.categories"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["recipe.categories"].label.contains("Schnell"))
        app.buttons["recipe.categories"].tap()
        app.buttons["Schnell umbenennen"].tap()
        let editor = app.textFields["categoryEditor.name"]
        XCTAssertTrue(editor.waitForExistence(timeout: 3))
        replaceText(in: editor, with: "Alltag")
        app.buttons["categoryEditor.save"].tap()
        XCTAssertTrue(app.staticTexts["Alltag"].waitForExistence(timeout: 3))
        app.buttons["Fertig"].tap()
        XCTAssertTrue(app.buttons["recipe.categories"].label.contains("Alltag"))

        app.buttons["recipe.edit"].tap()
        XCTAssertTrue(app.navigationBars["Rezept bearbeiten"].waitForExistence(timeout: 3))
        app.buttons["Abbrechen"].tap()
        XCTAssertTrue(app.buttons["recipe.categories"].label.contains("Alltag"),
                      "Cancelling the editor must not clear recipe categories")
        app.buttons["recipe.addToShopping"].tap()
        XCTAssertTrue(app.navigationBars["Zutaten auswählen"].waitForExistence(timeout: 3))
        app.buttons["Abbrechen"].tap()
        XCTAssertTrue(app.buttons["recipe.categories"].label.contains("Alltag"),
                      "Cancelling ingredient selection must not clear recipe categories")

        relaunch()
        tab("Rezepte", id: "tab.recipes").tap()
        XCTAssertTrue(app.staticTexts["Kategorietest"].waitForExistence(timeout: 5))
        app.staticTexts["Kategorietest"].tap()
        XCTAssertTrue(app.buttons["recipe.categories"].label.contains("Alltag"),
                      "Category assignment and rename must survive relaunch")
    }

    private func launch(reset: Bool, seed: String) {
        app = XCUIApplication()
        app.launchEnvironment["SAFFRON_UI_TEST_STORE_ID"] = storeID
        app.launchEnvironment["SAFFRON_UI_TEST_RESET"] = reset ? "1" : "0"
        app.launchEnvironment["SAFFRON_UI_TEST_SEED"] = seed
        app.launchEnvironment["SAFFRON_DISABLE_CLOUD"] = "1"
        app.launch()
        let loading = app.otherElements["startup.loading"]
        if loading.exists {
            XCTAssertTrue(loading.waitForNonExistence(timeout: 10), "Startup must complete without waiting for cloud services")
        }
    }

    private func relaunch() {
        app.terminate()
        launch(reset: false, seed: "empty")
        XCTAssertTrue(tab("Rezepte", id: "tab.recipes").waitForExistence(timeout: 10))
    }

    private func createHouseholdIfNeeded() {
        let create = app.buttons["welcome.createHousehold"]
        if create.waitForExistence(timeout: 2) {
            XCTAssertTrue(app.buttons["welcome.joinHousehold"].exists)
            XCTAssertTrue(app.buttons["welcome.restoreBackup"].exists)
            create.tap()
        }
        XCTAssertTrue(tab("Rezepte", id: "tab.recipes").waitForExistence(timeout: 8))
    }

    private func tab(_ label: String, id: String) -> XCUIElement {
        let identified = app.buttons[id]
        return identified.exists ? identified : app.tabBars.buttons[label]
    }

    private func replaceText(in element: XCUIElement, with value: String) {
        element.tap()
        element.press(forDuration: 1)
        if app.menuItems["Alles auswählen"].waitForExistence(timeout: 1) {
            app.menuItems["Alles auswählen"].tap()
        } else {
            element.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: (element.value as? String)?.count ?? 40))
        }
        element.typeText(value)
    }

    private func waitUntil(timeout: TimeInterval, condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        return condition()
    }

    private func attachScreenshot(named name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
