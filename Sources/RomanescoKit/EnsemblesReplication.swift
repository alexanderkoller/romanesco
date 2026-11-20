import Foundation
@preconcurrency import CoreData
@preconcurrency import CloudKit
import CryptoKit
import os
import Ensembles
import EnsemblesCloudKit

/// Keep one instance alive for every open, cloud-enabled store, including while offline.
/// The ensemble captures local saves between calls to synchronize().
public actor EnsemblesReplication {
    public enum SynchronizationProgress: Sendable {
        case attaching(Double)
        case synchronizing(Double)
    }

    private let repository: CoreDataRecipeRepository
    private let householdID: UUID
    private let backend: any CloudFileSystem
    private let ensemble: CoreDataEnsemble
    private let delegate: Delegate
    private let attachmentMarker: URL
    private let recoveryMarker: URL
    private let isOwner: Bool
    private var lastVerifiedCount: Int?
    private let recoveryWitness: @Sendable (Int, Bool) async throws -> Void
    private let prepare: @Sendable () async throws -> Void
    private var running = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    private final class Delegate: CoreDataEnsembleDelegate, Sendable {
        let householdID: String
        let rejected = OSAllocatedUnfairLock(initialState: false)
        let hasGlobalIdentifierSource = true

        init(householdID: UUID) { self.householdID = householdID.uuidString }

        func coreDataEnsemble(_ ensemble: CoreDataEnsemble, globalIdentifiersForManagedObjects objects: [NSManagedObject]) -> [String] {
            objects.map(CoreDataRecipeRepository.globalIdentifier(for:))
        }

        func coreDataEnsemble(_ ensemble: CoreDataEnsemble, shouldSaveMergedChangesIn context: NSManagedObjectContext,
                              reparationContext: NSManagedObjectContext) -> Bool {
            let valid = context.performAndWait {
                context.insertedObjects.union(context.updatedObjects).allSatisfy { validIncomingRow($0) }
                    && context.deletedObjects.allSatisfy { $0.entity.name != CollectionEntity.household.rawValue }
            }
            if !valid { rejected.withLock { $0 = true } }
            return valid
        }

        private func validIncomingRow(_ row: NSManagedObject) -> Bool {
            guard let name = row.entity.name, let entity = CollectionEntity(rawValue: name),
                  let key = row.value(forKey: "stableID") as? String else { return false }
            switch entity {
            case .household:
                return key == householdID && (row.value(forKey: entity.field("id")) as? String) == householdID
            case .member, .recipe, .category, .shopping, .meal:
                return (row.value(forKey: entity.field("householdID")) as? String) == householdID
                    && (row.value(forKey: entity.field("id")) as? String) == key && UUID(uuidString: key) != nil
            case .photo:
                guard let data = row.value(forKey: "bytes") as? Data, sha256(data) == key else { return false }
                return (try? validateJPEGData(data)) != nil
            case .decision:
                return (row.value(forKey: entity.field("ingredientIdentity")) as? String) == key
            case .settings: return UUID(uuidString: key) != nil
            case .analysis, .local, .revisions: return false
            }
        }
    }

    public init(repository: CoreDataRecipeRepository, route: HouseholdCloudRoute,
                containerIdentifier: String, environment: String) throws {
        let backend = try EnsemblesHouseholdSharingService.fileSystem(for: route, containerIdentifier: containerIdentifier)
        let container = backend.container
        try self.init(repository: repository, route: route, environment: environment + containerIdentifier, backend: backend,
            recoveryWitness: { localCount, canPublish in
                try await EnsemblesRecoveryWitness.check(backend: backend, localCount: localCount, canPublish: canPublish)
            }) {
            try await CloudKitMutationTransport.ensureDatabaseChangeSubscription(
                in: container.database(with: route.database.cloudKitScope),
                namespace: environment, target: route.database
            )
        }
    }

    init(repository: CoreDataRecipeRepository, route: HouseholdCloudRoute, environment: String,
         backend: any CloudFileSystem,
         recoveryWitness: @escaping @Sendable (Int, Bool) async throws -> Void = { _, _ in },
         prepare: @escaping @Sendable () async throws -> Void = {}) throws {
        self.repository = repository
        householdID = route.householdID
        self.prepare = prepare
        self.recoveryWitness = recoveryWitness
        isOwner = route.role == .owner
        self.backend = backend
        let store = repository.storeURL
        let key = [store.lastPathComponent, environment, route.database.rawValue,
                   route.ownerRecordName, route.zoneName].joined(separator: "\u{0}")
        let namespace = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        let root = store.deletingLastPathComponent().appendingPathComponent("Ensembles", isDirectory: true)
            .appendingPathComponent(namespace, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        attachmentMarker = root.appendingPathComponent("attached-v1")
        recoveryMarker = root.appendingPathComponent("awaiting-initial-recovery-v1")
        let model = CoreDataRecipeRepository.managedObjectModel()
        guard let ensemble = CoreDataEnsemble(
            ensembleIdentifier: route.householdID.uuidString, persistentStoreURL: store,
            managedObjectModel: model, managedObjectModels: [model], cloudFileSystem: backend,
            localDataRootDirectoryURL: root
        ) else { throw DomainError.storage("Could not open the synchronization history.") }
        self.ensemble = ensemble
        delegate = Delegate(householdID: route.householdID)
        ensemble.delegate = delegate
    }

    deinit { ensemble.dismantle() }

    public func synchronize(progress: (@Sendable (SynchronizationProgress) -> Void)? = nil) async throws {
        // A request made while the previous pass is uploading may include a newer
        // local save. Give it a pass of its own before returning success.
        if running {
            await withCheckedContinuation { waiters.append($0) }
        } else { running = true }
        defer {
            if waiters.isEmpty { running = false }
            else { waiters.removeFirst().resume() }
        }
        let observer = progress.map { report in
            NotificationCenter.default.addObserver(
                forName: .coreDataEnsembleDidMakeProgressWithActivity, object: ensemble, queue: nil
            ) { notification in
                guard let value = notification.userInfo?[EnsembleNotificationKey.progressFraction] as? NSNumber,
                      (0...1).contains(value.doubleValue) else { return }
                let activity = notification.userInfo?[EnsembleNotificationKey.ensembleActivity]
                let kind = (activity as? EnsembleActivity)
                    ?? (activity as? NSNumber).flatMap { EnsembleActivity(rawValue: $0.uintValue) }
                switch kind {
                case .attaching: report(.attaching(value.doubleValue))
                case .syncing: report(.synchronizing(value.doubleValue))
                default: break
                }
            }
        }
        defer {
            if let observer { NotificationCenter.default.removeObserver(observer) }
        }
        try Task.checkCancellation()
        let localID = try await repository.currentHousehold()?.id
        guard localID == nil || localID == householdID else { throw DomainError.conflict }
        try await prepare()
        if !ensemble.isAttached {
            progress?(.attaching(0))
            // Reattaching an existing store as a new replica can discard edits made after a
            // forced detach. Preserve the store for recovery instead of silently reseeding.
            guard !FileManager.default.fileExists(atPath: attachmentMarker.path) else {
                throw DomainError.storage("Synchronization history is unavailable. The local collection has been preserved.")
            }
            if localID == nil {
                try await backend.connect()
                let collections = try await CoreDataEnsemble.retrieveEnsembleIdentifiers(from: backend)
                guard collections.contains(householdID.uuidString) else { throw DomainError.cloudBootstrapUnavailable }
                // Persist before attaching. A partial import may already contain a household on the retry.
                try Data().write(to: recoveryMarker, options: .atomic)
            } else {
                try repository.verifySynchronizedCollection(householdID: householdID)
            }
            try await ensemble.attachPersistentStore(seedPolicy: localID == nil ? .excludeLocalData : .mergeAllData)
        }
        if !FileManager.default.fileExists(atPath: attachmentMarker.path) {
            try Data().write(to: attachmentMarker, options: .atomic)
        }
        delegate.rejected.withLock { $0 = false }
        progress?(.synchronizing(0))
        try await ensemble.sync()
        guard !delegate.rejected.withLock({ $0 }) else { throw DomainError.accessDenied }
        try repository.verifySynchronizedCollection(householdID: householdID)
        let recovering = FileManager.default.fileExists(atPath: recoveryMarker.path)
        let count = try repository.storedRecipeCount(householdID: householdID)
        if recovering || (isOwner && lastVerifiedCount != count) {
            try await recoveryWitness(count, isOwner && !recovering)
            if recovering { try FileManager.default.removeItem(at: recoveryMarker) }
            lastVerifiedCount = recovering && isOwner ? nil : count
        }
    }
}

extension CoreDataRecipeRepository {
    fileprivate func storedRecipeCount(householdID: UUID) throws -> Int {
        try storage.transaction {
            let request = NSFetchRequest<NSFetchRequestResult>(entityName: CollectionEntity.recipe.rawValue)
            request.predicate = NSPredicate(format: "v_householdID == %@", householdID.uuidString)
            return try storage.context.count(for: request)
        }
    }
}

/// Recovery evidence lives on the existing CKShare, independently of the event files.
/// Recipes are soft deleted; imports merge, and replacing an entire library uses a new store/route.
enum EnsemblesRecoveryWitness {
    private static let countKey = "romanescoRecipeCountV1"

    static func needsPublication(knownCount: Int?, localCount: Int, canPublish: Bool) throws -> Bool {
        guard let knownCount else {
            guard canPublish else { throw DomainError.cloudBootstrapUnavailable }
            return true
        }
        guard knownCount >= 0, localCount >= knownCount else { throw DomainError.cloudBootstrapUnavailable }
        return canPublish && localCount > knownCount
    }

    static func check(backend: CloudKitFileSystem, localCount: Int, canPublish: Bool) async throws {
        guard let listed = try await backend.retrieveShare(), listed.recordID.zoneID == backend.recordZoneID else {
            throw DomainError.cloudBootstrapUnavailable
        }
        for attempt in 1...2 {
            // Read the server record on each attempt. The framework may retain a cached CKShare.
            guard let share = try await backend.database.record(for: listed.recordID) as? CKShare else {
                throw DomainError.cloudBootstrapUnavailable
            }
            let value = share[countKey]
            guard value == nil || value is NSNumber else { throw DomainError.cloudBootstrapUnavailable }
            let known = (value as? NSNumber)?.intValue
            guard try needsPublication(knownCount: known, localCount: localCount, canPublish: canPublish) else { return }
            share[countKey] = NSNumber(value: localCount)
            do {
                _ = try await backend.database.save(share)
                return
            } catch let error as CKError where error.code == .serverRecordChanged && attempt == 1 {
                continue
            }
        }
    }
}
