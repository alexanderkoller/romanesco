import SwiftUI
import UniformTypeIdentifiers
import RomanescoKit

struct RootView: View {
    @EnvironmentObject private var model: AppModel
    @AppStorage("appearance") private var appearance = "light"
    @State private var selectedTab = RootTab.recipes
    @State private var recipePath: [UUID] = []

    private var preferredAppearance: ColorScheme? {
        if appearance == "light" { return .light }
        if appearance == "dark" { return .dark }
        return nil
    }

    var body: some View {
        Group {
            if model.isStarting {
                ZStack {
                    RomanescoTheme.brandTile.ignoresSafeArea()
                    VStack(spacing: 24) {
                        RomanescoBrandMark(size: 240, backdrop: .transparent)
                        ProgressView("Romanesco wird geöffnet …")
                    }
                    .tint(RomanescoTheme.primaryInk)
                    .foregroundStyle(RomanescoTheme.primaryInk)
                }
                .accessibilityIdentifier("startup.loading")
            }
            else if model.storageFailureMessage != nil { StorageRecoveryView() }
            else if model.household == nil { WelcomeView() }
            else {
#if os(macOS)
                MacRootNavigationView()
#else
                TabView(selection: $selectedTab) {
                    NavigationStack(path: $recipePath) { RecipeLibraryView() }
                        .tabItem { Label("Rezepte", systemImage: "book.closed") }
                        .accessibilityIdentifier("tab.recipes")
                        .tag(RootTab.recipes)
                    NavigationStack {
                        PlanningView { recipeID in
                            selectedTab = .recipes
                            recipePath = [recipeID]
                        }
                    }
                    .tabItem { Label("Wochenplan", systemImage: "calendar") }
                    .accessibilityIdentifier("tab.planning")
                    .tag(RootTab.planning)
                    NavigationStack { ShoppingView() }
                        .tabItem { Label("Einkauf", systemImage: "cart") }
                        .accessibilityIdentifier("tab.shopping")
                        .tag(RootTab.shopping)
                    NavigationStack { HouseholdSettingsView() }
                        .tabItem { Label("Einstellungen", systemImage: "gearshape") }
                        .accessibilityIdentifier("tab.settings")
                        .tag(RootTab.settings)
                }
#endif
            }
        }
        .accessibilityHidden(model.isAcceptingCloudShare)
        .alert("Fehler", isPresented: Binding(
            get: { model.errorMessage != nil },
            set: { visible in
                guard !visible else { return }
                Task { @MainActor in model.errorMessage = nil }
            }
        )) {
            Button("OK") { model.errorMessage = nil }
        } message: { Text(model.errorMessage ?? "") }
        .alert(item: $model.pendingCloudShareAcceptance) { pending in
            switch pending.reason {
            case .invitation:
                Alert(
                    title: Text("Zur geteilten Sammlung wechseln?"),
                    message: Text("Du wurdest zu „\(pending.invitedCollectionName)“ eingeladen. Romanesco erstellt zuerst eine Wiederherstellungssicherung von „\(pending.existingCollectionName)“. Die neue Sammlung wird vor dem Wechsel anhand ihrer iCloud-Daten geprüft. In iCloud werden keine Daten gelöscht."),
                    primaryButton: .default(Text("Sichern & wechseln")) {
                        model.confirmCloudShareReplacement()
                    },
                    secondaryButton: .cancel(Text("Abbrechen")) {
                        model.cancelCloudShareReplacement()
                    }
                )
            case .existingICloudCollection:
                Alert(
                    title: Text("iCloud-Sammlung auf diesem Gerät verwenden?"),
                    message: Text("In iCloud wurde bereits „\(pending.invitedCollectionName)“ gefunden. „\(pending.existingCollectionName)“ auf diesem Gerät wird vor dem Wechsel gesichert. Nur hier vorhandene Änderungen bleiben in der Sicherung. Romanesco prüft die iCloud-Sammlung einschließlich ihrer Fotos. In iCloud werden keine Daten gelöscht."),
                    primaryButton: .default(Text("Sichern & iCloud verwenden")) {
                        model.confirmCloudShareReplacement()
                    },
                    secondaryButton: .cancel(Text("Abbrechen")) {
                        model.cancelCloudShareReplacement()
                    }
                )
            }
        }
        .overlay {
            if let progress = model.cloudCollectionProgress {
                ZStack {
                    RomanescoTheme.canvas.ignoresSafeArea()
                    VStack(spacing: 12) {
                        Text("Gemeinsame Sammlung wird geladen")
                            .font(.headline)
                            .foregroundStyle(RomanescoTheme.primaryInk)
                        ProgressView(value: progress.value, total: progress.total)
                            .progressViewStyle(.linear)
                            .accessibilityLabel(Text("Gemeinsame Sammlung wird geladen"))
                            .accessibilityIdentifier("cloudShare.progress")
                        HStack(spacing: 8) {
                            ProgressView()
                                .controlSize(.small)
                                .accessibilityHidden(true)
                            Text(progress.stage.title)
                                .font(.subheadline)
                                .foregroundStyle(RomanescoTheme.secondaryInk)
                        }
                    }
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 300)
                    .padding(24)
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("cloudShare.accepting")
            }
        }
        .tint(RomanescoTheme.accent)
        .background(RomanescoTheme.canvas.ignoresSafeArea())
        .preferredColorScheme(preferredAppearance)
    }
}

struct CloudCollectionProgress {
    enum Stage: Int, CaseIterable {
        case preparing, attaching, synchronizing, verifying, backingUp, opening

        var title: LocalizedStringKey {
            switch self {
            case .preparing: "Wechsel wird vorbereitet …"
            case .attaching: "iCloud-Sammlung wird verbunden …"
            case .synchronizing: "Sammlung wird synchronisiert …"
            case .verifying: "Sammlung wird geprüft …"
            case .backingUp: "Wiederherstellungssicherung wird erstellt …"
            case .opening: "Sammlung wird geöffnet …"
            }
        }
    }

    let id = UUID()
    private(set) var stage: Stage = .preparing
    private(set) var value = 0.0
    var total: Double { Double(Stage.allCases.count) }

    mutating func advance(to stage: Stage, fraction: Double) -> Bool {
        let next = Double(stage.rawValue) + fraction
        guard stage.rawValue > self.stage.rawValue || (stage == self.stage && next > value) else { return false }
        self.stage = stage
        value = next
        return true
    }
}

private enum RootTab: Hashable {
    case recipes
    case planning
    case shopping
    case settings
}

#if os(macOS)
private struct MacRootNavigationView: View {
    @EnvironmentObject private var model: AppModel

    private enum Destination: String, CaseIterable, Identifiable {
        case recipes
        case planning
        case aiPlanner
        case shopping

        var id: Self { self }

        /// The AI planner is hidden from the UI for now; its code stays in place so it
        /// can return by adding it back here.
        static var visibleCases: [Destination] { allCases.filter { $0 != .aiPlanner } }

        var title: LocalizedStringKey {
            switch self {
            case .recipes: "Rezepte"
            case .planning: "Wochenplan"
            case .aiPlanner: "KI-Planer"
            case .shopping: "Einkauf"
            }
        }

        var systemImage: String {
            switch self {
            case .recipes: "book.closed"
            case .planning: "calendar"
            case .aiPlanner: "sparkles"
            case .shopping: "cart"
            }
        }
    }

    @State private var selection: Destination? = .recipes
    @State private var recipePath: [UUID] = []
    @StateObject private var aiPlannerSession = MacAIPlannerSession()

    var body: some View {
        NavigationSplitView {
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    RomanescoBrandMark(size: 40)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Romanesco")
                            .font(.headline)
                            .foregroundStyle(RomanescoTheme.primaryInk)
                        Text(model.household?.name ?? String(localized: "Meine Sammlung"))
                            .font(.caption)
                            .foregroundStyle(RomanescoTheme.secondaryInk)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 14)
                .padding(.top, 14)
                .padding(.bottom, 12)

                Divider()
                    .overlay(RomanescoTheme.divider)
                    .padding(.horizontal, 12)

                List(Destination.visibleCases, selection: $selection) { destination in
                    HStack(spacing: 11) {
                        Image(systemName: destination.systemImage)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(
                                selection == destination
                                    ? RomanescoTheme.accent
                                    : RomanescoTheme.secondaryInk
                            )
                            .frame(width: 30, height: 30)
                            .background(
                                selection == destination ? RomanescoTheme.wash : Color.clear,
                                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                            )
                        Text(destination.title)
                            .foregroundStyle(RomanescoTheme.primaryInk)
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                    .padding(.vertical, 2)
                    .tag(destination)
                    .accessibilityIdentifier("tab.\(destination.rawValue)")
                }
                .listStyle(.sidebar)
                .scrollContentBackground(.hidden)
            }
            .background(RomanescoTheme.surface)
            .navigationSplitViewColumnWidth(min: 210, ideal: 232, max: 280)
        } detail: {
            NavigationStack(path: $recipePath) {
                switch selection ?? .recipes {
                case .recipes: RecipeLibraryView()
                case .planning:
                    PlanningView { recipeID in
                        selection = .recipes
                        recipePath = [recipeID]
                    }
                case .aiPlanner: MacAIPlannerView(session: aiPlannerSession)
                case .shopping: ShoppingView()
                }
            }
            .background(RomanescoTheme.canvas)
        }
        .navigationSplitViewStyle(.balanced)
        .frame(minWidth: 900, minHeight: 620)
        .onChange(of: selection) {
            if selection != .recipes { recipePath.removeAll() }
        }
    }
}
#endif

struct WelcomeView: View {
    @EnvironmentObject private var model: AppModel
    @State private var name = String(localized: "Unsere Küche")
    @State private var showJoinInformation = false
    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                RomanescoBrandMark(size: 76)
                VStack(spacing: 8) {
                    Text("Romanesco").font(.system(.largeTitle, design: .serif, weight: .semibold))
                        .foregroundStyle(RomanescoTheme.primaryInk)
                    Text("Eure Rezepte, Mahlzeiten und Einkäufe an einem Ort.").multilineTextAlignment(.center).foregroundStyle(RomanescoTheme.secondaryInk)
                }
                VStack(spacing: 12) {
                    if !model.availableCloudCollections.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("In iCloud gefunden")
                                .font(.headline)
                                .foregroundStyle(RomanescoTheme.primaryInk)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            ForEach(model.availableCloudCollections) { collection in
                                Button {
                                    Task { await model.useCloudCollection(collection) }
                                } label: {
                                    HStack(spacing: 12) {
                                        Image(systemName: collection.role == .owner ? "icloud" : "person.2")
                                            .accessibilityHidden(true)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(collection.name).font(.headline)
                                            Text(collection.role == .owner
                                                 ? String(localized: "Eigene Sammlung")
                                                 : String(localized: "Geteilte Sammlung"))
                                                .font(.caption)
                                                .foregroundStyle(RomanescoTheme.secondaryInk)
                                            if let recipeCount = collection.recipeCount {
                                                Text("\(recipeCount) Rezepte")
                                                    .font(.caption)
                                                    .foregroundStyle(RomanescoTheme.secondaryInk)
                                            }
                                        }
                                        Spacer()
                                        Image(systemName: "arrow.down.circle")
                                            .accessibilityHidden(true)
                                    }
                                    .frame(maxWidth: .infinity)
                                }
                                .buttonStyle(.borderedProminent)
                                .accessibilityHint("Verwendet diese iCloud-Sammlung auf diesem Gerät")
                                .accessibilityIdentifier("welcome.cloudCollection.\(collection.id)")
                            }
                        }
                        Divider()
                    }
                    if model.availableCloudCollections.isEmpty {
                        TextField("Name der Sammlung", text: $name).textFieldStyle(.roundedBorder)
                            .textContentType(.organizationName).accessibilityIdentifier("welcome.householdName")
                        if model.canUseCloudSync {
                            createWithCloudButton.buttonStyle(.borderedProminent)
                        } else {
                            Text("iCloud ist auf diesem Gerät nicht verfügbar. Du kannst Romanesco trotzdem lokal verwenden und die Synchronisierung später aktivieren.")
                                .font(.footnote)
                                .foregroundStyle(RomanescoTheme.secondaryInk)
                                .multilineTextAlignment(.center)
                            Button { Task { await model.createHousehold(name: name, syncWithCloud: false) } } label: {
                                Label("Ohne iCloud fortfahren", systemImage: "internaldrive").frame(maxWidth: .infinity)
                            }.buttonStyle(.borderedProminent)
                                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                                .accessibilityIdentifier("welcome.createLocalHousehold")
                        }
                    }
                    if !model.recoveryArchives.isEmpty {
                        Divider()
                        Text("Wiederherstellbare Sammlungen")
                            .font(.headline)
                            .foregroundStyle(RomanescoTheme.primaryInk)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        ForEach(model.recoveryArchives) { archive in
                            Button {
                                Task { _ = await model.restoreRecoveryArchive(archive) }
                            } label: {
                                Label(archive.householdName, systemImage: "arrow.counterclockwise")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                    Button { showJoinInformation = true } label: {
                        Label("Einladung erhalten?", systemImage: "person.badge.plus")
                            .font(.callout)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(RomanescoTheme.accent)
                    .padding(.top, 4)
                    .accessibilityIdentifier("welcome.joinHousehold")
                }
                Text(model.canUseCloudSync
                     ? "Deine Sammlung wird privat über iCloud zwischen deinen Geräten synchronisiert. Das Teilen mit der Familie aktivierst du später separat."
                     : "Lokale Daten bleiben auf diesem Gerät. Sobald iCloud verfügbar ist, kannst du die Synchronisierung in den Einstellungen aktivieren.")
                    .font(.footnote).foregroundStyle(RomanescoTheme.secondaryInk).multilineTextAlignment(.center)
            }.padding(28).frame(maxWidth: 520)
        }
        .background(RomanescoTheme.canvas)
        .alert("So nimmst du eine Einladung an", isPresented: $showJoinInformation) {
            Button("Verstanden", role: .cancel) {}
        } message: {
            Text("Installiere Romanesco und stelle sicher, dass du auf diesem Gerät bei iCloud angemeldet bist. Öffne danach die Einladung aus Nachrichten oder Mail und wähle „Annehmen“. Du musst keine eigene Sammlung erstellen.")
        }
    }

    private var createWithCloudButton: some View {
        Button { Task { await model.createHousehold(name: name, syncWithCloud: true) } } label: {
            Label("Mit iCloud fortfahren", systemImage: "icloud").frame(maxWidth: .infinity)
        }
        .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        .accessibilityIdentifier("welcome.createHousehold")
    }
}

struct StorageRecoveryView: View {
    @EnvironmentObject private var model: AppModel
    @State private var showImporter = false
    var body: some View {
        ContentUnavailableView {
            Label("Lokale Daten nicht verfügbar", systemImage: "externaldrive.badge.exclamationmark")
        } description: {
            Text(RomanescoLocalization.text("recovery.storageUnavailable", table: "Generated"))
        } actions: {
            Button("Erneut versuchen") { Task { await model.retryPersistentStore() } }.buttonStyle(.borderedProminent)
                .accessibilityIdentifier("recovery.retry")
            Button("Sicherung auswählen") { showImporter = true }.buttonStyle(.bordered)
                .accessibilityIdentifier("recovery.restore")
        }
        .tint(RomanescoTheme.accent)
        .background(RomanescoTheme.canvas)
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.romanescoHousehold, .json]) { result in
            guard case .success(let url) = result else { return }
            Task {
                _ = await model.replaceFailedStore(fromPortableBackupAt: url)
            }
        }
    }
}


