#if os(iOS)
import RomanescoKit
import SafariServices
import SwiftUI

extension MealPlanningAIProvider {
    var localizedDisplayName: String {
        switch self {
        case .none: String(localized: "Keine KI")
        case .chatGPT: "ChatGPT"
        case .appleIntelligence: "Apple Intelligence"
        }
    }
}

struct IntelligenceProviderSettingsView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Form {
            Section {
                Picker("Anbieter", selection: $model.mealPlanningProvider) {
                    Text("Keine KI").tag(MealPlanningAIProvider.none)
                    Text("ChatGPT").tag(MealPlanningAIProvider.chatGPT)
                    Text("Apple Intelligence").tag(MealPlanningAIProvider.appleIntelligence)
                }
                .pickerStyle(.menu)
                .accessibilityIdentifier("aiProvider.selection")
            } footer: {
                Text("Die Auswahl und die Verbindung werden nur auf diesem Gerät gespeichert.")
            }

            switch model.mealPlanningProvider {
            case .none:
                Section {
                    Label("KI-gestützte Planung ist ausgeschaltet.", systemImage: "sparkles")
                        .foregroundStyle(RomanescoTheme.secondaryInk)
                }
            case .chatGPT:
                ChatGPTConnectionSection(connection: model.chatGPT)
            case .appleIntelligence:
                Section {
                    NavigationLink(destination: AppleIntelligenceDiagnosticsView()) {
                        Label("Apple Intelligence-Diagnose", systemImage: "sparkles")
                    }
                    .accessibilityIdentifier("settings.appleIntelligenceDiagnostics")
                } footer: {
                    Text("Apple Intelligence ist nur auf unterstützten Geräten verfügbar.")
                }
            }
        }
        .romanescoScrollableBackground()
        .navigationTitle("KI-Anbieter")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// Keep controller assumptions isolated here so the OAuth implementation can evolve
// without leaking provider-specific state into the rest of the planning UI.
private struct ChatGPTConnectionSection: View {
    @ObservedObject var connection: ChatGPTConnectionController

    var body: some View {
        Section {
            if isConnected {
                Label {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(accountDisplayName ?? "ChatGPT")
                            .foregroundStyle(RomanescoTheme.primaryInk)
                        Text("ChatGPT-Tarif wird verwendet")
                            .font(.caption)
                            .foregroundStyle(RomanescoTheme.secondaryInk)
                    }
                } icon: {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(RomanescoTheme.success)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("chatgpt.connectionStatus")

                if !connection.models.isEmpty {
                    Picker("Modell", selection: selectedModel) {
                        ForEach(connection.models) { model in
                            Text(model.displayName).tag(model.slug)
                        }
                    }
                    .pickerStyle(.menu)
                    .accessibilityIdentifier("chatgpt.model")
                }

                if let warning = connection.connectionWarning {
                    Label(warning, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(RomanescoTheme.destructive)
                        .accessibilityIdentifier("chatgpt.warning")

                    Button("Modelle erneut laden") {
                        Task { await connection.retryModelLoading() }
                    }
                    .accessibilityIdentifier("chatgpt.retryModels")
                }

                Link("Nutzung verwalten", destination: ChatGPTConnectionController.manageUsageURL)
                    .accessibilityIdentifier("chatgpt.manageUsage")

                Button("Verbindung trennen", role: .destructive) {
                    Task { await connection.disconnect() }
                }
                .accessibilityIdentifier("chatgpt.disconnect")
            } else {
                Label("Nicht verbunden", systemImage: "person.crop.circle.badge.questionmark")
                    .foregroundStyle(RomanescoTheme.secondaryInk)
                    .accessibilityIdentifier("chatgpt.connectionStatus")

                Button {
                    Task { await connection.startAuthorization() }
                } label: {
                    HStack {
                        Text("Continue with ChatGPT")
                        Spacer()
                        if isConnecting {
                            ProgressView().controlSize(.small)
                        }
                    }
                }
                .disabled(isConnecting)
                .accessibilityIdentifier("chatgpt.connect")

                if case .failed(let message) = connection.status {
                    Label(message, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(RomanescoTheme.destructive)
                        .accessibilityIdentifier("chatgpt.error")
                }
            }
        } header: {
            Text("ChatGPT")
        } footer: {
            Text("Zur Anmeldung wird der Browser geöffnet. Romanesco sendet nur den für deine Anfrage ausgewählten Planungskontext. Die Nutzung des ChatGPT-Tarifs hängt von der Berechtigung des gewählten Kontos und Workspace ab.")
        }
        .sheet(item: authorizationDestination) { destination in
            ChatGPTAuthorizationBrowser(url: destination.url)
                .ignoresSafeArea()
                .accessibilityIdentifier("chatgpt.authorizationBrowser")
        }
    }

    private var isConnected: Bool {
        if case .connected = connection.status { return true }
        return false
    }

    private var isConnecting: Bool {
        connection.status == .connecting
    }

    private var accountDisplayName: String? {
        if case .connected(let account) = connection.status { return account }
        return nil
    }

    private var selectedModel: Binding<String> {
        Binding(
            get: { connection.selectedModel ?? connection.models.first?.slug ?? "" },
            set: connection.chooseModel
        )
    }

    private var authorizationDestination: Binding<ChatGPTAuthorizationDestination?> {
        Binding(
            get: { connection.authorizationURL.map(ChatGPTAuthorizationDestination.init(url:)) },
            set: { destination in
                if destination == nil { connection.authorizationBrowserDismissed() }
            }
        )
    }
}

private struct ChatGPTAuthorizationDestination: Identifiable {
    var id: String { url.absoluteString }
    let url: URL
}

private struct ChatGPTAuthorizationBrowser: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> SFSafariViewController {
        let controller = SFSafariViewController(url: url)
        controller.view.accessibilityIdentifier = "chatgpt.authorizationBrowser"
        return controller
    }

    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}

struct MealPlanningAssistantView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @FocusState private var promptIsFocused: Bool

    let weekStart: LocalDate
    @State private var prompt = ""
    @State private var isAccepting = false

    private var visibleMessages: [MealPlanningChatMessage] {
        model.mealPlanningMessages.filter { $0.role != .developer }
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 16) {
                        contextCard
                        standingInstructions

                        if visibleMessages.isEmpty {
                            initialPrompt
                        } else {
                            ForEach(visibleMessages) { message in
                                PlannerMessageView(message: message).id(message.id)
                            }
                        }

                        if model.isMealPlannerSending {
                            HStack(spacing: 10) {
                                ProgressView()
                                Text("ChatGPT antwortet …")
                                    .foregroundStyle(RomanescoTheme.secondaryInk)
                            }
                            .accessibilityElement(children: .combine)
                            .accessibilityIdentifier("planner.streaming")
                        }

                        if let draft = model.mealPlanningDraft {
                            MealPlanDraftView(draft: draft).id("planner.draft")
                        }
                    }
                    .padding(16)
                }
                .background(RomanescoTheme.canvas)
                .accessibilityIdentifier("planner.messages")
                .onChange(of: visibleMessages.count) {
                    guard let last = visibleMessages.last else { return }
                    withAnimation { proxy.scrollTo(last.id, anchor: .bottom) }
                }
                .onChange(of: model.mealPlanningDraft) {
                    guard model.mealPlanningDraft != nil else { return }
                    withAnimation { proxy.scrollTo("planner.draft", anchor: .bottom) }
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { composer }
            .navigationTitle("Woche planen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Schließen") { dismiss() }
                        .disabled(model.isMealPlannerSending || isAccepting)
                }
            }
            .interactiveDismissDisabled(model.isMealPlannerSending || isAccepting)
            .onAppear { model.resetMealPlanningSession() }
        }
    }

    private var contextCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(weekRange, systemImage: "calendar")
                .font(.headline)
                .foregroundStyle(RomanescoTheme.primaryInk)
            Text("\(min(model.recipes.count, MealPlanningContextBuilder.maximumRecipes)) Rezepte, Bewertungen und zuletzt eingeplante Mahlzeiten")
                .font(.subheadline)
                .foregroundStyle(RomanescoTheme.secondaryInk)
            Label("Bestehende Mahlzeiten bleiben unverändert.", systemImage: "lock")
                .font(.footnote)
                .foregroundStyle(RomanescoTheme.secondaryInk)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(RomanescoTheme.wash, in: RoundedRectangle(cornerRadius: 16))
        .accessibilityElement(children: .combine)
    }

    private var standingInstructions: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Dauerhafte Vorgaben")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(RomanescoTheme.secondaryInk)
            TextField(
                "Unter der Woche schnell, am Wochenende aufwendiger.",
                text: $model.mealPlanningStandingInstructions,
                axis: .vertical
            )
            .lineLimit(2...5)
            .textFieldStyle(.roundedBorder)
            .accessibilityIdentifier("planner.standingInstructions")
        }
    }

    private var initialPrompt: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Was ist nächste Woche wichtig?")
                .font(.title3.weight(.semibold))
                .foregroundStyle(RomanescoTheme.primaryInk)
            Text("Zum Beispiel: Mittwoch sind wir unterwegs, Sonntag kommen vier Gäste.")
                .font(.subheadline)
                .foregroundStyle(RomanescoTheme.secondaryInk)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 8)
    }

    private var composer: some View {
        VStack(spacing: 0) {
            Divider().overlay(RomanescoTheme.divider)
            HStack(alignment: .bottom, spacing: 10) {
                TextField("Nachricht an ChatGPT", text: $prompt, axis: .vertical)
                    .lineLimit(1...5)
                    .textFieldStyle(.roundedBorder)
                    .focused($promptIsFocused)
                    .submitLabel(.send)
                    .onSubmit(send)
                    .accessibilityIdentifier("planner.composer")

                Button(action: send) {
                    Label("Senden", systemImage: "arrow.up.circle.fill")
                        .labelStyle(.iconOnly)
                        .font(.title2)
                }
                .frame(minWidth: 44, minHeight: 44)
                .disabled(!canSend)
                .accessibilityLabel("Senden")
                .accessibilityIdentifier("planner.send")
            }
            .padding(12)

            if let draft = model.mealPlanningDraft, !draft.assignments.isEmpty {
                Button { acceptDraft() } label: {
                    HStack {
                        Text("\(draft.assignments.count) Mahlzeiten übernehmen")
                        Spacer()
                        if isAccepting { ProgressView().controlSize(.small) }
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(isAccepting || model.isMealPlannerSending)
                .padding(.horizontal, 12)
                .padding(.bottom, 12)
                .accessibilityHint("Erst dann wird der gemeinsame Wochenplan geändert.")
                .accessibilityIdentifier("planner.accept")
            }
        }
        .background(RomanescoTheme.surface)
    }

    private var canSend: Bool {
        !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !model.isMealPlannerSending && !isAccepting
    }

    private func send() {
        let value = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, canSend else { return }
        prompt = ""
        promptIsFocused = false
        Task { await model.sendMealPlanningPrompt(value, weekStart: weekStart) }
    }

    private func acceptDraft() {
        isAccepting = true
        Task {
            let accepted = await model.acceptMealPlanningDraft()
            isAccepting = false
            if accepted { dismiss() }
        }
    }

    private var weekRange: String {
        let end = adding(days: 6, to: weekStart)
        return "\(Self.dateFormatter.string(from: weekStart.date(in: .current))) – \(Self.dateFormatter.string(from: end.date(in: .current)))"
    }

    private func adding(days: Int, to date: LocalDate) -> LocalDate {
        let instant = Calendar.current.date(byAdding: .day, value: days, to: date.date(in: .current))
            ?? date.date(in: .current)
        return LocalDate(instant)
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate("dMMM")
        return formatter
    }()
}

private struct PlannerMessageView: View {
    let message: MealPlanningChatMessage

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(message.role == .user ? "Du" : "ChatGPT")
                .font(.caption.weight(.semibold))
                .foregroundStyle(RomanescoTheme.secondaryInk)
            Text(message.content)
                .foregroundStyle(RomanescoTheme.primaryInk)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(message.role == .user ? RomanescoTheme.surface : RomanescoTheme.wash,
                    in: RoundedRectangle(cornerRadius: 14))
        .overlay {
            if message.role == .user {
                RoundedRectangle(cornerRadius: 14).stroke(RomanescoTheme.divider)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(verbatim: "\(message.role == .user ? String(localized: "Du") : "ChatGPT"): \(message.content)"))
    }
}

private struct MealPlanDraftView: View {
    let draft: MealPlanDraft

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Entwurf")
                .font(.headline)
                .foregroundStyle(RomanescoTheme.primaryInk)
                .padding(.bottom, 10)

            ForEach(Array(draft.assignments.enumerated()), id: \.element.id) { index, assignment in
                if index > 0 { Divider().overlay(RomanescoTheme.divider) }
                VStack(alignment: .leading, spacing: 5) {
                    Text(Self.dayFormatter.string(from: assignment.date.date(in: .current)))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(RomanescoTheme.secondaryInk)
                    Text(assignment.recipeTitle)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(RomanescoTheme.primaryInk)
                    HStack(spacing: 8) {
                        Text(assignment.slot.localizedDisplayName)
                        if assignment.multiplier != 1 {
                            Text("× \(assignment.multiplier.formatted())")
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(RomanescoTheme.secondaryInk)
                    if !assignment.rationale.isEmpty {
                        Text(assignment.rationale)
                            .font(.subheadline)
                            .foregroundStyle(RomanescoTheme.secondaryInk)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 10)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("planner.suggestion.\(assignment.date.description)")
            }

            Text("Erst beim Übernehmen wird der gemeinsame Wochenplan geändert.")
                .font(.footnote)
                .foregroundStyle(RomanescoTheme.secondaryInk)
                .padding(.top, 10)
        }
        .padding(16)
        .background(RomanescoTheme.surface, in: RoundedRectangle(cornerRadius: 16))
        .overlay { RoundedRectangle(cornerRadius: 16).stroke(RomanescoTheme.divider) }
        .accessibilityIdentifier("planner.draft")
    }

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate("EEEEdMMM")
        return formatter
    }()
}
#endif
