import Foundation
import XCTest
@testable import RomanescoKit

final class ReleaseImportMeasurementAdversarialTests: XCTestCase {
    func testDurationStorageRejectsStructurallyEmptyAndOverflowingISOValues() {
        XCTAssertEqual(RecipeDurationFormatting.storageText("  pt4h30m  "), "PT4H30M")
        XCTAssertEqual(RecipeDurationFormatting.durationSeconds("P2DT3H4M5S"), 183_845)
        XCTAssertNil(RecipeDurationFormatting.durationSeconds("P9223372036854775807D"))
        XCTAssertNil(RecipeDurationFormatting.durationSeconds("PT1M9223372036854775807S"))
        XCTAssertNil(RecipeDurationFormatting.durationSeconds("P9223372036854775808DT1S"))
        XCTAssertNil(RecipeDurationFormatting.durationSeconds("P"))
        XCTAssertNil(RecipeDurationFormatting.durationSeconds("PT"))
        XCTAssertNil(RecipeDurationFormatting.durationSeconds("P9223372036854775808D"))
        XCTAssertEqual(RecipeDurationFormatting.storageText(" about 10 minutes "), "about 10 minutes")
    }

    func testIngredientIdentityCanonicalizesUnicodeWidthCaseAndDiacritics() throws {
        let composed = try XCTUnwrap(IngredientMeasurementParser.parse("1 cup Crème Brûlée"))
        let decomposed = try XCTUnwrap(IngredientMeasurementParser.parse("1 CUP Cre\u{301}me Bru\u{302}le\u{301}e"))
        let fullWidth = try XCTUnwrap(IngredientMeasurementParser.parse("1 cup ＣＲＥＭＥ ＢＲＵＬＥＥ"))

        XCTAssertEqual(composed.normalizedIngredientIdentity, "creme brulee")
        XCTAssertEqual(decomposed.normalizedIngredientIdentity, composed.normalizedIngredientIdentity)
        XCTAssertEqual(fullWidth.normalizedIngredientIdentity, composed.normalizedIngredientIdentity)
    }

    func testMalformedAndNonPositiveQuantitiesRemainHonestVerbatimText() {
        let unsafe = [
            "0 cup flour",
            "-1 cup flour",
            "1/0 cup flour",
            "3–2 cup flour",
            "2 x 400 g tomatoes",
        ]

        for line in unsafe {
            XCTAssertNil(IngredientMeasurementParser.parse(line), "Unexpectedly parsed: \(line)")
            XCTAssertEqual(IngredientMeasurementFormatter.formatLine(line, multiplier: 20), line)
        }
    }

    func testAggregationNeverDropsOrCrossMergesAmbiguousContributions() throws {
        let contributions = [
            IngredientMeasurementContribution(id: UUID(), rawText: "1 kg Salz"),
            IngredientMeasurementContribution(id: UUID(), rawText: "500 g Salz"),
            IngredientMeasurementContribution(id: UUID(), rawText: "2 Salz"),
            IngredientMeasurementContribution(id: UUID(), rawText: "1–2 g Salz"),
            IngredientMeasurementContribution(id: UUID(), rawText: "2 x 400 g Salz"),
        ]

        let rows = IngredientMeasurementAggregator.aggregate(contributions, system: .metric)
        XCTAssertEqual(rows.flatMap(\.contributions).count, contributions.count)
        XCTAssertEqual(Set(rows.flatMap(\.contributions).map(\.id)), Set(contributions.map(\.id)))
        XCTAssertEqual(rows.filter { $0.contributions.count == 2 }.map(\.displayText), ["1500 g Salz"])
        XCTAssertEqual(rows.filter { $0.contributions.count == 1 }.count, 3)
    }

    func testDecimalScalingAndMixedMetricUnitsDoNotAccumulateFloatingPointDrift() {
        let contributions = [
            IngredientMeasurementContribution(
                id: UUID(),
                rawText: "0.1 l Wasser",
                multiplier: Decimal(string: "3")!
            ),
            IngredientMeasurementContribution(id: UUID(), rawText: "200 ml Wasser"),
        ]

        let rows = IngredientMeasurementAggregator.aggregate(contributions, system: .metric)
        XCTAssertEqual(rows.map(\.displayText), ["500 ml Wasser"])
        XCTAssertEqual(rows.first?.contributions.count, 2)
    }

    func testKeepOriginalCupDecisionAgreesAcrossRecipesAndShopping() {
        let decision = CupWeightDecision(ingredientIdentity: "flour", kind: .keepOriginal)
        let decisions = ["flour": decision]
        let lines = ["1 cup flour", "1-2 cups flour", "120 g flour"]
        let rows = IngredientMeasurementAggregator.aggregate(
            lines.map { IngredientMeasurementContribution(id: UUID(), rawText: $0) },
            system: .metric, decisions: decisions
        )
        let displayed = lines.map { IngredientMeasurementFormatter.display($0, system: .metric, decisions: decisions).text }
        XCTAssertEqual(Set(rows.map(\.displayText)), Set(displayed))
        XCTAssertEqual(Set(rows.compactMap(\.unit)), [.cup, .gram])
    }

    func testCorrectedVolumeDecisionMergesCupWithMetricVolumeWithoutMass() {
        let identity = "haferdrink spezial"
        let decision = CupWeightDecision(
            ingredientIdentity: identity,
            kind: .corrected,
            conversionKind: .volume,
            millilitersPerCup: 250
        )
        let contributions = [
            IngredientMeasurementContribution(id: UUID(), rawText: "1 cup Haferdrink Spezial"),
            IngredientMeasurementContribution(id: UUID(), rawText: "250 ml Haferdrink Spezial"),
            IngredientMeasurementContribution(id: UUID(), rawText: "10 g Haferdrink Spezial"),
        ]

        let rows = IngredientMeasurementAggregator.aggregate(
            contributions,
            system: .metric,
            decisions: [identity: decision]
        )
        XCTAssertEqual(Set(rows.map(\.displayText)), ["500 ml Haferdrink Spezial", "10 g Haferdrink Spezial"])
        XCTAssertEqual(rows.reduce(0) { $0 + $1.contributions.count }, 3)
    }

    func testMeasurementDecisionTrimsIdentityAndKeepOriginalNeedsNoFakeWeight() async throws {
        let repository = InMemoryRepository()
        _ = try await repository.createHousehold(name: "Release")
        let saved = try await repository.saveMeasurementDecision(CupWeightDecision(
            ingredientIdentity: "  exotisches Pulver\n",
            kind: .keepOriginal
        ))

        XCTAssertEqual(saved.ingredientIdentity, "exotisches Pulver")
        XCTAssertNil(saved.gramsPerCup)
        let decisions = try await repository.fetchMeasurementDecisions()
        XCTAssertEqual(decisions["exotisches Pulver"], saved)
    }

    func testInvalidVolumeDecisionIsAtomic() async throws {
        let repository = InMemoryRepository()
        _ = try await repository.createHousehold(name: "Release")
        let mutationCount = try await repository.pendingMutations().count

        await XCTAssertThrowsErrorAsync(try await repository.saveMeasurementDecision(CupWeightDecision(
            ingredientIdentity: "water",
            kind: .corrected,
            conversionKind: .volume,
            millilitersPerCup: 0
        )))

        let decisions = try await repository.fetchMeasurementDecisions()
        let finalMutationCount = try await repository.pendingMutations().count
        XCTAssertTrue(decisions.isEmpty)
        XCTAssertEqual(finalMutationCount, mutationCount)
    }

    func testIngredientTransferRejectsNonPositiveMultiplierWithoutReservingBatch() async throws {
        try await assertIngredientTransferRejectsNonPositiveMultiplier(InMemoryRepository())

        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("release-import-measurement-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let local = try LocalRepository(fileURL: directory.appendingPathComponent("store.sqlite"))
        try await assertIngredientTransferRejectsNonPositiveMultiplier(local)
        await local.closeSQLiteForTesting()
    }

    private func assertIngredientTransferRejectsNonPositiveMultiplier(
        _ repository: any RecipeRepository
    ) async throws {
        for invalidMultiplier in [Decimal.zero, Decimal(-1)] {
            try await repository.resetForHouseholdReplacement()
            let household = try await repository.createHousehold(name: "Release")
            let recipe = try await repository.saveRecipe(
                Recipe(householdID: household.id, name: "Soup", rawIngredients: "1 l Wasser"),
                expectedRevision: nil
            )
            let selection = try XCTUnwrap(recipe.ingredientLines.first).withSelection
            let batchID = UUID()
            let mutationCount = try await repository.pendingMutations().count

            await XCTAssertThrowsErrorAsync(try await repository.addIngredients(
                recipe: recipe,
                selections: [selection],
                multiplier: invalidMultiplier,
                batchID: batchID
            ))

            let itemsAfterRejection = try await repository.fetchShoppingItems()
            let mutationCountAfterRejection = try await repository.pendingMutations().count
            XCTAssertTrue(itemsAfterRejection.isEmpty)
            XCTAssertEqual(mutationCountAfterRejection, mutationCount)

            let retried = try await repository.addIngredients(
                recipe: recipe,
                selections: [selection],
                multiplier: 1,
                batchID: batchID
            )
            XCTAssertEqual(retried.count, 1, "A rejected request must not reserve its batch ID")
        }
    }

    func testPaprikaImportWithInvalidRecipeURLFailsAtomicallyAtCommit() async throws {
        let repository = InMemoryRepository()
        let household = try await repository.createHousehold(name: "Release")
        let source = try JSONSerialization.data(withJSONObject: [[
            "uid": "hostile-url",
            "name": "Unsafe",
            "source_url": "javascript:alert(1)",
            "categories": ["Imported"],
        ]])
        let library = try PaprikaImporter.decodeJSON(source, household: household)
        let mutationCount = try await repository.pendingMutations().count

        await XCTAssertThrowsErrorAsync(try await repository.importLibrary(
            recipes: library.recipes,
            categories: library.categories,
            runID: importRunID(for: source, householdID: household.id)
        ))

        let recipes = try await repository.fetchRecipes(query: RecipeQuery())
        let categories = try await repository.fetchCategories()
        let finalMutationCount = try await repository.pendingMutations().count
        XCTAssertTrue(recipes.isEmpty)
        XCTAssertTrue(categories.isEmpty)
        XCTAssertEqual(finalMutationCount, mutationCount)
    }
}

private extension IngredientLine {
    var withSelection: IngredientSelection { IngredientSelection(line: self) }
}

private func XCTAssertThrowsErrorAsync<T>(
    _ expression: @autoclosure () async throws -> T,
    file: StaticString = #filePath,
    line: UInt = #line
) async {
    do {
        _ = try await expression()
        XCTFail("Expected operation to throw", file: file, line: line)
    } catch { }
}
