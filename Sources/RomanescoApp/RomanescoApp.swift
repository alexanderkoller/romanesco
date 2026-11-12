import SwiftUI
import UIKit
import RomanescoKit
@preconcurrency import CloudKit

private struct AppRuntimeConfiguration: Sendable {
    var uiTestStoreID: String?
    var resetUITestStore: Bool
    var uiTestSeed: String?
    var uiTestPrivateNetworkErrorHost: String?
    var uiTestParticipants: Bool
    var uiTestShareReplacementWarning: Bool
    var uiTestCloudAvailable: Bool
    var disableCloud: Bool

    static var current: AppRuntimeConfiguration {
        let environment = ProcessInfo.processInfo.environment
        let storeID = environment["ROMANESCO_UI_TEST_STORE_ID"]?.trimmingCharacters(in: .whitespacesAndNewlines)
        return AppRuntimeConfiguration(
            uiTestStoreID: storeID?.isEmpty == false ? storeID : nil,
            resetUITestStore: environment["ROMANESCO_UI_TEST_RESET"] == "1",
            uiTestSeed: environment["ROMANESCO_UI_TEST_SEED"]?.lowercased(),
            uiTestPrivateNetworkErrorHost: environment["ROMANESCO_UI_TEST_PRIVATE_NETWORK_ERROR_HOST"],
            uiTestParticipants: environment["ROMANESCO_UI_TEST_PARTICIPANTS"] == "1",
            uiTestShareReplacementWarning: environment["ROMANESCO_UI_TEST_SHARE_REPLACEMENT_WARNING"] == "1",
            uiTestCloudAvailable: environment["ROMANESCO_UI_TEST_CLOUD_MODE"] == "available",
            disableCloud: environment["ROMANESCO_DISABLE_CLOUD"] == "1" || storeID?.isEmpty == false
        )
    }
}

struct PaprikaImportReport: Sendable {
    let result: ImportCommitResult
    let warningCount: Int
}

private enum AppFileLimits {
    static let maximumPortableBackupBytes = 256 * 1_024 * 1_024
    static let maximumPortableAssetBytes = 96 * 1_024 * 1_024
    static let maximumPaprikaImportBytes = 128 * 1_024 * 1_024
}

private enum SecurityScopedFileReader {
    static func read(_ url: URL, maximumBytes: Int) async throws -> Data {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        return try await Task.detached(priority: .userInitiated) {
            let values = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            guard values.isRegularFile != false else {
                throw DomainError.validation("The selected item is not a regular file.")
            }
            if let fileSize = values.fileSize, fileSize > maximumBytes {
                throw DomainError.validation("The selected file is too large to import safely.")
            }
            // Materialize the bytes while the security-scoped access is active.
            // A mapped Data could fault pages only after that access has ended.
            let data = try Data(contentsOf: url)
            guard data.count <= maximumBytes else {
                throw DomainError.validation("The selected file is too large to import safely.")
            }
            return data
        }.value
    }
}

@main
struct RomanescoApp: App {
    @UIApplicationDelegateAdaptor(RomanescoAppDelegate.self) private var appDelegate
    @StateObject private var model = AppModel()
    var body: some Scene {
        WindowGroup {
            RootView().environmentObject(model).task {
                await model.start()
                CloudShareAcceptanceBridge.handler = { metadata in
                    Task { await model.receiveCloudShareInvitation(metadata) }
                }
            }
        }
    }
}

struct PendingCloudShareAcceptance: Identifiable {
    let id = UUID()
    let existingCollectionName: String
}

@MainActor
final class AppModel: ObservableObject {
    @Published var household: Household?
    @Published var householdMembers: [HouseholdMember] = []
    @Published var cloudParticipants: [HouseholdCloudParticipant] = []
    @Published var recipes: [Recipe] = []
    @Published var categories: [RecipeCategory] = []
    @Published var shoppingItems: [ShoppingItem] = []
    @Published var aisleOrder: [Aisle] = Aisle.defaultOrder
    @Published var measurementDecisions: [String: CupWeightDecision] = [:]
    @Published var cupWeightInferences: [String: IngredientCupWeightInference] = [:]
    @Published private(set) var cupInferenceDiagnostics: [CupInferenceDiagnosticRecord] = []
    @Published var meals: [MealEntry] = []
    @Published var query = RecipeQuery()
    @Published var errorMessage: String?
    @Published var storageFailureMessage: String?
    @Published var isBusy = false
    @Published private(set) var isStarting = true
    @Published private(set) var lastSuccessfulCloudSyncAt: Date? = nil
    @Published private(set) var cloudStatus = HouseholdShareStatus(state: .localOnly)
    @Published var pendingCloudShareAcceptance: PendingCloudShareAcceptance?
    @Published private(set) var isAcceptingCloudShare = false
    private(set) var repository: any RecipeRepository
    let clipboardImporter = ClipboardImportService()
    private(set) var photoStore: any PhotoAssetStore
    private(set) var sharingService: (any HouseholdSharingService)?
    private var syncCoordinator: SyncCoordinator?
    private var mutationTransport: (any MutationTransport)?
    private var cloudAssets: (any CloudPhotoAssetTransport)?
    private let cloudConfigurationStore: HouseholdCloudConfigurationStore
    private let ubiquitousCloudStore: NSUbiquitousKeyValueStore?
    private var ubiquitousConfigurationObserver: NSObjectProtocol?
    private let cloudReplacementAttemptDefaultsKey = "Romanesco.HouseholdReplacementAttempt"
    private let cloudContainerIdentifier = "iCloud.de.akoller.saffron"
    private let opensApplicationStore: Bool
    private let runtimeConfiguration: AppRuntimeConfiguration
    private var hasStarted = false
    private var backgroundRefreshTask: Task<Void, Never>?
    private var backgroundRefreshRequested = false
    private var mealRefreshGeneration = 0
    private let cupWeightInferrer: any CupWeightInferring
    private var pendingCupWeightInferences: Set<String> = []
    private var pendingCloudShareMetadata: CKShare.Metadata?

    init(repository: (any RecipeRepository)? = nil, photoStore: (any PhotoAssetStore)? = nil,
         sharingService: (any HouseholdSharingService)? = nil,
         mutationTransport: (any MutationTransport)? = nil,
         cloudAssets: (any CloudPhotoAssetTransport)? = nil,
         cupWeightInferrer: (any CupWeightInferring)? = nil) {
        let runtimeConfiguration = AppRuntimeConfiguration.current
        self.runtimeConfiguration = runtimeConfiguration
        self.opensApplicationStore = repository == nil
        self.repository = repository ?? InMemoryRepository()
        self.photoStore = photoStore ?? InMemoryPhotoAssetStore()
        self.cupWeightInferrer = cupWeightInferrer ?? AppleIntelligenceCupWeightInferrer()
        let useUbiquitousConfiguration = sharingService == nil
            && repository == nil
            && !runtimeConfiguration.disableCloud
#if ROMANESCO_LOCAL_ONLY
        let ubiquitousStore: NSUbiquitousKeyValueStore? = nil
#else
        let ubiquitousStore = useUbiquitousConfiguration ? NSUbiquitousKeyValueStore.default : nil
#endif
        self.ubiquitousCloudStore = ubiquitousStore
        self.cloudConfigurationStore = HouseholdCloudConfigurationStore(
            local: UserDefaults.standard,
            shared: ubiquitousStore
        )
        if let sharingService {
            self.sharingService = sharingService
            self.mutationTransport = mutationTransport
            self.syncCoordinator = mutationTransport.map { SyncCoordinator(repository: self.repository, transport: $0) }
            self.cloudAssets = cloudAssets
        } else if runtimeConfiguration.uiTestCloudAvailable {
            let service = InMemoryHouseholdSharingService()
            let transport = InMemoryMutationTransport()
            self.sharingService = service
            self.mutationTransport = transport
            self.syncCoordinator = SyncCoordinator(repository: self.repository, transport: transport)
            self.cloudAssets = InMemoryCloudPhotoAssetTransport()
        }
#if !targetEnvironment(simulator) && !ROMANESCO_LOCAL_ONLY
        if sharingService == nil, repository == nil, !runtimeConfiguration.disableCloud {
            let service = CloudKitHouseholdSharingService(containerIdentifier: cloudContainerIdentifier)
            self.sharingService = service
            let transport = CloudKitMutationTransport(containerIdentifier: cloudContainerIdentifier, routes: service)
            self.mutationTransport = transport
            self.syncCoordinator = SyncCoordinator(repository: self.repository, transport: transport)
            self.cloudAssets = try? CloudKitPhotoAssetTransport(containerIdentifier: cloudContainerIdentifier, routes: service)
        }
#endif
    }

    var uiTestPrivateNetworkErrorMessage: String? {
        guard runtimeConfiguration.uiTestStoreID != nil,
              let host = runtimeConfiguration.uiTestPrivateNetworkErrorHost else { return nil }
        return RomanescoLocalization.errorMessage(DomainError.privateNetworkURL(host))
    }
    var uiTestCloudInvitationURL: URL? {
        runtimeConfiguration.uiTestParticipants
            ? URL(string: "https://www.icloud.com/share/romanesco-ui-test")
            : nil
    }
    func start() async {
        guard !hasStarted else { return }
        hasStarted = true
        resetUITestPreferencesIfNeeded()
        MeasurementPreferenceDefaults.initializeMissingOrInvalidValues()
        if opensApplicationStore {
            do {
                let configuration = runtimeConfiguration
                let services = try await Task.detached(priority: .userInitiated) {
                    let repository = try LocalRepository.applicationRepository(
                        storeIdentifier: configuration.uiTestStoreID,
                        reset: configuration.resetUITestStore
                    )
                    let photos = try FilePhotoAssetStore.applicationStore(
                        storeIdentifier: configuration.uiTestStoreID,
                        reset: configuration.resetUITestStore
                    )
                    return (repository, photos)
                }.value
                repository = services.0
                photoStore = services.1
                rebuildSyncCoordinator()
            } catch {
                storageFailureMessage = RomanescoLocalization.errorMessage(error)
                repository = UnavailableRepository(message: error.localizedDescription)
                photoStore = UnavailablePhotoStore(message: error.localizedDescription)
                isStarting = false
                return
            }
        }
        await seedUITestStoreIfNeeded()
        await reloadLocalProjections()
        await migrateLegacyMeasurementDecisionsIfNeeded()
        if runtimeConfiguration.uiTestShareReplacementWarning, let household {
            pendingCloudShareAcceptance = PendingCloudShareAcceptance(
                existingCollectionName: household.name
            )
        }
        ubiquitousCloudStore?.synchronize()
        await restoreCloudConfigurationIfPresent(preferShared: true)
        observeUbiquitousCloudConfiguration()
        await resumePendingHouseholdReplacementIfNeeded()
        isStarting = false
        if persistedHouseholdReplacementAttempt() == nil {
            scheduleBackgroundRefresh()
        }
    }

    func retryPersistentStore() async {
        do {
            let configuration = runtimeConfiguration
            let services = try await Task.detached(priority: .userInitiated) {
                let repository = try LocalRepository.applicationRepository(
                    storeIdentifier: configuration.uiTestStoreID,
                    reset: false
                )
                return (repository, try FilePhotoAssetStore.applicationStore(
                    storeIdentifier: configuration.uiTestStoreID,
                    reset: false
                ))
            }.value
            repository = services.0
            photoStore = services.1
            rebuildSyncCoordinator()
            storageFailureMessage = nil
            errorMessage = nil
            await reload()
        } catch {
            storageFailureMessage = error.localizedDescription
            show(error)
        }
    }
    func reload() async {
        await reloadLocalProjections()
        scheduleBackgroundRefresh()
    }

    private func reloadLocalProjections() async {
        do {
            household = try await repository.currentHousehold()
            householdMembers = try await repository.fetchHouseholdMembers()
            restoreLastSuccessfulCloudSync(for: household?.id)
            recipes = try await repository.fetchRecipes(query: query)
            categories = try await repository.fetchCategories()
            shoppingItems = try await repository.fetchShoppingItems()
            aisleOrder = try await repository.fetchAisleOrder()
            measurementDecisions = try await repository.fetchMeasurementDecisions()
            let today = LocalDate(Date())
            let calendar = Calendar(identifier: .iso8601)
            let startDate = calendar.date(byAdding: .day, value: -35, to: today.date) ?? today.date
            let endDate = calendar.date(byAdding: .day, value: 70, to: today.date) ?? today.date
            meals = try await repository.fetchMeals(from: LocalDate(startDate), through: LocalDate(endDate))
        } catch { show(error) }
    }
    private func migrateLegacyMeasurementDecisionsIfNeeded() async {
        guard let serialized = UserDefaults.standard.string(forKey: CupWeightDecisionStorage.key) else { return }
        let legacy = CupWeightDecisionStorage.decode(serialized)
        guard !legacy.isEmpty else {
            UserDefaults.standard.removeObject(forKey: CupWeightDecisionStorage.key)
            return
        }
        do {
            for decision in legacy.values { _ = try await repository.saveMeasurementDecision(decision) }
            measurementDecisions = try await repository.fetchMeasurementDecisions()
            UserDefaults.standard.removeObject(forKey: CupWeightDecisionStorage.key)
            scheduleBackgroundRefresh()
        } catch { show(error) }
    }
    func createHousehold(name: String) async {
        do {
            household = try await repository.createHousehold(name: name)
            await reload()
        } catch { show(error) }
    }
    func refreshRecipes() async {
        do { recipes = try await repository.fetchRecipes(query: query) } catch { show(error) }
    }
    private func refreshShoppingItemsAfterMutation() async {
        do { shoppingItems = try await repository.fetchShoppingItems() }
        catch { show(error) }
        scheduleBackgroundRefresh()
    }
    func save(_ recipe: Recipe, expectedRevision: UUID?) async -> Bool {
        do {
            let materialized = try await clipboardImporter.materializeRemotePhotos(in: recipe)
            try await photoStore.saveJPEGBatch(materialized.assets)
            let saved = try await repository.saveRecipe(materialized.recipe, expectedRevision: expectedRevision)
            await reloadLocalProjections()
            schedulePhotoUploadAndRefresh([saved])
            return true
        }
        catch { show(error); return false }
    }
    func delete(_ recipe: Recipe) async { do { try await repository.deleteRecipe(id: recipe.id); await reload() } catch { show(error) } }
    @discardableResult
    func save(_ category: RecipeCategory) async -> Bool {
        do { _ = try await repository.saveCategory(category); await reload(); return true }
        catch { show(error); return false }
    }
    @discardableResult
    func delete(_ category: RecipeCategory) async -> Bool {
        do { try await repository.deleteCategory(id: category.id); await reload(); return true }
        catch { show(error); return false }
    }
    func addManual(_ text: String) async -> Bool {
        do {
            _ = try await repository.addManualShoppingItem(text)
            await refreshShoppingItemsAfterMutation()
            return true
        } catch { show(error); return false }
    }
    func save(_ item: ShoppingItem) async {
        do {
            _ = try await repository.saveShoppingItem(item)
            await refreshShoppingItemsAfterMutation()
        } catch { show(error) }
    }
    func setPurchased(_ items: [ShoppingItem], purchased: Bool) async {
        do {
            let updated = items.map { item in var value = item; value.purchased = purchased; return value }
            _ = try await repository.saveShoppingItems(updated)
            await refreshShoppingItemsAfterMutation()
        } catch { show(error) }
    }
    func move(_ items: [ShoppingItem], to aisle: Aisle) async {
        do {
            let updated = items.map { item in var value = item; value.aisle = aisle; return value }
            _ = try await repository.saveShoppingItems(updated)
            await refreshShoppingItemsAfterMutation()
        } catch { show(error) }
    }
    func delete(_ item: ShoppingItem) async {
        do {
            try await repository.deleteShoppingItem(id: item.id)
            await refreshShoppingItemsAfterMutation()
        } catch { show(error) }
    }
    @discardableResult
    func clearPurchased() async -> [ShoppingItem]? {
        let cleared = shoppingItems.filter(\.purchased)
        do {
            try await repository.clearPurchased(itemIDs: Set(cleared.map(\.id)))
            await refreshShoppingItemsAfterMutation()
            return cleared
        } catch { show(error); return nil }
    }
    @discardableResult
    func restoreShoppingItems(_ items: [ShoppingItem]) async -> Bool {
        do {
            let restored = items.map { item in var value = item; value.isDeleted = false; return value }
            _ = try await repository.saveShoppingItems(restored)
            await refreshShoppingItemsAfterMutation()
            return true
        } catch { show(error); return false }
    }
    func saveAisleOrder(_ order: [Aisle]) async {
        do {
            aisleOrder = try await repository.saveAisleOrder(order)
            scheduleBackgroundRefresh()
        }
        catch { show(error) }
    }
    func saveMeasurementDecision(_ decision: CupWeightDecision) async {
        do {
            let saved = try await repository.saveMeasurementDecision(decision)
            measurementDecisions[saved.ingredientIdentity] = saved
            cupWeightInferences.removeValue(forKey: saved.ingredientIdentity)
            scheduleBackgroundRefresh()
        } catch { show(error) }
    }

    func inferCupWeights(inIngredientLines lines: [IngredientLine]) async {
        await inferCupWeights(inRawLines: lines.filter { !$0.isHeading }.map(\.rawText))
    }

    func inferCupWeights(inRawLines lines: [String]) async {
        var candidates: [(identity: String, text: String)] = []
        var seen: Set<String> = []
        for line in lines {
            guard let measurement = IngredientMeasurementParser.parse(line),
                  measurement.unit == .cup,
                  IngredientCupWeightTable.match(for: measurement.normalizedIngredientIdentity) == nil,
                  IngredientLiquidVolumeTable.profile(for: measurement.normalizedIngredientIdentity) == nil else {
                continue
            }
            let identity = measurement.normalizedIngredientIdentity
            guard measurementDecisions[identity] == nil,
                  cupWeightInferences[identity] == nil,
                  !pendingCupWeightInferences.contains(identity),
                  seen.insert(identity).inserted else { continue }
            candidates.append((identity, measurement.ingredientText))
        }

        for candidate in candidates {
            pendingCupWeightInferences.insert(candidate.identity)
            cupWeightInferences[candidate.identity] = IngredientCupDefaultInference.inference(
                ingredientIdentity: candidate.identity,
                ingredientText: candidate.text
            )
            let outcome = await cupWeightInferrer.predict(
                for: candidate.identity,
                ingredientText: candidate.text
            )
            pendingCupWeightInferences.remove(candidate.identity)
            recordCupInferenceDiagnostic(ingredientText: candidate.text, source: .automatic, outcome: outcome)
            if case .predicted(let inference) = outcome,
               measurementDecisions[candidate.identity] == nil {
                cupWeightInferences[candidate.identity] = inference
            }
        }
    }

    func appleIntelligenceAvailability() async -> AppleIntelligenceAvailabilityStatus {
        await cupWeightInferrer.availability()
    }

    @discardableResult
    func diagnoseCupPrediction(for ingredientText: String) async -> CupInferenceDiagnosticRecord? {
        let trimmed = ingredientText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let identity = IngredientMeasurementParser.normalizeIngredientIdentity(trimmed)
        let outcome = await cupWeightInferrer.predict(for: identity, ingredientText: trimmed)
        return recordCupInferenceDiagnostic(ingredientText: trimmed, source: .manual, outcome: outcome)
    }

    @discardableResult
    private func recordCupInferenceDiagnostic(
        ingredientText: String,
        source: CupInferenceDiagnosticSource,
        outcome: CupInferenceDiagnosticOutcome
    ) -> CupInferenceDiagnosticRecord {
        let record = CupInferenceDiagnosticRecord(ingredientText: ingredientText, source: source, outcome: outcome)
        cupInferenceDiagnostics.insert(record, at: 0)
        if cupInferenceDiagnostics.count > 50 {
            cupInferenceDiagnostics.removeLast(cupInferenceDiagnostics.count - 50)
        }
        return record
    }
    func deleteMeasurementDecision(identity: String) async {
        do {
            try await repository.deleteMeasurementDecision(identity: identity)
            measurementDecisions.removeValue(forKey: identity)
            scheduleBackgroundRefresh()
        } catch { show(error) }
    }
    func refreshMeals(from: LocalDate, through: LocalDate) async {
        mealRefreshGeneration &+= 1
        let generation = mealRefreshGeneration
        do {
            let refreshed = try await repository.fetchMeals(from: from, through: through)
            guard generation == mealRefreshGeneration else { return }
            meals = refreshed
        } catch {
            guard generation == mealRefreshGeneration else { return }
            show(error)
        }
    }
    func plannedMealDates(from: LocalDate, through: LocalDate) async -> Set<LocalDate>? {
        do {
            return Set(try await repository.fetchMeals(from: from, through: through).map(\.date))
        } catch {
            show(error)
            return nil
        }
    }
    func nextMealPosition(on date: LocalDate, in slot: MealSlot, excluding id: UUID) async -> Int64? {
        do {
            let meals = try await repository.fetchMeals(from: date, through: date)
            let maximum = meals
                .filter { $0.id != id && $0.slot == slot }
                .map(\.position)
                .max()
            guard let maximum else { return 0 }
            return maximum <= Int64.max - 1_024 ? maximum + 1_024 : maximum
        } catch {
            show(error)
            return nil
        }
    }
    func addToMealPlan(recipe: Recipe, on date: LocalDate, slot: MealSlot, multiplier: Decimal) async -> Bool {
        guard let household else { return false }
        var meal = MealEntry(
            householdID: household.id,
            date: date,
            slot: slot,
            recipeID: recipe.id,
            recipeTitleSnapshot: recipe.name,
            multiplier: multiplier
        )
        guard let position = await nextMealPosition(on: date, in: slot, excluding: meal.id) else { return false }
        meal.position = position
        return await save(meal, expectedRevision: nil)
    }
    func save(_ meal: MealEntry, expectedRevision: UUID?) async -> Bool {
        do {
            let saved = try await repository.saveMeal(meal, expectedRevision: expectedRevision)
            if let index = meals.firstIndex(where: { $0.id == saved.id }) { meals[index] = saved }
            else { meals.append(saved) }
            scheduleBackgroundRefresh()
            return true
        }
        catch { show(error); return false }
    }
    func delete(_ meal: MealEntry) async {
        do {
            try await repository.deleteMeal(id: meal.id)
            meals.removeAll { $0.id == meal.id }
            scheduleBackgroundRefresh()
        } catch { show(error) }
    }
    func deletedRecipes() async -> [Recipe] {
        do { return try await repository.fetchDeletedRecipes() } catch { show(error); return [] }
    }
    func restore(_ recipe: Recipe) async {
        do { _ = try await repository.restoreRecipe(id: recipe.id); await reload() } catch { show(error) }
    }
    func revisions(for recipe: Recipe) async -> [RecipeRevision] {
        do { return try await repository.recipeRevisions(id: recipe.id) } catch { show(error); return [] }
    }
    func conflictingRecipes() async -> [Recipe] {
        do { return try await repository.fetchConflictingRecipes() } catch { show(error); return [] }
    }
    func acknowledgeConflict(_ recipe: Recipe) async {
        do { try await repository.clearRecipeConflict(id: recipe.id) } catch { show(error) }
    }
    func restoreRevision(_ revision: RecipeRevision, over current: Recipe) async {
        var restored = revision.recipe
        restored.id = current.id; restored.householdID = current.householdID; restored.isDeleted = false
        if await save(restored, expectedRevision: current.revisionID) { await acknowledgeConflict(current) }
    }
    func copyRevision(_ revision: RecipeRevision) async {
        guard let household else { return }
        var copy = revision.recipe
        copy.id = UUID(); copy.revisionID = UUID(); copy.householdID = household.id
        copy.name += " (\(RomanescoLocalization.text("recipe.copySuffix", table: "Generated")))"; copy.isDeleted = false; copy.externalID = nil
        _ = await save(copy, expectedRevision: nil)
    }
    func pendingMutationCount() async -> Int {
        do { return try await repository.pendingMutations().count } catch { show(error); return 0 }
    }
    func portableExportData() async -> Data? {
        do {
            var portable = try await repository.exportHousehold()
            var totalAssetBytes = 0
            for hash in Set(portable.recipes.flatMap { $0.photos.map(\.assetHash) }) {
                guard let data = try await photoStore.data(for: hash) else {
                    throw DomainError.storage("Backup abgebrochen: Foto \(hash) fehlt.")
                }
                let (nextTotal, overflow) = totalAssetBytes.addingReportingOverflow(data.count)
                guard !overflow, nextTotal <= AppFileLimits.maximumPortableAssetBytes else {
                    throw DomainError.validation("The photo library is too large to export safely in this backup format.")
                }
                totalAssetBytes = nextTotal
                portable.assets[hash] = data
            }
            let data = try await Task.detached(priority: .userInitiated) {
                try PortableHouseholdCodec.encode(portable)
            }.value
            guard data.count <= AppFileLimits.maximumPortableBackupBytes else {
                throw DomainError.validation("The backup is too large to export safely.")
            }
            return data
        }
        catch { show(error); return nil }
    }
    func preparePortableImport(from url: URL) async -> Data? {
        do {
            let data = try await SecurityScopedFileReader.read(
                url,
                maximumBytes: AppFileLimits.maximumPortableBackupBytes
            )
            _ = try await Task.detached(priority: .userInitiated) {
                try PortableHouseholdCodec.decode(data)
            }.value
            return data
        } catch { show(error); return nil }
    }
    func restorePortableData(_ data: Data) async -> Bool {
        do {
            guard data.count <= AppFileLimits.maximumPortableBackupBytes else {
                throw DomainError.validation("The selected backup is too large to import safely.")
            }
            let portable = try await Task.detached(priority: .userInitiated) {
                try PortableHouseholdCodec.decode(data)
            }.value
            try await photoStore.saveJPEGBatch(portable.assets)
            try await repository.restoreHousehold(portable)
            await reload(); return true
        }
        catch { show(error); return false }
    }
    func restorePortableData(from url: URL) async -> Bool {
        guard let data = await preparePortableImport(from: url) else { return false }
        return await restorePortableData(data)
    }
    func replaceFailedStore(fromPortableBackup data: Data) async -> Bool {
        do {
            guard data.count <= AppFileLimits.maximumPortableBackupBytes else {
                throw DomainError.validation("The selected backup is too large to import safely.")
            }
            let prepared = try await Task.detached(priority: .userInitiated) {
                let portable = try PortableHouseholdCodec.decode(data)
                let recovery = try LocalRepository.recoverApplicationRepository()
                let photos = try FilePhotoAssetStore.applicationStore()
                return (portable, recovery, photos)
            }.value
            let portable = prepared.0
            let recovery = prepared.1
            let recoveredPhotos = prepared.2
            try await recoveredPhotos.saveJPEGBatch(portable.assets)
            try await recovery.repository.restoreHousehold(portable)
            repository = recovery.repository
            photoStore = recoveredPhotos
            rebuildSyncCoordinator()
            storageFailureMessage = nil
            if let backupURL = recovery.backupURL {
                errorMessage = RomanescoLocalization.format(
                    "recovery.restored",
                    table: "Generated",
                    backupURL.lastPathComponent
                )
            }
            await reload()
            return true
        } catch { show(error); return false }
    }
    func replaceFailedStore(fromPortableBackupAt url: URL) async -> Bool {
        do {
            let data = try await SecurityScopedFileReader.read(
                url,
                maximumBytes: AppFileLimits.maximumPortableBackupBytes
            )
            return await replaceFailedStore(fromPortableBackup: data)
        } catch { show(error); return false }
    }
    func savePhotoJPEG(_ data: Data) async -> String? {
        do { return try await photoStore.saveJPEG(data) } catch { show(error); return nil }
    }
    func addIngredients(_ recipe: Recipe, selections: [IngredientSelection], multiplier: Decimal, batchID: UUID) async -> Bool {
        do { _ = try await repository.addIngredients(recipe: recipe, selections: selections, multiplier: multiplier, batchID: batchID); await reload(); return true }
        catch { show(error); return false }
    }
    func importPaprikaJSON(_ data: Data) async -> PaprikaImportReport? {
        guard let household else { return nil }; isBusy = true; defer { isBusy = false }
        do {
            guard data.count <= AppFileLimits.maximumPaprikaImportBytes else {
                throw DomainError.validation("The selected Paprika file is too large to import safely.")
            }
            let library = try await Task.detached { try PaprikaImporter.decodeJSON(data, household: household) }.value
            try await photoStore.saveJPEGBatch(library.photoDataByHash)
            let result = try await repository.importLibrary(
                recipes: library.recipes,
                categories: library.categories,
                runID: importRunID(for: data, householdID: household.id)
            )
            await reloadLocalProjections()
            schedulePhotoUploadAndRefresh(library.recipes)
            return PaprikaImportReport(result: result, warningCount: library.warnings.count)
        } catch { show(error); return nil }
    }
    func importFile(_ data: Data) async -> PaprikaImportReport? {
        guard let household else { return nil }; isBusy = true; defer { isBusy = false }
        do {
            guard data.count <= AppFileLimits.maximumPaprikaImportBytes else {
                throw DomainError.validation("The selected Paprika file is too large to import safely.")
            }
            let library = try await Task.detached {
                data.starts(with: [0x50, 0x4b])
                    ? try PaprikaArchiveImporter.decode(data, household: household)
                    : try PaprikaImporter.decodeJSON(data, household: household)
            }.value
            try await photoStore.saveJPEGBatch(library.photoDataByHash)
            let result = try await repository.importLibrary(
                recipes: library.recipes,
                categories: library.categories,
                runID: importRunID(for: data, householdID: household.id)
            )
            await reloadLocalProjections()
            schedulePhotoUploadAndRefresh(library.recipes)
            return PaprikaImportReport(result: result, warningCount: library.warnings.count)
        } catch { show(error); return nil }
    }
    func importFile(from url: URL) async -> PaprikaImportReport? {
        do {
            let data = try await SecurityScopedFileReader.read(
                url,
                maximumBytes: AppFileLimits.maximumPaprikaImportBytes
            )
            return await importFile(data)
        } catch { show(error); return nil }
    }
    func importPreviewPhotoData(from url: URL) async -> Data? {
        do { return try await clipboardImporter.previewImageData(from: url) }
        catch { show(error); return nil }
    }
    func importClipboard(_ text: String) async throws -> [Recipe] {
        guard let household else { return [] }
        return try await clipboardImporter.prepare(text, householdID: household.id)
    }

    func enablePrivateCloudSync() async -> Bool {
        guard let household, let sharingService, let syncCoordinator else {
            errorMessage = String(localized: "iCloud ist auf diesem Gerät nicht verfügbar.")
            return false
        }
        let route = await sharingService.registerOwner(householdID: household.id)
        persistCloudRoute(route, ownerHasShare: false)
        do {
            try await syncCoordinator.synchronize()
            recordSuccessfulCloudSync(for: household.id)
            _ = await householdShareStatus()
            return true
        } catch {
            errorMessage = RomanescoLocalization.format(
                "error.cloudSync",
                table: "Generated",
                RomanescoLocalization.errorMessage(error)
            )
            return false
        }
    }

    func createHouseholdShare() async -> URL? {
        if runtimeConfiguration.uiTestParticipants {
            return URL(string: "https://www.icloud.com/share/romanesco-ui-test")
        }
        guard let household, let sharingService else { return nil }
        do {
            let invitationTitle = "Open in Romanesco: " + household.name
            let invitation = try await sharingService.createShare(
                householdID: household.id,
                title: invitationTitle
            )
            persistCloudRoute(invitation.route, ownerHasShare: true)
            cloudStatus = HouseholdShareStatus(state: .ownerShared, route: invitation.route)
            if let syncCoordinator {
                try await syncCoordinator.synchronize()
                recordSuccessfulCloudSync(for: household.id)
            }
            _ = await householdShareStatus()
            return invitation.url
        } catch { show(error); return nil }
    }

    func householdShareControllerPreparation() async -> CloudKitShareControllerPreparation? {
        if runtimeConfiguration.uiTestParticipants { return nil }
        guard let household,
              let sharingService = sharingService as? CloudKitHouseholdSharingService else { return nil }
        do { return try await sharingService.controllerPreparation(for: household.id) }
        catch { show(error); return nil }
    }

    func householdShareStatus() async -> HouseholdShareStatus {
        if runtimeConfiguration.uiTestParticipants {
            let value = HouseholdShareStatus(state: .ownerShared, participantCount: 3)
            cloudStatus = value
            return value
        }
        guard let household, let sharingService else {
            let value = HouseholdShareStatus(state: .localOnly)
            cloudStatus = value
            return value
        }
        do {
            var value = try await sharingService.status(for: household.id)
            if let route = value.route, route.role == .owner {
                persistCloudRoute(route, ownerHasShare: value.state == .ownerShared)
            }
            if value.state == .ownerPrivate,
               cloudConfigurationStore.lastSuccessfulSync(for: household.id) == nil {
                value = HouseholdShareStatus(state: .localOnly)
            }
            cloudStatus = value
            return value
        } catch {
            let fallback: HouseholdShareStatus
            if let configuration = cloudConfigurationStore.load(for: household.id) {
                let state = configuration.statusState == .ownerPrivate
                    && cloudConfigurationStore.lastSuccessfulSync(for: household.id) == nil
                    ? HouseholdShareStatus.State.localOnly
                    : configuration.statusState
                fallback = HouseholdShareStatus(state: state, route: configuration.route)
            } else {
                fallback = HouseholdShareStatus(state: .localOnly)
            }
            cloudStatus = fallback
            return fallback
        }
    }

    func refreshHouseholdParticipants() async {
        if runtimeConfiguration.uiTestParticipants {
            cloudParticipants = [
                HouseholdCloudParticipant(cloudIdentity: "ui-owner", suggestedName: "Alex",
                                          role: .owner, state: .accepted, isCurrentUser: true),
                HouseholdCloudParticipant(cloudIdentity: "ui-member-1", suggestedName: "Mara",
                                          role: .member, state: .accepted, isCurrentUser: false),
                HouseholdCloudParticipant(cloudIdentity: "ui-member-2", suggestedName: "Sam",
                                          role: .member, state: .pending, isCurrentUser: false)
            ]
            return
        }
        guard let household, let sharingService else {
            cloudParticipants = []
            return
        }
        do {
            let participants = try await sharingService.participants(for: household.id)
                .filter { $0.state != .removed }
            cloudParticipants = participants
            var existing = Dictionary(uniqueKeysWithValues: householdMembers.map { ($0.cloudIdentity, $0) })
            var createdMember = false
            for participant in participants where existing[participant.cloudIdentity] == nil {
                guard let suggestedName = participant.suggestedName else { continue }
                let member = HouseholdMember(
                    householdID: household.id,
                    cloudIdentity: participant.cloudIdentity,
                    name: suggestedName
                )
                let saved = try await repository.saveHouseholdMember(member)
                existing[saved.cloudIdentity] = saved
                createdMember = true
            }
            householdMembers = try await repository.fetchHouseholdMembers()
            if createdMember { scheduleBackgroundRefresh() }
        } catch {
            // Participant discovery is opportunistic. Keep synchronized aliases
            // available offline and let a later refresh retry CloudKit.
        }
    }

    func saveHouseholdMemberName(for participant: HouseholdCloudParticipant, name: String) async -> Bool {
        guard let household else { return false }
        do {
            let member = HouseholdMember(
                householdID: household.id,
                cloudIdentity: participant.cloudIdentity,
                name: name
            )
            _ = try await repository.saveHouseholdMember(member)
            householdMembers = try await repository.fetchHouseholdMembers()
            scheduleBackgroundRefresh()
            return true
        } catch { show(error); return false }
    }

    func receiveCloudShareInvitation(_ metadata: CKShare.Metadata) async {
        guard let sharingService else { return }
        do {
            let invitedHouseholdID = try await sharingService.invitationHouseholdID(from: metadata)
            if let currentHousehold = try await repository.currentHousehold(),
               currentHousehold.id != invitedHouseholdID {
                pendingCloudShareAcceptance = PendingCloudShareAcceptance(
                    existingCollectionName: currentHousehold.name
                )
                pendingCloudShareMetadata = metadata
                return
            }
            await acceptCloudShare(metadata, replacingExistingCollection: false)
        } catch { show(error) }
    }

    func confirmCloudShareReplacement() {
        guard pendingCloudShareAcceptance != nil,
              let metadata = pendingCloudShareMetadata else { return }
        pendingCloudShareAcceptance = nil
        pendingCloudShareMetadata = nil
        Task { await acceptCloudShare(metadata, replacingExistingCollection: true) }
    }

    func cancelCloudShareReplacement() {
        pendingCloudShareAcceptance = nil
        pendingCloudShareMetadata = nil
    }

    private func acceptCloudShare(
        _ metadata: CKShare.Metadata,
        replacingExistingCollection: Bool
    ) async {
        guard let sharingService, let syncCoordinator else { return }
        guard !isAcceptingCloudShare else { return }
        isAcceptingCloudShare = true
        defer { isAcceptingCloudShare = false }
        do {
            let acceptance = try await sharingService.acceptShare(metadata: metadata)
            if replacingExistingCollection {
                backgroundRefreshTask?.cancel()
                backgroundRefreshTask = nil
                backgroundRefreshRequested = false
                // TODO(sync-reconciliation): replace destructive household replacement with
                // deterministic database reconciliation once merge semantics are defined.
                try await performHouseholdReplacement(
                    HouseholdReplacementAttempt(acceptance: acceptance)
                )
            } else {
                persistCloudRoute(acceptance.route)
                cloudStatus = HouseholdShareStatus(state: .participant, route: acceptance.route)
                try await syncCoordinator.synchronize(householdID: acceptance.householdID)
                recordSuccessfulCloudSync(for: acceptance.householdID)
            }
            await reload()
            _ = await householdShareStatus()
            await refreshHouseholdParticipants()
        } catch { show(error) }
    }

    private func performHouseholdReplacement(
        _ attempt: HouseholdReplacementAttempt
    ) async throws {
        guard let sharingService, let syncCoordinator else { return }
        let repository = repository
        let photoStore = photoStore
        let actions = HouseholdReplacementActions(
            resetLocalData: {
                try await repository.resetForHouseholdReplacement()
            },
            activateRoute: { [weak self] route in
                await sharingService.restore(route: route)
                await MainActor.run { self?.persistCloudRoute(route) }
            },
            synchronize: { [weak self] householdID in
                try await syncCoordinator.synchronize(householdID: householdID)
                await MainActor.run { self?.recordSuccessfulCloudSync(for: householdID) }
            },
            removeLocalPhotos: {
                try await photoStore.removeAll()
            }
        )
        try await HouseholdReplacementCoordinator.run(
            attempt,
            actions: actions,
            checkpoint: { [weak self] value in
                try await MainActor.run {
                    try self?.persistHouseholdReplacementAttempt(value)
                }
            }
        )
    }

    private func resumePendingHouseholdReplacementIfNeeded() async {
        guard let attempt = persistedHouseholdReplacementAttempt(),
              !isAcceptingCloudShare else { return }
        isAcceptingCloudShare = true
        defer { isAcceptingCloudShare = false }
        do {
            try await performHouseholdReplacement(attempt)
            await reload()
            _ = await householdShareStatus()
            await refreshHouseholdParticipants()
        } catch { show(error) }
    }

    private func persistedHouseholdReplacementAttempt() -> HouseholdReplacementAttempt? {
        guard let data = UserDefaults.standard.data(forKey: cloudReplacementAttemptDefaultsKey) else {
            return nil
        }
        return try? JSONDecoder().decode(HouseholdReplacementAttempt.self, from: data)
    }

    private func persistHouseholdReplacementAttempt(
        _ attempt: HouseholdReplacementAttempt?
    ) throws {
        let defaults = UserDefaults.standard
        guard let attempt else {
            defaults.removeObject(forKey: cloudReplacementAttemptDefaultsKey)
            return
        }
        defaults.set(try JSONEncoder().encode(attempt), forKey: cloudReplacementAttemptDefaultsKey)
    }

    private func restoreCloudConfigurationIfPresent(preferShared: Bool = false) async {
        guard let sharingService,
              let configuration = cloudConfigurationStore.load(
                for: household?.id,
                preferShared: preferShared
              ) else {
            cloudStatus = HouseholdShareStatus(state: .localOnly)
            return
        }
        let route = configuration.route
        await sharingService.restore(route: route)
        let restoredState = configuration.statusState == .ownerPrivate
            && cloudConfigurationStore.lastSuccessfulSync(for: route.householdID) == nil
            ? HouseholdShareStatus.State.localOnly
            : configuration.statusState
        cloudStatus = HouseholdShareStatus(state: restoredState, route: route)
        if household == nil, let syncCoordinator {
            do {
                try await syncCoordinator.synchronize(householdID: route.householdID)
                await reloadLocalProjections()
                recordSuccessfulCloudSync(for: route.householdID)
            } catch {
                cloudStatus = HouseholdShareStatus(state: .localOnly)
                errorMessage = RomanescoLocalization.format(
                    "error.cloudSync",
                    table: "Generated",
                    RomanescoLocalization.errorMessage(error)
                )
                return
            }
        }
        _ = await householdShareStatus()
    }

    private func restoredCloudRoute() -> HouseholdCloudRoute? {
        cloudConfigurationStore.load(for: household?.id)?.route
    }

    private func persistCloudRoute(_ route: HouseholdCloudRoute, ownerHasShare: Bool? = nil) {
        let existing = cloudConfigurationStore.load(for: route.householdID)
        let configuration = HouseholdCloudConfiguration(
            route: route,
            ownerHasShare: ownerHasShare ?? existing?.ownerHasShare ?? false
        )
        do {
            try cloudConfigurationStore.save(configuration)
            ubiquitousCloudStore?.synchronize()
        } catch {
            show(error)
        }
    }

    private func restoreLastSuccessfulCloudSync(for householdID: EntityID?) {
        lastSuccessfulCloudSyncAt = householdID.flatMap(cloudConfigurationStore.lastSuccessfulSync(for:))
    }

    private func recordSuccessfulCloudSync(for householdID: EntityID) {
        let date = Date()
        cloudConfigurationStore.recordSuccessfulSync(for: householdID, at: date)
        lastSuccessfulCloudSyncAt = date
    }

    private func observeUbiquitousCloudConfiguration() {
        guard let ubiquitousCloudStore, ubiquitousConfigurationObserver == nil else { return }
        ubiquitousConfigurationObserver = NotificationCenter.default.addObserver(
            forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
            object: ubiquitousCloudStore,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.restoreCloudConfigurationIfPresent(preferShared: true)
            }
        }
    }

    private func rebuildSyncCoordinator() {
        syncCoordinator = mutationTransport.map { SyncCoordinator(repository: repository, transport: $0) }
    }

    private func scheduleBackgroundRefresh() {
        guard syncCoordinator != nil else { return }
        backgroundRefreshRequested = true
        guard backgroundRefreshTask == nil else { return }
        backgroundRefreshTask = Task { [weak self] in
            guard let self else { return }
            repeat {
                self.backgroundRefreshRequested = false
                await self.performBackgroundRefresh()
            } while self.backgroundRefreshRequested && !Task.isCancelled
            self.backgroundRefreshTask = nil
        }
    }

    private func resetUITestPreferencesIfNeeded() {
        guard runtimeConfiguration.uiTestStoreID != nil,
              runtimeConfiguration.resetUITestStore else { return }
        let defaults = UserDefaults.standard
        defaults.set("light", forKey: "appearance")
        defaults.set(true, forKey: "cooking.keepAwake")
        defaults.set(MeasurementSystem.metric.rawValue, forKey: "measurements.defaultSystem")
        defaults.removeObject(forKey: MeasurementPreferenceDefaults.cupDisplayKey)
        defaults.removeObject(forKey: CupWeightDecisionStorage.key)
        cloudConfigurationStore.clear()
        defaults.removeObject(forKey: cloudReplacementAttemptDefaultsKey)
    }

    private func performBackgroundRefresh() async {
        _ = await synchronizeNow()
    }

    func synchronizeNow() async -> Bool {
        guard let syncCoordinator,
              let localHousehold = try? await repository.currentHousehold(),
              restoredCloudRoute()?.householdID == localHousehold.id else { return false }
        do {
            try await syncCoordinator.synchronize()
            await reloadLocalProjections()
            await downloadMissingPhotos()
            recordSuccessfulCloudSync(for: localHousehold.id)
            _ = await householdShareStatus()
            return true
        } catch {
            errorMessage = RomanescoLocalization.format(
                "error.cloudSync",
                table: "Generated",
                RomanescoLocalization.errorMessage(error)
            )
            return false
        }
    }

    private func schedulePhotoUploadAndRefresh(_ recipes: [Recipe]) {
        Task { [weak self] in
            guard let self else { return }
            for recipe in recipes { await self.uploadPhotos(for: recipe) }
            self.scheduleBackgroundRefresh()
        }
    }

    private func seedUITestStoreIfNeeded() async {
        guard runtimeConfiguration.uiTestSeed == "demo",
              (try? await repository.currentHousehold()) == nil else { return }
        do {
            let household = try await repository.createHousehold(name: "Romanesco Testküche")
            let category = RecipeCategory(
                id: UUID(uuidString: "10000000-0000-0000-0000-000000000001")!,
                householdID: household.id,
                name: "Abendessen"
            )
            _ = try await repository.saveCategory(category)
            let recipe = Recipe(
                id: UUID(uuidString: "20000000-0000-0000-0000-000000000001")!,
                householdID: household.id,
                name: "Test-Pasta",
                rawIngredients: "250 g Pasta\n1 EL Olivenöl\n1 cup Mehl",
                directions: "Pasta kochen.",
                servingsText: "2 Portionen",
                categoryIDs: [category.id]
            )
            _ = try await repository.saveRecipe(recipe, expectedRevision: nil)
            _ = try await repository.addManualShoppingItem("1 l Milch")
            _ = try await repository.saveMeal(
                MealEntry(
                    id: UUID(uuidString: "30000000-0000-0000-0000-000000000001")!,
                    householdID: household.id,
                    date: LocalDate(Date()),
                    recipeID: recipe.id,
                    recipeTitleSnapshot: recipe.name
                ),
                expectedRevision: nil
            )
        } catch { show(error) }
    }

    private func uploadPhotos(for recipe: Recipe) async {
        guard let cloudAssets else { return }
        for reference in recipe.photos {
            do {
                if let data = try await photoStore.data(for: reference.assetHash) {
                    try await cloudAssets.uploadJPEG(data, hash: reference.assetHash, householdID: recipe.householdID)
                }
            } catch {
                errorMessage = RomanescoLocalization.format(
                    "error.photoSync",
                    table: "Generated",
                    RomanescoLocalization.errorMessage(error)
                )
            }
        }
    }

    private func downloadMissingPhotos() async {
        guard let household, let cloudAssets else { return }
        var downloads: [String: Data] = [:]
        for hash in Set(recipes.flatMap { $0.photos.map(\.assetHash) }) {
            do {
                if try await photoStore.data(for: hash) == nil,
                   let data = try await cloudAssets.downloadJPEG(hash: hash, householdID: household.id) {
                    downloads[hash] = data
                }
            } catch {
                errorMessage = RomanescoLocalization.format(
                    "error.photoSync",
                    table: "Generated",
                    RomanescoLocalization.errorMessage(error)
                )
            }
        }
        if !downloads.isEmpty {
            do { try await photoStore.saveJPEGBatch(downloads) }
            catch {
                errorMessage = RomanescoLocalization.format(
                    "error.photoStore",
                    table: "Generated",
                    RomanescoLocalization.errorMessage(error)
                )
            }
        }
    }
    func report(_ error: Error) { show(error) }
    private func show(_ error: Error) { errorMessage = RomanescoLocalization.errorMessage(error) }
}

@MainActor
private enum CloudShareAcceptanceBridge {
    static var handler: ((CKShare.Metadata) -> Void)? {
        didSet {
            guard let handler, !pendingMetadata.isEmpty else { return }
            let pending = pendingMetadata
            pendingMetadata.removeAll()
            pending.forEach(handler)
        }
    }
    private static var pendingMetadata: [CKShare.Metadata] = []

    static func receive(_ metadata: CKShare.Metadata) {
        if let handler {
            handler(metadata)
        } else {
            pendingMetadata.append(metadata)
        }
    }
}

final class RomanescoAppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        configurationForConnecting connectingSceneSession: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(
            name: nil,
            sessionRole: connectingSceneSession.role
        )
        configuration.delegateClass = RomanescoSceneDelegate.self
        return configuration
    }

    func application(_ application: UIApplication, userDidAcceptCloudKitShareWith metadata: CKShare.Metadata) {
        Task { @MainActor in CloudShareAcceptanceBridge.receive(metadata) }
    }
}

final class RomanescoSceneDelegate: NSObject, UIWindowSceneDelegate {
    func scene(
        _ scene: UIScene,
        willConnectTo session: UISceneSession,
        options connectionOptions: UIScene.ConnectionOptions
    ) {
        if let metadata = connectionOptions.cloudKitShareMetadata {
            forward(metadata)
        }
    }

    func windowScene(
        _ windowScene: UIWindowScene,
        userDidAcceptCloudKitShareWith metadata: CKShare.Metadata
    ) {
        forward(metadata)
    }

    private func forward(_ metadata: CKShare.Metadata) {
        Task { @MainActor in CloudShareAcceptanceBridge.receive(metadata) }
    }
}

private actor UnavailablePhotoStore: PhotoAssetStore {
    let message: String
    init(message: String) { self.message = message }
    func saveJPEG(_ data: Data) async throws -> String { throw DomainError.storage(message) }
    func data(for hash: String) async throws -> Data? { throw DomainError.storage(message) }
    func removeAll() async throws { throw DomainError.storage(message) }
}

/// A fail-closed repository used only when the durable store cannot be opened.
/// It deliberately rejects every operation so the UI cannot report successful
/// writes that disappear on the next launch.
private actor UnavailableRepository: RecipeRepository {
    let message: String
    init(message: String) { self.message = message }
    private func failure() -> DomainError { .storage(message) }
    func resetForHouseholdReplacement() async throws { throw failure() }
    func currentHousehold() async throws -> Household? { throw failure() }
    func createHousehold(name: String) async throws -> Household { throw failure() }
    func fetchHouseholdMembers() async throws -> [HouseholdMember] { throw failure() }
    func saveHouseholdMember(_ member: HouseholdMember) async throws -> HouseholdMember { throw failure() }
    func fetchRecipes(query: RecipeQuery) async throws -> [Recipe] { throw failure() }
    func recipe(id: EntityID) async throws -> Recipe? { throw failure() }
    func saveRecipe(_ recipe: Recipe, expectedRevision: EntityID?) async throws -> Recipe { throw failure() }
    func deleteRecipe(id: EntityID) async throws { throw failure() }
    func fetchDeletedRecipes() async throws -> [Recipe] { throw failure() }
    func restoreRecipe(id: EntityID) async throws -> Recipe { throw failure() }
    func recipeRevisions(id: EntityID) async throws -> [RecipeRevision] { throw failure() }
    func fetchConflictingRecipes() async throws -> [Recipe] { throw failure() }
    func clearRecipeConflict(id: EntityID) async throws { throw failure() }
    func fetchCategories() async throws -> [RecipeCategory] { throw failure() }
    func saveCategory(_ category: RecipeCategory) async throws -> RecipeCategory { throw failure() }
    func deleteCategory(id: EntityID) async throws { throw failure() }
    func fetchShoppingItems() async throws -> [ShoppingItem] { throw failure() }
    func fetchAisleOrder() async throws -> [Aisle] { throw failure() }
    func saveAisleOrder(_ order: [Aisle]) async throws -> [Aisle] { throw failure() }
    func fetchMeasurementDecisions() async throws -> [String: CupWeightDecision] { throw failure() }
    func saveMeasurementDecision(_ decision: CupWeightDecision) async throws -> CupWeightDecision { throw failure() }
    func deleteMeasurementDecision(identity: String) async throws { throw failure() }
    func addManualShoppingItem(_ text: String) async throws -> ShoppingItem { throw failure() }
    func addIngredients(recipe: Recipe, selections: [IngredientSelection], multiplier: Decimal, batchID: EntityID) async throws -> [ShoppingItem] { throw failure() }
    func saveShoppingItem(_ item: ShoppingItem) async throws -> ShoppingItem { throw failure() }
    func saveShoppingItems(_ items: [ShoppingItem]) async throws -> [ShoppingItem] { throw failure() }
    func deleteShoppingItem(id: EntityID) async throws { throw failure() }
    func clearPurchased(itemIDs: Set<EntityID>) async throws { throw failure() }
    func fetchMeals(from: LocalDate, through: LocalDate) async throws -> [MealEntry] { throw failure() }
    func saveMeal(_ meal: MealEntry, expectedRevision: EntityID?) async throws -> MealEntry { throw failure() }
    func deleteMeal(id: EntityID) async throws { throw failure() }
    func exportHousehold() async throws -> PortableHousehold { throw failure() }
    func restoreHousehold(_ portable: PortableHousehold) async throws { throw failure() }
    func importRecipes(_ recipes: [Recipe], runID: EntityID) async throws -> ImportCommitResult { throw failure() }
    func importLibrary(recipes: [Recipe], categories: [RecipeCategory], runID: EntityID) async throws -> ImportCommitResult { throw failure() }
    func pendingMutations() async throws -> [Mutation] { throw failure() }
    func acknowledgeMutations(_ ids: Set<EntityID>) async throws { throw failure() }
    func applyRemoteMutations(_ mutations: [Mutation]) async throws { throw failure() }
}

