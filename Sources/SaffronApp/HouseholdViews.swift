import SwiftUI
import UniformTypeIdentifiers
import SaffronKit

extension UTType {
    static let saffronHousehold = UTType(exportedAs: "de.saffron.household", conformingTo: .json)
    static let paprikaRecipes = UTType(importedAs: "de.saffron.paprika-recipes", conformingTo: .zip)
}

struct HouseholdExportDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.saffronHousehold, .json] }
    var data = Data()

    init(data: Data = Data()) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else {
            throw CocoaError(.fileReadCorruptFile)
        }
        self.data = data
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

struct HouseholdSettingsView: View {
    @EnvironmentObject private var model: AppModel
    @State private var exportDocument = HouseholdExportDocument()
    @State private var showExporter = false
    @State private var showImporter = false
    @State private var showPaprikaImporter = false
    @State private var pendingImport: Data?
    @State private var confirmImport = false
    @State private var statusMessage: String?

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text(model.household?.name ?? "Meine Sammlung").font(.title2.bold())
                    Label("Auf diesem iPhone sicher gespeichert", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(SaffronTheme.success)
                }.padding(.vertical, 4)
                NavigationLink(destination: HouseholdMembersView()) {
                    Label("Personen", systemImage: "person.2")
                }
                .accessibilityIdentifier("household.members")
                NavigationLink(destination: SyncStatusView()) {
                    Label("Geräte & Synchronisierung", systemImage: "arrow.triangle.2.circlepath")
                }
                .accessibilityIdentifier("household.sync")
            } header: {
                Text("Gemeinsame Sammlung")
            }
            Section("Übersicht") {
                LabeledContent("Rezepte", value: "\(model.recipes.count)")
                LabeledContent("Einkaufsartikel", value: "\(model.shoppingItems.count)")
                LabeledContent("Geplante Mahlzeiten", value: "\(model.meals.count)")
            }
            Section("App") {
                NavigationLink("Darstellung & Verhalten", destination: HouseholdPreferencesView())
                    .accessibilityIdentifier("household.settings")
            }
            Section {
                Button { showPaprikaImporter = true } label: {
                    Label("Paprika-Export importieren", systemImage: "square.and.arrow.down.on.square")
                }
                .accessibilityHint("Importiert eine Paprika-Rezeptsammlung aus einer paprikarecipes-Datei")
                .accessibilityIdentifier("household.importPaprika")

                Button {
                    Task {
                        guard let data = await model.portableExportData() else { return }
                        exportDocument = HouseholdExportDocument(data: data)
                        showExporter = true
                    }
                } label: { Label("Saffron-Sicherung exportieren", systemImage: "square.and.arrow.up") }
                .accessibilityHint("Erstellt eine portable JSON-Sicherungsdatei")
                .accessibilityIdentifier("household.export")

                Button { showImporter = true } label: {
                    Label("Saffron-Sicherung importieren", systemImage: "square.and.arrow.down")
                }
                .accessibilityHint("Wählt eine Sicherungsdatei; vor dem Import wird nachgefragt")
                .accessibilityIdentifier("household.import")
            } header: {
                Text("Daten")
            } footer: {
                Text("Der Paprika-Import ist für die einmalige Übernahme gedacht. Saffron-Sicherungen enthalten die vollständige Sammlung einschließlich Planung und Einkaufsliste.")
            }
            Section("Erweitert") {
                LabeledContent("Kategorien", value: "\(model.categories.count)")
                NavigationLink("Gelöschte Rezepte", destination: DeletedRecipesView())
                    .accessibilityHint("Öffnet den Papierkorb und stellt Rezepte wieder her")
                NavigationLink("Änderungsverlauf", destination: RecipeHistoryListView())
                    .accessibilityHint("Zeigt gespeicherte Versionen der Rezepte")
                NavigationLink("Konflikte", destination: ConflictListView())
                    .accessibilityHint("Zeigt konkurrierende Rezeptversionen")
            }
        }
        .saffronScrollableBackground()
        .navigationTitle("Einstellungen")
        .navigationBarTitleDisplayMode(.inline)
        .fileExporter(isPresented: $showExporter, document: exportDocument,
                      contentType: .saffronHousehold, defaultFilename: exportFilename) { result in
            if case .failure(let error) = result { model.report(error) }
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.saffronHousehold, .json]) { result in
            guard case .success(let url) = result else {
                if case .failure(let error) = result { model.report(error) }
                return
            }
            Task { await prepareImport(from: url) }
        }
        .fileImporter(isPresented: $showPaprikaImporter, allowedContentTypes: [.paprikaRecipes, .json]) { result in
            guard case .success(let url) = result else {
                if case .failure(let error) = result { model.report(error) }
                return
            }
            Task { await importPaprika(from: url) }
        }
        .alert("Sicherung importieren?", isPresented: $confirmImport) {
            Button("Abbrechen", role: .cancel) { pendingImport = nil }
            Button("Importieren", role: .destructive) {
                guard let data = pendingImport else { return }
                pendingImport = nil
                Task {
                    if await model.restorePortableData(data) {
                        statusMessage = "Die Sicherung wurde importiert."
                    }
                }
            }
        } message: {
            Text("Die Daten werden mit der aktuellen Sammlung zusammengeführt. Dieser Vorgang kann vorhandene Einträge aktualisieren.")
        }
        .alert("Import abgeschlossen", isPresented: Binding(
            get: { statusMessage != nil },
            set: { if !$0 { statusMessage = nil } }
        )) { Button("OK") { statusMessage = nil } } message: { Text(statusMessage ?? "") }
    }

    private var exportFilename: String {
        let base = (model.household?.name ?? "Saffron").replacingOccurrences(of: "/", with: "-")
        return "\(base)-Sicherung"
    }

    private func prepareImport(from url: URL) async {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            _ = try PortableHouseholdCodec.decode(data)
            pendingImport = data
            confirmImport = true
        } catch { model.report(error) }
    }

    private func importPaprika(from url: URL) async {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try await Task.detached { try Data(contentsOf: url) }.value
            if let result = await model.importFile(data) {
                statusMessage = "\(result.created) importiert, \(result.updated) aktualisiert, \(result.skipped) übersprungen."
            }
        } catch { model.report(error) }
    }
}

private struct HouseholdMembersView: View {
    @EnvironmentObject private var model: AppModel
    @State private var invitationURL: URL?
    @State private var status = HouseholdShareStatus(state: .localOnly)
    var body: some View {
        List {
            Section("Personen") {
                VStack(alignment: .leading, spacing: 4) {
                    Label("Du", systemImage: "person.crop.circle.fill")
                    Text("Dieses iPhone").font(.caption).foregroundStyle(.secondary)
                }
            }
            Section {
                if let invitationURL {
                    ShareLink(item: invitationURL) {
                        Label("Einladung teilen", systemImage: "square.and.arrow.up")
                    }.accessibilityIdentifier("household.shareInvitation")
                } else if status.state != .participant {
                    Button("Partnerin einladen") {
                        Task {
                            invitationURL = await model.createHouseholdShare()
                            status = await model.householdShareStatus()
                        }
                    }
                    .accessibilityIdentifier("household.invite")
                }
                Text(statusText).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .saffronScrollableBackground()
        .navigationTitle("Mitglieder")
        .task { status = await model.householdShareStatus() }
    }

    private var statusText: String {
        switch status.state {
        case .localOnly: "Noch nicht über iCloud geteilt."
        case .ownerShared: "Diese Sammlung wird über iCloud geteilt."
        case .participant: "Du verwendest eine über iCloud geteilte Sammlung."
        }
    }
}

private struct HouseholdPreferencesView: View {
    @AppStorage("appearance") private var appearance = "light"
    @AppStorage("cooking.keepAwake") private var keepAwake = true
    @AppStorage("measurements.defaultSystem") private var measurementSystem = MeasurementSystem.metric
    var body: some View {
        Form {
            Section("Maße") {
                Picker("Standardmaßsystem", selection: $measurementSystem) {
                    Text("Metrisch").tag(MeasurementSystem.metric)
                    Text("US-amerikanisch").tag(MeasurementSystem.american)
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("settings.measurementSystem")
                Text(measurementHelp)
                    .font(.footnote)
                    .foregroundStyle(SaffronTheme.secondaryInk)
                NavigationLink("Geprüfte Cup-Umrechnungen") {
                    CupWeightDecisionListView()
                }
            }
            Picker("Darstellung", selection: $appearance) {
                Text("Hell (Standard)").tag("light"); Text("System").tag("system"); Text("Dunkel").tag("dark")
            }
            Toggle("Bildschirm beim Kochen eingeschaltet lassen", isOn: $keepAwake)
            Section("Über") {
                HStack(spacing: 12) {
                    SaffronBrandMark(size: 42)
                    Text("Saffron").font(.system(.title3, design: .serif, weight: .semibold))
                }
                LabeledContent("Datenformat", value: "1")
            }
        }
        .saffronScrollableBackground()
        .navigationTitle("Einstellungen")
    }

    private var measurementHelp: String {
        switch measurementSystem {
        case .metric:
            "Trockene Zutaten werden mithilfe einer zutatenabhängigen Tabelle von Cups in Gramm umgerechnet. Unbekannte Zutaten bleiben unverändert."
        case .american:
            "Saffron verwendet 1 Cup = 240 ml, 1 EL = 15 ml, 1 TL = 5 ml und bekannte Zutatengewichte für Cups."
        }
    }
}

private struct SyncStatusView: View {
    @EnvironmentObject private var model: AppModel
    @State private var pending = 0
    @State private var status = HouseholdShareStatus(state: .localOnly)
    var body: some View {
        List {
            LabeledContent("Lokale Änderungen", value: "\(pending)")
            Label(status.state == .localOnly ? "Nur auf diesem iPhone" : "Mit iCloud verbunden",
                  systemImage: status.state == .localOnly ? "iphone" : "icloud.fill")
            Text(status.state == .localOnly
                 ? "Die Sammlung ist noch nicht geteilt. Erstelle unter Personen eine Einladung, um die Synchronisierung einzurichten."
                 : "Rezepte, Einkaufsliste, Planung und Fotos werden über die gemeinsame iCloud-Sammlung synchronisiert.")
                .font(.footnote).foregroundStyle(.secondary)
            Button("Jetzt synchronisieren") { Task { await refresh() } }
                .accessibilityIdentifier("sync.refresh")
        }
        .saffronScrollableBackground()
        .navigationTitle("Synchronisierung")
        .task { await refresh() }
    }

    private func refresh() async {
        await model.reload()
        pending = await model.pendingMutationCount()
        status = await model.householdShareStatus()
    }
}

private struct ConflictListView: View {
    @EnvironmentObject private var model: AppModel
    @State private var conflicts: [Recipe] = []
    var body: some View {
        List(conflicts) { recipe in
            NavigationLink(recipe.name, destination: ConflictDetailView(recipe: recipe))
        }
        .overlay {
            if conflicts.isEmpty { ContentUnavailableView("Keine Konflikte", systemImage: "checkmark.circle", description: Text("Alle Rezeptänderungen sind eindeutig.")) }
        }
        .navigationTitle("Konflikte")
        .task { conflicts = await model.conflictingRecipes() }
        .refreshable { conflicts = await model.conflictingRecipes() }
    }
}

private struct ConflictDetailView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let recipe: Recipe
    @State private var revisions: [RecipeRevision] = []
    var body: some View {
        List {
            Section("Aktuelle Version") {
                Text(recipe.name).font(.headline)
                Text(recipe.rawIngredients).lineLimit(5)
            }
            Section("Gespeicherte Versionen") {
                ForEach(revisions.sorted { $0.recordedAt > $1.recordedAt }) { revision in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(revision.recipe.name).font(.headline)
                        Text(revision.recordedAt, format: .dateTime.day().month().year().hour().minute()).font(.caption)
                        Text(revision.recipe.rawIngredients).lineLimit(4).font(.caption)
                        HStack {
                            Button("Wiederherstellen") { Task { await model.restoreRevision(revision, over: recipe); dismiss() } }
                            Button("Als Kopie") { Task { await model.copyRevision(revision) } }
                        }.buttonStyle(.bordered)
                    }.padding(.vertical, 4)
                }
            }
            Button("Aktuelle Version behalten") { Task { await model.acknowledgeConflict(recipe); dismiss() } }
                .buttonStyle(.borderedProminent)
        }
        .navigationTitle("Konflikt prüfen")
        .task { revisions = await model.revisions(for: recipe) }
    }
}

private struct DeletedRecipesView: View {
    @EnvironmentObject private var model: AppModel
    @State private var recipes: [Recipe] = []

    var body: some View {
        List(recipes) { recipe in
            HStack {
                VStack(alignment: .leading) {
                    Text(recipe.name)
                    Text(recipe.updatedAt, format: .dateTime.day().month().year())
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Wiederherstellen") {
                    Task { await model.restore(recipe); await load() }
                }
                .buttonStyle(.bordered)
                .accessibilityLabel("\(recipe.name) wiederherstellen")
            }
        }
        .overlay {
            if recipes.isEmpty {
                ContentUnavailableView("Keine gelöschten Rezepte", systemImage: "trash",
                                       description: Text("Gelöschte Rezepte können hier wiederhergestellt werden."))
            }
        }
        .navigationTitle("Gelöschte Rezepte")
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async { recipes = await model.deletedRecipes() }
}

private struct RecipeHistoryListView: View {
    @EnvironmentObject private var model: AppModel
    @State private var deleted: [Recipe] = []

    private var recipes: [Recipe] {
        (model.recipes + deleted).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        List(recipes) { recipe in
            NavigationLink(destination: RecipeRevisionHistoryView(recipe: recipe)) {
                VStack(alignment: .leading) {
                    Text(recipe.name)
                    if recipe.isDeleted { Text("Gelöscht").font(.caption).foregroundStyle(.secondary) }
                }
            }
            .accessibilityHint("Zeigt frühere Versionen")
        }
        .overlay {
            if recipes.isEmpty { ContentUnavailableView("Kein Verlauf", systemImage: "clock.arrow.circlepath") }
        }
        .navigationTitle("Änderungsverlauf")
        .task { deleted = await model.deletedRecipes() }
    }
}

private struct RecipeRevisionHistoryView: View {
    @EnvironmentObject private var model: AppModel
    let recipe: Recipe
    @State private var revisions: [RecipeRevision] = []

    var body: some View {
        List(revisions.sorted { $0.recordedAt > $1.recordedAt }) { revision in
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(revision.recipe.name).font(.headline)
                    Spacer()
                    if revision.recipe.isDeleted { Label("Gelöscht", systemImage: "trash").font(.caption) }
                }
                Text(revision.recordedAt, format: .dateTime.day().month().year().hour().minute())
                    .font(.subheadline).foregroundStyle(.secondary)
                Text(sourceLabel(revision.source)).font(.caption).foregroundStyle(.secondary)
                if !revision.recipe.rawIngredients.isEmpty {
                    Text(revision.recipe.rawIngredients).lineLimit(3).font(.caption)
                }
            }
            .accessibilityElement(children: .combine)
        }
        .overlay {
            if revisions.isEmpty {
                ContentUnavailableView("Keine Versionen", systemImage: "clock.arrow.circlepath",
                                       description: Text("Der Verlauf beginnt mit der nächsten gespeicherten Änderung."))
            }
        }
        .navigationTitle(recipe.name)
        .navigationBarTitleDisplayMode(.inline)
        .task { revisions = await model.revisions(for: recipe) }
    }

    private func sourceLabel(_ source: String) -> String {
        switch source {
        case "local": return "Auf diesem Gerät gespeichert"
        case "local-delete": return "Auf diesem Gerät gelöscht"
        case "local-restore": return "Auf diesem Gerät wiederhergestellt"
        case "remote": return "Von iCloud übernommen"
        default: return source
        }
    }
}
