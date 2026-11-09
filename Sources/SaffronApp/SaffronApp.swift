import SwiftUI
import UIKit
import SaffronKit
@preconcurrency import CloudKit

@main
struct SaffronApp: App {
    @UIApplicationDelegateAdaptor(SaffronAppDelegate.self) private var appDelegate
    @StateObject private var model = AppModel()
    var body: some Scene {
        WindowGroup {
            RootView().environmentObject(model).task {
                CloudShareAcceptanceBridge.handler = { metadata in
                    Task { await model.acceptCloudShare(metadata) }
                }
                await model.start()
            }
        }
    }
}

@MainActor
final class AppModel: ObservableObject {
    @Published var household: Household?
    @Published var recipes: [Recipe] = []
    @Published var categories: [RecipeCategory] = []
    @Published var shoppingItems: [ShoppingItem] = []
    @Published var aisleOrder: [Aisle] = Aisle.defaultOrder
    @Published var meals: [MealEntry] = []
    @Published var query = RecipeQuery()
    @Published var errorMessage: String?
    @Published var storageFailureMessage: String?
    @Published var isBusy = false
    private(set) var repository: any RecipeRepository
    let clipboardImporter = ClipboardImportService()
    private(set) var photoStore: any PhotoAssetStore
    private(set) var sharingService: (any HouseholdSharingService)?
    private var syncCoordinator: SyncCoordinator?
    private var mutationTransport: (any MutationTransport)?
    private var cloudAssets: (any CloudPhotoAssetTransport)?
    private let cloudRouteDefaultsKey = "Saffron.HouseholdCloudRoute"
    private let cloudContainerIdentifier = "iCloud.local.saffron.app"

    init(repository: (any RecipeRepository)? = nil, photoStore: (any PhotoAssetStore)? = nil,
         sharingService: (any HouseholdSharingService)? = nil,
         mutationTransport: (any MutationTransport)? = nil,
         cloudAssets: (any CloudPhotoAssetTransport)? = nil) {
        var startupFailures: [String] = []
        if let photoStore { self.photoStore = photoStore }
        else {
            do { self.photoStore = try FilePhotoAssetStore.applicationStore() }
            catch {
                startupFailures.append("Fotospeicher: \(error.localizedDescription)")
                self.photoStore = UnavailablePhotoStore(message: error.localizedDescription)
            }
        }
        if let repository { self.repository = repository }
        else {
            do { self.repository = try LocalRepository.applicationRepository() }
            catch {
                startupFailures.append("Rezeptdaten: \(error.localizedDescription)")
                self.repository = UnavailableRepository(message: error.localizedDescription)
            }
        }
        if !startupFailures.isEmpty { storageFailureMessage = startupFailures.joined(separator: "\n") }
        if let sharingService {
            self.sharingService = sharingService
            self.mutationTransport = mutationTransport
            self.syncCoordinator = mutationTransport.map { SyncCoordinator(repository: self.repository, transport: $0) }
            self.cloudAssets = cloudAssets
        }
#if !targetEnvironment(simulator)
        if sharingService == nil, repository == nil, startupFailures.isEmpty {
            let service = CloudKitHouseholdSharingService(containerIdentifier: cloudContainerIdentifier)
            self.sharingService = service
            let transport = CloudKitMutationTransport(containerIdentifier: cloudContainerIdentifier, routes: service)
            self.mutationTransport = transport
            self.syncCoordinator = SyncCoordinator(repository: self.repository, transport: transport)
            self.cloudAssets = try? CloudKitPhotoAssetTransport(containerIdentifier: cloudContainerIdentifier, routes: service)
        }
#endif
    }

    func start() async {
        await restoreCloudRouteIfPresent()
        await reload()
    }
    func retryPersistentStore() async {
        do {
            repository = try LocalRepository.applicationRepository()
            photoStore = try FilePhotoAssetStore.applicationStore()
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
        if let syncCoordinator,
           let localHousehold = try? await repository.currentHousehold(),
           restoredCloudRoute()?.householdID == localHousehold.id {
            do { try await syncCoordinator.synchronize() }
            catch { errorMessage = "iCloud-Synchronisierung: \(error.localizedDescription)" }
        }
        do {
            household = try await repository.currentHousehold()
            recipes = try await repository.fetchRecipes(query: query)
            categories = try await repository.fetchCategories()
            shoppingItems = try await repository.fetchShoppingItems()
            aisleOrder = try await repository.fetchAisleOrder()
            let today = LocalDate(Date())
            let calendar = Calendar(identifier: .iso8601)
            let startDate = calendar.date(byAdding: .day, value: -35, to: today.date) ?? today.date
            let endDate = calendar.date(byAdding: .day, value: 70, to: today.date) ?? today.date
            meals = try await repository.fetchMeals(from: LocalDate(startDate), through: LocalDate(endDate))
            await downloadMissingPhotos()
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
    func save(_ recipe: Recipe, expectedRevision: UUID?) async -> Bool {
        do {
            let materialized = try await clipboardImporter.materializeRemotePhotos(in: recipe)
            try await photoStore.saveJPEGBatch(materialized.assets)
            let saved = try await repository.saveRecipe(materialized.recipe, expectedRevision: expectedRevision)
            await uploadPhotos(for: saved)
            await reload(); return true
        }
        catch { show(error); return false }
    }
    func delete(_ recipe: Recipe) async { do { try await repository.deleteRecipe(id: recipe.id); await reload() } catch { show(error) } }
    func save(_ category: RecipeCategory) async { do { _ = try await repository.saveCategory(category); await reload() } catch { show(error) } }
    func delete(_ category: RecipeCategory) async { do { try await repository.deleteCategory(id: category.id); await reload() } catch { show(error) } }
    func addManual(_ text: String) async -> Bool {
        do { _ = try await repository.addManualShoppingItem(text); await reload(); return true } catch { show(error); return false }
    }
    func save(_ item: ShoppingItem) async { do { _ = try await repository.saveShoppingItem(item); await reload() } catch { show(error) } }
    func setPurchased(_ items: [ShoppingItem], purchased: Bool) async {
        do {
            for var item in items { item.purchased = purchased; _ = try await repository.saveShoppingItem(item) }
            await reload()
        } catch { show(error) }
    }
    func move(_ items: [ShoppingItem], to aisle: Aisle) async {
        do {
            for var item in items { item.aisle = aisle; _ = try await repository.saveShoppingItem(item) }
            await reload()
        } catch { show(error) }
    }
    func delete(_ item: ShoppingItem) async { do { try await repository.deleteShoppingItem(id: item.id); await reload() } catch { show(error) } }
    func clearPurchased() async {
        do { try await repository.clearPurchased(itemIDs: Set(shoppingItems.filter(\.purchased).map(\.id))); await reload() } catch { show(error) }
    }
    func saveAisleOrder(_ order: [Aisle]) async {
        do { aisleOrder = try await repository.saveAisleOrder(order) }
        catch { show(error) }
    }
    func refreshMeals(from: LocalDate, through: LocalDate) async {
        do { meals = try await repository.fetchMeals(from: from, through: through) } catch { show(error) }
    }
    func save(_ meal: MealEntry, expectedRevision: UUID?) async -> Bool {
        do {
            let saved = try await repository.saveMeal(meal, expectedRevision: expectedRevision)
            if let index = meals.firstIndex(where: { $0.id == saved.id }) { meals[index] = saved }
            else { meals.append(saved) }
            return true
        }
        catch { show(error); return false }
    }
    func delete(_ meal: MealEntry) async {
        do { try await repository.deleteMeal(id: meal.id); meals.removeAll { $0.id == meal.id } } catch { show(error) }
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
        copy.name += " (Kopie)"; copy.isDeleted = false; copy.externalID = nil
        _ = await save(copy, expectedRevision: nil)
    }
    func pendingMutationCount() async -> Int {
        do { return try await repository.pendingMutations().count } catch { show(error); return 0 }
    }
    func portableExportData() async -> Data? {
        do {
            var portable = try await repository.exportHousehold()
            for hash in Set(portable.recipes.flatMap { $0.photos.map(\.assetHash) }) {
                guard let data = try await photoStore.data(for: hash) else {
                    throw DomainError.storage("Backup abgebrochen: Foto \(hash) fehlt.")
                }
                portable.assets[hash] = data
            }
            return try PortableHouseholdCodec.encode(portable)
        }
        catch { show(error); return nil }
    }
    func restorePortableData(_ data: Data) async -> Bool {
        do {
            let portable = try PortableHouseholdCodec.decode(data)
            try await photoStore.saveJPEGBatch(portable.assets)
            try await repository.restoreHousehold(portable)
            await reload(); return true
        }
        catch { show(error); return false }
    }
    func replaceFailedStore(fromPortableBackup data: Data) async -> Bool {
        do {
            let portable = try PortableHouseholdCodec.decode(data)
            let recovery = try LocalRepository.recoverApplicationRepository()
            let recoveredPhotos = try FilePhotoAssetStore.applicationStore()
            try await recoveredPhotos.saveJPEGBatch(portable.assets)
            try await recovery.repository.restoreHousehold(portable)
            repository = recovery.repository
            photoStore = recoveredPhotos
            rebuildSyncCoordinator()
            storageFailureMessage = nil
            if let backupURL = recovery.backupURL {
                errorMessage = "Die Sicherung wurde wiederhergestellt. Die beschädigte Datenbank wurde als \(backupURL.lastPathComponent) aufbewahrt."
            }
            await reload()
            return true
        } catch { show(error); return false }
    }
    func savePhotoJPEG(_ data: Data) async -> String? {
        do { return try await photoStore.saveJPEG(data) } catch { show(error); return nil }
    }
    func addIngredients(_ recipe: Recipe, selections: [IngredientSelection], multiplier: Decimal, batchID: UUID) async -> Bool {
        do { _ = try await repository.addIngredients(recipe: recipe, selections: selections, multiplier: multiplier, batchID: batchID); await reload(); return true }
        catch { show(error); return false }
    }
    func importPaprikaJSON(_ data: Data) async -> ImportCommitResult? {
        guard let household else { return nil }; isBusy = true; defer { isBusy = false }
        do {
            let library = try await Task.detached { try PaprikaImporter.decodeJSON(data, household: household) }.value
            try await photoStore.saveJPEGBatch(library.photoDataByHash)
            for category in library.categories { _ = try await repository.saveCategory(category) }
            let result = try await repository.importRecipes(library.recipes, runID: UUID())
            for recipe in library.recipes { await uploadPhotos(for: recipe) }
            await reload(); return result
        } catch { show(error); return nil }
    }
    func importFile(_ data: Data) async -> ImportCommitResult? {
        guard let household else { return nil }; isBusy = true; defer { isBusy = false }
        do {
            let library = try await Task.detached {
                data.starts(with: [0x50, 0x4b])
                    ? try PaprikaArchiveImporter.decode(data, household: household)
                    : try PaprikaImporter.decodeJSON(data, household: household)
            }.value
            try await photoStore.saveJPEGBatch(library.photoDataByHash)
            for category in library.categories { _ = try await repository.saveCategory(category) }
            let result = try await repository.importRecipes(library.recipes, runID: UUID())
            for recipe in library.recipes { await uploadPhotos(for: recipe) }
            await reload(); return result
        } catch { show(error); return nil }
    }
    func importClipboard(_ text: String) async -> [Recipe] {
        guard let household else { return [] }
        do { return try await clipboardImporter.prepare(text, householdID: household.id) }
        catch { show(error); return [] }
    }
    func createHouseholdShare() async -> URL? {
        guard let household, let sharingService else { return nil }
        do {
            let invitation = try await sharingService.createShare(householdID: household.id, title: household.name)
            persistCloudRoute(invitation.route)
            try await syncCoordinator?.synchronize()
            return invitation.url
        } catch { show(error); return nil }
    }

    func householdShareStatus() async -> HouseholdShareStatus {
        guard let household, let sharingService else { return HouseholdShareStatus(state: .localOnly) }
        do { return try await sharingService.status(for: household.id) }
        catch { show(error); return HouseholdShareStatus(state: .localOnly) }
    }

    func acceptCloudShare(_ metadata: CKShare.Metadata) async {
        guard let sharingService, let syncCoordinator else { return }
        do {
            let acceptance = try await sharingService.acceptShare(metadata: metadata)
            persistCloudRoute(acceptance.route)
            try await syncCoordinator.synchronize(householdID: acceptance.householdID)
            await reload()
        } catch { show(error) }
    }

    private func restoreCloudRouteIfPresent() async {
        guard let sharingService, let route = restoredCloudRoute() else { return }
        await sharingService.restore(route: route)
    }

    private func restoredCloudRoute() -> HouseholdCloudRoute? {
        guard let data = UserDefaults.standard.data(forKey: cloudRouteDefaultsKey) else { return nil }
        return try? JSONDecoder().decode(HouseholdCloudRoute.self, from: data)
    }

    private func persistCloudRoute(_ route: HouseholdCloudRoute) {
        if let data = try? JSONEncoder().encode(route) {
            UserDefaults.standard.set(data, forKey: cloudRouteDefaultsKey)
        }
    }

    private func rebuildSyncCoordinator() {
        syncCoordinator = mutationTransport.map { SyncCoordinator(repository: repository, transport: $0) }
    }

    private func uploadPhotos(for recipe: Recipe) async {
        guard let cloudAssets else { return }
        for reference in recipe.photos {
            do {
                if let data = try await photoStore.data(for: reference.assetHash) {
                    try await cloudAssets.uploadJPEG(data, hash: reference.assetHash, householdID: recipe.householdID)
                }
            } catch { errorMessage = "Foto-Synchronisierung: \(error.localizedDescription)" }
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
            } catch { errorMessage = "Foto-Synchronisierung: \(error.localizedDescription)" }
        }
        if !downloads.isEmpty {
            do { try await photoStore.saveJPEGBatch(downloads) }
            catch { errorMessage = "Fotospeicher: \(error.localizedDescription)" }
        }
    }
    func report(_ error: Error) { show(error) }
    private func show(_ error: Error) { errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription }
}

@MainActor
private enum CloudShareAcceptanceBridge {
    static var handler: ((CKShare.Metadata) -> Void)?
}

final class SaffronAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, userDidAcceptCloudKitShareWith metadata: CKShare.Metadata) {
        Task { @MainActor in CloudShareAcceptanceBridge.handler?(metadata) }
    }
}

private actor UnavailablePhotoStore: PhotoAssetStore {
    let message: String
    init(message: String) { self.message = message }
    func saveJPEG(_ data: Data) async throws -> String { throw DomainError.storage(message) }
    func data(for hash: String) async throws -> Data? { throw DomainError.storage(message) }
}

/// A fail-closed repository used only when the durable store cannot be opened.
/// It deliberately rejects every operation so the UI cannot report successful
/// writes that disappear on the next launch.
private actor UnavailableRepository: RecipeRepository {
    let message: String
    init(message: String) { self.message = message }
    private func failure() -> DomainError { .storage(message) }
    func currentHousehold() async throws -> Household? { throw failure() }
    func createHousehold(name: String) async throws -> Household { throw failure() }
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
    func addManualShoppingItem(_ text: String) async throws -> ShoppingItem { throw failure() }
    func addIngredients(recipe: Recipe, selections: [IngredientSelection], multiplier: Decimal, batchID: EntityID) async throws -> [ShoppingItem] { throw failure() }
    func saveShoppingItem(_ item: ShoppingItem) async throws -> ShoppingItem { throw failure() }
    func deleteShoppingItem(id: EntityID) async throws { throw failure() }
    func clearPurchased(itemIDs: Set<EntityID>) async throws { throw failure() }
    func fetchMeals(from: LocalDate, through: LocalDate) async throws -> [MealEntry] { throw failure() }
    func saveMeal(_ meal: MealEntry, expectedRevision: EntityID?) async throws -> MealEntry { throw failure() }
    func deleteMeal(id: EntityID) async throws { throw failure() }
    func exportHousehold() async throws -> PortableHousehold { throw failure() }
    func restoreHousehold(_ portable: PortableHousehold) async throws { throw failure() }
    func importRecipes(_ recipes: [Recipe], runID: EntityID) async throws -> ImportCommitResult { throw failure() }
    func pendingMutations() async throws -> [Mutation] { throw failure() }
    func acknowledgeMutations(_ ids: Set<EntityID>) async throws { throw failure() }
    func applyRemoteMutations(_ mutations: [Mutation]) async throws { throw failure() }
}

