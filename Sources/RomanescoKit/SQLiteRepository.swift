import Foundation

/// Indexed durable storage. The public `LocalRepository` actor owns an instance
/// of this class, so the connection never escapes that actor's isolation.
final class SQLiteRepositoryStorage {
    private let database: SQLiteDatabase

    init(databaseURL: URL) throws {
        try FileManager.default.createDirectory(
            at: databaseURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        database = try SQLiteDatabase(url: databaseURL)
        try SQLiteSchema.prepare(in: database)
        try ensureMetadata()
        Self.applyFileProtection(to: databaseURL)
        Self.applyFileProtection(to: URL(fileURLWithPath: databaseURL.path + "-wal"))
        Self.applyFileProtection(to: URL(fileURLWithPath: databaseURL.path + "-shm"))
    }

    deinit { database.close() }

    static func removeDatabaseBundle(at url: URL) throws {
        let manager = FileManager.default
        for candidate in [url, URL(fileURLWithPath: url.path + "-wal"), URL(fileURLWithPath: url.path + "-shm")] {
            if manager.fileExists(atPath: candidate.path) { try manager.removeItem(at: candidate) }
        }
    }

    func setReadOnlyForCutover(_ readOnly: Bool) throws {
        try database.execute(readOnly ? "PRAGMA query_only = ON" : "PRAGMA query_only = OFF")
    }

    func checkpoint() throws { try database.checkpoint() }
    func closeForTesting() { database.close() }

    func integrityCheck() throws -> Bool {
        try database.quickCheck() && database.foreignKeyCheck()
    }

    func exerciseRollbackForTesting(_ recipe: Recipe) throws {
        enum InjectedFailure: Error { case afterCandidateWrite }
        try database.transaction {
            _ = try saveRecipeInTransaction(recipe, expectedRevision: nil, source: "test-fault")
            throw InjectedFailure.afterCandidateWrite
        }
    }

    func mealQueryPlan() throws -> [String] {
        var values: [String] = []
        try database.query(
            "EXPLAIN QUERY PLAN SELECT id FROM meals WHERE date_key >= ? AND date_key <= ? AND is_deleted = 0 ORDER BY date_key, slot_order, position, id",
            bind: { statement in
                try statement.bind(Int64(20260101), at: 1)
                try statement.bind(Int64(20260107), at: 2)
            },
            row: { statement in if let detail = statement.text(at: 3) { values.append(detail) } }
        )
        return values
    }

    func searchQueryPlan(for text: String) throws -> [String] {
        let normalized = Self.normalizedSearchText(text)
        var values: [String] = []
        let sql: String
        let boundValue: String
        if normalized.count >= 3 {
            sql = "EXPLAIN QUERY PLAN SELECT r.id FROM recipe_search f JOIN recipes r ON r.id = f.recipe_id WHERE recipe_search MATCH ? AND r.is_deleted = 0"
            boundValue = Self.ftsPhrase(normalized)
        } else {
            sql = "EXPLAIN QUERY PLAN SELECT r.id FROM recipes r WHERE r.id IN (SELECT recipe_id FROM recipe_search_short INDEXED BY recipe_search_short_by_gram WHERE gram = ?) AND r.is_deleted = 0"
            boundValue = normalized
        }
        try database.query(
            sql,
            bind: { try $0.bind(boundValue, at: 1) },
            row: { statement in if let detail = statement.text(at: 3) { values.append(detail) } }
        )
        return values
    }

    func shoppingQueryPlan() throws -> [String] {
        var values: [String] = []
        try database.query(
            "EXPLAIN QUERY PLAN SELECT id FROM shopping_items WHERE list_id = ? AND is_deleted = 0 ORDER BY created_at, id",
            bind: { try $0.bind(Self.id(UUID()), at: 1) },
            row: { statement in if let detail = statement.text(at: 3) { values.append(detail) } }
        )
        return values
    }

    private func ensureMetadata() throws {
        let count = try scalarCount("SELECT COUNT(*) FROM metadata")
        if count == 0 {
            try database.execute(
                "INSERT INTO metadata(singleton, schema_version, device_id, logical_counter) VALUES(1, ?, ?, 0) ON CONFLICT(singleton) DO NOTHING",
                bind: { statement in
                    try statement.bind(Int64(SQLiteSchema.currentVersion), at: 1)
                    try statement.bind(Self.id(UUID()), at: 2)
                }
            )
        }
    }

    // MARK: - Public repository operations

    func resetForHouseholdReplacement() throws {
        let deviceID = try readMetadata().deviceID
        try replaceAll(with: .empty(deviceID: deviceID))
    }

    func currentHousehold() throws -> Household? {
        var result: Household?
        try database.query(Self.householdSelect + " LIMIT 1") { result = try Self.readHousehold($0) }
        return result
    }

    func createHousehold(name: String) throws -> Household {
        try database.transaction {
            if let existing = try currentHousehold() { return existing }
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, trimmed.count <= 80 else {
                throw DomainError.validation("Household name must contain 1–80 characters.")
            }
            let value = Household(name: trimmed)
            try upsertHousehold(value)
            try enqueue(value, kind: .household, id: value.id, field: "content")
            return value
        }
    }

    func fetchHouseholdMembers() throws -> [HouseholdMember] {
        var values: [HouseholdMember] = []
        try database.query(Self.householdMemberSelect + " WHERE is_deleted = 0 ORDER BY name, id") {
            values.append(try Self.readHouseholdMember($0))
        }
        return values
    }

    func saveHouseholdMember(_ member: HouseholdMember) throws -> HouseholdMember {
        try database.transaction { try saveHouseholdMemberInTransaction(member) }
    }

    func fetchPhotoHashes(householdID: EntityID) throws -> Set<String> {
        var hashes: Set<String> = []
        try database.query(
            """
            SELECT DISTINCT p.asset_hash FROM recipe_photos p
            JOIN recipes r ON r.id = p.recipe_id WHERE r.household_id = ?
            """,
            bind: { try $0.bind(Self.id(householdID), at: 1) },
            row: { if let hash = $0.text(at: 0) { hashes.insert(hash) } }
        )
        return hashes
    }

    func fetchRecipes(query: RecipeQuery) throws -> [Recipe] {
        var sql = Self.recipeSelect + " FROM recipes r"
        var binders: [(SQLiteStatement, Int32) throws -> Void] = []
        var predicates = ["r.is_deleted = 0"]
        let normalized = Self.normalizedSearchText(query.text)
        if !normalized.isEmpty {
            if normalized.count >= 3 {
                sql += " JOIN recipe_search f ON f.recipe_id = r.id"
                predicates.append("recipe_search MATCH ?")
                binders.append { statement, index in try statement.bind(Self.ftsPhrase(normalized), at: index) }
            } else {
                predicates.append("r.id IN (SELECT recipe_id FROM recipe_search_short INDEXED BY recipe_search_short_by_gram WHERE gram = ?)")
                binders.append { statement, index in try statement.bind(normalized, at: index) }
            }
        }
        if query.ratedOnly { predicates.append("r.rating > 0") }
        if !query.categoryIDs.isEmpty {
            let placeholders = Array(repeating: "?", count: query.categoryIDs.count).joined(separator: ",")
            predicates.append("EXISTS (SELECT 1 FROM recipe_categories rc WHERE rc.recipe_id = r.id AND rc.category_id IN (\(placeholders)))")
            for id in query.categoryIDs.sorted(by: { $0.uuidString < $1.uuidString }) {
                binders.append { statement, index in try statement.bind(Self.id(id), at: index) }
            }
        }
        sql += " WHERE " + predicates.joined(separator: " AND ")

        var recipes: [Recipe] = []
        try database.query(
            sql,
            bind: { statement in
                for (offset, binder) in binders.enumerated() { try binder(statement, Int32(offset + 1)) }
            },
            row: { recipes.append(try Self.readRecipeBase($0)) }
        )
        try hydrateRecipeRelations(&recipes, includeOriginalDocuments: false)
        return Self.sortRecipes(recipes, by: query.sort)
    }

    func recipe(id: EntityID) throws -> Recipe? {
        var result: Recipe?
        try database.query(
            Self.recipeSelect + " FROM recipes r WHERE r.id = ? AND r.is_deleted = 0 LIMIT 1",
            bind: { try $0.bind(Self.id(id), at: 1) },
            row: { result = try Self.readRecipeBase($0) }
        )
        guard var value = result else { return nil }
        var values = [value]
        try hydrateRecipeRelations(&values, includeOriginalDocuments: true)
        value = values[0]
        return value
    }

    func saveRecipe(_ input: Recipe, expectedRevision: EntityID?) throws -> Recipe {
        try database.transaction { try saveRecipeInTransaction(input, expectedRevision: expectedRevision, source: "local") }
    }

    func fetchRecipePlanningAnalyses() throws -> [RecipePlanningAnalysis] {
        var values: [RecipePlanningAnalysis] = []
        try database.query(Self.recipePlanningAnalysisSelect + " ORDER BY recipe_id") {
            values.append(try Self.readRecipePlanningAnalysis($0))
        }
        return values
    }

    func saveRecipePlanningAnalysis(
        _ input: RecipePlanningAnalysis,
        expectedRevision: EntityID?
    ) throws -> RecipePlanningAnalysis {
        try database.transaction {
            try saveRecipePlanningAnalysisInTransaction(input, expectedRevision: expectedRevision)
        }
    }

    func deleteRecipe(id: EntityID) throws {
        try database.transaction {
            guard var value = try recipeIncludingDeleted(id: id) else { throw DomainError.notFound }
            value.isDeleted = true
            value.revisionID = UUID()
            value.updatedAt = .now
            try upsertRecipe(value)
            try insertRevision(RecipeRevision(recipe: value, source: "local-delete"))
            try enqueue(value, kind: .recipe, id: id, field: "deleted")
        }
    }

    func fetchDeletedRecipes() throws -> [Recipe] {
        var values: [Recipe] = []
        try database.query(Self.recipeSelect + " FROM recipes r WHERE r.is_deleted = 1 ORDER BY r.updated_at DESC") {
            values.append(try Self.readRecipeBase($0))
        }
        try hydrateRecipeRelations(&values, includeOriginalDocuments: false)
        return values
    }

    func restoreRecipe(id: EntityID) throws -> Recipe {
        try database.transaction {
            guard var value = try recipeIncludingDeleted(id: id) else { throw DomainError.notFound }
            value.isDeleted = false
            value.revisionID = UUID()
            value.updatedAt = .now
            try upsertRecipe(value)
            try insertRevision(RecipeRevision(recipe: value, source: "local-restore"))
            try enqueue(value, kind: .recipe, id: id, field: "deleted")
            return value
        }
    }

    func recipeRevisions(id: EntityID) throws -> [RecipeRevision] {
        var values: [RecipeRevision] = []
        try database.query(
            "SELECT payload FROM recipe_revisions WHERE recipe_id = ? ORDER BY sequence",
            bind: { try $0.bind(Self.id(id), at: 1) },
            row: { statement in
                guard let data = statement.data(at: 0) else { throw DomainError.storage("A recipe revision is unreadable.") }
                values.append(try JSONDecoder.storage.decode(RecipeRevision.self, from: data))
            }
        )
        return values
    }

    func fetchConflictingRecipes() throws -> [Recipe] {
        var values: [Recipe] = []
        try database.query(
            Self.recipeSelect + " FROM recipes r JOIN conflicting_recipes c ON c.recipe_id = r.id WHERE r.is_deleted = 0",
            row: { values.append(try Self.readRecipeBase($0)) }
        )
        try hydrateRecipeRelations(&values, includeOriginalDocuments: false)
        return Self.sortRecipes(values, by: .name)
    }

    func clearRecipeConflict(id: EntityID) throws {
        try database.execute("DELETE FROM conflicting_recipes WHERE recipe_id = ?", bind: { try $0.bind(Self.id(id), at: 1) })
    }

    func fetchCategories() throws -> [RecipeCategory] {
        var values: [RecipeCategory] = []
        try database.query(Self.categorySelect + " WHERE is_deleted = 0") { values.append(try Self.readCategory($0)) }
        return values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func saveCategory(_ input: RecipeCategory) throws -> RecipeCategory {
        try database.transaction { try saveCategoryInTransaction(input) }
    }

    func deleteCategory(id: EntityID) throws {
        try database.transaction {
            guard var category = try category(id: id) else { throw DomainError.notFound }
            category.isDeleted = true
            category.revisionID = UUID()
            category.updatedAt = .now

            var recipeIDs: [EntityID] = []
            try database.query(
                "SELECT recipe_id FROM recipe_categories WHERE category_id = ?",
                bind: { try $0.bind(Self.id(id), at: 1) },
                row: { statement in if let raw = statement.text(at: 0) { recipeIDs.append(try Self.parseID(raw)) } }
            )
            for recipeID in recipeIDs {
                guard var recipe = try recipeIncludingDeleted(id: recipeID) else { continue }
                recipe.categoryIDs.removeAll { $0 == id }
                recipe.revisionID = UUID()
                recipe.updatedAt = .now
                try upsertRecipe(recipe)
                try insertRevision(RecipeRevision(recipe: recipe, source: "local-category-delete"))
                try enqueue(recipe, kind: .recipe, id: recipe.id, field: "content")
            }
            try upsertCategory(category)
            try enqueue(category, kind: .category, id: id, field: "deleted")
        }
    }

    func fetchShoppingItems() throws -> [ShoppingItem] {
        guard let household = try currentHousehold() else { return [] }
        var values: [ShoppingItem] = []
        try database.query(
            Self.shoppingSelect + " WHERE list_id = ? AND is_deleted = 0 ORDER BY created_at, id",
            bind: { try $0.bind(Self.id(household.defaultListID), at: 1) },
            row: { values.append(try Self.readShoppingItem($0)) }
        )
        return values
    }

    func fetchAisleOrder() throws -> [Aisle] {
        var values: [Aisle] = []
        try database.query("SELECT aisle FROM aisle_order ORDER BY position") { statement in
            guard let raw = statement.text(at: 0), let aisle = Aisle(rawValue: raw) else {
                throw DomainError.storage("The saved aisle order is invalid.")
            }
            values.append(aisle)
        }
        return Aisle.normalizedOrder(values)
    }

    func fetchShoppingListSettings() throws -> ShoppingListSettings {
        var customizations: [Aisle: AisleCustomization] = [:]
        try database.query("SELECT aisle, custom_name, color FROM aisle_customizations") { statement in
            guard let rawAisle = statement.text(at: 0), let aisle = Aisle(rawValue: rawAisle),
                  let rawColor = statement.text(at: 2), let color = AisleColor(rawValue: rawColor) else {
                throw DomainError.storage("A saved shopping category customization is invalid.")
            }
            customizations[aisle] = AisleCustomization(customName: statement.text(at: 1), color: color)
        }
        return ShoppingListSettings(
            aisleOrder: try fetchAisleOrder(),
            aisleCustomizations: customizations
        )
    }

    func saveShoppingListSettings(_ input: ShoppingListSettings) throws -> ShoppingListSettings {
        try database.transaction {
            guard let household = try currentHousehold() else { throw DomainError.notFound }
            let normalized = try input.validated()
            try replaceShoppingListSettings(normalized)
            try enqueue(normalized, kind: .shoppingListSettings,
                        id: household.defaultListID, field: "settings")
            return normalized
        }
    }

    func saveAisleOrder(_ input: [Aisle]) throws -> [Aisle] {
        let current = try fetchShoppingListSettings()
        return try saveShoppingListSettings(ShoppingListSettings(
            aisleOrder: input,
            aisleCustomizations: current.aisleCustomizations
        )).aisleOrder
    }

    func fetchMeasurementDecisions() throws -> [String: CupWeightDecision] {
        var values: [String: CupWeightDecision] = [:]
        try database.query(Self.measurementSelect) { statement in
            let value = try Self.readMeasurementDecision(statement)
            values[value.ingredientIdentity] = value
        }
        return values
    }

    func saveMeasurementDecision(_ input: CupWeightDecision) throws -> CupWeightDecision {
        try database.transaction { try saveMeasurementDecisionInTransaction(input) }
    }

    func deleteMeasurementDecision(identity input: String) throws {
        try database.transaction {
            let identity = input.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !identity.isEmpty else { return }
            try database.execute("DELETE FROM measurement_decisions WHERE ingredient_identity = ?", bind: { try $0.bind(identity, at: 1) })
            try enqueue(
                SQLiteMeasurementDecisionDeletion(ingredientIdentity: identity),
                kind: .measurementDecision,
                id: Self.measurementDecisionID(identity),
                field: "deleted"
            )
        }
    }

    func addManualShoppingItem(_ input: String) throws -> ShoppingItem {
        try database.transaction {
            guard let household = try currentHousehold() else { throw DomainError.accessDenied }
            let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { throw DomainError.validation("Shopping item cannot be empty.") }
            let item = ShoppingItem(
                householdID: household.id,
                listID: household.defaultListID,
                rawText: text,
                aisle: try aisleHistory().preferredAisle(for: text)
            )
            try upsertShoppingItem(item)
            try enqueue(item, kind: .shoppingItem, id: item.id, field: "content")
            return item
        }
    }

    func addIngredients(
        recipe: Recipe,
        selections: [IngredientSelection],
        multiplier: Decimal,
        batchID: EntityID
    ) throws -> [ShoppingItem] {
        try database.transaction {
            guard let household = try currentHousehold(), recipe.householdID == household.id else {
                throw DomainError.accessDenied
            }
            guard multiplier > 0 else {
                throw DomainError.validation("Ingredient multiplier must be positive.")
            }
            if try containsID(table: "shopping_batch_ids", column: "id", id: batchID) {
                var existing: [ShoppingItem] = []
                try database.query(
                    Self.shoppingSelect + " WHERE batch_id = ? ORDER BY created_at",
                    bind: { try $0.bind(Self.id(batchID), at: 1) },
                    row: { existing.append(try Self.readShoppingItem($0)) }
                )
                return existing
            }
            let selected = selections.filter { $0.selected && !$0.line.isHeading }
            guard !selected.isEmpty else { throw DomainError.validation("Select at least one ingredient.") }
            try insertID(table: "shopping_batch_ids", column: "id", id: batchID)
            var values: [ShoppingItem] = []
            var history = try aisleHistory()
            for selection in selected {
                let item = ShoppingItem(
                    householdID: household.id,
                    listID: household.defaultListID,
                    batchID: batchID,
                    recipeID: recipe.id,
                    recipeNameSnapshot: recipe.name,
                    rawText: selection.line.rawText,
                    sourceLineIndex: selection.line.index,
                    multiplier: multiplier,
                    aisle: history.preferredAisle(for: selection.line.rawText)
                )
                // Newer than every stored row (synthetic times are <= 0) and than earlier lines.
                history.record(.init(text: item.displayText, aisle: item.aisle,
                                     updatedAt: Date(timeIntervalSinceReferenceDate: Double(values.count + 1))))
                try upsertShoppingItem(item)
                try enqueue(item, kind: .shoppingItem, id: item.id, field: "content")
                values.append(item)
            }
            return values
        }
    }

    func saveShoppingItem(_ input: ShoppingItem) throws -> ShoppingItem {
        try database.transaction { try saveShoppingItemInTransaction(input) }
    }

    func saveShoppingItems(_ inputs: [ShoppingItem]) throws -> [ShoppingItem] {
        try database.transaction { try inputs.map { try saveShoppingItemInTransaction($0) } }
    }

    func editShoppingItems(_ edits: [ShoppingItemEdit]) throws {
        try database.transaction {
            for edit in edits {
                if let changed = try edit.applying(to: shoppingItem(id: edit.original.id)) {
                    _ = try saveShoppingItemInTransaction(changed)
                }
            }
        }
    }

    func deleteShoppingItem(id: EntityID) throws {
        try database.transaction { try deleteShoppingItemInTransaction(id: id) }
    }

    func clearPurchased(itemIDs: Set<EntityID>) throws {
        try database.transaction {
            for id in itemIDs {
                guard let value = try shoppingItem(id: id), value.purchased else { continue }
                try deleteShoppingItemInTransaction(id: id)
            }
        }
    }

    func fetchMeals(from: LocalDate, through: LocalDate) throws -> [MealEntry] {
        var values: [MealEntry] = []
        try database.query(
            Self.mealSelect + " WHERE date_key >= ? AND date_key <= ? AND is_deleted = 0 ORDER BY date_key, slot_order, position, id",
            bind: { statement in
                try statement.bind(Self.dateKey(from), at: 1)
                try statement.bind(Self.dateKey(through), at: 2)
            },
            row: { values.append(try Self.readMeal($0)) }
        )
        return values
    }

    func saveMeal(_ input: MealEntry, expectedRevision: EntityID?) throws -> MealEntry {
        try database.transaction { try saveMealInTransaction(input, expectedRevision: expectedRevision) }
    }

    func saveMealPlan(_ items: [MealPlanCommitItem]) throws -> [MealEntry] {
        try database.transaction {
            var proposedSlots = Set<String>()
            for item in items {
                guard let recipeID = item.meal.recipeID,
                      let recipe = try recipe(id: recipeID),
                      recipe.revisionID == item.expectedRecipeRevision else {
                    throw DomainError.conflict
                }
                let slotKey = "\(item.meal.date.description)|\(item.meal.slot.rawValue)"
                guard proposedSlots.insert(slotKey).inserted,
                      try fetchMeals(from: item.meal.date, through: item.meal.date)
                        .allSatisfy({ $0.slot != item.meal.slot }) else {
                    throw DomainError.conflict
                }
            }
            return try items.map { try saveMealInTransaction($0.meal, expectedRevision: nil) }
        }
    }

    func appendMeal(_ input: MealEntry, expectedRevision: EntityID?) throws -> MealEntry {
        try database.transaction {
            let current = try meal(id: input.id)
            guard current?.isDeleted != true, current?.revisionID == expectedRevision else {
                throw DomainError.conflict
            }
            let day = try fetchMeals(from: input.date, through: input.date)
            return try saveMealInTransaction(input.appended(to: day), expectedRevision: expectedRevision)
        }
    }

    func reorderMeals(_ order: [MealEntry]) throws {
        guard let date = order.first?.date else { return }
        try database.transaction {
            let changed = try MealEntry.reordered(order, current: fetchMeals(from: date, through: date))
            for meal in changed { _ = try saveMealInTransaction(meal, expectedRevision: meal.revisionID) }
        }
    }

    func deleteMeal(id: EntityID) throws {
        try database.transaction {
            guard var value = try meal(id: id) else { throw DomainError.notFound }
            value.isDeleted = true
            value.revisionID = UUID()
            value.updatedAt = .now
            try upsertMeal(value)
            try enqueue(value, kind: .meal, id: id, field: "deleted")
        }
    }

    private func readWinningVersions() throws -> [String: MutationVersion] {
        var winning: [String: MutationVersion] = [:]
        try database.query("SELECT entity_kind, entity_id, counter, device_id, mutation_id FROM winning_versions") { statement in
            guard let kind = statement.text(at: 0), let entityID = statement.text(at: 1),
                  let deviceID = statement.text(at: 3), let mutationID = statement.text(at: 4) else {
                throw DomainError.storage("A synchronization version is incomplete.")
            }
            winning["\(kind):\(entityID.uppercased())"] = MutationVersion(
                counter: statement.int64(at: 2),
                deviceID: try Self.parseID(deviceID),
                mutationID: try Self.parseID(mutationID)
            )
        }
        return winning
    }

    func bootstrapMutations() throws -> [Mutation] {
        try database.transaction(readOnly: true) {
            guard let household = try currentHousehold() else { throw DomainError.notFound }
            return try StoreState.bootstrapMutations(from: readPortableHousehold(household), versions: readWinningVersions())
        }
    }

    func exportHousehold() throws -> PortableHousehold {
        try database.transaction(readOnly: true) {
            guard let household = try currentHousehold() else { throw DomainError.notFound }
            return try readPortableHousehold(household)
        }
    }

    func restoreHousehold(_ portable: PortableHousehold) throws {
        try database.transaction {
            var state = try loadCompleteState()
            try state.restorePortable(portable)
            try replaceAllInTransaction(with: state)
        }
    }

    func importLibrary(
        recipes: [Recipe],
        categories: [RecipeCategory],
        runID: EntityID
    ) throws -> ImportCommitResult {
        try database.transaction {
            if try containsID(table: "import_run_ids", column: "id", id: runID) {
                return ImportCommitResult(skipped: recipes.count)
            }
            try insertID(table: "import_run_ids", column: "id", id: runID)
            for category in categories { _ = try saveCategoryInTransaction(category) }
            var result = ImportCommitResult()
            for var recipe in recipes {
                let normalized = recipe.externalID?.trimmingCharacters(in: .whitespacesAndNewlines)
                recipe.externalID = normalized?.isEmpty == false ? normalized : nil
                if let externalID = recipe.externalID, let current = try self.recipe(externalID: externalID) {
                    if current.originalJSON == recipe.originalJSON { result.skipped += 1; continue }
                    recipe.id = current.id
                    recipe.householdID = current.householdID
                    _ = try saveRecipeInTransaction(recipe, expectedRevision: current.revisionID, source: "local")
                    result.updated += 1
                } else {
                    _ = try saveRecipeInTransaction(recipe, expectedRevision: nil, source: "local")
                    result.created += 1
                }
            }
            return result
        }
    }

    func pendingMutations() throws -> [Mutation] {
        var values: [Mutation] = []
        try database.query(Self.mutationSelect + " FROM outbox ORDER BY sequence") {
            values.append(try Self.readMutation($0))
        }
        return values
    }

    func acknowledgeMutations(_ ids: Set<EntityID>) throws {
        guard !ids.isEmpty else { return }
        try database.transaction {
            for id in ids {
                try database.execute("DELETE FROM outbox WHERE mutation_id = ?", bind: { try $0.bind(Self.id(id), at: 1) })
            }
        }
    }

    func applyRemoteMutations(_ mutations: [Mutation]) throws {
        try database.transaction {
            for mutation in mutations.sorted(by: { MutationVersion($0) < MutationVersion($1) }) {
                try applyRemoteMutationInTransaction(mutation)
            }
        }
    }

    // MARK: - Transactional domain mutations

    private func saveRecipeInTransaction(
        _ input: Recipe,
        expectedRevision: EntityID?,
        source: String
    ) throws -> Recipe {
        guard try currentHousehold()?.id == input.householdID else { throw DomainError.accessDenied }
        if let current = try recipeIncludingDeleted(id: input.id),
           let expectedRevision,
           current.revisionID != expectedRevision {
            throw DomainError.conflict
        }
        var value = try input.validated()
        value.revisionID = UUID()
        value.updatedAt = .now
        try upsertRecipe(value)
        try insertRevision(RecipeRevision(recipe: value, source: source))
        try enqueue(value, kind: .recipe, id: value.id, field: "content")
        return value
    }

    private func saveRecipePlanningAnalysisInTransaction(
        _ input: RecipePlanningAnalysis,
        expectedRevision: EntityID?
    ) throws -> RecipePlanningAnalysis {
        guard try currentHousehold()?.id == input.householdID,
              let recipe = try recipeIncludingDeleted(id: input.recipeID), !recipe.isDeleted,
              recipe.householdID == input.householdID else {
            throw DomainError.accessDenied
        }
        let current = try recipePlanningAnalysis(recipeID: input.recipeID)
        if let expectedRevision, current?.analysisRevisionID != expectedRevision {
            throw DomainError.conflict
        }
        var value = try input.validated(for: recipe)
        value.analysisRevisionID = UUID()
        try upsertRecipePlanningAnalysis(value)
        return value
    }

    private func saveHouseholdMemberInTransaction(_ input: HouseholdMember) throws -> HouseholdMember {
        guard try currentHousehold()?.id == input.householdID else { throw DomainError.accessDenied }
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
        try upsertHouseholdMember(value)
        try enqueue(value, kind: .householdMember, id: value.id, field: value.isDeleted ? "deleted" : "content")
        return value
    }

    private func saveCategoryInTransaction(_ input: RecipeCategory) throws -> RecipeCategory {
        guard try currentHousehold()?.id == input.householdID else { throw DomainError.accessDenied }
        let name = input.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 80 else {
            throw DomainError.validation("Category name must contain 1–80 characters.")
        }
        guard input.parentID != input.id else { throw DomainError.validation("A category cannot contain itself.") }
        var value = input
        value.name = name
        if let current = try category(id: value.id), current.hasSameContent(as: value) { return current }
        value.revisionID = UUID()
        value.updatedAt = .now
        try upsertCategory(value)
        try enqueue(value, kind: .category, id: value.id, field: value.isDeleted ? "deleted" : "content")
        return value
    }

    private func saveMeasurementDecisionInTransaction(
        _ input: CupWeightDecision
    ) throws -> CupWeightDecision {
        guard try currentHousehold() != nil else { throw DomainError.notFound }
        let identity = input.ingredientIdentity.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !identity.isEmpty else {
            throw DomainError.validation("Measurement decision needs an ingredient identity.")
        }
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
        try upsertMeasurementDecision(value)
        try enqueue(
            value,
            kind: .measurementDecision,
            id: Self.measurementDecisionID(identity),
            field: "content"
        )
        return value
    }

    private func saveShoppingItemInTransaction(_ input: ShoppingItem) throws -> ShoppingItem {
        guard try currentHousehold()?.id == input.householdID else { throw DomainError.accessDenied }
        let text = input.displayText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw DomainError.validation("Shopping item cannot be empty.") }
        var value = input
        value.displayText = text
        value.updatedAt = .now
        try upsertShoppingItem(value)
        try enqueue(value, kind: .shoppingItem, id: value.id, field: "content")
        return value
    }

    private func deleteShoppingItemInTransaction(id: EntityID) throws {
        guard var value = try shoppingItem(id: id) else { throw DomainError.notFound }
        value.isDeleted = true
        value.updatedAt = .now
        try upsertShoppingItem(value)
        try enqueue(value, kind: .shoppingItem, id: id, field: "deleted")
    }

    private func saveMealInTransaction(
        _ input: MealEntry,
        expectedRevision: EntityID?
    ) throws -> MealEntry {
        guard try currentHousehold()?.id == input.householdID else { throw DomainError.accessDenied }
        if let current = try meal(id: input.id),
           let expectedRevision,
           current.revisionID != expectedRevision {
            throw DomainError.conflict
        }
        let title = input.recipeTitleSnapshot.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { throw DomainError.validation("A meal needs a title.") }
        guard input.multiplier > 0, input.multiplier <= 100 else {
            throw DomainError.validation("Meal multiplier must be greater than 0 and at most 100.")
        }
        var value = input
        value.recipeTitleSnapshot = title
        value.revisionID = UUID()
        value.updatedAt = .now
        try upsertMeal(value)
        try enqueue(value, kind: .meal, id: value.id, field: "content")
        return value
    }

    private func enqueue<T: Encodable>(
        _ value: T,
        kind: Mutation.EntityKind,
        id: EntityID,
        field: String
    ) throws {
        let payload: Data
        if let recipe = value as? Recipe {
            var synchronized = recipe
            synchronized.originalJSON = nil
            payload = try JSONEncoder.storage.encode(synchronized)
        } else {
            payload = try JSONEncoder.storage.encode(value)
        }
        guard let household = try currentHousehold() else { return }
        let metadata = try readMetadata()
        let nextCounter = metadata.logicalCounter + 1
        let mutation = Mutation(
            id: UUID(),
            householdID: household.id,
            entityKind: kind,
            entityID: id,
            fieldGroup: field,
            payload: payload,
            logicalCounter: nextCounter,
            deviceID: metadata.deviceID,
            createdAt: .now,
            schemaVersion: 1
        )
        try updateLogicalCounter(nextCounter)
        try insertOutbox(mutation)
        try insertAppliedMutation(mutation.id)
        try upsertWinningVersion(kind: kind, id: id, version: MutationVersion(mutation))
    }

    private func applyRemoteMutationInTransaction(_ mutation: Mutation) throws {
        if try containsID(table: "applied_mutations", column: "mutation_id", id: mutation.id) { return }
        if let household = try currentHousehold(), household.id != mutation.householdID { return }
        if try currentHousehold() == nil, mutation.entityKind != .household { return }

        let metadata = try readMetadata()
        if mutation.logicalCounter > metadata.logicalCounter {
            try updateLogicalCounter(mutation.logicalCounter)
        }
        let incoming = MutationVersion(mutation)
        if let current = try winningVersion(kind: mutation.entityKind, id: mutation.entityID),
           !(current < incoming) {
            try insertAppliedMutation(mutation.id)
            return
        }

        switch mutation.entityKind {
        case .household:
            try upsertHousehold(decodeRemoteEntity(Household.self, from: mutation, householdID: \.id))
        case .householdMember:
            try upsertHouseholdMember(decodeRemoteEntity(HouseholdMember.self, from: mutation, householdID: \.householdID))
        case .recipe:
            var value = try decodeRemoteEntity(Recipe.self, from: mutation, householdID: \.householdID)
            let current = try recipeIncludingDeleted(id: value.id)
            if value.originalJSON == nil { value.originalJSON = current?.originalJSON }
            let pendingLocal = try hasPendingLocalRecipeMutation(
                recipeID: value.id,
                deviceID: metadata.deviceID
            )
            if pendingLocal, try !containsID(table: "conflicting_recipes", column: "recipe_id", id: value.id),
               let current, current.revisionID != value.revisionID {
                try insertRevision(RecipeRevision(recipe: current, source: "local-before-remote"))
                try insertID(table: "conflicting_recipes", column: "recipe_id", id: value.id)
            }
            try upsertRecipe(value)
            try insertRevision(RecipeRevision(recipe: value, source: "remote"))
        case .category:
            try upsertCategory(decodeRemoteEntity(RecipeCategory.self, from: mutation, householdID: \.householdID))
        case .shoppingItem:
            try upsertShoppingItem(decodeRemoteEntity(ShoppingItem.self, from: mutation, householdID: \.householdID))
        case .shoppingListSettings:
            try replaceShoppingListSettings(
                JSONDecoder.storage.decode(ShoppingListSettings.self, from: mutation.payload).validated()
            )
        case .measurementDecision:
            if mutation.fieldGroup == "deleted" {
                let deletion = try JSONDecoder.storage.decode(
                    SQLiteMeasurementDecisionDeletion.self,
                    from: mutation.payload
                )
                try database.execute(
                    "DELETE FROM measurement_decisions WHERE ingredient_identity = ?",
                    bind: { try $0.bind(deletion.ingredientIdentity, at: 1) }
                )
            } else {
                try upsertMeasurementDecision(
                    JSONDecoder.storage.decode(CupWeightDecision.self, from: mutation.payload)
                )
            }
        case .meal:
            try upsertMeal(decodeRemoteEntity(MealEntry.self, from: mutation, householdID: \.householdID))
        }

        try upsertWinningVersion(kind: mutation.entityKind, id: mutation.entityID, version: incoming)
        try insertAppliedMutation(mutation.id)
    }

    // MARK: - Typed entity persistence

    private func upsertHousehold(_ value: Household) throws {
        try database.execute(
            "INSERT INTO household(id, name, default_list_id, created_at) VALUES(?, ?, ?, ?) ON CONFLICT(id) DO UPDATE SET name=excluded.name, default_list_id=excluded.default_list_id, created_at=excluded.created_at",
            bind: { statement in
                try statement.bind(Self.id(value.id), at: 1)
                try statement.bind(value.name, at: 2)
                try statement.bind(Self.id(value.defaultListID), at: 3)
                try statement.bind(value.createdAt.timeIntervalSince1970, at: 4)
            }
        )
    }

    private func upsertHouseholdMember(_ value: HouseholdMember) throws {
        try database.execute(
            """
            INSERT INTO household_members(id, household_id, cloud_identity, name, updated_at, is_deleted)
            VALUES(?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
                household_id = excluded.household_id,
                cloud_identity = excluded.cloud_identity,
                name = excluded.name,
                updated_at = excluded.updated_at,
                is_deleted = excluded.is_deleted
            """,
            bind: { statement in
                try statement.bind(Self.id(value.id), at: 1)
                try statement.bind(Self.id(value.householdID), at: 2)
                try statement.bind(value.cloudIdentity, at: 3)
                try statement.bind(value.name, at: 4)
                try statement.bind(value.updatedAt.timeIntervalSince1970, at: 5)
                try statement.bind(Int64(value.isDeleted ? 1 : 0), at: 6)
            }
        )
    }

    private func upsertRecipePlanningAnalysis(_ value: RecipePlanningAnalysis) throws {
        try database.execute(
            """
            INSERT INTO recipe_planning_analyses(
                id, household_id, recipe_id, analysis_revision_id, input_fingerprint,
                analysis_version, preparation_minutes, cooking_minutes, rationale,
                dinner_suitability, dinner_suitability_rationale, analyzed_at
            ) VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
                household_id = excluded.household_id,
                recipe_id = excluded.recipe_id,
                analysis_revision_id = excluded.analysis_revision_id,
                input_fingerprint = excluded.input_fingerprint,
                analysis_version = excluded.analysis_version,
                preparation_minutes = excluded.preparation_minutes,
                cooking_minutes = excluded.cooking_minutes,
                rationale = excluded.rationale,
                dinner_suitability = excluded.dinner_suitability,
                dinner_suitability_rationale = excluded.dinner_suitability_rationale,
                analyzed_at = excluded.analyzed_at
            """,
            bind: { statement in
                try statement.bind(Self.id(value.id), at: 1)
                try statement.bind(Self.id(value.householdID), at: 2)
                try statement.bind(Self.id(value.recipeID), at: 3)
                try statement.bind(Self.id(value.analysisRevisionID), at: 4)
                try statement.bind(value.inputFingerprint, at: 5)
                try statement.bind(Int64(value.analysisVersion), at: 6)
                try statement.bind(Int64(value.preparationMinutes), at: 7)
                try statement.bind(Int64(value.cookingMinutes), at: 8)
                try statement.bind(value.rationale, at: 9)
                try Self.bindOptional(value.dinnerSuitability?.rawValue, to: statement, at: 10)
                try statement.bind(value.dinnerSuitabilityRationale ?? "", at: 11)
                try statement.bind(value.analyzedAt.timeIntervalSince1970, at: 12)
            }
        )
    }

    private func upsertRecipe(_ value: Recipe) throws {
        try database.execute(
            """
            INSERT INTO recipes(
                id, household_id, revision_id, name, description_text, raw_ingredients, directions, notes,
                nutrition_text, servings_text, prep_time_text, cook_time_text, total_time_text,
                difficulty_text, rating, source_name, source_url, normalized_search_text,
                created_at, updated_at, is_deleted, external_id
            ) VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
                household_id=excluded.household_id, revision_id=excluded.revision_id, name=excluded.name,
                description_text=excluded.description_text, raw_ingredients=excluded.raw_ingredients,
                directions=excluded.directions, notes=excluded.notes, nutrition_text=excluded.nutrition_text,
                servings_text=excluded.servings_text, prep_time_text=excluded.prep_time_text,
                cook_time_text=excluded.cook_time_text, total_time_text=excluded.total_time_text,
                difficulty_text=excluded.difficulty_text, rating=excluded.rating, source_name=excluded.source_name,
                source_url=excluded.source_url, normalized_search_text=excluded.normalized_search_text,
                created_at=excluded.created_at, updated_at=excluded.updated_at,
                is_deleted=excluded.is_deleted, external_id=excluded.external_id
            """,
            bind: { statement in
                try Self.bindRecipe(value, to: statement)
            }
        )
        try database.execute("DELETE FROM recipe_categories WHERE recipe_id = ?", bind: { try $0.bind(Self.id(value.id), at: 1) })
        for (ordinal, categoryID) in value.categoryIDs.enumerated() {
            try database.execute(
                "INSERT INTO recipe_categories(recipe_id, category_id, ordinal) VALUES(?, ?, ?)",
                bind: { statement in
                    try statement.bind(Self.id(value.id), at: 1)
                    try statement.bind(Self.id(categoryID), at: 2)
                    try statement.bind(Int64(ordinal), at: 3)
                }
            )
        }
        try database.execute("DELETE FROM recipe_photos WHERE recipe_id = ?", bind: { try $0.bind(Self.id(value.id), at: 1) })
        for (ordinal, photo) in value.photos.enumerated() {
            try database.execute(
                "INSERT INTO recipe_photos(recipe_id, ordinal, asset_hash, caption, original_filename, role) VALUES(?, ?, ?, ?, ?, ?)",
                bind: { statement in
                    try statement.bind(Self.id(value.id), at: 1)
                    try statement.bind(Int64(ordinal), at: 2)
                    try statement.bind(photo.assetHash, at: 3)
                    try statement.bind(photo.caption, at: 4)
                    try Self.bindOptional(photo.originalFilename, to: statement, at: 5)
                    try statement.bind(photo.role.rawValue, at: 6)
                }
            )
        }
        try database.execute("DELETE FROM recipe_search WHERE recipe_id = ?", bind: { try $0.bind(Self.id(value.id), at: 1) })
        try database.execute("DELETE FROM recipe_search_short WHERE recipe_id = ?", bind: { try $0.bind(Self.id(value.id), at: 1) })
        if !value.isDeleted {
            try database.execute(
                "INSERT INTO recipe_search(recipe_id, name) VALUES(?, ?)",
                bind: { statement in
                    try statement.bind(Self.id(value.id), at: 1)
                    try statement.bind(Self.normalizedSearchText(value.name), at: 2)
                }
            )
            for gram in recipeSearchGrams(Self.normalizedSearchText(value.name)) {
                try database.execute(
                    "INSERT INTO recipe_search_short(recipe_id, gram) VALUES(?, ?)",
                    bind: { statement in
                        try statement.bind(Self.id(value.id), at: 1)
                        try statement.bind(gram, at: 2)
                    }
                )
            }
        }
        if let originalJSON = value.originalJSON {
            try database.execute(
                "INSERT INTO recipe_original_documents(recipe_id, data) VALUES(?, ?) ON CONFLICT(recipe_id) DO UPDATE SET data=excluded.data",
                bind: { statement in
                    try statement.bind(Self.id(value.id), at: 1)
                    try statement.bind(originalJSON, at: 2)
                }
            )
        }
    }

    private func upsertCategory(_ value: RecipeCategory) throws {
        try database.execute(
            """
            INSERT INTO categories(id, household_id, revision_id, name, parent_id, sort_position, created_at, updated_at, is_deleted)
            VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET household_id=excluded.household_id, revision_id=excluded.revision_id,
            name=excluded.name, parent_id=excluded.parent_id, sort_position=excluded.sort_position,
            created_at=excluded.created_at, updated_at=excluded.updated_at, is_deleted=excluded.is_deleted
            """,
            bind: { statement in
                try statement.bind(Self.id(value.id), at: 1)
                try statement.bind(Self.id(value.householdID), at: 2)
                try statement.bind(Self.id(value.revisionID), at: 3)
                try statement.bind(value.name, at: 4)
                try Self.bindOptional(value.parentID.map(Self.id), to: statement, at: 5)
                try statement.bind(value.sortPosition, at: 6)
                try statement.bind(value.createdAt.timeIntervalSince1970, at: 7)
                try statement.bind(value.updatedAt.timeIntervalSince1970, at: 8)
                try statement.bind(Int64(value.isDeleted ? 1 : 0), at: 9)
            }
        )
    }

    private func upsertShoppingItem(_ value: ShoppingItem) throws {
        try database.execute(
            """
            INSERT INTO shopping_items(
                id, household_id, list_id, batch_id, recipe_id, recipe_name_snapshot, raw_text, display_text,
                normalized_identity, source_line_index, multiplier_text, aisle, purchased, created_at, updated_at, is_deleted
            ) VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET household_id=excluded.household_id, list_id=excluded.list_id,
                batch_id=excluded.batch_id, recipe_id=excluded.recipe_id,
                recipe_name_snapshot=excluded.recipe_name_snapshot, raw_text=excluded.raw_text,
                display_text=excluded.display_text, normalized_identity=excluded.normalized_identity,
                source_line_index=excluded.source_line_index, multiplier_text=excluded.multiplier_text,
                aisle=excluded.aisle, purchased=excluded.purchased, created_at=excluded.created_at,
                updated_at=excluded.updated_at, is_deleted=excluded.is_deleted
            """,
            bind: { statement in try Self.bindShoppingItem(value, to: statement) }
        )
    }

    private func upsertMeal(_ value: MealEntry) throws {
        try database.execute(
            """
            INSERT INTO meals(
                id, household_id, revision_id, date_key, slot, slot_order, position, recipe_id,
                recipe_title_snapshot, multiplier_text, notes, created_at, updated_at, is_deleted
            ) VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET household_id=excluded.household_id, revision_id=excluded.revision_id,
                date_key=excluded.date_key, slot=excluded.slot, slot_order=excluded.slot_order,
                position=excluded.position, recipe_id=excluded.recipe_id,
                recipe_title_snapshot=excluded.recipe_title_snapshot, multiplier_text=excluded.multiplier_text,
                notes=excluded.notes, created_at=excluded.created_at, updated_at=excluded.updated_at,
                is_deleted=excluded.is_deleted
            """,
            bind: { statement in try Self.bindMeal(value, to: statement) }
        )
    }

    private func upsertMeasurementDecision(_ value: CupWeightDecision) throws {
        try database.execute(
            """
            INSERT INTO measurement_decisions(
                ingredient_identity, kind, grams_per_cup_text, conversion_kind, milliliters_per_cup_text, profile_id
            ) VALUES(?, ?, ?, ?, ?, ?)
            ON CONFLICT(ingredient_identity) DO UPDATE SET kind=excluded.kind,
                grams_per_cup_text=excluded.grams_per_cup_text, conversion_kind=excluded.conversion_kind,
                milliliters_per_cup_text=excluded.milliliters_per_cup_text, profile_id=excluded.profile_id
            """,
            bind: { statement in
                try statement.bind(value.ingredientIdentity, at: 1)
                try statement.bind(value.kind.rawValue, at: 2)
                try Self.bindOptional(value.gramsPerCup.map(Self.decimalString), to: statement, at: 3)
                try Self.bindOptional(value.conversionKind?.rawValue, to: statement, at: 4)
                try Self.bindOptional(value.millilitersPerCup.map(Self.decimalString), to: statement, at: 5)
                try Self.bindOptional(value.profileID, to: statement, at: 6)
            }
        )
    }

    private func replaceAisleOrder(_ values: [Aisle]) throws {
        try database.execute("DELETE FROM aisle_order")
        for (position, aisle) in Aisle.normalizedOrder(values).enumerated() {
            try database.execute(
                "INSERT INTO aisle_order(position, aisle) VALUES(?, ?)",
                bind: { statement in
                    try statement.bind(Int64(position), at: 1)
                    try statement.bind(aisle.rawValue, at: 2)
                }
            )
        }
    }

    private func replaceShoppingListSettings(_ settings: ShoppingListSettings) throws {
        try replaceAisleOrder(settings.aisleOrder)
        try database.execute("DELETE FROM aisle_customizations")
        for (aisle, customization) in settings.aisleCustomizations {
            try database.execute(
                "INSERT INTO aisle_customizations(aisle, custom_name, color) VALUES(?, ?, ?)",
                bind: { statement in
                    try statement.bind(aisle.rawValue, at: 1)
                    try Self.bindOptional(customization.customName, to: statement, at: 2)
                    try statement.bind(customization.color.rawValue, at: 3)
                }
            )
        }
    }

    private func insertRevision(_ input: RecipeRevision) throws {
        var revision = input
        revision.recipe.originalJSON = nil
        try database.execute(
            "INSERT OR IGNORE INTO recipe_revisions(recipe_id, revision_id, recorded_at, source, payload) VALUES(?, ?, ?, ?, ?)",
            bind: { statement in
                try statement.bind(Self.id(revision.recipe.id), at: 1)
                try statement.bind(Self.id(revision.recipe.revisionID), at: 2)
                try statement.bind(revision.recordedAt.timeIntervalSince1970, at: 3)
                try statement.bind(revision.source, at: 4)
                try statement.bind(try JSONEncoder.storage.encode(revision), at: 5)
            }
        )
    }

    // MARK: - Synchronization state

    private struct Metadata {
        let deviceID: EntityID
        let logicalCounter: Int64
    }

    private func readMetadata() throws -> Metadata {
        var result: Metadata?
        try database.query("SELECT device_id, logical_counter FROM metadata WHERE singleton = 1") { statement in
            guard let raw = statement.text(at: 0) else { throw DomainError.storage("The local database metadata is incomplete.") }
            result = Metadata(deviceID: try Self.parseID(raw), logicalCounter: statement.int64(at: 1))
        }
        guard let result else { throw DomainError.storage("The local database metadata is missing.") }
        return result
    }

    private func updateLogicalCounter(_ value: Int64) throws {
        try database.execute(
            "UPDATE metadata SET logical_counter = ? WHERE singleton = 1",
            bind: { try $0.bind(value, at: 1) }
        )
    }

    private func insertOutbox(_ mutation: Mutation) throws {
        try database.execute(
            """
            INSERT INTO outbox(
                mutation_id, household_id, entity_kind, entity_id, field_group, payload,
                logical_counter, device_id, created_at, schema_version
            ) VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """,
            bind: { statement in
                try statement.bind(Self.id(mutation.id), at: 1)
                try statement.bind(Self.id(mutation.householdID), at: 2)
                try statement.bind(mutation.entityKind.rawValue, at: 3)
                try statement.bind(Self.id(mutation.entityID), at: 4)
                try statement.bind(mutation.fieldGroup, at: 5)
                try statement.bind(mutation.payload, at: 6)
                try statement.bind(mutation.logicalCounter, at: 7)
                try statement.bind(Self.id(mutation.deviceID), at: 8)
                try statement.bind(mutation.createdAt.timeIntervalSince1970, at: 9)
                try statement.bind(Int64(mutation.schemaVersion), at: 10)
            }
        )
    }

    private func insertAppliedMutation(_ id: EntityID) throws {
        try database.execute(
            "INSERT OR IGNORE INTO applied_mutations(mutation_id) VALUES(?)",
            bind: { try $0.bind(Self.id(id), at: 1) }
        )
    }

    private func upsertWinningVersion(
        kind: Mutation.EntityKind,
        id: EntityID,
        version: MutationVersion
    ) throws {
        try database.execute(
            """
            INSERT INTO winning_versions(entity_kind, entity_id, counter, device_id, mutation_id)
            VALUES(?, ?, ?, ?, ?)
            ON CONFLICT(entity_kind, entity_id) DO UPDATE SET counter=excluded.counter,
                device_id=excluded.device_id, mutation_id=excluded.mutation_id
            """,
            bind: { statement in
                try statement.bind(kind.rawValue, at: 1)
                try statement.bind(Self.id(id), at: 2)
                try statement.bind(version.counter, at: 3)
                try statement.bind(Self.id(version.deviceID), at: 4)
                try statement.bind(Self.id(version.mutationID), at: 5)
            }
        )
    }

    private func winningVersion(
        kind: Mutation.EntityKind,
        id: EntityID
    ) throws -> MutationVersion? {
        var value: MutationVersion?
        try database.query(
            "SELECT counter, device_id, mutation_id FROM winning_versions WHERE entity_kind = ? AND entity_id = ?",
            bind: { statement in
                try statement.bind(kind.rawValue, at: 1)
                try statement.bind(Self.id(id), at: 2)
            },
            row: { statement in
                guard let device = statement.text(at: 1), let mutation = statement.text(at: 2) else {
                    throw DomainError.storage("A synchronization version is incomplete.")
                }
                value = MutationVersion(
                    counter: statement.int64(at: 0),
                    deviceID: try Self.parseID(device),
                    mutationID: try Self.parseID(mutation)
                )
            }
        )
        return value
    }

    private func hasPendingLocalRecipeMutation(
        recipeID: EntityID,
        deviceID: EntityID
    ) throws -> Bool {
        try scalarCount(
            "SELECT COUNT(*) FROM outbox WHERE entity_kind = ? AND entity_id = ? AND device_id = ?",
            bind: { statement in
                try statement.bind(Mutation.EntityKind.recipe.rawValue, at: 1)
                try statement.bind(Self.id(recipeID), at: 2)
                try statement.bind(Self.id(deviceID), at: 3)
            }
        ) > 0
    }

    // MARK: - Entity reads

    private func recipeIncludingDeleted(id: EntityID) throws -> Recipe? {
        var result: Recipe?
        try database.query(
            Self.recipeSelect + " FROM recipes r WHERE r.id = ? LIMIT 1",
            bind: { try $0.bind(Self.id(id), at: 1) },
            row: { result = try Self.readRecipeBase($0) }
        )
        guard result != nil else { return nil }
        var values = [result!]
        try hydrateRecipeRelations(&values, includeOriginalDocuments: true)
        return values[0]
    }

    private func recipePlanningAnalysis(recipeID: EntityID) throws -> RecipePlanningAnalysis? {
        var result: RecipePlanningAnalysis?
        try database.query(
            Self.recipePlanningAnalysisSelect + " WHERE recipe_id = ? LIMIT 1",
            bind: { try $0.bind(Self.id(recipeID), at: 1) },
            row: { result = try Self.readRecipePlanningAnalysis($0) }
        )
        return result
    }

    private func recipe(externalID: String) throws -> Recipe? {
        var result: Recipe?
        try database.query(
            Self.recipeSelect + " FROM recipes r WHERE r.external_id = ? AND r.is_deleted = 0 LIMIT 1",
            bind: { try $0.bind(externalID, at: 1) },
            row: { result = try Self.readRecipeBase($0) }
        )
        guard result != nil else { return nil }
        var values = [result!]
        try hydrateRecipeRelations(&values, includeOriginalDocuments: true)
        return values[0]
    }

    private func category(id: EntityID) throws -> RecipeCategory? {
        var result: RecipeCategory?
        try database.query(
            Self.categorySelect + " WHERE id = ? LIMIT 1",
            bind: { try $0.bind(Self.id(id), at: 1) },
            row: { result = try Self.readCategory($0) }
        )
        return result
    }

    private func shoppingItem(id: EntityID) throws -> ShoppingItem? {
        var result: ShoppingItem?
        try database.query(
            Self.shoppingSelect + " WHERE id = ? LIMIT 1",
            bind: { try $0.bind(Self.id(id), at: 1) },
            row: { result = try Self.readShoppingItem($0) }
        )
        return result
    }

    private func meal(id: EntityID) throws -> MealEntry? {
        var result: MealEntry?
        try database.query(
            Self.mealSelect + " WHERE id = ? LIMIT 1",
            bind: { try $0.bind(Self.id(id), at: 1) },
            row: { result = try Self.readMeal($0) }
        )
        return result
    }

    private func hydrateRecipeRelations(
        _ recipes: inout [Recipe],
        includeOriginalDocuments: Bool
    ) throws {
        guard !recipes.isEmpty else { return }
        var indices = Dictionary(uniqueKeysWithValues: recipes.indices.map { (Self.id(recipes[$0].id), $0) })
        for index in recipes.indices {
            recipes[index].categoryIDs = []
            recipes[index].photos = []
        }
        for chunk in recipes.map({ Self.id($0.id) }).chunked(maximumCount: 400) {
            let placeholders = Array(repeating: "?", count: chunk.count).joined(separator: ",")
            try database.query(
                "SELECT recipe_id, category_id FROM recipe_categories WHERE recipe_id IN (\(placeholders)) ORDER BY recipe_id, ordinal",
                bind: { statement in
                    for (offset, value) in chunk.enumerated() { try statement.bind(value, at: Int32(offset + 1)) }
                },
                row: { statement in
                    guard let recipeID = statement.text(at: 0), let categoryID = statement.text(at: 1),
                          let index = indices[recipeID] else { return }
                    recipes[index].categoryIDs.append(try Self.parseID(categoryID))
                }
            )
            try database.query(
                "SELECT recipe_id, asset_hash, caption, original_filename, role FROM recipe_photos WHERE recipe_id IN (\(placeholders)) ORDER BY recipe_id, ordinal",
                bind: { statement in
                    for (offset, value) in chunk.enumerated() { try statement.bind(value, at: Int32(offset + 1)) }
                },
                row: { statement in
                    guard let recipeID = statement.text(at: 0), let assetHash = statement.text(at: 1),
                          let caption = statement.text(at: 2), let roleRaw = statement.text(at: 4),
                          let role = PhotoReference.Role(rawValue: roleRaw), let index = indices[recipeID] else {
                        throw DomainError.storage("A saved recipe photo is invalid.")
                    }
                    recipes[index].photos.append(PhotoReference(
                        assetHash: assetHash,
                        caption: caption,
                        originalFilename: statement.text(at: 3),
                        role: role
                    ))
                }
            )
        }
        if includeOriginalDocuments {
            for chunk in recipes.map({ Self.id($0.id) }).chunked(maximumCount: 400) {
                let placeholders = Array(repeating: "?", count: chunk.count).joined(separator: ",")
                try database.query(
                    "SELECT recipe_id, data FROM recipe_original_documents WHERE recipe_id IN (\(placeholders))",
                    bind: { statement in
                        for (offset, value) in chunk.enumerated() {
                            try statement.bind(value, at: Int32(offset + 1))
                        }
                    },
                    row: { statement in
                        guard let recipeID = statement.text(at: 0), let data = statement.data(at: 1),
                              let index = indices[recipeID] else { return }
                        recipes[index].originalJSON = data
                    }
                )
            }
        }
        indices.removeAll(keepingCapacity: false)
    }

    private func aisleHistory() throws -> ShoppingAisleSuggestion.History {
        // Rows arrive newest first; the synthetic timestamps only preserve that order
        // for the shared matcher, which compares occurrences by recency.
        var history = ShoppingAisleSuggestion.History([])
        var count = 0
        try database.query("SELECT display_text, aisle FROM shopping_items ORDER BY updated_at DESC") { statement in
            guard let display = statement.text(at: 0), let raw = statement.text(at: 1),
                  let aisle = Aisle(rawValue: raw) else { return }
            history.record(.init(text: display, aisle: aisle,
                                 updatedAt: Date(timeIntervalSinceReferenceDate: -Double(count))))
            count += 1
        }
        return history
    }

    // MARK: - Bulk state paths (restore and export)

    private func readPortableHousehold(_ household: Household) throws -> PortableHousehold {
        var recipes: [Recipe] = []
        try database.query(Self.recipeSelect + " FROM recipes r") { recipes.append(try Self.readRecipeBase($0)) }
        try hydrateRecipeRelations(&recipes, includeOriginalDocuments: true)
        var categories: [RecipeCategory] = []
        try database.query(Self.categorySelect) { categories.append(try Self.readCategory($0)) }
        var shoppingItems: [ShoppingItem] = []
        try database.query(Self.shoppingSelect) { shoppingItems.append(try Self.readShoppingItem($0)) }
        var meals: [MealEntry] = []
        try database.query(Self.mealSelect) { meals.append(try Self.readMeal($0)) }
        var members: [HouseholdMember] = []
        try database.query(Self.householdMemberSelect) { members.append(try Self.readHouseholdMember($0)) }
        let settings = try fetchShoppingListSettings()
        return PortableHousehold(
            household: household, recipes: recipes, categories: categories,
            shoppingItems: shoppingItems, members: members, meals: meals,
            aisleOrder: settings.aisleOrder, aisleCustomizations: settings.aisleCustomizations,
            measurementDecisions: try fetchMeasurementDecisions()
        )
    }

    func migrationSnapshot() throws -> StoreState {
        try database.transaction(readOnly: true) { try loadCompleteState() }
    }

    private func loadCompleteState() throws -> StoreState {
        let metadata = try readMetadata()
        let portable = try currentHousehold().map(readPortableHousehold)
        let analyses = try fetchRecipePlanningAnalyses()

        var revisions: [EntityID: [RecipeRevision]] = [:]
        try database.query("SELECT recipe_id, payload FROM recipe_revisions ORDER BY sequence") { statement in
            guard let rawID = statement.text(at: 0), let payload = statement.data(at: 1) else {
                throw DomainError.storage("A recipe revision is unreadable.")
            }
            revisions[try Self.parseID(rawID), default: []].append(
                try JSONDecoder.storage.decode(RecipeRevision.self, from: payload)
            )
        }
        let conflicts = try readIDSet(table: "conflicting_recipes", column: "recipe_id")
        let batchIDs = try readIDSet(table: "shopping_batch_ids", column: "id")
        let importRunIDs = try readIDSet(table: "import_run_ids", column: "id")
        let applied = try readIDSet(table: "applied_mutations", column: "mutation_id")
        let outbox = try pendingMutations()
        let winning = try readWinningVersions()
        return StoreState(
            deviceID: metadata.deviceID,
            logicalCounter: metadata.logicalCounter,
            household: portable?.household,
            members: Dictionary(uniqueKeysWithValues: (portable?.members ?? []).map { ($0.id, $0) }),
            recipes: Dictionary(uniqueKeysWithValues: (portable?.recipes ?? []).map { ($0.id, $0) }),
            categories: Dictionary(uniqueKeysWithValues: (portable?.categories ?? []).map { ($0.id, $0) }),
            recipePlanningAnalyses: Dictionary(uniqueKeysWithValues: analyses.map { ($0.id, $0) }),
            shoppingItems: Dictionary(uniqueKeysWithValues: (portable?.shoppingItems ?? []).map { ($0.id, $0) }),
            meals: Dictionary(uniqueKeysWithValues: (portable?.meals ?? []).map { ($0.id, $0) }),
            aisleOrder: portable?.aisleOrder ?? Aisle.defaultOrder,
            aisleCustomizations: portable?.aisleCustomizations ?? [:],
            measurementDecisions: portable?.measurementDecisions ?? [:],
            recipeRevisions: revisions,
            conflictingRecipeIDs: conflicts,
            batchIDs: batchIDs,
            importRunIDs: importRunIDs,
            outbox: outbox,
            appliedMutationIDs: applied,
            winningVersions: winning
        )
    }

    private func replaceAll(with state: StoreState) throws {
        try database.transaction { try replaceAllInTransaction(with: state) }
    }

    private func replaceAllInTransaction(with state: StoreState) throws {
        for table in [
            "recipe_search", "recipe_search_short", "recipe_categories", "recipe_photos", "recipe_revisions",
            "recipe_original_documents", "recipe_planning_analyses",
            "conflicting_recipes", "shopping_batch_ids", "import_run_ids", "outbox",
            "applied_mutations", "winning_versions", "measurement_decisions", "aisle_customizations", "aisle_order",
            "meals", "shopping_items", "recipes", "categories", "household_members", "household", "metadata"
        ] {
            try database.execute("DELETE FROM \(table)")
        }
        try database.execute(
            "INSERT INTO metadata(singleton, schema_version, device_id, logical_counter) VALUES(1, ?, ?, ?)",
            bind: { statement in
                try statement.bind(Int64(SQLiteSchema.currentVersion), at: 1)
                try statement.bind(Self.id(state.deviceID), at: 2)
                try statement.bind(state.logicalCounter, at: 3)
            }
        )
        if let household = state.household { try upsertHousehold(household) }
        for member in state.members.values { try upsertHouseholdMember(member) }
        // Parent links are intentionally not foreign-key constrained because
        // remote category mutations can arrive out of order.
        for category in state.categories.values { try upsertCategory(category) }
        for recipe in state.recipes.values { try upsertRecipe(recipe) }
        for analysis in state.recipePlanningAnalyses.values { try upsertRecipePlanningAnalysis(analysis) }
        for item in state.shoppingItems.values { try upsertShoppingItem(item) }
        for meal in state.meals.values { try upsertMeal(meal) }
        try replaceShoppingListSettings(ShoppingListSettings(
            aisleOrder: state.aisleOrder,
            aisleCustomizations: state.aisleCustomizations
        ))
        for decision in state.measurementDecisions.values { try upsertMeasurementDecision(decision) }
        for values in state.recipeRevisions.values { for revision in values { try insertRevision(revision) } }
        for id in state.conflictingRecipeIDs { try insertID(table: "conflicting_recipes", column: "recipe_id", id: id) }
        for id in state.batchIDs { try insertID(table: "shopping_batch_ids", column: "id", id: id) }
        for id in state.importRunIDs { try insertID(table: "import_run_ids", column: "id", id: id) }
        for mutation in state.outbox { try insertOutbox(mutation) }
        for id in state.appliedMutationIDs { try insertAppliedMutation(id) }
        for (key, version) in state.winningVersions {
            let parts = key.split(separator: ":", maxSplits: 1).map(String.init)
            guard parts.count == 2, let kind = Mutation.EntityKind(rawValue: parts[0]),
                  let id = EntityID(uuidString: parts[1]) else {
                throw DomainError.storage("A synchronization version key is invalid.")
            }
            try upsertWinningVersion(kind: kind, id: id, version: version)
        }
    }

    // MARK: - Row mapping

    private static let householdSelect = "SELECT id, name, default_list_id, created_at FROM household"
    private static let householdMemberSelect = """
        SELECT id, household_id, cloud_identity, name, updated_at, is_deleted FROM household_members
        """
    private static let recipeSelect = """
        SELECT r.id, r.household_id, r.revision_id, r.name, r.description_text,
               r.raw_ingredients, r.directions, r.notes, r.nutrition_text, r.servings_text,
               r.prep_time_text, r.cook_time_text, r.total_time_text, r.difficulty_text,
               r.rating, r.source_name, r.source_url, r.created_at, r.updated_at,
               r.is_deleted, r.external_id
        """
    private static let recipePlanningAnalysisSelect = """
        SELECT id, household_id, recipe_id, analysis_revision_id, input_fingerprint,
               analysis_version, preparation_minutes, cooking_minutes, rationale,
               dinner_suitability, dinner_suitability_rationale, analyzed_at
        FROM recipe_planning_analyses
        """
    private static let categorySelect = """
        SELECT id, household_id, revision_id, name, parent_id, sort_position,
               created_at, updated_at, is_deleted FROM categories
        """
    private static let shoppingSelect = """
        SELECT id, household_id, list_id, batch_id, recipe_id, recipe_name_snapshot,
               raw_text, display_text, source_line_index, multiplier_text, aisle,
               purchased, created_at, updated_at, is_deleted FROM shopping_items
        """
    private static let mealSelect = """
        SELECT id, household_id, revision_id, date_key, slot, position, recipe_id,
               recipe_title_snapshot, multiplier_text, notes, created_at, updated_at,
               is_deleted FROM meals
        """
    private static let measurementSelect = """
        SELECT ingredient_identity, kind, grams_per_cup_text, conversion_kind,
               milliliters_per_cup_text, profile_id FROM measurement_decisions
        """
    private static let mutationSelect = """
        SELECT mutation_id, household_id, entity_kind, entity_id, field_group, payload,
               logical_counter, device_id, created_at, schema_version
        """

    private static func readHousehold(_ statement: SQLiteStatement) throws -> Household {
        guard let id = statement.text(at: 0), let name = statement.text(at: 1),
              let listID = statement.text(at: 2) else {
            throw DomainError.storage("A saved household is incomplete.")
        }
        return Household(
            id: try parseID(id),
            name: name,
            defaultListID: try parseID(listID),
            createdAt: Date(timeIntervalSince1970: statement.double(at: 3))
        )
    }

    private static func readHouseholdMember(_ statement: SQLiteStatement) throws -> HouseholdMember {
        guard let id = statement.text(at: 0), let householdID = statement.text(at: 1),
              let identity = statement.text(at: 2), let name = statement.text(at: 3) else {
            throw DomainError.storage("A household member row is incomplete.")
        }
        var value = HouseholdMember(
            householdID: try parseID(householdID),
            cloudIdentity: identity,
            name: name,
            updatedAt: Date(timeIntervalSince1970: statement.double(at: 4)),
            isDeleted: statement.int64(at: 5) != 0
        )
        value.id = try parseID(id)
        return value
    }

    private static func readRecipeBase(_ statement: SQLiteStatement) throws -> Recipe {
        guard let id = statement.text(at: 0), let householdID = statement.text(at: 1),
              let revisionID = statement.text(at: 2), let name = statement.text(at: 3),
              let description = statement.text(at: 4), let ingredients = statement.text(at: 5),
              let directions = statement.text(at: 6), let notes = statement.text(at: 7),
              let nutrition = statement.text(at: 8), let servings = statement.text(at: 9),
              let prep = statement.text(at: 10), let cook = statement.text(at: 11),
              let total = statement.text(at: 12), let difficulty = statement.text(at: 13),
              let sourceName = statement.text(at: 15) else {
            throw DomainError.storage("A saved recipe is incomplete.")
        }
        return Recipe(
            id: try parseID(id),
            householdID: try parseID(householdID),
            revisionID: try parseID(revisionID),
            name: name,
            descriptionText: description,
            rawIngredients: ingredients,
            directions: directions,
            notes: notes,
            nutritionText: nutrition,
            servingsText: servings,
            prepTimeText: prep,
            cookTimeText: cook,
            totalTimeText: total,
            difficultyText: difficulty,
            rating: Int(statement.int64(at: 14)),
            sourceName: sourceName,
            sourceURL: statement.text(at: 16).flatMap(URL.init(string:)),
            createdAt: Date(timeIntervalSince1970: statement.double(at: 17)),
            updatedAt: Date(timeIntervalSince1970: statement.double(at: 18)),
            isDeleted: statement.int64(at: 19) != 0,
            externalID: statement.text(at: 20)
        )
    }

    private static func readRecipePlanningAnalysis(
        _ statement: SQLiteStatement
    ) throws -> RecipePlanningAnalysis {
        guard let id = statement.text(at: 0),
              let householdID = statement.text(at: 1),
              let recipeID = statement.text(at: 2),
              let analysisRevisionID = statement.text(at: 3),
              let inputFingerprint = statement.text(at: 4),
              let rationale = statement.text(at: 8),
              let dinnerSuitabilityRationale = statement.text(at: 10) else {
            throw DomainError.storage("A saved recipe planning analysis is incomplete.")
        }
        var value = RecipePlanningAnalysis(
            householdID: try parseID(householdID),
            recipeID: try parseID(recipeID),
            analysisRevisionID: try parseID(analysisRevisionID),
            inputFingerprint: inputFingerprint,
            analysisVersion: Int(statement.int64(at: 5)),
            preparationMinutes: Int(statement.int64(at: 6)),
            cookingMinutes: Int(statement.int64(at: 7)),
            rationale: rationale,
            dinnerSuitability: statement.text(at: 9).flatMap(DinnerSuitability.init(rawValue:)),
            dinnerSuitabilityRationale: dinnerSuitabilityRationale,
            analyzedAt: Date(timeIntervalSince1970: statement.double(at: 11))
        )
        value.id = try parseID(id)
        return value
    }

    private static func readCategory(_ statement: SQLiteStatement) throws -> RecipeCategory {
        guard let id = statement.text(at: 0), let householdID = statement.text(at: 1),
              let revisionID = statement.text(at: 2), let name = statement.text(at: 3) else {
            throw DomainError.storage("A saved category is incomplete.")
        }
        return RecipeCategory(
            id: try parseID(id),
            householdID: try parseID(householdID),
            revisionID: try parseID(revisionID),
            name: name,
            parentID: try statement.text(at: 4).map(parseID),
            sortPosition: statement.int64(at: 5),
            createdAt: Date(timeIntervalSince1970: statement.double(at: 6)),
            updatedAt: Date(timeIntervalSince1970: statement.double(at: 7)),
            isDeleted: statement.int64(at: 8) != 0
        )
    }

    private static func readShoppingItem(_ statement: SQLiteStatement) throws -> ShoppingItem {
        guard let id = statement.text(at: 0), let householdID = statement.text(at: 1),
              let listID = statement.text(at: 2), let batchID = statement.text(at: 3),
              let rawText = statement.text(at: 6), let displayText = statement.text(at: 7),
              let multiplier = statement.text(at: 9), let aisleRaw = statement.text(at: 10),
              let aisle = Aisle(rawValue: aisleRaw) else {
            throw DomainError.storage("A saved shopping item is incomplete.")
        }
        return ShoppingItem(
            id: try parseID(id),
            householdID: try parseID(householdID),
            listID: try parseID(listID),
            batchID: try parseID(batchID),
            recipeID: try statement.text(at: 4).map(parseID),
            recipeNameSnapshot: statement.text(at: 5),
            rawText: rawText,
            displayText: displayText,
            sourceLineIndex: statement.isNull(at: 8) ? nil : Int(statement.int64(at: 8)),
            multiplier: try parseDecimal(multiplier),
            aisle: aisle,
            purchased: statement.int64(at: 11) != 0,
            createdAt: Date(timeIntervalSince1970: statement.double(at: 12)),
            updatedAt: Date(timeIntervalSince1970: statement.double(at: 13)),
            isDeleted: statement.int64(at: 14) != 0
        )
    }

    private static func readMeal(_ statement: SQLiteStatement) throws -> MealEntry {
        guard let id = statement.text(at: 0), let householdID = statement.text(at: 1),
              let revisionID = statement.text(at: 2), let slotRaw = statement.text(at: 4),
              let slot = MealSlot(rawValue: slotRaw), let title = statement.text(at: 7),
              let multiplier = statement.text(at: 8), let notes = statement.text(at: 9) else {
            throw DomainError.storage("A saved meal is incomplete.")
        }
        return MealEntry(
            id: try parseID(id),
            householdID: try parseID(householdID),
            revisionID: try parseID(revisionID),
            date: try localDate(from: statement.int64(at: 3)),
            slot: slot,
            position: statement.int64(at: 5),
            recipeID: try statement.text(at: 6).map(parseID),
            recipeTitleSnapshot: title,
            multiplier: try parseDecimal(multiplier),
            notes: notes,
            createdAt: Date(timeIntervalSince1970: statement.double(at: 10)),
            updatedAt: Date(timeIntervalSince1970: statement.double(at: 11)),
            isDeleted: statement.int64(at: 12) != 0
        )
    }

    private static func readMeasurementDecision(
        _ statement: SQLiteStatement
    ) throws -> CupWeightDecision {
        guard let identity = statement.text(at: 0), let kindRaw = statement.text(at: 1),
              let kind = CupWeightDecisionKind(rawValue: kindRaw) else {
            throw DomainError.storage("A saved measurement decision is incomplete.")
        }
        let conversionKind: IngredientCupConversionKind?
        if let raw = statement.text(at: 3) {
            guard let parsed = IngredientCupConversionKind(rawValue: raw) else {
                throw DomainError.storage("A saved measurement conversion kind is invalid.")
            }
            conversionKind = parsed
        } else { conversionKind = nil }
        return CupWeightDecision(
            ingredientIdentity: identity,
            kind: kind,
            gramsPerCup: try statement.text(at: 2).map(parseDecimal),
            conversionKind: conversionKind,
            millilitersPerCup: try statement.text(at: 4).map(parseDecimal),
            profileID: statement.text(at: 5)
        )
    }

    private static func readMutation(_ statement: SQLiteStatement) throws -> Mutation {
        guard let id = statement.text(at: 0), let householdID = statement.text(at: 1),
              let kindRaw = statement.text(at: 2), let kind = Mutation.EntityKind(rawValue: kindRaw),
              let entityID = statement.text(at: 3), let field = statement.text(at: 4),
              let payload = statement.data(at: 5), let deviceID = statement.text(at: 7) else {
            throw DomainError.storage("A saved synchronization mutation is incomplete.")
        }
        return Mutation(
            id: try parseID(id),
            householdID: try parseID(householdID),
            entityKind: kind,
            entityID: try parseID(entityID),
            fieldGroup: field,
            payload: payload,
            logicalCounter: statement.int64(at: 6),
            deviceID: try parseID(deviceID),
            createdAt: Date(timeIntervalSince1970: statement.double(at: 8)),
            schemaVersion: Int(statement.int64(at: 9))
        )
    }

    private static func bindRecipe(_ value: Recipe, to statement: SQLiteStatement) throws {
        let values: [String?] = [
            id(value.id), id(value.householdID), id(value.revisionID), value.name,
            value.descriptionText, value.rawIngredients, value.directions, value.notes,
            value.nutritionText, value.servingsText, value.prepTimeText, value.cookTimeText,
            value.totalTimeText, value.difficultyText
        ]
        for (offset, item) in values.enumerated() { try bindOptional(item, to: statement, at: Int32(offset + 1)) }
        try statement.bind(Int64(value.rating), at: 15)
        try statement.bind(value.sourceName, at: 16)
        try bindOptional(value.sourceURL?.absoluteString, to: statement, at: 17)
        try statement.bind(normalizedSearchText(value.name), at: 18)
        try statement.bind(value.createdAt.timeIntervalSince1970, at: 19)
        try statement.bind(value.updatedAt.timeIntervalSince1970, at: 20)
        try statement.bind(Int64(value.isDeleted ? 1 : 0), at: 21)
        try bindOptional(value.externalID, to: statement, at: 22)
    }

    private static func bindShoppingItem(_ value: ShoppingItem, to statement: SQLiteStatement) throws {
        try statement.bind(id(value.id), at: 1)
        try statement.bind(id(value.householdID), at: 2)
        try statement.bind(id(value.listID), at: 3)
        try statement.bind(id(value.batchID), at: 4)
        try bindOptional(value.recipeID.map(id), to: statement, at: 5)
        try bindOptional(value.recipeNameSnapshot, to: statement, at: 6)
        try statement.bind(value.rawText, at: 7)
        try statement.bind(value.displayText, at: 8)
        try statement.bind(ingredientIdentity(value.displayText), at: 9)
        if let index = value.sourceLineIndex { try statement.bind(Int64(index), at: 10) }
        else { try statement.bindNull(at: 10) }
        try statement.bind(decimalString(value.multiplier), at: 11)
        try statement.bind(value.aisle.rawValue, at: 12)
        try statement.bind(Int64(value.purchased ? 1 : 0), at: 13)
        try statement.bind(value.createdAt.timeIntervalSince1970, at: 14)
        try statement.bind(value.updatedAt.timeIntervalSince1970, at: 15)
        try statement.bind(Int64(value.isDeleted ? 1 : 0), at: 16)
    }

    private static func bindMeal(_ value: MealEntry, to statement: SQLiteStatement) throws {
        try statement.bind(id(value.id), at: 1)
        try statement.bind(id(value.householdID), at: 2)
        try statement.bind(id(value.revisionID), at: 3)
        try statement.bind(dateKey(value.date), at: 4)
        try statement.bind(value.slot.rawValue, at: 5)
        guard let slotOrder = MealSlot.allCases.firstIndex(of: value.slot) else {
            throw DomainError.storage("A meal slot has no stable order.")
        }
        try statement.bind(Int64(slotOrder), at: 6)
        try statement.bind(value.position, at: 7)
        try bindOptional(value.recipeID.map(id), to: statement, at: 8)
        try statement.bind(value.recipeTitleSnapshot, at: 9)
        try statement.bind(decimalString(value.multiplier), at: 10)
        try statement.bind(value.notes, at: 11)
        try statement.bind(value.createdAt.timeIntervalSince1970, at: 12)
        try statement.bind(value.updatedAt.timeIntervalSince1970, at: 13)
        try statement.bind(Int64(value.isDeleted ? 1 : 0), at: 14)
    }

    // MARK: - Scalar and value helpers

    private func scalarCount(
        _ sql: String,
        bind: ((SQLiteStatement) throws -> Void)? = nil
    ) throws -> Int {
        var result = 0
        try database.query(sql, bind: bind) { result = Int($0.int64(at: 0)) }
        return result
    }

    private func containsID(table: String, column: String, id: EntityID) throws -> Bool {
        try scalarCount(
            "SELECT COUNT(*) FROM \(table) WHERE \(column) = ?",
            bind: { try $0.bind(Self.id(id), at: 1) }
        ) > 0
    }

    private func insertID(table: String, column: String, id: EntityID) throws {
        try database.execute(
            "INSERT OR IGNORE INTO \(table)(\(column)) VALUES(?)",
            bind: { try $0.bind(Self.id(id), at: 1) }
        )
    }

    private func readIDSet(table: String, column: String) throws -> Set<EntityID> {
        var result = Set<EntityID>()
        try database.query("SELECT \(column) FROM \(table)") { statement in
            guard let raw = statement.text(at: 0) else { throw DomainError.storage("A saved identifier is missing.") }
            result.insert(try Self.parseID(raw))
        }
        return result
    }

    private static func id(_ value: EntityID) -> String { value.uuidString.lowercased() }

    private static func parseID(_ value: String) throws -> EntityID {
        guard let id = EntityID(uuidString: value) else {
            throw DomainError.storage("The local database contains an invalid identifier.")
        }
        return id
    }

    private static func decimalString(_ value: Decimal) -> String {
        NSDecimalNumber(decimal: value).stringValue
    }

    private static func parseDecimal(_ value: String) throws -> Decimal {
        guard let parsed = Decimal(string: value, locale: Locale(identifier: "en_US_POSIX")) else {
            throw DomainError.storage("The local database contains an invalid decimal value.")
        }
        return parsed
    }

    private static func bindOptional(
        _ value: String?,
        to statement: SQLiteStatement,
        at index: Int32
    ) throws {
        if let value { try statement.bind(value, at: index) }
        else { try statement.bindNull(at: index) }
    }

    private static func dateKey(_ value: LocalDate) -> Int64 {
        Int64(value.year * 10_000 + value.month * 100 + value.day)
    }

    private static func localDate(from value: Int64) throws -> LocalDate {
        try LocalDate(
            year: Int(value / 10_000),
            month: Int((value / 100) % 100),
            day: Int(value % 100)
        )
    }

    private static func normalizedSearchText(_ value: String) -> String {
        normalizedRecipeSearchText(value)
    }

    private static func ftsPhrase(_ value: String) -> String {
        "\"\(value.replacingOccurrences(of: "\"", with: "\"\""))\""
    }

    private static func ingredientIdentity(_ text: String) -> String {
        IngredientMeasurementParser.parse(text)?.normalizedIngredientIdentity ?? shoppingIdentity(text)
    }

    private static func shoppingIdentity(_ text: String) -> String {
        let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
        let withoutAmount = folded.replacingOccurrences(
            of: #"^\s*[\d¼½¾⅓⅔.,/]+\s*(g|kg|ml|l|el|tl|stück|stuck|dose|packung|pkg)?\s*"#,
            with: "",
            options: .regularExpression
        )
        return withoutAmount.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func sortRecipes(_ values: [Recipe], by sort: RecipeSort) -> [Recipe] {
        values.sorted {
            switch sort {
            case .name:
                $0.name.localizedStandardCompare($1.name) == .orderedAscending
            case .newest:
                $0.createdAt > $1.createdAt
            case .rating:
                $0.rating == $1.rating
                    ? $0.name.localizedStandardCompare($1.name) == .orderedAscending
                    : $0.rating > $1.rating
            }
        }
    }

    private static func measurementDecisionID(_ identity: String) -> EntityID {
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

    private static func applyFileProtection(to url: URL) {
#if os(iOS)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        try? FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
            ofItemAtPath: url.path
        )
#endif
    }
}

private struct SQLiteMeasurementDecisionDeletion: Codable {
    let ingredientIdentity: String
}

private extension Array {
    func chunked(maximumCount: Int) -> [[Element]] {
        guard maximumCount > 0 else { return [self] }
        return stride(from: 0, to: count, by: maximumCount).map {
            Array(self[$0..<Swift.min($0 + maximumCount, count)])
        }
    }
}



