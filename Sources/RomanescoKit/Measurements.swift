import Foundation

/// The user's preferred display system. Count measurements are neutral and are
/// never changed merely because the preferred system changes.
public enum MeasurementSystem: String, Codable, CaseIterable, Sendable {
    case metric
    case american
}

public enum CupDisplayConvention: String, Codable, CaseIterable, Sendable {
    case keepCups
    case convertToMetric

    public static func systemDefault(for locale: Locale) -> Self {
        locale.measurementSystem == .us ? .keepCups : .convertToMetric
    }
}

public enum MeasurementPreferenceDefaults {
    public static let cupDisplayKey = "measurements.cupDisplay"

    public static func initializeMissingOrInvalidValues(
        in defaults: UserDefaults = .standard,
        locale: Locale = .autoupdatingCurrent
    ) {
        if defaults.string(forKey: cupDisplayKey).flatMap(CupDisplayConvention.init(rawValue:)) == nil {
            defaults.set(CupDisplayConvention.systemDefault(for: locale).rawValue, forKey: cupDisplayKey)
        }
    }
}

public enum MeasurementDimension: String, Codable, Sendable {
    case volume
    case mass
    case count
}

public enum CupWeightDecisionKind: String, Codable, Sendable {
    case confirmed
    case corrected
    case keepOriginal
}

public enum IngredientCupConversionKind: String, Codable, Hashable, Sendable {
    case weight
    case volume
}

public enum IngredientCupInferenceSource: String, Codable, Hashable, Sendable {
    case appleIntelligence
}

/// A user-reviewed decision for one normalized ingredient phrase. Decisions
/// are deliberately keyed by the full phrase rather than a broad alias so a
/// correction for "sifted cake flour" cannot silently affect plain flour.
public struct CupWeightDecision: Codable, Hashable, Sendable {
    public var ingredientIdentity: String
    public var kind: CupWeightDecisionKind
    public var gramsPerCup: Decimal?
    public var conversionKind: IngredientCupConversionKind?
    public var millilitersPerCup: Decimal?
    public var profileID: String?

    public init(
        ingredientIdentity: String,
        kind: CupWeightDecisionKind,
        gramsPerCup: Decimal? = nil,
        conversionKind: IngredientCupConversionKind? = nil,
        millilitersPerCup: Decimal? = nil,
        profileID: String? = nil
    ) {
        self.ingredientIdentity = ingredientIdentity
        self.kind = kind
        self.gramsPerCup = gramsPerCup
        self.conversionKind = conversionKind
        self.millilitersPerCup = millilitersPerCup
        self.profileID = profileID
    }
}

/// A provisional ingredient-specific density suggested by an inference
/// provider. Suggestions never become durable decisions until the user
/// confirms or corrects them through the existing review flow.
public struct IngredientCupWeightInference: Codable, Hashable, Sendable {
    public var ingredientIdentity: String
    public var gramsPerCup: Decimal
    public var conversionKind: IngredientCupConversionKind
    public var profileID: String
    public var explanation: String
    public var source: IngredientCupInferenceSource?

    public init(
        ingredientIdentity: String,
        gramsPerCup: Decimal,
        conversionKind: IngredientCupConversionKind = .weight,
        profileID: String = "apple-intelligence",
        explanation: String,
        source: IngredientCupInferenceSource? = nil
    ) {
        self.ingredientIdentity = ingredientIdentity
        self.gramsPerCup = gramsPerCup
        self.conversionKind = conversionKind
        self.profileID = profileID
        self.explanation = explanation
        self.source = source
    }

    public static func volume(
        ingredientIdentity: String,
        millilitersPerCup: Decimal = 240,
        profileID: String = "apple-intelligence",
        explanation: String,
        source: IngredientCupInferenceSource? = nil
    ) -> Self {
        Self(
            ingredientIdentity: ingredientIdentity,
            gramsPerCup: millilitersPerCup,
            conversionKind: .volume,
            profileID: profileID,
            explanation: explanation,
            source: source
        )
    }
}

/// Guarantees a reviewable conversion when neither a curated profile nor an
/// on-device model result is available. This is intentionally conservative:
/// recognizable pourable liquids use the standardized 240 ml cup, while all
/// other ingredients use a neutral 240 g provisional weight rather than
/// incorrectly treating a dry cup as milliliters.
public enum IngredientCupDefaultInference {
    public static func inference(
        ingredientIdentity: String,
        ingredientText: String
    ) -> IngredientCupWeightInference {
        let liquidTerms = [
            "sauce", "salsa", "dressing", "juice", "nectar", "broth", "stock",
            "vinegar", "wine", "beer", "liqueur", "sirup", "syrup", "soße", "sosse",
            "brühe", "fond", "saft", "essig", "wein", "bier"
        ]
        let normalized = " \(ingredientIdentity.lowercased()) "
        let isPourableLiquid = liquidTerms.contains { term in
            normalized.range(of: "\(term)") != nil
        }
        if isPourableLiquid {
            return .volume(
                ingredientIdentity: ingredientIdentity,
                profileID: "default-fallback",
                explanation: "Fallback classified a pourable liquid by its ingredient wording."
            )
        }
        return IngredientCupWeightInference(
            ingredientIdentity: ingredientIdentity,
            gramsPerCup: 240,
            profileID: "default-fallback",
            explanation: "Fallback used a neutral provisional cup weight.")
    }
}

public struct MeasurementConversionReview: Codable, Hashable, Sendable, Identifiable {
    public var id: String { ingredientIdentity }
    public var ingredientIdentity: String
    public var ingredientText: String
    public var matchedAlias: String
    public var profileID: String
    public var gramsPerCup: Decimal
    public var conversionKind: IngredientCupConversionKind = .weight
    public var explanation: String
    public var source: IngredientCupInferenceSource? = nil
}

public struct IngredientCupReferenceProfile: Hashable, Sendable {
    public var profileID: String
    public var aliases: [String]
    public var conversionKind: IngredientCupConversionKind
    public var amountPerCup: Decimal

    public init(
        profileID: String,
        aliases: [String],
        conversionKind: IngredientCupConversionKind,
        amountPerCup: Decimal
    ) {
        self.profileID = profileID
        self.aliases = aliases
        self.conversionKind = conversionKind
        self.amountPerCup = amountPerCup
    }
}

public struct IngredientMeasurementDisplay: Hashable, Sendable {
    public var text: String
    public var review: MeasurementConversionReview?

    public init(text: String, review: MeasurementConversionReview? = nil) {
        self.text = text
        self.review = review
    }
}

/// Units understood by Romanesco's conservative ingredient parser.
///
/// `cup` is deliberately defined as exactly 240 ml for liquid-volume math.
/// Known ingredients may additionally use the explicit cup-weight profiles
/// below; unknown ingredients never receive an inferred density.
public enum IngredientMeasurementUnit: String, Codable, CaseIterable, Sendable {
    case milliliter
    case liter
    case teaspoon
    case tablespoon
    case cup
    case germanCup
    case fluidOunce
    case gram
    case kilogram
    case ounce
    case pound
    case count

    public var dimension: MeasurementDimension {
        switch self {
        case .milliliter, .liter, .teaspoon, .tablespoon, .cup, .germanCup, .fluidOunce: .volume
        case .gram, .kilogram, .ounce, .pound: .mass
        case .count: .count
        }
    }

    public var system: MeasurementSystem? {
        switch self {
        // Teaspoons and tablespoons are common in metric recipes as fixed
        // 5 ml / 15 ml kitchen measures. Treating them as metric avoids noisy
        // rewrites to millilitres while retaining exact conversion semantics.
        case .milliliter, .liter, .teaspoon, .tablespoon, .gram, .kilogram: .metric
        case .cup, .fluidOunce, .ounce, .pound: .american
        case .germanCup, .count: nil
        }
    }

    /// Multiplication factor to ml, g, or count according to `dimension`.
    fileprivate var baseFactor: Decimal {
        switch self {
        case .milliliter, .gram, .count: 1
        case .liter, .kilogram: 1_000
        case .teaspoon: 5
        case .tablespoon: 15
        case .cup, .germanCup: 240
        // Deliberate kitchen convention: 8 fl oz = 1 product cup = 240 ml.
        case .fluidOunce: 30
        case .ounce: Decimal(string: "28.349523125")!
        case .pound: Decimal(string: "453.59237")!
        }
    }

}

public struct IngredientMeasurementUnitSymbols: Hashable, Sendable {
    public var milliliter: String
    public var liter: String
    public var teaspoon: String
    public var tablespoon: String
    public var cup: String
    public var germanCup: String
    public var fluidOunce: String
    public var gram: String
    public var kilogram: String
    public var ounce: String
    public var pound: String
    public var count: String

    public init(
        milliliter: String = "ml",
        liter: String = "l",
        teaspoon: String = "tsp",
        tablespoon: String = "tbsp",
        cup: String = "cup",
        germanCup: String = "Tasse",
        fluidOunce: String = "fl oz",
        gram: String = "g",
        kilogram: String = "kg",
        ounce: String = "oz",
        pound: String = "lb",
        count: String = ""
    ) {
        self.milliliter = milliliter
        self.liter = liter
        self.teaspoon = teaspoon
        self.tablespoon = tablespoon
        self.cup = cup
        self.germanCup = germanCup
        self.fluidOunce = fluidOunce
        self.gram = gram
        self.kilogram = kilogram
        self.ounce = ounce
        self.pound = pound
        self.count = count
    }

    public static let canonical = IngredientMeasurementUnitSymbols()

    public static func localized(for locale: Locale) -> IngredientMeasurementUnitSymbols {
        locale.language.languageCode == .german
            ? IngredientMeasurementUnitSymbols(teaspoon: "TL", tablespoon: "EL")
            : .canonical
    }

    fileprivate subscript(unit: IngredientMeasurementUnit) -> String {
        switch unit {
        case .milliliter: milliliter
        case .liter: liter
        case .teaspoon: teaspoon
        case .tablespoon: tablespoon
        case .cup: cup
        case .germanCup: germanCup
        case .fluidOunce: fluidOunce
        case .gram: gram
        case .kilogram: kilogram
        case .ounce: ounce
        case .pound: pound
        case .count: count
        }
    }
}

public struct MeasurementQuantity: Codable, Hashable, Sendable {
    public var lowerBound: Decimal
    public var upperBound: Decimal?

    public init(_ exact: Decimal) {
        lowerBound = exact
        upperBound = nil
    }

    public init(lowerBound: Decimal, upperBound: Decimal) {
        self.lowerBound = lowerBound
        self.upperBound = upperBound
    }

    public var isRange: Bool { upperBound != nil }
    public var exactValue: Decimal? { upperBound == nil ? lowerBound : nil }

    public func scaled(by multiplier: Decimal) -> Self {
        if let upperBound {
            return Self(lowerBound: lowerBound * multiplier, upperBound: upperBound * multiplier)
        }
        return Self(lowerBound * multiplier)
    }
}

public struct ParsedIngredientMeasurement: Codable, Hashable, Sendable {
    public var originalText: String
    public var quantity: MeasurementQuantity
    public var unit: IngredientMeasurementUnit
    public var ingredientText: String
    public var normalizedIngredientIdentity: String

    public init(
        originalText: String,
        quantity: MeasurementQuantity,
        unit: IngredientMeasurementUnit,
        ingredientText: String,
        normalizedIngredientIdentity: String
    ) {
        self.originalText = originalText
        self.quantity = quantity
        self.unit = unit
        self.ingredientText = ingredientText
        self.normalizedIngredientIdentity = normalizedIngredientIdentity
    }

    public var dimension: MeasurementDimension { unit.dimension }

    public func scaled(by multiplier: Decimal) -> Self {
        var result = self
        result.quantity = quantity.scaled(by: multiplier)
        return result
    }

    /// Converts to a readable unit in `system`, without ever crossing dimensions.
    public func converted(
        to system: MeasurementSystem,
        cupWeightRule: IngredientCupWeightRule = .automatic,
        cupDisplay: CupDisplayConvention = .convertToMetric
    ) -> Self {
        guard dimension != .count else { return self }
        // A German "Tasse" has no reliable standardized size in source recipes.
        guard unit != .germanCup else { return self }
        // Metric kitchens also use the standardized 5 ml / 15 ml spoon
        // measures. Preserve the compact recipe notation instead of turning
        // every tsp/tbsp into ml when metric display is selected.
        if system == .metric, unit == .teaspoon || unit == .tablespoon { return self }

        if cupWeightRule == .keepOriginal,
           (unit == .cup || (unit.dimension == .mass && system == .american)) {
            return self
        }
        if unit == .cup, cupDisplay == .keepCups { return self }
        let gramsPerCup: Decimal? = switch cupWeightRule {
        case .automatic: IngredientCupWeightTable.gramsPerCup(for: normalizedIngredientIdentity)
        case .fixed(let value): value
        case .fixedVolume: nil
        case .keepOriginal: nil
        }
        if let gramsPerCup {
            if unit == .cup, cupDisplay == .convertToMetric {
                let grams = quantity.scaled(by: gramsPerCup)
                let target: IngredientMeasurementUnit = abs(grams.lowerBound.doubleValue) >= 1_000 ? .kilogram : .gram
                var result = self
                result.unit = target
                result.quantity = grams.scaled(by: 1 / target.baseFactor)
                return result
            }
            if unit.dimension == .mass, system == .american {
                let grams = quantity.scaled(by: unit.baseFactor)
                var result = self
                result.unit = .cup
                result.quantity = grams.scaled(by: 1 / gramsPerCup)
                return result
            }
        }
        if case .fixedVolume(let millilitersPerCup) = cupWeightRule,
           unit == .cup,
           cupDisplay == .convertToMetric {
            let milliliters = quantity.scaled(by: millilitersPerCup)
            let target: IngredientMeasurementUnit = abs(milliliters.lowerBound.doubleValue) >= 1_000 ? .liter : .milliliter
            var result = self
            result.unit = target
            result.quantity = milliliters.scaled(by: 1 / target.baseFactor)
            return result
        }
        // An unknown cup ingredient may be dry. Only identities in the explicit
        // liquid table use the 240 ml convention; all others remain cups.
        if unit == .cup,
           cupDisplay == .convertToMetric,
           IngredientLiquidVolumeTable.profile(for: normalizedIngredientIdentity) == nil {
            return self
        }

        let base = quantity.scaled(by: unit.baseFactor)
        let targetSystem: MeasurementSystem = unit == .cup && cupDisplay == .convertToMetric ? .metric : system
        let target = Self.preferredUnit(forBaseQuantity: base.lowerBound, dimension: dimension, system: targetSystem)
        var result = self
        result.unit = target
        result.quantity = MeasurementQuantity(
            lowerBound: base.lowerBound / target.baseFactor,
            upperBound: base.upperBound.map { $0 / target.baseFactor }
        )
        return result
    }

    private static func preferredUnit(
        forBaseQuantity value: Decimal,
        dimension: MeasurementDimension,
        system: MeasurementSystem
    ) -> IngredientMeasurementUnit {
        let magnitude = abs(NSDecimalNumber(decimal: value).doubleValue)
        switch (dimension, system) {
        case (.volume, .metric): return magnitude >= 1_000 ? .liter : .milliliter
        case (.mass, .metric): return magnitude >= 1_000 ? .kilogram : .gram
        case (.volume, .american):
            if magnitude >= 60 { return .cup }
            if magnitude >= 15 { return .tablespoon }
            return .teaspoon
        case (.mass, .american): return magnitude >= IngredientMeasurementUnit.pound.baseFactor.doubleValue ? .pound : .ounce
        case (.count, _): return .count
        }
    }
}

public enum IngredientCupWeightRule: Hashable, Sendable {
    case automatic
    case fixed(Decimal)
    case fixedVolume(Decimal)
    case keepOriginal
}

/// Ingredient-specific mass represented by one 240 ml US cup.
///
/// Values follow the King Arthur Baking Ingredient Weight Chart convention:
/// https://www.kingarthurbaking.com/learn/ingredient-weight-chart
/// The table is intentionally small and conservative. More specific aliases
/// precede broad defaults. Do not add ingredients whose preparation (chopped,
/// sifted, packed, or cooked) materially changes cup weight unless that state is
/// represented by an explicit alias.
public enum IngredientCupWeightTable {
    public struct Entry: Hashable, Sendable {
        public var profileID: String
        public var aliases: [String]
        public var gramsPerCup: Decimal

        public init(profileID: String, aliases: [String], gramsPerCup: Decimal) {
            self.profileID = profileID
            self.aliases = aliases
            self.gramsPerCup = gramsPerCup
        }
    }

    public static let entries: [Entry] = [
        Entry(profileID: "almond-flour", aliases: ["almond flour", "mandelmehl"], gramsPerCup: 96),
        Entry(profileID: "almond-meal", aliases: ["almond meal", "gemahlene mandeln"], gramsPerCup: 84),
        Entry(profileID: "whole-wheat-flour", aliases: ["whole wheat flour", "wholemeal flour", "vollkornmehl"], gramsPerCup: 113),
        Entry(profileID: "pizza-00-flour", aliases: ["00 pizza flour", "pizza flour tipo 00", "pizzamehl tipo 00"], gramsPerCup: 116),
        Entry(profileID: "amaranth-flour", aliases: ["amaranth flour", "amaranthmehl"], gramsPerCup: 103),
        Entry(profileID: "brown-rice-flour", aliases: ["brown rice flour", "vollkornreismehl"], gramsPerCup: 128),
        Entry(profileID: "buckwheat-flour", aliases: ["buckwheat flour", "buchweizenmehl"], gramsPerCup: 120),
        Entry(profileID: "chickpea-flour", aliases: ["chickpea flour", "gram flour", "kichererbsenmehl"], gramsPerCup: 85),
        Entry(profileID: "coconut-flour", aliases: ["coconut flour", "kokosmehl"], gramsPerCup: 128),
        Entry(profileID: "durum-flour", aliases: ["durum flour", "hartweizenmehl"], gramsPerCup: 124),
        Entry(profileID: "masa-harina", aliases: ["masa harina"], gramsPerCup: 93),
        Entry(profileID: "oat-flour", aliases: ["oat flour", "hafermehl"], gramsPerCup: 92),
        Entry(profileID: "pastry-flour", aliases: ["pastry flour"], gramsPerCup: 106),
        Entry(profileID: "rye-flour", aliases: ["medium rye flour", "rye flour", "roggenmehl", "pumpernickel flour"], gramsPerCup: 106),
        Entry(profileID: "semolina-flour", aliases: ["semolina flour", "semolina", "hartweizengriess"], gramsPerCup: 163),
        Entry(profileID: "sorghum-flour", aliases: ["sorghum flour", "sorghummehl"], gramsPerCup: 138),
        Entry(profileID: "spelt-flour", aliases: ["spelt flour", "dinkelmehl"], gramsPerCup: 99),
        Entry(profileID: "teff-flour", aliases: ["teff flour", "teffmehl"], gramsPerCup: 135),
        Entry(profileID: "tapioca-starch", aliases: ["tapioca starch", "tapioca flour", "tapiokastarke"], gramsPerCup: 113),
        Entry(profileID: "potato-flour", aliases: ["potato flour", "kartoffelmehl"], gramsPerCup: 184),
        Entry(profileID: "potato-starch", aliases: ["potato starch", "kartoffelstarke"], gramsPerCup: 152),
        Entry(profileID: "brown-sugar-packed", aliases: ["brown sugar", "brauner zucker"], gramsPerCup: 213),
        Entry(profileID: "powdered-sugar", aliases: ["confectioners sugar", "powdered sugar", "icing sugar", "puderzucker"], gramsPerCup: 113),
        Entry(profileID: "demerara-sugar", aliases: ["demerara sugar", "demerarazucker"], gramsPerCup: 220),
        Entry(profileID: "turbinado-sugar", aliases: ["turbinado sugar", "raw sugar", "rohzucker"], gramsPerCup: 180),
        Entry(profileID: "wheat-flour", aliases: ["all purpose flour", "plain flour", "bread flour", "weizenmehl", "flour", "mehl"], gramsPerCup: 120),
        Entry(profileID: "granulated-sugar", aliases: ["granulated sugar", "white sugar", "caster sugar", "sugar", "zucker"], gramsPerCup: 198),
        Entry(profileID: "cocoa-powder", aliases: ["unsweetened cocoa powder", "cocoa powder", "kakaopulver", "kakao"], gramsPerCup: 84),
        Entry(profileID: "cornstarch", aliases: ["cornstarch", "corn starch", "maisstarke", "speisestarke", "starke"], gramsPerCup: 112),
        Entry(profileID: "cornmeal", aliases: ["whole cornmeal", "cornmeal", "maisgriess"], gramsPerCup: 138),
        Entry(profileID: "polenta", aliases: ["coarse polenta", "polenta"], gramsPerCup: 163),
        Entry(profileID: "rolled-oats", aliases: ["old fashioned oats", "quick oats", "rolled oats", "haferflocken"], gramsPerCup: 89),
        Entry(profileID: "steel-cut-oats", aliases: ["steel cut oats", "haferschrot"], gramsPerCup: 140),
        Entry(profileID: "long-grain-dry-rice", aliases: ["long grain rice", "white rice", "uncooked rice", "reis"], gramsPerCup: 198),
        Entry(profileID: "fresh-breadcrumbs", aliases: ["fresh breadcrumbs", "frische semmelbrosel"], gramsPerCup: 84),
        Entry(profileID: "panko", aliases: ["panko breadcrumbs", "panko"], gramsPerCup: 50),
        Entry(profileID: "dry-breadcrumbs", aliases: ["dry breadcrumbs", "breadcrumbs", "semmelbrosel", "paniermehl"], gramsPerCup: 112),
        Entry(profileID: "chocolate-chips", aliases: ["chocolate chips", "chocolate chunks", "schokotropfen"], gramsPerCup: 170),
        Entry(profileID: "sweetened-shredded-coconut", aliases: ["sweetened shredded coconut", "gesusste kokosraspeln"], gramsPerCup: 85),
        Entry(profileID: "unsweetened-shredded-coconut", aliases: ["unsweetened shredded coconut", "ungesusste kokosraspeln", "kokosraspeln"], gramsPerCup: 53),
        Entry(profileID: "peanut-butter", aliases: ["peanut butter", "erdnussbutter"], gramsPerCup: 270),
        Entry(profileID: "honey", aliases: ["honey", "honig"], gramsPerCup: 336),
        Entry(profileID: "maple-syrup", aliases: ["maple syrup", "ahornsirup"], gramsPerCup: 312),
        Entry(profileID: "molasses", aliases: ["molasses", "melasse"], gramsPerCup: 340),
        Entry(profileID: "cream-cheese", aliases: ["cream cheese", "frischkase"], gramsPerCup: 227),
        Entry(profileID: "sour-cream", aliases: ["sour cream", "saure sahne", "sauerrahm"], gramsPerCup: 227),
        Entry(profileID: "tahini", aliases: ["tahini paste", "tahini"], gramsPerCup: 256),
        Entry(profileID: "whole-almonds", aliases: ["whole almonds", "ganze mandeln"], gramsPerCup: 142),
        Entry(profileID: "sliced-almonds", aliases: ["sliced almonds", "mandelblattchen"], gramsPerCup: 86),
        Entry(profileID: "slivered-almonds", aliases: ["slivered almonds", "mandelstifte"], gramsPerCup: 114),
        Entry(profileID: "chopped-walnuts", aliases: ["chopped walnuts", "gehackte walnusse"], gramsPerCup: 113),
        Entry(profileID: "whole-walnuts", aliases: ["whole walnuts", "ganze walnusse"], gramsPerCup: 128),
        Entry(profileID: "diced-pecans", aliases: ["diced pecans", "chopped pecans", "gehackte pekannusse"], gramsPerCup: 114),
        Entry(profileID: "whole-pecans", aliases: ["whole pecans", "ganze pekannusse"], gramsPerCup: 105),
        Entry(profileID: "sesame-seeds", aliases: ["sesame seeds", "sesam"], gramsPerCup: 142),
        Entry(profileID: "sunflower-seeds", aliases: ["sunflower seeds", "sonnenblumenkerne"], gramsPerCup: 140),
        Entry(profileID: "chia-seeds", aliases: ["chia seeds", "chiasamen"], gramsPerCup: 148),
        Entry(profileID: "dried-cranberries", aliases: ["dried cranberries", "getrocknete cranberries"], gramsPerCup: 114),
        Entry(profileID: "chopped-dates", aliases: ["chopped dates", "gehackte datteln"], gramsPerCup: 149),
        Entry(profileID: "butter", aliases: ["butter"], gramsPerCup: 226)
    ]

    /// Deterministic resolver boundary. A future optional classifier may select
    /// one of these stable profiles, but parsing and arithmetic remain local and
    /// deterministic and an unfamiliar ingredient must resolve to `nil`.
    public static func profile(for normalizedIngredientIdentity: String) -> Entry? {
        let padded = " \(normalizedIngredientIdentity) "
        return entries.first { entry in
            entry.aliases.contains(where: { padded.contains(" \($0) ") })
        }
    }

    public static func gramsPerCup(for normalizedIngredientIdentity: String) -> Decimal? {
        profile(for: normalizedIngredientIdentity)?.gramsPerCup
    }

    public static func entry(profileID: String) -> Entry? {
        entries.first { $0.profileID == profileID }
    }

    public struct Match: Hashable, Sendable {
        public var profile: Entry
        public var matchedAlias: String
        public var requiresReview: Bool
    }

    public static func match(for normalizedIngredientIdentity: String) -> Match? {
        let padded = " \(normalizedIngredientIdentity) "
        for entry in entries {
            guard let alias = entry.aliases.first(where: { padded.contains(" \($0) ") }) else { continue }
            return Match(
                profile: entry,
                matchedAlias: alias,
                requiresReview: normalizedIngredientIdentity != alias
            )
        }
        return nil
    }
}

/// Ingredients for which a cup is unambiguously a liquid-volume measurement.
/// Absence means "unknown", not liquid. German compounds are supported through
/// conservative word suffixes, while powder and solid forms are excluded.
public enum IngredientLiquidVolumeTable {
    public struct Entry: Hashable, Sendable {
        public var profileID: String
        public var aliases: [String]
        public var wordSuffixes: [String]
        public var exclusions: [String]

        public init(profileID: String, aliases: [String], wordSuffixes: [String] = [], exclusions: [String] = []) {
            self.profileID = profileID
            self.aliases = aliases
            self.wordSuffixes = wordSuffixes
            self.exclusions = exclusions
        }
    }

    public static let entries: [Entry] = [
        Entry(profileID: "water", aliases: ["water", "wasser"], wordSuffixes: ["wasser"]),
        Entry(
            profileID: "milk",
            aliases: ["milk", "milch"], wordSuffixes: ["milch"],
            exclusions: ["milk powder", "powdered milk", "dry milk", "milchpulver", "trockenmilch"]
        ),
        Entry(
            profileID: "oil",
            aliases: ["oil", "ol", "olive oil", "vegetable oil", "cooking oil", "olivenol", "rapsol", "sonnenblumenol", "kokosol"],
            exclusions: ["oil powder", "olpulver"]
        ),
        Entry(
            profileID: "broth",
            aliases: ["broth", "stock", "bruhe", "fond"], wordSuffixes: ["bruhe"],
            exclusions: ["broth powder", "stock powder", "stock cube", "bouillon cube", "bruhpulver", "bruhwurfel"]
        ),
        Entry(profileID: "juice", aliases: ["juice", "saft"], wordSuffixes: ["saft"]),
        Entry(
            profileID: "cream",
            aliases: ["heavy cream", "whipping cream", "cream", "sahne"], wordSuffixes: ["sahne"],
            exclusions: ["cream cheese", "ice cream", "cream powder", "powdered cream", "frischkase", "eiscreme", "sahnepulver"]
        ),
        Entry(profileID: "vinegar", aliases: ["vinegar", "essig"], wordSuffixes: ["essig"]),
        Entry(profileID: "wine", aliases: ["wine", "wein"], wordSuffixes: ["wein"])
    ]

    public static func profile(for normalizedIngredientIdentity: String) -> Entry? {
        let padded = " \(normalizedIngredientIdentity) "
        let words = normalizedIngredientIdentity.split(separator: " ").map(String.init)
        return entries.first { entry in
            guard !entry.exclusions.contains(where: { padded.contains(" \($0) ") }) else { return false }
            return entry.aliases.contains(where: { padded.contains(" \($0) ") })
                || entry.wordSuffixes.contains(where: { suffix in words.contains(where: { $0.hasSuffix(suffix) }) })
        }
    }

    public static func entry(profileID: String) -> Entry? {
        entries.first { $0.profileID == profileID }
    }
}

public enum IngredientCupReferenceCatalog {
    /// Reference-only profiles are available for explicit review and model
    /// selection, but never auto-match ingredient text on their own.
    public static let referenceOnlyProfiles: [IngredientCupReferenceProfile] = [
        IngredientCupReferenceProfile(
            profileID: "greek-yogurt",
            aliases: ["Greek yoghurt", "Greek yogurt", "griechischer Joghurt"],
            conversionKind: .weight,
            amountPerCup: 245
        )
    ]

    public static var profiles: [IngredientCupReferenceProfile] {
        IngredientCupWeightTable.entries.map {
            IngredientCupReferenceProfile(
                profileID: $0.profileID,
                aliases: $0.aliases,
                conversionKind: .weight,
                amountPerCup: $0.gramsPerCup
            )
        } + IngredientLiquidVolumeTable.entries.map {
            IngredientCupReferenceProfile(
                profileID: $0.profileID,
                aliases: $0.aliases,
                conversionKind: .volume,
                amountPerCup: 240
            )
        } + referenceOnlyProfiles
    }

    public static func profile(id: String) -> IngredientCupReferenceProfile? {
        if let entry = IngredientCupWeightTable.entry(profileID: id) {
            return IngredientCupReferenceProfile(
                profileID: entry.profileID,
                aliases: entry.aliases,
                conversionKind: .weight,
                amountPerCup: entry.gramsPerCup
            )
        }
        if let entry = IngredientLiquidVolumeTable.entry(profileID: id) {
            return IngredientCupReferenceProfile(
                profileID: entry.profileID,
                aliases: entry.aliases,
                conversionKind: .volume,
                amountPerCup: 240
            )
        }
        return referenceOnlyProfiles.first { $0.profileID == id }
    }
}

private extension MeasurementQuantity {
    init(lowerBound: Decimal, upperBound: Decimal?) {
        self.lowerBound = lowerBound
        self.upperBound = upperBound
    }
}

private extension Decimal {
    var doubleValue: Double { NSDecimalNumber(decimal: self).doubleValue }
}

public enum IngredientMeasurementParser {
    /// Parses only a leading quantity and an optional known unit. Lines without a
    /// recognized unit are treated as exact counts only when they do not look like
    /// package notation (for example, `2 x 400 g`).
    public static func parse(_ line: String) -> ParsedIngredientMeasurement? {
        let original = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !original.isEmpty, !original.hasSuffix(":") else { return nil }
        let normalizedFractions = replacingVulgarFractions(in: original)
        guard let first = parseNumber(atStartOf: normalizedFractions) else { return nil }

        var remainder = String(normalizedFractions[first.endIndex...]).trimmingCharacters(in: .whitespaces)
        guard !remainder.hasPrefix("/") else { return nil }
        var quantity = MeasurementQuantity(first.value)
        if let range = parseRangeContinuation(remainder) {
            guard range.value >= first.value else { return nil }
            quantity = MeasurementQuantity(lowerBound: first.value, upperBound: range.value)
            remainder = String(remainder[range.endIndex...]).trimmingCharacters(in: .whitespaces)
        }

        let parsedUnit = parseUnit(atStartOf: remainder)
        let unit: IngredientMeasurementUnit
        let ingredient: String
        if let parsedUnit {
            unit = parsedUnit.unit
            ingredient = String(remainder[parsedUnit.endIndex...]).trimmingCharacters(in: separators)
        } else {
            guard !quantity.isRange,
                  !remainder.lowercased().hasPrefix("x "),
                  !remainder.lowercased().hasPrefix("× ") else { return nil }
            unit = .count
            ingredient = remainder.trimmingCharacters(in: separators)
        }
        guard !ingredient.isEmpty else { return nil }
        let identity = normalizeIngredientIdentity(ingredient)
        guard !identity.isEmpty else { return nil }
        return ParsedIngredientMeasurement(
            originalText: original,
            quantity: quantity,
            unit: unit,
            ingredientText: ingredient,
            normalizedIngredientIdentity: identity
        )
    }

    public static func normalizeIngredientIdentity(_ ingredient: String) -> String {
        let folded = ingredient.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: .current)
        let words = folded.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
        return words.joined(separator: " ")
    }

    private static let separators = CharacterSet.whitespaces.union(CharacterSet(charactersIn: ",;"))

    private struct ParsedNumber {
        var value: Decimal
        var endIndex: String.Index
    }

    private enum NumberPatternKind { case mixedFraction, fraction, decimal }

    private static let numberPatterns: [(NSRegularExpression, NumberPatternKind)] = [
        (#"^([0-9]+)\s+([0-9]+)\s*/\s*([0-9]+)"#, .mixedFraction),
        (#"^([0-9]+)\s*/\s*([0-9]+)"#, .fraction),
        (#"^([0-9]+(?:[.,][0-9]+)?)"#, .decimal)
    ].compactMap { pattern, kind in
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        return (regex, kind)
    }

    private static let rangeContinuationRegex = try? NSRegularExpression(
        pattern: #"^(?:-|–|—|to\b|bis\b)\s*"#,
        options: [.caseInsensitive]
    )

    private static func parseNumber(atStartOf text: String) -> ParsedNumber? {
        let range = NSRange(text.startIndex..., in: text)
        for (regex, kind) in numberPatterns {
            guard let match = regex.firstMatch(in: text, range: range),
                  let entire = Range(match.range(at: 0), in: text),
                  let parsed = parsedNumberValue(kind, match: match, text: text), parsed > 0 else { continue }
            return ParsedNumber(value: parsed, endIndex: entire.upperBound)
        }
        return nil
    }

    private static func parsedNumberValue(
        _ kind: NumberPatternKind,
        match: NSTextCheckingResult,
        text: String
    ) -> Decimal? {
        switch kind {
        case .mixedFraction:
            guard let whole = decimal(capture(1, match: match, text: text)),
                  let part = fraction(
                    numerator: capture(2, match: match, text: text),
                    denominator: capture(3, match: match, text: text)
                  ) else { return nil }
            return whole + part
        case .fraction:
            return fraction(
                numerator: capture(1, match: match, text: text),
                denominator: capture(2, match: match, text: text)
            )
        case .decimal:
            return decimal(capture(1, match: match, text: text))
        }
    }

    private static func parseRangeContinuation(_ text: String) -> ParsedNumber? {
        let fullRange = NSRange(text.startIndex..., in: text)
        guard let result = rangeContinuationRegex?.firstMatch(in: text, range: fullRange),
              let match = Range(result.range, in: text) else { return nil }
        let tail = String(text[match.upperBound...])
        guard let parsed = parseNumber(atStartOf: tail) else { return nil }
        let consumed = tail.distance(from: tail.startIndex, to: parsed.endIndex)
        return ParsedNumber(value: parsed.value, endIndex: text.index(match.upperBound, offsetBy: consumed))
    }

    private struct ParsedUnit {
        var unit: IngredientMeasurementUnit
        var endIndex: String.Index
    }

    private static func parseUnit(atStartOf text: String) -> ParsedUnit? {
        let aliases: [(String, IngredientMeasurementUnit)] = [
            (#"^(?:fluid\s+ounces?|fl\.?\s*oz\.?)\b"#, .fluidOunce),
            (#"^(?:milliliters?|millilitres?|ml)\b\.?"#, .milliliter),
            (#"^(?:liters?|litres?|l)\b\.?"#, .liter),
            (#"^(?:teaspoons?|tsp\.?|tl\.?)\b"#, .teaspoon),
            (#"^(?:tablespoons?|tbsp\.?|el\.?)\b"#, .tablespoon),
            (#"^(?:cups?)\b"#, .cup),
            (#"^(?:tassen?|tasse)\b"#, .germanCup),
            (#"^(?:kilograms?|kilogrammes?|kg)\b\.?"#, .kilogram),
            (#"^(?:grams?|grammes?|g)\b\.?"#, .gram),
            (#"^(?:ounces?|oz\.?)\b"#, .ounce),
            (#"^(?:pounds?|lbs?\.?)\b"#, .pound),
            (#"^(?:pieces?|pcs?\.?|stuck|stueck|stück)\b"#, .count)
        ]
        for (pattern, unit) in aliases {
            if let range = text.range(of: pattern, options: [.regularExpression, .caseInsensitive, .diacriticInsensitive], locale: .current) {
                return ParsedUnit(unit: unit, endIndex: range.upperBound)
            }
        }
        return nil
    }

    private static func replacingVulgarFractions(in text: String) -> String {
        let replacements: [Character: String] = [
            "¼": "1/4", "½": "1/2", "¾": "3/4", "⅐": "1/7", "⅑": "1/9", "⅒": "1/10",
            "⅓": "1/3", "⅔": "2/3", "⅕": "1/5", "⅖": "2/5", "⅗": "3/5", "⅘": "4/5",
            "⅙": "1/6", "⅚": "5/6", "⅛": "1/8", "⅜": "3/8", "⅝": "5/8", "⅞": "7/8"
        ]
        var output = ""
        for character in text {
            guard let replacement = replacements[character] else { output.append(character); continue }
            if let last = output.last, last.isNumber { output.append(" ") }
            output.append(replacement)
        }
        return output
    }

    private static func decimal(_ value: String?) -> Decimal? {
        guard let value else { return nil }
        return Decimal(string: value.replacingOccurrences(of: ",", with: "."), locale: Locale(identifier: "en_US_POSIX"))
    }

    private static func fraction(numerator: String?, denominator: String?) -> Decimal? {
        guard let numerator = decimal(numerator), let denominator = decimal(denominator), denominator != 0 else { return nil }
        return numerator / denominator
    }

    private static func capture(_ index: Int, match: NSTextCheckingResult, text: String) -> String? {
        guard match.range(at: index).location != NSNotFound, let range = Range(match.range(at: index), in: text) else { return nil }
        return String(text[range])
    }
}

public enum IngredientMeasurementFormatter {
    /// Scales a parseable line and optionally converts it to the preferred system.
    /// Headings and ambiguous or unparseable lines are returned unchanged.
    public static func formatLine(
        _ line: String,
        multiplier: Decimal = 1,
        system: MeasurementSystem? = nil,
        cupDisplay: CupDisplayConvention = .convertToMetric,
        symbols: IngredientMeasurementUnitSymbols = .canonical
    ) -> String {
        guard var measurement = IngredientMeasurementParser.parse(line) else { return line }
        measurement = measurement.scaled(by: multiplier)
        if let system { measurement = measurement.converted(to: system, cupDisplay: cupDisplay) }
        return format(
            measurement,
            symbols: symbols,
            roundConvertedMetricQuantities: system == .metric
        )
    }

    /// Formats a line and reports broad density-profile matches that need a
    /// human decision. Exact table aliases are deterministic and do not need
    /// review. A confirmed/corrected decision suppresses future warnings for
    /// that exact normalized ingredient phrase.
    public static func display(
        _ line: String,
        multiplier: Decimal = 1,
        system: MeasurementSystem? = nil,
        decisions: [String: CupWeightDecision] = [:],
        inferences: [String: IngredientCupWeightInference] = [:],
        cupDisplay: CupDisplayConvention = .convertToMetric,
        symbols: IngredientMeasurementUnitSymbols = .canonical
    ) -> IngredientMeasurementDisplay {
        guard var measurement = IngredientMeasurementParser.parse(line) else {
            return IngredientMeasurementDisplay(text: line)
        }
        measurement = measurement.scaled(by: multiplier)
        guard let system else { return IngredientMeasurementDisplay(text: format(measurement, symbols: symbols)) }

        let identity = measurement.normalizedIngredientIdentity
        let decision = decisions[identity]
        let match = IngredientCupWeightTable.match(for: identity)
        let inference = match == nil ? inferences[identity] : nil
        let rule: IngredientCupWeightRule = switch decision?.kind {
        case .confirmed, .corrected:
            if decision?.conversionKind == .volume {
                .fixedVolume(decision?.millilitersPerCup ?? 240)
            } else {
                decision?.gramsPerCup.map(IngredientCupWeightRule.fixed) ?? .automatic
            }
        case .keepOriginal: .keepOriginal
        case nil:
            inference.map {
                $0.conversionKind == .volume
                    ? .fixedVolume($0.gramsPerCup)
                    : .fixed($0.gramsPerCup)
            } ?? .automatic
        }
        let converted = measurement.converted(to: system, cupWeightRule: rule, cupDisplay: cupDisplay)

        let review: MeasurementConversionReview?
        if decision == nil,
           let match,
           match.requiresReview,
           ((measurement.unit == .cup && cupDisplay == .convertToMetric)
               || (measurement.unit.dimension == .mass && system == .american)) {
            review = MeasurementConversionReview(
                ingredientIdentity: identity,
                ingredientText: measurement.ingredientText,
                matchedAlias: match.matchedAlias,
                profileID: match.profile.profileID,
                gramsPerCup: match.profile.gramsPerCup,
                conversionKind: .weight,
                explanation: "„\(measurement.ingredientText)“ enthält den erkannten Begriff „\(match.matchedAlias)“. Deshalb wurde vorläufig das Profil „\(match.profile.profileID)“ mit \(formatNumber(match.profile.gramsPerCup, preferFractions: false)) g pro Cup verwendet. Zusätze oder Zubereitungsart können das Gewicht verändern.",
                source: nil
            )
        } else if decision == nil,
                  let inference,
                  measurement.unit == .cup,
                  cupDisplay == .convertToMetric {
            review = MeasurementConversionReview(
                ingredientIdentity: identity,
                ingredientText: measurement.ingredientText,
                matchedAlias: identity,
                profileID: inference.profileID,
                gramsPerCup: inference.gramsPerCup,
                conversionKind: inference.conversionKind,
                explanation: inference.explanation,
                source: inference.source
            )
        } else {
            review = nil
        }

        guard let review else {
            return IngredientMeasurementDisplay(text: format(
                converted,
                symbols: symbols,
                roundConvertedMetricQuantities: system == .metric
            ))
        }
        return IngredientMeasurementDisplay(
            text: format(
                converted,
                symbols: symbols,
                roundConvertedMetricQuantities: system == .metric
            ),
            review: review
        )
    }

    public static func format(
        _ measurement: ParsedIngredientMeasurement,
        symbols: IngredientMeasurementUnitSymbols = .canonical,
        roundConvertedMetricQuantities: Bool = false
    ) -> String {
        let displayed = presentationMeasurement(
            measurement,
            roundConvertedMetricQuantities: roundConvertedMetricQuantities
        )
        let roundsToWhole = roundConvertedMetricQuantities
            && [.milliliter, .liter, .gram, .kilogram].contains(displayed.unit)
        let quantity = formatQuantity(
            displayed.quantity,
            preferFractions: displayed.unit.system == .american,
            roundToWhole: roundsToWhole
        )
        let unit = symbols[displayed.unit]
        return [quantity, unit, displayed.ingredientText].filter { !$0.isEmpty }.joined(separator: " ")
    }

    public static func formatQuantity(
        _ quantity: MeasurementQuantity,
        preferFractions: Bool,
        roundToWhole: Bool = false
    ) -> String {
        let lower = formatNumber(quantity.lowerBound, preferFractions: preferFractions, roundToWhole: roundToWhole)
        guard let upper = quantity.upperBound else { return lower }
        return "\(lower)–\(formatNumber(upper, preferFractions: preferFractions, roundToWhole: roundToWhole))"
    }

    private static func presentationMeasurement(
        _ measurement: ParsedIngredientMeasurement,
        roundConvertedMetricQuantities: Bool
    ) -> ParsedIngredientMeasurement {
        guard roundConvertedMetricQuantities,
              measurement.unit == .kilogram || measurement.unit == .liter,
              !boundsAreWhole(measurement.quantity) else { return measurement }
        var displayed = measurement
        displayed.quantity = measurement.quantity.scaled(by: 1_000)
        displayed.unit = measurement.unit == .kilogram ? .gram : .milliliter
        return displayed
    }

    private static func boundsAreWhole(_ quantity: MeasurementQuantity) -> Bool {
        func isWhole(_ value: Decimal) -> Bool {
            let number = value.doubleValue
            return abs(number - number.rounded()) < 0.000_000_1
        }
        return isWhole(quantity.lowerBound) && quantity.upperBound.map(isWhole) != false
    }

    private static func formatNumber(
        _ value: Decimal,
        preferFractions: Bool,
        roundToWhole: Bool = false
    ) -> String {
        let number = value.doubleValue
        if roundToWhole {
            return String(Int(number.rounded(.toNearestOrAwayFromZero)))
        }
        if preferFractions {
            let whole = Int(floor(number))
            let fractional = number - Double(whole)
            let candidates: [(Double, String)] = [
                (0, ""), (0.125, "⅛"), (0.25, "¼"), (1.0 / 3.0, "⅓"), (0.375, "⅜"),
                (0.5, "½"), (0.625, "⅝"), (2.0 / 3.0, "⅔"), (0.75, "¾"), (0.875, "⅞"), (1, "")
            ]
            if let best = candidates.min(by: { abs($0.0 - fractional) < abs($1.0 - fractional) }), abs(best.0 - fractional) <= 0.012 {
                let adjustedWhole = best.0 == 1 ? whole + 1 : whole
                if best.1.isEmpty { return String(adjustedWhole) }
                return adjustedWhole == 0 ? best.1 : "\(adjustedWhole) \(best.1)"
            }
        }
        let rounded = (number * 100).rounded() / 100
        if rounded == rounded.rounded() { return String(Int(rounded)) }
        return String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), rounded)
            .replacingOccurrences(of: #"0+$"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\.$"#, with: "", options: .regularExpression)
    }
}

/// One source contribution to an aggregated shopping row. The raw text and
/// source identifiers remain available so editing/removal/synchronization can
/// operate on original rows rather than a lossy sum.
public struct IngredientMeasurementContribution: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var sourceID: UUID?
    public var rawText: String
    public var multiplier: Decimal

    public init(id: UUID, sourceID: UUID? = nil, rawText: String, multiplier: Decimal = 1) {
        self.id = id
        self.sourceID = sourceID
        self.rawText = rawText
        self.multiplier = multiplier
    }
}

public struct AggregatedIngredientMeasurement: Codable, Hashable, Sendable, Identifiable {
    public var id: String { key }
    public var key: String
    public var ingredientText: String
    public var quantity: MeasurementQuantity?
    public var unit: IngredientMeasurementUnit?
    public var contributions: [IngredientMeasurementContribution]
    public var displayText: String
    public var reviews: [MeasurementConversionReview]

    public init(
        key: String,
        ingredientText: String,
        quantity: MeasurementQuantity?,
        unit: IngredientMeasurementUnit?,
        contributions: [IngredientMeasurementContribution],
        displayText: String,
        reviews: [MeasurementConversionReview] = []
    ) {
        self.key = key
        self.ingredientText = ingredientText
        self.quantity = quantity
        self.unit = unit
        self.contributions = contributions
        self.displayText = displayText
        self.reviews = reviews
    }
}

/// A stable, render-ready projection of the shopping list. Building it once per
/// input change keeps measurement parsing and contribution lookup out of
/// SwiftUI's body evaluation.
public struct ShoppingListProjection: Hashable, Sendable {
    public struct AisleSection: Hashable, Sendable, Identifiable {
        public var id: Aisle { aisle }
        public var aisle: Aisle
        public var rows: [AggregateRow]
    }

    public struct AggregateRow: Hashable, Sendable, Identifiable {
        public var id: String { aggregate.id }
        public var aggregate: AggregatedIngredientMeasurement
        public var items: [ShoppingItem]
    }

    public var sections: [AisleSection]
    public var purchased: [ShoppingItem]

    public init(
        items: [ShoppingItem] = [],
        aisleOrder: [Aisle] = Aisle.defaultOrder,
        system: MeasurementSystem = .metric,
        decisions: [String: CupWeightDecision] = [:],
        inferences: [String: IngredientCupWeightInference] = [:],
        cupDisplay: CupDisplayConvention = .convertToMetric,
        symbols: IngredientMeasurementUnitSymbols = .canonical
    ) {
        var activeByAisle: [Aisle: [ShoppingItem]] = [:]
        var purchased: [ShoppingItem] = []
        for item in items {
            if item.purchased {
                purchased.append(item)
            } else {
                activeByAisle[item.aisle, default: []].append(item)
            }
        }

        self.sections = aisleOrder.compactMap { aisle in
            guard let aisleItems = activeByAisle[aisle], !aisleItems.isEmpty else { return nil }
            let contributions = aisleItems.map {
                IngredientMeasurementContribution(
                    id: $0.id,
                    sourceID: $0.recipeID,
                    rawText: $0.displayText,
                    multiplier: $0.multiplier
                )
            }
            let aggregates = IngredientMeasurementAggregator.aggregate(
                contributions,
                system: system,
                decisions: decisions,
                inferences: inferences,
                cupDisplay: cupDisplay,
                symbols: symbols
            )
            let itemByID = Dictionary(uniqueKeysWithValues: aisleItems.map { ($0.id, $0) })
            let rows = aggregates.map { aggregate in
                AggregateRow(
                    aggregate: aggregate,
                    items: aggregate.contributions.compactMap { itemByID[$0.id] }
                )
            }
            return AisleSection(aisle: aisle, rows: rows)
        }
        self.purchased = purchased
    }
}

public enum IngredientMeasurementAggregator {
    /// Aggregates only exact measurements with the same normalized ingredient
    /// identity and dimension. Ranges, package notation, and unparseable text are
    /// emitted as separate rows. Contributions are never discarded.
    public static func aggregate(
        _ contributions: [IngredientMeasurementContribution],
        system: MeasurementSystem,
        decisions: [String: CupWeightDecision] = [:],
        inferences: [String: IngredientCupWeightInference] = [:],
        cupDisplay: CupDisplayConvention = .convertToMetric,
        symbols: IngredientMeasurementUnitSymbols = .canonical
    ) -> [AggregatedIngredientMeasurement] {
        struct Candidate {
            var contribution: IngredientMeasurementContribution
            var parsed: ParsedIngredientMeasurement
            var baseValue: Decimal
            var effectiveDimension: MeasurementDimension
            var unresolvedCup: Bool
            var review: MeasurementConversionReview?
        }
        var groups: [String: [Candidate]] = [:]
        var separate: [AggregatedIngredientMeasurement] = []

        for contribution in contributions {
            guard let parsed = IngredientMeasurementParser.parse(contribution.rawText) else {
                separate.append(separateRow(
                    contribution,
                    parsed: nil,
                    system: system,
                    cupDisplay: cupDisplay,
                    symbols: symbols
                ))
                continue
            }
            guard let exact = parsed.quantity.exactValue,
                  parsed.unit != .germanCup else {
                separate.append(separateRow(
                    contribution,
                    parsed: parsed,
                    system: system,
                    cupDisplay: cupDisplay,
                    symbols: symbols
                ))
                continue
            }
            let identity = parsed.normalizedIngredientIdentity
            let decision = decisions[identity]
            let match = IngredientCupWeightTable.match(for: identity)
            let inference = match == nil ? inferences[identity] : nil
            let weightPerCup: Decimal? = switch decision?.kind {
            case .confirmed, .corrected:
                decision?.conversionKind == .volume ? nil : decision?.gramsPerCup
            case .keepOriginal: nil
            case nil:
                match?.profile.gramsPerCup ?? (inference?.conversionKind == .weight ? inference?.gramsPerCup : nil)
            }
            let inferredVolumePerCup: Decimal? = switch decision?.kind {
            case .confirmed, .corrected:
                decision?.conversionKind == .volume ? (decision?.millilitersPerCup ?? 240) : nil
            case .keepOriginal: nil
            case nil:
                inference?.conversionKind == .volume ? inference?.gramsPerCup : nil
            }
            let knownLiquid = IngredientLiquidVolumeTable.profile(for: parsed.normalizedIngredientIdentity) != nil
                || inferredVolumePerCup != nil
            let isDryCup = parsed.unit == .cup && weightPerCup != nil && cupDisplay == .convertToMetric
            let effectiveDimension: MeasurementDimension = isDryCup ? .mass : parsed.dimension
            let unresolvedCup = parsed.unit == .cup
                && (cupDisplay == .keepCups || (weightPerCup == nil && !knownLiquid))
            let factor = isDryCup
                ? weightPerCup!
                : (parsed.unit == .cup ? (inferredVolumePerCup ?? parsed.unit.baseFactor) : parsed.unit.baseFactor)
            let value = exact * contribution.multiplier * factor
            let suffix = unresolvedCup ? "unresolved-cup" : effectiveDimension.rawValue
            let key = "\(parsed.normalizedIngredientIdentity)|\(suffix)"
            let review: MeasurementConversionReview?
            if decision == nil, let match, match.requiresReview, isDryCup {
                review = MeasurementConversionReview(
                    ingredientIdentity: identity,
                    ingredientText: parsed.ingredientText,
                    matchedAlias: match.matchedAlias,
                    profileID: match.profile.profileID,
                    gramsPerCup: match.profile.gramsPerCup,
                    conversionKind: .weight,
                    explanation: "„\(parsed.ingredientText)“ enthält den erkannten Begriff „\(match.matchedAlias)“. Deshalb wurde vorläufig das Profil „\(match.profile.profileID)“ mit \(IngredientMeasurementFormatter.formatQuantity(MeasurementQuantity(match.profile.gramsPerCup), preferFractions: false)) g pro Cup verwendet. Zusätze oder Zubereitungsart können das Gewicht verändern.",
                    source: nil
                )
            } else if decision == nil, let inference, isDryCup || (parsed.unit == .cup && inferredVolumePerCup != nil) {
                review = MeasurementConversionReview(
                    ingredientIdentity: identity,
                    ingredientText: parsed.ingredientText,
                    matchedAlias: identity,
                    profileID: inference.profileID,
                    gramsPerCup: inference.gramsPerCup,
                    conversionKind: inference.conversionKind,
                    explanation: inference.explanation,
                    source: inference.source
                )
            } else {
                review = nil
            }
            groups[key, default: []].append(Candidate(
                contribution: contribution,
                parsed: parsed,
                baseValue: value,
                effectiveDimension: effectiveDimension,
                unresolvedCup: unresolvedCup,
                review: review
            ))
        }

        let combined = groups.keys.sorted().compactMap { key -> AggregatedIngredientMeasurement? in
            guard let candidates = groups[key], let first = candidates.first else { return nil }
            let total = candidates.reduce(Decimal.zero) { $0 + $1.baseValue }
            let baseUnit: IngredientMeasurementUnit
            if first.unresolvedCup { baseUnit = .cup }
            else {
                switch first.effectiveDimension {
                case .mass: baseUnit = .gram
                case .volume: baseUnit = .milliliter
                case .count: baseUnit = .count
                }
            }
            var measurement = ParsedIngredientMeasurement(
                originalText: first.parsed.originalText,
                quantity: MeasurementQuantity(total / baseUnit.baseFactor),
                unit: baseUnit,
                ingredientText: first.parsed.ingredientText,
                normalizedIngredientIdentity: first.parsed.normalizedIngredientIdentity
            )
            measurement = measurement.converted(to: system, cupDisplay: cupDisplay)
            return AggregatedIngredientMeasurement(
                key: key,
                ingredientText: first.parsed.ingredientText,
                quantity: measurement.quantity,
                unit: measurement.unit,
                contributions: candidates.map(\.contribution),
                displayText: IngredientMeasurementFormatter.format(
                    measurement,
                    symbols: symbols,
                    roundConvertedMetricQuantities: system == .metric
                ),
                reviews: Dictionary(grouping: candidates.compactMap(\.review), by: \.ingredientIdentity)
                    .values.compactMap(\.first).sorted { $0.ingredientIdentity < $1.ingredientIdentity }
            )
        }
        return combined + separate
    }

    private static func separateRow(
        _ contribution: IngredientMeasurementContribution,
        parsed: ParsedIngredientMeasurement?,
        system: MeasurementSystem,
        cupDisplay: CupDisplayConvention,
        symbols: IngredientMeasurementUnitSymbols
    ) -> AggregatedIngredientMeasurement {
        let measurement = parsed?.scaled(by: contribution.multiplier).converted(
            to: system,
            cupDisplay: cupDisplay
        )
        return AggregatedIngredientMeasurement(
            key: "separate|\(contribution.id.uuidString.lowercased())",
            ingredientText: measurement?.ingredientText ?? contribution.rawText,
            quantity: measurement?.quantity,
            unit: measurement?.unit,
            contributions: [contribution],
            displayText: measurement.map {
                IngredientMeasurementFormatter.format(
                    $0,
                    symbols: symbols,
                    roundConvertedMetricQuantities: system == .metric
                )
            } ?? contribution.rawText
        )
    }
}
