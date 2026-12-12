import CloudKit
import CoreData
import SwiftUI
import UIKit

@main
final class ProbeApp: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let config = UISceneConfiguration(name: nil, sessionRole: session.role)
        config.delegateClass = ProbeScene.self
        return config
    }
}

@MainActor
final class ProbeScene: UIResponder, UIWindowSceneDelegate, UICloudSharingControllerDelegate {
    var window: UIWindow?
    var probe: ProbeState?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: scene)
        self.window = window
        do {
            let cloud = !ProcessInfo.processInfo.arguments.contains("--local")
            var directory = URL.applicationSupportDirectory.appendingPathComponent(cloud ? "CloudProbe" : "LocalProbe")
            if !cloud, let uuid = UUID(uuidString: ProcessInfo.processInfo.environment["PROBE_STORE_ID"] ?? "") {
                directory.appendPathComponent(uuid.uuidString)
            }
            let store = try ProbeStore(directory: directory, cloud: cloud)
            let state = ProbeState(store: store, cloud: cloud)
            probe = state
            window.rootViewController = UIHostingController(rootView: ProbeView(state: state, share: { [weak self] in self?.share($0) }))
        } catch {
            window.rootViewController = UIHostingController(rootView: Text(error.localizedDescription))
        }
        window.makeKeyAndVisible()
        if let metadata = options.cloudKitShareMetadata { confirm(metadata) }
    }

    func windowScene(_ windowScene: UIWindowScene, userDidAcceptCloudKitShareWith metadata: CKShare.Metadata) {
        confirm(metadata)
    }

    func confirm(_ metadata: CKShare.Metadata) {
        guard metadata.containerIdentifier == ProbeStore.containerID, let probe, probe.cloud else { return }
        let alert = UIAlertController(title: "Join test collection?", message: "Your private test recipes stay in the owner store.", preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Join", style: .default) { _ in
            probe.store.stack.acceptShareInvitations(from: [metadata], into: probe.store.participant) { _, error in
                Task { @MainActor in
                    probe.message = error?.localizedDescription ?? "Invitation accepted. Refresh after import."
                    probe.refresh()
                }
            }
        })
        window?.rootViewController?.present(alert, animated: true)
    }

    func share(_ recipe: NSManagedObject) {
        guard let probe, probe.cloud else { return }
        do {
            if let existing = try probe.store.stack.fetchShares(matching: [recipe.objectID])[recipe.objectID] {
                present(existing)
            } else {
                probe.store.stack.share([recipe], to: nil) { _, share, _, error in
                    Task { @MainActor in
                        if let share { self.present(share) }
                        else { probe.message = error?.localizedDescription ?? "Share unavailable." }
                    }
                }
            }
        } catch { probe.message = error.localizedDescription }
    }

    private func present(_ share: CKShare) {
        let sheet = UICloudSharingController(share: share, container: CKContainer(identifier: ProbeStore.containerID))
        sheet.delegate = self
        sheet.availablePermissions = [.allowPrivate, .allowReadWrite]
        if let anchor = sheet.popoverPresentationController, let view = window?.rootViewController?.view {
            anchor.sourceView = view
            anchor.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
        }
        window?.rootViewController?.present(sheet, animated: true)
    }

    func itemTitle(for csc: UICloudSharingController) -> String? { "Romanesco synthetic fixture" }
    func cloudSharingController(_ csc: UICloudSharingController, failedToSaveShareWithError error: Error) {
        probe?.message = error.localizedDescription
    }
    func cloudSharingControllerDidSaveShare(_ csc: UICloudSharingController) {
        guard let probe, let share = csc.share else { return }
        probe.store.stack.persistUpdatedShare(share, in: probe.store.owner) { _, error in
            Task { @MainActor in probe.message = error?.localizedDescription ?? "Share saved." }
        }
    }
    func cloudSharingControllerDidStopSharing(_ csc: UICloudSharingController) {
        probe?.message = "Sharing stopped. Inspect participant access after the next import."
    }
}

@MainActor
final class ProbeState: ObservableObject {
    let store: ProbeStore
    let cloud: Bool
    @Published var owners: [NSManagedObject] = []
    @Published var shared: [NSManagedObject] = []
    @Published var message = ""
    @Published var event = ""
    init(store: ProbeStore, cloud: Bool) {
        self.store = store
        self.cloud = cloud
        refresh()
    }
    func refresh() {
        do {
            store.context.refreshAllObjects()
            owners = try store.recipes(in: store.owner)
            shared = try store.recipes(in: store.participant)
        } catch { message = error.localizedDescription }
    }
    func perform(_ work: () throws -> Void) {
        do { try work(); refresh() }
        catch { store.context.rollback(); message = error.localizedDescription }
    }
}

struct ProbeView: View {
    @ObservedObject var state: ProbeState
    let share: (NSManagedObject) -> Void
    var body: some View {
        NavigationStack {
            List {
                Section(state.cloud ? "Private store" : "Private store · offline harness") {
                    Button("Create synthetic recipe") { state.perform { _ = try state.store.seed() } }
                    ForEach(state.owners, id: \.objectID) { recipe in
                        row(recipe, owner: true)
                    }
                }
                Section("Participant store") {
                    ForEach(state.shared, id: \.objectID) { recipe in row(recipe, owner: false) }
                }
                Button("Refresh local view") { state.refresh() }
                if !state.event.isEmpty { Text(state.event) }
                if !state.message.isEmpty { Text(state.message) }
            }
            .navigationTitle("Apple sync probe")
            .navigationBarTitleDisplayMode(.inline)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSPersistentCloudKitContainer.eventChangedNotification, object: state.store.stack).receive(on: RunLoop.main)) { notification in
            guard let event = notification.userInfo?[NSPersistentCloudKitContainer.eventNotificationUserInfoKey] as? NSPersistentCloudKitContainer.Event else { return }
            let type = switch event.type {
            case .setup: "Setup"
            case .import: "Import"
            case .export: "Export"
            @unknown default: "Cloud"
            }
            state.event = "\(type) · " + (event.endDate == nil ? "running" : (event.succeeded ? "succeeded" : event.error?.localizedDescription ?? "failed"))
            if event.endDate != nil { state.refresh() }
        }
    }

    @ViewBuilder func row(_ recipe: NSManagedObject, owner: Bool) -> some View {
        let title = recipe.value(forKey: "title") as? String ?? "Missing title"
        let directions = recipe.value(forKey: "directions") as? String ?? "Missing directions"
        let ids = (recipe.value(forKey: "additions") as? Set<NSManagedObject> ?? []).compactMap { $0.value(forKey: "id") as? String }.sorted()
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline)
            Text(directions)
            Text(recipe.value(forKey: "id") as? String ?? "Missing ID")
            Text("Photo SHA-256: " + ((recipe.value(forKey: "photo") as? Data).map(ProbeStore.digest) ?? "missing"))
            Text("Milk units: \(ids.count)")
            ForEach(ids, id: \.self) { Text($0) }
            Button("Change title") { change(recipe, "title", "Soup with beans") }
            Button("Change directions") { change(recipe, "directions", "Stir twice") }
            Button("Add one milk") { state.perform { try state.store.addMilk(to: recipe) } }
            if owner && state.cloud { Button("Manage share") { share(recipe) } }
        }
        .buttonStyle(.bordered)
        .font(.caption)
        .textSelection(.enabled)
    }
    func change(_ recipe: NSManagedObject, _ key: String, _ value: String) {
        state.perform { recipe.setValue(value, forKey: key); try state.store.context.save() }
    }
}
