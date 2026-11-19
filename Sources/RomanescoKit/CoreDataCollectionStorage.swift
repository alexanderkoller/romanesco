import CoreData
import Foundation

/// One fresh context snapshot per command; a remote merge racing a write causes
/// an optimistic-lock error instead of overwriting the imported fields.
final class CoreDataCollectionStorage: @unchecked Sendable {
    let coordinator: NSPersistentStoreCoordinator
    let context: NSManagedObjectContext

    init(url: URL) throws {
        coordinator = NSPersistentStoreCoordinator(managedObjectModel: CoreDataRecipeRepository.managedObjectModel())
        _ = try coordinator.addPersistentStore(type: .sqlite, at: url, options: [
            NSMigratePersistentStoresAutomaticallyOption: true, NSInferMappingModelAutomaticallyOption: true
        ])
        context = NSManagedObjectContext(concurrencyType: .privateQueueConcurrencyType)
        context.persistentStoreCoordinator = coordinator
        context.undoManager = nil
    }

    // Only accessed on the managed context queue.
    private var readOnlyForCutover = false

    func setReadOnlyForCutover(_ readOnly: Bool) { context.performAndWait { readOnlyForCutover = readOnly } }

    func transaction<T>(_ operation: @Sendable () throws -> T) throws -> T {
        try context.performAndWait {
            context.reset()
            try context.setQueryGenerationFrom(.current)
            defer { context.reset() }
            let result = try operation()
            if context.hasChanges {
                guard !readOnlyForCutover else { throw DomainError.conflict }
                try context.save()
            }
            return result
        }
    }

    func rows(_ entity: CollectionEntity, _ predicate: NSPredicate? = nil) throws -> [NSManagedObject] {
        let request = NSFetchRequest<NSManagedObject>(entityName: entity.rawValue)
        request.predicate = predicate
        return try context.fetch(request)
    }

    func find(_ entity: CollectionEntity, _ key: String) throws -> NSManagedObject? {
        let found = try rows(entity, NSPredicate(format: "stableID == %@", key))
        guard found.count <= 1 else { throw DomainError.storage("Duplicate \(entity.rawValue) identity.") }
        return found.first
    }

    func object(_ entity: CollectionEntity, _ key: String) throws -> NSManagedObject {
        if let found = try find(entity, key) { return found }
        let row = NSEntityDescription.insertNewObject(forEntityName: entity.rawValue, into: context)
        row.setValue(key, forKey: "stableID")
        return row
    }

    func local<T: Decodable>(_ type: T.Type, _ entity: CollectionEntity, key: String) throws -> T? {
        guard let row = try find(entity, key) else { return nil }
        guard let data = row.value(forKey: "payload") as? Data else { throw DomainError.storage("Invalid local record.") }
        return try PropertyListDecoder().decode(type, from: data)
    }

    func saveLocal<T: Encodable>(_ value: T, _ entity: CollectionEntity, key: String) throws {
        let row = try object(entity, key)
        let data = try PropertyListEncoder().encode(value)
        row.setValue(data, forKey: "payload")
    }

    func values<T: Decodable>(_ type: T.Type, _ entity: CollectionEntity, predicate: NSPredicate? = nil) throws -> [T] {
        try rows(entity, predicate).map { try ManagedFields.read(type, entity: entity, row: $0) }
    }

    func load(_ sections: Set<CollectionEntity>, key: UUID? = nil, includingLegacy: Bool = false) throws -> StoreState {
        let predicate = key.map { NSPredicate(format: "stableID == %@", $0.uuidString) }
        var state = StoreState.empty()
        state.recordsLegacyMutations = false
        func domain<T: Identifiable & Decodable>(_ type: T.Type, _ entity: CollectionEntity) throws -> [UUID: T] where T.ID == UUID {
            var result: [UUID: T] = [:]
            for row in try rows(entity, predicate) {
                let value = try ManagedFields.read(type, entity: entity, row: row)
                guard row.value(forKey: "stableID") as? String == value.id.uuidString,
                      result.updateValue(value, forKey: value.id) == nil else { throw DomainError.storage("Invalid \(entity.rawValue) identity.") }
            }
            return result
        }
        for section in sections {
            switch section {
            case .household:
                let households = try values(Household.self, .household)
                guard households.count <= 1 else { throw DomainError.storage("Multiple households in collection.") }
                state.household = households.first
            case .member: state.members = try domain(HouseholdMember.self, .member)
            case .category: state.categories = try domain(RecipeCategory.self, .category)
            case .recipe: state.recipes = try domain(Recipe.self, .recipe)
            case .shopping: state.shoppingItems = try domain(ShoppingItem.self, .shopping)
            case .meal: state.meals = try domain(MealEntry.self, .meal)
            case .settings:
                let settings = try values(ShoppingListSettings.self, .settings)
                guard settings.count <= 1 else { throw DomainError.storage("Multiple settings in collection.") }
                if let value = settings.first {
                    state.aisleOrder = value.aisleOrder
                    state.aisleCustomizations = value.aisleCustomizations
                }
            case .decision:
                for decision in try values(CupWeightDecision.self, .decision) {
                    guard state.measurementDecisions.updateValue(decision, forKey: decision.ingredientIdentity) == nil else {
                        throw DomainError.storage("Duplicate ingredient decision.")
                    }
                }
            case .analysis, .revisions:
                let localFilter = section == .analysis ? key.map { NSPredicate(format: "stableID == %@", RecipePlanningAnalysis.stableID(for: $0).uuidString) } : predicate
                for row in try rows(section, localFilter) {
                    guard let key = row.value(forKey: "stableID") as? String, let id = UUID(uuidString: key),
                          let data = row.value(forKey: "payload") as? Data else { throw DomainError.storage("Invalid local record.") }
                    if section == .analysis {
                        state.recipePlanningAnalyses[id] = try PropertyListDecoder().decode(RecipePlanningAnalysis.self, from: data)
                    } else {
                        state.recipeRevisions[id] = try PropertyListDecoder().decode([RecipeRevision].self, from: data)
                    }
                }
            case .local:
                try local(Ledger.self, .local, key: "ledger")?.apply(to: &state)
                if includingLegacy || sections == Self.sections {
                    try local(LegacyLog.self, .local, key: "legacy-log")?.apply(to: &state)
                }
            case .photo: break
            }
        }
        return state
    }

    static let sections = Set(CollectionEntity.allCases).subtracting([.photo])
    func persist(_ state: StoreState, from old: StoreState, sections: Set<CollectionEntity>) throws {
        func update<K: Hashable, V: Equatable>(_ before: [K: V], _ after: [K: V], _ entity: CollectionEntity,
                                                 id: (K) -> String, write: (V, String) throws -> Void) throws {
            for key in before.keys where after[key] == nil {
                if let row = try find(entity, id(key)) { context.delete(row) }
            }
            for (key, value) in after where before[key] != value { try write(value, id(key)) }
        }
        func domain<T: Encodable & Equatable>(_ before: [UUID: T], _ after: [UUID: T], _ entity: CollectionEntity) throws {
            try update(before, after, entity, id: \.uuidString) { value, key in
                try ManagedFields.write(value, entity: entity, row: object(entity, key))
            }
        }
        func singleton<V>(_ value: V?, _ id: UUID?) -> [UUID: V] {
            guard let id, let value else { return [:] }
            return [id: value]
        }
        for entity in sections {
            switch entity {
            case .household: try domain(singleton(old.household, old.household?.id), singleton(state.household, state.household?.id), entity)
            case .member: try domain(old.members, state.members, entity)
            case .recipe: try domain(old.recipes, state.recipes, entity)
            case .category: try domain(old.categories, state.categories, entity)
            case .shopping: try domain(old.shoppingItems, state.shoppingItems, entity)
            case .meal: try domain(old.meals, state.meals, entity)
            case .settings:
                try domain(singleton(old.shoppingListSettings, old.household?.defaultListID),
                           singleton(state.shoppingListSettings, state.household?.defaultListID), entity)
            case .decision:
                try update(old.measurementDecisions, state.measurementDecisions, entity, id: { $0 }) { value, key in
                    try ManagedFields.write(value, entity: entity, row: object(entity, key))
                }
            case .revisions:
                try update(old.recipeRevisions, state.recipeRevisions, entity, id: \.uuidString) { try saveLocal($0, entity, key: $1) }
            case .analysis:
                try update(old.recipePlanningAnalyses, state.recipePlanningAnalyses, entity, id: \.uuidString) { try saveLocal($0, entity, key: $1) }
            case .local:
                let ledger = Ledger(state)
                if ledger != Ledger(old) { try saveLocal(ledger, .local, key: "ledger") }
                let legacy = LegacyLog(state)
                if legacy != LegacyLog(old) { try saveLocal(legacy, .local, key: "legacy-log") }
            case .photo: break
            }
        }
    }

    // The initial migration copies the legacy ledger, including outstanding operations.
    // New writes only update domain state. Ensembles captures the actual context save.
    private struct Ledger: Codable, Equatable {
        var deviceID: UUID
        var counter: Int64
        var conflicts: Set<UUID>
        var batches: Set<UUID>
        var imports: Set<UUID>
        init(_ state: StoreState) {
            deviceID = state.deviceID; counter = state.logicalCounter
            conflicts = state.conflictingRecipeIDs; batches = state.batchIDs; imports = state.importRunIDs
        }
        func apply(to state: inout StoreState) {
            state.deviceID = deviceID; state.logicalCounter = counter
            state.conflictingRecipeIDs = conflicts; state.batchIDs = batches; state.importRunIDs = imports
        }
    }

    /// Read only for legacy cutover and recovery, never for normal library refresh.
    private struct LegacyLog: Codable, Equatable {
        let outbox: [Mutation]
        let applied: Set<UUID>
        let versions: [String: MutationVersion]
        init(_ state: StoreState) {
            outbox = state.outbox; applied = state.appliedMutationIDs; versions = state.winningVersions
        }
        func apply(to state: inout StoreState) {
            state.outbox = outbox; state.appliedMutationIDs = applied; state.winningVersions = versions
        }
    }
}
