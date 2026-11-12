import SwiftUI
import UniformTypeIdentifiers
import RomanescoKit

struct RootView: View {
    @EnvironmentObject private var model: AppModel
    @AppStorage("appearance") private var appearance = "light"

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
                TabView {
                    NavigationStack { RecipeLibraryView() }.tabItem { Label("Rezepte", systemImage: "book.closed") }.accessibilityIdentifier("tab.recipes")
                    NavigationStack { PlanningView() }.tabItem { Label("Wochenplan", systemImage: "calendar") }.accessibilityIdentifier("tab.planning")
                    NavigationStack { ShoppingView() }.tabItem { Label("Einkauf", systemImage: "cart") }.accessibilityIdentifier("tab.shopping")
                    NavigationStack { HouseholdSettingsView() }.tabItem { Label("Einstellungen", systemImage: "gearshape") }.accessibilityIdentifier("tab.settings")
                }
            }
        }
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
            Alert(
                title: Text("Lokale Sammlung ersetzen?"),
                message: Text("Wenn du der geteilten Sammlung beitrittst, werden alle Rezepte, Planungen, Einkaufsartikel und Fotos aus „\(pending.existingCollectionName)“ auf diesem iPhone gelöscht. Dieser Vorgang kann nicht rückgängig gemacht werden."),
                primaryButton: .destructive(Text("Ersetzen & beitreten")) {
                    model.confirmCloudShareReplacement()
                },
                secondaryButton: .cancel(Text("Abbrechen")) {
                    model.cancelCloudShareReplacement()
                }
            )
        }
        .overlay {
            if model.isAcceptingCloudShare {
                ZStack {
                    RomanescoTheme.canvas.opacity(0.94).ignoresSafeArea()
                    VStack(spacing: 14) {
                        ProgressView()
                        Text("Gemeinsame Sammlung wird geladen …")
                            .foregroundStyle(RomanescoTheme.primaryInk)
                    }
                    .padding(24)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("cloudShare.accepting")
            }
        }
        .tint(RomanescoTheme.accent)
        .background(RomanescoTheme.canvas.ignoresSafeArea())
        .preferredColorScheme(preferredAppearance)
    }
}

struct WelcomeView: View {
    @EnvironmentObject private var model: AppModel
    @State private var name = String(localized: "Unsere Küche")
    @State private var showBackupImporter = false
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
                    TextField("Name der Sammlung", text: $name).textFieldStyle(.roundedBorder)
                        .textContentType(.organizationName).accessibilityIdentifier("welcome.householdName")
                    Button { Task { await model.createHousehold(name: name) } } label: {
                        Label("Neue Sammlung erstellen", systemImage: "books.vertical.fill").frame(maxWidth: .infinity)
                    }.buttonStyle(.borderedProminent).tint(RomanescoTheme.accent)
                        .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityIdentifier("welcome.createHousehold")
                    Button { showJoinInformation = true } label: {
                        Label("Einladung annehmen", systemImage: "person.badge.plus").frame(maxWidth: .infinity)
                    }.buttonStyle(.bordered).accessibilityIdentifier("welcome.joinHousehold")
                    Button { showBackupImporter = true } label: {
                        Label("Sicherung wiederherstellen", systemImage: "square.and.arrow.down").frame(maxWidth: .infinity)
                    }.buttonStyle(.bordered).accessibilityIdentifier("welcome.restoreBackup")
                }
                Text("Ihr könnt zunächst lokal beginnen und die Sammlung später über iCloud teilen.")
                    .font(.footnote).foregroundStyle(RomanescoTheme.secondaryInk).multilineTextAlignment(.center)
            }.padding(28).frame(maxWidth: 520)
        }
        .background(RomanescoTheme.canvas)
        .fileImporter(isPresented: $showBackupImporter, allowedContentTypes: [.romanescoHousehold, .json]) { result in
            guard case .success(let url) = result else { return }
            Task {
                _ = await model.restorePortableData(from: url)
            }
        }
        .alert("So nimmst du eine Einladung an", isPresented: $showJoinInformation) {
            Button("Verstanden", role: .cancel) {}
        } message: {
            Text("Installiere Romanesco und stelle sicher, dass du auf diesem iPhone bei iCloud angemeldet bist. Öffne danach die Einladung aus Nachrichten oder Mail und tippe auf „Annehmen“. Du musst keine eigene Sammlung erstellen.")
        }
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


