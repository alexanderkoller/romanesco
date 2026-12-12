import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif
import UniformTypeIdentifiers
import RomanescoKit

extension UTType {
    static let romanescoHousehold = UTType(exportedAs: "de.akoller.romanesco.household", conformingTo: .json)
    static let paprikaRecipes = UTType(importedAs: "de.akoller.romanesco.paprika-recipes", conformingTo: .zip)
}

struct HouseholdExportDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.romanescoHousehold, .json] }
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

#if os(macOS)
struct MacSettingsView: View {
    @EnvironmentObject private var model: AppModel

    private enum Destination: String, CaseIterable, Identifiable {
        case sharing
        case appearance
        case diagnostics
        case conversions
        case data

        var id: Self { self }

        var title: LocalizedStringKey {
            switch self {
            case .sharing: "Teilen & Synchronisieren"
            case .appearance: "Maße & Darstellung"
            case .conversions: "Cup-Umrechnungen"
            case .diagnostics: "KI-Integration"
            case .data: "Daten & Organisation"
            }
        }

        var systemImage: String {
            switch self {
            case .sharing: "icloud"
            case .appearance: "ruler"
            case .conversions: "scalemass"
            case .diagnostics: "sparkles"
            case .data: "externaldrive"
            }
        }
    }

    @State private var selection: Destination = .sharing

    var body: some View {
        HStack(spacing: 0) {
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

                List(Destination.allCases, selection: $selection) { destination in
                    HStack(spacing: 10) {
                        Image(systemName: destination.systemImage)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(
                                selection == destination
                                    ? RomanescoTheme.accent
                                    : RomanescoTheme.secondaryInk
                            )
                            .frame(width: 28, height: 28)
                            .background(
                                selection == destination ? RomanescoTheme.wash : Color.clear,
                                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                            )
                        Text(destination.title)
                            .foregroundStyle(RomanescoTheme.primaryInk)
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                    .padding(.vertical, 3)
                    .tag(destination)
                    .accessibilityIdentifier(
                        destination == .sharing
                            ? "household.sharingAndSync"
                            : destination == .conversions
                                ? "settings.reviewedConversions"
                                : "settings.sidebar.\(destination.rawValue)"
                    )
                }
                .listStyle(.sidebar)
                .scrollContentBackground(.hidden)
            }
            .background(RomanescoTheme.surface)
            .frame(width: 270)

            Divider()
                .overlay(RomanescoTheme.divider)

            NavigationStack {
                switch selection {
                case .sharing:
                    SharingAndSyncView()
                case .appearance:
                    HouseholdPreferencesView()
                case .conversions:
                    CupWeightDecisionListView()
                case .diagnostics:
                    AIIntegrationSettingsView()
                case .data:
                    HouseholdSettingsView()
                }
            }
            .id(selection)
            .toolbar(removing: .title)
            .background(RomanescoTheme.canvas)
            .frame(minWidth: 623, maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 860, idealWidth: 920, minHeight: 560, idealHeight: 680)
    }
}
#endif

#if os(macOS)
private enum MacDataManagementDestination: String, Identifiable {
    case categories
    case deletedRecipes
    case history
    case conflicts

    var id: String { rawValue }
}
#endif

struct HouseholdSettingsView: View {
    @EnvironmentObject private var model: AppModel
    @State private var exportDocument = HouseholdExportDocument()
    @State private var showExporter = false
    @State private var showImporter = false
    @State private var showPaprikaImporter = false
    @State private var pendingImport: Data?
    @State private var confirmImport = false
    @State private var statusMessage: String?
    @State private var pendingRecoveryArchive: HouseholdRecoveryArchiveSummary?
#if os(macOS)
    @State private var macManagementDestination: MacDataManagementDestination?
#endif

    var body: some View {
        Group {
#if os(macOS)
            Form { settingsSections }
#else
            List { settingsSections }
#endif
        }
        .romanescoScrollableBackground()
#if os(macOS)
        .romanescoGroupedFormPresentation()
        .romanescoSettingsPageTitle("Daten & Organisation")
#else
        .romanescoPrimaryListPresentation()
        .navigationTitle("Einstellungen")
#endif
        .romanescoInlineNavigationTitle()
        .alert("Vorherige Sammlung wiederherstellen?", isPresented: Binding(
            get: { pendingRecoveryArchive != nil },
            set: { if !$0 { pendingRecoveryArchive = nil } }
        )) {
            Button("Abbrechen", role: .cancel) { pendingRecoveryArchive = nil }
            Button("Sichern & wiederherstellen", role: .destructive) {
                guard let archive = pendingRecoveryArchive else { return }
                pendingRecoveryArchive = nil
                Task { _ = await model.restoreRecoveryArchive(archive) }
            }
        } message: {
            Text("Romanesco sichert zuerst die aktuelle Sammlung und stellt danach „\(pendingRecoveryArchive?.householdName ?? "")“ wieder her. iCloud-Daten werden nicht gelöscht.")
        }
        .fileExporter(isPresented: $showExporter, document: exportDocument,
                      contentType: .romanescoHousehold, defaultFilename: exportFilename) { result in
            if case .failure(let error) = result { model.report(error) }
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.romanescoHousehold, .json]) { result in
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
                        statusMessage = String(localized: "Die Sicherung wurde importiert.")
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
#if os(macOS)
        .sheet(item: $macManagementDestination) { destination in
            if destination == .categories {
                CategoryListView()
            } else {
                NavigationStack {
                    Group {
                        switch destination {
                        case .categories:
                            EmptyView()
                        case .deletedRecipes:
                            DeletedRecipesView()
                        case .history:
                            RecipeHistoryListView()
                        case .conflicts:
                            ConflictListView()
                        }
                    }
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Fertig") { macManagementDestination = nil }
                        }
                    }
                }
                .frame(minWidth: 680, minHeight: 540)
            }
        }
#endif
    }

    @ViewBuilder private var settingsSections: some View {
#if !os(macOS)
        Section {
            VStack(alignment: .leading, spacing: 8) {
                Text(model.household?.name ?? String(localized: "Meine Sammlung")).font(.title2.bold())
                Label("Auf diesem Gerät sicher gespeichert", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(RomanescoTheme.success)
            }.padding(.vertical, 4)
            NavigationLink(destination: SharingAndSyncView()) {
                Label("Teilen & Synchronisieren", systemImage: "person.2")
            }
            .accessibilityIdentifier("household.sharingAndSync")
            NavigationLink(destination: HouseholdPreferencesView()) {
                Label("Darstellung & Verhalten", systemImage: "slider.horizontal.3")
            }
            .accessibilityIdentifier("household.settings")
        } header: {
            Text("Gemeinsame Sammlung")
        }
#endif

        Section {
            Button { showPaprikaImporter = true } label: {
                Label("Paprika-Export importieren", systemImage: "square.and.arrow.down.on.square")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Importiert eine Paprika-Rezeptsammlung aus einer paprikarecipes-Datei")
            .accessibilityIdentifier("household.importPaprika")

            Button {
                Task {
                    guard let data = await model.portableExportData() else { return }
                    exportDocument = HouseholdExportDocument(data: data)
                    showExporter = true
                }
            } label: {
                Label("Romanesco-Sicherung exportieren", systemImage: "square.and.arrow.up")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Erstellt eine portable JSON-Sicherungsdatei")
            .accessibilityIdentifier("household.export")

            Button { showImporter = true } label: {
                Label("Romanesco-Sicherung importieren", systemImage: "square.and.arrow.down")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Wählt eine Sicherungsdatei; vor dem Import wird nachgefragt")
            .accessibilityIdentifier("household.import")

            ForEach(model.recoveryArchives) { archive in
                Button {
                    pendingRecoveryArchive = archive
                } label: {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Vorherige Sammlung wiederherstellen")
                            Text("\(archive.householdName) · \(archive.createdAt.formatted(date: .abbreviated, time: .shortened))")
                                .font(.caption)
                                .foregroundStyle(RomanescoTheme.secondaryInk)
                        }
                    } icon: {
                        Image(systemName: "arrow.counterclockwise.circle")
                    }
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("household.recovery.\(archive.id.uuidString)")
            }
        } header: {
            Text("Daten")
        } footer: {
            Text("Der Paprika-Import ist für die einmalige Übernahme gedacht. Romanesco-Sicherungen enthalten die vollständige Sammlung einschließlich Planung und Einkaufsliste.")
        }

#if !os(macOS)
        Section("Auf diesem Gerät") {
            NavigationLink(destination: AIIntegrationSettingsView()) {
                Label("KI-Integration", systemImage: "sparkles")
            }
            .accessibilityIdentifier("settings.appleIntelligenceDiagnostics")
        }
#endif

#if os(macOS)
        Section("Organisation") {
            Button { macManagementDestination = .categories } label: {
                managementRow("Kategorien", systemImage: "tag", value: "\(model.categories.count)")
            }
            .accessibilityIdentifier("settings.manageCategories")
            Button { macManagementDestination = .deletedRecipes } label: {
                managementRow("Gelöschte Rezepte", systemImage: "trash")
            }
            .accessibilityHint("Öffnet den Papierkorb und stellt Rezepte wieder her")
            Button { macManagementDestination = .history } label: {
                managementRow("Änderungsverlauf", systemImage: "clock.arrow.circlepath")
            }
            .accessibilityHint("Zeigt gespeicherte Versionen der Rezepte")
            Button { macManagementDestination = .conflicts } label: {
                managementRow("Konflikte", systemImage: "exclamationmark.triangle")
            }
            .accessibilityHint("Zeigt konkurrierende Rezeptversionen")
        }
        .buttonStyle(.plain)
#else
        Section("Erweitert") {
            LabeledContent("Kategorien", value: "\(model.categories.count)")
            NavigationLink("Gelöschte Rezepte", destination: DeletedRecipesView())
                .accessibilityHint("Öffnet den Papierkorb und stellt Rezepte wieder her")
            NavigationLink("Änderungsverlauf", destination: RecipeHistoryListView())
                .accessibilityHint("Zeigt gespeicherte Versionen der Rezepte")
            NavigationLink("Konflikte", destination: ConflictListView())
                .accessibilityHint("Zeigt konkurrierende Rezeptversionen")
        }
#endif
    }

#if os(macOS)
    private func managementRow(
        _ title: LocalizedStringKey,
        systemImage: String,
        value: String? = nil
    ) -> some View {
        HStack(spacing: 10) {
            Label(title, systemImage: systemImage)
            Spacer()
            if let value {
                Text(value).foregroundStyle(RomanescoTheme.secondaryInk)
            }
            Image(systemName: "chevron.right")
                .font(.caption)
                .foregroundStyle(RomanescoTheme.secondaryInk)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
#endif

    private var exportFilename: String {
        let base = (model.household?.name ?? "Romanesco").replacingOccurrences(of: "/", with: "-")
        return "\(base)-\(RomanescoLocalization.text("backup.filenameSuffix", table: "Generated"))"
    }

    private func prepareImport(from url: URL) async {
        if let data = await model.preparePortableImport(from: url) {
            pendingImport = data
            confirmImport = true
        }
    }

    private func importPaprika(from url: URL) async {
        if let report = await model.importFile(from: url) {
            let result = report.result
            var message = RomanescoLocalization.format(
                "household.import.summary",
                table: "Generated",
                result.created,
                result.updated,
                result.skipped
            )
            if report.warningCount == 1 {
                message += " " + RomanescoLocalization.text("household.import.warning.one", table: "Generated")
            } else if report.warningCount > 1 {
                message += " " + RomanescoLocalization.format(
                    "household.import.warning.many",
                    table: "Generated",
                    report.warningCount
                )
            }
            statusMessage = message
        }
    }
}

private struct SharingAndSyncView: View {
    @EnvironmentObject private var model: AppModel
    @State private var pending = 0
    @State private var isCreatingInvitation = false
    @State private var invitationFeedback: InvitationFeedback?
    @State private var isSynchronizing = false
    @State private var confirmSyncUpgrade = false
    @State private var syncFeedback: SyncFeedback?
    @State private var editingParticipant: HouseholdCloudParticipant?

    private var status: HouseholdShareStatus { model.cloudStatus }

    var body: some View {
        Form {
            Section {
                Text("Mit iCloud bleibt diese Sammlung auf deinen Geräten aktuell. Das Teilen ist optional und ermöglicht einer weiteren Person, dieselbe Sammlung zu verwenden.")
                    .foregroundStyle(RomanescoTheme.secondaryInk)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Section {
                Label(connectionStatusText, systemImage: connectionStatusIcon)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("sync.connectionStatus")
                LabeledContent("Zuletzt synchronisiert") {
                    Text(lastSuccessfulSyncText)
                }
                .accessibilityIdentifier("sync.lastSuccessful")
                if model.supportsPendingMutationCount {
                    LabeledContent("Lokale Änderungen", value: "\(pending)")
                }
                Button {
                    synchronize()
                } label: {
                    HStack {
                        Label(syncActionTitle, systemImage: "arrow.triangle.2.circlepath")
                        Spacer()
                        if isSynchronizing {
                            ProgressView()
                        } else if syncFeedback == .completed {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(RomanescoTheme.success)
                                .accessibilityHidden(true)
                                .accessibilityIdentifier("sync.successIndicator")
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(isSynchronizing)
                .accessibilityValue(syncFeedback == .completed ? String(localized: "Synchronisierung abgeschlossen.") : "")
                .accessibilityIdentifier("sync.refresh")
                if let syncFeedback, syncFeedback != .completed {
                    Label(syncFeedback.message, systemImage: syncFeedback.systemImage)
                        .font(.footnote)
                        .foregroundStyle(syncFeedback.color)
                        .accessibilityIdentifier("sync.feedback")
                }
            } header: {
                Text("iCloud")
            } footer: {
                Text(syncFooterText)
            }
            if model.canUpgradeLegacyCloud {
                Section {
                    Button("Sammlung auf Ensembles umstellen") { confirmSyncUpgrade = true }
                        .accessibilityIdentifier("sync.upgrade")
                }
            }
            Section("Personen") {
                if model.cloudParticipants.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Label("Du", systemImage: "person.crop.circle.fill")
                        Text("Dieses Gerät").font(.caption).foregroundStyle(.secondary)
                    }
                } else {
                    ForEach(model.cloudParticipants) { participant in
                        if participant.isCurrentUser {
                            participantRow(participant, showsEditIndicator: false)
                                .accessibilityElement(children: .combine)
                                .accessibilityIdentifier("household.participant.\(participant.cloudIdentity)")
                        } else {
                            Button {
                                editingParticipant = participant
                            } label: {
                                participantRow(participant, showsEditIndicator: true)
                            }
                            .buttonStyle(.plain)
                            .accessibilityHint("Bearbeitet den angezeigten Namen")
                            .accessibilityIdentifier("household.participant.\(participant.cloudIdentity)")
                        }
                    }
                }
                if status.state != .participant {
                    Button {
                        createAndPresentInvitation()
                    } label: {
                        HStack {
                            Label(
                                isCreatingInvitation
                                    ? String(localized: "Einladung wird erstellt …")
                                    : status.state == .ownerShared
                                        ? String(localized: "Weitere Person einladen")
                                        : String(localized: "Familie einladen"),
                                systemImage: "person.badge.plus"
                            )
                            Spacer()
                            if isCreatingInvitation {
                                ProgressView()
                            } else if invitationFeedback == .ready {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(RomanescoTheme.success)
                                    .accessibilityHidden(true)
                                    .accessibilityIdentifier("household.invitationSuccessIndicator")
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(isCreatingInvitation)
                    .accessibilityValue(invitationFeedback == .ready ? String(localized: "Einladung ist bereit.") : "")
                    .accessibilityIdentifier("household.invite")
                }
                if let invitationFeedback, invitationFeedback != .ready {
                    Label(invitationFeedback.message, systemImage: invitationFeedback.systemImage)
                        .font(.footnote)
                        .foregroundStyle(invitationFeedback.color)
                        .accessibilityIdentifier("household.invitationFeedback")
                }
                Text(statusText).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .romanescoScrollableBackground()
        .romanescoGroupedFormPresentation()
        .refreshable { await refreshStatus(reloadLocal: false) }
        .romanescoSettingsPageTitle("Teilen & Synchronisieren")
        .task { await refreshStatus(reloadLocal: true) }
        .alert("Synchronisierung umstellen?", isPresented: $confirmSyncUpgrade) {
            Button("Abbrechen", role: .cancel) {}
            Button("Sammlung umstellen") { Task { await model.upgradeLegacyCloudCollection() } }
        } message: {
            Text("Aktualisiere Romanesco auf allen Geräten. Synchronisiere jedes Gerät und beende Romanesco dort, bevor du hier fortfährst. Romanesco sichert die Sammlung und kopiert sie in die neue Synchronisierung. Lade andere Personen anschließend erneut ein. Änderungen in der bisherigen Sammlung werden nach der Umstellung nicht mehr übernommen.")
        }
        .onChange(of: model.cloudStatus) { _, newStatus in
            if newStatus.state != .localOnly, syncFeedback == .setupFailed {
                syncFeedback = nil
            }
        }
        .onChange(of: model.lastSuccessfulCloudSyncAt) { _, date in
            guard date != nil else { return }
            syncFeedback = nil
            Task { await refreshStatus(reloadLocal: false) }
        }
        .sheet(item: $editingParticipant) { participant in
            HouseholdMemberNameEditor(
                participant: participant,
                initialName: editableName(for: participant),
                onRemove: status.state != .participant
                    && participant.state == .pending && participant.role != .owner
                    ? { await model.revokePendingHouseholdInvitation(for: participant) }
                    : nil
            ) { name in
                await model.saveHouseholdMemberName(for: participant, name: name)
            }
        }
    }

    private func presentInvitation() async {
        let testInvitationURL = model.uiTestCloudInvitationURL
        let preparation = testInvitationURL == nil
            ? await model.householdShareControllerPreparation()
            : nil
        guard preparation != nil || testInvitationURL != nil else {
            invitationFeedback = .failed
            return
        }
        CloudInvitationActivityPresenter.present(
            preparation: preparation,
            testInvitationURL: testInvitationURL,
            message: "Install Romanesco, then open this invitation and accept it. You can accept it at any time from this message.",
            onFailure: { invitationFeedback = .failed },
            onChange: {
                invitationFeedback = .ready
                Task { await refreshStatus(reloadLocal: false) }
            }
        )
    }

    private func createAndPresentInvitation() {
        guard !isCreatingInvitation else { return }
        invitationFeedback = nil
        syncFeedback = nil
        isCreatingInvitation = true
        Task {
            let invitationURL = await model.createHouseholdShare()
            _ = await model.householdShareStatus()
            isCreatingInvitation = false
            guard invitationURL != nil else {
                invitationFeedback = .failed
                romanescoAccessibilityAnnouncement(invitationFeedback?.message)
                return
            }
            await model.refreshHouseholdParticipants()
            await presentInvitation()
            romanescoAccessibilityAnnouncement(invitationFeedback?.message)
        }
    }

    private var statusText: String {
        switch status.state {
        case .localOnly: String(localized: "Diese Sammlung wird nur auf diesem Gerät gespeichert.")
        case .ownerPrivate: String(localized: "Diese Sammlung wird privat über deine iCloud-Geräte synchronisiert.")
        case .ownerShared: String(localized: "Diese Sammlung wird über iCloud geteilt.")
        case .participant: String(localized: "Du verwendest eine über iCloud geteilte Sammlung.")
        }
    }

    private var connectionStatusText: String {
        switch status.state {
        case .localOnly: String(localized: "Nur auf diesem Gerät")
        case .ownerPrivate: String(localized: "Privat mit iCloud synchronisiert")
        case .ownerShared: String(localized: "Mit Familie geteilt")
        case .participant: String(localized: "Geteilte Sammlung")
        }
    }

    private var connectionStatusIcon: String {
        switch status.state {
        case .localOnly: "iphone"
        case .ownerPrivate: "icloud.fill"
        case .ownerShared, .participant: "person.2.fill"
        }
    }

    private var syncFooterText: String {
        switch status.state {
        case .localOnly:
            String(localized: "Aktiviere iCloud, um die Sammlung privat auf deinen Geräten zu synchronisieren.")
        case .ownerPrivate:
            String(localized: "Rezepte, Einkaufsliste, Planung und Fotos werden privat über deine iCloud-Geräte synchronisiert.")
        case .ownerShared, .participant:
            String(localized: "Rezepte, Einkaufsliste, Planung und Fotos werden über die gemeinsame iCloud-Sammlung synchronisiert.")
        }
    }

    private var syncActionTitle: String {
        if isSynchronizing {
            return status.state == .localOnly
                ? String(localized: "iCloud wird aktiviert …")
                : String(localized: "Synchronisierung läuft …")
        }
        return status.state == .localOnly
            ? String(localized: "iCloud-Synchronisierung aktivieren")
            : String(localized: "Jetzt synchronisieren")
    }

    private var lastSuccessfulSyncText: String {
        guard let date = model.lastSuccessfulCloudSyncAt else {
            return String(localized: "Noch nie")
        }
        return date.formatted(date: .abbreviated, time: .shortened)
    }

    private func synchronize() {
        guard !isSynchronizing else { return }
        syncFeedback = nil
        invitationFeedback = nil
        isSynchronizing = true
        Task {
            let wasLocalOnly = status.state == .localOnly
            let activation = wasLocalOnly ? await model.enablePrivateCloudSync() : nil
            let succeeded = wasLocalOnly ? activation == .enabled : await model.synchronizeNow()
            await refreshStatus(reloadLocal: false)
            if activation == .confirmationRequired {
                syncFeedback = nil
            } else {
                syncFeedback = succeeded ? .completed : (wasLocalOnly ? .setupFailed : .failed)
            }
            isSynchronizing = false
            romanescoAccessibilityAnnouncement(syncFeedback?.message)
        }
    }

    private func refreshStatus(reloadLocal: Bool) async {
        if reloadLocal { await model.reload() }
        if model.supportsPendingMutationCount { pending = await model.pendingMutationCount() }
        _ = await model.householdShareStatus()
        await model.refreshHouseholdParticipants()
    }

    private func displayName(for participant: HouseholdCloudParticipant) -> String {
        model.householdMembers.first(where: { $0.cloudIdentity == participant.cloudIdentity })?.name
            ?? participant.suggestedName
            ?? (participant.isCurrentUser
                ? String(localized: "Du")
                : String(localized: "Person"))
    }

    private func editableName(for participant: HouseholdCloudParticipant) -> String {
        model.householdMembers.first(where: { $0.cloudIdentity == participant.cloudIdentity })?.name
            ?? participant.suggestedName
            ?? ""
    }

    private func participantRow(
        _ participant: HouseholdCloudParticipant,
        showsEditIndicator: Bool
    ) -> some View {
        HStack(spacing: 12) {
            Image(systemName: participant.isCurrentUser
                  ? "person.crop.circle.fill" : "person.crop.circle")
                .font(.title3)
            VStack(alignment: .leading, spacing: 2) {
                Text(displayName(for: participant))
                    .foregroundStyle(RomanescoTheme.primaryInk)
                Text(participantDescription(participant))
                    .font(.caption)
                    .foregroundStyle(RomanescoTheme.secondaryInk)
            }
            Spacer()
            if showsEditIndicator {
                Image(systemName: "pencil")
                    .foregroundStyle(RomanescoTheme.secondaryInk)
                    .accessibilityHidden(true)
            }
        }
        // The row is a plain-style button: without this only the text and icons take taps,
        // and a tap on the empty middle of the row does nothing.
        .contentShape(Rectangle())
    }

    private func participantDescription(_ participant: HouseholdCloudParticipant) -> String {
        if participant.isCurrentUser { return String(localized: "Dieses Gerät") }
        if participant.state == .pending { return String(localized: "Einladung ausstehend") }
        if participant.role == .owner { return String(localized: "Eigentümer:in") }
        return String(localized: "Mitglied")
    }

    private enum InvitationFeedback {
        case ready
        case failed

        var message: String {
            switch self {
            case .ready: String(localized: "Einladung ist bereit.")
            case .failed: String(localized: "Einladung konnte nicht erstellt werden.")
            }
        }

        var systemImage: String { self == .ready ? "checkmark.circle.fill" : "exclamationmark.triangle.fill" }
        var color: Color { self == .ready ? RomanescoTheme.success : RomanescoTheme.destructive }
    }

    private enum SyncFeedback {
        case completed
        case setupFailed
        case failed

        var message: String {
            switch self {
            case .completed: String(localized: "Synchronisierung abgeschlossen.")
            case .setupFailed: String(localized: "iCloud-Synchronisierung konnte nicht abgeschlossen werden. Deine lokalen Daten wurden nicht gelöscht.")
            case .failed: String(localized: "Synchronisierung fehlgeschlagen.")
            }
        }

        var systemImage: String {
            switch self {
            case .completed: "checkmark.circle.fill"
            case .setupFailed: "exclamationmark.triangle.fill"
            case .failed: "exclamationmark.triangle.fill"
            }
        }

        var color: Color {
            switch self {
            case .completed: RomanescoTheme.success
            case .setupFailed: RomanescoTheme.destructive
            case .failed: RomanescoTheme.destructive
            }
        }
    }
}

@MainActor
private enum CloudInvitationActivityPresenter {
    static func present(
        preparation: CloudKitShareControllerPreparation?,
        testInvitationURL: URL?,
        message: String,
        onFailure: @escaping () -> Void,
        onChange: @escaping () -> Void
    ) {
        let itemProvider: NSItemProvider
        if let preparation {
            itemProvider = NSItemProvider(object: message as NSString)
            itemProvider.registerCKShare(
                preparation.share,
                container: preparation.container,
                allowedSharingOptions: .standard
            )
        } else if let testInvitationURL {
            // UI tests run without CloudKit entitlements. Keep their share-sheet
            // probe to one item provider so it cannot mask the production bug
            // caused by passing text and collaboration as separate items.
            itemProvider = NSItemProvider(object: testInvitationURL as NSURL)
        } else {
            onFailure()
            return
        }
#if canImport(UIKit)
        let configuration = UIActivityItemsConfiguration(itemProviders: [itemProvider])
        configuration.metadataProvider = { key in
            switch key {
            case .title:
                return "Romanesco invitation"
            case .messageBody:
                return message
            default:
                return nil
            }
        }
        if preparation != nil {
            configuration.perItemMetadataProvider = { _, key in
                guard key == .collaborationModeRestrictions else { return nil }
                return [UIActivityViewController.CollaborationModeRestriction(disabledMode: .sendCopy)]
            }
        }
        let controller = UIActivityViewController(activityItemsConfiguration: configuration)
        controller.completionWithItemsHandler = { _, completed, _, error in
            Task { @MainActor in
                if error != nil {
                    onFailure()
                } else if completed {
                    onChange()
                }
            }
        }

        guard let presenter = frontmostViewController() else {
            onFailure()
            return
        }
        if let popover = controller.popoverPresentationController {
            popover.sourceView = presenter.view
            popover.sourceRect = CGRect(
                x: presenter.view.bounds.midX,
                y: presenter.view.bounds.midY,
                width: 1,
                height: 1
            )
        }
        presenter.present(controller, animated: true)
#else
        guard let view = NSApp.keyWindow?.contentView else {
            onFailure()
            return
        }
        let picker = NSSharingServicePicker(items: [itemProvider])
        picker.show(relativeTo: view.bounds, of: view, preferredEdge: .minY)
        onChange()
#endif
    }

#if canImport(UIKit)
    private static func frontmostViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let root = scenes
            .flatMap(\.windows)
            .first(where: { $0.isKeyWindow })?
            .rootViewController
        return frontmostViewController(from: root)
    }

    private static func frontmostViewController(from controller: UIViewController?) -> UIViewController? {
        if let presented = controller?.presentedViewController {
            return frontmostViewController(from: presented)
        }
        if let navigation = controller as? UINavigationController {
            return frontmostViewController(from: navigation.visibleViewController)
        }
        if let tabs = controller as? UITabBarController {
            return frontmostViewController(from: tabs.selectedViewController)
        }
        return controller
    }
#endif
}

private struct HouseholdMemberNameEditor: View {
    let participant: HouseholdCloudParticipant
    let onRemove: (() async -> Bool)?
    let onSave: (String) async -> Bool
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var isSaving = false
    @State private var isRemoving = false
    @State private var confirmsRemoval = false

    init(participant: HouseholdCloudParticipant, initialName: String,
         onRemove: (() async -> Bool)? = nil,
         onSave: @escaping (String) async -> Bool) {
        self.participant = participant
        self.onRemove = onRemove
        self.onSave = onSave
        _name = State(initialValue: initialName)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $name)
                        .textContentType(.name)
                        .accessibilityIdentifier("household.memberName")
                    if let suggestedName = participant.suggestedName, suggestedName != name {
                        Button {
                            name = suggestedName
                        } label: {
                            LabeledContent("Von iCloud übernehmen", value: suggestedName)
                        }
                    }
                } footer: {
                    if participant.isCurrentUser {
                        Text("Dieser Name wird den anderen Personen im Haushalt angezeigt und über iCloud synchronisiert.")
                    }
                }
                if onRemove != nil {
                    Button("Einladung zurückziehen", role: .destructive) {
                        confirmsRemoval = true
                    }
                    .disabled(isRemoving)
                    .accessibilityIdentifier("household.revokeInvitation")
                }
            }
            .navigationTitle(participant.isCurrentUser
                ? String(localized: "Dein Name")
                : String(localized: "Person benennen"))
            .romanescoInlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Sichern") {
                        isSaving = true
                        Task {
                            if await onSave(name) { dismiss() }
                            isSaving = false
                        }
                    }
                    .disabled(isSaving || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .alert("Einladung zurückziehen?", isPresented: $confirmsRemoval) {
                Button("Abbrechen", role: .cancel) {}
                Button("Zurückziehen", role: .destructive) {
                    guard let onRemove else { return }
                    isRemoving = true
                    Task {
                        if await onRemove() { dismiss() }
                        isRemoving = false
                    }
                }
            } message: {
                Text("Diese ausstehende Einladung wird ungültig.")
            }
        }
    }
}

private struct HouseholdPreferencesView: View {
    @AppStorage("appearance") private var appearance = "system"
    @AppStorage("cooking.keepAwake") private var keepAwake = true
    @AppStorage("measurements.defaultSystem") private var measurementSystem = MeasurementSystem.metric
    @AppStorage(MeasurementPreferenceDefaults.cupDisplayKey) private var cupDisplay = CupDisplayConvention.convertToMetric
    @AppStorage(MealPlanningPreferenceKeys.weekStart)
    private var mealPlanningWeekStart = MealPlanningWeekStart.defaultValue.rawValue
    var body: some View {
        Form {
            Section {
                Picker(RomanescoLocalization.text("settings.measurementSystem.title", table: "Generated"), selection: $measurementSystem) {
                    Text(RomanescoLocalization.text("settings.measurementSystem.metric", table: "Generated"))
                        .tag(MeasurementSystem.metric)
                    Text(RomanescoLocalization.text("settings.measurementSystem.american", table: "Generated"))
                        .tag(MeasurementSystem.american)
                }
                .pickerStyle(.menu)
                .accessibilityIdentifier("settings.measurementSystem")
                Picker(RomanescoLocalization.text("settings.cupDisplay.title", table: "Generated"), selection: $cupDisplay) {
                    Text(RomanescoLocalization.text("settings.cupDisplay.keep", table: "Generated"))
                        .tag(CupDisplayConvention.keepCups)
                    Text(RomanescoLocalization.text("settings.cupDisplay.convert", table: "Generated"))
                        .tag(CupDisplayConvention.convertToMetric)
                }
                .pickerStyle(.menu)
                .accessibilityIdentifier("settings.cupDisplay")
            } header: {
                Text("Maße")
            } footer: {
                Text(RomanescoLocalization.text("settings.measurements.help", table: "Generated"))
            }
#if !os(macOS)
            Section {
                NavigationLink("Geprüfte Cup-Umrechnungen") {
                    CupWeightDecisionListView()
                }
                .accessibilityIdentifier("settings.reviewedConversions")
            }
#endif
            Section {
                Picker("Wochenbeginn", selection: $mealPlanningWeekStart) {
                    ForEach(MealPlanningWeekStart.localizedPickerOrder, id: \.rawValue) { weekday in
                        Text(weekday.localizedDisplayName).tag(weekday.rawValue)
                    }
                }
                .pickerStyle(.menu)
                .accessibilityIdentifier("settings.mealPlanningWeekStart")
            } header: {
                Text("Wochenplan")
            } footer: {
                Text("Legt den ersten Tag der Woche im Wochenplan fest. Diese Einstellung gilt nur auf diesem Gerät.")
            }
            Section {
                Picker("Darstellung", selection: $appearance) {
                    Text("System (Standard)").tag("system"); Text("Hell").tag("light"); Text("Dunkel").tag("dark")
                }
                .accessibilityIdentifier("settings.appearance")
#if !os(macOS)
                Toggle("Bildschirm beim Kochen eingeschaltet lassen", isOn: $keepAwake)
#endif
            }
        }
        .romanescoScrollableBackground()
        .romanescoGroupedFormPresentation()
        .romanescoSettingsPageTitle("Maße & Darstellung")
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
                .accessibilityLabel(RomanescoLocalization.format(
                    "household.recipe.restore",
                    table: "Generated",
                    recipe.name
                ))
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
        .romanescoInlineNavigationTitle()
        .task { revisions = await model.revisions(for: recipe) }
    }

    private func sourceLabel(_ source: String) -> String {
        switch source {
        case "local": return RomanescoLocalization.text("history.source.local", table: "Generated")
        case "local-delete": return RomanescoLocalization.text("history.source.localDelete", table: "Generated")
        case "local-restore": return RomanescoLocalization.text("history.source.localRestore", table: "Generated")
        case "remote": return RomanescoLocalization.text("history.source.remote", table: "Generated")
        default: return source
        }
    }
}
