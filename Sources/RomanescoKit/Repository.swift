import Foundation

func normalizedRecipeSearchText(_ value: String) -> String {
    value.folding(
        options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
        locale: Locale(identifier: "en_US_POSIX")
    )
    .lowercased()
    .replacingOccurrences(of: "ß", with: "ss")
}

func recipeSearchGrams(_ value: String) -> [String] {
    let characters = Array(value)
    var grams = Set(characters.map(String.init))
    guard characters.count > 1 else { return grams.sorted() }
    for index in 0..<(characters.count - 1) {
        grams.insert(String(characters[index...index + 1]))
    }
    return grams.sorted()
}

public protocol RecipeRepository: Sendable {
    /// Removes the current household and all household-scoped data while
    /// preserving this installation's device identity.
    func resetForHouseholdReplacement() async throws
    func currentHousehold() async throws -> Household?
    func createHousehold(name: String) async throws -> Household
    func fetchHouseholdMembers() async throws -> [HouseholdMember]
    func saveHouseholdMember(_ member: HouseholdMember) async throws -> HouseholdMember
    func fetchRecipes(query: RecipeQuery) async throws -> [Recipe]
    func recipe(id: EntityID) async throws -> Recipe?
    func saveRecipe(_ recipe: Recipe, expectedRevision: EntityID?) async throws -> Recipe
    func fetchRecipePlanningAnalyses() async throws -> [RecipePlanningAnalysis]
    func saveRecipePlanningAnalysis(_ analysis: RecipePlanningAnalysis, expectedRevision: EntityID?) async throws -> RecipePlanningAnalysis
    func deleteRecipe(id: EntityID) async throws
    func fetchDeletedRecipes() async throws -> [Recipe]
    func restoreRecipe(id: EntityID) async throws -> Recipe
    func recipeRevisions(id: EntityID) async throws -> [RecipeRevision]
    func fetchConflictingRecipes() async throws -> [Recipe]
    func clearRecipeConflict(id: EntityID) async throws
    func fetchCategories() async throws -> [RecipeCategory]
    func saveCategory(_ category: RecipeCategory) async throws -> RecipeCategory
    func deleteCategory(id: EntityID) async throws
    func fetchShoppingItems() async throws -> [ShoppingItem]
    func fetchShoppingListSettings() async throws -> ShoppingListSettings
    func saveShoppingListSettings(_ settings: ShoppingListSettings) async throws -> ShoppingListSettings
    func fetchAisleOrder() async throws -> [Aisle]
    func saveAisleOrder(_ order: [Aisle]) async throws -> [Aisle]
    func fetchMeasurementDecisions() async throws -> [String: CupWeightDecision]
    func saveMeasurementDecision(_ decision: CupWeightDecision) async throws -> CupWeightDecision
    func deleteMeasurementDecision(identity: String) async throws
    func addManualShoppingItem(_ text: String) async throws -> ShoppingItem
    func addIngredients(recipe: Recipe, selections: [IngredientSelection], multiplier: Decimal, batchID: EntityID) async throws -> [ShoppingItem]
    func saveShoppingItem(_ item: ShoppingItem) async throws -> ShoppingItem
    func saveShoppingItems(_ items: [ShoppingItem]) async throws -> [ShoppingItem]
    func deleteShoppingItem(id: EntityID) async throws
    func clearPurchased(itemIDs: Set<EntityID>) async throws
    func fetchMeals(from: LocalDate, through: LocalDate) async throws -> [MealEntry]
    func saveMeal(_ meal: MealEntry, expectedRevision: EntityID?) async throws -> MealEntry
    func saveMealPlan(_ items: [MealPlanCommitItem]) async throws -> [MealEntry]
    func deleteMeal(id: EntityID) async throws
    func exportHousehold() async throws -> PortableHousehold
    func restoreHousehold(_ portable: PortableHousehold) async throws
    func importRecipes(_ recipes: [Recipe], runID: EntityID) async throws -> ImportCommitResult
    func importLibrary(recipes: [Recipe], categories: [RecipeCategory], runID: EntityID) async throws -> ImportCommitResult
    func pendingMutations() async throws -> [Mutation]
    func acknowledgeMutations(_ ids: Set<EntityID>) async throws
    func applyRemoteMutations(_ mutations: [Mutation]) async throws
}

public struct ImportCommitResult: Sendable, Equatable {
    public var created: Int
    public var updated: Int
    public var skipped: Int
    public init(created: Int = 0, updated: Int = 0, skipped: Int = 0) {
        self.created = created; self.updated = updated; self.skipped = skipped
    }
}

public struct LocalRepositoryRecovery: Sendable {
    public let repository: LocalRepository
    public let backupURL: URL?
    public init(repository: LocalRepository, backupURL: URL?) {
        self.repository = repository; self.backupURL = backupURL
    }
}

public actor InMemoryRepository: RecipeRepository {
    private var store: StoreState
    public init(seed: StoreState = .empty()) { self.store = seed }

    public func resetForHouseholdReplacement() async throws {
        store = .empty(deviceID: store.deviceID)
    }
    public func currentHousehold() async throws -> Household? { store.household }
    public func createHousehold(name: String) async throws -> Household { try store.createHousehold(name: name) }
    public func fetchHouseholdMembers() async throws -> [HouseholdMember] { store.members.values.filter { !$0.isDeleted }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending } }
    public func saveHouseholdMember(_ member: HouseholdMember) async throws -> HouseholdMember { try store.saveHouseholdMember(member) }
    public func fetchRecipes(query: RecipeQuery) async throws -> [Recipe] { store.filteredRecipes(query) }
    public func recipe(id: EntityID) async throws -> Recipe? { store.recipes[id].flatMap { $0.isDeleted ? nil : $0 } }
    public func saveRecipe(_ recipe: Recipe, expectedRevision: EntityID?) async throws -> Recipe { try store.saveRecipe(recipe, expectedRevision: expectedRevision) }
    public func fetchRecipePlanningAnalyses() async throws -> [RecipePlanningAnalysis] {
        store.recipePlanningAnalyses.values.sorted { $0.recipeID.uuidString < $1.recipeID.uuidString }
    }
    public func saveRecipePlanningAnalysis(_ analysis: RecipePlanningAnalysis, expectedRevision: EntityID?) async throws -> RecipePlanningAnalysis {
        try store.saveRecipePlanningAnalysis(analysis, expectedRevision: expectedRevision)
    }
    public func deleteRecipe(id: EntityID) async throws { try store.deleteRecipe(id: id) }
    public func fetchDeletedRecipes() async throws -> [Recipe] { store.recipes.values.filter(\.isDeleted).sorted { $0.updatedAt > $1.updatedAt } }
    public func restoreRecipe(id: EntityID) async throws -> Recipe { try store.restoreRecipe(id: id) }
    public func recipeRevisions(id: EntityID) async throws -> [RecipeRevision] { store.recipeRevisions[id, default: []] }
    public func fetchConflictingRecipes() async throws -> [Recipe] { store.conflictingRecipeIDs.compactMap { store.recipes[$0] }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending } }
    public func clearRecipeConflict(id: EntityID) async throws { store.conflictingRecipeIDs.remove(id) }
    public func fetchCategories() async throws -> [RecipeCategory] { store.categories.values.filter { !$0.isDeleted }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending } }
    public func saveCategory(_ category: RecipeCategory) async throws -> RecipeCategory { try store.saveCategory(category) }
    public func deleteCategory(id: EntityID) async throws { try store.deleteCategory(id: id) }
    public func fetchShoppingItems() async throws -> [ShoppingItem] {
        guard let listID = store.household?.defaultListID else { return [] }
        return store.shoppingItems.values
            .filter { $0.listID == listID && !$0.isDeleted }
            .sorted { $0.createdAt == $1.createdAt ? $0.id.uuidString < $1.id.uuidString : $0.createdAt < $1.createdAt }
    }
    public func fetchShoppingListSettings() async throws -> ShoppingListSettings { store.shoppingListSettings }
    public func saveShoppingListSettings(_ settings: ShoppingListSettings) async throws -> ShoppingListSettings {
        try store.saveShoppingListSettings(settings)
    }
    public func fetchAisleOrder() async throws -> [Aisle] { store.aisleOrder }
    public func saveAisleOrder(_ order: [Aisle]) async throws -> [Aisle] { try store.saveAisleOrder(order) }
    public func fetchMeasurementDecisions() async throws -> [String: CupWeightDecision] { store.measurementDecisions }
    public func saveMeasurementDecision(_ decision: CupWeightDecision) async throws -> CupWeightDecision { try store.saveMeasurementDecision(decision) }
    public func deleteMeasurementDecision(identity: String) async throws { try store.deleteMeasurementDecision(identity: identity) }
    public func addManualShoppingItem(_ text: String) async throws -> ShoppingItem { try store.addManualItem(text) }
    public func addIngredients(recipe: Recipe, selections: [IngredientSelection], multiplier: Decimal, batchID: EntityID) async throws -> [ShoppingItem] { try store.addIngredients(recipe: recipe, selections: selections, multiplier: multiplier, batchID: batchID) }
    public func saveShoppingItem(_ item: ShoppingItem) async throws -> ShoppingItem { try store.saveShoppingItem(item) }
    public func saveShoppingItems(_ items: [ShoppingItem]) async throws -> [ShoppingItem] {
        var candidate = store
        let saved = try candidate.saveShoppingItems(items)
        store = candidate
        return saved
    }
    public func deleteShoppingItem(id: EntityID) async throws { try store.deleteShoppingItem(id: id) }
    public func clearPurchased(itemIDs: Set<EntityID>) async throws {
        var candidate = store
        try candidate.clearPurchased(ids: itemIDs)
        store = candidate
    }
    public func fetchMeals(from: LocalDate, through: LocalDate) async throws -> [MealEntry] { store.filteredMeals(from: from, through: through) }
    public func saveMeal(_ meal: MealEntry, expectedRevision: EntityID?) async throws -> MealEntry { try store.saveMeal(meal, expectedRevision: expectedRevision) }
    public func saveMealPlan(_ items: [MealPlanCommitItem]) async throws -> [MealEntry] {
        var candidate = store
        let saved = try candidate.saveMealPlan(items)
        store = candidate
        return saved
    }
    public func deleteMeal(id: EntityID) async throws { try store.deleteMeal(id: id) }
    public func exportHousehold() async throws -> PortableHousehold { try store.portableExport() }
    public func restoreHousehold(_ portable: PortableHousehold) async throws {
        var candidate = store
        try candidate.restorePortable(portable)
        store = candidate
    }
    public func importRecipes(_ recipes: [Recipe], runID: EntityID) async throws -> ImportCommitResult {
        try await importLibrary(recipes: recipes, categories: [], runID: runID)
    }
    public func importLibrary(recipes: [Recipe], categories: [RecipeCategory], runID: EntityID) async throws -> ImportCommitResult {
        var candidate = store
        let result = try candidate.importLibrary(recipes: recipes, categories: categories, runID: runID)
        store = candidate
        return result
    }
    public func pendingMutations() async throws -> [Mutation] { store.outbox }
    public func acknowledgeMutations(_ ids: Set<EntityID>) async throws { store.outbox.removeAll { ids.contains($0.id) } }
    public func applyRemoteMutations(_ mutations: [Mutation]) async throws {
        var candidate = store
        try candidate.applyRemote(mutations)
        store = candidate
    }
}

public actor LocalRepository: RecipeRepository {
    private let storage: SQLiteRepositoryStorage

    public init(fileURL: URL) throws {
        storage = try SQLiteRepositoryStorage(databaseURL: fileURL)
    }

    public static func applicationRepository(storeIdentifier: String? = nil, reset: Bool = false) throws -> LocalRepository {
        let root = try ApplicationStorageDirectory.applicationSupportRoot()
        let directory: URL
        if let storeIdentifier {
            let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
            let sanitized = String(storeIdentifier.unicodeScalars.map { allowed.contains($0) ? Character(String($0)) : "-" })
            guard !sanitized.isEmpty, sanitized.count <= 100 else {
                throw DomainError.validation("Invalid UI test store identifier.")
            }
            directory = root.appendingPathComponent("UITests", isDirectory: true)
                .appendingPathComponent(sanitized, isDirectory: true)
        } else {
            directory = root
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let databaseURL = directory.appendingPathComponent("store-v2.sqlite")
        if reset {
            try SQLiteRepositoryStorage.removeDatabaseBundle(at: databaseURL)
        }
        try removeLegacyApplicationStore(in: directory)
        return try LocalRepository(fileURL: databaseURL)
    }

    /// Opens the application store, preserving an unreadable snapshot before
    /// replacing it with a fresh durable store. The caller must tell the user
    /// about `backupURL`; recovery is never a silent reset.
    public static func recoverApplicationRepository() throws -> LocalRepositoryRecovery {
        let root = try ApplicationStorageDirectory.applicationSupportRoot()
        let databaseURL = root.appendingPathComponent("store-v2.sqlite")
        try removeLegacyApplicationStore(in: root)
        do {
            return LocalRepositoryRecovery(
                repository: try LocalRepository(fileURL: databaseURL),
                backupURL: nil
            )
        } catch {
            guard FileManager.default.fileExists(atPath: databaseURL.path) else { throw error }
            let backupURL = try preserveCorruptStore(at: databaseURL)
            return LocalRepositoryRecovery(
                repository: try LocalRepository(fileURL: databaseURL),
                backupURL: backupURL
            )
        }
    }

    private static func removeLegacyApplicationStore(in directory: URL) throws {
        let manager = FileManager.default
        for url in [
            directory.appendingPathComponent("store-v1.json"),
            directory.appendingPathComponent("store-v1-originals", isDirectory: true)
        ] where manager.fileExists(atPath: url.path) {
            try manager.removeItem(at: url)
        }
    }

    /// Recovery variant for explicitly located stores (including tests and
    /// document-based integrations). A corrupt original is moved, never deleted.
    public static func recover(fileURL: URL) throws -> LocalRepositoryRecovery {
        do { return LocalRepositoryRecovery(repository: try LocalRepository(fileURL: fileURL), backupURL: nil) }
        catch {
            guard FileManager.default.fileExists(atPath: fileURL.path) else { throw error }
            let backupURL = try preserveCorruptStore(at: fileURL)
            do {
                return LocalRepositoryRecovery(repository: try LocalRepository(fileURL: fileURL), backupURL: backupURL)
            } catch {
                // Preserve the corrupt snapshot even when creating the fresh
                // durable store fails; the recovery artifact remains available.
                throw error
            }
        }
    }

    private static func preserveCorruptStore(at source: URL) throws -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let backupURL = source.deletingLastPathComponent().appendingPathComponent(
            "\(source.lastPathComponent)-corrupt-\(formatter.string(from: .now))-\(UUID().uuidString.prefix(8))"
        )
        try FileManager.default.moveItem(at: source, to: backupURL)
        for suffix in ["-wal", "-shm"] {
            let sidecar = URL(fileURLWithPath: source.path + suffix)
            if FileManager.default.fileExists(atPath: sidecar.path) {
                try FileManager.default.moveItem(
                    at: sidecar,
                    to: URL(fileURLWithPath: backupURL.path + suffix)
                )
            }
        }
        return backupURL
    }

    public func resetForHouseholdReplacement() async throws { try storage.resetForHouseholdReplacement() }
    public func currentHousehold() async throws -> Household? { try storage.currentHousehold() }
    public func createHousehold(name: String) async throws -> Household { try storage.createHousehold(name: name) }
    public func fetchHouseholdMembers() async throws -> [HouseholdMember] { try storage.fetchHouseholdMembers() }
    public func saveHouseholdMember(_ member: HouseholdMember) async throws -> HouseholdMember { try storage.saveHouseholdMember(member) }
    public func fetchRecipes(query: RecipeQuery) async throws -> [Recipe] { try storage.fetchRecipes(query: query) }
    public func recipe(id: EntityID) async throws -> Recipe? { try storage.recipe(id: id) }
    public func saveRecipe(_ recipe: Recipe, expectedRevision: EntityID?) async throws -> Recipe {
        try storage.saveRecipe(recipe, expectedRevision: expectedRevision)
    }
    public func fetchRecipePlanningAnalyses() async throws -> [RecipePlanningAnalysis] {
        try storage.fetchRecipePlanningAnalyses()
    }
    public func saveRecipePlanningAnalysis(_ analysis: RecipePlanningAnalysis, expectedRevision: EntityID?) async throws -> RecipePlanningAnalysis {
        try storage.saveRecipePlanningAnalysis(analysis, expectedRevision: expectedRevision)
    }
    public func deleteRecipe(id: EntityID) async throws { try storage.deleteRecipe(id: id) }
    public func fetchDeletedRecipes() async throws -> [Recipe] { try storage.fetchDeletedRecipes() }
    public func restoreRecipe(id: EntityID) async throws -> Recipe { try storage.restoreRecipe(id: id) }
    public func recipeRevisions(id: EntityID) async throws -> [RecipeRevision] { try storage.recipeRevisions(id: id) }
    public func fetchConflictingRecipes() async throws -> [Recipe] { try storage.fetchConflictingRecipes() }
    public func clearRecipeConflict(id: EntityID) async throws { try storage.clearRecipeConflict(id: id) }
    public func fetchCategories() async throws -> [RecipeCategory] { try storage.fetchCategories() }
    public func saveCategory(_ category: RecipeCategory) async throws -> RecipeCategory { try storage.saveCategory(category) }
    public func deleteCategory(id: EntityID) async throws { try storage.deleteCategory(id: id) }
    public func fetchShoppingItems() async throws -> [ShoppingItem] { try storage.fetchShoppingItems() }
    public func fetchShoppingListSettings() async throws -> ShoppingListSettings {
        try storage.fetchShoppingListSettings()
    }
    public func saveShoppingListSettings(_ settings: ShoppingListSettings) async throws -> ShoppingListSettings {
        try storage.saveShoppingListSettings(settings)
    }
    public func fetchAisleOrder() async throws -> [Aisle] { try storage.fetchAisleOrder() }
    public func saveAisleOrder(_ order: [Aisle]) async throws -> [Aisle] { try storage.saveAisleOrder(order) }
    public func fetchMeasurementDecisions() async throws -> [String: CupWeightDecision] {
        try storage.fetchMeasurementDecisions()
    }
    public func saveMeasurementDecision(_ decision: CupWeightDecision) async throws -> CupWeightDecision {
        try storage.saveMeasurementDecision(decision)
    }
    public func deleteMeasurementDecision(identity: String) async throws {
        try storage.deleteMeasurementDecision(identity: identity)
    }
    public func addManualShoppingItem(_ text: String) async throws -> ShoppingItem {
        try storage.addManualShoppingItem(text)
    }
    public func addIngredients(recipe: Recipe, selections: [IngredientSelection], multiplier: Decimal, batchID: EntityID) async throws -> [ShoppingItem] {
        try storage.addIngredients(recipe: recipe, selections: selections, multiplier: multiplier, batchID: batchID)
    }
    public func saveShoppingItem(_ item: ShoppingItem) async throws -> ShoppingItem {
        try storage.saveShoppingItem(item)
    }
    public func saveShoppingItems(_ items: [ShoppingItem]) async throws -> [ShoppingItem] {
        try storage.saveShoppingItems(items)
    }
    public func deleteShoppingItem(id: EntityID) async throws { try storage.deleteShoppingItem(id: id) }
    public func clearPurchased(itemIDs: Set<EntityID>) async throws { try storage.clearPurchased(itemIDs: itemIDs) }
    public func fetchMeals(from: LocalDate, through: LocalDate) async throws -> [MealEntry] {
        try storage.fetchMeals(from: from, through: through)
    }
    public func saveMeal(_ meal: MealEntry, expectedRevision: EntityID?) async throws -> MealEntry {
        try storage.saveMeal(meal, expectedRevision: expectedRevision)
    }
    public func saveMealPlan(_ items: [MealPlanCommitItem]) async throws -> [MealEntry] {
        try storage.saveMealPlan(items)
    }
    public func deleteMeal(id: EntityID) async throws { try storage.deleteMeal(id: id) }
    public func exportHousehold() async throws -> PortableHousehold { try storage.exportHousehold() }
    public func restoreHousehold(_ portable: PortableHousehold) async throws { try storage.restoreHousehold(portable) }
    public func importRecipes(_ recipes: [Recipe], runID: EntityID) async throws -> ImportCommitResult {
        try await importLibrary(recipes: recipes, categories: [], runID: runID)
    }
    public func importLibrary(recipes: [Recipe], categories: [RecipeCategory], runID: EntityID) async throws -> ImportCommitResult {
        try storage.importLibrary(recipes: recipes, categories: categories, runID: runID)
    }
    public func pendingMutations() async throws -> [Mutation] { try storage.pendingMutations() }
    public func acknowledgeMutations(_ ids: Set<EntityID>) async throws { try storage.acknowledgeMutations(ids) }
    public func applyRemoteMutations(_ mutations: [Mutation]) async throws { try storage.applyRemoteMutations(mutations) }

    func sqliteIntegrityCheck() throws -> Bool { try storage.integrityCheck() }
    func sqliteCheckpoint() throws { try storage.checkpoint() }
    func closeSQLiteForTesting() { storage.closeForTesting() }
    func sqliteMealQueryPlan() throws -> [String] { try storage.mealQueryPlan() }
    func sqliteSearchQueryPlan(for text: String) throws -> [String] { try storage.searchQueryPlan(for: text) }
    func sqliteShoppingQueryPlan() throws -> [String] { try storage.shoppingQueryPlan() }
    func exerciseSQLiteRollbackForTesting(_ recipe: Recipe) throws {
        try storage.exerciseRollbackForTesting(recipe)
    }
}

public struct StoreState: Codable, Sendable {
    public static let currentSchemaVersion = 1
    public var schemaVersion: Int
    public var deviceID: EntityID
    public var logicalCounter: Int64
    public var household: Household?
    public var members: [EntityID: HouseholdMember]
    public var recipes: [EntityID: Recipe]
    public var recipePlanningAnalyses: [EntityID: RecipePlanningAnalysis]
    public var categories: [EntityID: RecipeCategory]
    public var shoppingItems: [EntityID: ShoppingItem]
    public var aisleOrder: [Aisle]
    public var aisleCustomizations: [Aisle: AisleCustomization]
    public var measurementDecisions: [String: CupWeightDecision]
    public var meals: [EntityID: MealEntry]
    public var recipeRevisions: [EntityID: [RecipeRevision]]
    public var conflictingRecipeIDs: Set<EntityID>
    public var batchIDs: Set<EntityID>
    public var importRunIDs: Set<EntityID>
    public var outbox: [Mutation]
    public var appliedMutationIDs: Set<EntityID>
    public var winningVersions: [String: MutationVersion]

    public init(schemaVersion: Int, deviceID: EntityID, logicalCounter: Int64, household: Household?,
                members: [EntityID: HouseholdMember] = [:],
                recipes: [EntityID: Recipe], categories: [EntityID: RecipeCategory],
                recipePlanningAnalyses: [EntityID: RecipePlanningAnalysis] = [:],
                shoppingItems: [EntityID: ShoppingItem], meals: [EntityID: MealEntry] = [:],
                aisleOrder: [Aisle] = Aisle.defaultOrder,
                aisleCustomizations: [Aisle: AisleCustomization] = [:],
                measurementDecisions: [String: CupWeightDecision] = [:],
                recipeRevisions: [EntityID: [RecipeRevision]] = [:], conflictingRecipeIDs: Set<EntityID> = [],
                batchIDs: Set<EntityID>, importRunIDs: Set<EntityID>, outbox: [Mutation],
                appliedMutationIDs: Set<EntityID>, winningVersions: [String: MutationVersion]) {
        self.schemaVersion = schemaVersion; self.deviceID = deviceID; self.logicalCounter = logicalCounter
        self.household = household; self.members = members; self.recipes = recipes
        self.recipePlanningAnalyses = recipePlanningAnalyses; self.categories = categories
        self.shoppingItems = shoppingItems; self.aisleOrder = Aisle.normalizedOrder(aisleOrder)
        self.aisleCustomizations = aisleCustomizations
        self.measurementDecisions = measurementDecisions
        self.meals = meals; self.recipeRevisions = recipeRevisions
        self.conflictingRecipeIDs = conflictingRecipeIDs; self.batchIDs = batchIDs; self.importRunIDs = importRunIDs
        self.outbox = outbox; self.appliedMutationIDs = appliedMutationIDs; self.winningVersions = winningVersions
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, deviceID, logicalCounter, household, members, recipes, recipePlanningAnalyses, categories, shoppingItems, aisleOrder, aisleCustomizations, measurementDecisions, meals
        case recipeRevisions, conflictingRecipeIDs, batchIDs, importRunIDs, outbox, appliedMutationIDs, winningVersions
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try values.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        guard schemaVersion <= Self.currentSchemaVersion else {
            throw DecodingError.dataCorruptedError(forKey: .schemaVersion, in: values,
                                                   debugDescription: "Store schema \(schemaVersion) is newer than supported schema \(Self.currentSchemaVersion).")
        }
        deviceID = try values.decode(EntityID.self, forKey: .deviceID)
        logicalCounter = try values.decodeIfPresent(Int64.self, forKey: .logicalCounter) ?? 0
        household = try values.decodeIfPresent(Household.self, forKey: .household)
        members = try values.decodeIfPresent([EntityID: HouseholdMember].self, forKey: .members) ?? [:]
        recipes = try values.decodeIfPresent([EntityID: Recipe].self, forKey: .recipes) ?? [:]
        recipePlanningAnalyses = try values.decodeIfPresent([EntityID: RecipePlanningAnalysis].self, forKey: .recipePlanningAnalyses) ?? [:]
        categories = try values.decodeIfPresent([EntityID: RecipeCategory].self, forKey: .categories) ?? [:]
        shoppingItems = try values.decodeIfPresent([EntityID: ShoppingItem].self, forKey: .shoppingItems) ?? [:]
        let decodedAisleOrder = try values.decodeIfPresent([Aisle].self, forKey: .aisleOrder) ?? Aisle.defaultOrder
        let decodedAisleCustomizations = try values.decodeIfPresent(
            [Aisle: AisleCustomization].self,
            forKey: .aisleCustomizations
        ) ?? [:]
        let settings = try ShoppingListSettings(
            aisleOrder: decodedAisleOrder,
            aisleCustomizations: decodedAisleCustomizations
        ).validated()
        aisleOrder = settings.aisleOrder
        aisleCustomizations = settings.aisleCustomizations
        measurementDecisions = try values.decodeIfPresent([String: CupWeightDecision].self, forKey: .measurementDecisions) ?? [:]
        meals = try values.decodeIfPresent([EntityID: MealEntry].self, forKey: .meals) ?? [:]
        recipeRevisions = try values.decodeIfPresent([EntityID: [RecipeRevision]].self, forKey: .recipeRevisions) ?? [:]
        conflictingRecipeIDs = try values.decodeIfPresent(Set<EntityID>.self, forKey: .conflictingRecipeIDs) ?? []
        batchIDs = try values.decodeIfPresent(Set<EntityID>.self, forKey: .batchIDs) ?? []
        importRunIDs = try values.decodeIfPresent(Set<EntityID>.self, forKey: .importRunIDs) ?? []
        outbox = try values.decodeIfPresent([Mutation].self, forKey: .outbox) ?? []
        appliedMutationIDs = try values.decodeIfPresent(Set<EntityID>.self, forKey: .appliedMutationIDs) ?? []
        let decodedVersions = try values.decodeIfPresent([String: MutationVersion].self, forKey: .winningVersions) ?? [:]
        // Mutations carry complete entity payloads. Collapse legacy per-field
        // winners so an older content payload cannot resurrect a newer tombstone.
        winningVersions = decodedVersions.reduce(into: [:]) { result, pair in
            let components = pair.key.split(separator: ":", maxSplits: 2)
            let key = components.count >= 2 ? "\(components[0]):\(components[1])" : pair.key
            if result[key].map({ $0 < pair.value }) ?? true { result[key] = pair.value }
        }
    }

    public static func empty(deviceID: EntityID = UUID()) -> StoreState {
        StoreState(schemaVersion: currentSchemaVersion, deviceID: deviceID, logicalCounter: 0, household: nil, recipes: [:], categories: [:], shoppingItems: [:], meals: [:], aisleOrder: Aisle.defaultOrder, aisleCustomizations: [:], recipeRevisions: [:], conflictingRecipeIDs: [], batchIDs: [], importRunIDs: [], outbox: [], appliedMutationIDs: [], winningVersions: [:])
    }

    mutating func createHousehold(name: String) throws -> Household {
        if let household { return household }
        let value = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.count <= 80 else { throw DomainError.validation("Household name must contain 1–80 characters.") }
        let created = Household(name: value)
        household = created
        try enqueue(created, kind: .household, id: created.id, field: "content")
        return created
    }

    mutating func saveHouseholdMember(_ input: HouseholdMember) throws -> HouseholdMember {
        guard household?.id == input.householdID else { throw DomainError.accessDenied }
        let identity = input.cloudIdentity.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = input.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !identity.isEmpty, identity.count <= 512 else {
            throw DomainError.validation("Household member identity is invalid.")
        }
        guard !name.isEmpty, name.count <= 80 else {
            throw DomainError.validation("Household member name must contain 1–80 characters.")
        }
        var value = input
        value.id = HouseholdMember.stableID(for: identity)
        value.cloudIdentity = identity
        value.name = name
        value.updatedAt = .now
        members[value.id] = value
        try enqueue(value, kind: .householdMember, id: value.id, field: value.isDeleted ? "deleted" : "content")
        return value
    }

    mutating func saveRecipe(_ input: Recipe, expectedRevision: EntityID?) throws -> Recipe {
        guard household?.id == input.householdID else { throw DomainError.accessDenied }
        if let current = recipes[input.id], let expectedRevision, current.revisionID != expectedRevision { throw DomainError.conflict }
        var recipe = try input.validated()
        recipe.revisionID = UUID(); recipe.updatedAt = .now
        recipes[recipe.id] = recipe
        recipeRevisions[recipe.id, default: []].append(RecipeRevision(recipe: recipe, source: "local"))
        try enqueue(recipe, kind: .recipe, id: recipe.id, field: "content")
        return recipe
    }

    mutating func saveRecipePlanningAnalysis(
        _ input: RecipePlanningAnalysis,
        expectedRevision: EntityID?
    ) throws -> RecipePlanningAnalysis {
        guard household?.id == input.householdID,
              let recipe = recipes[input.recipeID], !recipe.isDeleted,
              recipe.householdID == input.householdID else {
            throw DomainError.accessDenied
        }
        if let current = recipePlanningAnalyses[input.id], let expectedRevision,
           current.analysisRevisionID != expectedRevision {
            throw DomainError.conflict
        }
        var value = try input.validated(for: recipe)
        value.analysisRevisionID = UUID()
        recipePlanningAnalyses[value.id] = value
        return value
    }

    mutating func deleteRecipe(id: EntityID) throws {
        guard var value = recipes[id] else { throw DomainError.notFound }
        value.isDeleted = true; value.revisionID = UUID(); value.updatedAt = .now
        recipes[id] = value
        recipeRevisions[id, default: []].append(RecipeRevision(recipe: value, source: "local-delete"))
        try enqueue(value, kind: .recipe, id: id, field: "deleted")
    }

    mutating func restoreRecipe(id: EntityID) throws -> Recipe {
        guard var value = recipes[id] else { throw DomainError.notFound }
        value.isDeleted = false; value.revisionID = UUID(); value.updatedAt = .now
        recipes[id] = value; recipeRevisions[id, default: []].append(RecipeRevision(recipe: value, source: "local-restore"))
        try enqueue(value, kind: .recipe, id: id, field: "deleted")
        return value
    }

    mutating func saveCategory(_ input: RecipeCategory) throws -> RecipeCategory {
        guard household?.id == input.householdID else { throw DomainError.accessDenied }
        let name = input.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 80 else { throw DomainError.validation("Category name must contain 1–80 characters.") }
        guard input.parentID != input.id else { throw DomainError.validation("A category cannot contain itself.") }
        if let current = categories[input.id], !current.isDeleted, current.name == name,
           current.parentID == input.parentID, current.sortPosition == input.sortPosition { return current }
        var value = input; value.name = name; value.revisionID = UUID(); value.updatedAt = .now
        categories[value.id] = value
        try enqueue(value, kind: .category, id: value.id, field: "content")
        return value
    }

    mutating func deleteCategory(id: EntityID) throws {
        guard var value = categories[id] else { throw DomainError.notFound }
        value.isDeleted = true; value.revisionID = UUID(); value.updatedAt = .now; categories[id] = value
        for recipeID in Array(recipes.keys) where recipes[recipeID]?.categoryIDs.contains(id) == true {
            guard var recipe = recipes[recipeID] else { continue }
            recipe.categoryIDs.removeAll { $0 == id }
            recipe.revisionID = UUID(); recipe.updatedAt = .now
            recipes[recipeID] = recipe
            recipeRevisions[recipeID, default: []].append(RecipeRevision(recipe: recipe, source: "local-category-delete"))
            try enqueue(recipe, kind: .recipe, id: recipeID, field: "content")
        }
        try enqueue(value, kind: .category, id: id, field: "deleted")
    }

    var shoppingListSettings: ShoppingListSettings {
        ShoppingListSettings(aisleOrder: aisleOrder, aisleCustomizations: aisleCustomizations)
    }

    mutating func saveShoppingListSettings(_ input: ShoppingListSettings) throws -> ShoppingListSettings {
        guard let household else { throw DomainError.notFound }
        let normalized = try Self.validatedShoppingListSettings(input)
        aisleOrder = normalized.aisleOrder
        aisleCustomizations = normalized.aisleCustomizations
        try enqueue(normalized, kind: .shoppingListSettings, id: household.defaultListID, field: "settings")
        return normalized
    }

    mutating func saveAisleOrder(_ input: [Aisle]) throws -> [Aisle] {
        try saveShoppingListSettings(ShoppingListSettings(
            aisleOrder: input,
            aisleCustomizations: aisleCustomizations
        )).aisleOrder
    }

    private static func validatedShoppingListSettings(_ input: ShoppingListSettings) throws -> ShoppingListSettings {
        try input.validated()
    }

    mutating func saveMeasurementDecision(_ input: CupWeightDecision) throws -> CupWeightDecision {
        guard household != nil else { throw DomainError.notFound }
        let identity = input.ingredientIdentity.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !identity.isEmpty else { throw DomainError.validation("Measurement decision needs an ingredient identity.") }
        if input.kind != .keepOriginal {
            if input.conversionKind == .volume {
                guard let milliliters = input.millilitersPerCup, milliliters > 0 else {
                    throw DomainError.validation("Cup volume must be greater than zero.")
                }
            } else {
                guard let grams = input.gramsPerCup, grams > 0 else {
                    throw DomainError.validation("Cup weight must be greater than zero.")
                }
            }
        }
        var value = input
        value.ingredientIdentity = identity
        measurementDecisions[identity] = value
        try enqueue(value, kind: .measurementDecision, id: measurementDecisionID(identity), field: "content")
        return value
    }

    mutating func deleteMeasurementDecision(identity input: String) throws {
        let identity = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !identity.isEmpty else { return }
        measurementDecisions.removeValue(forKey: identity)
        try enqueue(MeasurementDecisionDeletion(ingredientIdentity: identity), kind: .measurementDecision,
                    id: measurementDecisionID(identity), field: "deleted")
    }

    mutating func addManualItem(_ input: String) throws -> ShoppingItem {
        guard let household else { throw DomainError.accessDenied }
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw DomainError.validation("Shopping item cannot be empty.") }
        let value = ShoppingItem(householdID: household.id, listID: household.defaultListID, rawText: text,
                                 aisle: preferredAisle(for: text))
        shoppingItems[value.id] = value
        try enqueue(value, kind: .shoppingItem, id: value.id, field: "content")
        return value
    }

    mutating func addIngredients(recipe: Recipe, selections: [IngredientSelection], multiplier: Decimal, batchID: EntityID) throws -> [ShoppingItem] {
        guard let household, recipe.householdID == household.id else { throw DomainError.accessDenied }
        guard multiplier > 0 else { throw DomainError.validation("Ingredient multiplier must be positive.") }
        if batchIDs.contains(batchID) {
            return shoppingItems.values.filter { $0.batchID == batchID }.sorted { $0.createdAt < $1.createdAt }
        }
        let selected = selections.filter { $0.selected && !$0.line.isHeading }
        guard !selected.isEmpty else { throw DomainError.validation("Select at least one ingredient.") }
        batchIDs.insert(batchID)
        var values: [ShoppingItem] = []
        for selection in selected {
            let item = ShoppingItem(householdID: household.id, listID: household.defaultListID, batchID: batchID,
                                    recipeID: recipe.id, recipeNameSnapshot: recipe.name, rawText: selection.line.rawText,
                                    sourceLineIndex: selection.line.index, multiplier: multiplier,
                                    aisle: preferredAisle(for: selection.line.rawText))
            shoppingItems[item.id] = item; values.append(item)
            try enqueue(item, kind: .shoppingItem, id: item.id, field: "content")
        }
        return values
    }

    mutating func saveShoppingItem(_ input: ShoppingItem) throws -> ShoppingItem {
        guard household?.id == input.householdID else { throw DomainError.accessDenied }
        let text = input.displayText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw DomainError.validation("Shopping item cannot be empty.") }
        var value = input; value.displayText = text; value.updatedAt = .now; shoppingItems[value.id] = value
        try enqueue(value, kind: .shoppingItem, id: value.id, field: "content")
        return value
    }

    mutating func saveShoppingItems(_ inputs: [ShoppingItem]) throws -> [ShoppingItem] {
        var saved: [ShoppingItem] = []
        saved.reserveCapacity(inputs.count)
        for input in inputs { saved.append(try saveShoppingItem(input)) }
        return saved
    }

    mutating func deleteShoppingItem(id: EntityID) throws {
        guard var value = shoppingItems[id] else { throw DomainError.notFound }
        value.isDeleted = true; value.updatedAt = .now; shoppingItems[id] = value
        try enqueue(value, kind: .shoppingItem, id: id, field: "deleted")
    }

    mutating func clearPurchased(ids: Set<EntityID>) throws {
        for id in ids where shoppingItems[id]?.purchased == true { try deleteShoppingItem(id: id) }
    }

    /// Category choices are learned from the newest matching item, including
    /// tombstones. This makes the preference durable, synced and backup-safe
    /// without maintaining a second source of truth.
    private func preferredAisle(for text: String) -> Aisle {
        let identity = ingredientIdentity(text)
        if let remembered = shoppingItems.values
            .filter({ ingredientIdentity($0.displayText) == identity })
            .max(by: { $0.updatedAt < $1.updatedAt })?.aisle {
            return remembered
        }
        let dairyTerms = ["milch", "joghurt", "jogurt", "kase", "kaese", "quark", "sahne", "butter"]
        if dairyTerms.contains(where: { identity.contains($0) }) { return .dairy }
        return .other
    }

    private func ingredientIdentity(_ text: String) -> String {
        IngredientMeasurementParser.parse(text)?.normalizedIngredientIdentity ?? shoppingIdentity(text)
    }

    private func shoppingIdentity(_ text: String) -> String {
        let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
        let withoutAmount = folded.replacingOccurrences(
            of: #"^\s*[\d¼½¾⅓⅔.,/]+\s*(g|kg|ml|l|el|tl|stück|stuck|dose|packung|pkg)?\s*"#,
            with: "", options: .regularExpression
        )
        return withoutAmount.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    mutating func saveMeal(_ input: MealEntry, expectedRevision: EntityID?) throws -> MealEntry {
        guard household?.id == input.householdID else { throw DomainError.accessDenied }
        if let current = meals[input.id], let expectedRevision, current.revisionID != expectedRevision { throw DomainError.conflict }
        let title = input.recipeTitleSnapshot.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { throw DomainError.validation("A meal needs a title.") }
        guard input.multiplier > 0, input.multiplier <= 100 else { throw DomainError.validation("Meal multiplier must be greater than 0 and at most 100.") }
        var value = input; value.recipeTitleSnapshot = title; value.revisionID = UUID(); value.updatedAt = .now
        meals[value.id] = value; try enqueue(value, kind: .meal, id: value.id, field: "content"); return value
    }
    mutating func saveMealPlan(_ items: [MealPlanCommitItem]) throws -> [MealEntry] {
        var proposedSlots = Set<String>()
        for item in items {
            guard let recipeID = item.meal.recipeID,
                  let recipe = recipes[recipeID], !recipe.isDeleted,
                  recipe.revisionID == item.expectedRecipeRevision else {
                throw DomainError.conflict
            }
            let slotKey = "\(item.meal.date.description)|\(item.meal.slot.rawValue)"
            guard proposedSlots.insert(slotKey).inserted,
                  !meals.values.contains(where: {
                      !$0.isDeleted && $0.date == item.meal.date && $0.slot == item.meal.slot
                  }) else {
                throw DomainError.conflict
            }
        }
        return try items.map { try saveMeal($0.meal, expectedRevision: nil) }
    }

    mutating func deleteMeal(id: EntityID) throws {
        guard var value = meals[id] else { throw DomainError.notFound }
        value.isDeleted = true; value.revisionID = UUID(); value.updatedAt = .now; meals[id] = value
        try enqueue(value, kind: .meal, id: id, field: "deleted")
    }

    func filteredMeals(from: LocalDate, through: LocalDate) -> [MealEntry] {
        meals.values.filter { !$0.isDeleted && $0.date >= from && $0.date <= through }
            .sorted { ($0.date, MealSlot.allCases.firstIndex(of: $0.slot)!, $0.position, $0.id.uuidString) < ($1.date, MealSlot.allCases.firstIndex(of: $1.slot)!, $1.position, $1.id.uuidString) }
    }

    func portableExport() throws -> PortableHousehold {
        guard let household else { throw DomainError.notFound }
        return PortableHousehold(household: household, recipes: Array(recipes.values), categories: Array(categories.values),
                                 shoppingItems: Array(shoppingItems.values), members: Array(members.values),
                                 meals: Array(meals.values), aisleOrder: aisleOrder,
                                 aisleCustomizations: aisleCustomizations,
                                 measurementDecisions: measurementDecisions)
    }

    mutating func restorePortable(_ portable: PortableHousehold) throws {
        try PortableHouseholdCodec.validate(portable)
        try restoreValidatedPortable(portable)
    }

    /// Builds a complete mutation snapshot from repository metadata. Photo
    /// bytes are synchronized by `PhotoAssetSynchronizer`, so this path must
    /// validate their content hashes without requiring backup-embedded blobs.
    mutating func restorePortableForSyncSnapshot(_ portable: PortableHousehold) throws {
        try PortableHouseholdCodec.validateState(portable)
        try restoreValidatedPortable(portable)
    }

    private mutating func restoreValidatedPortable(_ portable: PortableHousehold) throws {
        if household == nil {
            try validateUniqueIDs(portable)
            household = portable.household
            members = Dictionary(uniqueKeysWithValues: portable.members.map { ($0.id, $0) })
            recipes = Dictionary(uniqueKeysWithValues: portable.recipes.map { ($0.id, $0) })
            recipePlanningAnalyses = [:]
            categories = Dictionary(uniqueKeysWithValues: portable.categories.map { ($0.id, $0) })
            shoppingItems = Dictionary(uniqueKeysWithValues: portable.shoppingItems.map { ($0.id, $0) })
            let settings = try ShoppingListSettings(
                aisleOrder: portable.aisleOrder,
                aisleCustomizations: portable.aisleCustomizations
            ).validated()
            aisleOrder = settings.aisleOrder
            aisleCustomizations = settings.aisleCustomizations
            measurementDecisions = portable.measurementDecisions
            meals = Dictionary(uniqueKeysWithValues: portable.meals.map { ($0.id, $0) })
            recipeRevisions = Dictionary(uniqueKeysWithValues: portable.recipes.map {
                ($0.id, [RecipeRevision(recipe: $0, recordedAt: portable.exportedAt, source: "backup-restore")])
            })
            conflictingRecipeIDs = []
            batchIDs.formUnion(portable.shoppingItems.map(\.batchID))
            try enqueue(portable.household, kind: .household, id: portable.household.id, field: "content")
            for member in portable.members { try enqueue(member, kind: .householdMember, id: member.id, field: member.isDeleted ? "deleted" : "content") }
            try enqueue(shoppingListSettings, kind: .shoppingListSettings,
                        id: portable.household.defaultListID, field: "settings")
            for decision in portable.measurementDecisions.values { _ = try saveMeasurementDecision(decision) }
            for category in portable.categories { try enqueue(category, kind: .category, id: category.id, field: category.isDeleted ? "deleted" : "content") }
            for recipe in portable.recipes { try enqueue(recipe, kind: .recipe, id: recipe.id, field: recipe.isDeleted ? "deleted" : "content") }
            for item in portable.shoppingItems { try enqueue(item, kind: .shoppingItem, id: item.id, field: item.isDeleted ? "deleted" : "content") }
            for meal in portable.meals { try enqueue(meal, kind: .meal, id: meal.id, field: meal.isDeleted ? "deleted" : "content") }
            return
        }
        guard let target = household else { throw DomainError.storage("Household could not be restored.") }
        for var member in portable.members { member.householdID = target.id; _ = try saveHouseholdMember(member) }
        _ = try saveShoppingListSettings(ShoppingListSettings(
            aisleOrder: portable.aisleOrder,
            aisleCustomizations: portable.aisleCustomizations
        ))
        for decision in portable.measurementDecisions.values { _ = try saveMeasurementDecision(decision) }
        for var category in portable.categories { category.householdID = target.id; _ = try saveCategory(category) }
        for var recipe in portable.recipes { recipe.householdID = target.id; _ = try saveRecipe(recipe, expectedRevision: recipes[recipe.id]?.revisionID) }
        for var item in portable.shoppingItems { item.householdID = target.id; item.listID = target.defaultListID; _ = try saveShoppingItem(item) }
        for var meal in portable.meals { meal.householdID = target.id; _ = try saveMeal(meal, expectedRevision: meals[meal.id]?.revisionID) }
    }

    private func validateUniqueIDs(_ portable: PortableHousehold) throws {
        func hasDuplicates<T>(_ values: [T], id: (T) -> EntityID) -> Bool { Set(values.map(id)).count != values.count }
        guard !hasDuplicates(portable.members, id: \HouseholdMember.id),
              !hasDuplicates(portable.recipes, id: \Recipe.id),
              !hasDuplicates(portable.categories, id: \RecipeCategory.id),
              !hasDuplicates(portable.shoppingItems, id: \ShoppingItem.id),
              !hasDuplicates(portable.meals, id: \MealEntry.id)
        else { throw DomainError.validation("Backup contains duplicate entity identifiers.") }
    }

    mutating func importRecipes(_ values: [Recipe], runID: EntityID) throws -> ImportCommitResult {
        try importLibrary(recipes: values, categories: [], runID: runID)
    }

    mutating func importLibrary(
        recipes values: [Recipe],
        categories importedCategories: [RecipeCategory],
        runID: EntityID
    ) throws -> ImportCommitResult {
        guard !importRunIDs.contains(runID) else { return ImportCommitResult(skipped: values.count) }
        importRunIDs.insert(runID)
        for category in importedCategories { _ = try saveCategory(category) }
        var result = ImportCommitResult()
        for var recipe in values {
            let normalizedExternalID = recipe.externalID?.trimmingCharacters(in: .whitespacesAndNewlines)
            recipe.externalID = normalizedExternalID?.isEmpty == false ? normalizedExternalID : nil
            if let externalID = recipe.externalID,
               let current = recipes.values.first(where: { $0.externalID == externalID && !$0.isDeleted }) {
                if current.originalJSON == recipe.originalJSON { result.skipped += 1; continue }
                recipe.id = current.id; recipe.householdID = current.householdID
                _ = try saveRecipe(recipe, expectedRevision: current.revisionID); result.updated += 1
            } else {
                _ = try saveRecipe(recipe, expectedRevision: nil); result.created += 1
            }
        }
        return result
    }

    func filteredRecipes(_ query: RecipeQuery) -> [Recipe] {
        let needle = normalizedRecipeSearchText(query.text)
        let values = recipes.values.filter { recipe in
            guard !recipe.isDeleted else { return false }
            let haystack = normalizedRecipeSearchText(recipe.name)
            return (needle.isEmpty || haystack.contains(needle))
                && (query.categoryIDs.isEmpty || !query.categoryIDs.isDisjoint(with: recipe.categoryIDs))
                && (!query.ratedOnly || recipe.rating > 0)
        }
        return values.sorted {
            switch query.sort {
            case .name: $0.name.localizedStandardCompare($1.name) == .orderedAscending
            case .newest: $0.createdAt > $1.createdAt
            case .rating: $0.rating == $1.rating ? $0.name.localizedStandardCompare($1.name) == .orderedAscending : $0.rating > $1.rating
            }
        }
    }

    private mutating func enqueue<T: Encodable>(_ value: T, kind: Mutation.EntityKind, id: EntityID, field: String) throws {
        guard let household else { return }
        logicalCounter += 1
        let mutation = Mutation(id: UUID(), householdID: household.id, entityKind: kind, entityID: id,
                                fieldGroup: field, payload: try JSONEncoder.storage.encode(value), logicalCounter: logicalCounter,
                                deviceID: deviceID, createdAt: .now, schemaVersion: 1)
        outbox.append(mutation)
        appliedMutationIDs.insert(mutation.id)
        winningVersions[versionKey(kind: kind, id: id, field: field)] = MutationVersion(mutation)
    }

    /// Paprika archives can embed multi-megabyte base64 photos in originalJSON.
    /// That archival source stays in the local/portable recipe, while CloudKit
    /// mutations carry the normalized recipe and transfer photos as CKAssets.
    private mutating func enqueue(_ value: Recipe, kind: Mutation.EntityKind, id: EntityID, field: String) throws {
        var synchronized = value
        synchronized.originalJSON = nil
        guard let household else { return }
        logicalCounter += 1
        let mutation = Mutation(id: UUID(), householdID: household.id, entityKind: kind, entityID: id,
                                fieldGroup: field, payload: try JSONEncoder.storage.encode(synchronized),
                                logicalCounter: logicalCounter, deviceID: deviceID, createdAt: .now, schemaVersion: 1)
        outbox.append(mutation)
        appliedMutationIDs.insert(mutation.id)
        winningVersions[versionKey(kind: kind, id: id, field: field)] = MutationVersion(mutation)
    }

    mutating func applyRemote(_ mutations: [Mutation]) throws {
        for mutation in mutations.sorted(by: { MutationVersion($0) < MutationVersion($1) }) {
            guard !appliedMutationIDs.contains(mutation.id) else { continue }
            if let household, household.id != mutation.householdID { continue }
            if household == nil, mutation.entityKind != .household { continue }
            logicalCounter = max(logicalCounter, mutation.logicalCounter)
            let key = versionKey(kind: mutation.entityKind, id: mutation.entityID, field: mutation.fieldGroup)
            guard winningVersions[key].map({ $0 < MutationVersion(mutation) }) ?? true else {
                appliedMutationIDs.insert(mutation.id); continue
            }
            switch mutation.entityKind {
            case .household:
                household = try decodeRemoteEntity(Household.self, from: mutation, householdID: \.id)
            case .householdMember:
                let value = try decodeRemoteEntity(HouseholdMember.self, from: mutation, householdID: \.householdID)
                members[value.id] = value
            case .recipe:
                var value = try decodeRemoteEntity(Recipe.self, from: mutation, householdID: \.householdID)
                // Recipe mutations intentionally omit the potentially large
                // Paprika source document. Keep the receiver's archival copy
                // available immediately; otherwise an export between this
                // mutation and the next process restart loses provenance even
                // though the sidecar still exists on disk.
                if value.originalJSON == nil {
                    value.originalJSON = recipes[value.id]?.originalJSON
                }
                let hasPendingLocalEdit = outbox.contains {
                    $0.entityKind == .recipe && $0.entityID == value.id && $0.deviceID == deviceID
                }
                if hasPendingLocalEdit, !conflictingRecipeIDs.contains(value.id),
                   let current = recipes[value.id], current.revisionID != value.revisionID {
                    recipeRevisions[value.id, default: []].append(RecipeRevision(recipe: current, source: "local-before-remote"))
                    conflictingRecipeIDs.insert(value.id)
                }
                recipes[value.id] = value; recipeRevisions[value.id, default: []].append(RecipeRevision(recipe: value, source: "remote"))
            case .category:
                let value = try decodeRemoteEntity(RecipeCategory.self, from: mutation, householdID: \.householdID)
                categories[value.id] = value
            case .shoppingItem:
                let value = try decodeRemoteEntity(ShoppingItem.self, from: mutation, householdID: \.householdID)
                shoppingItems[value.id] = value
            case .shoppingBatch: break
            case .shoppingListSettings:
                if mutation.fieldGroup == "aisleOrder" {
                    aisleOrder = Aisle.normalizedOrder(
                        try JSONDecoder.storage.decode([Aisle].self, from: mutation.payload)
                    )
                } else {
                    let settings = try Self.validatedShoppingListSettings(
                        JSONDecoder.storage.decode(ShoppingListSettings.self, from: mutation.payload)
                    )
                    aisleOrder = settings.aisleOrder
                    aisleCustomizations = settings.aisleCustomizations
                }
            case .measurementDecision:
                if mutation.fieldGroup == "deleted" {
                    let value = try JSONDecoder.storage.decode(MeasurementDecisionDeletion.self, from: mutation.payload)
                    measurementDecisions.removeValue(forKey: value.ingredientIdentity)
                } else {
                    let value = try JSONDecoder.storage.decode(CupWeightDecision.self, from: mutation.payload)
                    measurementDecisions[value.ingredientIdentity] = value
                }
            case .meal:
                let value = try decodeRemoteEntity(MealEntry.self, from: mutation, householdID: \.householdID)
                meals[value.id] = value
            }
            winningVersions[key] = MutationVersion(mutation); appliedMutationIDs.insert(mutation.id)
        }
    }

    private func versionKey(kind: Mutation.EntityKind, id: EntityID, field: String) -> String {
        _ = field
        return "\(kind.rawValue):\(id.uuidString)"
    }
}

func decodeRemoteEntity<Value: Decodable & Identifiable>(
    _ type: Value.Type,
    from mutation: Mutation,
    householdID: KeyPath<Value, EntityID>
) throws -> Value where Value.ID == EntityID {
    let value = try JSONDecoder.storage.decode(type, from: mutation.payload)
    guard value.id == mutation.entityID else {
        throw DomainError.storage("A sync mutation payload does not match its entity identifier.")
    }
    guard value[keyPath: householdID] == mutation.householdID else {
        throw DomainError.storage("A sync mutation payload belongs to another household.")
    }
    return value
}

private struct MeasurementDecisionDeletion: Codable {
    let ingredientIdentity: String
}

private func measurementDecisionID(_ identity: String) -> EntityID {
    let hex = String(sha256(Data("measurement-decision:\(identity)".utf8)).prefix(32))
    let parts = [8, 4, 4, 4, 12]
    var offset = hex.startIndex
    let components = parts.map { count -> String in
        let end = hex.index(offset, offsetBy: count)
        defer { offset = end }
        return String(hex[offset..<end])
    }
    return EntityID(uuidString: components.joined(separator: "-"))!
}

public struct MutationVersion: Codable, Comparable, Sendable {
    public var counter: Int64
    public var deviceID: EntityID
    public var mutationID: EntityID
    public init(counter: Int64, deviceID: EntityID, mutationID: EntityID) {
        self.counter = counter
        self.deviceID = deviceID
        self.mutationID = mutationID
    }
    public init(_ mutation: Mutation) { counter = mutation.logicalCounter; deviceID = mutation.deviceID; mutationID = mutation.id }
    public static func < (lhs: MutationVersion, rhs: MutationVersion) -> Bool {
        if lhs.counter != rhs.counter { return lhs.counter < rhs.counter }
        if lhs.deviceID.uuidString != rhs.deviceID.uuidString { return lhs.deviceID.uuidString < rhs.deviceID.uuidString }
        return lhs.mutationID.uuidString < rhs.mutationID.uuidString
    }
}

extension JSONEncoder {
    static var storage: JSONEncoder { let value = JSONEncoder(); value.dateEncodingStrategy = .iso8601; value.outputFormatting = [.sortedKeys]; return value }
}
extension JSONDecoder {
    static var storage: JSONDecoder { let value = JSONDecoder(); value.dateDecodingStrategy = .iso8601; return value }
}
