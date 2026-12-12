#if os(macOS)
import AppKit
import SwiftUI
import RomanescoKit

@MainActor
final class MacAIPlannerSession: ObservableObject {
    @Published var weekStart: LocalDate
    @Published private(set) var provider: MealPlanningAIProvider
    @Published private(set) var availability: AppleIntelligenceAvailabilityStatus?
    @Published private(set) var messages: [MealPlanningChatMessage] = []
    @Published private(set) var draft: MealPlanDraft?
    @Published private(set) var existingMeals: [MealEntry] = []
    @Published private(set) var recipes: [Recipe] = []
    @Published private(set) var analyses: [EntityID: RecipePlanningAnalysis] = [:]
    @Published private(set) var isGenerating = false
    @Published private(set) var isCommitting = false
    @Published var errorMessage: String?

    private let appleGenerator: any MealPlanGenerating
    private let generatorOverride: (any MealPlanGenerating)?
    private var configuredWeekStart: MealPlanningWeekStart
    private var generationTask: Task<Void, Never>?
    private var generationID = UUID()
    private var editRevision = 0

    init(generator: (any MealPlanGenerating)? = nil) {
        let preference = MealPlanningWeekStart.stored()
        let thisWeek = preference.startOfWeek(containing: LocalDate(Date()))
        weekStart = Self.adding(days: 7, to: thisWeek)
        configuredWeekStart = preference
        provider = .appleIntelligence
        appleGenerator = generator ?? AppleIntelligenceMealPlanGenerator()
        generatorOverride = generator
    }

    var days: [LocalDate] { (0..<7).map { Self.adding(days: $0, to: weekStart) } }

    func selectProvider(_ value: MealPlanningAIProvider, using model: AppModel) {
        let selected = value == .chatGPT ? MealPlanningAIProvider.chatGPT : .appleIntelligence
        if provider != selected {
            stopGenerating()
            provider = selected
            editRevision += 1
            errorMessage = nil
            availability = nil
        }
        if model.mealPlanningProvider != selected {
            model.mealPlanningProvider = selected
        }
        Task { await refreshAvailability(using: model) }
    }

    func refreshAvailability(using model: AppModel) async {
        availability = await selectedGenerator(using: model).availability()
    }

    func configureWeekStart(_ preference: MealPlanningWeekStart) {
        guard configuredWeekStart != preference else { return }
        stopGenerating()
        configuredWeekStart = preference
        weekStart = preference.reanchoredWeekStart(from: weekStart)
        messages = []
        draft = nil
        editRevision += 1
    }

    func load(using model: AppModel) async {
        await refreshAvailability(using: model)
        do {
            var query = RecipeQuery()
            query.sort = .rating
            async let fetchedRecipes = model.repository.fetchRecipes(query: query)
            async let fetchedMeals = model.repository.fetchMeals(
                from: weekStart,
                through: Self.adding(days: 6, to: weekStart)
            )
            async let fetchedAnalyses = model.repository.fetchRecipePlanningAnalyses()
            recipes = try await fetchedRecipes
            existingMeals = try await fetchedMeals.filter { !$0.isDeleted }
            analyses = try await Dictionary(
                fetchedAnalyses.map { ($0.recipeID, $0) },
                uniquingKeysWith: { current, incoming in
                    current.analyzedAt >= incoming.analyzedAt ? current : incoming
                }
            )
            if var current = draft {
                let occupied = Set(existingMeals.map { MealPlanSlotKey(date: $0.date, slot: $0.slot) })
                current.assignments.removeAll {
                    occupied.contains(MealPlanSlotKey(date: $0.date, slot: $0.slot))
                }
                draft = current
            }
        } catch {
            errorMessage = RomanescoLocalization.errorMessage(error)
        }
    }

    func moveWeek(_ offset: Int, using model: AppModel) {
        stopGenerating()
        weekStart = Self.adding(days: offset * 7, to: weekStart)
        messages = []
        draft = nil
        editRevision += 1
        Task { await selectedGenerator(using: model).reset(); await load(using: model) }
    }

    func startNewDraft() {
        stopGenerating()
        messages = []
        draft = nil
        errorMessage = nil
        editRevision += 1
        // Both providers are stateless per turn; reset remains part of the
        // abstraction for injected test generators.
        Task { await (generatorOverride ?? appleGenerator).reset() }
    }

    func submit(_ text: String, standingInstructions: String, using model: AppModel) {
        let requestText = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(1_200))
        guard !requestText.isEmpty, !isGenerating else { return }
        errorMessage = nil
        messages.append(MealPlanningChatMessage(role: .user, content: requestText))
        isGenerating = true
        let requestID = UUID()
        generationID = requestID
        let expectedRevision = editRevision
        let expectedProvider = provider
        let generator = selectedGenerator(using: model)

        generationTask = Task { [weak self] in
            guard let self else { return }
            do {
                await self.load(using: model)
                try Task.checkCancellation()
                let protectedDinnerDates = Set(self.existingMeals.filter { $0.slot == .dinner }.map(\.date))
                let locked = self.draft?.assignments.filter(\.isLocked) ?? []
                let parked = self.draft?.parkedAssignments ?? []
                let lockedDates = Set(locked.filter { $0.slot == .dinner }.map(\.date))
                let reservedRecipeIDs = Set((locked + parked).map(\.recipeID))
                let openDates = self.days.filter {
                    !protectedDinnerDates.contains($0) && !lockedDates.contains($0)
                }
                let eligibleRecipes = self.recipes
                    .filter { !reservedRecipeIDs.contains($0.id) }
                    .sorted {
                        let left = $0.name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
                        let right = $1.name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
                        if left != right { return left < right }
                        return $0.id.uuidString < $1.id.uuidString
                    }
                let candidateLimit = expectedProvider == .chatGPT
                    ? eligibleRecipes.count
                    : AppleIntelligenceMealPlanGenerator.maximumCandidates
                let candidates = MealPlanningContextBuilder.build(
                    recipes: eligibleRecipes,
                    meals: self.existingMeals,
                    analyses: Array(self.analyses.values),
                    requireDinnerSuitable: true,
                    maximumRecipes: candidateLimit
                )
                let current: [MealPlanGenerationDraftItem] = self.draft.map { draft in
                    draft.assignments.map {
                        self.generationItem(for: $0, isParked: false)
                    } + draft.parkedAssignments.map {
                        self.generationItem(for: $0, isParked: true)
                    }
                } ?? []
                let generated = try await generator.generate(MealPlanGenerationRequest(
                    weekStart: self.weekStart,
                    standingInstructions: standingInstructions,
                    userRequest: requestText,
                    protectedMeals: self.existingMeals,
                    openDinnerDates: openDates,
                    currentSuggestions: current,
                    candidateRecipes: candidates,
                    conversationHistory: Array(self.messages.dropLast().suffix(8))
                ))
                try Task.checkCancellation()
                guard self.generationID == requestID,
                      self.editRevision == expectedRevision,
                      self.provider == expectedProvider else { return }

                if generated.updatesDraft {
                    let lockedSuggestions = locked.map {
                        MealPlanSuggestion(
                            date: $0.date,
                            recipeID: $0.recipeID,
                            slot: $0.slot,
                            multiplier: $0.multiplier,
                            rationale: $0.rationale
                        )
                    }
                    let combined = MealPlanProposal(
                        message: generated.proposal.message,
                        suggestions: lockedSuggestions + generated.proposal.suggestions
                    )
                    var validated = try MealPlanDraftValidator.validate(
                        combined,
                        weekStart: self.weekStart,
                        recipes: self.recipes,
                        existingMeals: self.existingMeals
                    )
                    for lockedAssignment in locked {
                        if let index = validated.assignments.firstIndex(where: {
                            $0.date == lockedAssignment.date && $0.slot == lockedAssignment.slot
                                && $0.recipeID == lockedAssignment.recipeID
                        }) {
                            validated.assignments[index].id = lockedAssignment.id
                            validated.assignments[index].isLocked = true
                        }
                    }
                    validated.parkedAssignments = parked
                    self.draft = validated
                }
                self.messages.append(MealPlanningChatMessage(
                    role: .assistant,
                    content: generated.proposal.message
                ))
            } catch is CancellationError {
                // Keeping the previous draft is intentional.
            } catch {
                guard self.generationID == requestID,
                      self.editRevision == expectedRevision,
                      self.provider == expectedProvider else { return }
                self.errorMessage = Self.message(for: error, provider: expectedProvider)
            }
            if self.generationID == requestID {
                self.isGenerating = false
                self.generationTask = nil
            }
        }
    }

    func stopGenerating() {
        generationID = UUID()
        generationTask?.cancel()
        generationTask = nil
        isGenerating = false
    }

    func moveDraft(_ assignmentID: UUID, to date: LocalDate) {
        mutateDraft { value in
            if let target = value.assignments.first(where: { $0.date == date && $0.slot == .dinner }) {
                try value.swap(assignmentID, with: target.id, weekStart: weekStart, existingMeals: existingMeals)
            } else {
                try value.move(
                    assignmentID: assignmentID,
                    to: date,
                    slot: .dinner,
                    weekStart: weekStart,
                    existingMeals: existingMeals
                )
            }
            try value.setLocked(true, assignmentID: assignmentID)
        }
    }

    func removeDraft(_ assignmentID: UUID) {
        mutateDraft { try $0.remove(assignmentID: assignmentID) }
    }

    func replaceDraft(_ assignmentID: UUID, with recipe: Recipe) {
        mutateDraft {
            try $0.replace(
                assignmentID: assignmentID,
                with: recipe,
                rationale: String(localized: "Manuell ausgewählt")
            )
            try $0.setLocked(true, assignmentID: assignmentID)
        }
    }

    func toggleDraftLock(_ assignmentID: UUID) {
        guard let assignment = (draft?.assignments ?? []).first(where: { $0.id == assignmentID })
                ?? (draft?.parkedAssignments ?? []).first(where: { $0.id == assignmentID }) else { return }
        mutateDraft { try $0.setLocked(!assignment.isLocked, assignmentID: assignmentID) }
    }

    func parkDraft(_ assignmentID: UUID) {
        mutateDraft { try $0.park(assignmentID: assignmentID) }
    }

    func scheduleParked(_ assignmentID: UUID, on date: LocalDate) {
        mutateDraft {
            try $0.scheduleParked(
                assignmentID: assignmentID,
                to: date,
                slot: .dinner,
                weekStart: weekStart,
                existingMeals: existingMeals
            )
        }
    }

    func removeParked(_ assignmentID: UUID) {
        mutateDraft { value in
            guard value.parkedAssignments.contains(where: { $0.id == assignmentID }) else {
                throw MealPlanningAIError.assignmentNotFound(assignmentID)
            }
            value.parkedAssignments.removeAll { $0.id == assignmentID }
        }
    }

    func moveExistingMeal(_ meal: MealEntry, to date: LocalDate, using model: AppModel) {
        guard meal.date != date else { return }
        invalidateGenerationForEdit()
        Task {
            var updated = meal
            updated.date = date
            if await model.appendMeal(updated, expectedRevision: meal.revisionID) {
                await load(using: model)
            }
        }
    }

    func deleteExistingMeal(_ meal: MealEntry, using model: AppModel) {
        invalidateGenerationForEdit()
        Task {
            await model.delete(meal)
            await load(using: model)
        }
    }

    func accept(using model: AppModel) {
        guard let draft, !isGenerating, !isCommitting else { return }
        isCommitting = true
        Task {
            if await model.acceptMealPlanningDraft(draft) {
                self.draft = nil
                self.messages.append(MealPlanningChatMessage(
                    role: .assistant,
                    content: String(localized: "Der Entwurf wurde in den Wochenplan übernommen.")
                ))
                await load(using: model)
            }
            isCommitting = false
        }
    }

    func handleDrop(_ values: [String], on date: LocalDate, using model: AppModel) -> Bool {
        guard let value = values.first else { return false }
        if value.hasPrefix("draft:"), let id = UUID(uuidString: String(value.dropFirst("draft:".count))) {
            moveDraft(id, to: date)
            return true
        }
        if value.hasPrefix("meal:"), let id = UUID(uuidString: String(value.dropFirst("meal:".count))),
           let meal = existingMeals.first(where: { $0.id == id }) {
            moveExistingMeal(meal, to: date, using: model)
            return true
        }
        if value.hasPrefix("parked:"), let id = UUID(uuidString: String(value.dropFirst("parked:".count))) {
            scheduleParked(id, on: date)
            return true
        }
        return false
    }

    func handleParkingDrop(_ values: [String]) -> Bool {
        guard let value = values.first,
              value.hasPrefix("draft:"),
              let id = UUID(uuidString: String(value.dropFirst("draft:".count))) else { return false }
        parkDraft(id)
        return true
    }

    private func mutateDraft(_ body: (inout MealPlanDraft) throws -> Void) {
        guard var value = draft else { return }
        do {
            try body(&value)
            draft = value
            invalidateGenerationForEdit()
        } catch {
            errorMessage = Self.message(for: error)
        }
    }

    private func invalidateGenerationForEdit() {
        editRevision += 1
        stopGenerating()
    }

    private func generationItem(
        for assignment: MealPlanDraftAssignment,
        isParked: Bool
    ) -> MealPlanGenerationDraftItem {
        let recipe = recipes.first { $0.id == assignment.recipeID }
        let analysis = recipe.flatMap { recipe in
            analyses[recipe.id].flatMap { $0.isFresh(for: recipe) ? $0 : nil }
        }
        return MealPlanGenerationDraftItem(
            date: assignment.date,
            recipeID: assignment.recipeID,
            recipeTitle: assignment.recipeTitle,
            rationale: assignment.rationale,
            isLocked: assignment.isLocked,
            isParked: isParked,
            estimatedPreparationMinutes: analysis?.preparationMinutes,
            estimatedCookingMinutes: analysis?.cookingMinutes
        )
    }

    private func selectedGenerator(using model: AppModel) -> any MealPlanGenerating {
        if let generatorOverride { return generatorOverride }
        switch provider {
        case .chatGPT:
            return ChatGPTMealPlanGenerator(connection: model.chatGPT)
        case .none, .appleIntelligence:
            return appleGenerator
        }
    }

    private static func message(for error: Error, provider: MealPlanningAIProvider = .appleIntelligence) -> String {
        switch error {
        case MealPlanGenerationError.unavailable(let status): availabilityMessage(status)
        case MealPlanGenerationError.noOpenDinnerDates: String(localized: "Für diese Woche sind keine freien Tage mehr vorhanden.")
        case MealPlanGenerationError.noCandidateRecipes: String(localized: "Es wurden keine passenden Rezepte gefunden.")
        case MealPlanGenerationError.contextLimitExceeded: String(localized: "Die Unterhaltung ist zu lang. Beginne einen neuen Entwurf und versuche es erneut.")
        case MealPlanGenerationError.guardrailViolation: String(localized: "Apple Intelligence konnte diese Anfrage nicht bearbeiten. Formuliere sie bitte anders.")
        case MealPlanGenerationError.requestAlreadyInProgress: String(localized: "Apple Intelligence bearbeitet bereits eine Anfrage.")
        case MealPlanGenerationError.invalidGeneratedDate,
             MealPlanGenerationError.invalidGeneratedRecipeID,
             MealPlanGenerationError.protectedSlot,
             MealPlanGenerationError.recipeOutsideCandidateSet,
             MealPlanGenerationError.generationFailed:
            provider == .chatGPT
                ? String(localized: "ChatGPT hat keinen gültigen Entwurf erstellt. Versuche es bitte erneut.")
                : String(localized: "Apple Intelligence hat keinen gültigen Entwurf erstellt. Versuche es bitte erneut.")
        default: RomanescoLocalization.errorMessage(error)
        }
    }

    static func availabilityMessage(_ status: AppleIntelligenceAvailabilityStatus) -> String {
        switch status {
        case .available: String(localized: "Apple Intelligence ist auf diesem Mac verfügbar.")
        case .appleIntelligenceNotEnabled: String(localized: "Aktiviere Apple Intelligence in den Systemeinstellungen, um den Planer zu verwenden.")
        case .deviceNotEligible: String(localized: "Dieser Mac unterstützt Apple Intelligence nicht.")
        case .modelNotReady: String(localized: "Das Apple-Intelligence-Modell wird noch vorbereitet. Versuche es später erneut.")
        case .unsupportedOS: String(localized: "Diese macOS-Version unterstützt den KI-Planer nicht.")
        case .unavailable(let reason): RomanescoLocalization.format("aiPlanner.unavailable", table: "Generated", reason)
        }
    }

    static func adding(days: Int, to date: LocalDate) -> LocalDate {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return LocalDate(calendar.date(byAdding: .day, value: days, to: date.date(in: calendar))!, calendar: calendar)
    }
}

struct MacAIPlannerView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.openWindow) private var openWindow
    @ObservedObject var session: MacAIPlannerSession
    @AppStorage(MealPlanningPreferenceKeys.weekStart)
    private var weekStartRawValue = MealPlanningWeekStart.defaultValue.rawValue
    @State private var prompt = ""
    @State private var replacementAssignmentID: UUID?
    @State private var pendingDeletion: MealEntry?

    var body: some View {
        HSplitView {
            conversationPane.frame(minWidth: 300, idealWidth: 350, maxWidth: 440)
            weekPane.frame(minWidth: 520, maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(RomanescoTheme.canvas)
        .navigationTitle("KI-Planer")
        .romanescoInlineNavigationTitle()
        .task {
            let storedProvider = model.mealPlanningProvider
            session.selectProvider(storedProvider == .chatGPT ? .chatGPT : .appleIntelligence, using: model)
            session.configureWeekStart(configuredWeekStart)
            await session.load(using: model)
        }
        .onReceive(model.chatGPT.$status) { _ in
            guard session.provider == .chatGPT else { return }
            Task { await session.refreshAvailability(using: model) }
        }
        .onReceive(model.chatGPT.$models) { _ in
            guard session.provider == .chatGPT else { return }
            Task { await session.refreshAvailability(using: model) }
        }
        .onChange(of: weekStartRawValue) {
            session.configureWeekStart(configuredWeekStart)
            Task { await session.load(using: model) }
        }
        .sheet(isPresented: Binding(
            get: { replacementAssignmentID != nil },
            set: { if !$0 { replacementAssignmentID = nil } }
        )) {
            MacAIPlannerRecipePicker { recipe in
                if let id = replacementAssignmentID { session.replaceDraft(id, with: recipe) }
                replacementAssignmentID = nil
            }
            .environmentObject(model)
        }
        .alert("Mahlzeit löschen?", isPresented: Binding(
            get: { pendingDeletion != nil },
            set: { if !$0 { pendingDeletion = nil } }
        )) {
            Button("Abbrechen", role: .cancel) { pendingDeletion = nil }
            Button("Löschen", role: .destructive) {
                if let meal = pendingDeletion { session.deleteExistingMeal(meal, using: model) }
                pendingDeletion = nil
            }
        } message: {
            Text("Diese bereits gespeicherte Mahlzeit wird aus dem gemeinsamen Wochenplan gelöscht.")
        }
    }

    private var configuredWeekStart: MealPlanningWeekStart {
        MealPlanningWeekStart(rawValue: weekStartRawValue) ?? .defaultValue
    }

    private var conversationPane: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label("Woche planen", systemImage: "sparkles").font(.title2.weight(.semibold))
                    Spacer()
                    Button("Neu", systemImage: "arrow.counterclockwise") { session.startNewDraft() }
                        .labelStyle(.iconOnly).help("Neuen Entwurf beginnen")
                        .accessibilityIdentifier("aiPlanner.reset")
                }
                Picker("Anbieter", selection: providerBinding) {
                    Text("Apple Intelligence").tag(MealPlanningAIProvider.appleIntelligence)
                    Text("ChatGPT").tag(MealPlanningAIProvider.chatGPT)
                }
                .pickerStyle(.segmented)
                .disabled(session.isGenerating)
                .accessibilityIdentifier("aiPlanner.provider")
                availabilityLabel
                if session.provider == .chatGPT { chatGPTControls }
                recipeAnalysisProgress
                DisclosureGroup("Planungsregeln") {
                    TextEditor(text: Binding(
                        get: { model.mealPlanningStandingInstructions },
                        set: { model.mealPlanningStandingInstructions = $0 }
                    ))
                    .font(.body).frame(minHeight: 72, maxHeight: 120).padding(6)
                    .background(RomanescoTheme.surface, in: RoundedRectangle(cornerRadius: 8))
                    .overlay { RoundedRectangle(cornerRadius: 8).stroke(RomanescoTheme.divider) }
                    .accessibilityIdentifier("aiPlanner.standingRules")
                }
            }
            .padding(16)
            Divider().overlay(RomanescoTheme.divider)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if session.messages.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Wie soll eure nächste Woche aussehen?").font(.headline)
                            promptSuggestion(String(localized: "Unter der Woche schnell, am Wochenende etwas Besonderes."))
                            promptSuggestion(String(localized: "Mittwoch sind wir unterwegs. Sonntag kommen vier Gäste."))
                            promptSuggestion(String(localized: "Diese Woche möglichst wenig Aufwand und viel Abwechslung."))
                        }
                        .foregroundStyle(RomanescoTheme.secondaryInk)
                    } else {
                        ForEach(session.messages) { message in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(message.role == .user ? String(localized: "Du") : "Romanesco")
                                    .font(.caption.weight(.semibold)).foregroundStyle(RomanescoTheme.secondaryInk)
                                Text(message.content).textSelection(.enabled)
                            }
                            .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                            .background(message.role == .user ? RomanescoTheme.surface : RomanescoTheme.wash,
                                        in: RoundedRectangle(cornerRadius: 10))
                        }
                    }
                    if session.isGenerating {
                        HStack(spacing: 8) {
                            ProgressView(); Text("Romanesco plant …"); Spacer()
                            Button("Stoppen") { session.stopGenerating() }
                        }
                        .foregroundStyle(RomanescoTheme.secondaryInk)
                        .accessibilityIdentifier("aiPlanner.generating")
                    }
                    if let error = session.errorMessage {
                        VStack(alignment: .leading, spacing: 6) {
                            Label(error, systemImage: "exclamationmark.triangle")
                                .foregroundStyle(RomanescoTheme.destructive)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("aiPlanner.error")
                            if session.provider == .chatGPT,
                               !model.chatGPT.communicationTraces.isEmpty {
                                Button("Details anzeigen …") {
                                    openWindow(id: "llm-communication")
                                }
                                .buttonStyle(.link)
                                .accessibilityIdentifier("aiPlanner.communicationDetails")
                            }
                        }
                    }
                }
                .padding(16)
            }
            Divider().overlay(RomanescoTheme.divider)
            HStack(alignment: .bottom, spacing: 8) {
                TextField("Nachricht an Romanesco", text: $prompt, axis: .vertical)
                    .lineLimit(2...5).textFieldStyle(.roundedBorder).onSubmit(sendPrompt)
                    .accessibilityIdentifier("aiPlanner.prompt")
                Button(action: sendPrompt) { Image(systemName: "arrow.up.circle.fill").font(.title2) }
                    .buttonStyle(.plain).foregroundStyle(RomanescoTheme.accent)
                    .disabled(prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || session.isGenerating || session.availability != .available)
                    .accessibilityLabel("Nachricht senden").accessibilityIdentifier("aiPlanner.send")
            }
            .padding(12).background(RomanescoTheme.surface)
        }
        .background(RomanescoTheme.canvas)
    }

    private var availabilityLabel: some View {
        let available = session.availability == .available
        return Label(
            providerAvailabilityMessage,
            systemImage: available ? "checkmark.circle.fill" : "info.circle.fill"
        )
        .font(.footnote).foregroundStyle(available ? RomanescoTheme.success : RomanescoTheme.information)
        .accessibilityIdentifier("aiPlanner.availability")
    }

    private var providerAvailabilityMessage: String {
        if session.provider == .chatGPT {
            guard let availability = session.availability else { return String(localized: "Nicht verbunden") }
            switch availability {
            case .available:
                return String(localized: "ChatGPT-Tarif wird verwendet")
            case .unavailable(let reason):
                return reason
            default:
                return MacAIPlannerSession.availabilityMessage(availability)
            }
        }
        return session.availability.map(MacAIPlannerSession.availabilityMessage)
            ?? String(localized: "Apple Intelligence wird geprüft …")
    }

    @ViewBuilder
    private var chatGPTControls: some View {
        switch model.chatGPT.status {
        case .disconnected:
            Button("Continue with ChatGPT") { connectChatGPT() }
                .accessibilityIdentifier("aiPlanner.chatGPT.connect")
        case .connecting:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Continue with ChatGPT")
                    .foregroundStyle(RomanescoTheme.secondaryInk)
                Button("Abbrechen") { model.chatGPT.cancelAuthorization() }
                    .buttonStyle(.link)
            }
        case .connected:
            HStack(spacing: 8) {
                if !model.chatGPT.models.isEmpty {
                    Picker("Modell", selection: chatGPTModelBinding) {
                        ForEach(model.chatGPT.models) { chatGPTModel in
                            Text(chatGPTModel.displayName).tag(chatGPTModel.slug)
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: 220)
                    .accessibilityIdentifier("aiPlanner.chatGPT.model")
                }
                Link("Nutzung verwalten", destination: ChatGPTConnectionController.manageUsageURL)
                    .font(.footnote)
                Button("Kommunikation") {
                    openWindow(id: "llm-communication")
                }
                .buttonStyle(.link)
                .font(.footnote)
                .accessibilityIdentifier("aiPlanner.chatGPT.communication")
                Button("Verbindung trennen") {
                    Task {
                        do { try await model.chatGPT.disconnect() }
                        catch { model.errorMessage = error.localizedDescription }
                    }
                }
                .buttonStyle(.link)
                .font(.footnote)
            }
        case .failed(let message):
            VStack(alignment: .leading, spacing: 6) {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(RomanescoTheme.destructive)
                Button("Continue with ChatGPT") { connectChatGPT() }
            }
        }
    }

    private var providerBinding: Binding<MealPlanningAIProvider> {
        Binding(
            get: { session.provider },
            set: { session.selectProvider($0, using: model) }
        )
    }

    private var chatGPTModelBinding: Binding<String> {
        Binding(
            get: { model.chatGPT.selectedModel ?? model.chatGPT.models.first?.slug ?? "" },
            set: model.chatGPT.chooseModel
        )
    }

    private func connectChatGPT() {
        Task {
            await model.chatGPT.startAuthorization()
            if let url = model.chatGPT.authorizationURL {
                NSWorkspace.shared.open(url)
            }
        }
    }

    @ViewBuilder
    private var recipeAnalysisProgress: some View {
        if let progress = model.recipePlanningAnalysisProgress {
            if progress.isRunning, progress.total > 0 {
                VStack(alignment: .leading, spacing: 4) {
                    ProgressView(value: Double(progress.completed), total: Double(progress.total)) {
                        Text("Rezeptzeiten werden analysiert …")
                    } currentValueLabel: {
                        Text(RomanescoLocalization.format(
                            "aiPlanner.recipeAnalysisCount",
                            table: "Generated",
                            progress.completed,
                            progress.total
                        ))
                    }
                    .progressViewStyle(.linear)
                    if let name = progress.currentRecipeName {
                        Text(name)
                            .font(.caption)
                            .foregroundStyle(RomanescoTheme.secondaryInk)
                            .lineLimit(1)
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("aiPlanner.recipeAnalysisProgress")
            } else {
                Label("Rezeptzeiten analysiert", systemImage: "checkmark")
                    .font(.footnote)
                    .foregroundStyle(RomanescoTheme.secondaryInk)
                    .accessibilityIdentifier("aiPlanner.recipeAnalysisComplete")
            }
        }
    }

    private var weekPane: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button { session.moveWeek(-1, using: model) } label: { Image(systemName: "chevron.left") }.help("Vorherige Woche")
                VStack(alignment: .leading, spacing: 2) {
                    Text("Entwurf").font(.caption).foregroundStyle(RomanescoTheme.secondaryInk)
                    Text(weekRange).font(.title3.weight(.semibold))
                }
                Spacer()
                Text("Gespeicherte Mahlzeiten können nur von dir geändert werden.")
                    .font(.footnote).foregroundStyle(RomanescoTheme.secondaryInk)
                Button { session.moveWeek(1, using: model) } label: { Image(systemName: "chevron.right") }.help("Nächste Woche")
            }
            .padding(16).background(RomanescoTheme.surface)
            Divider().overlay(RomanescoTheme.divider)
            parkingShelf
            Divider().overlay(RomanescoTheme.divider)
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(session.days.enumerated()), id: \.element) { index, day in
                        dayRow(day)
                        if index < session.days.count - 1 { Divider().overlay(RomanescoTheme.divider) }
                    }
                }
                .background(RomanescoTheme.surface)
            }
            Divider().overlay(RomanescoTheme.divider)
            HStack {
                if session.draft?.assignments.isEmpty == false {
                    Text("Änderungen werden erst beim Übernehmen im gemeinsamen Wochenplan gespeichert.")
                        .font(.footnote).foregroundStyle(RomanescoTheme.secondaryInk)
                }
                Spacer()
                Button { session.accept(using: model) } label: {
                    if session.isCommitting { ProgressView() } else { Text(applyButtonTitle) }
                }
                .buttonStyle(.borderedProminent).tint(RomanescoTheme.accent)
                .disabled(session.draft?.assignments.isEmpty != false || session.isGenerating || session.isCommitting)
                .accessibilityIdentifier("aiPlanner.apply")
            }
            .padding(12).background(RomanescoTheme.surface)
        }
    }

    private var parkingShelf: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Label("Parkplatz", systemImage: "tray")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text(RomanescoLocalization.format(
                    "aiPlanner.parkedCount",
                    table: "Generated",
                    session.draft?.parkedAssignments.count ?? 0
                ))
                .font(.caption)
                .foregroundStyle(RomanescoTheme.secondaryInk)
            }
            if let parked = session.draft?.parkedAssignments, !parked.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(parked) { parkedCard($0) }
                    }
                    .fixedSize(horizontal: true, vertical: true)
                }
                .fixedSize(horizontal: false, vertical: true)
                .scrollIndicators(.hidden)
            } else {
                Label("Mahlzeiten hier zwischenparken", systemImage: "arrow.down")
                    .font(.footnote)
                    .foregroundStyle(RomanescoTheme.secondaryInk)
                    .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
                    .padding(.horizontal, 10)
                    .background(RomanescoTheme.wash, in: RoundedRectangle(cornerRadius: 8))
                    .overlay {
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(RomanescoTheme.divider, style: StrokeStyle(dash: [4]))
                    }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(RomanescoTheme.surface)
        .dropDestination(for: String.self) { values, _ in session.handleParkingDrop(values) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Parkplatz für Mahlzeiten")
        .accessibilityIdentifier("aiPlanner.parking")
    }

    private func dayRow(_ day: LocalDate) -> some View {
        let committed = session.existingMeals.filter { $0.date == day }
        let suggestion = session.draft?.assignments.first { $0.date == day && $0.slot == .dinner }
        return HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(day.date(in: .current), format: .dateTime.weekday(.wide)).font(.headline)
                Text(day.date(in: .current), format: .dateTime.day().month(.abbreviated))
                    .font(.caption).foregroundStyle(RomanescoTheme.secondaryInk)
            }
            .frame(width: 78, alignment: .leading)
            VStack(spacing: 5) {
                ForEach(committed) { meal in committedMealCard(meal) }
                if let suggestion { draftCard(suggestion) }
                else if !committed.contains(where: { $0.slot == .dinner }) {
                    Label("Noch nichts geplant", systemImage: "plus")
                        .foregroundStyle(RomanescoTheme.secondaryInk)
                        .font(.footnote)
                        .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading).padding(.horizontal, 10)
                        .background(RomanescoTheme.wash, in: RoundedRectangle(cornerRadius: 8))
                        .overlay { RoundedRectangle(cornerRadius: 8).stroke(RomanescoTheme.divider, style: StrokeStyle(dash: [4])) }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .dropDestination(for: String.self) { values, _ in session.handleDrop(values, on: day, using: model) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("aiPlanner.day.\(day.description)")
    }

    private func committedMealCard(_ meal: MealEntry) -> some View {
        HStack(spacing: 10) {
            if let recipe = meal.recipeID.flatMap({ id in session.recipes.first { $0.id == id } }) {
                RecipeImage(recipe: recipe, photoLoadingMode: .thumbnail(maxPixelSize: 160))
                    .frame(width: 38, height: 38).clipShape(RoundedRectangle(cornerRadius: 7)).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Image(systemName: "person.fill")
                    Text(meal.recipeTitleSnapshot).font(.headline).lineLimit(1)
                }
                .foregroundStyle(RomanescoTheme.primaryInk)
                if let recipe = meal.recipeID.flatMap({ id in session.recipes.first { $0.id == id } }) {
                    timingLabel(for: recipe)
                }
            }
            Spacer()
            Menu {
                if let recipeID = meal.recipeID {
                    Button("Rezept öffnen", systemImage: "book") { openRecipe(recipeID, plannedScale: meal.multiplier) }
                    Divider()
                }
                moveExistingMenu(meal); Divider()
                Button("Löschen", systemImage: "trash", role: .destructive) { pendingDeletion = meal }
            } label: { Image(systemName: "ellipsis.circle") }
            .menuStyle(.borderlessButton).accessibilityLabel("Gespeicherte Mahlzeit bearbeiten")
        }
        .padding(.horizontal, 7).padding(.vertical, 5)
        .background(RomanescoTheme.surface, in: RoundedRectangle(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).stroke(RomanescoTheme.divider) }
        .draggable("meal:\(meal.id.uuidString)")
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { if let recipeID = meal.recipeID { openRecipe(recipeID, plannedScale: meal.multiplier) } }
        .accessibilityAction(named: Text("Rezept öffnen")) {
            if let recipeID = meal.recipeID { openRecipe(recipeID, plannedScale: meal.multiplier) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(RomanescoLocalization.format(
            "aiPlanner.committedAccessibility",
            table: "Generated",
            meal.recipeTitleSnapshot
        ))
        .accessibilityIdentifier("aiPlanner.committed.\(meal.id.uuidString)")
    }

    private func draftCard(_ assignment: MealPlanDraftAssignment) -> some View {
        HStack(spacing: 10) {
            if let recipe = session.recipes.first(where: { $0.id == assignment.recipeID }) {
                RecipeImage(recipe: recipe, photoLoadingMode: .thumbnail(maxPixelSize: 160))
                    .frame(width: 40, height: 40).clipShape(RoundedRectangle(cornerRadius: 7)).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(assignment.recipeTitle).font(.headline).lineLimit(1)
                if let recipe = session.recipes.first(where: { $0.id == assignment.recipeID }) {
                    timingLabel(for: recipe)
                }
            }
            Spacer()
            Button { session.toggleDraftLock(assignment.id) } label: {
                Image(systemName: assignment.isLocked ? "lock.fill" : "lock.open")
            }
            .buttonStyle(.borderless)
            .foregroundStyle(assignment.isLocked ? RomanescoTheme.accent : RomanescoTheme.secondaryInk)
            .help(assignment.isLocked ? "Für KI-Änderungen gesperrt" : "Für KI-Änderungen offen")
            .accessibilityLabel(assignment.isLocked ? "Für KI-Änderungen entsperren" : "Für KI-Änderungen sperren")
            .accessibilityIdentifier("aiPlanner.lock.\(assignment.id.uuidString)")
            Menu {
                Button("Rezept öffnen", systemImage: "book") { openRecipe(assignment.recipeID) }
                Button("Rezept ersetzen", systemImage: "arrow.triangle.2.circlepath") { replacementAssignmentID = assignment.id }
                Button("Auf den Parkplatz legen", systemImage: "tray.and.arrow.down") { session.parkDraft(assignment.id) }
                moveDraftMenu(assignment); Divider()
                Button("Vorschlag entfernen", systemImage: "trash", role: .destructive) { session.removeDraft(assignment.id) }
            } label: { Image(systemName: "ellipsis.circle") }
            .menuStyle(.borderlessButton).accessibilityLabel("Vorschlag bearbeiten")
        }
        .padding(.horizontal, 7).padding(.vertical, 5)
        .background(RomanescoTheme.wash, in: RoundedRectangle(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).stroke(assignment.isLocked ? RomanescoTheme.accent : RomanescoTheme.divider, lineWidth: assignment.isLocked ? 2 : 1) }
        .draggable("draft:\(assignment.id.uuidString)")
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { openRecipe(assignment.recipeID) }
        .help(assignment.rationale)
        .accessibilityAction(named: Text("Rezept öffnen")) { openRecipe(assignment.recipeID) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(RomanescoLocalization.format(
            assignment.isLocked
                ? "aiPlanner.suggestionLockedAccessibility"
                : "aiPlanner.suggestionAccessibility",
            table: "Generated",
            assignment.recipeTitle
        ))
        .accessibilityIdentifier("aiPlanner.suggestion.\(assignment.id.uuidString)")
    }

    private func parkedCard(_ assignment: MealPlanDraftAssignment) -> some View {
        HStack(spacing: 8) {
            if let recipe = session.recipes.first(where: { $0.id == assignment.recipeID }) {
                RecipeImage(recipe: recipe, photoLoadingMode: .thumbnail(maxPixelSize: 140))
                    .frame(width: 38, height: 38)
                    .clipShape(RoundedRectangle(cornerRadius: 7))
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(assignment.recipeTitle).font(.subheadline.weight(.semibold)).lineLimit(1)
                if let recipe = session.recipes.first(where: { $0.id == assignment.recipeID }) {
                    timingLabel(for: recipe)
                }
            }
            Spacer(minLength: 4)
            Menu {
                Button("Rezept öffnen", systemImage: "book") { openRecipe(assignment.recipeID) }
                scheduleParkedMenu(assignment)
                Divider()
                Button("Vorschlag entfernen", systemImage: "trash", role: .destructive) {
                    session.removeParked(assignment.id)
                }
            } label: { Image(systemName: "ellipsis.circle") }
            .menuStyle(.borderlessButton)
            .accessibilityLabel("Geparkte Mahlzeit bearbeiten")
        }
        .frame(width: 240)
        .padding(.horizontal, 7).padding(.vertical, 5)
        .background(RomanescoTheme.wash, in: RoundedRectangle(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).stroke(RomanescoTheme.divider) }
        .draggable("parked:\(assignment.id.uuidString)")
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { openRecipe(assignment.recipeID) }
        .help(assignment.rationale)
        .accessibilityAction(named: Text("Rezept öffnen")) { openRecipe(assignment.recipeID) }
        .accessibilityLabel(RomanescoLocalization.format(
            "aiPlanner.parkedAccessibility",
            table: "Generated",
            assignment.recipeTitle
        ))
        .accessibilityIdentifier("aiPlanner.parked.\(assignment.id.uuidString)")
    }

    private func moveExistingMenu(_ meal: MealEntry) -> some View {
        Menu("Auf einen anderen Tag verschieben", systemImage: "calendar") {
            ForEach(session.days.filter { $0 != meal.date }, id: \.self) { day in
                Button(day.date(in: .current).formatted(.dateTime.weekday(.wide))) { session.moveExistingMeal(meal, to: day, using: model) }
            }
        }
    }

    private func moveDraftMenu(_ assignment: MealPlanDraftAssignment) -> some View {
        Menu("Auf einen anderen Tag verschieben", systemImage: "calendar") {
            ForEach(session.days.filter { $0 != assignment.date }, id: \.self) { day in
                Button(day.date(in: .current).formatted(.dateTime.weekday(.wide))) { session.moveDraft(assignment.id, to: day) }
            }
        }
    }

    private func scheduleParkedMenu(_ assignment: MealPlanDraftAssignment) -> some View {
        Menu("Für einen Tag einplanen", systemImage: "calendar.badge.plus") {
            ForEach(session.days, id: \.self) { day in
                Button(day.date(in: .current).formatted(.dateTime.weekday(.wide))) {
                    session.scheduleParked(assignment.id, on: day)
                }
            }
        }
    }

    @ViewBuilder
    private func timingLabel(for recipe: Recipe) -> some View {
        if let analysis = model.recipePlanningAnalysis(for: recipe)
            ?? session.analyses[recipe.id].flatMap({ $0.isFresh(for: recipe) ? $0 : nil }) {
            Text(RomanescoLocalization.format(
                "aiPlanner.estimatedTimes",
                table: "Generated",
                localizedMinutes(analysis.preparationMinutes),
                localizedMinutes(analysis.cookingMinutes)
            ))
            .font(.caption)
            .foregroundStyle(RomanescoTheme.secondaryInk)
            .lineLimit(1)
            .help("Von Apple Intelligence aus Zutaten und Zubereitung geschätzt.")
            .accessibilityLabel(RomanescoLocalization.format(
                "aiPlanner.estimatedTimesAccessibility",
                table: "Generated",
                localizedMinutes(analysis.preparationMinutes),
                localizedMinutes(analysis.cookingMinutes)
            ))
        } else {
            let stored = RecipeDurationFormatting.displayText(
                recipe.totalTimeText,
                locale: RomanescoLocalization.locale
            )
            if !stored.isEmpty {
                Text(stored)
                    .font(.caption)
                    .foregroundStyle(RomanescoTheme.secondaryInk)
                    .lineLimit(1)
            }
        }
    }

    private func localizedMinutes(_ minutes: Int) -> String {
        RecipeDurationFormatting.displayText("PT\(minutes)M", locale: RomanescoLocalization.locale)
    }

    private func openRecipe(_ recipeID: EntityID) {
        openWindow(value: recipeID)
    }

    private func openRecipe(_ recipeID: EntityID, plannedScale: Decimal) {
        model.setPlannedCookingScale(plannedScale, for: recipeID)
        openWindow(value: recipeID)
    }

    private func promptSuggestion(_ text: String) -> some View {
        Button(text) { prompt = text }
            .buttonStyle(.plain).foregroundStyle(RomanescoTheme.primaryInk)
            .padding(8).frame(maxWidth: .infinity, alignment: .leading)
            .background(RomanescoTheme.surface, in: RoundedRectangle(cornerRadius: 8))
            .overlay { RoundedRectangle(cornerRadius: 8).stroke(RomanescoTheme.divider) }
    }

    private func sendPrompt() {
        let value = prompt; prompt = ""
        session.submit(value, standingInstructions: model.mealPlanningStandingInstructions, using: model)
    }

    private var weekRange: String {
        guard let last = session.days.last else { return "" }
        return "\(session.weekStart.date(in: .current).formatted(.dateTime.day().month(.abbreviated)))–\(last.date(in: .current).formatted(.dateTime.day().month(.abbreviated).year()))"
    }

    private var applyButtonTitle: String {
        RomanescoLocalization.format("aiPlanner.applyCount", table: "Generated", session.draft?.assignments.count ?? 0)
    }
}

struct ChatGPTCommunicationDiagnosticsView: View {
    private enum DetailSection: String, CaseIterable, Identifiable {
        case conversation
        case request
        case rawResponse
        case parsing

        var id: Self { self }
        var title: LocalizedStringKey {
            switch self {
            case .conversation: "Gespräch"
            case .request: "Anfrage"
            case .rawResponse: "Rohantwort"
            case .parsing: "Auswertung"
            }
        }
    }

    @ObservedObject var connection: ChatGPTConnectionController
    @State private var selectedTraceID: UUID?
    @State private var detailSection: DetailSection = .conversation
    @State private var confirmingClear = false

    private var selectedTrace: ChatGPTCommunicationTrace? {
        connection.communicationTraces.first(where: { $0.id == selectedTraceID })
            ?? connection.communicationTraces.first
    }

    var body: some View {
        HSplitView {
            traceList
                .frame(minWidth: 220, idealWidth: 250, maxWidth: 310)
            traceDetail
                .frame(minWidth: 560, maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(RomanescoTheme.canvas)
        .navigationTitle("LLM-Kommunikation")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Verlauf löschen", systemImage: "trash") {
                    confirmingClear = true
                }
                .disabled(connection.communicationTraces.isEmpty)
                .accessibilityIdentifier("llmTrace.clear")
            }
        }
        .confirmationDialog(
            "Kommunikationsverlauf löschen?",
            isPresented: $confirmingClear
        ) {
            Button("Verlauf löschen", role: .destructive) {
                connection.clearCommunicationTraces()
                selectedTraceID = nil
            }
            Button("Abbrechen", role: .cancel) {}
        } message: {
            Text("Die Diagnosedaten sind nur im Arbeitsspeicher vorhanden und können nicht wiederhergestellt werden.")
        }
        .onAppear { selectNewestTraceIfNeeded() }
        .onChange(of: connection.communicationTraces.first?.id) { selectNewestTraceIfNeeded() }
    }

    private var traceList: some View {
        VStack(spacing: 0) {
            if connection.communicationTraces.isEmpty {
                ContentUnavailableView(
                    "Noch keine Kommunikation",
                    systemImage: "text.document",
                    description: Text("ChatGPT-Anfragen aus dem KI-Planer erscheinen hier.")
                )
            } else {
                List(selection: $selectedTraceID) {
                    ForEach(connection.communicationTraces) { trace in
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: outcomeSymbol(trace.outcome))
                                .foregroundStyle(.primary)
                            VStack(alignment: .leading, spacing: 3) {
                                HStack {
                                    Text(trace.startedAt, format: .dateTime.hour().minute().second())
                                        .font(.headline)
                                    Spacer()
                                    Text(outcomeTitle(trace.outcome)).font(.caption)
                                }
                                Text(traceExcerpt(trace))
                                    .font(.subheadline)
                                    .lineLimit(2)
                                Text(trace.model).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                        .padding(.vertical, 3)
                        .tag(trace.id)
                        .accessibilityElement(children: .combine)
                    }
                }
                .listStyle(.sidebar)
                .accessibilityIdentifier("llmTrace.list")
            }
        }
        .background(RomanescoTheme.surface)
    }

    @ViewBuilder
    private var traceDetail: some View {
        if let trace = selectedTrace {
            VStack(spacing: 0) {
                traceHeader(trace)
                Divider().overlay(RomanescoTheme.divider)
                HStack(spacing: 7) {
                    Image(systemName: "hand.raised.fill")
                        .foregroundStyle(RomanescoTheme.information)
                    Text("Enthält möglicherweise Rezepttexte und persönliche Planungsangaben. Nur bis zum Beenden von Romanesco gespeichert.")
                        .font(.caption)
                        .foregroundStyle(RomanescoTheme.secondaryInk)
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(RomanescoTheme.wash)
                Picker("Ansicht", selection: $detailSection) {
                    ForEach(DetailSection.allCases) { section in
                        Text(section.title).tag(section)
                    }
                }
                .pickerStyle(.segmented)
                .padding(12)
                .accessibilityIdentifier("llmTrace.section")
                detail(trace, section: detailSection)
            }
        } else {
            ContentUnavailableView("Keine Kommunikation ausgewählt", systemImage: "text.document")
        }
    }

    private func traceHeader(_ trace: ChatGPTCommunicationTrace) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Label(outcomeTitle(trace.outcome), systemImage: outcomeSymbol(trace.outcome))
                    .font(.headline)
                    .foregroundStyle(outcomeColor(trace.outcome))
                Spacer()
                Text(trace.startedAt, format: .dateTime.year().month().day().hour().minute().second())
                    .font(.caption)
                    .foregroundStyle(RomanescoTheme.secondaryInk)
            }
            HStack(spacing: 8) {
                Text(trace.model)
                Text("•")
                Text(trace.responseStatus ?? String(localized: "Noch keine HTTP-Antwort"))
                if let duration = duration(trace) {
                    Text("•")
                    Text(duration)
                }
                Spacer()
            }
            .font(.caption)
            .foregroundStyle(RomanescoTheme.secondaryInk)
            .textSelection(.enabled)
        }
        .padding(14)
        .background(RomanescoTheme.surface)
    }

    @ViewBuilder
    private func detail(_ trace: ChatGPTCommunicationTrace, section: DetailSection) -> some View {
        switch section {
        case .conversation:
            conversation(trace)
        case .request:
            traceText(
                title: "Exakte Anfrage",
                copyLabel: "Anfrage-JSON kopieren",
                value: "HTTP HEADERS\n\(trace.requestHeaders)\n\nJSON BODY\n\(trace.requestBody)"
            )
        case .rawResponse:
            traceText(
                title: "Exakte Rohantwort",
                copyLabel: "Rohantwort kopieren",
                value: ([trace.responseStatus, trace.responseHeaders]
                    .compactMap { $0 }.joined(separator: "\n"))
                    + "\n\nSSE STREAM\n\(trace.rawResponseBody)"
            )
        case .parsing:
            traceText(
                title: "Technische Auswertung",
                copyLabel: "Auswertung kopieren",
                value: "EXTRACTED OUTPUT\n\(trace.extractedOutput)\n\nDECODED OUTPUT\n\(trace.parsedOutput ?? "")\n\nERROR\n\(trace.errorDescription ?? "")"
            )
        }
    }

    private func conversation(_ trace: ChatGPTCommunicationTrace) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                transcriptCard(
                    title: "Du → Romanesco",
                    systemImage: "person.fill",
                    value: trace.humanRequest ?? String(localized: "Anfrage nicht aufgezeichnet")
                )
                transcriptCard(
                    title: "Romanesco → ChatGPT",
                    systemImage: "arrow.up.right",
                    value: trace.humanContextSummary ?? String(localized: "Kontextzusammenfassung nicht verfügbar")
                )
                transcriptCard(
                    title: "ChatGPT → Romanesco",
                    systemImage: "arrow.down.left",
                    value: readableResponse(trace)
                )
                transcriptCard(
                    title: "Romanesco hat verstanden",
                    systemImage: trace.errorDescription == nil ? "checkmark.circle.fill" : "exclamationmark.triangle.fill",
                    value: trace.interpretation ?? trace.errorDescription ?? String(localized: "Noch nicht ausgewertet"),
                    isError: trace.errorDescription != nil
                )
            }
            .padding(14)
        }
        .accessibilityIdentifier("llmTrace.conversation")
    }

    private func transcriptCard(
        title: LocalizedStringKey,
        systemImage: String,
        value: String,
        isError: Bool = false
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: systemImage)
                .font(.headline)
                .foregroundStyle(isError ? RomanescoTheme.destructive : RomanescoTheme.primaryInk)
            Text(value)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .background(RomanescoTheme.surface, in: RoundedRectangle(cornerRadius: 10))
        .overlay { RoundedRectangle(cornerRadius: 10).stroke(RomanescoTheme.divider) }
        .accessibilityElement(children: .combine)
    }

    private func traceText(
        title: LocalizedStringKey,
        copyLabel: LocalizedStringKey,
        value: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title).font(.headline)
                Spacer()
                Button("Kopieren", systemImage: "doc.on.doc") { copy(value) }
                    .disabled(value.isEmpty)
                    .accessibilityLabel(Text(copyLabel))
            }
            ScrollView([.horizontal, .vertical]) {
                Text(value.isEmpty ? String(localized: "Keine Daten") : value)
                    .font(.system(.body, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .padding(10)
            }
            .background(RomanescoTheme.surface, in: RoundedRectangle(cornerRadius: 8))
            .overlay { RoundedRectangle(cornerRadius: 8).stroke(RomanescoTheme.divider) }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 14)
        .frame(maxHeight: .infinity)
    }

    private func readableResponse(_ trace: ChatGPTCommunicationTrace) -> String {
        let response = trace.humanResponse?.trimmingCharacters(in: .whitespacesAndNewlines)
        let headline = response?.isEmpty == false ? response! : trace.extractedOutput
        guard !trace.humanAssignments.isEmpty else { return headline }
        return headline + "\n\n" + trace.humanAssignments.map { "• \($0)" }.joined(separator: "\n")
    }

    private func traceExcerpt(_ trace: ChatGPTCommunicationTrace) -> String {
        let request = trace.humanRequest?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return request.isEmpty ? trace.model : request
    }

    private func selectNewestTraceIfNeeded() {
        if selectedTraceID == nil || !connection.communicationTraces.contains(where: { $0.id == selectedTraceID }) {
            selectedTraceID = connection.communicationTraces.first?.id
        }
    }

    private func duration(_ trace: ChatGPTCommunicationTrace) -> String? {
        guard let finishedAt = trace.finishedAt else { return nil }
        return Duration.seconds(finishedAt.timeIntervalSince(trace.startedAt)).formatted(.units(allowed: [.seconds, .milliseconds], width: .abbreviated))
    }

    private func outcomeTitle(_ outcome: ChatGPTCommunicationTrace.Outcome) -> String {
        switch outcome {
        case .running: String(localized: "Läuft")
        case .succeeded: String(localized: "Erfolgreich")
        case .failed: String(localized: "Fehlgeschlagen")
        }
    }

    private func outcomeSymbol(_ outcome: ChatGPTCommunicationTrace.Outcome) -> String {
        switch outcome {
        case .running: "progress.indicator"
        case .succeeded: "checkmark.circle.fill"
        case .failed: "exclamationmark.triangle.fill"
        }
    }

    private func outcomeColor(_ outcome: ChatGPTCommunicationTrace.Outcome) -> Color {
        switch outcome {
        case .running: RomanescoTheme.information
        case .succeeded: RomanescoTheme.success
        case .failed: RomanescoTheme.destructive
        }
    }

    private func copy(_ value: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
    }
}

private struct MacAIPlannerRecipePicker: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    let select: (Recipe) -> Void
    private var recipes: [Recipe] {
        query.isEmpty ? model.recipes : model.recipes.filter { $0.name.localizedCaseInsensitiveContains(query) }
    }
    var body: some View {
        NavigationStack {
            List(recipes) { recipe in
                Button { select(recipe); dismiss() } label: { RecipeRow(recipe: recipe) }.buttonStyle(.plain)
            }
            .searchable(text: $query, prompt: "Rezepte suchen")
            .navigationTitle("Rezept auswählen")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } } }
        }
        .frame(minWidth: 560, minHeight: 520)
    }
}
#endif
