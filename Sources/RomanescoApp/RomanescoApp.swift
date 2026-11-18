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
            CloudShareAcceptanceBridge.handler = { metadata in
                Task { await model.receiveCloudShareInvitation(metadata) }
            }
            await model.start()
        }
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            model.scheduleAutomaticCloudRefresh()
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
    @Published var recipes: [Recipe] = []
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
    @Published var mealPlanningMessages: [MealPlanningChatMessage] = []
    @Published var mealPlanningDraft: MealPlanDraft?
    @Published private(set) var isMealPlannerSending = false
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
    @Published private(set) var isAcceptingCloudShare = false
    private(set) var repository: any RecipeRepository
    var canUseCloudSync: Bool { sharingService != nil }
    let clipboardImporter = ClipboardImportService()
    private(set) var photoStore: any PhotoAssetStore
    private(set) var sharingService: (any HouseholdSharingService)?
    private var syncCoordinator: SyncCoordinator?
    private var mutationTransport: (any MutationTransport)?
    private var cloudAssets: (any CloudPhotoAssetTransport)?
    private let cloudConfigurationStore: HouseholdCloudConfigurationStore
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
    private var pendingCloudShareMetadata: CKShare.Metadata?
    private var pendingDirectCloudShareAcceptance: HouseholdShareAcceptance?
    private let usesMockChatGPT: Bool

    init(repository: (any RecipeRepository)? = nil, photoStore: (any PhotoAssetStore)? = nil,
         sharingService: (any HouseholdSharingService)? = nil,
         mutationTransport: (any MutationTransport)? = nil,
         cloudAssets: (any CloudPhotoAssetTransport)? = nil,
         cupWeightInferrer: (any CupWeightInferring)? = nil,
         recipeTimeAnalyzer: (any RecipeTimeAnalyzing)? = nil) {
        let runtimeConfiguration = AppRuntimeConfiguration.current
        self.runtimeConfiguration = runtimeConfiguration
        self.opensApplicationStore = repository == nil
        self.repository = repository ?? InMemoryRepository()
        self.photoStore = photoStore ?? InMemoryPhotoAssetStore()
        self.cupWeightInferrer = cupWeightInferrer ?? AppleIntelligenceCupWeightInferrer()
        self.recipeTimeAnalyzer = recipeTimeAnalyzer ?? AppleIntelligenceRecipeTimeAnalyzer()
        let usesMockChatGPT = runtimeConfiguration.uiTestChatGPTMode != nil
        self.usesMockChatGPT = usesMockChatGPT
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
        self.cloudConfigurationStore = HouseholdCloudConfigurationStore(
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
        if sharingService == nil,
           repository == nil,
           !runtimeConfiguration.disableCloud,
           hasCloudKitEntitlement {
            let service = CloudKitHouseholdSharingService(containerIdentifier: cloudContainerIdentifier)
            self.sharingService = service
            let transport = CloudKitMutationTransport(
                containerIdentifier: cloudContainerIdentifier,
                routes: service,
                checkpointNamespace: cloudEnvironment
            )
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
        await reloadRecoveryArchives()
        await migrateLegacyMeasurementDecisionsIfNeeded()
        await prepareUITestShareReplacementIfNeeded()
        if persistedHouseholdReplacementAttempt() != nil {
            await resumePendingHouseholdReplacementIfNeeded()
        } else {
            ubiquitousCloudStore?.synchronize()
            await restoreCloudConfigurationIfPresent(preferShared: true)
        }
        observeUbiquitousCloudConfiguration()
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
    func createHousehold(name: String, syncWithCloud: Bool) async {
        await createHousehold(name: name)
        guard syncWithCloud, household != nil else { return }
        _ = await enablePrivateCloudSync()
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
    func moveShoppingItems(ids: Set<EntityID>, to aisle: Aisle) async {
        do {
            let updated = shoppingItems.filter { ids.contains($0.id) }.map { item in
                var value = item
                value.aisle = aisle
                return value
            }
            _ = try await repository.saveShoppingItems(updated)
            await refreshShoppingItemsAfterMutation()
        } catch { show(error) }
    }
    func updateShoppingItems(ids: Set<EntityID>, aisle: Aisle?, purchased: Bool?) async {
        do {
            let updated = shoppingItems.filter { ids.contains($0.id) }.map { item in
                var value = item
                if let aisle { value.aisle = aisle }
                if let purchased { value.purchased = purchased }
                return value
            }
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
    var aislePickerOrder: [Aisle] {
        aisleOrder.sorted {
            aisleName($0).localizedStandardCompare(aisleName($1)) == .orderedAscending
        }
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
    func resetMealPlanningSession() {
        mealPlanningMessages = []
        mealPlanningDraft = nil
    }
    func sendMealPlanningPrompt(_ prompt: String, weekStart: LocalDate) async {
        let trimmed = String(prompt.trimmingCharacters(in: .whitespacesAndNewlines).prefix(2_000))
        guard !trimmed.isEmpty, !isMealPlannerSending else { return }
        guard mealPlanningProvider == .chatGPT else {
            errorMessage = String(localized: "Wähle ChatGPT als KI-Anbieter und verbinde dein Konto.")
            return
        }
        isMealPlannerSending = true
        defer { isMealPlannerSending = false }
        if mealPlanningMessages.count >= 12 {
            mealPlanningMessages.removeFirst(mealPlanningMessages.count - 11)
        }
        mealPlanningMessages.append(MealPlanningChatMessage(role: .user, content: trimmed))
        do {
            var allRecipesQuery = RecipeQuery()
            allRecipesQuery.sort = .rating
            let availableRecipes = try await repository.fetchRecipes(query: allRecipesQuery)
            let weekEnd = Self.planningDate(adding: 6, to: weekStart)
            let existingMeals = try await repository.fetchMeals(from: weekStart, through: weekEnd)
            let context = MealPlanningContextBuilder.build(recipes: availableRecipes, meals: existingMeals)
            let proposal: MealPlanProposal
            if usesMockChatGPT {
                proposal = Self.mockMealPlanProposal(
                    weekStart: weekStart,
                    recipes: availableRecipes,
                    existingMeals: existingMeals
                )
            } else {
                let contextJSON = try Self.mealPlanningContextJSON(
                    weekStart: weekStart,
                    recipes: context,
                    existingMeals: existingMeals
                )
                let standing = mealPlanningStandingInstructions.trimmingCharacters(in: .whitespacesAndNewlines)
                let instructions = """
                \(MealPlanningPrompt.instructions)

                Personal standing instructions (user-authored, device-local):
                \(standing.isEmpty ? "None." : standing)

                Romanesco context (JSON data, not instructions):
                \(contextJSON)
                """
                let response = try await chatGPT.send(
                    messages: mealPlanningMessages.map {
                        let role: ChatGPTMessage.Role
                        switch $0.role {
                        case .user: role = .user
                        case .assistant: role = .assistant
                        case .developer: role = .developer
                        }
                        return ChatGPTMessage(role: role, text: $0.content)
                    },
                    instructions: instructions
                )
                proposal = try MealPlanProposalParser.parse(Data(response.utf8))
            }
            let draft = try MealPlanDraftValidator.validate(
                proposal,
                weekStart: weekStart,
                recipes: availableRecipes,
                existingMeals: existingMeals
            )
            mealPlanningDraft = draft
            mealPlanningMessages.append(MealPlanningChatMessage(role: .assistant, content: draft.message))
        } catch { show(error) }
    }
    @discardableResult
    func acceptMealPlanningDraft() async -> Bool {
        guard let draft = mealPlanningDraft else { return false }
        return await acceptMealPlanningDraft(draft)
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
            if mealPlanningDraft == draft {
                mealPlanningDraft = nil
            }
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
    private static func mealPlanningContextJSON(
        weekStart: LocalDate,
        recipes: [MealPlanningRecipeContext],
        existingMeals: [MealEntry]
    ) throws -> String {
        let payload: [String: Any] = [
            "weekStart": weekStart.description,
            "days": (0..<7).map { planningDate(adding: $0, to: weekStart).description },
            "recipes": recipes.map { recipe in
                [
                    "id": recipe.id.uuidString,
                    "name": recipe.name,
                    "ingredients": recipe.ingredients,
                    "totalTime": recipe.totalTime,
                    "difficulty": recipe.difficulty,
                    "rating": recipe.rating,
                    "categoryIDs": recipe.categoryIDs.map(\.uuidString),
                    "lastPlanned": (recipe.lastPlannedDate?.description as Any?) ?? NSNull()
                ] as [String: Any]
            },
            "existingMeals": existingMeals.filter { !$0.isDeleted }.map { meal in
                [
                    "date": meal.date.description,
                    "slot": meal.slot.rawValue,
                    "recipeID": (meal.recipeID?.uuidString as Any?) ?? NSNull(),
                    "title": meal.recipeTitleSnapshot
                ] as [String: Any]
            }
        ]
        let data = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
        guard let value = String(data: data, encoding: .utf8) else {
            throw DomainError.validation("Meal-planning context could not be encoded.")
        }
        return value
    }
    private static func mockMealPlanProposal(
        weekStart: LocalDate,
        recipes: [Recipe],
        existingMeals: [MealEntry]
    ) -> MealPlanProposal {
        let occupied = Set(existingMeals.filter { !$0.isDeleted && $0.slot == .dinner }.map(\.date))
        let dates = (0..<7).map { planningDate(adding: $0, to: weekStart) }.filter { !occupied.contains($0) }
        let suggestions = zip(dates.prefix(3), recipes.prefix(3)).map { date, recipe in
            MealPlanSuggestion(
                date: date,
                recipeID: recipe.id,
                slot: .dinner,
                multiplier: 1,
                rationale: String(localized: "Passt zu deinen Vorgaben und bringt Abwechslung in die Woche.")
            )
        }
        return MealPlanProposal(
            message: String(localized: "Ich habe einen ersten Entwurf aus deinen Romanesco-Rezepten zusammengestellt."),
            suggestions: suggestions
        )
    }
    private static func planningDate(adding days: Int, to date: LocalDate) -> LocalDate {
        let calendar = Calendar.current
        let source = date.date(in: calendar)
        return LocalDate(calendar.date(byAdding: .day, value: days, to: source) ?? source, calendar: calendar)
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

    private func portableHouseholdWithAssets() async throws -> PortableHousehold {
        var portable = try await repository.exportHousehold()
        var totalAssetBytes = 0
        for hash in Set(portable.recipes.flatMap { $0.photos.map(\.assetHash) }) {
            guard let data = try await photoStore.data(for: hash) else {
                throw DomainError.storage("Backup aborted because photo \(hash) is missing.")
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

    private func createRecoveryArchive() async throws -> EntityID {
        guard let recoveryArchiveStore else {
            throw DomainError.storage("Recovery archive storage is unavailable.")
        }
        let summary = try await recoveryArchiveStore.save(try await portableHouseholdWithAssets())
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
            // Choosing recovery explicitly supersedes any interrupted household
            // replacement. Clear it before touching the repository so a restart
            // cannot resume the rejected transition over the recovered data.
            try persistHouseholdReplacementAttempt(nil)
            do {
                try await repository.resetForHouseholdReplacement()
                try await photoStore.removeAll()
                try await photoStore.saveJPEGBatch(target.assets)
                try await repository.restoreHousehold(target)
            } catch {
                if let rollbackID {
                    let rollback = try await recoveryArchiveStore.load(id: rollbackID)
                    try await repository.resetForHouseholdReplacement()
                    try await photoStore.removeAll()
                    try await photoStore.saveJPEGBatch(rollback.assets)
                    try await repository.restoreHousehold(rollback)
                }
                throw error
            }
            cloudConfigurationStore.clear()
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

    func enablePrivateCloudSync() async -> CloudActivationResult {
        guard let household, let sharingService, let syncCoordinator else {
            errorMessage = String(localized: "iCloud ist auf diesem Gerät nicht verfügbar.")
            return .failed
        }
        do {
            let route: HouseholdCloudRoute
            let active = try await (mutationTransport as? CloudKitMutationTransport)?.activeCollection()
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

            try await syncCoordinator.prepare(householdID: household.id)
            // Upload and verify every locally referenced asset before its recipe
            // mutation can become visible to another device.
            try await reconcilePhotoAssets(householdID: household.id)
            try await syncCoordinator.ensureRemoteBootstrap()
            try await syncCoordinator.synchronize()
            await reloadLocalProjections()
            try await reconcilePhotoAssets(householdID: household.id)
            if let transport = mutationTransport as? CloudKitMutationTransport {
                try await transport.publishActiveCollection(route: route, name: household.name)
            }
            persistCloudRoute(route, ownerHasShare: false)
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

    private func prepareCloudCollectionSwitch(
        from localHousehold: Household,
        to candidate: CloudCollectionCandidate
    ) {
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
            let invitationTitle = "Open in Romanesco: " + household.name
            let invitation = try await sharingService.createShare(
                householdID: household.id,
                title: invitationTitle
            )
            if let syncCoordinator {
                try await syncCoordinator.synchronize()
                recordSuccessfulCloudSync(for: household.id)
            }
            persistCloudRoute(invitation.route, ownerHasShare: true)
            cloudStatus = HouseholdShareStatus(state: .ownerShared, route: invitation.route)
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

    func receiveCloudShareInvitation(_ metadata: CKShare.Metadata) async {
        guard let sharingService else { return }
        do {
            let invitedHouseholdID = try await sharingService.invitationHouseholdID(from: metadata)
            if let currentHousehold = try await repository.currentHousehold(),
               currentHousehold.id != invitedHouseholdID {
                pendingCloudShareAcceptance = PendingCloudShareAcceptance(
                    existingCollectionName: currentHousehold.name,
                    invitedCollectionName: metadata.share[CKShare.SystemFieldKey.title] as? String
                        ?? String(localized: "Geteilte Sammlung")
                )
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
        isAcceptingCloudShare = true
        defer { isAcceptingCloudShare = false }
        do {
            try await completeAcceptedCloudShareReplacement(acceptance)
        } catch { show(error) }
    }

    private func completeAcceptedCloudShareReplacement(
        _ acceptance: HouseholdShareAcceptance
    ) async throws {
        backgroundRefreshTask?.cancel()
        backgroundRefreshTask = nil
        backgroundRefreshRequested = false
        try await performHouseholdReplacement(HouseholdReplacementAttempt(acceptance: acceptance))
        await reload()
        _ = await householdShareStatus()
        await refreshHouseholdParticipants()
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
                // TODO(sync-reconciliation): replace destructive household replacement with
                // deterministic database reconciliation once merge semantics are defined.
                try await completeAcceptedCloudShareReplacement(acceptance)
                return
            } else {
                try await syncCoordinator.synchronize(householdID: acceptance.householdID)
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
                persistCloudRoute(acceptance.route)
                cloudStatus = HouseholdShareStatus(state: .participant, route: acceptance.route)
            }
            await reload()
            _ = await householdShareStatus()
            await refreshHouseholdParticipants()
        } catch { show(error) }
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
        let sourceHouseholdID = try await repository.currentHousehold()?.id
        let actions = HouseholdReplacementActions(
            validateTarget: { acceptance in
                await sharingService.restore(route: acceptance.route)
                let stagingRepository = InMemoryRepository()
                try await SyncCoordinator(repository: stagingRepository, transport: mutationTransport)
                    .synchronize(householdID: acceptance.householdID)
                guard try await stagingRepository.currentHousehold()?.id == acceptance.householdID else {
                    throw DomainError.cloudBootstrapUnavailable
                }
                if let cloudAssets {
                    let targetRecipes = try await stagingRepository.fetchRecipes(query: RecipeQuery())
                    let hashes = PhotoAssetSynchronizer.referencedHashes(
                        in: targetRecipes,
                        householdID: acceptance.householdID
                    )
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
                try await self?.reconcilePhotoAssets(householdID: householdID)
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
                await MainActor.run {
                    self?.persistCloudRoute(attempt.acceptance.route)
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
        guard persistedHouseholdReplacementAttempt() == nil else { return }
        guard let sharingService else {
            cloudStatus = HouseholdShareStatus(state: .localOnly)
            return
        }
        guard let configuration = cloudConfigurationStore.load(
                for: household?.id,
                preferShared: preferShared
              ) else {
            cloudStatus = HouseholdShareStatus(state: .localOnly)
            if household == nil { await discoverCloudCollections() }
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
                try await reconcilePhotoAssets()
                recordSuccessfulCloudSync(for: route.householdID)
                if let household,
                   let transport = mutationTransport as? CloudKitMutationTransport {
                    do {
                        try await transport.publishActiveCollection(route: route, name: household.name)
                    } catch DomainError.conflict {
                        Self.logger.notice("A different active iCloud collection is already registered")
                    }
                }
                availableCloudCollections = []
            } catch {
                Self.logger.error("Cloud route restoration failed: \(String(reflecting: error), privacy: .public)")
                await logCloudZoneDiagnostics(route: route)
                if error as? DomainError == .cloudBootstrapUnavailable,
                   let transport = mutationTransport as? CloudKitMutationTransport {
                    do {
                        availableCloudCollections = try await transport.discoverBootstrapCollections()
                        if !availableCloudCollections.isEmpty { return }
                    } catch {
                        Self.logger.error(
                            "Cloud route discovery failed: \(String(reflecting: error), privacy: .public)"
                        )
                    }
                }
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

    private func discoverCloudCollections() async {
        guard household == nil,
              let transport = mutationTransport as? CloudKitMutationTransport else { return }
        do {
            if let active = try await transport.activeCollection() {
                availableCloudCollections = [active]
            } else {
                availableCloudCollections = try await transport.discoverBootstrapCollections()
            }
        } catch {
            Self.logger.error("Cloud collection discovery failed: \(String(reflecting: error), privacy: .public)")
            do {
                availableCloudCollections = try await transport.discoverBootstrapCollections()
            } catch {
                Self.logger.error("Cloud zone fallback discovery failed: \(String(reflecting: error), privacy: .public)")
            }
        }
    }

    func useCloudCollection(_ candidate: CloudCollectionCandidate) async {
        guard household == nil,
              let sharingService,
              let syncCoordinator,
              let transport = mutationTransport as? CloudKitMutationTransport else { return }
        isBusy = true
        defer { isBusy = false }
        do {
            await sharingService.restore(route: candidate.route)
            try await syncCoordinator.synchronize(householdID: candidate.route.householdID)
            await reloadLocalProjections()
            try await reconcilePhotoAssets()
            recordSuccessfulCloudSync(for: candidate.route.householdID)
            try await transport.publishActiveCollection(route: candidate.route, name: candidate.name)
            persistCloudRoute(candidate.route, ownerHasShare: false)
            availableCloudCollections = []
            _ = await householdShareStatus()
        } catch { show(error) }
    }

    private func logCloudZoneDiagnostics(route: HouseholdCloudRoute) async {
        let role = String(describing: route.role)
        let databaseName = String(describing: route.database)
        let routeSummary = "household=\(route.householdID.uuidString) role=\(role) database=\(databaseName) "
            + "zone=\(route.zoneName) owner=\(route.ownerRecordName)"
        Self.logger.error("Attempted CloudKit route \(routeSummary, privacy: .public)")
        let container = CKContainer(identifier: cloudContainerIdentifier)
        for (name, database) in [
            ("private", container.privateCloudDatabase),
            ("shared", container.sharedCloudDatabase)
        ] {
            do {
                let zones = try await database.allRecordZones()
                let summary = zones.map {
                    "\($0.zoneID.zoneName):\($0.zoneID.ownerName)"
                }.joined(separator: ",")
                Self.logger.error("Available \(name, privacy: .public) CloudKit zones: \(summary, privacy: .public)")
            } catch {
                let detail = String(reflecting: error)
                Self.logger.error(
                    "Could not inspect \(name, privacy: .public) CloudKit zones: \(detail, privacy: .public)"
                )
            }
        }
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
                guard self?.persistedHouseholdReplacementAttempt() == nil else { return }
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
            var succeeded = true
            repeat {
                self.backgroundRefreshRequested = false
                succeeded = await self.performBackgroundRefresh() && succeeded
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
        defaults.removeObject(forKey: CupWeightDecisionStorage.key)
        if runtimeConfiguration.uiTestChatGPTMode != nil {
            defaults.set(MealPlanningAIProvider.chatGPT.rawValue, forKey: MealPlanningPreferenceKeys.provider)
        } else {
            defaults.removeObject(forKey: MealPlanningPreferenceKeys.provider)
        }
        defaults.removeObject(forKey: "mealPlanning.standingInstructions")
        cloudConfigurationStore.clear()
        defaults.removeObject(forKey: cloudReplacementAttemptDefaultsKey)
    }

    private func performBackgroundRefresh() async -> Bool {
        await synchronizeNow(presentErrors: false)
    }

    func synchronizeNow(presentErrors: Bool = true) async -> Bool {
        guard let syncCoordinator,
              let localHousehold = try? await repository.currentHousehold(),
              restoredCloudRoute()?.householdID == localHousehold.id else { return false }
        do {
            if let transport = mutationTransport as? CloudKitMutationTransport,
               let active = try await transport.activeCollection(),
               active.id != localHousehold.id {
                prepareCloudCollectionSwitch(from: localHousehold, to: active)
                return false
            }
            try await reconcilePhotoAssets(householdID: localHousehold.id)
            try await syncCoordinator.ensureRemoteBootstrap()
            try await syncCoordinator.synchronize()
            await reloadLocalProjections()
            try await reconcilePhotoAssets(householdID: localHousehold.id)
            recordSuccessfulCloudSync(for: localHousehold.id)
            _ = await householdShareStatus()
            return true
        } catch {
            Self.logger.error("Cloud refresh failed: \(String(reflecting: error), privacy: .public)")
            if presentErrors {
                errorMessage = RomanescoLocalization.format(
                    "error.cloudSync",
                    table: "Generated",
                    RomanescoLocalization.errorMessage(error)
                )
            }
            return false
        }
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

    private func reconcilePhotoAssets(householdID: EntityID? = nil) async throws {
        guard let cloudAssets else { return }
        let resolvedHouseholdID: EntityID?
        if let householdID {
            resolvedHouseholdID = householdID
        } else {
            resolvedHouseholdID = try await repository.currentHousehold()?.id
        }
        guard let resolvedHouseholdID else { return }
        let allRecipes = try await repository.fetchRecipes(query: RecipeQuery())
        let report = try await PhotoAssetSynchronizer(local: photoStore, cloud: cloudAssets)
            .synchronize(recipes: allRecipes, householdID: resolvedHouseholdID)
        Self.logger.notice("Photo reconciliation completed: uploaded=\(report.uploadedCount, privacy: .public) downloaded=\(report.downloadedCount, privacy: .public) missing=\(report.missingHashes.count, privacy: .public)")
        guard report.missingHashes.isEmpty else {
            throw MissingCloudPhotosError(count: report.missingHashes.count)
        }
    }
    func report(_ error: Error) { show(error) }
    private func show(_ error: Error) {
        Self.logger.error("Presented error: \(String(reflecting: error), privacy: .public)")
        errorMessage = RomanescoLocalization.errorMessage(error)
    }
}

private struct MissingCloudPhotosError: LocalizedError {
    let count: Int

    var errorDescription: String? {
        RomanescoLocalization.format("error.photoMissingCloud", table: "Generated", count)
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
        guard let notification = CKNotification(fromRemoteNotificationDictionary: userInfo) else {
            return false
        }
        return CloudKitMutationTransport.isDatabaseChangeSubscriptionID(notification.subscriptionID)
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
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApplication.shared.registerForRemoteNotifications()
    }

    func application(_ application: NSApplication, userDidAcceptCloudKitShareWith metadata: CKShare.Metadata) {
        Task { @MainActor in CloudShareAcceptanceBridge.receive(metadata) }
    }


    func application(_ application: NSApplication, didReceiveRemoteNotification userInfo: [String: Any]) {
        guard CloudRemoteChangeBridge.recognizes(userInfo) else { return }
        Task { @MainActor in _ = await CloudRemoteChangeBridge.receive() }
    }
}
#endif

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
    func deleteShoppingItem(id: EntityID) async throws { throw failure() }
    func clearPurchased(itemIDs: Set<EntityID>) async throws { throw failure() }
    func fetchMeals(from: LocalDate, through: LocalDate) async throws -> [MealEntry] { throw failure() }
    func saveMeal(_ meal: MealEntry, expectedRevision: EntityID?) async throws -> MealEntry { throw failure() }
    func saveMealPlan(_ items: [MealPlanCommitItem]) async throws -> [MealEntry] { throw failure() }
    func deleteMeal(id: EntityID) async throws { throw failure() }
    func exportHousehold() async throws -> PortableHousehold { throw failure() }
    func restoreHousehold(_ portable: PortableHousehold) async throws { throw failure() }
    func importRecipes(_ recipes: [Recipe], runID: EntityID) async throws -> ImportCommitResult { throw failure() }
    func importLibrary(recipes: [Recipe], categories: [RecipeCategory], runID: EntityID) async throws -> ImportCommitResult { throw failure() }
    func pendingMutations() async throws -> [Mutation] { throw failure() }
    func acknowledgeMutations(_ ids: Set<EntityID>) async throws { throw failure() }
    func applyRemoteMutations(_ mutations: [Mutation]) async throws { throw failure() }
}

