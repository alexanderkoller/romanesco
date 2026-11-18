import XCTest

@MainActor
final class RomanescoUITests: XCTestCase {
    private var app: XCUIApplication!
    // XCTest invokes setUpWithError outside the main-actor context it infers
    // for UI-querying test methods. Each XCTestCase instance owns this value.
    private nonisolated(unsafe) var storeID: String!
    private nonisolated(unsafe) var language: String!
    private nonisolated(unsafe) var appearance: String?
    private nonisolated(unsafe) var contentSizeCategory: String?
    private nonisolated(unsafe) var cloudMode: String?
    private nonisolated(unsafe) var chatGPTMode: String?

    override func setUpWithError() throws {
        continueAfterFailure = false
        storeID = "ui-\(UUID().uuidString.lowercased())"
        language = "de"
        appearance = "light"
        contentSizeCategory = nil
        cloudMode = nil
        chatGPTMode = nil
    }

    func testRomanescoBrandingInGermanAndEnglish() throws {
        launch(reset: true, seed: "empty", language: "de")
        XCTAssertTrue(app.staticTexts["Romanesco"].waitForExistence(timeout: 3))
        attachScreenshot(named: "romanesco-welcome-de")

        app.terminate()
        launch(reset: true, seed: "empty", language: "en")
        XCTAssertTrue(app.staticTexts["Romanesco"].waitForExistence(timeout: 3))
        attachScreenshot(named: "romanesco-welcome-en")
    }

    func testInvitationHelpExplainsRecipientStartup() throws {
        launch(reset: true, seed: "empty", language: "de")

        let join = app.buttons["welcome.joinHousehold"]
        XCTAssertTrue(join.waitForExistence(timeout: 3))
        join.tap()

        XCTAssertTrue(app.alerts["So nimmst du eine Einladung an"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS %@", "keine eigene Sammlung erstellen")
        ).firstMatch.exists)
        attachScreenshot(named: "invitation-startup-help")
    }

    func testWelcomeMakesICloudTheDefaultAndOmitsBackupRestore() throws {
        launch(reset: true, seed: "empty", cloudMode: "available")

        XCTAssertTrue(app.buttons["welcome.createHousehold"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["welcome.createLocalHousehold"].exists)
        XCTAssertFalse(app.buttons["welcome.restoreBackup"].exists)
    }

    func testWelcomeOffersLocalCreationOnlyWhenCloudIsUnavailable() throws {
        launch(reset: true, seed: "empty")

        XCTAssertTrue(app.buttons["welcome.createLocalHousehold"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["welcome.createHousehold"].exists)
        XCTAssertFalse(app.buttons["welcome.restoreBackup"].exists)
    }

    func testExistingCollectionInvitationRequiresDestructiveConfirmation() throws {
        launch(reset: true, seed: "demo", shareReplacementWarning: true)

        let alert = app.alerts["Zur geteilten Sammlung wechseln?"]
        XCTAssertTrue(alert.waitForExistence(timeout: 3))
        XCTAssertTrue(alert.staticTexts.matching(NSPredicate(
            format: "label CONTAINS %@ AND label CONTAINS %@",
            "Wiederherstellungssicherung", "keine Daten gelöscht"
        )).firstMatch.exists)
        XCTAssertTrue(alert.buttons["Sichern & wechseln"].exists)
        attachScreenshot(named: "cloud-invitation-replacement-warning")
        alert.buttons["Abbrechen"].tap()
        XCTAssertTrue(alert.waitForNonExistence(timeout: 3))
        XCTAssertTrue(tab("Rezepte", id: "tab.recipes").exists)
        XCTAssertTrue(app.staticTexts["Test-Pasta"].waitForExistence(timeout: 3),
                      "Cancelling an invitation must preserve the current recipes")

        relaunch()
        XCTAssertTrue(app.staticTexts["Test-Pasta"].waitForExistence(timeout: 5),
                      "Cancelling an invitation must remain side-effect-free after restart")
        XCTAssertFalse(app.alerts["Zur geteilten Sammlung wechseln?"].exists)
    }

    func testConfirmingCollectionReplacementJoinsSharedCollection() throws {
        launch(
            reset: true,
            seed: "demo",
            shareReplacementWarning: true,
            cloudMode: "available"
        )

        let alert = app.alerts["Zur geteilten Sammlung wechseln?"]
        XCTAssertTrue(alert.waitForExistence(timeout: 3))
        alert.buttons["Sichern & wechseln"].tap()

        XCTAssertTrue(
            app.staticTexts["Geteiltes Testrezept"].waitForExistence(timeout: 5),
            "Confirming after SwiftUI dismisses the alert must still consume the pending invitation"
        )
        XCTAssertFalse(app.staticTexts["Test-Pasta"].exists)

        relaunch()
        XCTAssertTrue(
            app.staticTexts["Geteiltes Testrezept"].waitForExistence(timeout: 5),
            "The joined shared collection must survive relaunch"
        )
        XCTAssertFalse(app.alerts["Zur geteilten Sammlung wechseln?"].exists)
    }

    func testEnglishCollectionReplacementWarningCancelsWithoutDataLoss() throws {
        launch(reset: true, seed: "demo", language: "en", shareReplacementWarning: true)

        let alert = app.alerts["Switch to Shared Collection?"]
        XCTAssertTrue(alert.waitForExistence(timeout: 3))
        XCTAssertTrue(alert.staticTexts.matching(NSPredicate(
            format: "label CONTAINS %@ AND label CONTAINS %@",
            "recovery backup", "No data is deleted"
        )).firstMatch.exists)
        XCTAssertTrue(alert.buttons["Back Up & Switch"].exists)
        let cancel = alert.buttons["Cancel"]
        XCTAssertTrue(cancel.exists)
        cancel.tap()

        XCTAssertTrue(alert.waitForNonExistence(timeout: 3))
        XCTAssertTrue(tab("Recipes", id: "tab.recipes").exists)
        XCTAssertTrue(app.staticTexts["Test-Pasta"].waitForExistence(timeout: 3),
                      "Cancelling the English warning must preserve user-authored recipe data")

        relaunch()
        XCTAssertTrue(app.staticTexts["Test-Pasta"].waitForExistence(timeout: 5),
                      "Cancellation must remain side-effect-free after restart")
        XCTAssertFalse(app.alerts["Switch to Shared Collection?"].exists)
    }

    func testGermanImportedServingLabelCapitalizesPortionen() throws {
        launch(reset: true, seed: "empty", language: "de")
        createHouseholdIfNeeded()

        tab("Rezepte", id: "tab.recipes").tap()
        app.buttons["recipes.addMenu"].tap()
        app.buttons["Neues Rezept"].tap()
        let title = "Portionstest"
        let name = app.textFields["recipeEditor.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 3))
        name.tap()
        name.typeText(title)
        let ingredients = app.textViews["recipeEditor.ingredients"]
        ingredients.tap()
        ingredients.typeText("1 Prise Salz")
        if app.keyboards.firstMatch.exists && app.keyboards.firstMatch.isHittable {
            app.keyboards.firstMatch.swipeDown()
        }
        app.swipeUp()
        let servings = app.textFields["recipeEditor.servings"]
        XCTAssertTrue(servings.waitForExistence(timeout: 3))
        servings.tap()
        servings.typeText("4 portion(en)")
        app.buttons["recipeEditor.save"].tap()

        let recipe = app.staticTexts[title]
        XCTAssertTrue(recipe.waitForExistence(timeout: 5))
        recipe.tap()
        let scale = app.steppers["recipe.scale"]
        XCTAssertTrue(scale.waitForExistence(timeout: 3))
        XCTAssertTrue(scale.label.contains("4 Portionen"))
    }

    func testEnglishChromePreservesGermanRecipeContent() throws {
        launch(reset: true, seed: "demo", language: "en")

        XCTAssertTrue(tab("Recipes", id: "tab.recipes").exists)
        XCTAssertTrue(tab("Meal Plan", id: "tab.planning").exists)
        XCTAssertTrue(tab("Shopping", id: "tab.shopping").exists)
        XCTAssertTrue(tab("Settings", id: "tab.settings").exists)

        tab("Recipes", id: "tab.recipes").tap()
        XCTAssertTrue(app.navigationBars["Recipes"].waitForExistence(timeout: 3))
        let recipe = app.staticTexts["Test-Pasta"]
        XCTAssertTrue(recipe.waitForExistence(timeout: 3),
                      "Recipe titles are user content and must not be translated")
        recipe.tap()
        let scale = app.steppers["recipe.scale"]
        XCTAssertTrue(scale.waitForExistence(timeout: 3))
        XCTAssertTrue(scale.label.contains("2 servings"))
        XCTAssertTrue(app.staticTexts["1 tbsp Olivenöl"].waitForExistence(timeout: 3))

        tab("Shopping", id: "tab.shopping").tap()
        app.buttons["shopping.reorderAisles"].tap()
        XCTAssertTrue(app.navigationBars["Supermarket Order"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["Produce"].exists)
        XCTAssertTrue(app.staticTexts["Miscellaneous"].exists)
        attachScreenshot(named: "english-localization")
    }

    func testGermanSpoonSymbols() throws {
        launch(reset: true, seed: "demo", language: "de", locale: "en_US")
        tab("Rezepte", id: "tab.recipes").tap()
        let recipe = app.staticTexts["Test-Pasta"]
        XCTAssertTrue(recipe.waitForExistence(timeout: 3))
        recipe.tap()
        XCTAssertTrue(app.staticTexts["1 EL Olivenöl"].waitForExistence(timeout: 3))

        tab("Einstellungen", id: "tab.settings").tap()
        app.buttons["household.settings"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["settings.measurementSystem"].waitForExistence(timeout: 3))
        let cupDisplay = app.descendants(matching: .any)["settings.cupDisplay"]
        XCTAssertTrue(cupDisplay.exists)
        cupDisplay.tap()
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Metrisch umrechnen")).firstMatch.tap()
        attachScreenshot(named: "measurement-settings-german")
    }

    func testEnglishSpoonSymbolsIgnoreGermanRegion() throws {
        launch(reset: true, seed: "demo", language: "en", locale: "de_DE")
        XCTAssertTrue(tab("Recipes", id: "tab.recipes").exists)
        tab("Recipes", id: "tab.recipes").tap()
        let recipe = app.staticTexts["Test-Pasta"]
        XCTAssertTrue(recipe.waitForExistence(timeout: 3))
        recipe.tap()
        XCTAssertTrue(app.staticTexts["1 tbsp Olivenöl"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["120 g Mehl"].exists)
    }

    func testMeasurementPresentationPreferencesOverrideLocaleAndPersist() throws {
        launch(reset: true, seed: "demo", language: "en", locale: "de_DE")

        tab("Settings", id: "tab.settings").tap()
        XCTAssertFalse(app.staticTexts["Overview"].exists)
        XCTAssertTrue(app.buttons["household.sharingAndSync"].exists)
        XCTAssertTrue(app.buttons["household.settings"].exists)
        attachScreenshot(named: "settings-root-hierarchy")
        app.buttons["household.settings"].tap()
        let measurementSystem = app.descendants(matching: .any)["settings.measurementSystem"]
        let cups = app.descendants(matching: .any)["settings.cupDisplay"]
        XCTAssertTrue(measurementSystem.waitForExistence(timeout: 3))
        XCTAssertTrue(cups.exists)
        XCTAssertFalse(app.descendants(matching: .any)["settings.spoonNotation"].exists)
        XCTAssertTrue(measurementSystem.label.contains("Measurement System") || String(describing: measurementSystem.value).contains("Metric"))
        XCTAssertTrue(cups.label.contains("Convert Cups to Metric") || String(describing: cups.value).contains("Convert Cups to Metric"))
        attachScreenshot(named: "measurement-presentation-settings")

        cups.tap()
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Keep Cups")).firstMatch.tap()

        tab("Recipes", id: "tab.recipes").tap()
        app.staticTexts["Test-Pasta"].tap()
        XCTAssertTrue(app.staticTexts["1 tbsp Olivenöl"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["1 cup Mehl"].exists)

        app.terminate()
        launch(reset: false, seed: "demo", language: "en", locale: "de_DE")
        tab("Recipes", id: "tab.recipes").tap()
        app.staticTexts["Test-Pasta"].tap()
        XCTAssertTrue(app.staticTexts["1 tbsp Olivenöl"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["1 cup Mehl"].exists)
    }

    func testEnglishCupConversionEmptyStateIsFullyLocalized() throws {
        launch(reset: true, seed: "empty", language: "en")
        createHouseholdIfNeeded()

        tab("Settings", id: "tab.settings").tap()
        app.buttons["household.settings"].tap()
        let conversions = app.buttons["settings.reviewedConversions"]
        XCTAssertTrue(conversions.waitForExistence(timeout: 3))
        conversions.tap()

        XCTAssertTrue(app.navigationBars["Cup Conversions"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["No Reviewed Conversions"].exists)
        XCTAssertTrue(app.staticTexts["Confirmed or corrected cup weights appear here."].exists)
        XCTAssertFalse(app.staticTexts["Bestätigte oder korrigierte Cup-Gewichte erscheinen hier."].exists)
    }

    func testAIIntegrationExplainsAvailabilityAndLinksToReviewedConversions() throws {
        launch(reset: true, seed: "empty", language: "en")
        createHouseholdIfNeeded()

        tab("Settings", id: "tab.settings").tap()
        let diagnostics = app.buttons["settings.appleIntelligenceDiagnostics"]
        XCTAssertTrue(diagnostics.waitForExistence(timeout: 3))
        diagnostics.tap()

        XCTAssertTrue(app.navigationBars["AI Integration"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.descendants(matching: .any)["intelligence.status"].exists)
        XCTAssertFalse(app.textFields["intelligence.ingredient"].exists,
                       "A developer-only model probe must not appear in production settings")
        let reviewed = app.buttons["settings.reviewedConversions"]
        XCTAssertTrue(reviewed.exists)
        reviewed.tap()
        XCTAssertTrue(app.staticTexts["No Reviewed Conversions"].waitForExistence(timeout: 3),
                      "AI Integration should lead to the user-reviewable conversion decisions")
        attachScreenshot(named: "ai-integration")
    }

    func testAIMealPlannerIsNotExposedOnIOS() throws {
        launch(reset: true, seed: "demo", chatGPTMode: "connected-plan")

        tab("Einstellungen", id: "tab.settings").tap()
        XCTAssertFalse(app.buttons["settings.aiProvider"].exists)
        XCTAssertTrue(
            app.buttons["settings.appleIntelligenceDiagnostics"].exists,
            "Removing AI meal planning must not remove Apple Intelligence cup-conversion diagnostics"
        )

        tab("Wochenplan", id: "tab.planning").tap()
        XCTAssertFalse(app.buttons["planning.aiPlan"].exists)
        XCTAssertTrue(app.buttons["planning.today"].exists)
        attachScreenshot(named: "ai-meal-planner-removed")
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
        XCTAssertTrue(app.navigationBars["Zur Einkaufsliste hinzufügen"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["Alle"].exists)
        XCTAssertFalse(app.buttons["Keine"].exists)
        let ingredientSelection = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Öl")).firstMatch
        XCTAssertTrue(ingredientSelection.waitForExistence(timeout: 3))
        XCTAssertEqual(ingredientSelection.value as? String, "Ausgewählt", "Ingredients should be selected by default")
        ingredientSelection.tap()
        XCTAssertEqual(ingredientSelection.value as? String, "Nicht ausgewählt", "Each default selection should remain removable")
        ingredientSelection.tap()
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
        row.tap()
        XCTAssertTrue(app.buttons["Details"].waitForExistence(timeout: 3))
        app.buttons["Details"].tap()
        XCTAssertTrue(app.navigationBars["Artikel bearbeiten"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.descendants(matching: .any)["shoppingDetail.aisle"].exists)
        app.buttons["Abbrechen"].tap()

        let checkbox = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND label CONTAINS[c] %@",
            "shopping.checkbox.", "Hafermilch"
        )).firstMatch
        XCTAssertTrue(checkbox.waitForExistence(timeout: 3))
        XCTAssertTrue(checkbox.label.contains("nicht gekauft"))
        checkbox.tap()
        XCTAssertTrue(waitUntil(timeout: 3) { checkbox.label.contains("gekauft") })
        if app.keyboards.firstMatch.exists {
            let done = app.buttons["shopping.keyboardDone"]
            if done.exists { done.tap() } else { app.keyboards.firstMatch.swipeDown() }
        }

        tab("Rezepte", id: "tab.recipes").tap()
        let planningRecipe = app.staticTexts["UI Testsuppe bearbeitet"]
        XCTAssertTrue(planningRecipe.waitForExistence(timeout: 5))
        planningRecipe.tap()
        app.buttons["recipe.addToMealPlan"].tap()
        XCTAssertTrue(app.navigationBars["Mahlzeit hinzufügen"].waitForExistence(timeout: 3))
        app.buttons["mealPlanQuickAdd.save"].tap()

        tab("Wochenplan", id: "tab.planning").tap()
        XCTAssertFalse(app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH 'planning.add.'"
        )).firstMatch.exists)
        let linkedRow = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND label CONTAINS[c] %@",
            "planning.meal.", "UI Testsuppe bearbeitet"
        )).firstMatch
        XCTAssertTrue(linkedRow.waitForExistence(timeout: 5))
        linkedRow.tap()
        XCTAssertTrue(app.buttons["recipe.addToShopping"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.navigationBars["Mahlzeit bearbeiten"].exists)
        app.buttons["recipe.addToShopping"].tap()
        XCTAssertTrue(app.buttons["ingredients.addSelected"].waitForExistence(timeout: 3))
        app.buttons["ingredients.addSelected"].tap()
        XCTAssertTrue(app.buttons["recipe.addToShopping"].waitForExistence(timeout: 3))

        tab("Wochenplan", id: "tab.planning").tap()
        app.buttons["planning.nextWeek"].tap()
        XCTAssertFalse(app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH 'planning.add.'"
        )).firstMatch.exists)
        app.buttons["planning.today"].tap()

        tab("Einstellungen", id: "tab.settings").tap()
        XCTAssertTrue(app.buttons["household.sharingAndSync"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["household.settings"].exists)
        let paprikaImport = app.buttons["household.importPaprika"]
        if !paprikaImport.waitForExistence(timeout: 1) { app.swipeUp() }
        XCTAssertTrue(paprikaImport.waitForExistence(timeout: 3))

        relaunch()
        tab("Wochenplan", id: "tab.planning").tap()
        let persistedLinked = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND label CONTAINS[c] %@",
            "planning.meal.", "UI Testsuppe bearbeitet"
        )).firstMatch
        XCTAssertTrue(persistedLinked.waitForExistence(timeout: 5))
        tab("Rezepte", id: "tab.recipes").tap()
        XCTAssertTrue(app.staticTexts["UI Testsuppe bearbeitet"].waitForExistence(timeout: 5),
                      "A saved recipe must survive app termination and relaunch")
        attachScreenshot(named: "critical-local-workflow")
    }

    func testPrivateCloudSyncActivatesBeforeSharingAndSurvivesRelaunch() throws {
        launch(reset: true, seed: "empty", cloudMode: "available")
        createHouseholdIfNeeded()

        tab("Einstellungen", id: "tab.settings").tap()
        app.buttons["household.sharingAndSync"].tap()

        let connectionStatus = app.descendants(matching: .any)["sync.connectionStatus"]
        XCTAssertTrue(connectionStatus.waitForExistence(timeout: 3))
        XCTAssertTrue(connectionStatus.label.contains("Nur auf diesem iPhone"))

        let sync = app.buttons["sync.refresh"]
        XCTAssertTrue(sync.waitForExistence(timeout: 3))
        XCTAssertTrue(sync.label.contains("iCloud-Synchronisierung aktivieren"))
        sync.tap()
        XCTAssertTrue(waitUntil(timeout: 5) {
            connectionStatus.label.contains("Privat mit iCloud synchronisiert")
        })
        XCTAssertTrue((sync.value as? String)?.contains("Synchronisierung abgeschlossen") == true)

        let invite = app.buttons["household.invite"]
        XCTAssertTrue(invite.exists, "Private synchronization must not replace the separate family-sharing action")
        attachScreenshot(named: "private-icloud-sync")

        relaunch()
        tab("Einstellungen", id: "tab.settings").tap()
        app.buttons["household.sharingAndSync"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["sync.connectionStatus"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.descendants(matching: .any)["sync.connectionStatus"].label.contains("Privat mit iCloud synchronisiert"))
    }

    func testPrivateCloudSyncUnavailableShowsRecoveryFeedback() throws {
        launch(reset: true, seed: "empty")
        createHouseholdIfNeeded()

        tab("Einstellungen", id: "tab.settings").tap()
        app.buttons["household.sharingAndSync"].tap()

        let sync = app.buttons["sync.refresh"]
        XCTAssertTrue(sync.waitForExistence(timeout: 3))
        sync.tap()
        let alert = app.alerts["Fehler"]
        XCTAssertTrue(alert.waitForExistence(timeout: 3))
        XCTAssertTrue(alert.staticTexts["iCloud ist auf diesem Gerät nicht verfügbar."].exists)
        alert.buttons["OK"].tap()
        let syncFeedback = app.descendants(matching: .any)["sync.feedback"]
        XCTAssertTrue(syncFeedback.waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(
            format: "label CONTAINS %@", "Prüfe, ob du bei iCloud angemeldet bist"
        )).firstMatch.exists)
        XCTAssertTrue(app.descendants(matching: .any)["sync.connectionStatus"].label.contains("Nur auf diesem iPhone"))
        attachScreenshot(named: "private-icloud-sync-unavailable")
    }

    func testSharingShowsMultipleParticipantsAndPersistsAssignedName() throws {
        launch(reset: true, seed: "empty", participantFixtures: true)
        createHouseholdIfNeeded()
        tab("Einstellungen", id: "tab.settings").tap()
        app.buttons["household.sharingAndSync"].tap()

        XCTAssertTrue(app.buttons["household.participant.ui-owner"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["household.participant.ui-member-1"].exists)
        XCTAssertTrue(app.buttons["household.participant.ui-member-2"].exists)
        XCTAssertTrue(app.staticTexts["Einladung ausstehend"].exists)
        attachScreenshot(named: "multiple-household-participants")

        app.buttons["household.participant.ui-member-1"].tap()
        let name = app.textFields["household.memberName"]
        XCTAssertTrue(name.waitForExistence(timeout: 3))
        replaceText(in: name, with: "Mara Küche")
        app.buttons["Sichern"].tap()
        XCTAssertTrue(app.staticTexts["Mara Küche"].waitForExistence(timeout: 3))

        app.terminate()
        launch(reset: false, seed: "empty", participantFixtures: true)
        tab("Einstellungen", id: "tab.settings").tap()
        app.buttons["household.sharingAndSync"].tap()
        XCTAssertTrue(app.staticTexts["Mara Küche"].waitForExistence(timeout: 3))
    }

    func testCurrentUserRowUsesDuWithoutRequestingAName() throws {
        launch(reset: true, seed: "empty", participantFixtures: true)
        createHouseholdIfNeeded()
        tab("Einstellungen", id: "tab.settings").tap()
        app.buttons["household.sharingAndSync"].tap()

        let owner = app.descendants(matching: .any)["household.participant.ui-owner"]
        XCTAssertTrue(owner.waitForExistence(timeout: 3))
        XCTAssertTrue(owner.label.contains("Du"))
        XCTAssertFalse(app.buttons["household.participant.ui-owner"].exists)
        attachScreenshot(named: "current-household-participant-uses-du")
    }

    func testPendingHouseholdInvitationCanBeRevoked() throws {
        launch(reset: true, seed: "empty", participantFixtures: true)
        createHouseholdIfNeeded()
        tab("Einstellungen", id: "tab.settings").tap()
        app.buttons["household.sharingAndSync"].tap()

        let pending = app.buttons["household.participant.ui-member-2"]
        XCTAssertTrue(pending.waitForExistence(timeout: 3))
        pending.tap()
        app.buttons["household.revokeInvitation"].tap()
        attachScreenshot(named: "revoke-pending-invitation-confirmation")
        app.alerts.firstMatch.buttons["Zurückziehen"].tap()

        XCTAssertFalse(pending.waitForExistence(timeout: 2))
        XCTAssertTrue(app.buttons["household.participant.ui-member-1"].exists)
        XCTAssertTrue(app.buttons["household.participant.ui-owner"].exists)
    }

    func testSharingInvitationPresentsSystemActivitiesInsteadOfBlankSheet() throws {
        launch(reset: true, seed: "empty", participantFixtures: true)
        createHouseholdIfNeeded()
        tab("Einstellungen", id: "tab.settings").tap()
        app.buttons["household.sharingAndSync"].tap()

        let create = app.buttons["household.invite"]
        XCTAssertTrue(create.waitForExistence(timeout: 3))
        create.tap()

        let messages = app.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS[c] %@ OR label CONTAINS[c] %@", "Nachrichten", "Messages")
        ).firstMatch
        let copy = app.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS[c] %@ OR label CONTAINS[c] %@", "Kopieren", "Copy")
        ).firstMatch
        _ = messages.waitForExistence(timeout: 5)
        attachScreenshot(named: "cloud-invitation-system-activities")
        let hierarchy = XCTAttachment(string: app.debugDescription)
        hierarchy.name = "cloud-invitation-system-activities-hierarchy"
        hierarchy.lifetime = .keepAlways
        add(hierarchy)
        XCTAssertTrue(messages.exists || copy.waitForExistence(timeout: 2))
    }

    func testLightModeHierarchy() throws {
        if #available(iOS 15.0, *) { XCUIDevice.shared.appearance = .light }
        launch(reset: true, seed: "demo")
        let recipes = language == "de" ? "Rezepte" : "Recipes"
        XCTAssertTrue(tab(recipes, id: "tab.recipes").waitForExistence(timeout: 8))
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

    func testPrivateNetworkImportExplainsBlockAndRecovery() throws {
        launch(reset: true, seed: "demo", privateNetworkErrorHost: "192.168.4.2")
        tab("Rezepte", id: "tab.recipes").tap()
        app.buttons["recipes.addMenu"].tap()
        app.buttons["URL aus Zwischenablage importieren"].tap()

        let explanation = app.descendants(matching: .any).matching(NSPredicate(
            format: "label CONTAINS %@ AND label CONTAINS %@",
            "192.168.4.2", "öffentlich erreichbare HTTPS-Adresse"
        )).firstMatch
        XCTAssertTrue(explanation.waitForExistence(timeout: 3))
        XCTAssertTrue(explanation.label.contains("Rezepttext"))
        XCTAssertTrue(explanation.label.contains("derzeit nicht aktiviert"))
        attachScreenshot(named: "private-network-import-explanation")
    }

    func testManualTextImportValidatesEditableTitleAndPersistsUnicode() throws {
        launch(reset: true, seed: "empty", language: "en")
        createHouseholdIfNeeded()

        tab("Recipes", id: "tab.recipes").tap()
        let importClipboard = app.buttons["recipes.empty.importClipboard"]
        XCTAssertTrue(importClipboard.waitForExistence(timeout: 3))
        importClipboard.tap()

        let text = app.textViews["clipboardImport.text"]
        XCTAssertTrue(text.waitForExistence(timeout: 3))
        text.tap()
        text.typeText("Temporary title\nIngredients\n1 1/2 tbsp jalapeño 🌶\nDirections\nCrème brûlée gently.\nServe 日本語.")
        if app.keyboards.firstMatch.exists && app.keyboards.firstMatch.isHittable {
            app.keyboards.firstMatch.swipeDown()
        }
        let analyze = app.buttons["clipboardImport.analyze"]
        XCTAssertTrue(analyze.isEnabled)
        analyze.tap()

        let title = app.textFields["importReview.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertEqual(title.value as? String, "Temporary title")
        replaceText(in: title, with: "   ")
        let save = app.buttons["importReview.save"]
        XCTAssertTrue(save.exists)
        XCTAssertFalse(save.isEnabled, "Whitespace-only imported titles must never be committed")

        let durableTitle = "Crème brûlée 🍮 – 日本語"
        replaceText(in: title, with: durableTitle)
        XCTAssertTrue(save.isEnabled)
        save.tap()

        let imported = app.staticTexts[durableTitle]
        XCTAssertTrue(imported.waitForExistence(timeout: 5))
        imported.tap()
        let importedIngredient = app.staticTexts.matching(NSPredicate(
            format: "label CONTAINS %@ AND label CONTAINS %@",
            "jalapeño", "🌶"
        )).firstMatch
        XCTAssertTrue(importedIngredient.waitForExistence(timeout: 3),
                      "Imported ingredient text and Unicode must remain visible after display formatting")
        let importedDirections = app.staticTexts.matching(NSPredicate(
            format: "label CONTAINS %@ AND label CONTAINS %@",
            "Crème brûlée gently.", "Serve 日本語."
        )).firstMatch
        XCTAssertTrue(importedDirections.exists,
                      "Blank-line-normalized directions must retain every imported Unicode step")

        relaunch()
        tab("Recipes", id: "tab.recipes").tap()
        XCTAssertTrue(app.staticTexts[durableTitle].waitForExistence(timeout: 5),
                      "An edited imported title must survive process restart")
    }

    func testRecipeDetailAddsLinkedMealToPlan() throws {
        if #available(iOS 15.0, *) { XCUIDevice.shared.appearance = .light }
        launch(reset: true, seed: "demo")

        tab("Rezepte", id: "tab.recipes").tap()
        let recipe = app.buttons["recipes.row.20000000-0000-0000-0000-000000000001"]
        XCTAssertTrue(recipe.waitForExistence(timeout: 3))
        recipe.tap()

        let addToMealPlan = app.buttons["recipe.addToMealPlan"]
        XCTAssertTrue(addToMealPlan.waitForExistence(timeout: 3))
        let addToShopping = app.buttons["recipe.addToShopping"]
        XCTAssertTrue(addToShopping.isHittable)
        XCTAssertTrue(app.buttons["recipe.edit"].isHittable)
        XCTAssertFalse(app.buttons["recipe.cook"].exists)
        attachScreenshot(named: "recipe-add-to-meal-plan")
        addToMealPlan.tap()

        XCTAssertTrue(app.navigationBars["Mahlzeit hinzufügen"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["mealPlanQuickAdd.monthTitle"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.descendants(matching: .any)["mealPlanQuickAdd.mealLegend"].exists)
        let plannedDay = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND value == %@",
            "mealPlanQuickAdd.date.", "Mahlzeit geplant"
        )).firstMatch
        XCTAssertTrue(plannedDay.waitForExistence(timeout: 3))
        XCTAssertFalse(app.descendants(matching: .any)["mealPlanQuickAdd.slot"].exists)
        XCTAssertFalse(app.textFields["mealEditor.title"].exists)
        XCTAssertFalse(app.steppers["mealEditor.multiplier"].exists)
        attachScreenshot(named: "meal-plan-quick-add")
        app.buttons["mealPlanQuickAdd.save"].tap()

        tab("Wochenplan", id: "tab.planning").tap()
        XCTAssertTrue(app.buttons["planning.today"].waitForExistence(timeout: 3))
        XCTAssertEqual(plannedMealCount(named: "Test-Pasta"), 2,
                       "Adding from recipe detail must append a second linked meal for today")

        relaunch()
        tab("Wochenplan", id: "tab.planning").tap()
        XCTAssertTrue(app.buttons["planning.today"].waitForExistence(timeout: 3))
        XCTAssertEqual(plannedMealCount(named: "Test-Pasta"), 2,
                       "The recipe-detail meal must persist across restart")
    }

    func testMealPlanEntryOpensRecipeAndDragsToAnotherDay() throws {
        launch(reset: true, seed: "demo")
        tab("Wochenplan", id: "tab.planning").tap()
        XCTAssertFalse(app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH 'planning.add.'"
        )).firstMatch.exists)

        let meal = app.buttons.matching(identifier: "planning.meal.30000000-0000-0000-0000-000000000001").firstMatch
        XCTAssertTrue(meal.waitForExistence(timeout: 3))
        attachScreenshot(named: "meal-plan-without-inline-add")
        let initialDate = meal.value as? String

        let dateFormatter = DateFormatter()
        dateFormatter.calendar = Calendar(identifier: .gregorian)
        dateFormatter.locale = Locale(identifier: "en_US_POSIX")
        dateFormatter.dateFormat = "yyyy-MM-dd"
        var calendar = Calendar.current
        calendar.timeZone = .current
        let daysSinceSaturday = (calendar.component(.weekday, from: Date()) - 7 + 7) % 7
        let weekStart = try XCTUnwrap(calendar.date(byAdding: .day, value: -daysSinceSaturday, to: Date()))
        let tomorrow = try XCTUnwrap(calendar.date(byAdding: .day, value: 1, to: weekStart))
        let destinationHeader = app.descendants(matching: .any).matching(
            identifier: "planning.dayHeader.\(dateFormatter.string(from: tomorrow))"
        ).firstMatch
        XCTAssertTrue(destinationHeader.waitForExistence(timeout: 3))
        let destination = app.descendants(matching: .any).matching(
            identifier: "planning.dropZone.\(dateFormatter.string(from: tomorrow))"
        ).firstMatch
        XCTAssertTrue(destination.waitForExistence(timeout: 3))
        XCTAssertGreaterThanOrEqual(
            destination.frame.minY,
            destinationHeader.frame.maxY,
            "Hovering the date must not activate the insertion drop zone"
        )
        XCTAssertLessThanOrEqual(
            destination.frame.height,
            26,
            "The resting drop target must remain a compact insertion strip"
        )
        let dayAfterTomorrow = try XCTUnwrap(calendar.date(byAdding: .day, value: 2, to: weekStart))
        let followingHeader = app.descendants(matching: .any).matching(
            identifier: "planning.dayHeader.\(dateFormatter.string(from: dayAfterTomorrow))"
        ).firstMatch
        XCTAssertTrue(followingHeader.exists)
        XCTAssertLessThan(
            followingHeader.frame.minY - destinationHeader.frame.maxY,
            80,
            "The resting insertion strip must remain compact"
        )
        let lastDay = try XCTUnwrap(calendar.date(byAdding: .day, value: 6, to: weekStart))
        let lastHeader = app.descendants(matching: .any).matching(
            identifier: "planning.dayHeader.\(dateFormatter.string(from: lastDay))"
        ).firstMatch
        XCTAssertTrue(
            lastHeader.isHittable,
            "All seven day headers should remain visible without scrolling on a standard phone"
        )
        let sourceCoordinate = meal.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let destinationCoordinate = destination.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        sourceCoordinate.press(
            forDuration: 1,
            thenDragTo: destinationCoordinate,
            withVelocity: .slow,
            thenHoldForDuration: 0.5
        )

        XCTAssertTrue(waitUntil(timeout: 5) {
            let currentMeal = self.app.buttons
                .matching(identifier: "planning.meal.30000000-0000-0000-0000-000000000001")
                .firstMatch
            return (currentMeal.value as? String) != initialDate
        }, "Dragging a meal to another day must update its planned date")
        let movedDate = app.buttons
            .matching(identifier: "planning.meal.30000000-0000-0000-0000-000000000001")
            .firstMatch.value as? String

        meal.tap()
        XCTAssertTrue(app.buttons["recipe.addToShopping"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.navigationBars["Mahlzeit bearbeiten"].exists)

        relaunch()
        tab("Wochenplan", id: "tab.planning").tap()
        let persistedMeal = app.buttons.matching(identifier: "planning.meal.30000000-0000-0000-0000-000000000001").firstMatch
        XCTAssertTrue(persistedMeal.waitForExistence(timeout: 5))
        XCTAssertEqual(persistedMeal.value as? String, movedDate)
        persistedMeal.swipeLeft()
        XCTAssertTrue(app.buttons["Löschen"].waitForExistence(timeout: 3))
    }

    func testMealPlanSupportsAccessibilityTextSizes() throws {
        launch(
            reset: true,
            seed: "demo",
            contentSizeCategory: "UICTContentSizeCategoryAccessibilityExtraExtraExtraLarge"
        )
        tab("Wochenplan", id: "tab.planning").tap()

        let meal = app.buttons
            .matching(identifier: "planning.meal.30000000-0000-0000-0000-000000000001")
            .firstMatch
        let dateFormatter = DateFormatter()
        dateFormatter.calendar = Calendar(identifier: .gregorian)
        dateFormatter.locale = Locale(identifier: "en_US_POSIX")
        dateFormatter.dateFormat = "yyyy-MM-dd"
        let todayHeader = app.descendants(matching: .any).matching(
            identifier: "planning.dayHeader.\(dateFormatter.string(from: Date()))"
        ).firstMatch

        XCTAssertTrue(meal.waitForExistence(timeout: 3))
        XCTAssertTrue(todayHeader.exists)
        XCTAssertTrue(meal.label.contains("Test-Pasta"), "The meal title must remain exposed in full")
        XCTAssertTrue(app.buttons["planning.today"].isHittable)
        attachScreenshot(named: "meal-plan-accessibility-text")
    }

    func testMealPlanCalendarDarkAppearance() throws {
        launch(reset: true, seed: "demo", appearance: "dark")
        defer { app.terminate() }

        tab("Rezepte", id: "tab.recipes").tap()
        let recipe = app.buttons["recipes.row.20000000-0000-0000-0000-000000000001"]
        XCTAssertTrue(recipe.waitForExistence(timeout: 3))
        recipe.tap()
        app.buttons["recipe.addToMealPlan"].tap()
        let plannedDay = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND value == %@",
            "mealPlanQuickAdd.date.", "Mahlzeit geplant"
        )).firstMatch
        XCTAssertTrue(plannedDay.waitForExistence(timeout: 3))
        XCTAssertTrue(plannedDay.isHittable)
        XCTAssertFalse(app.descendants(matching: .any)["mealPlanQuickAdd.mealLegend"].exists)
        attachScreenshot(named: "meal-plan-quick-add-dark")
        app.buttons["Abbrechen"].tap()

        tab("Einkauf", id: "tab.shopping").tap()
        XCTAssertTrue(app.navigationBars["Einkauf"].waitForExistence(timeout: 3))
        attachScreenshot(named: "shopping-dark")

        tab("Einstellungen", id: "tab.settings").tap()
        XCTAssertTrue(app.navigationBars["Einstellungen"].waitForExistence(timeout: 3))
        attachScreenshot(named: "settings-dark")
    }

    func testShoppingSupportsAccessibilityTextSizes() throws {
        launch(
            reset: true,
            seed: "empty",
            contentSizeCategory: "UICTContentSizeCategoryAccessibilityExtraExtraExtraLarge"
        )
        createHouseholdIfNeeded()

        tab("Einkauf", id: "tab.shopping").tap()
        let field = app.textFields["shopping.newItem"]
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        field.tap()
        field.typeText("Zwei Packungen besonders lange Vollkorn-Spaghetti")
        app.buttons["shopping.add"].tap()

        let row = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND label CONTAINS[c] %@",
            "shopping.item.", "Vollkorn-Spaghetti"
        )).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertGreaterThan(row.frame.height, 44, "Long shopping items should wrap at accessibility text sizes")
        let checkbox = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND label CONTAINS[c] %@",
            "shopping.checkbox.", "Vollkorn-Spaghetti"
        )).firstMatch
        XCTAssertTrue(checkbox.waitForExistence(timeout: 3))
        XCTAssertGreaterThanOrEqual(checkbox.frame.width, 44)
        XCTAssertGreaterThanOrEqual(checkbox.frame.height, 44)
        XCTAssertGreaterThanOrEqual(checkbox.frame.minX, 0, "Checkbox must remain visibly inside the screen")
        XCTAssertLessThanOrEqual(checkbox.frame.maxX, row.frame.minX + 1, "Checkbox must keep its own leading column")
        XCTAssertLessThanOrEqual(abs(checkbox.frame.minY - row.frame.minY), 2, "Checkbox must align with the first ingredient line")
        attachScreenshot(named: "shopping-accessibility-text")
    }

    func testShoppingMergedRowUsesCheckboxAndSharedAisleDetails() throws {
        if #available(iOS 15.0, *) { XCUIDevice.shared.appearance = .light }
        launch(reset: true, seed: "empty")
        createHouseholdIfNeeded()

        tab("Einkauf", id: "tab.shopping").tap()
        let field = app.textFields["shopping.newItem"]
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        for _ in 0..<2 {
            field.tap()
            field.typeText("1 kg Äpfel")
            app.buttons["shopping.add"].tap()
        }

        let merged = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND label CONTAINS[c] %@",
            "shopping.aggregate.", "Äpfel"
        )).firstMatch
        XCTAssertTrue(merged.waitForExistence(timeout: 5))
        let mergedCheckbox = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND label CONTAINS[c] %@",
            "shopping.aggregateCheckbox.", "Äpfel"
        )).firstMatch
        XCTAssertTrue(mergedCheckbox.exists)
        XCTAssertFalse(merged.frame.intersects(mergedCheckbox.frame), "Checkbox and detail actions must have distinct hit regions")

        merged.tap()
        XCTAssertTrue(app.buttons["Obst & Gemüse"].waitForExistence(timeout: 3))
        let details = app.buttons["Details"].firstMatch
        let backwaren = app.buttons["Backwaren"]
        let drogerie = app.buttons["Drogerie"]
        let getraenke = app.buttons["Getränke"]
        XCTAssertTrue(details.waitForExistence(timeout: 3))
        XCTAssertTrue(backwaren.exists)
        XCTAssertTrue(drogerie.exists)
        XCTAssertTrue(getraenke.exists)
        XCTAssertFalse(app.staticTexts["Einkaufskategorie"].exists)
        XCTAssertLessThan(details.frame.minY, backwaren.frame.minY)
        XCTAssertLessThan(backwaren.frame.minY, drogerie.frame.minY)
        XCTAssertLessThan(drogerie.frame.minY, getraenke.frame.minY)
        attachScreenshot(named: "shopping-fast-aisle-chooser")
        app.buttons["Obst & Gemüse"].tap()
        XCTAssertTrue(app.staticTexts["Obst & Gemüse"].waitForExistence(timeout: 5))
        XCTAssertTrue(merged.waitForExistence(timeout: 3))

        merged.tap()
        XCTAssertTrue(details.waitForExistence(timeout: 3))
        details.tap()
        XCTAssertTrue(app.navigationBars["Zusammengefasster Artikel"].waitForExistence(timeout: 3))
        XCTAssertEqual(app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@",
            "shoppingDetail.contribution."
        )).count, 2)
        let firstContribution = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@",
            "shoppingDetail.contribution."
        )).firstMatch
        firstContribution.tap()
        let contributionName = app.textFields["shoppingEditor.name"]
        XCTAssertTrue(contributionName.waitForExistence(timeout: 3))
        replaceText(in: contributionName, with: "2 kg Äpfel")
        app.navigationBars["Artikel bearbeiten"].buttons["Sichern"].tap()
        XCTAssertTrue(app.navigationBars["Zusammengefasster Artikel"].waitForExistence(timeout: 3))

        app.buttons["shoppingDetail.save"].tap()

        XCTAssertTrue(merged.waitForExistence(timeout: 5))
        merged.tap()
        XCTAssertTrue(app.buttons["Milchprodukte"].waitForExistence(timeout: 3))
        app.buttons["Milchprodukte"].tap()
        XCTAssertTrue(app.staticTexts["Milchprodukte"].waitForExistence(timeout: 5))
        XCTAssertTrue(merged.waitForExistence(timeout: 3))
        XCTAssertTrue(merged.label.contains("3 kg Äpfel"), "Moving a merged row must not overwrite a newer contribution edit")
        attachScreenshot(named: "shopping-merged-row-actions")

        merged.tap()
        XCTAssertTrue(app.buttons["Details"].waitForExistence(timeout: 3))
        app.buttons["Details"].tap()
        XCTAssertTrue(app.navigationBars["Zusammengefasster Artikel"].waitForExistence(timeout: 3))
        let editedContribution = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND label CONTAINS[c] %@",
            "shoppingDetail.contribution.", "2 kg Äpfel"
        )).firstMatch
        XCTAssertTrue(editedContribution.waitForExistence(timeout: 3))
        editedContribution.tap()
        let purchased = app.switches["shoppingEditor.purchased"]
        XCTAssertTrue(purchased.waitForExistence(timeout: 3))
        XCTAssertEqual(purchased.value as? String, "0")
        purchased.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        XCTAssertEqual(purchased.value as? String, "1")
        app.navigationBars["Artikel bearbeiten"].buttons["Sichern"].tap()
        XCTAssertTrue(app.navigationBars["Zusammengefasster Artikel"].waitForExistence(timeout: 3))
        app.buttons["shoppingDetail.save"].tap()

        let purchasedContribution = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND label CONTAINS[c] %@",
            "shopping.item.", "2 kg Äpfel"
        )).firstMatch
        XCTAssertTrue(purchasedContribution.waitForExistence(timeout: 5),
                      "Purchasing one contribution must move it to the purchased section")
        XCTAssertTrue(app.staticTexts["Gekauft"].exists)
        attachScreenshot(named: "shopping-individual-contribution-purchased")
    }

    func testRecipeDetailShoppingSheetPreservesScaleAndMetricSelection() throws {
        if #available(iOS 15.0, *) { XCUIDevice.shared.appearance = .light }
        launch(reset: true, seed: "demo")

        tab("Rezepte", id: "tab.recipes").tap()
        let recipe = app.buttons["recipes.row.20000000-0000-0000-0000-000000000001"]
        XCTAssertTrue(recipe.waitForExistence(timeout: 3))
        recipe.tap()

        let scale = app.steppers["recipe.scale"]
        XCTAssertTrue(scale.waitForExistence(timeout: 3))
        scale.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        XCTAssertTrue(((scale.value as? String) ?? "").contains("1,25"))

        app.buttons["recipe.addToShopping"].tap()
        XCTAssertTrue(app.navigationBars["Zur Einkaufsliste hinzufügen"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["Alle"].exists)
        XCTAssertFalse(app.buttons["Keine"].exists)

        XCTAssertFalse(app.steppers["ingredients.multiplier"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["ingredients.convertMeasurements"].exists)
        XCTAssertTrue(app.staticTexts["150 g Mehl"].waitForExistence(timeout: 3))

        let pastaSelection = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Pasta")).firstMatch
        let oilSelection = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Olivenöl")).firstMatch
        let flourSelection = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Mehl")).firstMatch
        for selection in [pastaSelection, oilSelection, flourSelection] {
            XCTAssertTrue(selection.exists)
            XCTAssertEqual(selection.value as? String, "Ausgewählt")
        }
        pastaSelection.tap()
        let addSelected = app.buttons["ingredients.addSelected"]
        XCTAssertTrue(addSelected.waitForExistence(timeout: 3))
        XCTAssertEqual(pastaSelection.value as? String, "Nicht ausgewählt")
        XCTAssertTrue(addSelected.isEnabled)
        attachScreenshot(named: "add-to-shopping-list")
    }

    func testMeasurementConversionAndAisleOrderingControls() throws {
        launch(reset: true, seed: "empty")
        createHouseholdIfNeeded()

        tab("Einstellungen", id: "tab.settings").tap()
        let settings = app.buttons["household.settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 3))
        settings.tap()
        let measurementSystem = app.descendants(matching: .any)["settings.measurementSystem"]
        XCTAssertTrue(measurementSystem.waitForExistence(timeout: 3))
        measurementSystem.tap()
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Metrisch")).firstMatch.tap()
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
        ingredients.tap(); ingredients.typeText("1 cup Mehl\n1 cup \(uncertainIngredient)\n⅓ cup plain, non-fat Greek yogurt")
        if app.keyboards.firstMatch.exists && app.keyboards.firstMatch.isHittable {
            app.keyboards.firstMatch.swipeDown()
        }
        app.swipeUp()
        let servings = app.textFields["recipeEditor.servings"]
        XCTAssertTrue(servings.waitForExistence(timeout: 3))
        servings.tap(); servings.typeText("Servings 4")
        let prepTime = app.textFields["recipeEditor.prepTime"]
        XCTAssertTrue(prepTime.exists)
        prepTime.tap(); prepTime.typeText("10 minutes")
        app.buttons["recipeEditor.save"].tap()

        let recipe = app.staticTexts[recipeTitle]
        XCTAssertTrue(recipe.waitForExistence(timeout: 5))
        recipe.tap()
        let scale = app.steppers["recipe.scale"]
        XCTAssertTrue(scale.waitForExistence(timeout: 3))
        XCTAssertTrue(scale.label.contains("4 Portionen"))
        XCTAssertTrue(app.staticTexts["10 Min."].exists)
        let conversion = app.descendants(matching: .any)["recipe.convertMeasurements"]
        XCTAssertTrue(conversion.exists)
        let convertedIngredient = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH %@", "120 g Mehl"))
            .firstMatch
        XCTAssertTrue(convertedIngredient.waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(
            format: "label BEGINSWITH %@", "80 g plain, non-fat Greek yogurt"
        )).firstMatch.waitForExistence(timeout: 3),
                      "An unmatched cup must use the immediate reviewed fallback instead of remaining a cup")
        attachScreenshot(named: "recipe-localized-scaling")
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
        attachScreenshot(named: "measurement-review-reference-picker")
        XCTAssertFalse(app.staticTexts["Vorgeschlagen"].exists,
                       "The AI-only heading must not appear when inference did not return a validated reference")
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Apple Intelligence")).firstMatch.exists)
        XCTAssertTrue(app.staticTexts["Umrechnung festlegen"].exists)
        let originalExplanation = app.staticTexts.matching(NSPredicate(
            format: "label CONTAINS %@", "Vergleichszutat „Mehl“"
        )).firstMatch
        XCTAssertTrue(originalExplanation.exists)
        let unit = app.segmentedControls["measurementReview.unit"]
        XCTAssertTrue(unit.exists)
        XCTAssertTrue(unit.buttons["g"].isSelected)
        XCTAssertTrue(app.textFields["Eigenes Gewicht in Gramm pro Cup"].exists,
                      "The correction field needs an unambiguous, fully readable accessibility label")
        unit.buttons["ml"].tap()
        XCTAssertFalse(app.buttons["measurementReview.reference"].exists,
                       "Volume conversion must not ask for a density reference ingredient")
        XCTAssertFalse(app.textFields["Eigenes Volumen in Milliliter pro Cup"].exists,
                       "The fixed cup volume must not be presented as an editable ingredient value")
        XCTAssertTrue(app.descendants(matching: .any)["measurementReview.fixedVolume"].exists)
        attachScreenshot(named: "measurement-review-volume")
        unit.buttons["g"].tap()
        XCTAssertTrue(app.textFields["Eigenes Gewicht in Gramm pro Cup"].exists,
                      "Switching units must preserve the independent gram value")
        let reference = app.buttons["measurementReview.reference"]
        XCTAssertTrue(reference.exists)
        reference.tap()
        XCTAssertTrue(app.navigationBars["Vergleichszutat wählen"].waitForExistence(timeout: 3))
        let butterReference = app.descendants(matching: .any)["measurementReference.butter"]
        XCTAssertTrue(butterReference.waitForExistence(timeout: 3))
        butterReference.tap()
        XCTAssertTrue(app.textFields["Eigenes Gewicht in Gramm pro Cup"].waitForExistence(timeout: 3))
        XCTAssertEqual(app.textFields["Eigenes Gewicht in Gramm pro Cup"].value as? String, "226")
        XCTAssertTrue(originalExplanation.exists,
                      "Choosing a reference ingredient must not rewrite the warning explanation")
        XCTAssertTrue(app.buttons["measurementReview.keepOriginal"].exists)
        let confirm = app.buttons["measurementReview.confirm"]
        XCTAssertTrue(confirm.exists)
        attachScreenshot(named: "measurement-review")
        confirm.tap()
        XCTAssertFalse(uncertain.waitForExistence(timeout: 1))
        XCTAssertGreaterThanOrEqual(scale.buttons.count, 2)
        scale.buttons.element(boundBy: 1).tap()
        scale.buttons.element(boundBy: 1).tap()
        XCTAssertTrue(waitUntil(timeout: 3) { scale.label.contains("6 Portionen") })
        XCTAssertTrue(String(describing: scale.value).contains("1,5×"))

        tab("Einkauf", id: "tab.shopping").tap()
        let reorder = app.buttons["shopping.reorderAisles"]
        XCTAssertTrue(reorder.waitForExistence(timeout: 3))
        reorder.tap()
        XCTAssertTrue(app.navigationBars["Kategorien"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["Obst & Gemüse"].exists)
        XCTAssertTrue(app.staticTexts["Verschiedenes"].exists)
        XCTAssertTrue(app.buttons["Standardreihenfolge wiederherstellen"].exists)
        XCTAssertTrue(app.buttons["shopping.saveAisleOrder"].exists)
        attachScreenshot(named: "measurement-and-aisle-controls")
    }

    func testShoppingAisleNameAndColorPersistAcrossRelaunch() throws {
        if #available(iOS 15.0, *) { XCUIDevice.shared.appearance = .light }
        launch(reset: true, seed: "empty")
        createHouseholdIfNeeded()

        tab("Einkauf", id: "tab.shopping").tap()
        let field = app.textFields["shopping.newItem"]
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        field.tap(); field.typeText("Äpfel")
        app.buttons["shopping.add"].tap()

        app.buttons["shopping.reorderAisles"].tap()
        XCTAssertTrue(app.navigationBars["Kategorien"].waitForExistence(timeout: 3))
        let editProduce = app.buttons["shopping.editAisle.Obst & Gemüse"]
        XCTAssertTrue(editProduce.waitForExistence(timeout: 3))
        editProduce.tap()

        XCTAssertTrue(app.navigationBars["Kategorie"].waitForExistence(timeout: 3))
        let name = app.textFields["shopping.aisleName"]
        XCTAssertTrue(name.waitForExistence(timeout: 3))
        name.tap(); name.typeText("Frischetheke")
        app.buttons["shopping.aisleColor.violet"].tap()
        attachScreenshot(named: "aisle-name-and-color-editor")
        app.buttons["shopping.saveAisleCustomization"].tap()

        XCTAssertTrue(app.staticTexts["Frischetheke"].waitForExistence(timeout: 3))
        attachScreenshot(named: "aisle-management-customized")
        app.buttons["shopping.saveAisleOrder"].tap()
        XCTAssertTrue(app.navigationBars["Einkauf"].waitForExistence(timeout: 3))

        appearance = "dark"
        relaunch()
        tab("Einkauf", id: "tab.shopping").tap()
        app.buttons["shopping.reorderAisles"].tap()
        XCTAssertTrue(app.navigationBars["Kategorien"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["Frischetheke"].waitForExistence(timeout: 5),
                      "A customized aisle name must survive relaunch")
        attachScreenshot(named: "aisle-management-customized-dark")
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
        XCTAssertTrue(app.navigationBars["Zur Einkaufsliste hinzufügen"].waitForExistence(timeout: 3))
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

    private func launch(
        reset: Bool,
        seed: String,
        language: String = "de",
        locale: String? = nil,
        appearance: String? = "light",
        contentSizeCategory: String? = nil,
        privateNetworkErrorHost: String? = nil,
        participantFixtures: Bool = false,
        shareReplacementWarning: Bool = false,
        cloudMode: String? = nil,
        chatGPTMode: String? = nil
    ) {
        self.language = language
        self.appearance = appearance
        self.contentSizeCategory = contentSizeCategory
        self.cloudMode = cloudMode
        self.chatGPTMode = chatGPTMode
        app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(\(language))"]
        app.launchArguments += ["-AppleLocale", locale ?? (language == "de" ? "de_DE" : "en_US")]
        if let appearance { app.launchArguments += ["-appearance", appearance] }
        if let contentSizeCategory {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", contentSizeCategory]
        }
        app.launchEnvironment["ROMANESCO_UI_TEST_STORE_ID"] = storeID
        app.launchEnvironment["ROMANESCO_UI_TEST_RESET"] = reset ? "1" : "0"
        app.launchEnvironment["ROMANESCO_UI_TEST_SEED"] = seed
        if let chatGPTMode {
            app.launchEnvironment["ROMANESCO_UI_TEST_CHATGPT_MODE"] = chatGPTMode
        }
        if let cloudMode {
            app.launchEnvironment["ROMANESCO_UI_TEST_CLOUD_MODE"] = cloudMode
        } else {
            app.launchEnvironment["ROMANESCO_DISABLE_CLOUD"] = "1"
        }
        if participantFixtures { app.launchEnvironment["ROMANESCO_UI_TEST_PARTICIPANTS"] = "1" }
        if shareReplacementWarning {
            app.launchEnvironment["ROMANESCO_UI_TEST_SHARE_REPLACEMENT_WARNING"] = "1"
        }
        if let privateNetworkErrorHost {
            app.launchEnvironment["ROMANESCO_UI_TEST_PRIVATE_NETWORK_ERROR_HOST"] = privateNetworkErrorHost
        }
        app.launch()
        let loading = app.otherElements["startup.loading"]
        if loading.exists {
            XCTAssertTrue(loading.waitForNonExistence(timeout: 10), "Startup must complete without waiting for cloud services")
        }
    }

    private func relaunch() {
        app.terminate()
        launch(
            reset: false,
            seed: "empty",
            language: language,
            appearance: appearance,
            contentSizeCategory: contentSizeCategory,
            cloudMode: cloudMode,
            chatGPTMode: chatGPTMode
        )
        let label = language == "de" ? "Rezepte" : "Recipes"
        XCTAssertTrue(tab(label, id: "tab.recipes").waitForExistence(timeout: 10))
    }

    private func createHouseholdIfNeeded() {
        let cloudCreate = app.buttons["welcome.createHousehold"]
        let localCreate = app.buttons["welcome.createLocalHousehold"]
        if cloudCreate.waitForExistence(timeout: 2) {
            XCTAssertTrue(app.buttons["welcome.joinHousehold"].exists)
            XCTAssertFalse(app.buttons["welcome.restoreBackup"].exists)
            cloudCreate.tap()
        } else if localCreate.exists {
            XCTAssertTrue(app.buttons["welcome.joinHousehold"].exists)
            XCTAssertFalse(app.buttons["welcome.restoreBackup"].exists)
            localCreate.tap()
        }
        let recipes = language == "de" ? "Rezepte" : "Recipes"
        XCTAssertTrue(tab(recipes, id: "tab.recipes").waitForExistence(timeout: 8))
    }

    private func tab(_ label: String, id: String) -> XCUIElement {
        let identified = app.buttons[id]
        return identified.exists ? identified : app.tabBars.buttons[label]
    }

    private func plannedMealCount(named recipeName: String) -> Int {
        let matches = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND label CONTAINS %@",
            "planning.meal.", recipeName
        ))
        return Set(matches.allElementsBoundByIndex.map(\.identifier)).count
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
