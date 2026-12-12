import Foundation

public typealias EntityID = UUID

public struct PhotoReference: Codable, Hashable, Sendable, Identifiable {
    public enum Role: String, Codable, Sendable { case primary, additional }
    public var id: String { assetHash }
    public var assetHash: String
    public var caption: String
    public var originalFilename: String?
    public var role: Role

    public init(assetHash: String, caption: String = "", originalFilename: String? = nil, role: Role = .additional) {
        self.assetHash = assetHash
        self.caption = caption
        self.originalFilename = originalFilename
        self.role = role
    }
}

public struct Recipe: Codable, Hashable, Sendable, Identifiable {
    public var id: EntityID
    public var householdID: EntityID
    public var revisionID: EntityID
    public var name: String
    public var descriptionText: String
    public var rawIngredients: String
    public var directions: String
    public var notes: String
    public var nutritionText: String
    public var servingsText: String
    public var prepTimeText: String
    public var cookTimeText: String
    public var totalTimeText: String
    public var difficultyText: String
    public var rating: Int
    public var sourceName: String
    public var sourceURL: URL?
    public var categoryIDs: [EntityID]
    public var photos: [PhotoReference]
    public var createdAt: Date
    public var updatedAt: Date
    public var isDeleted: Bool
    public var externalID: String?
    public var originalJSON: Data?

    public init(
        id: EntityID = UUID(), householdID: EntityID, revisionID: EntityID = UUID(), name: String,
        descriptionText: String = "", rawIngredients: String = "", directions: String = "",
        notes: String = "", nutritionText: String = "", servingsText: String = "",
        prepTimeText: String = "", cookTimeText: String = "", totalTimeText: String = "",
        difficultyText: String = "", rating: Int = 0, sourceName: String = "", sourceURL: URL? = nil,
        categoryIDs: [EntityID] = [], photos: [PhotoReference] = [], createdAt: Date = .now,
        updatedAt: Date = .now, isDeleted: Bool = false, externalID: String? = nil, originalJSON: Data? = nil
    ) {
        self.id = id; self.householdID = householdID; self.revisionID = revisionID; self.name = name
        self.descriptionText = descriptionText; self.rawIngredients = rawIngredients; self.directions = directions
        self.notes = notes; self.nutritionText = nutritionText; self.servingsText = servingsText
        self.prepTimeText = prepTimeText; self.cookTimeText = cookTimeText; self.totalTimeText = totalTimeText
        self.difficultyText = difficultyText; self.rating = min(5, max(0, rating)); self.sourceName = sourceName
        self.sourceURL = sourceURL; self.categoryIDs = categoryIDs; self.photos = photos
        self.createdAt = createdAt; self.updatedAt = updatedAt; self.isDeleted = isDeleted
        self.externalID = externalID; self.originalJSON = originalJSON
    }

    public var ingredientLines: [IngredientLine] { IngredientLine.parse(rawIngredients) }

    /// Stable fingerprint for derived planning metadata. Only content that can
    /// change preparation or cooking effort participates; authored time hints
    /// are included because they are supplied to the analyzer as evidence.
    /// Ratings, categories, photos, and analysis results deliberately do not.
    public var planningAnalysisInputFingerprint: String {
        let fields = [
            name, rawIngredients, directions, servingsText,
            prepTimeText, cookTimeText, totalTimeText
        ]
        let canonical = fields.map { value in
            let bytes = Data(value.utf8)
            return "\(bytes.count):\(value)"
        }.joined(separator: "|")
        return sha256(Data(canonical.utf8))
    }

    public func validated() throws -> Recipe {
        var value = self
        value.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.name.isEmpty else { throw DomainError.validation("A recipe needs a name.") }
        guard value.name.count <= 300 else { throw DomainError.validation("Recipe names are limited to 300 characters.") }
        guard (0...5).contains(value.rating) else { throw DomainError.validation("Rating must be between 0 and 5.") }
        if let url = value.sourceURL, !["http", "https"].contains(url.scheme?.lowercased() ?? "") {
            throw DomainError.validation("Source URL must use HTTP or HTTPS.")
        }
        return value
    }
}

public enum DinnerSuitability: String, Codable, Hashable, Sendable {
    case unknown
    case suitable
    case unsuitable
}

public struct RecipePlanningAnalysis: Codable, Hashable, Sendable, Identifiable {
    public static let currentAnalysisVersion = 2
    public static let maximumMinutes = 1_440

    public var id: EntityID
    public var householdID: EntityID
    public var recipeID: EntityID
    public var analysisRevisionID: EntityID
    public var inputFingerprint: String
    public var analysisVersion: Int
    public var preparationMinutes: Int
    public var cookingMinutes: Int
    public var rationale: String
    public var dinnerSuitability: DinnerSuitability?
    public var dinnerSuitabilityRationale: String?
    public var analyzedAt: Date

    public init(
        householdID: EntityID,
        recipeID: EntityID,
        analysisRevisionID: EntityID = UUID(),
        inputFingerprint: String,
        analysisVersion: Int = currentAnalysisVersion,
        preparationMinutes: Int,
        cookingMinutes: Int,
        rationale: String = "",
        dinnerSuitability: DinnerSuitability? = nil,
        dinnerSuitabilityRationale: String? = nil,
        analyzedAt: Date = .now
    ) {
        self.id = Self.stableID(for: recipeID)
        self.householdID = householdID
        self.recipeID = recipeID
        self.analysisRevisionID = analysisRevisionID
        self.inputFingerprint = inputFingerprint
        self.analysisVersion = analysisVersion
        self.preparationMinutes = preparationMinutes
        self.cookingMinutes = cookingMinutes
        self.rationale = rationale
        self.dinnerSuitability = dinnerSuitability
        self.dinnerSuitabilityRationale = dinnerSuitabilityRationale
        self.analyzedAt = analyzedAt
    }

    public var totalMinutes: Int { preparationMinutes + cookingMinutes }

    public func isFresh(
        for recipe: Recipe,
        analysisVersion: Int = currentAnalysisVersion
    ) -> Bool {
        householdID == recipe.householdID && recipeID == recipe.id
            && self.analysisVersion == analysisVersion
            && inputFingerprint == recipe.planningAnalysisInputFingerprint
    }

    public func validated(for recipe: Recipe? = nil) throws -> RecipePlanningAnalysis {
        var value = self
        value.id = Self.stableID(for: recipeID)
        value.rationale = rationale.trimmingCharacters(in: .whitespacesAndNewlines)
        value.dinnerSuitabilityRationale = dinnerSuitabilityRationale?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard analysisVersion > 0, analysisVersion <= 1_000 else {
            throw DomainError.validation("Planning-analysis version is invalid.")
        }
        guard Self.isStrictSHA256(inputFingerprint) else {
            throw DomainError.validation("Planning-analysis fingerprint is invalid.")
        }
        guard preparationMinutes >= 0, cookingMinutes >= 0,
              preparationMinutes <= Self.maximumMinutes,
              cookingMinutes <= Self.maximumMinutes,
              totalMinutes > 0, totalMinutes <= Self.maximumMinutes else {
            throw DomainError.validation("Planning-analysis time must be between 1 minute and 24 hours.")
        }
        guard value.rationale.count <= 500 else {
            throw DomainError.validation("Planning-analysis rationale is limited to 500 characters.")
        }
        guard (value.dinnerSuitabilityRationale?.count ?? 0) <= 500 else {
            throw DomainError.validation("Dinner-suitability rationale is limited to 500 characters.")
        }
        if let recipe {
            guard householdID == recipe.householdID, recipeID == recipe.id else {
                throw DomainError.accessDenied
            }
        }
        return value
    }

    public static func stableID(for recipeID: EntityID) -> EntityID {
        let digest = sha256(Data(("recipe-planning-analysis:" + recipeID.uuidString.lowercased()).utf8))
        let value = String(digest.prefix(32))
        let formatted = "\(value.prefix(8))-\(value.dropFirst(8).prefix(4))-\(value.dropFirst(12).prefix(4))-\(value.dropFirst(16).prefix(4))-\(value.dropFirst(20).prefix(12))"
        return EntityID(uuidString: formatted)!
    }

    private static func isStrictSHA256(_ value: String) -> Bool {
        value.utf8.count == 64 && value.utf8.allSatisfy {
            (48...57).contains($0) || (97...102).contains($0)
        }
    }
}

public struct IngredientLine: Codable, Hashable, Sendable, Identifiable {
    public var id: Int { index }
    public var index: Int
    public var rawText: String
    public var isHeading: Bool

    public static func parse(_ text: String) -> [IngredientLine] {
        text.components(separatedBy: .newlines).enumerated().compactMap { index, raw in
            let value = raw.trimmingCharacters(in: .whitespaces)
            guard !value.isEmpty else { return nil }
            return IngredientLine(index: index, rawText: value, isHeading: value.hasSuffix(":"))
        }
    }
}

public struct RecipeCategory: Codable, Hashable, Sendable, Identifiable {
    public var id: EntityID
    public var householdID: EntityID
    public var revisionID: EntityID
    public var name: String
    public var parentID: EntityID?
    public var sortPosition: Int64
    public var createdAt: Date
    public var updatedAt: Date
    public var isDeleted: Bool

    public init(id: EntityID = UUID(), householdID: EntityID, revisionID: EntityID = UUID(), name: String,
                parentID: EntityID? = nil, sortPosition: Int64 = 0, createdAt: Date = .now,
                updatedAt: Date = .now, isDeleted: Bool = false) {
        self.id = id; self.householdID = householdID; self.revisionID = revisionID; self.name = name
        self.parentID = parentID; self.sortPosition = sortPosition; self.createdAt = createdAt
        self.updatedAt = updatedAt; self.isDeleted = isDeleted
    }

    func hasSameContent(as other: RecipeCategory) -> Bool {
        name == other.name && parentID == other.parentID &&
            sortPosition == other.sortPosition && isDeleted == other.isDeleted
    }
}

public enum Aisle: String, Codable, CaseIterable, Hashable, Sendable {
    case produce = "Obst & Gemüse", bakery = "Backwaren", dairy = "Milchprodukte"
    case meatFish = "Fleisch & Fisch", chilled = "Kühlung", frozen = "Tiefkühl"
    case pantry = "Vorrat", beverages = "Getränke", drugstore = "Drogerie"
    case household = "Haushalt", other = "Verschiedenes"

    /// User-facing names are intentionally separate from the raw values because
    /// raw values are part of existing backups and synced records.
    public var displayName: String {
        switch self {
        case .chilled: "Kühlregal"
        case .household: "Haushaltswaren"
        default: rawValue
        }
    }

    /// Stable initial walking order. Persisted user order is normalized against
    /// this list so aisles introduced by a later app version are appended in a
    /// deterministic position instead of disappearing.
    public static var defaultOrder: [Aisle] { allCases }

    public static func normalizedOrder(_ order: [Aisle]) -> [Aisle] {
        var seen = Set<Aisle>()
        let known = order.filter { seen.insert($0).inserted }
        return known + defaultOrder.filter { seen.insert($0).inserted }
    }

    public var defaultColor: AisleColor {
        switch self {
        case .produce: .leaf
        case .bakery: .clay
        case .dairy: .blue
        case .meatFish: .coral
        case .chilled: .teal
        case .frozen: .ice
        case .pantry: .plum
        case .beverages: .ochre
        case .drugstore: .violet
        case .household: .slate
        case .other: .taupe
        }
    }
}

/// A curated categorical color with deliberate light- and dark-mode values in
/// the app theme. Persisting the semantic choice instead of a platform color
/// keeps shared aisle settings portable and accessible across appearances.
public enum AisleColor: String, Codable, CaseIterable, Hashable, Sendable {
    case leaf, clay, blue, coral, teal, ice, plum, ochre, violet, slate, taupe
}

public struct AisleCustomization: Codable, Hashable, Sendable {
    public var customName: String?
    public var color: AisleColor

    public init(customName: String? = nil, color: AisleColor) {
        let trimmed = customName?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.customName = trimmed?.isEmpty == false ? trimmed : nil
        self.color = color
    }
}

public struct ShoppingListSettings: Codable, Hashable, Sendable {
    public var aisleOrder: [Aisle]
    public var aisleCustomizations: [Aisle: AisleCustomization]

    public init(
        aisleOrder: [Aisle] = Aisle.defaultOrder,
        aisleCustomizations: [Aisle: AisleCustomization] = [:]
    ) {
        self.aisleOrder = Aisle.normalizedOrder(aisleOrder)
        self.aisleCustomizations = aisleCustomizations
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(aisleOrder, forKey: .aisleOrder)
        // Codable represents enum-keyed dictionaries as alternating keys and values.
        // Keep that wire shape while making immutable sync records byte-identical on retry.
        var customizations = container.nestedUnkeyedContainer(forKey: .aisleCustomizations)
        for (aisle, value) in aisleCustomizations.sorted(by: { $0.key.rawValue < $1.key.rawValue }) {
            try customizations.encode(aisle)
            try customizations.encode(value)
        }
    }

    public func validated() throws -> ShoppingListSettings {
        var normalizedCustomizations: [Aisle: AisleCustomization] = [:]
        for (aisle, customization) in aisleCustomizations {
            let normalized = AisleCustomization(
                customName: customization.customName,
                color: customization.color
            )
            if let name = normalized.customName, name.count > 80 {
                throw DomainError.validation("Shopping category names must contain at most 80 characters.")
            }
            normalizedCustomizations[aisle] = normalized
        }
        return ShoppingListSettings(
            aisleOrder: aisleOrder,
            aisleCustomizations: normalizedCustomizations
        )
    }
}

public struct ShoppingItem: Codable, Hashable, Sendable, Identifiable {
    public var id: EntityID
    public var householdID: EntityID
    public var listID: EntityID
    public var batchID: EntityID
    public var recipeID: EntityID?
    public var recipeNameSnapshot: String?
    public var rawText: String
    public var displayText: String
    public var sourceLineIndex: Int?
    public var multiplier: Decimal
    public var aisle: Aisle
    public var purchased: Bool
    public var createdAt: Date
    public var updatedAt: Date
    public var isDeleted: Bool

    public init(id: EntityID = UUID(), householdID: EntityID, listID: EntityID, batchID: EntityID = UUID(),
                recipeID: EntityID? = nil, recipeNameSnapshot: String? = nil, rawText: String,
                displayText: String? = nil, sourceLineIndex: Int? = nil, multiplier: Decimal = 1,
                aisle: Aisle = .other, purchased: Bool = false, createdAt: Date = .now,
                updatedAt: Date = .now, isDeleted: Bool = false) {
        self.id = id; self.householdID = householdID; self.listID = listID; self.batchID = batchID
        self.recipeID = recipeID; self.recipeNameSnapshot = recipeNameSnapshot; self.rawText = rawText
        self.displayText = displayText ?? rawText; self.sourceLineIndex = sourceLineIndex; self.multiplier = multiplier
        self.aisle = aisle; self.purchased = purchased; self.createdAt = createdAt
        self.updatedAt = updatedAt; self.isDeleted = isDeleted
    }
}

public struct Household: Codable, Hashable, Sendable, Identifiable {
    public var id: EntityID
    public var name: String
    public var defaultListID: EntityID
    public var createdAt: Date
    public init(id: EntityID = UUID(), name: String, defaultListID: EntityID = UUID(), createdAt: Date = .now) {
        self.id = id; self.name = name; self.defaultListID = defaultListID; self.createdAt = createdAt
    }
}

public struct HouseholdMember: Codable, Hashable, Sendable, Identifiable {
    public var id: EntityID
    public var householdID: EntityID
    public var cloudIdentity: String
    public var name: String
    public var updatedAt: Date
    public var isDeleted: Bool

    public init(householdID: EntityID, cloudIdentity: String, name: String,
                updatedAt: Date = .now, isDeleted: Bool = false) {
        self.id = Self.stableID(for: cloudIdentity)
        self.householdID = householdID
        self.cloudIdentity = cloudIdentity
        self.name = name
        self.updatedAt = updatedAt
        self.isDeleted = isDeleted
    }

    public static func stableID(for cloudIdentity: String) -> EntityID {
        let digest = sha256(Data(("household-member:" + cloudIdentity).utf8))
        let value = String(digest.prefix(32))
        let formatted = "\(value.prefix(8))-\(value.dropFirst(8).prefix(4))-\(value.dropFirst(12).prefix(4))-\(value.dropFirst(16).prefix(4))-\(value.dropFirst(20).prefix(12))"
        return EntityID(uuidString: formatted)!
    }
}

public enum MealSlot: String, Codable, CaseIterable, Sendable {
    case breakfast = "Frühstück"
    case lunch = "Mittagessen"
    case dinner = "Abendessen"
    case snack = "Snack"
}

/// Calendar date independent of time zone and daylight-saving transitions.
public struct LocalDate: Codable, Hashable, Comparable, Sendable, CustomStringConvertible {
    public var year: Int
    public var month: Int
    public var day: Int
    public init(year: Int, month: Int, day: Int) throws {
        var components = DateComponents(); components.calendar = Calendar(identifier: .iso8601)
        components.timeZone = TimeZone(secondsFromGMT: 0); components.year = year; components.month = month; components.day = day
        guard let date = components.date,
              components.calendar?.dateComponents([.year, .month, .day], from: date) == DateComponents(calendar: nil, timeZone: nil, year: year, month: month, day: day)
        else { throw DomainError.validation("Invalid calendar date.") }
        self.year = year; self.month = month; self.day = day
    }
    public init(_ date: Date, calendar: Calendar = .current) {
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        year = components.year!; month = components.month!; day = components.day!
    }
    public var description: String { String(format: "%04d-%02d-%02d", year, month, day) }
    /// A stable bridge for APIs such as `DatePicker` that require an instant.
    /// Noon avoids midnight DST gaps and preserves the civil day in `calendar`.
    public func date(in calendar: Calendar) -> Date {
        return calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
    }
    public var date: Date { date(in: .current) }
    public static func < (lhs: LocalDate, rhs: LocalDate) -> Bool { (lhs.year, lhs.month, lhs.day) < (rhs.year, rhs.month, rhs.day) }
}

public struct MealEntry: Codable, Hashable, Sendable, Identifiable {
    public var id: EntityID
    public var householdID: EntityID
    public var revisionID: EntityID
    public var date: LocalDate
    public var slot: MealSlot
    public var position: Int64
    public var recipeID: EntityID?
    public var recipeTitleSnapshot: String
    public var multiplier: Decimal
    public var notes: String
    public var createdAt: Date
    public var updatedAt: Date
    public var isDeleted: Bool
    public init(id: EntityID = UUID(), householdID: EntityID, revisionID: EntityID = UUID(), date: LocalDate,
                slot: MealSlot = .dinner, position: Int64 = 0, recipeID: EntityID? = nil,
                recipeTitleSnapshot: String, multiplier: Decimal = 1, notes: String = "",
                createdAt: Date = .now, updatedAt: Date = .now, isDeleted: Bool = false) {
        self.id = id; self.householdID = householdID; self.revisionID = revisionID; self.date = date
        self.slot = slot; self.position = position; self.recipeID = recipeID
        self.recipeTitleSnapshot = recipeTitleSnapshot; self.multiplier = multiplier; self.notes = notes
        self.createdAt = createdAt; self.updatedAt = updatedAt; self.isDeleted = isDeleted
    }
}

extension MealEntry {
    /// Order used by the weekly planner across all meal slots.
    public static func precedesInDay(_ lhs: Self, _ rhs: Self) -> Bool {
        if lhs.position != rhs.position { return lhs.position < rhs.position }
        if lhs.slot != rhs.slot {
            return MealSlot.allCases.firstIndex(of: lhs.slot)! < MealSlot.allCases.firstIndex(of: rhs.slot)!
        }
        return lhs.id.uuidString < rhs.id.uuidString
    }

    func appended(to day: [MealEntry]) throws -> Self {
        let last = day.lazy.filter { $0.id != self.id }.map(\.position).max() ?? -1_024
        guard last < Int64.max else { throw DomainError.conflict }
        var result = self
        result.position = min(last, Int64.max - 1_024) + 1_024
        return result
    }

    static func reordered(_ order: [MealEntry], current: [MealEntry]) throws -> [MealEntry] {
        let byID = Dictionary(uniqueKeysWithValues: current.map { ($0.id, $0) })
        guard Set(order.map(\.id)).count == order.count, order.count == current.count else {
            throw DomainError.conflict
        }
        return try order.enumerated().compactMap { index, expected in
            guard var meal = byID[expected.id], meal.revisionID == expected.revisionID else {
                throw DomainError.conflict
            }
            let position = Int64(index) * 1_024
            guard meal.position != position else { return nil }
            meal.position = position
            return meal
        }
    }
}

/// A shopping editor changes only the fields the user actually touched.
public struct ShoppingItemEdit: Sendable {
    public let original: ShoppingItem
    private let text: String?
    private let aisle: Aisle?
    private let purchased: Bool?

    public init(_ original: ShoppingItem, text: String? = nil, aisle: Aisle? = nil, purchased: Bool? = nil) {
        self.original = original
        self.text = text == original.displayText ? nil : text
        self.aisle = aisle == original.aisle ? nil : aisle
        self.purchased = purchased == original.purchased ? nil : purchased
    }

    func applying(to current: ShoppingItem?) throws -> ShoppingItem? {
        guard var item = current, !item.isDeleted, item.householdID == original.householdID else {
            throw DomainError.notFound
        }
        if let text, text != item.displayText {
            guard item.displayText == original.displayText else { throw DomainError.conflict }
            item.rawText = text
            item.displayText = text
            item.multiplier = 1
        }
        if let aisle, aisle != item.aisle {
            guard item.aisle == original.aisle else { throw DomainError.conflict }
            item.aisle = aisle
        }
        if let purchased { item.purchased = purchased }
        return item == current ? nil : item
    }
}

public struct MealPlanCommitItem: Sendable, Hashable {
    public var meal: MealEntry
    public var expectedRecipeRevision: EntityID

    public init(meal: MealEntry, expectedRecipeRevision: EntityID) {
        self.meal = meal
        self.expectedRecipeRevision = expectedRecipeRevision
    }
}

public struct RecipeRevision: Codable, Hashable, Sendable, Identifiable {
    public var id: EntityID { recipe.revisionID }
    public var recipe: Recipe
    public var recordedAt: Date
    public var source: String
    public init(recipe: Recipe, recordedAt: Date = .now, source: String) {
        self.recipe = recipe; self.recordedAt = recordedAt; self.source = source
    }
}

public struct PortableHousehold: Codable, Sendable {
    public var formatVersion: Int
    public var exportedAt: Date
    public var household: Household
    public var recipes: [Recipe]
    public var categories: [RecipeCategory]
    public var shoppingItems: [ShoppingItem]
    public var members: [HouseholdMember]
    public var meals: [MealEntry]
    public var aisleOrder: [Aisle]
    public var aisleCustomizations: [Aisle: AisleCustomization]
    public var measurementDecisions: [String: CupWeightDecision]
    public var assets: [String: Data]
    public init(formatVersion: Int = 1, exportedAt: Date = .now, household: Household,
                recipes: [Recipe], categories: [RecipeCategory], shoppingItems: [ShoppingItem],
                members: [HouseholdMember] = [], meals: [MealEntry],
                aisleOrder: [Aisle] = Aisle.defaultOrder,
                aisleCustomizations: [Aisle: AisleCustomization] = [:],
                measurementDecisions: [String: CupWeightDecision] = [:],
                assets: [String: Data] = [:]) {
        self.formatVersion = formatVersion; self.exportedAt = exportedAt; self.household = household
        self.recipes = recipes; self.categories = categories; self.shoppingItems = shoppingItems
        self.members = members; self.meals = meals
        self.aisleOrder = Aisle.normalizedOrder(aisleOrder)
        self.aisleCustomizations = aisleCustomizations
        self.measurementDecisions = measurementDecisions
        self.assets = assets
    }
}

public struct Mutation: Codable, Hashable, Sendable, Identifiable {
    public enum EntityKind: String, Codable, Sendable { case household, householdMember, recipe, category, shoppingItem, shoppingListSettings, measurementDecision, meal }
    public var id: EntityID
    public var householdID: EntityID
    public var entityKind: EntityKind
    public var entityID: EntityID
    public var fieldGroup: String
    public var payload: Data
    public var logicalCounter: Int64
    public var deviceID: EntityID
    public var createdAt: Date
    public var schemaVersion: Int
}

public enum DomainError: Error, LocalizedError, Equatable, Sendable {
    case validation(String), notFound, conflict, accessDenied, unsupported(String), storage(String)
    case cloudBootstrapUnavailable
    case privateNetworkURL(String)
    public var errorDescription: String? {
        switch self {
        case .validation(let value), .unsupported(let value), .storage(let value): value
        case .privateNetworkURL(let host):
            "Blocked private or non-public network host: \(host). Use a publicly reachable HTTP or HTTPS URL."
        case .notFound: "The requested item no longer exists."
        case .conflict: "This item changed on another device."
        case .accessDenied: "This household is no longer available."
        case .cloudBootstrapUnavailable: "No synchronized collection is available in this CloudKit environment."
        }
    }
}

public enum RecipeSort: String, CaseIterable, Sendable { case name = "Name", newest = "Neueste", rating = "Bewertung" }

public struct RecipeQuery: Sendable, Equatable {
    public var text = ""
    public var categoryIDs: Set<EntityID> = []
    public var ratedOnly = false
    public var sort: RecipeSort = .name
    public init() {}
}

public struct IngredientSelection: Sendable, Hashable {
    public var line: IngredientLine
    public var selected: Bool
    public init(line: IngredientLine, selected: Bool = true) { self.line = line; self.selected = selected }
}

/// Device-local cooking scale per recipe. The scale is presentation state, not
/// shared data: it must survive the detail view being rebuilt and the app being
/// relaunched while someone cooks, but it expires so an old cooking session does
/// not silently scale the recipe days later. It is never synchronized or exported.
public struct RecipeCookingScaleMemory: Codable, Equatable, Sendable {
    public static let lifetime: TimeInterval = 12 * 60 * 60
    public static let range: ClosedRange<Double> = 0.25...20

    private struct Entry: Codable, Equatable, Sendable {
        var multiplier: Double
        var updatedAt: Date
    }

    private var entries: [EntityID: Entry]

    public init() { entries = [:] }

    public func multiplier(for recipeID: EntityID, now: Date = .now) -> Double {
        guard let entry = entries[recipeID], Self.isLive(entry, now: now) else { return 1 }
        return Self.normalized(entry.multiplier)
    }

    public mutating func setMultiplier(_ value: Double, for recipeID: EntityID, now: Date = .now) {
        entries = entries.filter { Self.isLive($0.value, now: now) }
        let multiplier = Self.normalized(value)
        if abs(multiplier - 1) < 0.000_1 { entries.removeValue(forKey: recipeID) }
        else { entries[recipeID] = Entry(multiplier: multiplier, updatedAt: now) }
    }

    public mutating func setPlannedMultiplier(_ value: Decimal, for recipeID: EntityID, now: Date = .now) {
        setMultiplier(NSDecimalNumber(decimal: value).doubleValue, for: recipeID, now: now)
    }

    private static func isLive(_ entry: Entry, now: Date) -> Bool {
        let age = now.timeIntervalSince(entry.updatedAt)
        // A clock moved backwards must not keep a scale alive indefinitely.
        return age >= -60 && age < lifetime
    }

    private static func normalized(_ value: Double) -> Double {
        guard value.isFinite else { return 1 }
        return min(max(value, range.lowerBound), range.upperBound)
    }
}

/// Pure state machine for the cooking screen's idle-timer request. Keeping the
/// policy outside UIKit makes backgrounding and dismissal behavior testable.
public struct CookingKeepAwakeLifecycle: Equatable, Sendable {
    public private(set) var isVisible = false
    public private(set) var isSceneActive = false
    public private(set) var preferenceEnabled = true

    public init() {}

    public var idleTimerDisabled: Bool {
        isVisible && isSceneActive && preferenceEnabled
    }

    public mutating func appear(preferenceEnabled: Bool, sceneIsActive: Bool) {
        isVisible = true
        self.preferenceEnabled = preferenceEnabled
        isSceneActive = sceneIsActive
    }

    public mutating func setPreference(_ enabled: Bool) {
        preferenceEnabled = enabled
    }

    public mutating func setSceneActive(_ active: Bool) {
        isSceneActive = active
    }

    public mutating func disappear() {
        isVisible = false
    }
}

/// Revision-scoped keys keep cooking progress for an edited recipe from being
/// mistaken for progress on its previous content revision.
public enum CookingProgressStorageKey {
    public static func step(recipeID: EntityID, revisionID: EntityID) -> String {
        "cooking.step.\(recipeID).\(revisionID)"
    }

    public static func ingredients(recipeID: EntityID, revisionID: EntityID) -> String {
        "cooking.ingredients.\(recipeID).\(revisionID)"
    }
}
