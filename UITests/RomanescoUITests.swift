import XCTest
import UIKit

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

    override func setUpWithError() throws {
        continueAfterFailure = false
        storeID = "ui-\(UUID().uuidString.lowercased())"
        language = "de"
        appearance = "light"
        contentSizeCategory = nil
        cloudMode = nil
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

        let progress = app.descendants(matching: .any)["cloudShare.progress"].firstMatch
        XCTAssertTrue(progress.waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["Sammlung wird geprüft …"].exists)
        attachScreenshot(named: "cloud-collection-loading-progress")

        XCTAssertTrue(
            app.staticTexts["Geteiltes Testrezept"].waitForExistence(timeout: 5),
            "Confirming after SwiftUI dismisses the alert must still consume the pending invitation"
        )
        XCTAssertFalse(progress.exists)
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
        XCTAssertTrue(app.navigationBars["Categories"].waitForExistence(timeout: 3))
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
        launch(reset: true, seed: "demo")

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
        // Start with an existing local collection and enable private sync in Settings.
        launch(reset: true, seed: "demo", cloudMode: "available")

        tab("Einstellungen", id: "tab.settings").tap()
        app.buttons["household.sharingAndSync"].tap()

        let connectionStatus = app.descendants(matching: .any)["sync.connectionStatus"]
        XCTAssertTrue(connectionStatus.waitForExistence(timeout: 3))
        XCTAssertTrue(connectionStatus.label.contains("Nur auf diesem Gerät"))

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
        let syncFeedback = app.staticTexts["sync.feedback"]
        XCTAssertTrue(syncFeedback.waitForExistence(timeout: 3))
        XCTAssertTrue(syncFeedback.label.contains("Deine lokalen Daten wurden nicht gelöscht."))
        XCTAssertTrue(app.descendants(matching: .any)["sync.connectionStatus"].label.contains("Nur auf diesem Gerät"))
        attachScreenshot(named: "private-icloud-sync-unavailable")
    }

    func testSharingShowsMultipleParticipantsAndPersistsAssignedName() throws {
        launch(reset: true, seed: "empty", participantFixtures: true)
        createHouseholdIfNeeded()
        tab("Einstellungen", id: "tab.settings").tap()
        app.buttons["household.sharingAndSync"].tap()

        // The current user's own row is plain text by design; only other people are editable.
        XCTAssertTrue(app.descendants(matching: .any)["household.participant.ui-owner"].waitForExistence(timeout: 3))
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
        XCTAssertTrue(app.descendants(matching: .any)["household.participant.ui-owner"].exists)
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

    func testLibrarySearchMatchesTitleOnly() throws {
        launch(reset: true, seed: "demo")
        tab("Rezepte", id: "tab.recipes").tap()
        let title = app.staticTexts["Test-Pasta"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        let field = app.searchFields.firstMatch
        if !field.isHittable {
            let search = app.buttons["Suchen"]
            if search.isHittable { search.tap() } else { app.swipeDown() }
        }
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        field.tap()
        field.typeText("Mehl")
        XCTAssertTrue(app.staticTexts["Keine Treffer"].waitForExistence(timeout: 5))
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 4) + "Pasta")
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        attachScreenshot(named: "library-title-search")
    }

    func testFilteredLibraryStillOpensLinkedMealRecipe() throws {
        launch(reset: true, seed: "demo")
        tab("Rezepte", id: "tab.recipes").tap()
        app.buttons["recipes.filter"].tap()
        app.buttons["Kategorien verwalten"].tap()
        let category = app.textFields["categories.newName"]
        XCTAssertTrue(category.waitForExistence(timeout: 3))
        category.tap()
        category.typeText("Ohne Rezepte")
        app.buttons["categories.add"].tap()
        XCTAssertTrue(app.staticTexts["Ohne Rezepte"].waitForExistence(timeout: 3))
        app.buttons["Fertig"].tap()
        app.buttons["recipes.filter"].tap()
        app.buttons["Ohne Rezepte"].tap()
        XCTAssertTrue(app.staticTexts["Keine Treffer"].waitForExistence(timeout: 3))
        tab("Wochenplan", id: "tab.planning").tap()
        app.buttons["planning.meal.30000000-0000-0000-0000-000000000001"].tap()
        XCTAssertTrue(app.buttons["recipe.addToShopping"].waitForExistence(timeout: 3))
    }

    func testMealPlanEntryOpensRecipeAndCanBeDeleted() throws {
        launch(reset: true, seed: "demo")
        tab("Wochenplan", id: "tab.planning").tap()
        XCTAssertFalse(app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH 'planning.add.'"
        )).firstMatch.exists)
        XCTAssertFalse(app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier BEGINSWITH 'planning.dropZone.'"
        )).firstMatch.exists)

        let meal = app.buttons.matching(identifier: "planning.meal.30000000-0000-0000-0000-000000000001").firstMatch
        XCTAssertTrue(meal.waitForExistence(timeout: 3))
        attachScreenshot(named: "meal-plan-without-inline-add")

        let dateFormatter = DateFormatter()
        dateFormatter.calendar = Calendar(identifier: .gregorian)
        dateFormatter.locale = Locale(identifier: "en_US_POSIX")
        dateFormatter.dateFormat = "yyyy-MM-dd"
        var calendar = Calendar.current
        calendar.timeZone = .current
        let daysSinceSaturday = (calendar.component(.weekday, from: Date()) - 7 + 7) % 7
        let weekStart = try XCTUnwrap(calendar.date(byAdding: .day, value: -daysSinceSaturday, to: Date()))
        let lastDay = try XCTUnwrap(calendar.date(byAdding: .day, value: 6, to: weekStart))
        let lastHeader = app.descendants(matching: .any).matching(
            identifier: "planning.dayHeader.\(dateFormatter.string(from: lastDay))"
        ).firstMatch
        XCTAssertTrue(
            lastHeader.isHittable,
            "All seven day headers should remain visible without scrolling on a standard phone"
        )

        meal.tap()
        XCTAssertTrue(app.buttons["recipe.addToShopping"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.navigationBars["Mahlzeit bearbeiten"].exists)
        let backButton = app.navigationBars.buttons.element(boundBy: 0)
        XCTAssertTrue(backButton.exists)
        backButton.tap()
        tab("Wochenplan", id: "tab.planning").tap()

        let restoredMeal = app.buttons
            .matching(identifier: "planning.meal.30000000-0000-0000-0000-000000000001")
            .firstMatch
        XCTAssertTrue(restoredMeal.waitForExistence(timeout: 3))
        restoredMeal.swipeLeft()
        XCTAssertTrue(app.buttons["Löschen"].waitForExistence(timeout: 3))
    }

    func testMealPlanShowsFullWeekOfMealsWithoutScrolling() throws {
        launch(reset: true, seed: "planner-week")
        tab("Wochenplan", id: "tab.planning").tap()
        let meals = plannerElements("planning.meal.")
        XCTAssertTrue(meals.firstMatch.waitForExistence(timeout: 3))
        let ids = Set(meals.allElementsBoundByIndex.map(\.identifier))
        XCTAssertEqual(ids.count, 7)
        let rows = ids.map { meals.matching(identifier: $0).firstMatch }.sorted { $0.frame.minY < $1.frame.minY }
        let top = app.navigationBars["Wochenplan"].frame.maxY
        let bottom = app.tabBars.firstMatch.frame.minY
        for meal in rows {
            XCTAssertTrue(meal.isHittable)
            XCTAssertGreaterThanOrEqual(meal.frame.minY, top)
            XCTAssertLessThanOrEqual(meal.frame.maxY, bottom, "The whole meal should fit above the tab bar")
        }
        attachScreenshot(named: "planner-seven-single-meal-days")

        // The middle meal has occupied dates on both sides to expose global append rows during a hold.
        guard rows.count == 7 else { return }
        let initialFrames = rows.map(\.frame)
        rows[3].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 2.0)
        for (row, frame) in zip(rows, initialFrames) {
            XCTAssertEqual(row.frame.minY, frame.minY, accuracy: 1)
        }
        XCTAssertFalse(plannerElements("planning.dropZone.").firstMatch.exists)

        // The adjacent day stays at this screen position on pickup. Expanding every occupied day
        // would place this same release point several days away from its intended destination.
        let source = rows[2]
        let resident = rows[3]
        let destinationDay = try XCTUnwrap(resident.value as? String)
        let appendPoint = resident.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 1))
            .withOffset(CGVector(dx: 0, dy: source.frame.height / 2))
        source.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(
            forDuration: 0.7, thenDragTo: appendPoint, withVelocity: .slow, thenHoldForDuration: 0.3
        )
        XCTAssertTrue(waitUntil(timeout: 3) { source.value as? String == destinationDay })
        XCTAssertGreaterThan(source.frame.midY, resident.frame.midY)
    }

    func testMealDragToEmptyDayPreservesLayoutAndPersists() throws {
        launch(reset: true, seed: "demo")
        tab("Wochenplan", id: "tab.planning").tap()
        let meal = app.buttons["planning.meal.30000000-0000-0000-0000-000000000001"]
        XCTAssertTrue(meal.waitForExistence(timeout: 3))
        let originalDay = try XCTUnwrap(meal.value as? String)
        let headers = plannerElements("planning.dayHeader.")
        let sourceHeader = headers.matching(NSPredicate(format: "label == %@", originalDay)).firstMatch
        let slot = try visibleEmptyPlannerSlot(near: meal)
        let slotID = slot.identifier
        let date = String(slotID.dropFirst("planning.emptySlot.".count))
        let targetHeader = headers.matching(identifier: "planning.dayHeader.\(date)").firstMatch
        let targetDay = targetHeader.label
        let initialDistance = targetHeader.frame.minY - sourceHeader.frame.minY
        let center = CGVector(dx: 0.5, dy: 0.5)
        let handle = meal.coordinate(withNormalizedOffset: center)

        XCTAssertEqual(slot.label, "Keine Mahlzeit")
        handle.press(forDuration: 2.0)
        XCTAssertEqual(meal.value as? String, originalDay, "Lifting without moving must restore the meal on release")
        XCTAssertFalse(plannerElements("planning.dropZone.").firstMatch.exists)

        // While a day shows its drop zone, releasing anywhere over that day drops there, its header included.
        handle.press(forDuration: 0.7, thenDragTo: targetHeader.coordinate(withNormalizedOffset: center),
                     withVelocity: .slow, thenHoldForDuration: 0.2)
        XCTAssertTrue(waitUntil(timeout: 3) { meal.value as? String == targetDay })
        XCTAssertFalse(app.descendants(matching: .any)[slotID].firstMatch.exists)
        let sourceDate = String(sourceHeader.identifier.dropFirst("planning.dayHeader.".count))
        let sourceSlotID = "planning.emptySlot.\(sourceDate)"
        XCTAssertTrue(app.descendants(matching: .any)[sourceSlotID].firstMatch.exists)
        XCTAssertEqual(targetHeader.frame.minY - sourceHeader.frame.minY, initialDistance, accuracy: 1,
                       "Moving a one-line meal between single slots must preserve day spacing")
        attachScreenshot(named: "planner-after-drop-in-empty-slot")

        relaunch()
        tab("Wochenplan", id: "tab.planning").tap()
        let restored = app.buttons["planning.meal.30000000-0000-0000-0000-000000000001"]
        XCTAssertTrue(restored.waitForExistence(timeout: 3))
        XCTAssertEqual(restored.value as? String, targetDay)

        // Release inside the visible edge without waiting for a display-link tick.
        let sourceSlot = app.descendants(matching: .any)[sourceSlotID].firstMatch
        XCTAssertTrue(sourceSlot.waitForExistence(timeout: 3))
        let offCenterGrab = restored.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.8))
        let nearEdge = sourceSlot.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.15))
        offCenterGrab.press(forDuration: 0.7, thenDragTo: nearEdge,
                            withVelocity: .default, thenHoldForDuration: 0)
        XCTAssertTrue(waitUntil(timeout: 3) { restored.value as? String == originalDay })
    }

    func testMealDragAppendsAnywhereOverOccupiedDay() throws {
        launch(reset: true, seed: "demo")
        app.buttons["recipes.row.20000000-0000-0000-0000-000000000001"].tap()
        app.buttons["recipe.addToMealPlan"].tap()
        app.buttons["mealPlanQuickAdd.save"].tap()
        tab("Wochenplan", id: "tab.planning").tap()
        let mealID = "planning.meal.30000000-0000-0000-0000-000000000001"
        let seeded = app.buttons[mealID]
        let other = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH 'planning.meal.' AND identifier != %@", mealID
        )).firstMatch
        XCTAssertTrue(other.waitForExistence(timeout: 3))
        let slot = try visibleEmptyPlannerSlot(near: seeded)
        let date = String(slot.identifier.dropFirst("planning.emptySlot.".count))
        let day = plannerElements("planning.dayHeader.").matching(identifier: "planning.dayHeader.\(date)").firstMatch.label
        let center = CGVector(dx: 0.5, dy: 0.5)
        seeded.coordinate(withNormalizedOffset: center).press(
            forDuration: 0.7, thenDragTo: slot.coordinate(withNormalizedOffset: center),
            withVelocity: .slow, thenHoldForDuration: 0.2
        )
        XCTAssertTrue(waitUntil(timeout: 3) { seeded.value as? String == day })

        // While the occupied day shows its drop zone, releasing over its resident meal appends there too.
        let seededIsAbove = seeded.frame.midY < other.frame.midY
        let moving = seededIsAbove ? seeded : other
        let resident = seededIsAbove ? other : seeded
        let occupiedDay = try XCTUnwrap(resident.value as? String)
        let firstHeaderID = try XCTUnwrap(
            Set(plannerElements("planning.dayHeader.").allElementsBoundByIndex.map(\.identifier)).min()
        )
        let firstHeader = app.descendants(matching: .any)[firstHeaderID].firstMatch
        let firstHeaderTop = firstHeader.frame.minY
        let handle = moving.coordinate(withNormalizedOffset: center)
        handle.press(forDuration: 0.7, thenDragTo: resident.coordinate(withNormalizedOffset: center),
                     withVelocity: .slow, thenHoldForDuration: 0.2)
        XCTAssertTrue(waitUntil(timeout: 3) { moving.value as? String == occupiedDay },
                      "Releasing over the resident meal must append to its day")
        XCTAssertGreaterThan(moving.frame.midY, resident.frame.midY)
        XCTAssertEqual(firstHeader.frame.minY, firstHeaderTop, accuracy: 1,
                       "A second meal on one day must not move the top of the week")
        attachScreenshot(named: "planner-after-append-to-occupied-day")

        // The original slot cancels; the append box also works within the source day.
        resident.coordinate(withNormalizedOffset: center).press(
            forDuration: 0.7, thenDragTo: resident.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.5)),
            withVelocity: .slow, thenHoldForDuration: 0.2
        )
        XCTAssertLessThan(resident.frame.midY, moving.frame.midY)
        let endOfSameDay = moving.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 1))
            .withOffset(CGVector(dx: 0, dy: moving.frame.height / 2))
        resident.coordinate(withNormalizedOffset: center).press(
            forDuration: 0.7, thenDragTo: endOfSameDay, withVelocity: .slow, thenHoldForDuration: 0.2
        )
        XCTAssertTrue(waitUntil(timeout: 3) { resident.frame.midY > moving.frame.midY })
        XCTAssertEqual(resident.value as? String, occupiedDay)
    }

    func testMealDragExpandsOnlyDatesBelowTallMeal() throws {
        launch(reset: true, seed: "planner-tall")
        tab("Wochenplan", id: "tab.planning").tap()
        let meal = app.buttons["planning.meal.30000000-0000-0000-0000-000000000001"].firstMatch
        XCTAssertTrue(meal.waitForExistence(timeout: 3))
        let headers = plannerElements("planning.dayHeader.")
        let dateIDs = Array(Set(headers.allElementsBoundByIndex.map(\.identifier))).sorted()
        XCTAssertGreaterThanOrEqual(dateIDs.count, 4)
        guard dateIDs.count >= 4 else { return }
        let above = headers.matching(identifier: dateIDs[0]).firstMatch
        let destination = headers.matching(identifier: dateIDs[1]).firstMatch
        let below = headers.matching(identifier: dateIDs[2]).firstMatch
        XCTAssertEqual(meal.value as? String, below.label)
        let slotID = dateIDs[1].replacingOccurrences(of: ".dayHeader.", with: ".emptySlot.")
        let slot = app.descendants(matching: .any)[slotID].firstMatch
        let extraHeight = meal.frame.height - slot.frame.height
        XCTAssertGreaterThan(extraHeight, 1, "The test meal must actually wrap beyond the slot height")
        let spacingAbove = destination.frame.minY - above.frame.minY
        let spacingBelow = below.frame.minY - destination.frame.minY
        let center = CGVector(dx: 0.5, dy: 0.5)
        meal.coordinate(withNormalizedOffset: center).press(
            forDuration: 0.7, thenDragTo: slot.coordinate(withNormalizedOffset: center),
            withVelocity: .slow, thenHoldForDuration: 0.2
        )
        XCTAssertTrue(waitUntil(timeout: 3) { meal.value as? String == destination.label })
        XCTAssertEqual(destination.frame.minY - above.frame.minY, spacingAbove, accuracy: 1)
        XCTAssertEqual(below.frame.minY - destination.frame.minY, spacingBelow + extraHeight, accuracy: 1)
        attachScreenshot(named: "planner-after-multiline-drop")
    }

    func testMealDragScrollsToOffscreenDayAndCancelsOutsideList() throws {
        launch(
            reset: true, seed: "demo", appearance: "dark",
            contentSizeCategory: UIContentSizeCategory.accessibilityExtraExtraExtraLarge.rawValue
        )
        tab("Wochenplan", id: "tab.planning").tap()
        let meal = app.buttons["planning.meal.30000000-0000-0000-0000-000000000001"].firstMatch
        if !meal.isHittable { app.swipeUp() }
        XCTAssertTrue(meal.isHittable)
        let originalDay = try XCTUnwrap(meal.value as? String)
        let center = CGVector(dx: 0.5, dy: 0.5)
        let topBar = app.navigationBars["Wochenplan"]
        meal.coordinate(withNormalizedOffset: center).press(
            forDuration: 0.7, thenDragTo: topBar.coordinate(withNormalizedOffset: center),
            withVelocity: .slow, thenHoldForDuration: 0.2
        )
        XCTAssertEqual(meal.value as? String, originalDay)
        XCTAssertFalse(plannerElements("planning.dropZone.").firstMatch.exists)

        let calendar = Calendar(identifier: .gregorian)
        let today = Date()
        let daysSinceSaturday = calendar.component(.weekday, from: today) % 7
        let firstDate = try XCTUnwrap(calendar.date(byAdding: .day, value: -daysSinceSaturday, to: today))
        let lastDate = try XCTUnwrap(calendar.date(byAdding: .day, value: 6, to: firstDate))
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        let first = app.descendants(matching: .any)["planning.dayHeader.\(formatter.string(from: firstDate))"].firstMatch
        let last = app.descendants(matching: .any)["planning.dayHeader.\(formatter.string(from: lastDate))"].firstMatch
        let scrollDown = !last.isHittable
        let offscreenDay = scrollDown ? last : first
        XCTAssertFalse(offscreenDay.isHittable, "An offscreen day is required to exercise scrolling during a lift")
        let edge = scrollDown
            ? app.tabBars.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0))
                .withOffset(CGVector(dx: 0, dy: -10))
            : topBar.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 1))
                .withOffset(CGVector(dx: 0, dy: 10))
        meal.coordinate(withNormalizedOffset: center).press(
            forDuration: 0.7, thenDragTo: edge, withVelocity: .slow, thenHoldForDuration: 3
        )
        XCTAssertTrue(offscreenDay.isHittable, "Holding the lifted meal at the edge must reveal the offscreen date")
        attachScreenshot(named: "planner-dark-accessibility-after-edge-scroll")
    }

    private func plannerElements(_ prefix: String) -> XCUIElementQuery {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", prefix))
    }

    private func visibleEmptyPlannerSlot(near meal: XCUIElement) throws -> XCUIElement {
        if !meal.isHittable { app.swipeUp() }
        XCTAssertTrue(meal.isHittable)
        let slots = plannerElements("planning.emptySlot.").allElementsBoundByIndex.filter { $0.isHittable }
        return try XCTUnwrap(slots.min { abs($0.frame.midY - meal.frame.midY) < abs($1.frame.midY - meal.frame.midY) })
    }

    func testMealPlanSupportsAccessibilityTextSizes() throws {
        launch(
            reset: true,
            seed: "demo",
            contentSizeCategory: UIContentSizeCategory.accessibilityExtraExtraExtraLarge.rawValue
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

        if !meal.isHittable { app.swipeUp() }
        XCTAssertTrue(meal.isHittable)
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
        // Rounded: layout reports values such as 43.99999999999997 for a 44 pt target.
        XCTAssertGreaterThanOrEqual(checkbox.frame.width.rounded(), 44)
        XCTAssertGreaterThanOrEqual(checkbox.frame.height.rounded(), 44)
        XCTAssertGreaterThanOrEqual(checkbox.frame.minX, 0, "Checkbox must remain visibly inside the screen")
        XCTAssertLessThanOrEqual(checkbox.frame.maxX, row.frame.minX + 1, "Checkbox must keep its own leading column")
        XCTAssertLessThanOrEqual(abs(checkbox.frame.minY - row.frame.minY), 2, "Checkbox must align with the first ingredient line")
        attachScreenshot(named: "shopping-accessibility-text")
    }

    func testShoppingEntryFieldKeepsFocusForConsecutiveItems() throws {
        if #available(iOS 15.0, *) { XCUIDevice.shared.appearance = .light }
        launch(reset: true, seed: "empty")
        createHouseholdIfNeeded()

        tab("Einkauf", id: "tab.shopping").tap()
        let field = app.textFields["shopping.newItem"]
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        field.tap()
        field.typeText("Milch\n")

        func row(_ text: String) -> XCUIElement {
            app.buttons.matching(NSPredicate(
                format: "identifier BEGINSWITH %@ AND label CONTAINS[c] %@", "shopping.item.", text
            )).firstMatch
        }
        XCTAssertTrue(row("Milch").waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, "Eintrag hinzufügen", "The field must be cleared after adding")

        // No tap on the field: typing must go straight into the still-focused entry field.
        app.typeText("Brot")
        app.buttons["shopping.add"].tap()
        XCTAssertTrue(row("Brot").waitForExistence(timeout: 5))

        app.typeText("Eier\n")
        XCTAssertTrue(row("Eier").waitForExistence(timeout: 5))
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
        // The chooser follows the shopping list's walking order (issue #8), not the alphabet.
        XCTAssertLessThan(details.frame.minY, backwaren.frame.minY)
        XCTAssertLessThan(backwaren.frame.minY, getraenke.frame.minY)
        XCTAssertLessThan(getraenke.frame.minY, drogerie.frame.minY)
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
        XCTAssertTrue(app.staticTexts["150 g Mehl"].exists)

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
        addSelected.tap()
        XCTAssertTrue(app.buttons["recipe.addToShopping"].waitForExistence(timeout: 5))

        tab("Einkauf", id: "tab.shopping").tap()
        let flour = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "150 g Mehl")).firstMatch
        XCTAssertTrue(flour.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "shopping.item.", " g Pasta"
        )).firstMatch.exists)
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
        // Return dismisses the keyboard; with it up, swipes do not scroll the editor form.
        name.tap(); name.typeText("Kategorietest\n")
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

    /// Runs only where Apple Intelligence is available; elsewhere it skips. Model output
    /// varies, so it asserts only what must hold either way: every cup becomes grams and an
    /// uncertain match stays reviewable.
    func testCupConversionWithAppleIntelligenceStillReachesGrams() throws {
        launch(reset: true, seed: "empty", appleIntelligence: true)
        createHouseholdIfNeeded()
        tab("Einstellungen", id: "tab.settings").tap()
        let diagnostics = app.buttons["settings.appleIntelligenceDiagnostics"]
        XCTAssertTrue(diagnostics.waitForExistence(timeout: 3))
        diagnostics.tap()
        let status = app.descendants(matching: .any)["intelligence.status"]
        XCTAssertTrue(status.waitForExistence(timeout: 3))
        _ = waitUntil(timeout: 5) { !status.label.contains("Wird geprüft") }
        guard status.label.contains("Apple Intelligence verfügbar") else {
            throw XCTSkip("Apple Intelligence is not available here: \(status.label)")
        }
        app.navigationBars.buttons.firstMatch.tap()

        tab("Rezepte", id: "tab.recipes").tap()
        app.buttons["recipes.empty.create"].tap()
        let name = app.textFields["recipeEditor.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 3))
        name.tap(); name.typeText("KI-Umrechnung")
        let ingredients = app.textViews["recipeEditor.ingredients"]
        ingredients.tap(); ingredients.typeText("⅓ cup plain, non-fat Greek yogurt")
        app.buttons["recipeEditor.save"].tap()
        let recipe = app.staticTexts["KI-Umrechnung"]
        XCTAssertTrue(recipe.waitForExistence(timeout: 5))
        recipe.tap()

        let grams = app.staticTexts.matching(NSPredicate(
            format: "label MATCHES %@", "^[0-9]+ g plain, non-fat Greek yogurt.*"
        )).firstMatch
        XCTAssertTrue(grams.waitForExistence(timeout: 10), "With or without a model match, the cup must become grams")
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "⅓ cup")).firstMatch.exists)
        attachScreenshot(named: "cup-conversion-apple-intelligence")
    }

    /// Issue #7: both arrows share one List row and used to cancel each other out.
    func testWeekNavigatorPagesForwardAndBack() throws {
        launch(reset: true, seed: "demo")
        tab("Wochenplan", id: "tab.planning").tap()
        let range = app.staticTexts["planning.weekRange"]
        XCTAssertTrue(range.waitForExistence(timeout: 5))
        let current = range.label

        app.buttons["planning.nextWeek"].tap()
        XCTAssertTrue(waitUntil(timeout: 3) { range.label != current }, "Next week must change the visible week")
        let next = range.label
        app.buttons["planning.nextWeek"].tap()
        XCTAssertTrue(waitUntil(timeout: 3) { range.label != next }, "Repeated paging must keep advancing")

        app.buttons["planning.previousWeek"].tap()
        XCTAssertTrue(waitUntil(timeout: 3) { range.label == next })
        app.buttons["planning.previousWeek"].tap()
        XCTAssertTrue(waitUntil(timeout: 3) { range.label == current })
        attachScreenshot(named: "planning-week-navigator")
    }

    /// Issue #9: the month arrows live in a Form row and used to cancel each other out.
    func testMealPlanQuickAddCalendarPagesMonths() throws {
        launch(reset: true, seed: "demo")
        tab("Rezepte", id: "tab.recipes").tap()
        let recipe = app.buttons["recipes.row.20000000-0000-0000-0000-000000000001"]
        XCTAssertTrue(recipe.waitForExistence(timeout: 3))
        recipe.tap()
        app.buttons["recipe.addToMealPlan"].tap()

        let title = app.staticTexts["mealPlanQuickAdd.monthTitle"]
        XCTAssertTrue(title.waitForExistence(timeout: 3))
        let current = title.label
        app.buttons["mealPlanQuickAdd.nextMonth"].tap()
        XCTAssertTrue(waitUntil(timeout: 3) { title.label != current }, "Next month must change the visible month")
        let next = title.label
        app.buttons["mealPlanQuickAdd.previousMonth"].tap()
        XCTAssertTrue(waitUntil(timeout: 3) { title.label == current })
        app.buttons["mealPlanQuickAdd.previousMonth"].tap()
        XCTAssertTrue(waitUntil(timeout: 3) { title.label != current && title.label != next },
                      "Previous month must go before the starting month")
    }

    /// Issue #10: the cooking scale must survive leaving the recipe, opening it from
    /// the week plan, and a relaunch; a planned meal opens at its planned scale.
    func testRecipeScaleSurvivesNavigationPlanAndRelaunch() throws {
        launch(reset: true, seed: "demo")
        tab("Rezepte", id: "tab.recipes").tap()
        let recipe = app.buttons["recipes.row.20000000-0000-0000-0000-000000000001"]
        XCTAssertTrue(recipe.waitForExistence(timeout: 3))
        recipe.tap()

        let scale = app.steppers["recipe.scale"]
        XCTAssertTrue(scale.waitForExistence(timeout: 3))
        scale.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        XCTAssertTrue(((scale.value as? String) ?? "").contains("1,25"))

        // Plan it at 1,25, then reset the live scale to 1 so the plan path is what restores it.
        app.buttons["recipe.addToMealPlan"].tap()
        XCTAssertTrue(app.buttons["mealPlanQuickAdd.save"].waitForExistence(timeout: 3))
        app.buttons["mealPlanQuickAdd.save"].tap()
        XCTAssertTrue(app.navigationBars["Mahlzeit hinzufügen"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(scale.waitForExistence(timeout: 3))
        scale.buttons.element(boundBy: 0).tap() // decrement
        XCTAssertTrue(waitUntil(timeout: 3) { !((scale.value as? String) ?? "").contains("1,25") },
                      "Stepper value after decrement: \(scale.value ?? "nil")")

        tab("Wochenplan", id: "tab.planning").tap()
        // The demo seed already plans Test-Pasta at 1× today; the meal just added at 1,25 is
        // appended after it, so take the last match.
        let plannedMeals = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND label CONTAINS %@",
            "planning.meal.", "Test-Pasta"
        ))
        XCTAssertTrue(waitUntil(timeout: 5) { plannedMeals.count >= 2 })
        let planned = plannedMeals.element(boundBy: plannedMeals.count - 1)
        XCTAssertFalse(planned.label.contains("1,25"), "The plan itself must not show the scale")
        planned.tap()
        XCTAssertTrue(scale.waitForExistence(timeout: 3))
        XCTAssertTrue(((scale.value as? String) ?? "").contains("1,25"),
                      "Opening a planned meal must show its planned scale")

        relaunch()
        tab("Rezepte", id: "tab.recipes").tap()
        XCTAssertTrue(recipe.waitForExistence(timeout: 3))
        recipe.tap()
        XCTAssertTrue(scale.waitForExistence(timeout: 3))
        XCTAssertTrue(((scale.value as? String) ?? "").contains("1,25"),
                      "The cooking scale must survive a relaunch")
    }

    /// Issue #8: the move-to-category picker follows the shopping list's aisle order,
    /// not the alphabet.
    func testAisleQuickPickerFollowsShoppingListOrder() throws {
        launch(reset: true, seed: "empty")
        createHouseholdIfNeeded()
        tab("Einkauf", id: "tab.shopping").tap()
        let field = app.textFields["shopping.newItem"]
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        field.tap(); field.typeText("Grünkernschrot")
        app.buttons["shopping.add"].tap()

        let item = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'shopping.item.'")).firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 3))
        item.tap()
        let produce = app.buttons["shopping.quickPicker.aisle.Obst & Gemüse"]
        let bakery = app.buttons["shopping.quickPicker.aisle.Backwaren"]
        XCTAssertTrue(produce.waitForExistence(timeout: 3))
        XCTAssertTrue(bakery.exists)
        XCTAssertLessThan(produce.frame.minY, bakery.frame.minY,
                          "Default walking order puts produce before bakery, unlike the alphabet")
        attachScreenshot(named: "shopping-quick-picker-order")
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
        appleIntelligence: Bool = false
    ) {
        self.language = language
        self.appearance = appearance
        self.contentSizeCategory = contentSizeCategory
        self.cloudMode = cloudMode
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
        // Results must not depend on whether this machine has Apple Intelligence enabled;
        // only tests that explicitly opt in (and skip when it is unavailable) use the model.
        if !appleIntelligence { app.launchEnvironment["ROMANESCO_DISABLE_APPLE_INTELLIGENCE"] = "1" }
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
            cloudMode: cloudMode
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
