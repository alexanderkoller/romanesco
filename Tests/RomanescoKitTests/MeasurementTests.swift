import XCTest
@testable import RomanescoKit

final class MeasurementTests: XCTestCase {
    func testParsesDecimalCommaSimpleMixedAndVulgarFractions() throws {
        XCTAssertEqual(try parsed("1,5 l Milch").quantity.exactValue, Decimal(string: "1.5"))
        XCTAssertEqual(try parsed("3/4 cup flour").quantity.exactValue, Decimal(string: "0.75"))
        XCTAssertEqual(try parsed("1 1/2 cups flour").quantity.exactValue, Decimal(string: "1.5"))
        XCTAssertEqual(try parsed("1½ cups flour").quantity.exactValue, Decimal(string: "1.5"))
        XCTAssertEqual(try parsed("⅔ cup sugar").quantity.exactValue, Decimal(2) / Decimal(3))
    }

    func testParsesRangesButKeepsThemNonAggregatable() throws {
        let value = try parsed("1–2 EL Öl")
        XCTAssertEqual(value.quantity.lowerBound, 1)
        XCTAssertEqual(value.quantity.upperBound, 2)
        XCTAssertEqual(value.unit, .tablespoon)

        let contribution = IngredientMeasurementContribution(id: UUID(), rawText: "1–2 EL Öl", multiplier: 2)
        let result = IngredientMeasurementAggregator.aggregate([contribution], system: .metric)
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result[0].contributions, [contribution])
        XCTAssertEqual(result[0].quantity?.lowerBound, 2)
        XCTAssertEqual(result[0].quantity?.upperBound, 4)
        XCTAssertEqual(result[0].displayText, "2–4 tbsp Öl")
    }

    func testHeadingsUnparseableTextAndPackageNotationRemainVerbatim() {
        let inputs = ["Sauce:", "Salz nach Geschmack", "2 x 400 g Tomaten", "ca. 2 Tassen Mehl"]
        for input in inputs {
            XCTAssertNil(IngredientMeasurementParser.parse(input), input)
            XCTAssertEqual(IngredientMeasurementFormatter.formatLine(input, multiplier: 2, system: .metric), input)
        }
    }

    func testKnownUnitAliasesAndDimensions() throws {
        let examples: [(String, IngredientMeasurementUnit)] = [
            ("2 TL Salz", .teaspoon), ("2 tsp salt", .teaspoon),
            ("1 EL Öl", .tablespoon), ("1 tbsp oil", .tablespoon),
            ("8 fl oz broth", .fluidOunce), ("3 oz chocolate", .ounce),
            ("2 lb potatoes", .pound), ("500 g Mehl", .gram),
            ("1 kg Mehl", .kilogram), ("250 ml Milch", .milliliter),
            ("1 l Milch", .liter), ("3 Stück Eier", .count), ("3 Eier", .count)
        ]
        for (line, unit) in examples { XCTAssertEqual(try parsed(line).unit, unit, line) }
    }

    func testMetricVolumeAndMassConvertToReadableAmericanUnits() throws {
        XCTAssertEqual(convert("240 ml Wasser", to: .american), "1 cup Wasser")
        XCTAssertEqual(convert("15 ml Öl", to: .american), "1 tbsp Öl")
        XCTAssertEqual(convert("5 ml Vanilleextrakt", to: .american), "1 tsp Vanilleextrakt")
        XCTAssertEqual(convert("453.59237 g Kartoffeln", to: .american), "1 lb Kartoffeln")
    }

    func testMetricDisplayPreservesStandardKitchenSpoons() throws {
        XCTAssertEqual(IngredientMeasurementUnit.teaspoon.system, .metric)
        XCTAssertEqual(IngredientMeasurementUnit.tablespoon.system, .metric)
        XCTAssertEqual(convert("2 tsp vanilla", to: .metric), "2 tsp vanilla")
        XCTAssertEqual(convert("1 tbsp oil", to: .metric), "1 tbsp oil")
        XCTAssertEqual(convert("2 TL Salz", to: .metric), "2 tsp Salz")
        XCTAssertEqual(convert("1 EL Öl", to: .metric), "1 tbsp Öl")
    }

    func testDryCupWeightsDifferByIngredient() throws {
        XCTAssertEqual(convert("1 cup flour", to: .metric), "120 g flour")
        XCTAssertEqual(convert("1 cup whole wheat flour", to: .metric), "113 g whole wheat flour")
        XCTAssertEqual(convert("1 cup almond flour", to: .metric), "96 g almond flour")
        XCTAssertEqual(convert("1 cup sugar", to: .metric), "198 g sugar")
        XCTAssertEqual(convert("1 cup brown sugar", to: .metric), "213 g brown sugar")
        XCTAssertEqual(convert("1 cup powdered sugar", to: .metric), "113 g powdered sugar")
        XCTAssertEqual(convert("1 cup cocoa powder", to: .metric), "84 g cocoa powder")
        XCTAssertEqual(convert("1 cup cornstarch", to: .metric), "112 g cornstarch")
        XCTAssertEqual(convert("1 cup rolled oats", to: .metric), "89 g rolled oats")
        XCTAssertEqual(convert("1 cup long grain rice", to: .metric), "198 g long grain rice")
        XCTAssertEqual(convert("1 cup breadcrumbs", to: .metric), "112 g breadcrumbs")
        XCTAssertEqual(convert("1 cup butter", to: .metric), "226 g butter")
    }

    func testGermanDryAliasesUseSpecificBeforeGenericDefaults() throws {
        XCTAssertEqual(convert("1 cup Mehl", to: .metric), "120 g Mehl")
        XCTAssertEqual(convert("1 cup Vollkornmehl", to: .metric), "113 g Vollkornmehl")
        XCTAssertEqual(convert("1 cup Zucker", to: .metric), "198 g Zucker")
        XCTAssertEqual(convert("1 cup brauner Zucker", to: .metric), "213 g brauner Zucker")
        XCTAssertEqual(convert("1 cup Puderzucker", to: .metric), "113 g Puderzucker")
        XCTAssertEqual(convert("1 cup Kakaopulver", to: .metric), "84 g Kakaopulver")
        XCTAssertEqual(convert("1 cup Maisstärke", to: .metric), "112 g Maisstärke")
        XCTAssertEqual(convert("1 cup Haferflocken", to: .metric), "89 g Haferflocken")
        XCTAssertEqual(convert("1 cup Reis", to: .metric), "198 g Reis")
        XCTAssertEqual(convert("1 cup Semmelbrösel", to: .metric), "112 g Semmelbrösel")
    }

    func testKnownDryMassConvertsBackToCupsWithinDisplayTolerance() throws {
        XCTAssertEqual(convert("240 g Mehl", to: .american), "2 cup Mehl")
        XCTAssertEqual(convert("99 g Zucker", to: .american), "½ cup Zucker")
        XCTAssertEqual(convert("42 g Kakaopulver", to: .american), "½ cup Kakaopulver")

        let original = try parsed("1 cup almond flour")
        let metric = original.converted(to: .metric)
        let roundTrip = metric.converted(to: .american)
        XCTAssertEqual(roundTrip.unit, .cup)
        XCTAssertEqual(NSDecimalNumber(decimal: try XCTUnwrap(roundTrip.quantity.exactValue)).doubleValue, 1, accuracy: 0.000_001)
    }

    func testUnknownCupAndGermanTasseNeverFabricateGrams() throws {
        XCTAssertEqual(convert("1 cup mystery powder", to: .metric), "1 cup mystery powder")
        XCTAssertEqual(convert("1 Tasse Mehl", to: .metric), "1 Tasse Mehl")
        XCTAssertEqual(try parsed("1 Tasse Mehl").unit, .germanCup)
        XCTAssertNil(IngredientCupWeightTable.profile(for: "mystery powder"))
        XCTAssertEqual(IngredientCupWeightTable.profile(for: "fine almond flour")?.profileID, "almond-flour")
    }

    func testProvisionalInferenceConvertsAnUnknownCupAndRequiresReview() throws {
        let identity = "plain non fat greek yogurt"
        let result = IngredientMeasurementFormatter.display(
            "⅓ Cup plain, non-fat Greek yogurt",
            system: .metric,
            inferences: [identity: IngredientCupWeightInference(
                ingredientIdentity: identity,
                gramsPerCup: 227,
                explanation: "A dense cultured dairy product."
            )]
        )

        XCTAssertEqual(result.text, "76 g plain, non-fat Greek yogurt")
        let review = try XCTUnwrap(result.review)
        XCTAssertEqual(review.profileID, "apple-intelligence")
        XCTAssertEqual(review.gramsPerCup, 227)
        XCTAssertEqual(review.ingredientIdentity, identity)
    }

    func testProvisionalInferenceDistinguishesUnknownLiquidFromWeightBasedIngredient() throws {
        let identity = "sweet chili sauce"
        let inference = IngredientCupWeightInference.volume(
            ingredientIdentity: identity,
            explanation: "A pourable sauce is measured by volume."
        )
        let result = IngredientMeasurementFormatter.display(
            "¼ Cup sweet chili sauce",
            system: .metric,
            inferences: [identity: inference]
        )

        XCTAssertEqual(result.text, "60 ml sweet chili sauce")
        let review = try XCTUnwrap(result.review)
        XCTAssertEqual(review.conversionKind, .volume)
        XCTAssertEqual(review.gramsPerCup, 240)

        let confirmed = CupWeightDecision(
            ingredientIdentity: identity,
            kind: .confirmed,
            conversionKind: .volume,
            millilitersPerCup: 240,
            profileID: "apple-intelligence"
        )
        let confirmedResult = IngredientMeasurementFormatter.display(
            "¼ Cup sweet chili sauce",
            system: .metric,
            decisions: [identity: confirmed]
        )
        XCTAssertEqual(confirmedResult.text, "60 ml sweet chili sauce")
        XCTAssertNil(confirmedResult.review)

        let customVolume = CupWeightDecision(
            ingredientIdentity: identity,
            kind: .corrected,
            conversionKind: .volume,
            millilitersPerCup: 250,
            profileID: "manual"
        )
        XCTAssertEqual(
            IngredientMeasurementFormatter.display(
                "¼ Cup sweet chili sauce",
                system: .metric,
                decisions: [identity: customVolume]
            ).text,
            "63 ml sweet chili sauce"
        )
    }

    func testDefaultInferenceNeverLeavesAnUnknownCupUnconverted() throws {
        let yogurtIdentity = "plain non fat greek yogurt"
        let yogurtFallback = IngredientCupDefaultInference.inference(
            ingredientIdentity: yogurtIdentity,
            ingredientText: "plain, non-fat Greek yogurt"
        )
        let yogurt = IngredientMeasurementFormatter.display(
            "⅓ cup plain, non-fat Greek yogurt",
            system: .metric,
            inferences: [yogurtIdentity: yogurtFallback]
        )
        XCTAssertEqual(yogurt.text, "80 g plain, non-fat Greek yogurt")
        XCTAssertEqual(yogurt.review?.profileID, "default-fallback")
        XCTAssertEqual(yogurt.review?.conversionKind, .weight)

        let sauceIdentity = "unknown pepper sauce"
        let sauceFallback = IngredientCupDefaultInference.inference(
            ingredientIdentity: sauceIdentity,
            ingredientText: "unknown pepper sauce"
        )
        let sauce = IngredientMeasurementFormatter.display(
            "¼ cup unknown pepper sauce",
            system: .metric,
            inferences: [sauceIdentity: sauceFallback]
        )
        XCTAssertEqual(sauce.text, "60 ml unknown pepper sauce")
        XCTAssertEqual(sauce.review?.profileID, "default-fallback")
        XCTAssertEqual(sauce.review?.conversionKind, .volume)
    }

    func testInferredLiquidCupAggregatesWithMetricVolume() {
        let identity = "sweet chili sauce"
        let cup = IngredientMeasurementContribution(id: UUID(), rawText: "¼ cup sweet chili sauce")
        let metric = IngredientMeasurementContribution(id: UUID(), rawText: "40 ml sweet chili sauce")
        let result = IngredientMeasurementAggregator.aggregate(
            [cup, metric],
            system: .metric,
            inferences: [identity: .volume(
                ingredientIdentity: identity,
                explanation: "A pourable sauce is measured by volume."
            )]
        )

        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result[0].displayText, "100 ml sweet chili sauce")
        XCTAssertEqual(result[0].reviews.first?.conversionKind, .volume)
    }

    func testKnownCupDefinitionTakesPrecedenceOverProvisionalInference() {
        let inference = IngredientCupWeightInference(
            ingredientIdentity: "flour",
            gramsPerCup: 999,
            explanation: "Must not be used."
        )
        let result = IngredientMeasurementFormatter.display(
            "1 cup flour",
            system: .metric,
            inferences: ["flour": inference]
        )

        XCTAssertEqual(result.text, "120 g flour")
        XCTAssertNil(result.review)
    }

    func testConvertedMetricPresentationRoundsWhileKeepingExactInternalQuantity() throws {
        let pounds = try parsed("1 lb raw shrimp")
        let exact = try XCTUnwrap(pounds.converted(to: .metric).quantity.exactValue)
        XCTAssertEqual(NSDecimalNumber(decimal: exact).doubleValue, 453.59237, accuracy: 0.000_001)
        XCTAssertEqual(convert("1 lb raw shrimp", to: .metric), "454 g raw shrimp")
        XCTAssertEqual(convert("¾ cup panko bread crumbs", to: .metric), "38 g panko bread crumbs")
        XCTAssertEqual(IngredientMeasurementFormatter.formatLine("1.5 l milk", system: .metric), "1500 ml milk")
        XCTAssertEqual(IngredientMeasurementFormatter.formatLine("37.5 g panko"), "37.5 g panko")
    }

    func testKnownLiquidCupsUseVolumeButPowdersAndUnknownsRemainCups() {
        XCTAssertEqual(convert("1 cup water", to: .metric), "240 ml water")
        XCTAssertEqual(convert("1 cup Milch", to: .metric), "240 ml Milch")
        XCTAssertEqual(convert("1 cup coconut milk", to: .metric), "240 ml coconut milk")
        XCTAssertEqual(convert("1 cup Gemüsebrühe", to: .metric), "240 ml Gemüsebrühe")
        XCTAssertEqual(convert("1 cup Apfelsaft", to: .metric), "240 ml Apfelsaft")
        XCTAssertEqual(convert("1 cup Sahne", to: .metric), "240 ml Sahne")
        XCTAssertEqual(convert("1 cup Balsamicoessig", to: .metric), "240 ml Balsamicoessig")
        XCTAssertEqual(convert("1 cup Rotwein", to: .metric), "240 ml Rotwein")
        XCTAssertEqual(convert("1 cup milk powder", to: .metric), "1 cup milk powder")
        XCTAssertEqual(convert("1 cup mystery ingredient", to: .metric), "1 cup mystery ingredient")
    }

    func testKnownLiquidCupAggregatesWithMetricVolume() {
        let cup = IngredientMeasurementContribution(id: UUID(), rawText: "1 cup Milch")
        let metric = IngredientMeasurementContribution(id: UUID(), rawText: "250 ml milch")
        let result = IngredientMeasurementAggregator.aggregate([cup, metric], system: .metric)
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result[0].displayText, "490 ml Milch")
        XCTAssertEqual(Set(result[0].contributions.map(\.id)), [cup.id, metric.id])
    }

    func testScalingPreservesOriginalUnitUnlessConversionRequested() {
        XCTAssertEqual(IngredientMeasurementFormatter.formatLine("1 1/2 cups flour", multiplier: 2), "3 cup flour")
        XCTAssertEqual(IngredientMeasurementFormatter.formatLine("500 ml Milch", multiplier: Decimal(string: "1.5")!), "750 ml Milch")
        XCTAssertEqual(IngredientMeasurementFormatter.formatLine("2–3 EL Öl", multiplier: 2), "4–6 tbsp Öl")
        XCTAssertEqual(IngredientMeasurementFormatter.formatLine("2 Eier", multiplier: Decimal(string: "0.5")!), "1 Eier")
    }

    func testSpoonSymbolsArePresentationOnly() {
        let german = IngredientMeasurementUnitSymbols.localized(for: Locale(identifier: "de_DE"))

        XCTAssertEqual(
            IngredientMeasurementFormatter.formatLine("2–3 tbsp Öl", multiplier: 2, symbols: german),
            "4–6 EL Öl"
        )
        XCTAssertEqual(
            IngredientMeasurementFormatter.formatLine("1 tsp Salz", symbols: german),
            "1 TL Salz"
        )
        XCTAssertEqual(
            IngredientMeasurementFormatter.formatLine("1 EL Öl"),
            "1 tbsp Öl",
            "The canonical formatter remains stable for non-UI callers"
        )
    }

    func testSpoonSymbolsFollowLanguageRatherThanRegionOrMeasurementSystem() {
        XCTAssertEqual(
            IngredientMeasurementUnitSymbols.localized(for: Locale(identifier: "en_DE")).tablespoon,
            "tbsp"
        )
        XCTAssertEqual(
            IngredientMeasurementUnitSymbols.localized(for: Locale(identifier: "en_GB")).tablespoon,
            "tbsp"
        )
        XCTAssertEqual(
            IngredientMeasurementUnitSymbols.localized(for: Locale(identifier: "en_US")).teaspoon,
            "tsp"
        )
        XCTAssertEqual(
            IngredientMeasurementUnitSymbols.localized(for: Locale(identifier: "de_US")).tablespoon,
            "EL",
            "The UI language determines spoon notation independently of the region"
        )
    }

    func testSystemDefaultCupConventionFollowsMeasurementSystem() {
        XCTAssertEqual(CupDisplayConvention.systemDefault(for: Locale(identifier: "de_DE")), .convertToMetric)
        XCTAssertEqual(CupDisplayConvention.systemDefault(for: Locale(identifier: "en_US")), .keepCups)
        XCTAssertEqual(CupDisplayConvention.systemDefault(for: Locale(identifier: "en_GB")), .convertToMetric)
    }

    func testMeasurementPreferenceInitializationPersistsOverridesAndRepairsInvalidValues() throws {
        let suiteName = "RomanescoMeasurementPreferences-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        MeasurementPreferenceDefaults.initializeMissingOrInvalidValues(
            in: defaults,
            locale: Locale(identifier: "de_DE")
        )
        XCTAssertEqual(defaults.string(forKey: MeasurementPreferenceDefaults.cupDisplayKey), CupDisplayConvention.convertToMetric.rawValue)

        defaults.set(CupDisplayConvention.keepCups.rawValue, forKey: MeasurementPreferenceDefaults.cupDisplayKey)
        MeasurementPreferenceDefaults.initializeMissingOrInvalidValues(
            in: defaults,
            locale: Locale(identifier: "de_DE")
        )
        XCTAssertEqual(defaults.string(forKey: MeasurementPreferenceDefaults.cupDisplayKey), CupDisplayConvention.keepCups.rawValue)

        defaults.set("invalid", forKey: MeasurementPreferenceDefaults.cupDisplayKey)
        MeasurementPreferenceDefaults.initializeMissingOrInvalidValues(
            in: defaults,
            locale: Locale(identifier: "en_US")
        )
        XCTAssertEqual(defaults.string(forKey: MeasurementPreferenceDefaults.cupDisplayKey), CupDisplayConvention.keepCups.rawValue)
    }

    func testCupDisplayConventionControlsCupConversionAndReview() {
        let keptDry = IngredientMeasurementFormatter.display(
            "1 cup Mehl",
            system: .metric,
            cupDisplay: .keepCups
        )
        XCTAssertEqual(keptDry.text, "1 cup Mehl")
        XCTAssertNil(keptDry.review)

        XCTAssertEqual(
            IngredientMeasurementFormatter.display(
                "1 cup Mehl",
                system: .metric,
                cupDisplay: .convertToMetric
            ).text,
            "120 g Mehl"
        )
        XCTAssertEqual(
            IngredientMeasurementFormatter.formatLine(
                "1 cup Milch",
                system: .metric,
                cupDisplay: .keepCups
            ),
            "1 cup Milch"
        )
        XCTAssertEqual(
            IngredientMeasurementFormatter.formatLine(
                "1 cup Milch",
                system: .metric,
                cupDisplay: .convertToMetric
            ),
            "240 ml Milch"
        )
        XCTAssertEqual(
            IngredientMeasurementFormatter.formatLine(
                "1 cup unbekannt",
                system: .metric,
                cupDisplay: .convertToMetric
            ),
            "1 cup unbekannt"
        )
    }

    func testKeepingCupsAggregatesCupsWithoutMergingMetricMass() {
        let contributions = [
            IngredientMeasurementContribution(id: UUID(), rawText: "1 cup Mehl"),
            IngredientMeasurementContribution(id: UUID(), rawText: "1/2 cup Mehl"),
            IngredientMeasurementContribution(id: UUID(), rawText: "60 g Mehl")
        ]

        let kept = IngredientMeasurementAggregator.aggregate(
            contributions,
            system: .metric,
            cupDisplay: .keepCups
        )
        XCTAssertEqual(Set(kept.map(\.displayText)), ["1 ½ cup Mehl", "60 g Mehl"])

        let converted = IngredientMeasurementAggregator.aggregate(
            contributions,
            system: .metric,
            cupDisplay: .convertToMetric
        )
        XCTAssertEqual(converted.map(\.displayText), ["240 g Mehl"])
        XCTAssertEqual(converted[0].contributions.count, 3)
    }

    func testAggregationCombinesConvertibleContributionsAndPreservesProvenance() throws {
        let recipeA = UUID(), recipeB = UUID()
        let first = IngredientMeasurementContribution(id: UUID(), sourceID: recipeA, rawText: "1 l Milch")
        let second = IngredientMeasurementContribution(id: UUID(), sourceID: recipeB, rawText: "500 ml milch")
        let result = IngredientMeasurementAggregator.aggregate([first, second], system: .metric)
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result[0].displayText, "1500 ml Milch")
        XCTAssertEqual(Set(result[0].contributions.map(\.id)), [first.id, second.id])
        XCTAssertEqual(Set(result[0].contributions.compactMap(\.sourceID)), [recipeA, recipeB])
    }

    func testAggregationCombinesDryCupsWithMetricMassUsingDensity() throws {
        let contributions = [
            IngredientMeasurementContribution(id: UUID(), rawText: "1 cup Mehl"),
            IngredientMeasurementContribution(id: UUID(), rawText: "120 g mehl")
        ]
        let metric = IngredientMeasurementAggregator.aggregate(contributions, system: .metric)
        XCTAssertEqual(metric.count, 1)
        XCTAssertEqual(metric[0].displayText, "240 g Mehl")
        XCTAssertEqual(metric[0].contributions.count, 2)

        let american = IngredientMeasurementAggregator.aggregate(contributions, system: .american)
        XCTAssertEqual(american[0].displayText, "2 cup Mehl")
    }

    func testAggregationDoesNotMixDifferentIngredientsDimensionsOrUnknownCupSemantics() {
        let values = [
            IngredientMeasurementContribution(id: UUID(), rawText: "500 g Tomaten"),
            IngredientMeasurementContribution(id: UUID(), rawText: "500 ml Tomaten"),
            IngredientMeasurementContribution(id: UUID(), rawText: "1 cup mystery powder"),
            IngredientMeasurementContribution(id: UUID(), rawText: "100 ml mystery powder"),
            IngredientMeasurementContribution(id: UUID(), rawText: "1 cup chopped tomatoes")
        ]
        let result = IngredientMeasurementAggregator.aggregate(values, system: .metric)
        XCTAssertEqual(result.count, 5)
        XCTAssertTrue(result.contains { $0.displayText == "1 cup mystery powder" })
    }

    func testFormattingUsesCommonFractionsAndBoundedDecimals() throws {
        XCTAssertEqual(convert("60 ml Wasser", to: .american), "¼ cup Wasser")
        XCTAssertEqual(convert("80 ml Wasser", to: .american), "⅓ cup Wasser")
        XCTAssertEqual(convert("500 ml Wasser", to: .american), "2.08 cup Wasser")
        XCTAssertEqual(convert("1 fl oz water", to: .metric), "30 ml water")
    }

    func testBroadCupWeightMatchIsFlaggedWithAuditableExplanation() throws {
        let result = IngredientMeasurementFormatter.display("1 cup sifted flour", system: .metric)
        XCTAssertEqual(result.text, "120 g sifted flour")
        let review = try XCTUnwrap(result.review)
        XCTAssertEqual(review.ingredientIdentity, "sifted flour")
        XCTAssertEqual(review.matchedAlias, "flour")
        XCTAssertEqual(review.profileID, "wheat-flour")
        XCTAssertEqual(review.gramsPerCup, 120)
        XCTAssertTrue(review.explanation.contains("vorläufig"))
        XCTAssertTrue(review.explanation.contains("Zubereitungsart"))
    }

    func testExactProfileMatchDoesNotNeedReview() {
        let result = IngredientMeasurementFormatter.display("1 cup Mehl", system: .metric)
        XCTAssertEqual(result.text, "120 g Mehl")
        XCTAssertNil(result.review)
    }

    func testConfirmedAndCorrectedDecisionsSuppressReviewForExactPhrase() {
        let confirmed = CupWeightDecision(
            ingredientIdentity: "sifted flour", kind: .confirmed,
            gramsPerCup: 120, profileID: "wheat-flour"
        )
        let corrected = CupWeightDecision(
            ingredientIdentity: "sifted flour", kind: .corrected,
            gramsPerCup: 100, profileID: "wheat-flour"
        )
        let confirmedResult = IngredientMeasurementFormatter.display(
            "1 cup sifted flour", system: .metric,
            decisions: [confirmed.ingredientIdentity: confirmed]
        )
        let correctedResult = IngredientMeasurementFormatter.display(
            "1 cup sifted flour", system: .metric,
            decisions: [corrected.ingredientIdentity: corrected]
        )
        XCTAssertEqual(confirmedResult.text, "120 g sifted flour")
        XCTAssertNil(confirmedResult.review)
        XCTAssertEqual(correctedResult.text, "100 g sifted flour")
        XCTAssertNil(correctedResult.review)
    }

    func testKeepOriginalDecisionDisablesDensityConversion() {
        let decision = CupWeightDecision(
            ingredientIdentity: "sifted flour", kind: .keepOriginal,
            profileID: "wheat-flour"
        )
        let result = IngredientMeasurementFormatter.display(
            "1 cup sifted flour", system: .metric,
            decisions: [decision.ingredientIdentity: decision]
        )
        XCTAssertEqual(result.text, "1 cup sifted flour")
        XCTAssertNil(result.review)
    }

    func testExpandedCupWeightCatalogueKeepsPreparationSpecificProfilesDistinct() {
        XCTAssertGreaterThanOrEqual(IngredientCupWeightTable.entries.count, 50)
        XCTAssertEqual(convert("1 cup Hafermehl", to: .metric), "92 g Hafermehl")
        XCTAssertEqual(convert("1 cup Roggenmehl", to: .metric), "106 g Roggenmehl")
        XCTAssertEqual(convert("1 cup Kartoffelstärke", to: .metric), "152 g Kartoffelstärke")
        XCTAssertEqual(convert("1 cup frische Semmelbrösel", to: .metric), "84 g frische Semmelbrösel")
        XCTAssertEqual(convert("1 cup Panko", to: .metric), "50 g Panko")
        XCTAssertEqual(convert("1 cup gehackte Walnüsse", to: .metric), "113 g gehackte Walnüsse")
        XCTAssertEqual(convert("1 cup ganze Walnüsse", to: .metric), "128 g ganze Walnüsse")
    }

    func testReferenceCatalogResolvesStableWeightAndVolumeProfiles() throws {
        let flour = try XCTUnwrap(IngredientCupReferenceCatalog.profile(id: "wheat-flour"))
        XCTAssertEqual(flour.conversionKind, .weight)
        XCTAssertEqual(flour.amountPerCup, 120)
        XCTAssertTrue(flour.aliases.contains("mehl"))

        let milk = try XCTUnwrap(IngredientCupReferenceCatalog.profile(id: "milk"))
        XCTAssertEqual(milk.conversionKind, .volume)
        XCTAssertEqual(milk.amountPerCup, 240)
        XCTAssertTrue(milk.aliases.contains("milch"))

        XCTAssertNil(IngredientCupReferenceCatalog.profile(id: "invented-profile"))
        XCTAssertEqual(
            Set(IngredientCupReferenceCatalog.profiles.map(\.profileID)).count,
            IngredientCupReferenceCatalog.profiles.count,
            "Stable reference profile IDs must be unique across weight and volume profiles"
        )
    }

    func testAppleIntelligenceReferenceProvenancePropagatesIntoReview() throws {
        let identity = IngredientMeasurementParser.normalizeIngredientIdentity("plain non-fat Greek yoghurt")
        let inference = IngredientCupWeightInference(
            ingredientIdentity: identity,
            gramsPerCup: 227,
            profileID: "sour-cream",
            explanation: "Greek yoghurt is closest to sour cream.",
            source: .appleIntelligence
        )

        let display = IngredientMeasurementFormatter.display(
            "1 cup plain non-fat Greek yoghurt",
            system: .metric,
            inferences: [identity: inference]
        )
        let review = try XCTUnwrap(display.review)

        XCTAssertEqual(review.profileID, "sour-cream")
        XCTAssertEqual(review.gramsPerCup, 227)
        XCTAssertEqual(review.conversionKind, .weight)
        XCTAssertEqual(review.source, .appleIntelligence)
    }

    func testShoppingProjectionPreservesAisleOrderAggregationProvenanceAndPurchasedOrder() throws {
        let householdID = UUID()
        let listID = UUID()
        let recipeA = UUID()
        let recipeB = UUID()
        let first = ShoppingItem(
            householdID: householdID, listID: listID, recipeID: recipeA,
            recipeNameSnapshot: "A", rawText: "1 l Milch", aisle: .dairy
        )
        let second = ShoppingItem(
            householdID: householdID, listID: listID, recipeID: recipeB,
            recipeNameSnapshot: "B", rawText: "500 ml milch", aisle: .dairy
        )
        let produce = ShoppingItem(
            householdID: householdID, listID: listID, rawText: "2 Äpfel", aisle: .produce
        )
        let purchasedA = ShoppingItem(
            householdID: householdID, listID: listID, rawText: "Brot",
            aisle: .bakery, purchased: true
        )
        let purchasedB = ShoppingItem(
            householdID: householdID, listID: listID, rawText: "Reis",
            aisle: .pantry, purchased: true
        )

        let projection = ShoppingListProjection(
            items: [first, purchasedA, produce, second, purchasedB],
            aisleOrder: [.produce, .dairy, .bakery, .pantry],
            system: .metric
        )

        XCTAssertEqual(projection.sections.map(\.aisle), [.produce, .dairy])
        let dairy = try XCTUnwrap(projection.sections.first { $0.aisle == .dairy })
        XCTAssertEqual(dairy.rows.count, 1)
        XCTAssertEqual(dairy.rows[0].aggregate.displayText, "1500 ml Milch")
        XCTAssertEqual(dairy.rows[0].items.map(\.id), [first.id, second.id])
        XCTAssertEqual(dairy.rows[0].aggregate.contributions.map(\.sourceID), [recipeA, recipeB])
        XCTAssertEqual(projection.purchased.map(\.id), [purchasedA.id, purchasedB.id])
    }

    func testShoppingProjectionRepresentsEveryDistinctItemExactlyOnceAtStoreScale() {
        let householdID = UUID()
        let listID = UUID()

        for count in [25, 100, 500] {
            let items = (0..<count).map { index in
                ShoppingItem(
                    householdID: householdID,
                    listID: listID,
                    rawText: "1 g Zutat \(index)",
                    aisle: .pantry
                )
            }
            let projection = ShoppingListProjection(
                items: items,
                aisleOrder: [.pantry],
                system: .metric
            )
            let represented = projection.sections.flatMap(\.rows).flatMap(\.items).map(\.id)

            XCTAssertEqual(represented.count, count)
            XCTAssertEqual(Set(represented), Set(items.map(\.id)))
            XCTAssertTrue(projection.purchased.isEmpty)
        }
    }

    private func parsed(_ line: String, file: StaticString = #filePath, lineNumber: UInt = #line) throws -> ParsedIngredientMeasurement {
        try XCTUnwrap(IngredientMeasurementParser.parse(line), file: file, line: lineNumber)
    }

    private func convert(_ line: String, to system: MeasurementSystem) -> String {
        IngredientMeasurementFormatter.formatLine(line, system: system)
    }
}
