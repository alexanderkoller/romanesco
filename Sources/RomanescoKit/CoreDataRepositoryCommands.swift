import CoreData
import Foundation

extension CoreDataRecipeRepository {

    public func resetForHouseholdReplacement() async throws {
        try change(CoreDataCollectionStorage.sections) { store in
            store = .empty(deviceID: store.deviceID)
            store.recordsLegacyMutations = false
        }
    }

    public func currentHousehold() async throws -> Household? {
        try read([.household]) { store in store.household }
    }

    public func createHousehold(name: String) async throws -> Household {
        try change([.household, .settings]) { store in try store.createHousehold(name: name) }
    }

    public func fetchHouseholdMembers() async throws -> [HouseholdMember] {
        try read([.member]) { store in store.members.values.filter { !$0.isDeleted }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending } }
    }

    public func saveHouseholdMember(_ member: HouseholdMember) async throws -> HouseholdMember {
        try change([.household, .member], key: member.id) { store in try store.saveHouseholdMember(member) }
    }

    public func recipe(id: EntityID) async throws -> Recipe? {
        try read([.recipe], key: id) { store in store.recipes[id].flatMap { $0.isDeleted ? nil : $0 } }
    }

    public func saveRecipe(_ recipe: Recipe, expectedRevision: EntityID?) async throws -> Recipe {
        try change([.household, .recipe, .revisions], key: recipe.id) { store in try store.saveRecipe(recipe, expectedRevision: expectedRevision) }
    }

    public func fetchRecipePlanningAnalyses() async throws -> [RecipePlanningAnalysis] {
        try read([.analysis]) { store in store.recipePlanningAnalyses.values.sorted { $0.recipeID.uuidString < $1.recipeID.uuidString } }
    }

    public func saveRecipePlanningAnalysis(_ analysis: RecipePlanningAnalysis, expectedRevision: EntityID?) async throws -> RecipePlanningAnalysis {
        try change([.household, .recipe, .analysis], key: analysis.recipeID) { store in try store.saveRecipePlanningAnalysis(analysis, expectedRevision: expectedRevision) }
    }

    public func deleteRecipe(id: EntityID) async throws {
        try change([.recipe, .revisions], key: id) { store in try store.deleteRecipe(id: id) }
    }

    public func fetchDeletedRecipes() async throws -> [Recipe] {
        try storage.transaction {
            try recipeProjection(NSPredicate(format: "v_isDeleted == YES")).sorted { $0.updatedAt > $1.updatedAt }
        }
    }

    public func restoreRecipe(id: EntityID) async throws -> Recipe {
        try change([.recipe, .revisions], key: id) { store in try store.restoreRecipe(id: id) }
    }

    public func recipeRevisions(id: EntityID) async throws -> [RecipeRevision] {
        try read([.revisions], key: id) { store in store.recipeRevisions[id, default: []] }
    }

    public func fetchConflictingRecipes() async throws -> [Recipe] {
        try storage.transaction {
            let conflicts = try storage.load([.local]).conflictingRecipeIDs
            guard !conflicts.isEmpty else { return [] }
            return try recipeProjection(NSPredicate(format: "v_isDeleted == NO AND stableID IN %@", conflicts.map(\.uuidString)))
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
    }

    public func clearRecipeConflict(id: EntityID) async throws {
        try change([.local]) { store in _ = store.conflictingRecipeIDs.remove(id) }
    }

    public func fetchCategories() async throws -> [RecipeCategory] {
        try read([.category]) { store in store.categories.values.filter { !$0.isDeleted }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending } }
    }

    public func saveCategory(_ category: RecipeCategory) async throws -> RecipeCategory {
        try change([.household, .category], key: category.id) { store in try store.saveCategory(category) }
    }

    public func deleteCategory(id: EntityID) async throws {
        try change([.recipe, .revisions, .category]) { store in try store.deleteCategory(id: id) }
    }

    public func fetchShoppingItems() async throws -> [ShoppingItem] {
        try read([.household, .shopping]) { store in
            guard let listID = store.household?.defaultListID else { return [] }
            return store.shoppingItems.values
                .filter { $0.listID == listID && !$0.isDeleted }
                .sorted { $0.createdAt == $1.createdAt ? $0.id.uuidString < $1.id.uuidString : $0.createdAt < $1.createdAt }
        }
    }

    public func fetchShoppingListSettings() async throws -> ShoppingListSettings {
        try read([.settings]) { store in store.shoppingListSettings }
    }

    public func saveShoppingListSettings(_ settings: ShoppingListSettings) async throws -> ShoppingListSettings {
        try change([.household, .settings]) { store in try store.saveShoppingListSettings(settings) }
    }

    public func fetchAisleOrder() async throws -> [Aisle] {
        try read([.settings]) { store in store.aisleOrder }
    }

    public func saveAisleOrder(_ order: [Aisle]) async throws -> [Aisle] {
        try change([.household, .settings]) { store in try store.saveAisleOrder(order) }
    }

    public func fetchMeasurementDecisions() async throws -> [String: CupWeightDecision] {
        try read([.decision]) { store in store.measurementDecisions }
    }

    public func saveMeasurementDecision(_ decision: CupWeightDecision) async throws -> CupWeightDecision {
        try change([.household, .decision]) { store in try store.saveMeasurementDecision(decision) }
    }

    public func deleteMeasurementDecision(identity: String) async throws {
        try change([.household, .decision]) { store in try store.deleteMeasurementDecision(identity: identity) }
    }

    public func addManualShoppingItem(_ text: String) async throws -> ShoppingItem {
        try change([.household, .shopping]) { store in try store.addManualItem(text) }
    }

    public func addIngredients(recipe: Recipe, selections: [IngredientSelection], multiplier: Decimal, batchID: EntityID) async throws -> [ShoppingItem] {
        try change([.household, .shopping, .local]) { store in
            store.batchIDs.formUnion(store.shoppingItems.values.map(\.batchID))
            return try store.addIngredients(recipe: recipe, selections: selections, multiplier: multiplier, batchID: batchID)
        }
    }

    public func saveShoppingItem(_ item: ShoppingItem) async throws -> ShoppingItem {
        try change([.household, .shopping], key: item.id) { store in try store.saveShoppingItem(item) }
    }

    public func saveShoppingItems(_ items: [ShoppingItem]) async throws -> [ShoppingItem] {
        try change([.household, .shopping]) { store in
            try store.saveShoppingItems(items)
        }
    }

    public func editShoppingItems(_ edits: [ShoppingItemEdit]) async throws {
        try change([.household, .shopping]) { store in
            for edit in edits {
                if let item = try edit.applying(to: store.shoppingItems[edit.original.id]) {
                    _ = try store.saveShoppingItem(item)
                }
            }
        }
    }

    public func deleteShoppingItem(id: EntityID) async throws {
        try change([.shopping], key: id) { store in try store.deleteShoppingItem(id: id) }
    }

    public func clearPurchased(itemIDs: Set<EntityID>) async throws {
        try change([.shopping]) { store in try store.clearPurchased(ids: itemIDs) }
    }

    public func fetchMeals(from: LocalDate, through: LocalDate) async throws -> [MealEntry] {
        try read([.meal]) { store in store.filteredMeals(from: from, through: through) }
    }

    public func saveMeal(_ meal: MealEntry, expectedRevision: EntityID?) async throws -> MealEntry {
        try change([.household, .meal], key: meal.id) { store in try store.saveMeal(meal, expectedRevision: expectedRevision) }
    }

    public func saveMealPlan(_ items: [MealPlanCommitItem]) async throws -> [MealEntry] {
        try change([.household, .meal, .recipe]) { store in
            try store.saveMealPlan(items)
        }
    }

    public func appendMeal(_ meal: MealEntry, expectedRevision: EntityID?) async throws -> MealEntry {
        try change([.household, .meal]) { store in
            let day = store.filteredMeals(from: meal.date, through: meal.date)
            if let expectedRevision {
                guard let current = store.meals[meal.id], !current.isDeleted, current.revisionID == expectedRevision else {
                    throw DomainError.conflict
                }
            } else if store.meals[meal.id] != nil { throw DomainError.conflict }
            return try store.saveMeal(meal.appended(to: day), expectedRevision: expectedRevision)
        }
    }

    public func reorderMeals(_ order: [MealEntry]) async throws {
        try change([.household, .meal]) { store in
            guard let date = order.first?.date else { return }
            let changed = try MealEntry.reordered(order, current: store.filteredMeals(from: date, through: date))
            for meal in changed { _ = try store.saveMeal(meal, expectedRevision: meal.revisionID) }
        }
    }

    public func deleteMeal(id: EntityID) async throws {
        try change([.meal], key: id) { store in try store.deleteMeal(id: id) }
    }

    public func exportHousehold() async throws -> PortableHousehold {
        try read([.household, .member, .recipe, .category, .shopping, .meal, .settings, .decision]) { store in try store.portableExport() }
    }

    public func restoreHousehold(_ portable: PortableHousehold) async throws {
        try change(CoreDataCollectionStorage.sections) { store in try store.restorePortable(portable) }
    }

    public func importLibrary(recipes: [Recipe], categories: [RecipeCategory], runID: EntityID) async throws -> ImportCommitResult {
        try change([.household, .recipe, .category, .local, .revisions]) { store in
            try store.importLibrary(recipes: recipes, categories: categories, runID: runID)
        }
    }

    public func pendingMutations() async throws -> [Mutation] {
        try storage.transaction { try storage.load([.local], includingLegacy: true).outbox }
    }

    public func acknowledgeMutations(_ ids: Set<EntityID>) async throws {
        try storage.transaction {
            let old = try storage.load([.local], includingLegacy: true)
            var state = old
            state.outbox.removeAll { ids.contains($0.id) }
            try storage.persist(state, from: old, sections: [.local])
        }
    }

    public func applyRemoteMutations(_ mutations: [Mutation]) async throws {
        try change(CoreDataCollectionStorage.sections) { store in try store.applyRemote(mutations) }
    }

}

extension CoreDataRecipeRepository {
    public func fetchRecipes(query: RecipeQuery) async throws -> [Recipe] {
        try storage.transaction {
            let entity = CollectionEntity.recipe
            let request = NSFetchRequest<NSDictionary>(entityName: entity.rawValue)
            request.resultType = .dictionaryResultType
            request.predicate = NSPredicate(format: "v_isDeleted == NO")
            if query.ratedOnly { request.predicate = NSPredicate(format: "v_isDeleted == NO AND v_rating > 0") }
            let needle = normalizedRecipeSearchText(query.text)
            if !needle.isEmpty {
                request.propertiesToFetch = ["stableID", "v_name"]
                let matching = try storage.context.fetch(request).compactMap { row -> String? in
                    guard let title = row["v_name"] as? String, normalizedRecipeSearchText(title).contains(needle) else { return nil }
                    return row["stableID"] as? String
                }
                if matching.isEmpty { return [] }
                request.predicate = NSPredicate(format: "stableID IN %@", matching)
            }
            let matches = try recipeProjection(request.predicate)
            var state = StoreState.empty()
            for recipe in matches { state.recipes[recipe.id] = recipe }
            return state.filteredRecipes(query)
        }
    }

    private func recipeProjection(_ predicate: NSPredicate?) throws -> [Recipe] {
        let entity = CollectionEntity.recipe
        let request = NSFetchRequest<NSDictionary>(entityName: entity.rawValue)
        request.resultType = .dictionaryResultType
        request.predicate = predicate
        request.propertiesToFetch = storage.coordinator.managedObjectModel.entitiesByName[entity.rawValue]!
            .attributesByName.keys.filter { $0 != "v_originalJSON" }
        return try storage.context.fetch(request).map { projection in
            try ManagedFields.read(Recipe.self, entity: entity) { projection[$0] }
        }
    }

    public func fetchPhotoHashes(householdID: EntityID) async throws -> Set<String> {
        try storage.transaction {
            let request = NSFetchRequest<NSDictionary>(entityName: CollectionEntity.recipe.rawValue)
            request.resultType = .dictionaryResultType
            request.propertiesToFetch = ["v_photos"]
            request.predicate = NSPredicate(format: "v_householdID == %@", householdID.uuidString)
            var hashes = Set<String>()
            for row in try storage.context.fetch(request) {
                guard let data = row["v_photos"] as? Data else { throw DomainError.storage("Missing photo references.") }
                let wrapped = try PropertyListDecoder().decode([[PhotoReference]].self, from: data)
                guard wrapped.count == 1 else { throw DomainError.storage("Invalid photo references.") }
                hashes.formUnion(wrapped[0].map(\.assetHash))
            }
            return hashes
        }
    }

    public func importRecipes(_ recipes: [Recipe], runID: EntityID) async throws -> ImportCommitResult {
        try await importLibrary(recipes: recipes, categories: [], runID: runID)
    }

    public func bootstrapMutations() async throws -> [Mutation] {
        try read(CoreDataCollectionStorage.sections) {
            try StoreState.bootstrapMutations(from: $0.portableExport(), versions: $0.winningVersions)
        }
    }
}
