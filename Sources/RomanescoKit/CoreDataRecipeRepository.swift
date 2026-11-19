import CoreData
import Darwin
import Foundation

public final class CoreDataRecipeRepository: RecipeRepository, PhotoAssetStore, @unchecked Sendable {
    public let storeURL: URL
    let storage: CoreDataCollectionStorage

    public static func managedObjectModel() -> NSManagedObjectModel {
        let model = NSManagedObjectModel()
        model.versionIdentifiers = ["RomanescoCollection1"]
        model.entities = CollectionEntity.allCases.map { $0.description() }
        return model
    }

    public static func globalIdentifier(for object: NSManagedObject) -> String {
        // Identifiers have entity scope even when two domain UUIDs coincide.
        "\(object.entity.name!):\(object.value(forKey: "stableID") as! String)"
    }

    public static func applicationRepository(storeIdentifier: String? = nil, reset: Bool = false, mustExist: Bool = false) throws -> CoreDataRecipeRepository {
        var root = try ApplicationStorageDirectory.applicationSupportRoot()
        if let storeIdentifier {
            let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
            let name = String(storeIdentifier.unicodeScalars.map { allowed.contains($0) ? Character(String($0)) : "-" })
            guard !name.isEmpty, name.count <= 100 else { throw DomainError.validation("Invalid UI test store identifier.") }
            root = root.appendingPathComponent("UITests").appendingPathComponent(name)
        }
        let directory = root.appendingPathComponent("Ensembles")
        if reset && storeIdentifier != nil && FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.removeItem(at: directory)
        }
        return try CoreDataRecipeRepository(storeURL: directory.appendingPathComponent("collection.sqlite"),
            legacyURL: reset && storeIdentifier != nil ? nil : root.appendingPathComponent("store-v2.sqlite"), mustExist: mustExist)
    }

    public init(storeURL: URL, legacyURL: URL? = nil, mustExist: Bool = false) throws {
        self.storeURL = storeURL
        try FileManager.default.createDirectory(at: storeURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Coordinate initialization across independent repository instances and processes.
        // The lock file persists; closing its descriptor releases the lock after a crash.
        let lockURL = storeURL.appendingPathExtension("initialization-lock")
        let descriptor = open(lockURL.path, O_RDWR | O_CREAT | O_CLOEXEC, S_IRUSR | S_IWUSR)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { close(descriptor) }
        guard flock(descriptor, LOCK_EX) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        if mustExist && !FileManager.default.fileExists(atPath: storeURL.path) {
            throw DomainError.storage("The selected collection database is missing.")
        }
        storage = try CoreDataCollectionStorage(url: storeURL)
        if try storage.transaction({ try storage.find(.local, "initialized-v1") != nil }) { return }
        guard !mustExist else { throw DomainError.storage("The selected collection is not a verified store.") }
        // An unmarked destination may be an interrupted migration. Only a verified
        // destination is allowed to supersede the original store.
        var migratableState = StoreState.empty()
        let fm = FileManager.default
        var assetsDirectory: URL?
        if let legacyURL, fm.fileExists(atPath: legacyURL.path) {
            let legacy = try SQLiteRepositoryStorage(databaseURL: legacyURL)
            guard try legacy.integrityCheck() else { throw DomainError.storage("Legacy database integrity check failed.") }
            migratableState = try legacy.migrationSnapshot()
            assetsDirectory = legacyURL.deletingLastPathComponent().appendingPathComponent("Assets")
        }
        migratableState.recordsLegacyMutations = false
        let source = migratableState
        if assetsDirectory == nil {
            try storage.transaction {
                for entity in CollectionEntity.allCases where try !storage.rows(entity).isEmpty {
                    throw DomainError.storage("An incomplete migration needs its original store to recover.")
                }
                try storage.persist(source, from: .empty(), sections: [.local])
                try storage.saveLocal(["version": 1], .local, key: "initialized-v1")
            }
            return
        }
        let required = try source.household.map { _ in try PortableHouseholdCodec.validateState(source.portableExport()) } ?? []
        let sections = CoreDataCollectionStorage.sections
        try storage.transaction {
            for entity in CollectionEntity.allCases {
                let existing = try storage.rows(entity)
                for row in existing { storage.context.delete(row) }
            }
            storage.context.processPendingChanges()
            try storage.persist(source, from: .empty(), sections: sections)
        }
        var copied = Set<String>()
        if let assetsDirectory, fm.fileExists(atPath: assetsDirectory.path) {
            for url in try fm.contentsOfDirectory(at: assetsDirectory, includingPropertiesForKeys: nil) where url.pathExtension == "jpg" {
                let hash = url.deletingPathExtension().lastPathComponent
                let bytes = try Data(contentsOf: url, options: .mappedIfSafe)
                try storage.transaction { try putPhoto(bytes, hash: hash) }
                copied.insert(hash)
            }
        }
        guard required.isSubset(of: copied) else { throw DomainError.storage("Legacy collection is missing referenced photos.") }
        let copiedHashes = copied
        try storage.transaction {
            let verified = try storage.load(sections)
            guard verified == source else { throw DomainError.storage("Migrated collection differs from the original.") }
            for hash in copiedHashes { _ = try verifiedPhoto(hash) }
            try storage.saveLocal(["version": 1], .local, key: "initialized-v1")
        }
    }

    /// A second device may join the owner's already uploaded collection. Restore
    /// this installation's private history without posting its older shared fields.
    public func preserveLocalHistory(fromLegacyURL url: URL) throws {
        guard FileManager.default.fileExists(atPath: url.path) else { throw DomainError.notFound }
        let legacy = try SQLiteRepositoryStorage(databaseURL: url)
        try preserveLocalHistory(legacy.migrationSnapshot())
    }

    public func preserveLocalHistory(from source: CoreDataRecipeRepository) throws {
        if source.storeURL.standardizedFileURL == storeURL.standardizedFileURL { return }
        let snapshot = try source.storage.transaction {
            try source.storage.load([.household, .recipe, .analysis, .revisions, .local], includingLegacy: true)
        }
        try preserveLocalHistory(snapshot)
    }

    private func preserveLocalHistory(_ source: StoreState) throws {
        try storage.transaction {
            let sections: Set<CollectionEntity> = [.household, .analysis, .revisions, .local]
            let old = try storage.load(sections, includingLegacy: true)
            guard let household = source.household, old.household?.id == household.id else {
                throw DomainError.accessDenied
            }
            var combined = old
            combined.deviceID = source.deviceID
            combined.logicalCounter = max(old.logicalCounter, source.logicalCounter)
            combined.importRunIDs.formUnion(source.importRunIDs)
            combined.batchIDs.formUnion(source.batchIDs)
            combined.conflictingRecipeIDs.formUnion(source.conflictingRecipeIDs)
            combined.appliedMutationIDs.formUnion(source.appliedMutationIDs)
            let knownMutations = Set(old.outbox.map(\.id))
            combined.outbox += source.outbox.filter { !knownMutations.contains($0.id) }
            combined.winningVersions.merge(source.winningVersions, uniquingKeysWith: max)
            combined.recipePlanningAnalyses.merge(source.recipePlanningAnalyses) { current, _ in current }
            for (recipeID, history) in source.recipeRevisions {
                let known = Set((combined.recipeRevisions[recipeID] ?? []).map(\.id))
                let added = history.filter { !known.contains($0.id) }
                combined.recipeRevisions[recipeID, default: []].insert(contentsOf: added, at: 0)
            }
            try storage.persist(combined, from: old, sections: sections)
            for recipe in source.recipes.values {
                guard let archived = recipe.originalJSON,
                      let row = try storage.find(.recipe, recipe.id.uuidString),
                      row.value(forKey: "v_originalJSON") == nil else { continue }
                let field = try PropertyListSerialization.data(fromPropertyList: [archived], format: .binary, options: 0)
                row.setValue(field, forKey: "v_originalJSON")
            }
        }
    }

    public func setReadOnlyForCutover(_ readOnly: Bool) { storage.setReadOnlyForCutover(readOnly) }

    public func verifySynchronizedCollection(householdID: UUID) throws {
        try storage.transaction {
            let state = try storage.load([.household, .member, .category, .recipe, .shopping, .meal, .decision, .settings])
            guard state.household?.id == householdID else { throw DomainError.storage("Expected collection is missing.") }
            for hash in try PortableHouseholdCodec.validateState(state.portableExport()) { _ = try verifiedPhoto(hash) }
        }
    }

    private func verifiedPhoto(_ hash: String) throws -> Data {
        guard let data = try storage.find(.photo, hash)?.value(forKey: "bytes") as? Data,
              sha256(data) == hash else { throw DomainError.storage("Collection photo is missing or invalid.") }
        return data
    }

    private func putPhoto(_ bytes: Data, hash: String) throws {
        try validateJPEGData(bytes)
        guard sha256(bytes) == hash else { throw DomainError.validation("A photo failed its integrity check.") }
        let row = try storage.object(.photo, hash)
        if row.value(forKey: "bytes") as? Data != bytes { row.setValue(bytes, forKey: "bytes") }
    }

    public func saveJPEG(_ data: Data) async throws -> String {
        let hash = sha256(data)
        try storage.transaction { try putPhoto(data, hash: hash) }
        return hash
    }
    public func saveJPEGBatch(_ assets: [String: Data]) async throws {
        try storage.transaction { for (hash, bytes) in assets { try putPhoto(bytes, hash: hash) } }
    }
    public func data(for hash: String) async throws -> Data? {
        try storage.transaction {
            guard try storage.find(.photo, hash) != nil else { return nil }
            return try verifiedPhoto(hash)
        }
    }
    public func existingHashes(_ hashes: Set<String>) async throws -> Set<String> {
        try storage.transaction {
            let request = NSFetchRequest<NSDictionary>(entityName: CollectionEntity.photo.rawValue)
            request.resultType = .dictionaryResultType
            request.propertiesToFetch = ["stableID"]
            request.predicate = NSPredicate(format: "stableID IN %@", Array(hashes))
            return Set(try storage.context.fetch(request).compactMap { $0["stableID"] as? String })
        }
    }
    public func removeAll() async throws {
        try storage.transaction { for row in try storage.rows(.photo) { storage.context.delete(row) } }
    }

    func read<T>(_ sections: Set<CollectionEntity>, key: UUID? = nil, _ body: @Sendable (StoreState) throws -> T) throws -> T {
        try storage.transaction { try body(storage.load(sections, key: key)) }
    }
    func change<T>(_ sections: Set<CollectionEntity>, key: UUID? = nil, _ body: @Sendable (inout StoreState) throws -> T) throws -> T {
        try storage.transaction {
            let old = try storage.load(sections, key: key)
            var state = old
            let value = try body(&state)
            try storage.persist(state, from: old, sections: sections)
            return value
        }
    }
}
