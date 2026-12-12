import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif
import RomanescoKit
@preconcurrency import CloudKit
import OSLog
#if os(macOS)
import Security
#endif

private enum AppEntitlements {
    static func containsCloudKitContainer(_ identifier: String) -> Bool {
#if os(macOS)
        guard let task = SecTaskCreateFromSelf(nil),
              let containers = SecTaskCopyValueForEntitlement(
                task,
                "com.apple.developer.icloud-container-identifiers" as CFString,
                nil
              ) as? [String] else {
            return false
        }
        return containers.contains(identifier)
#elseif targetEnvironment(simulator)
        return false
#else
        return true
#endif
    }
}

private struct AppRuntimeConfiguration: Sendable {
    var uiTestStoreID: String?
    var resetUITestStore: Bool
    var uiTestSeed: String?
    var uiTestPrivateNetworkErrorHost: String?
    var uiTestParticipants: Bool
    var uiTestShareReplacementWarning: Bool
    var uiTestCloudAvailable: Bool
    var uiTestChatGPTMode: String?
    var disableCloud: Bool
    /// UI tests turn the on-device model off so conversions do not depend on whether
    /// the test machine has Apple Intelligence enabled.
    var disableAppleIntelligence: Bool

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
            uiTestChatGPTMode: environment["ROMANESCO_UI_TEST_CHATGPT_MODE"],
            disableCloud: environment["ROMANESCO_DISABLE_CLOUD"] == "1" || storeID?.isEmpty == false,
            disableAppleIntelligence: environment["ROMANESCO_DISABLE_APPLE_INTELLIGENCE"] == "1"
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
#if canImport(UIKit)
    @UIApplicationDelegateAdaptor(RomanescoAppDelegate.self) private var appDelegate
#else
    @NSApplicationDelegateAdaptor(RomanescoAppDelegate.self) private var appDelegate
#endif
    @StateObject private var model: AppModel
    @Environment(\.scenePhase) private var scenePhase

    init() {
        let model = AppModel()
        _model = StateObject(wrappedValue: model)
        CloudRemoteChangeBridge.handler = { [weak model] in
            guard let model else { return false }
            await model.start()
            return await model.receiveRemoteCloudChange()
        }
    }

#if os(macOS)
    var body: some Scene {
        WindowGroup {
            appRoot
        }
        .defaultSize(width: 1_180, height: 760)

        WindowGroup("Rezept", for: EntityID.self) { $recipeID in
            NavigationStack {
                if let recipeID {
                    RecipeDetailView(recipeID: recipeID)
                } else {
                    ContentUnavailableView("Rezept nicht verfügbar", systemImage: "book.closed")
                }
            }
            .environmentObject(model)
            .task { await model.start() }
        }
        .defaultSize(width: 760, height: 820)

        Window("LLM-Kommunikation", id: "llm-communication") {
            ChatGPTCommunicationDiagnosticsView(connection: model.chatGPT)
        }
        .defaultSize(width: 980, height: 720)

        Settings {
            MacSettingsView()
                .environmentObject(model)
                .task { await model.start() }
        }
        .defaultSize(width: 920, height: 680)
        .windowResizability(.contentMinSize)
    }
#else
    var body: some Scene {
        WindowGroup { appRoot }
    }
#endif

    private var appRoot: some View {
        RootView().environmentObject(model).task {
            await model.start()
            CloudShareAcceptanceBridge.handler = { metadata in
                Task { await model.receiveCloudShareInvitation(metadata) }
            }
        }
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            model.scheduleAutomaticCloudRefresh()
#if os(macOS)
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(60)) } catch { return }
                model.refreshIfCloudIsIdle()
            }
#endif
        }
    }
}

struct PendingCloudShareAcceptance: Identifiable {
    enum Reason {
        case invitation
        case existingICloudCollection
    }

    let id = UUID()
    let existingCollectionName: String
    let invitedCollectionName: String
    let reason: Reason

    init(
        existingCollectionName: String,
        invitedCollectionName: String,
        reason: Reason = .invitation
    ) {
        self.existingCollectionName = existingCollectionName
        self.invitedCollectionName = invitedCollectionName
        self.reason = reason
    }
}

enum CloudActivationResult: Equatable {
    case enabled
    case confirmationRequired
    case failed
}

@MainActor
struct RecipePlanningAnalysisProgress: Equatable {
    var completed: Int
    var total: Int
    var currentRecipeID: EntityID?
    var currentRecipeName: String?
    var isRunning: Bool
}

#if os(macOS)
private struct RecipePlanningAnalysisWorkItem: Sendable {
    var recipeID: EntityID
    var householdID: EntityID
    var recipeName: String
    var fingerprint: String
    var attemptKey: String
    var input: RecipeTimeAnalysisInput
}

private enum RecipePlanningAnalysisWorkOutcome: Sendable {
    case success(RecipePlanningAnalysisWorkItem, RecipeTimeAnalysisResult)
    case failure(RecipePlanningAnalysisWorkItem, String, retryable: Bool)
}
#endif

@MainActor
final class AppModel: ObservableObject {
    private static let logger = Logger(subsystem: "de.akoller.romanesco", category: "AppModel")
#if os(macOS)
    // Each worker owns a fresh LanguageModelSession. Keep the pool deliberately
    // small because Foundation Models does not promise global multi-session scaling.
    private static let maximumConcurrentRecipeAnalyses = 2
#endif
    @Published var household: Household?
    @Published var householdMembers: [HouseholdMember] = []
    @Published var cloudParticipants: [HouseholdCloudParticipant] = []
    @Published private(set) var recipes: [Recipe] = []
    @Published private(set) var libraryResults: [Recipe] = []
    @Published private(set) var recipePlanningAnalyses: [EntityID: RecipePlanningAnalysis] = [:]
    @Published private(set) var recipePlanningAnalysisProgress: RecipePlanningAnalysisProgress?
    @Published var categories: [RecipeCategory] = []
    @Published var shoppingItems: [ShoppingItem] = []
    @Published var aisleOrder: [Aisle] = Aisle.defaultOrder
    @Published var aisleCustomizations: [Aisle: AisleCustomization] = [:]
    @Published var measurementDecisions: [String: CupWeightDecision] = [:]
    @Published var cupWeightInferences: [String: IngredientCupWeightInference] = [:]
    @Published private(set) var cupInferenceDiagnostics: [CupInferenceDiagnosticRecord] = []
    @Published var meals: [MealEntry] = []
    @Published private var cookingScales = RecipeCookingScaleMemory()
    @Published var query = RecipeQuery()
    @Published var errorMessage: String?
    @Published var storageFailureMessage: String?
    @Published var isBusy = false
    @Published private(set) var isStarting = true
    @Published private(set) var lastSuccessfulCloudSyncAt: Date? = nil
    @Published private(set) var cloudStatus = HouseholdShareStatus(state: .localOnly)
    @Published private(set) var availableCloudCollections: [CloudCollectionCandidate] = []
    @Published private(set) var recoveryArchives: [HouseholdRecoveryArchiveSummary] = []
    @Published var pendingCloudShareAcceptance: PendingCloudShareAcceptance?
    @Published private(set) var cloudCollectionProgress: CloudCollectionProgress?
    var isAcceptingCloudShare: Bool { cloudCollectionProgress != nil }
    private(set) var repository: any RecipeRepository
    var canUseCloudSync: Bool { sharingService != nil }
    let clipboardImporter = ClipboardImportService()
    private(set) var photoStore: any PhotoAssetStore
    private(set) var sharingService: (any HouseholdSharingService)?
    private var syncCoordinator: SyncCoordinator?
    private var ensemblesService: EnsemblesHouseholdSharingService?
    private var ensemblesEngine: EnsemblesReplication?
    private var engineRoute: HouseholdCloudRoute?
    private var selectedStorage: ApplicationCollectionStorage?
    private var cloudEnvironment: String {
        Bundle.main.object(forInfoDictionaryKey: "RomanescoCloudEnvironment") as? String ?? "unspecified"
    }
    private func selectionURL() throws -> URL {
        try ApplicationCollectionStorage.selectionURL(identifier: runtimeConfiguration.uiTestStoreID,
                                                     environment: cloudEnvironment)
    }
    var supportsPendingMutationCount: Bool { !(repository is CoreDataRecipeRepository) }
    var canUpgradeLegacyCloud: Bool {
        ensemblesService != nil && selectedStorage?.format == .sqlite && restoredCloudRoute()?.role == .owner
    }
    private var mutationTransport: (any MutationTransport)?
    private var cloudAssets: (any CloudPhotoAssetTransport)?
    private let legacyConfigurationStore: HouseholdCloudConfigurationStore
    private let ensemblesConfigurationStore: HouseholdCloudConfigurationStore
    private var cloudConfigurationStore: HouseholdCloudConfigurationStore {
        selectedStorage?.format == .coreData ? ensemblesConfigurationStore : legacyConfigurationStore
    }
    private let recoveryArchiveStore: HouseholdRecoveryArchiveStore?
    private let ubiquitousCloudStore: NSUbiquitousKeyValueStore?
    private var ubiquitousConfigurationObserver: NSObjectProtocol?
    private var cloudReplacementAttemptDefaultsKey: String {
        let environment = Bundle.main.object(
            forInfoDictionaryKey: "RomanescoCloudEnvironment"
        ) as? String ?? "unspecified"
        return "Romanesco.HouseholdReplacementAttempt.\(environment)"
    }
    private let cloudContainerIdentifier = "iCloud.de.akoller.saffron"
    private let opensApplicationStore: Bool
    private let runtimeConfiguration: AppRuntimeConfiguration
    private var hasStarted = false
    private var backgroundRefreshError: String?
    private var backgroundRefreshTask: Task<Void, Never>?
    private var backgroundRefreshRequested = false
    private var lastBackgroundRefreshSucceeded = true
    private var mealRefreshGeneration = 0
    private let cupWeightInferrer: any CupWeightInferring
    private let recipeTimeAnalyzer: any RecipeTimeAnalyzing
    let chatGPT: ChatGPTConnectionController
    private var pendingCupWeightInferences: Set<String> = []
#if os(macOS)
    private var recipePlanningAnalysisTask: Task<Void, Never>?
    private var recipePlanningAnalysisRescheduleRequested = false
    private var recipePlanningAnalysisAvailabilityChecked = false
    private var recipePlanningAnalysisUnavailableThisLaunch = false
    private var attemptedRecipePlanningAnalysisInputs: Set<String> = []
#endif
    private var startupShareMetadata: CKShare.Metadata?
    private var pendingCloudShareMetadata: CKShare.Metadata?
    private var pendingDirectCloudShareAcceptance: HouseholdShareAcceptance?

    init(repository: (any RecipeRepository)? = nil, photoStore: (any PhotoAssetStore)? = nil,
         sharingService: (any HouseholdSharingService)? = nil,
         mutationTransport: (any MutationTransport)? = nil,
         cloudAssets: (any CloudPhotoAssetTransport)? = nil,
         cupWeightInferrer: (any CupWeightInferring)? = nil,
         recipeTimeAnalyzer: (any RecipeTimeAnalyzing)? = nil) {
        let runtimeConfiguration = AppRuntimeConfiguration.current
        self.runtimeConfiguration = runtimeConfiguration
        let scaleKey = Self.cookingScalesDefaultsKey(runtimeConfiguration)
        if runtimeConfiguration.resetUITestStore { UserDefaults.standard.removeObject(forKey: scaleKey) }
        if let data = UserDefaults.standard.data(forKey: scaleKey),
           let saved = try? JSONDecoder().decode(RecipeCookingScaleMemory.self, from: data) {
            _cookingScales = Published(initialValue: saved)
        }
        self.opensApplicationStore = repository == nil
        self.repository = repository ?? InMemoryRepository()
        self.photoStore = photoStore ?? InMemoryPhotoAssetStore()
        self.cupWeightInferrer = cupWeightInferrer ?? (runtimeConfiguration.disableAppleIntelligence
            ? UnavailableCupWeightInferrer()
            : AppleIntelligenceCupWeightInferrer())
        self.recipeTimeAnalyzer = recipeTimeAnalyzer ?? AppleIntelligenceRecipeTimeAnalyzer()
        let usesMockChatGPT = runtimeConfiguration.uiTestChatGPTMode != nil
        self.chatGPT = ChatGPTConnectionController(
            mockMode: usesMockChatGPT,
            mockModelLoadingFailure: runtimeConfiguration.uiTestChatGPTMode == "connected-model-error"
        )
        let cloudContainerIdentifier = "iCloud.de.akoller.saffron"
        let cloudEnvironment = Bundle.main.object(
            forInfoDictionaryKey: "RomanescoCloudEnvironment"
        ) as? String ?? "unspecified"
        let hasCloudKitEntitlement = AppEntitlements.containsCloudKitContainer(cloudContainerIdentifier)
        let useUbiquitousConfiguration = sharingService == nil
            && repository == nil
            && !runtimeConfiguration.disableCloud
            && hasCloudKitEntitlement
#if ROMANESCO_LOCAL_ONLY
        let ubiquitousStore: NSUbiquitousKeyValueStore? = nil
#else
        let ubiquitousStore = useUbiquitousConfiguration ? NSUbiquitousKeyValueStore.default : nil
#endif
        self.ubiquitousCloudStore = ubiquitousStore
        self.ensemblesConfigurationStore = HouseholdCloudConfigurationStore(
            local: UserDefaults.standard, shared: ubiquitousStore, namespace: "\(cloudEnvironment).ensembles.v1"
        )
        self.legacyConfigurationStore = HouseholdCloudConfigurationStore(
            local: UserDefaults.standard,
            shared: ubiquitousStore,
            // v2 deliberately does not inherit the old unscoped route. That
            // route could have been written by either Development or Production
            // and must never be guessed across CloudKit environments.
            namespace: "\(cloudEnvironment).v2"
        )
        self.recoveryArchiveStore = try? HouseholdRecoveryArchiveStore.applicationStore(
            storeIdentifier: runtimeConfiguration.uiTestStoreID
        )
        if let sharingService {
            self.sharingService = sharingService
            self.mutationTransport = mutationTransport
            self.cloudAssets = cloudAssets
        } else if runtimeConfiguration.uiTestCloudAvailable {
            let service = InMemoryHouseholdSharingService()
            let transport = InMemoryMutationTransport()
            self.sharingService = service
            self.mutationTransport = transport
            self.cloudAssets = InMemoryCloudPhotoAssetTransport()
        }
#if !targetEnvironment(simulator) && !ROMANESCO_LOCAL_ONLY
        if sharingService == nil,
           repository == nil,
           !runtimeConfiguration.disableCloud,
           hasCloudKitEntitlement {
            let service = EnsemblesHouseholdSharingService(containerIdentifier: cloudContainerIdentifier, environment: cloudEnvironment)
            self.ensemblesService = service
            self.sharingService = service
        }
#endif
        rebuildSyncCoordinator()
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

    var mealPlanningProvider: MealPlanningAIProvider {
        get {
            guard let raw = UserDefaults.standard.string(forKey: MealPlanningPreferenceKeys.provider),
                  let value = MealPlanningAIProvider(rawValue: raw) else { return .none }
            return value
        }
        set {
            objectWillChange.send()
            UserDefaults.standard.set(newValue.rawValue, forKey: MealPlanningPreferenceKeys.provider)
        }
    }

    var mealPlanningStandingInstructions: String {
        get { String((UserDefaults.standard.string(forKey: "mealPlanning.standingInstructions") ?? "").prefix(2_000)) }
        set {
            objectWillChange.send()
            UserDefaults.standard.set(String(newValue.prefix(2_000)), forKey: "mealPlanning.standingInstructions")
        }
    }
    func start() async {
        guard !hasStarted else { return }
        hasStarted = true
        resetUITestPreferencesIfNeeded()
        MeasurementPreferenceDefaults.initializeMissingOrInvalidValues()
        if opensApplicationStore {
            do {
                try await openApplicationStore(reset: runtimeConfiguration.resetUITestStore)
            } catch {
                storageFailureMessage = RomanescoLocalization.errorMessage(error)
                repository = UnavailableRepository(message: error.localizedDescription)
                photoStore = UnavailablePhotoStore(message: error.localizedDescription)
                isStarting = false
                return
            }
        }
        await finishStarting()
    }

    private func openApplicationStore(reset: Bool) async throws {
        let identifier = runtimeConfiguration.uiTestStoreID
        let pointer = try selectionURL()
        if reset, identifier != nil, FileManager.default.fileExists(atPath: pointer.path) {
            try FileManager.default.removeItem(at: pointer)
        }
        var selection: ApplicationCollectionStorage
        let hasSelection = FileManager.default.fileExists(atPath: pointer.path)
        if hasSelection {
            selection = try JSONDecoder().decode(ApplicationCollectionStorage.self, from: Data(contentsOf: pointer))
        } else {
            let original = ApplicationCollectionStorage(format: .sqlite)
            let hasLegacyFile = FileManager.default.fileExists(atPath: try original.legacyURL(identifier: identifier).path)
            let old = legacyConfigurationStore.load()?.route
            let modern = ensemblesConfigurationStore.load()?.route
            let savedRoute = hasLegacyFile ? old ?? modern : modern ?? old
            let hasLegacyRoute = savedRoute.map { !EnsemblesHouseholdSharingService.isEnsemblesRoute($0) } ?? false
            let legacy = hasLegacyRoute || persistedHouseholdReplacementAttempt() != nil
                || runtimeConfiguration.uiTestCloudAvailable
            selection = ApplicationCollectionStorage(format: legacy ? .sqlite : .coreData, route: savedRoute)
        }
        let opening = selection
        let services = try await Task.detached(priority: .userInitiated) {
            try opening.open(identifier: identifier, reset: reset, mustExist: hasSelection)
        }.value
        if let route = selection.route {
            let modernRoute = EnsemblesHouseholdSharingService.isEnsemblesRoute(route)
            if hasSelection, (selection.format == .coreData) != modernRoute {
                throw DomainError.storage("Stored collection route does not match its database.")
            }
            if let stored = try await services.recipes.currentHousehold() {
                if hasSelection, route.householdID != stored.id { throw DomainError.conflict }
                if !hasSelection, route.householdID != stored.id || modernRoute {
                    // KVS can arrive before the first upgraded launch. A populated local
                    // library must never seed another installation’s published ensemble.
                    selection.route = nil
                }
            }
        }
        try activateStorage(selection, services: services)
    }

    private func activateStorage(_ selection: ApplicationCollectionStorage,
                                 services: ApplicationCollectionStorage.Services, preparedEngine: EnsemblesReplication? = nil) throws {
        var nextEngine = preparedEngine
        if nextEngine == nil, ensemblesService != nil, let route = selection.route,
           EnsemblesHouseholdSharingService.isEnsemblesRoute(route),
           let database = services.recipes as? CoreDataRecipeRepository {
            nextEngine = try EnsemblesReplication(repository: database, route: route,
                containerIdentifier: cloudContainerIdentifier, environment: cloudEnvironment)
        }
        try saveSelection(selection)
        repository = services.recipes
        photoStore = services.photos
        if let ensemblesService {
            if selection.format == .coreData {
                sharingService = ensemblesService
                mutationTransport = nil
                cloudAssets = nil
            } else {
                let legacy = CloudKitHouseholdSharingService(containerIdentifier: cloudContainerIdentifier)
                sharingService = legacy
                mutationTransport = legacyTransport(legacy)
                cloudAssets = CloudKitPhotoAssetTransport(containerIdentifier: cloudContainerIdentifier, routes: legacy)
            }
        }
        ensemblesEngine = nextEngine
        engineRoute = nextEngine == nil ? nil : selection.route
        rebuildSyncCoordinator()
    }

    private func saveSelection(_ selection: ApplicationCollectionStorage) throws {
        try JSONEncoder().encode(selection).write(to: selectionURL(), options: .atomic)
        selectedStorage = selection
    }

    private func legacyTransport(_ service: CloudKitHouseholdSharingService) -> CloudKitMutationTransport {
        CloudKitMutationTransport(containerIdentifier: cloudContainerIdentifier, routes: service,
                                  checkpointNamespace: cloudEnvironment)
    }

    private func synchronize(route: HouseholdCloudRoute) async throws {
        if EnsemblesHouseholdSharingService.isEnsemblesRoute(route), ensemblesService != nil {
            guard let database = repository as? CoreDataRecipeRepository else {
                throw DomainError.cloudBootstrapUnavailable
            }
            if engineRoute != route || ensemblesEngine == nil {
                ensemblesEngine = try EnsemblesReplication(repository: database, route: route,
                    containerIdentifier: cloudContainerIdentifier, environment: cloudEnvironment)
                engineRoute = route
            }
            guard let ensemblesEngine else { throw DomainError.cloudBootstrapUnavailable }
            try await ensemblesEngine.synchronize()
        } else if let syncCoordinator {
            if try await repository.currentHousehold() == nil {
                try await syncCoordinator.synchronize(householdID: route.householdID)
            } else {
                try await syncCoordinator.synchronize(ensuringBootstrap: true)
            }
        } else {
            throw DomainError.cloudBootstrapUnavailable
        }
    }

    private func activeCloudCollection() async throws -> CloudCollectionCandidate? {
        if let ensemblesService { return try await ensemblesService.activeCollection() }
        return try await (mutationTransport as? CloudKitMutationTransport)?.activeCollection()
    }

    private func publish(route: HouseholdCloudRoute, name: String, replacing: EntityID? = nil) async throws {
        if EnsemblesHouseholdSharingService.isEnsemblesRoute(route), let ensemblesService {
            try await ensemblesService.publishActiveCollection(route: route, name: name, replacing: replacing)
        } else if let transport = mutationTransport as? CloudKitMutationTransport {
            try await transport.publishActiveCollection(route: route, name: name, replacing: replacing)
            try await ensemblesService?.publishActiveCollection(route: route, name: name, replacing: replacing)
        }
    }

    private func finishStarting() async {
        await seedUITestStoreIfNeeded()
        await reloadLocalProjections()
        await reloadRecoveryArchives()
        await prepareUITestShareReplacementIfNeeded()
        if selectedStorage?.format == .coreData, persistedHouseholdReplacementAttempt() != nil {
            // The local store pointer commits a completed recovery even if the app
            // exited before it could clear an older SQLite replacement checkpoint.
            try? persistHouseholdReplacementAttempt(nil)
        }
        if persistedHouseholdReplacementAttempt() != nil {
            await resumePendingHouseholdReplacementIfNeeded()
        } else {
            ubiquitousCloudStore?.synchronize()
            await restoreCloudConfigurationIfPresent(preferShared: true)
        }
        observeUbiquitousCloudConfiguration()
        isStarting = false
        if let metadata = startupShareMetadata {
            startupShareMetadata = nil
            await receiveCloudShareInvitation(metadata)
        }
        if persistedHouseholdReplacementAttempt() == nil {
            scheduleBackgroundRefresh()
        }
    }

    func retryPersistentStore() async {
        guard !isStarting else { return }
        isStarting = true
        do {
            try await openApplicationStore(reset: false)
            storageFailureMessage = nil
            errorMessage = nil
            await finishStarting()
        } catch {
            isStarting = false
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
            recipes = try await repository.fetchRecipes(query: RecipeQuery())
            await refreshRecipes()
            let fetchedAnalyses = try await repository.fetchRecipePlanningAnalyses()
            recipePlanningAnalyses = Dictionary(
                fetchedAnalyses.map { ($0.recipeID, $0) },
                uniquingKeysWith: { current, incoming in
                    current.analyzedAt >= incoming.analyzedAt ? current : incoming
                }
            )
            categories = try await repository.fetchCategories()
            shoppingItems = try await repository.fetchShoppingItems()
            let shoppingListSettings = try await repository.fetchShoppingListSettings()
            aisleOrder = shoppingListSettings.aisleOrder
            aisleCustomizations = shoppingListSettings.aisleCustomizations
            measurementDecisions = try await repository.fetchMeasurementDecisions()
            let today = LocalDate(Date())
            let calendar = Calendar(identifier: .iso8601)
            let startDate = calendar.date(byAdding: .day, value: -35, to: today.date) ?? today.date
            let endDate = calendar.date(byAdding: .day, value: 70, to: today.date) ?? today.date
            meals = try await repository.fetchMeals(from: LocalDate(startDate), through: LocalDate(endDate))
#if os(macOS)
            scheduleRecipePlanningAnalysis()
#endif
        } catch { show(error) }
    }

    func recipePlanningAnalysis(for recipe: Recipe) -> RecipePlanningAnalysis? {
        guard let analysis = recipePlanningAnalyses[recipe.id], analysis.isFresh(for: recipe) else {
            return nil
        }
        return analysis
    }

    func isRecipePlanningAnalysisPending(for recipe: Recipe) -> Bool {
        guard recipePlanningAnalysis(for: recipe) == nil,
              let progress = recipePlanningAnalysisProgress,
              progress.isRunning else { return false }
        return true
    }

#if os(macOS)
    private func scheduleRecipePlanningAnalysis() {
        guard !recipePlanningAnalysisUnavailableThisLaunch else { return }
        guard recipePlanningAnalysisTask == nil else {
            recipePlanningAnalysisRescheduleRequested = true
            return
        }
        recipePlanningAnalysisTask = Task(priority: .utility) { [weak self] in
            guard let self else { return }
            await self.runRecipePlanningAnalysisQueue()
            self.recipePlanningAnalysisTask = nil
            if self.recipePlanningAnalysisRescheduleRequested {
                self.recipePlanningAnalysisRescheduleRequested = false
                self.scheduleRecipePlanningAnalysis()
            }
        }
    }

    private func runRecipePlanningAnalysisQueue() async {
        if !recipePlanningAnalysisAvailabilityChecked {
            recipePlanningAnalysisAvailabilityChecked = true
            let status = await recipeTimeAnalyzer.availability()
            guard status == .available else {
                recipePlanningAnalysisUnavailableThisLaunch = true
                return
            }
        }

        do {
            var allRecipesQuery = RecipeQuery()
            allRecipesQuery.sort = .name
            let allRecipes = try await repository.fetchRecipes(query: allRecipesQuery)
            let fetchedAnalyses = try await repository.fetchRecipePlanningAnalyses()
            var analysesByRecipe = Dictionary(
                fetchedAnalyses.map { ($0.recipeID, $0) },
                uniquingKeysWith: { current, incoming in
                    current.analyzedAt >= incoming.analyzedAt ? current : incoming
                }
            )
            recipePlanningAnalyses = analysesByRecipe

            let pendingRecipes = allRecipes.filter {
                !$0.isDeleted && analysesByRecipe[$0.id]?.isFresh(for: $0) != true
            }
            recipePlanningAnalysisProgress = RecipePlanningAnalysisProgress(
                completed: 0,
                total: pendingRecipes.count,
                currentRecipeID: nil,
                currentRecipeName: nil,
                isRunning: !pendingRecipes.isEmpty
            )

            var workItems: [RecipePlanningAnalysisWorkItem] = []
            for recipe in pendingRecipes {
                let fingerprint = recipe.planningAnalysisInputFingerprint
                let attemptKey = "\(recipe.householdID.uuidString)|\(recipe.id.uuidString)|\(RecipePlanningAnalysis.currentAnalysisVersion)|\(fingerprint)"
                guard attemptedRecipePlanningAnalysisInputs.insert(attemptKey).inserted else {
                    recipePlanningAnalysisProgress?.completed += 1
                    continue
                }
                workItems.append(RecipePlanningAnalysisWorkItem(
                    recipeID: recipe.id,
                    householdID: recipe.householdID,
                    recipeName: recipe.name,
                    fingerprint: fingerprint,
                    attemptKey: attemptKey,
                    input: RecipeTimeAnalysisInput(
                        recipeID: recipe.id,
                        fingerprint: fingerprint,
                        name: recipe.name,
                        servings: recipe.servingsText,
                        ingredients: recipe.rawIngredients,
                        directions: recipe.directions,
                        authoredPrepTimeHint: recipe.prepTimeText,
                        authoredCookTimeHint: recipe.cookTimeText,
                        authoredTotalTimeHint: recipe.totalTimeText
                    )
                ))
            }

            let analyzer = recipeTimeAnalyzer
            try await withThrowingTaskGroup(of: RecipePlanningAnalysisWorkOutcome.self) { group in
                var nextIndex = 0

                func submitNext() {
                    guard nextIndex < workItems.count else { return }
                    let item = workItems[nextIndex]
                    nextIndex += 1
                    group.addTask(priority: .utility) {
                        do {
                            return .success(item, try await analyzer.analyze(item.input))
                        } catch is CancellationError {
                            throw CancellationError()
                        } catch {
                            let retryable: Bool
                            switch error as? RecipeTimeAnalysisError {
                            case .unavailable, .generationFailed, .none:
                                retryable = true
                            default:
                                retryable = false
                            }
                            return .failure(item, String(reflecting: error), retryable: retryable)
                        }
                    }
                }

                for _ in 0..<min(Self.maximumConcurrentRecipeAnalyses, workItems.count) {
                    submitNext()
                }

                while let outcome = try await group.next() {
                    try Task.checkCancellation()
                    let item: RecipePlanningAnalysisWorkItem
                    switch outcome {
                    case let .success(completedItem, result):
                        item = completedItem
                        do {
                            try await persistRecipePlanningAnalysis(
                                result,
                                for: completedItem,
                                analysesByRecipe: &analysesByRecipe
                            )
                        } catch is CancellationError {
                            throw CancellationError()
                        } catch {
                            Self.logger.notice(
                                "Recipe planning analysis skipped for \(completedItem.recipeID.uuidString, privacy: .public): \(String(reflecting: error), privacy: .public)"
                            )
                        }
                    case let .failure(failedItem, errorDescription, retryable):
                        item = failedItem
                        if retryable {
                            attemptedRecipePlanningAnalysisInputs.remove(failedItem.attemptKey)
                        }
                        Self.logger.notice(
                            "Recipe planning analysis skipped for \(failedItem.recipeID.uuidString, privacy: .public): \(errorDescription, privacy: .public)"
                        )
                    }

                    recipePlanningAnalysisProgress?.currentRecipeID = item.recipeID
                    recipePlanningAnalysisProgress?.currentRecipeName = item.recipeName
                    recipePlanningAnalysisProgress?.completed += 1
                    submitNext()
                    await Task.yield()
                }
            }
            recipePlanningAnalysisProgress?.currentRecipeID = nil
            recipePlanningAnalysisProgress?.currentRecipeName = nil
            recipePlanningAnalysisProgress?.isRunning = false
        } catch is CancellationError {
            recipePlanningAnalysisProgress?.isRunning = false
            return
        } catch {
            recipePlanningAnalysisProgress?.isRunning = false
            Self.logger.notice("Recipe planning analysis queue stopped: \(String(reflecting: error), privacy: .public)")
        }
    }

    private func persistRecipePlanningAnalysis(
        _ result: RecipeTimeAnalysisResult,
        for item: RecipePlanningAnalysisWorkItem,
        analysesByRecipe: inout [EntityID: RecipePlanningAnalysis]
    ) async throws {
        guard let currentRecipe = try await repository.recipe(id: item.recipeID),
              !currentRecipe.isDeleted,
              currentRecipe.householdID == item.householdID,
              currentRecipe.planningAnalysisInputFingerprint == item.fingerprint else {
            return
        }

        let latestAnalyses = try await repository.fetchRecipePlanningAnalyses()
        let latest = latestAnalyses.first { $0.recipeID == currentRecipe.id }
        if let latest, latest.isFresh(for: currentRecipe) {
            analysesByRecipe[currentRecipe.id] = latest
            recipePlanningAnalyses[currentRecipe.id] = latest
            return
        }

        let analysis = try RecipePlanningAnalysis(
            householdID: currentRecipe.householdID,
            recipeID: currentRecipe.id,
            inputFingerprint: item.fingerprint,
            preparationMinutes: result.prepMinutes,
            cookingMinutes: result.cookMinutes,
            rationale: result.rationale,
            dinnerSuitability: result.dinnerSuitability,
            dinnerSuitabilityRationale: result.dinnerSuitabilityRationale
        ).validated(for: currentRecipe)
        let saved = try await repository.saveRecipePlanningAnalysis(
            analysis,
            expectedRevision: latest?.analysisRevisionID
        )
        analysesByRecipe[currentRecipe.id] = saved
        recipePlanningAnalyses[currentRecipe.id] = saved
    }
#endif
    func createHousehold(name: String) async {
        do {
            household = try await repository.createHousehold(name: name)
            await reload()
        } catch { show(error) }
    }
    func createHousehold(name: String, syncWithCloud: Bool) async {
        await createHousehold(name: name)
        guard syncWithCloud, household != nil else { return }
        _ = await enablePrivateCloudSync()
    }
    func refreshRecipes() async {
        let request = query
        do {
            let results = request == RecipeQuery() ? recipes : try await repository.fetchRecipes(query: request)
            guard query == request else { return }
            libraryResults = results
        } catch { show(error) }
    }
    private func refreshShoppingItemsAfterMutation() async {
        do { shoppingItems = try await repository.fetchShoppingItems() }
        catch { show(error) }
        scheduleBackgroundRefresh()
    }
    func save(_ recipe: Recipe, expectedRevision: UUID?) async -> Bool {
        do {
            let saved = try await repository.saveRecipe(recipe, expectedRevision: expectedRevision)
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
    @discardableResult
    func editShoppingItems(_ edits: [ShoppingItemEdit]) async -> Bool {
        do {
            try await repository.editShoppingItems(edits)
            await refreshShoppingItemsAfterMutation()
            return true
        } catch { show(error); return false }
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
        _ = await saveShoppingListSettings(order: order, customizations: aisleCustomizations)
    }
    @discardableResult
    func saveShoppingListSettings(
        order: [Aisle],
        customizations: [Aisle: AisleCustomization]
    ) async -> Bool {
        do {
            let saved = try await repository.saveShoppingListSettings(ShoppingListSettings(
                aisleOrder: order,
                aisleCustomizations: customizations
            ))
            aisleOrder = saved.aisleOrder
            aisleCustomizations = saved.aisleCustomizations
            scheduleBackgroundRefresh()
            return true
        }
        catch { show(error); return false }
    }
    func aisleName(_ aisle: Aisle) -> String {
        aisleCustomizations[aisle]?.customName ?? aisle.localizedDisplayName
    }
    func aisleColor(_ aisle: Aisle) -> AisleColor {
        aisleCustomizations[aisle]?.color ?? aisle.defaultColor
    }
    /// The cooking scale shown in recipe detail. Device-local and short-lived
    /// (see `RecipeCookingScaleMemory`); never synchronized.
    func cookingScale(for recipeID: EntityID) -> Double {
        cookingScales.multiplier(for: recipeID)
    }

    func setCookingScale(_ multiplier: Double, for recipeID: EntityID) {
        cookingScales.setMultiplier(multiplier, for: recipeID)
        persistCookingScales()
    }

    /// Opening a planned meal shows the recipe at the scale it was planned with.
    func setPlannedCookingScale(_ multiplier: Decimal, for recipeID: EntityID) {
        cookingScales.setPlannedMultiplier(multiplier, for: recipeID)
        persistCookingScales()
    }

    private func persistCookingScales() {
        guard let data = try? JSONEncoder().encode(cookingScales) else { return }
        UserDefaults.standard.set(data, forKey: Self.cookingScalesDefaultsKey(runtimeConfiguration))
    }

    private static func cookingScalesDefaultsKey(_ configuration: AppRuntimeConfiguration) -> String {
        configuration.uiTestStoreID.map { "recipes.cookingScales.\($0)" } ?? "recipes.cookingScales"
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
    func addToMealPlan(recipe: Recipe, on date: LocalDate, slot: MealSlot, multiplier: Decimal) async -> Bool {
        guard let household else { return false }
        let meal = MealEntry(
            householdID: household.id,
            date: date,
            slot: slot,
            recipeID: recipe.id,
            recipeTitleSnapshot: recipe.name,
            multiplier: multiplier
        )
        return await appendMeal(meal, expectedRevision: nil)
    }
    func reorderMeals(_ order: [MealEntry]) async {
        do {
            try await repository.reorderMeals(order)
            scheduleBackgroundRefresh()
        } catch { show(error) }
    }
    @discardableResult
    func appendMeal(_ meal: MealEntry, expectedRevision: UUID?) async -> Bool {
        do {
            let saved = try await repository.appendMeal(meal, expectedRevision: expectedRevision)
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
    @discardableResult
    func acceptMealPlanningDraft(_ draft: MealPlanDraft) async -> Bool {
        guard let household else { return false }
        do {
            let items = draft.assignments.map { assignment in
                MealPlanCommitItem(
                    meal: MealEntry(
                        householdID: household.id,
                        date: assignment.date,
                        slot: assignment.slot,
                        recipeID: assignment.recipeID,
                        recipeTitleSnapshot: assignment.recipeTitle,
                        multiplier: assignment.multiplier
                    ),
                    expectedRecipeRevision: assignment.recipeRevisionID
                )
            }
            _ = try await repository.saveMealPlan(items)
            if let first = draft.assignments.map(\.date).min(),
               let last = draft.assignments.map(\.date).max() {
                await refreshMeals(from: first, through: last)
            }
            scheduleBackgroundRefresh()
            return true
        } catch {
            show(error)
            return false
        }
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
            let portable = try await portableHouseholdWithAssets()
            let data = try await Task.detached(priority: .userInitiated) { try PortableHouseholdCodec.encode(portable) }.value
            guard data.count <= AppFileLimits.maximumPortableBackupBytes else {
                throw DomainError.validation("The backup is too large to export safely.")
            }
            return data
        }
        catch { show(error); return nil }
    }

    private func portableHouseholdWithAssets(replica: (any PhotoAssetStore)? = nil) async throws -> PortableHousehold {
        var portable = try await repository.exportHousehold()
        let hashes = Set(portable.recipes.flatMap { $0.photos.map(\.assetHash) })
        let householdID = portable.household.id
        let route = restoredCloudRoute()
        var cloud: (any CloudPhotoAssetTransport)?
        if route?.householdID == householdID { cloud = cloudAssets }
        if cloud == nil, ensemblesService != nil,
           let legacy = legacyConfigurationStore.load(for: householdID)?.route,
           CloudKitMutationTransport.householdID(fromZoneName: legacy.zoneName) == householdID {
            let service = CloudKitHouseholdSharingService(containerIdentifier: cloudContainerIdentifier)
            await service.restore(route: legacy)
            cloud = CloudKitPhotoAssetTransport(containerIdentifier: cloudContainerIdentifier, routes: service)
        }
        let missing = try await photoStore.recoverMissingJPEGs(hashes, householdID: householdID, replica: replica, cloud: cloud)
        func missingPhotoError(_ hashes: Set<String>) -> NSError {
            let titles = Set(portable.recipes.filter { recipe in
                recipe.photos.contains { hashes.contains($0.assetHash) }
            }.map(\.name)).sorted().joined(separator: ", ")
            return NSError(domain: "Romanesco.Backup", code: 1, userInfo: [
                NSLocalizedDescriptionKey: RomanescoLocalization.format("error.backupMissingPhotos", table: "Generated", titles)
            ])
        }
        guard missing.isEmpty else { throw missingPhotoError(missing) }
        var totalAssetBytes = 0
        for hash in hashes {
            guard let data = try await photoStore.data(for: hash) else {
                throw missingPhotoError([hash])
            }
            let (nextTotal, overflow) = totalAssetBytes.addingReportingOverflow(data.count)
            guard !overflow, nextTotal <= AppFileLimits.maximumPortableAssetBytes else {
                throw DomainError.validation("The photo library is too large to export safely in this backup format.")
            }
            totalAssetBytes = nextTotal
            portable.assets[hash] = data
        }
        return portable
    }

    private func createRecoveryArchive(replica: (any PhotoAssetStore)? = nil) async throws -> EntityID {
        guard let recoveryArchiveStore else {
            throw DomainError.storage("Recovery archive storage is unavailable.")
        }
        let summary = try await recoveryArchiveStore.save(try await portableHouseholdWithAssets(replica: replica))
        await reloadRecoveryArchives()
        return summary.id
    }

    private func reloadRecoveryArchives() async {
        guard let recoveryArchiveStore else {
            recoveryArchives = []
            return
        }
        recoveryArchives = (try? await recoveryArchiveStore.summaries()) ?? []
    }

    func restoreRecoveryArchive(_ summary: HouseholdRecoveryArchiveSummary) async -> Bool {
        guard let recoveryArchiveStore else { return false }
        isBusy = true
        defer { isBusy = false }
        do {
            let target = try await recoveryArchiveStore.load(id: summary.id)
            let rollbackID = household == nil ? nil : try await createRecoveryArchive()
            if opensApplicationStore {
                try await activateRecoveredCollection(target)
            } else {
                do {
                    try await repository.resetForHouseholdReplacement()
                    try await photoStore.removeAll()
                    try await photoStore.saveJPEGBatch(target.assets)
                    try await repository.restoreHousehold(target)
                } catch {
                    if let rollbackID {
                        let rollback = try await recoveryArchiveStore.load(id: rollbackID)
                        try await repository.resetForHouseholdReplacement()
                        try await photoStore.saveJPEGBatch(rollback.assets)
                        try await repository.restoreHousehold(rollback)
                    }
                    throw error
                }
                cloudConfigurationStore.clear()
            }
            try persistHouseholdReplacementAttempt(nil)
            cloudStatus = HouseholdShareStatus(state: .localOnly)
            await reloadLocalProjections()
            await reloadRecoveryArchives()
            return true
        } catch {
            show(error)
            await reloadLocalProjections()
            return false
        }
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
    private func activateRecoveredCollection(_ portable: PortableHousehold) async throws {
        backgroundRefreshTask?.cancel()
        await backgroundRefreshTask?.value
        let next = ApplicationCollectionStorage(format: .coreData, generation: UUID())
        let identifier = runtimeConfiguration.uiTestStoreID
        let services = try await Task.detached(priority: .userInitiated) {
            try next.open(identifier: identifier)
        }.value
        try await services.photos.saveJPEGBatch(portable.assets)
        try await services.recipes.restoreHousehold(portable)
        guard let database = services.recipes as? CoreDataRecipeRepository else { throw DomainError.cloudBootstrapUnavailable }
        try database.verifySynchronizedCollection(householdID: portable.household.id)
        try activateStorage(next, services: services)
        lastSuccessfulCloudSyncAt = nil
    }

    func replaceFailedStore(fromPortableBackup data: Data) async -> Bool {
        guard !isStarting else { return false }
        isStarting = true
        defer { isStarting = false }
        do {
            guard data.count <= AppFileLimits.maximumPortableBackupBytes else {
                throw DomainError.validation("The selected backup is too large to import safely.")
            }
            let portable = try await Task.detached(priority: .userInitiated) {
                try PortableHouseholdCodec.decode(data)
            }.value
            try await activateRecoveredCollection(portable)
            try persistHouseholdReplacementAttempt(nil)
            storageFailureMessage = nil
            await finishStarting()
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
    func saveClipboardDraft(_ draft: ClipboardRecipeDraft, previewData: Data?) async -> Bool {
        var recipe = draft.recipe
        if let url = draft.imageURL {
            do {
                let bytes: Data
                if let previewData { bytes = previewData }
                else { bytes = try await clipboardImporter.previewImageData(from: url) }
                let hash = try await photoStore.saveJPEG(bytes)
                recipe.photos.append(PhotoReference(assetHash: hash, originalFilename: url.lastPathComponent, role: .primary))
            } catch { show(error); return false }
        }
        return await save(recipe, expectedRevision: nil)
    }

    func importClipboard(_ text: String) async throws -> [ClipboardRecipeDraft] {
        guard let household else { return [] }
        return try await clipboardImporter.prepare(text, householdID: household.id)
    }

    func enablePrivateCloudSync() async -> CloudActivationResult {
        guard let household, let sharingService else {
            errorMessage = String(localized: "iCloud ist auf diesem Gerät nicht verfügbar.")
            return .failed
        }
        do {
            let route: HouseholdCloudRoute
            let active = try await activeCloudCollection()
            if let active, requiresIndependentStore(for: active.route) ||
                (ensemblesService != nil && selectedStorage?.route == nil) {
                prepareCloudCollectionSwitch(from: household, to: active)
                return .confirmationRequired
            }
            switch CloudActivationDecision.decide(
                localHouseholdID: household.id,
                activeCollection: active
            ) {
            case .confirmReplacement(let active):
                    prepareCloudCollectionSwitch(from: household, to: active)
                    return .confirmationRequired
            case .synchronizeExisting(let active):
                route = active.route
                await sharingService.restore(route: route)
            case .createCloudCollection:
                route = await sharingService.registerOwner(householdID: household.id)
            }

            if EnsemblesHouseholdSharingService.isEnsemblesRoute(route) {
                // Reopen the same capture history after a crash, even if the first upload
                // had not finished when the process exited.
                if var selection = selectedStorage, selection.route != route {
                    selection.route = route
                    try saveSelection(selection)
                }
            }
            try await synchronize(route: route)
            await reloadLocalProjections()
            try await publish(route: route, name: household.name)
            try persistCloudRoute(route)
            recordSuccessfulCloudSync(for: household.id)
            _ = await householdShareStatus()
            return .enabled
        } catch {
            Self.logger.error("Cloud synchronization failed: \(String(reflecting: error), privacy: .public)")
            errorMessage = RomanescoLocalization.format(
                "error.cloudSync",
                table: "Generated",
                RomanescoLocalization.errorMessage(error)
            )
            return .failed
        }
    }

    private func requiresIndependentStore(for route: HouseholdCloudRoute) -> Bool {
        guard ensemblesService != nil, let selectedStorage else { return false }
        let newFormat: ApplicationCollectionStorage.Format = EnsemblesHouseholdSharingService.isEnsemblesRoute(route) ? .coreData : .sqlite
        return newFormat != selectedStorage.format || selectedStorage.route.map { $0 != route } == true
    }

    func upgradeLegacyCloudCollection() async {
        guard canUpgradeLegacyCloud, !isAcceptingCloudShare, let oldRoute = restoredCloudRoute(),
              let oldStorage = selectedStorage, let ensemblesService else { return }
        cloudCollectionProgress = CloudCollectionProgress()
        defer { cloudCollectionProgress = nil }
        backgroundRefreshTask?.cancel()
        await backgroundRefreshTask?.value
        do {
            if let active = try await activeCloudCollection(), active.route != oldRoute {
                guard let household else { throw DomainError.cloudBootstrapUnavailable }
                prepareCloudCollectionSwitch(from: household, to: active)
                return
            }
            try await synchronize(route: oldRoute)
            let newRoute = await ensemblesService.registerMigratedOwner(householdID: oldRoute.householdID)
            try await switchProductionCollection(to: newRoute,
                importing: oldStorage.legacyURL(identifier: runtimeConfiguration.uiTestStoreID))
            await reloadLocalProjections()
            _ = await householdShareStatus()
            await refreshHouseholdParticipants()
        } catch { show(error) }
    }

    private func prepareCloudCollectionSwitch(
        from localHousehold: Household,
        to candidate: CloudCollectionCandidate
    ) {
        guard pendingCloudShareMetadata == nil else { return }
        pendingCloudShareAcceptance = PendingCloudShareAcceptance(
            existingCollectionName: localHousehold.name,
            invitedCollectionName: candidate.name,
            reason: .existingICloudCollection
        )
        pendingDirectCloudShareAcceptance = HouseholdShareAcceptance(
            householdID: candidate.id,
            route: candidate.route
        )
    }

    func createHouseholdShare() async -> URL? {
        if runtimeConfiguration.uiTestParticipants {
            return URL(string: "https://www.icloud.com/share/romanesco-ui-test")
        }
        guard let household, let sharingService else { return nil }
        do {
            if ensemblesService != nil, restoredCloudRoute() == nil {
                guard await enablePrivateCloudSync() == .enabled else { return nil }
            }
            if let route = restoredCloudRoute() {
                try await synchronize(route: route)
                try await publish(route: route, name: household.name)
                recordSuccessfulCloudSync(for: household.id)
            }
            let invitationTitle = "Open in Romanesco: " + household.name
            let invitation = try await sharingService.createShare(
                householdID: household.id,
                title: invitationTitle
            )
            if restoredCloudRoute() == nil {
                try await synchronize(route: invitation.route)
                recordSuccessfulCloudSync(for: household.id)
            }
            try persistCloudRoute(invitation.route, ownerHasShare: true)
            cloudStatus = HouseholdShareStatus(state: .ownerShared, route: invitation.route)
            _ = await householdShareStatus()
            return invitation.url
        } catch { show(error); return nil }
    }

    func householdShareControllerPreparation() async -> CloudKitShareControllerPreparation? {
        if runtimeConfiguration.uiTestParticipants { return nil }
        guard let household else { return nil }
        do {
            if let service = sharingService as? EnsemblesHouseholdSharingService {
                return try await service.controllerPreparation(for: household.id)
            }
            return try await (sharingService as? CloudKitHouseholdSharingService)?.controllerPreparation(for: household.id)
        } catch { show(error); return nil }
    }

    func householdShareStatus() async -> HouseholdShareStatus {
        if runtimeConfiguration.uiTestParticipants {
            let value = HouseholdShareStatus(state: .ownerShared, participantCount: 3)
            cloudStatus = value
            return value
        }
        guard let household, let sharingService, ensemblesService == nil || restoredCloudRoute() != nil else {
            let value = HouseholdShareStatus(state: .localOnly)
            cloudStatus = value
            return value
        }
        do {
            var value = try await sharingService.status(for: household.id)
            if let route = value.route, route.role == .owner {
                try persistCloudRoute(route, ownerHasShare: value.state == .ownerShared)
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
                HouseholdCloudParticipant(cloudIdentity: "ui-owner", suggestedName: nil,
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
            householdMembers = try await repository.fetchHouseholdMembers()
            let inferredMembers = HouseholdParticipantAliasReconciler.inferredCurrentUserMembers(
                householdID: household.id,
                participants: participants,
                existingMembers: householdMembers
            )
            for member in inferredMembers {
                _ = try await repository.saveHouseholdMember(member)
            }
            if !inferredMembers.isEmpty {
                householdMembers = try await repository.fetchHouseholdMembers()
                scheduleBackgroundRefresh()
            }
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
            if !(await synchronizeNow()) {
                scheduleBackgroundRefresh()
            }
            return true
        } catch { show(error); return false }
    }

    func revokePendingHouseholdInvitation(for participant: HouseholdCloudParticipant) async -> Bool {
        guard participant.state == .pending, participant.role != .owner, !participant.isCurrentUser,
              let household else { return false }
        if runtimeConfiguration.uiTestParticipants {
            cloudParticipants.removeAll { $0.cloudIdentity == participant.cloudIdentity }
            return true
        }
        guard let sharingService else { return false }
        do {
            try await sharingService.revokePendingInvitation(
                householdID: household.id,
                cloudIdentity: participant.cloudIdentity
            )
            await refreshHouseholdParticipants()
            _ = await householdShareStatus()
            return true
        } catch { show(error); return false }
    }

    private func invitationService(_ metadata: CKShare.Metadata) -> (any HouseholdSharingService)? {
        guard let ensemblesService else { return sharingService }
        if EnsemblesHouseholdSharingService.isEnsemblesInvitation(metadata) { return ensemblesService }
        return CloudKitHouseholdSharingService(containerIdentifier: cloudContainerIdentifier)
    }

    func receiveCloudShareInvitation(_ metadata: CKShare.Metadata) async {
        if isStarting {
            startupShareMetadata = metadata
            return
        }
        guard storageFailureMessage == nil, let sharingService = invitationService(metadata) else { return }
        do {
            if ensemblesService != nil, metadata.containerIdentifier != cloudContainerIdentifier {
                throw DomainError.accessDenied
            }
            let invitedHouseholdID = try await sharingService.invitationHouseholdID(from: metadata)
            if let currentHousehold = try await repository.currentHousehold(),
               (currentHousehold.id != invitedHouseholdID || (ensemblesService != nil &&
                    (selectedStorage?.route?.zoneID != metadata.share.recordID.zoneID ||
                     selectedStorage?.route?.role != .participant))) {
                pendingCloudShareAcceptance = PendingCloudShareAcceptance(
                    existingCollectionName: currentHousehold.name,
                    invitedCollectionName: metadata.share[CKShare.SystemFieldKey.title] as? String
                        ?? String(localized: "Geteilte Sammlung")
                )
                pendingDirectCloudShareAcceptance = nil
                pendingCloudShareMetadata = metadata
                return
            }
            await acceptCloudShare(metadata, replacingExistingCollection: false)
        } catch { show(error) }
    }

    func confirmCloudShareReplacement() {
        let metadata = pendingCloudShareMetadata
        let directAcceptance = pendingDirectCloudShareAcceptance
        pendingCloudShareAcceptance = nil
        pendingCloudShareMetadata = nil
        pendingDirectCloudShareAcceptance = nil
        if let metadata {
            Task { await acceptCloudShare(metadata, replacingExistingCollection: true) }
        } else if let directAcceptance {
            Task { await replaceWithAcceptedCloudShare(directAcceptance) }
        }
    }

    func cancelCloudShareReplacement() {
        pendingCloudShareAcceptance = nil
        pendingCloudShareMetadata = nil
        pendingDirectCloudShareAcceptance = nil
    }

    private func replaceWithAcceptedCloudShare(_ acceptance: HouseholdShareAcceptance) async {
        guard !isAcceptingCloudShare else { return }
        cloudCollectionProgress = CloudCollectionProgress()
        defer { cloudCollectionProgress = nil }
        do {
            try await completeAcceptedCloudShareReplacement(acceptance)
        } catch { show(error) }
    }

    private func completeAcceptedCloudShareReplacement(
        _ acceptance: HouseholdShareAcceptance
    ) async throws {
        backgroundRefreshTask?.cancel()
        await backgroundRefreshTask?.value
        backgroundRefreshTask = nil
        backgroundRefreshRequested = false
        if ensemblesService != nil {
            try await switchProductionCollection(to: acceptance.route)
        } else {
            try await performHouseholdReplacement(HouseholdReplacementAttempt(acceptance: acceptance))
        }
        advanceCloudCollectionProgress(to: .opening)
        await reload()
        _ = await householdShareStatus()
        await refreshHouseholdParticipants()
    }

    private func acceptCloudShare(
        _ metadata: CKShare.Metadata,
        replacingExistingCollection: Bool
    ) async {
        guard let sharingService = invitationService(metadata) else { return }
        guard !isAcceptingCloudShare else { return }
        cloudCollectionProgress = CloudCollectionProgress()
        defer { cloudCollectionProgress = nil }
        do {
            let acceptance = try await sharingService.acceptShare(metadata: metadata)
            if replacingExistingCollection || (ensemblesService != nil && selectedStorage?.route != acceptance.route) {
                try await completeAcceptedCloudShareReplacement(acceptance)
                return
            } else {
                advanceCloudCollectionProgress(to: .synchronizing)
                try await synchronize(route: acceptance.route)
                recordSuccessfulCloudSync(for: acceptance.householdID)
                if let transport = mutationTransport as? CloudKitMutationTransport,
                   let restored = try await repository.currentHousehold() {
                    let previousActiveID = try await transport.activeCollection()?.id
                    try await transport.publishActiveCollection(
                        route: acceptance.route,
                        name: restored.name,
                        replacing: previousActiveID
                    )
                }
                try persistCloudRoute(acceptance.route)
                cloudStatus = HouseholdShareStatus(state: .participant, route: acceptance.route)
            }
            advanceCloudCollectionProgress(to: .opening)
            await reload()
            _ = await householdShareStatus()
            await refreshHouseholdParticipants()
        } catch { show(error) }
    }

    /// Download into independent stores. Until the candidate verifies and has a local
    /// recovery archive, every application entry point still points at the original.
    private func switchProductionCollection(to route: HouseholdCloudRoute,
                                            importing legacyURL: URL? = nil) async throws {
        let source = repository
        let legacySource = source as? LocalRepository
        let modernSource = source as? CoreDataRecipeRepository
        try await legacySource?.setReadOnlyForCutover(true)
        modernSource?.setReadOnlyForCutover(true)
        do {
            if legacyURL != nil, let legacySource, !(try await legacySource.pendingMutations()).isEmpty {
                throw DomainError.conflict
            }
            try await prepareAndSelectCollection(route, importing: legacyURL)
        } catch {
            try await legacySource?.setReadOnlyForCutover(false)
            modernSource?.setReadOnlyForCutover(false)
            throw error
        }
    }

    private func prepareAndSelectCollection(_ route: HouseholdCloudRoute, importing legacyURL: URL?) async throws {
        guard let ensemblesService else { throw DomainError.cloudBootstrapUnavailable }
        let isEnsembles = EnsemblesHouseholdSharingService.isEnsemblesRoute(route)
        let previousActive = try await activeCloudCollection()
        let candidate = ApplicationCollectionStorage(format: isEnsembles ? .coreData : .sqlite,
                                                     generation: UUID(), route: route)
        let identifier = runtimeConfiguration.uiTestStoreID
        let services = try await Task.detached(priority: .userInitiated) {
            try candidate.open(identifier: identifier, importing: legacyURL)
        }.value
        let nextEngine: EnsemblesReplication?
        let candidateTransport: CloudKitMutationTransport?
        if isEnsembles, let store = services.recipes as? CoreDataRecipeRepository {
            let engine = try EnsemblesReplication(repository: store, route: route,
                containerIdentifier: cloudContainerIdentifier, environment: cloudEnvironment)
            nextEngine = engine
            candidateTransport = nil
            try await engine.synchronize(progress: cloudCollectionProgressReporter())
            if legacyURL != nil {
                try await verifyPublishedMigration(route: route, source: repository)
            }
        } else {
            advanceCloudCollectionProgress(to: .synchronizing)
            let legacy = CloudKitHouseholdSharingService(containerIdentifier: cloudContainerIdentifier)
            await legacy.restore(route: route)
            let transport = legacyTransport(legacy)
            candidateTransport = transport
            let assets = CloudKitPhotoAssetTransport(containerIdentifier: cloudContainerIdentifier, routes: legacy)
            let sync = SyncCoordinator(repository: services.recipes, transport: transport,
                                       photos: PhotoAssetSynchronizer(local: services.photos, cloud: assets))
            try await sync.synchronize(householdID: route.householdID)
            nextEngine = nil
        }
        advanceCloudCollectionProgress(to: .verifying)
        guard let restored = try await services.recipes.currentHousehold(), restored.id == route.householdID else {
            throw DomainError.cloudBootstrapUnavailable
        }
        guard try await activeCloudCollection()?.route == previousActive?.route else { throw DomainError.conflict }
        if isEnsembles, legacyURL == nil, let source = selectedStorage,
           try await repository.currentHousehold()?.id == route.householdID,
           let destination = services.recipes as? CoreDataRecipeRepository {
            if let modern = repository as? CoreDataRecipeRepository {
                try destination.preserveLocalHistory(from: modern)
            } else if source.format == .sqlite {
                try destination.preserveLocalHistory(fromLegacyURL: source.legacyURL(identifier: identifier))
            }
        }
        let previousID = previousActive?.id
        if let current = try await repository.currentHousehold() {
            advanceCloudCollectionProgress(to: .backingUp)
            _ = try await createRecoveryArchive(replica: current.id == restored.id ? services.photos : nil)
        }
        advanceCloudCollectionProgress(to: .opening)
        if isEnsembles {
            try await ensemblesService.publishActiveCollection(route: route, name: restored.name, replacing: previousID)
        } else {
            try await candidateTransport?.publishActiveCollection(route: route, name: restored.name, replacing: previousID)
            try await ensemblesService.publishActiveCollection(route: route, name: restored.name, replacing: previousID)
        }
        try activateStorage(candidate, services: services, preparedEngine: nextEngine)
        await sharingService?.restore(route: route)
        try persistCloudRoute(route)
        recordSuccessfulCloudSync(for: route.householdID)
        availableCloudCollections = []
    }

    private func verifyPublishedMigration(route: HouseholdCloudRoute, source: any RecipeRepository) async throws {
        advanceCloudCollectionProgress(to: .verifying)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let replica = try CoreDataRecipeRepository(storeURL: directory.appendingPathComponent("verification.sqlite"))
        let engine = try EnsemblesReplication(repository: replica, route: route,
            containerIdentifier: cloudContainerIdentifier, environment: cloudEnvironment)
        try await engine.synchronize(progress: cloudCollectionProgressReporter(verifying: true))
        let expected = try await source.exportHousehold()
        let recovered = try await replica.exportHousehold()
        guard recovered.hasSameReplicatedContent(as: expected) else {
            throw DomainError.cloudBootstrapUnavailable
        }
    }

    private func advanceCloudCollectionProgress(to stage: CloudCollectionProgress.Stage, fraction: Double = 0) {
        guard var progress = cloudCollectionProgress, progress.advance(to: stage, fraction: fraction) else { return }
        cloudCollectionProgress = progress
    }

    private func cloudCollectionProgressReporter(
        verifying: Bool = false
    ) -> (@Sendable (EnsemblesReplication.SynchronizationProgress) -> Void)? {
        guard let operationID = cloudCollectionProgress?.id else { return nil }
        return { [weak self] event in
            Task { @MainActor in
                guard let self, self.cloudCollectionProgress?.id == operationID else { return }
                switch event {
                case .attaching(let fraction):
                    self.advanceCloudCollectionProgress(to: verifying ? .verifying : .attaching,
                                                        fraction: verifying ? fraction / 2 : fraction)
                case .synchronizing(let fraction):
                    self.advanceCloudCollectionProgress(to: verifying ? .verifying : .synchronizing,
                                                        fraction: verifying ? (1 + fraction) / 2 : fraction)
                }
            }
        }
    }

    private func prepareUITestShareReplacementIfNeeded() async {
        guard runtimeConfiguration.uiTestShareReplacementWarning, let household else { return }
        pendingCloudShareAcceptance = PendingCloudShareAcceptance(
            existingCollectionName: household.name,
            invitedCollectionName: String(localized: "Geteilte Sammlung")
        )
        guard runtimeConfiguration.uiTestCloudAvailable,
              let transport = mutationTransport as? InMemoryMutationTransport else { return }
        do {
            let owner = InMemoryRepository()
            let sharedHousehold = try await owner.createHousehold(name: "Geteilte Sammlung")
            _ = try await owner.saveRecipe(
                Recipe(householdID: sharedHousehold.id, name: "Geteiltes Testrezept"),
                expectedRevision: nil
            )
            try await SyncCoordinator(repository: owner, transport: transport).synchronize()
            pendingDirectCloudShareAcceptance = HouseholdShareAcceptance(
                householdID: sharedHousehold.id,
                route: HouseholdCloudRoute(
                    householdID: sharedHousehold.id,
                    role: .participant,
                    database: .sharedDatabase,
                    zoneName: InMemoryHouseholdSharingService.zoneName(for: sharedHousehold.id),
                    ownerRecordName: "ui-test-owner"
                )
            )
        } catch { show(error) }
    }

    private func performHouseholdReplacement(
        _ attempt: HouseholdReplacementAttempt
    ) async throws {
        guard let sharingService, let syncCoordinator, let mutationTransport else { return }
        let repository = repository
        let cloudAssets = cloudAssets
        let usesUITestInvitation = runtimeConfiguration.uiTestShareReplacementWarning && mutationTransport is InMemoryMutationTransport
        let sourceHouseholdID = try await repository.currentHousehold()?.id
        let actions = HouseholdReplacementActions(
            validateTarget: { acceptance in
                if usesUITestInvitation {
                    // Keep the real progress overlay observable while this in-memory fixture validates.
                    try await Task.sleep(for: .seconds(3))
                }
                await sharingService.restore(route: acceptance.route)
                let stagingRepository = InMemoryRepository()
                try await mutationTransport.prepare(householdID: acceptance.householdID)
                let preview = try await mutationTransport.fetchChanges(householdID: acceptance.householdID, fullHistory: true)
                try await stagingRepository.applyRemoteMutations(preview.mutations)
                guard try await stagingRepository.currentHousehold()?.id == acceptance.householdID else {
                    throw DomainError.cloudBootstrapUnavailable
                }
                if let cloudAssets {
                    let hashes = await stagingRepository.fetchPhotoHashes(householdID: acceptance.householdID)
                    let available = try await cloudAssets.existingJPEGHashes(
                        hashes,
                        householdID: acceptance.householdID
                    )
                    let missing = hashes.subtracting(available)
                    guard missing.isEmpty else { throw MissingCloudPhotosError(count: missing.count) }
                }
            },
            createRecoveryArchive: { [weak self] in
                guard let self else { throw DomainError.storage("Romanesco is no longer available.") }
                return try await self.createRecoveryArchive()
            },
            resetLocalData: {
                try await repository.resetForHouseholdReplacement()
            },
            activateRoute: { route in
                await sharingService.restore(route: route)
            },
            synchronize: { [weak self] householdID in
                try await syncCoordinator.synchronize(householdID: householdID)
                guard let restored = try await repository.currentHousehold() else {
                    throw DomainError.cloudBootstrapUnavailable
                }
                if let transport = mutationTransport as? CloudKitMutationTransport {
                    try await transport.publishActiveCollection(
                        route: attempt.acceptance.route,
                        name: restored.name,
                        replacing: sourceHouseholdID
                    )
                }
                try await MainActor.run {
                    try self?.persistCloudRoute(attempt.acceptance.route)
                    self?.recordSuccessfulCloudSync(for: householdID)
                }
            },
            removeLocalPhotos: {
                // The recovery archive owns the previous collection's bytes. Keep
                // unreferenced local files for now rather than deleting the newly
                // downloaded target assets; content-addressed storage makes this safe.
            }
        )
        try await HouseholdReplacementCoordinator.run(
            attempt,
            actions: actions,
            checkpoint: { [weak self] value in
                try await MainActor.run {
                    try self?.persistHouseholdReplacementAttempt(value)
                    switch value?.phase {
                    case .acceptedRemotely: self?.advanceCloudCollectionProgress(to: .verifying)
                    case .targetValidated: self?.advanceCloudCollectionProgress(to: .backingUp)
                    default: self?.advanceCloudCollectionProgress(to: .opening)
                    }
                }
            }
        )
    }

    private func resumePendingHouseholdReplacementIfNeeded() async {
        guard let attempt = persistedHouseholdReplacementAttempt(),
              !isAcceptingCloudShare else { return }
        cloudCollectionProgress = CloudCollectionProgress()
        defer { cloudCollectionProgress = nil }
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
        guard persistedHouseholdReplacementAttempt() == nil else { return }
        guard let sharingService else {
            cloudStatus = HouseholdShareStatus(state: .localOnly)
            return
        }
        let saved = cloudConfigurationStore.load(for: household?.id, preferShared: preferShared)
        // An explicitly restored local backup stays local until the user enables sync.
        if selectedStorage?.generation != nil, selectedStorage?.route == nil {
            cloudStatus = HouseholdShareStatus(state: .localOnly)
            return
        }
        let route = selectedStorage?.route ?? saved?.route
        guard let route else {
            cloudStatus = HouseholdShareStatus(state: .localOnly)
            if household == nil { await discoverCloudCollections() }
            return
        }
        if let household, household.id != route.householdID { return }
        if let household, let incoming = saved?.route, incoming != route || selectedStorage?.route == nil {
            prepareCloudCollectionSwitch(from: household, to: CloudCollectionCandidate(route: incoming, name: household.name))
            return
        }
        if requiresIndependentStore(for: route) {
            if let household {
                prepareCloudCollectionSwitch(from: household, to: CloudCollectionCandidate(route: route, name: household.name))
            } else {
                availableCloudCollections = [CloudCollectionCandidate(route: route, name: String(localized: "Geteilte Sammlung"))]
            }
            return
        }
        await sharingService.restore(route: route)
        if household != nil {
            // A saved collection is usable immediately, including when iCloud is unreachable.
            // Restore the actual last result here; the foreground refresh updates it separately.
            let configuration = saved?.route == route ? saved : nil
            let state = configuration?.statusState ?? (route.role == .participant ? .participant : .ownerPrivate)
            let neverSynced = cloudConfigurationStore.lastSuccessfulSync(for: route.householdID) == nil
            cloudStatus = HouseholdShareStatus(state: state == .ownerPrivate && neverSynced ? .localOnly : state,
                                               route: route)
            return
        }
        do {
            if let active = try await activeCloudCollection(), active.route != route {
                availableCloudCollections = [active]
                return
            }
            try await synchronize(route: route)
            await reloadLocalProjections()
            guard household?.id == route.householdID else { throw DomainError.cloudBootstrapUnavailable }
            try persistCloudRoute(route)
            recordSuccessfulCloudSync(for: route.householdID)
            availableCloudCollections = []
        } catch {
            Self.logger.error("Cloud route restoration failed: \(String(reflecting: error), privacy: .public)")
            await discoverCloudCollections()
            errorMessage = RomanescoLocalization.format("error.cloudSync", table: "Generated",
                                                        RomanescoLocalization.errorMessage(error))
            return
        }
        _ = await householdShareStatus()
    }

    private func discoverCloudCollections() async {
        guard household == nil, let ensemblesService else { return }
        do {
            if let active = try await activeCloudCollection() {
                availableCloudCollections = [active]
            } else {
                availableCloudCollections = try await ensemblesService.discoverBootstrapCollections()
                let legacy = CloudKitHouseholdSharingService(containerIdentifier: cloudContainerIdentifier)
                let old = try await legacyTransport(legacy).discoverBootstrapCollections()
                let ids = Set(availableCloudCollections.map(\.id))
                availableCloudCollections.append(contentsOf: old.filter { !ids.contains($0.id) })
            }
        } catch {
            Self.logger.error("Cloud collection discovery failed: \(String(reflecting: error), privacy: .public)")
        }
    }

    func useCloudCollection(_ candidate: CloudCollectionCandidate) async {
        guard household == nil, !isAcceptingCloudShare else { return }
        await replaceWithAcceptedCloudShare(HouseholdShareAcceptance(householdID: candidate.id, route: candidate.route))
    }

    private func restoredCloudRoute() -> HouseholdCloudRoute? {
        if let selectedStorage { return selectedStorage.route }
        return cloudConfigurationStore.load(for: household?.id)?.route
    }

    private func persistCloudRoute(_ route: HouseholdCloudRoute, ownerHasShare: Bool? = nil) throws {
        let existing = cloudConfigurationStore.load(for: route.householdID)
        let configuration = HouseholdCloudConfiguration(
            route: route,
            ownerHasShare: ownerHasShare ?? existing?.ownerHasShare ?? false
        )
        if var selection = selectedStorage, selection.route != route {
            selection.route = route
            try saveSelection(selection)
        }
        try cloudConfigurationStore.save(configuration)
        ubiquitousCloudStore?.synchronize()
    }

    private func restoreLastSuccessfulCloudSync(for householdID: EntityID?) {
        lastSuccessfulCloudSyncAt = selectedStorage?.generation != nil && selectedStorage?.route == nil
            ? nil : householdID.flatMap(cloudConfigurationStore.lastSuccessfulSync(for:))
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
                guard self?.persistedHouseholdReplacementAttempt() == nil else { return }
                await self?.restoreCloudConfigurationIfPresent(preferShared: true)
            }
        }
    }

    private func rebuildSyncCoordinator() {
        let photos = cloudAssets.map { PhotoAssetSynchronizer(local: photoStore, cloud: $0) }
        syncCoordinator = mutationTransport.map { SyncCoordinator(repository: repository, transport: $0, photos: photos) }
    }

    private func scheduleBackgroundRefresh() {
        guard syncCoordinator != nil || ensemblesService != nil, !isAcceptingCloudShare, persistedHouseholdReplacementAttempt() == nil else { return }
        backgroundRefreshRequested = true
        guard backgroundRefreshTask == nil else { return }
        backgroundRefreshTask = Task { [weak self] in
            guard let self else { return }
            var succeeded = true
            repeat {
                self.backgroundRefreshRequested = false
                succeeded = await self.performBackgroundRefresh()
            } while self.backgroundRefreshRequested && !Task.isCancelled
            self.lastBackgroundRefreshSucceeded = succeeded
            self.backgroundRefreshTask = nil
        }
    }

    /// Pushes local mutations and fetches remote changes after foreground,
    /// local-mutation, and CloudKit push-notification invalidations.
    func scheduleAutomaticCloudRefresh() {
        scheduleBackgroundRefresh()
    }

#if os(macOS)
    func refreshIfCloudIsIdle() {
        guard !isStarting, backgroundRefreshTask == nil, pendingCloudShareAcceptance == nil,
              restoredCloudRoute() != nil,
              lastSuccessfulCloudSyncAt.map({ Date().timeIntervalSince($0) >= 55 }) ?? true else { return }
        scheduleBackgroundRefresh()
    }
#endif

    func receiveRemoteCloudChange() async -> Bool {
        scheduleBackgroundRefresh()
        guard let task = backgroundRefreshTask else { return false }
        await task.value
        return lastBackgroundRefreshSucceeded
    }

    private func resetUITestPreferencesIfNeeded() {
        guard runtimeConfiguration.resetUITestStore else { return }
        let defaults = UserDefaults.standard
        defaults.set("light", forKey: "appearance")
        defaults.set(true, forKey: "cooking.keepAwake")
        defaults.set(
            MealPlanningWeekStart.defaultValue.rawValue,
            forKey: MealPlanningPreferenceKeys.weekStart
        )
        defaults.set(MeasurementSystem.metric.rawValue, forKey: "measurements.defaultSystem")
        defaults.removeObject(forKey: MeasurementPreferenceDefaults.cupDisplayKey)
        if runtimeConfiguration.uiTestChatGPTMode != nil {
            defaults.set(MealPlanningAIProvider.chatGPT.rawValue, forKey: MealPlanningPreferenceKeys.provider)
        } else {
            defaults.removeObject(forKey: MealPlanningPreferenceKeys.provider)
        }
        defaults.removeObject(forKey: "mealPlanning.standingInstructions")
        legacyConfigurationStore.clear()
        ensemblesConfigurationStore.clear()
        defaults.removeObject(forKey: cloudReplacementAttemptDefaultsKey)
    }

    func synchronizeNow() async -> Bool {
        let succeeded = await receiveRemoteCloudChange()
        if !succeeded, let backgroundRefreshError { errorMessage = backgroundRefreshError }
        return succeeded
    }

    private func performBackgroundRefresh() async -> Bool {
        backgroundRefreshError = nil
        do {
            return try await CloudRefreshRetry.run { try await self.refreshCurrentCloudCollection() }
        } catch is CancellationError {
            return false
        } catch {
            Self.logger.error("Cloud refresh failed: \(String(reflecting: error), privacy: .public)")
            backgroundRefreshError = RomanescoLocalization.format(
                "error.cloudSync", table: "Generated", RomanescoLocalization.errorMessage(error)
            )
            return false
        }
    }

    private func refreshCurrentCloudCollection() async throws -> Bool {
        guard !isAcceptingCloudShare, persistedHouseholdReplacementAttempt() == nil else { return false }
        guard let localHousehold = try await repository.currentHousehold(),
              let route = restoredCloudRoute(), route.householdID == localHousehold.id else { return false }
        let active = try await activeCloudCollection()
        if let active, active.id != localHousehold.id || requiresIndependentStore(for: active.route) {
            prepareCloudCollectionSwitch(from: localHousehold, to: active)
            return false
        }
        try await synchronize(route: route)
        if active == nil, ensemblesService != nil { try await publish(route: route, name: localHousehold.name) }
        await reloadLocalProjections()
        recordSuccessfulCloudSync(for: localHousehold.id)
        _ = await householdShareStatus()
        return true
    }

    private func schedulePhotoUploadAndRefresh(_ recipes: [Recipe]) {
        guard !recipes.isEmpty else { return }
        scheduleBackgroundRefresh()
    }

    private func seedUITestStoreIfNeeded() async {
        let tallPlannerMeal = runtimeConfiguration.uiTestSeed == "planner-tall"
        let fullPlannerWeek = runtimeConfiguration.uiTestSeed == "planner-week"
        guard runtimeConfiguration.uiTestSeed == "demo" || tallPlannerMeal || fullPlannerWeek,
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
                name: tallPlannerMeal
                    ? "Hausgemachte Bandnudeln mit geröstetem Romanesco, karamellisierten Zwiebeln und frischen Gartenkräutern"
                    : "Test-Pasta",
                rawIngredients: "250 g Pasta\n1 EL Olivenöl\n1 cup Mehl",
                directions: "Pasta kochen.",
                servingsText: "2 Portionen",
                categoryIDs: [category.id]
            )
            _ = try await repository.saveRecipe(recipe, expectedRevision: nil)
            _ = try await repository.addManualShoppingItem("1 l Milch")
            var mealDate = LocalDate(Date())
            if fullPlannerWeek {
                let titles = [
                    "Linsensuppe",
                    "Ofenkürbis mit schwarzen Bohnen und gerösteten Kürbiskernen",
                    "Kartoffelgratin",
                    "Pasta mit Zitronen, gebratenem Brokkoli und Parmesan",
                    "Pilzrisotto",
                    "Gebackene Auberginen mit Kichererbsen und Tahin-Joghurt",
                    "Gemüsecurry"
                ]
                let calendar = Calendar.current
                let start = MealPlanningWeekStart.stored().startOfWeek(containing: mealDate)
                for (offset, title) in titles.enumerated() {
                    let day = calendar.date(byAdding: .day, value: offset, to: start.date(in: calendar))!
                    _ = try await repository.saveMeal(
                        MealEntry(householdID: household.id, date: LocalDate(day, calendar: calendar),
                                  recipeTitleSnapshot: title),
                        expectedRevision: nil
                    )
                }
                return
            }
            if tallPlannerMeal {
                let weekStart = MealPlanningWeekStart.stored().startOfWeek(containing: mealDate)
                let calendar = Calendar.current
                if let thirdDay = calendar.date(byAdding: .day, value: 2, to: weekStart.date(in: calendar)) {
                    mealDate = LocalDate(thirdDay, calendar: calendar)
                }
            }
            _ = try await repository.saveMeal(
                MealEntry(
                    id: UUID(uuidString: "30000000-0000-0000-0000-000000000001")!,
                    householdID: household.id,
                    date: mealDate,
                    recipeID: recipe.id,
                    recipeTitleSnapshot: recipe.name
                ),
                expectedRevision: nil
            )
        } catch { show(error) }
    }

    func report(_ error: Error) { show(error) }
    private func show(_ error: Error) {
        Self.logger.error("Presented error: \(String(reflecting: error), privacy: .public)")
        errorMessage = RomanescoLocalization.errorMessage(error)
    }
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

@MainActor
private enum CloudRemoteChangeBridge {
    static var handler: (() async -> Bool)? {
        didSet {
            guard let handler, pendingChange else { return }
            pendingChange = false
            Task { _ = await handler() }
        }
    }
    private static var pendingChange = false

    static func receive() async -> Bool? {
        guard let handler else {
            pendingChange = true
            return nil
        }
        return await handler()
    }

    nonisolated static func recognizes(_ userInfo: [AnyHashable: Any]) -> Bool {
        guard let notification = CKNotification(fromRemoteNotificationDictionary: userInfo) else { return false }
        return CloudKitMutationTransport.recognizesRemoteChange(container: notification.containerIdentifier,
            expectedContainer: "iCloud.de.akoller.saffron", type: notification.notificationType,
            subscriptionID: notification.subscriptionID)
    }
}

#if canImport(UIKit)
final class RomanescoAppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        application.registerForRemoteNotifications()
        return true
    }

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

    func application(
        _ application: UIApplication,
        didReceiveRemoteNotification userInfo: [AnyHashable: Any]
    ) async -> UIBackgroundFetchResult {
        guard CloudRemoteChangeBridge.recognizes(userInfo) else { return .noData }
        switch await CloudRemoteChangeBridge.receive() {
        case true: return .newData
        case false: return .failed
        case nil: return .noData
        }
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
#else
final class RomanescoAppDelegate: NSObject, NSApplicationDelegate {
    private static let logger = Logger(subsystem: "de.akoller.romanesco", category: "CloudPush")

    func application(_ application: NSApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        Self.logger.notice("Registered for remote notifications")
    }

    func application(_ application: NSApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        let error = error as NSError
        Self.logger.error("Remote notification registration failed: \(error.domain, privacy: .public) \(error.code)")
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApplication.shared.registerForRemoteNotifications()
    }

    func application(_ application: NSApplication, userDidAcceptCloudKitShareWith metadata: CKShare.Metadata) {
        Task { @MainActor in CloudShareAcceptanceBridge.receive(metadata) }
    }


    func application(_ application: NSApplication, didReceiveRemoteNotification userInfo: [String: Any]) {
        guard CloudRemoteChangeBridge.recognizes(userInfo) else { return }
        Self.logger.notice("Received CloudKit change notification")
        Task { @MainActor in
            let result = await CloudRemoteChangeBridge.receive()
            Self.logger.notice("Push refresh: \(result.map { $0 ? "completed" : "incomplete" } ?? "queued", privacy: .public)")
        }
    }
}
#endif

private actor UnavailablePhotoStore: PhotoAssetStore {
    let message: String
    init(message: String) { self.message = message }
    func existingHashes(_ hashes: Set<String>) async throws -> Set<String> { throw DomainError.storage(message) }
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
    func bootstrapMutations() async throws -> [Mutation] { throw failure() }
    func fetchPhotoHashes(householdID: EntityID) async throws -> Set<String> { throw failure() }
    func fetchRecipes(query: RecipeQuery) async throws -> [Recipe] { throw failure() }
    func recipe(id: EntityID) async throws -> Recipe? { throw failure() }
    func saveRecipe(_ recipe: Recipe, expectedRevision: EntityID?) async throws -> Recipe { throw failure() }
    func fetchRecipePlanningAnalyses() async throws -> [RecipePlanningAnalysis] { throw failure() }
    func saveRecipePlanningAnalysis(
        _ analysis: RecipePlanningAnalysis,
        expectedRevision: EntityID?
    ) async throws -> RecipePlanningAnalysis { throw failure() }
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
    func fetchShoppingListSettings() async throws -> ShoppingListSettings { throw failure() }
    func saveShoppingListSettings(_ settings: ShoppingListSettings) async throws -> ShoppingListSettings { throw failure() }
    func fetchAisleOrder() async throws -> [Aisle] { throw failure() }
    func saveAisleOrder(_ order: [Aisle]) async throws -> [Aisle] { throw failure() }
    func fetchMeasurementDecisions() async throws -> [String: CupWeightDecision] { throw failure() }
    func saveMeasurementDecision(_ decision: CupWeightDecision) async throws -> CupWeightDecision { throw failure() }
    func deleteMeasurementDecision(identity: String) async throws { throw failure() }
    func addManualShoppingItem(_ text: String) async throws -> ShoppingItem { throw failure() }
    func addIngredients(recipe: Recipe, selections: [IngredientSelection], multiplier: Decimal, batchID: EntityID) async throws -> [ShoppingItem] { throw failure() }
    func saveShoppingItem(_ item: ShoppingItem) async throws -> ShoppingItem { throw failure() }
    func saveShoppingItems(_ items: [ShoppingItem]) async throws -> [ShoppingItem] { throw failure() }
    func editShoppingItems(_ edits: [ShoppingItemEdit]) async throws { throw failure() }
    func deleteShoppingItem(id: EntityID) async throws { throw failure() }
    func clearPurchased(itemIDs: Set<EntityID>) async throws { throw failure() }
    func fetchMeals(from: LocalDate, through: LocalDate) async throws -> [MealEntry] { throw failure() }
    func saveMeal(_ meal: MealEntry, expectedRevision: EntityID?) async throws -> MealEntry { throw failure() }
    func saveMealPlan(_ items: [MealPlanCommitItem]) async throws -> [MealEntry] { throw failure() }
    func appendMeal(_ meal: MealEntry, expectedRevision: EntityID?) async throws -> MealEntry { throw failure() }
    func reorderMeals(_ order: [MealEntry]) async throws { throw failure() }
    func deleteMeal(id: EntityID) async throws { throw failure() }
    func exportHousehold() async throws -> PortableHousehold { throw failure() }
    func restoreHousehold(_ portable: PortableHousehold) async throws { throw failure() }
    func importRecipes(_ recipes: [Recipe], runID: EntityID) async throws -> ImportCommitResult { throw failure() }
    func importLibrary(recipes: [Recipe], categories: [RecipeCategory], runID: EntityID) async throws -> ImportCommitResult { throw failure() }
    func pendingMutations() async throws -> [Mutation] { throw failure() }
    func acknowledgeMutations(_ ids: Set<EntityID>) async throws { throw failure() }
    func applyRemoteMutations(_ mutations: [Mutation]) async throws { throw failure() }
}

