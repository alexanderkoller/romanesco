import CloudKit
import CoreData
import CryptoKit
import Ensembles
import EnsemblesCloudKit
#if DEBUG
import EnsemblesLocalFile
#endif
import UIKit

@main
final class App: UIResponder, UIApplicationDelegate {}

final class Scene: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    private let probe = ProbeViewController()

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession,
               options connectionOptions: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: scene)
        window.rootViewController = probe
        self.window = window
        window.makeKeyAndVisible()
        if let metadata = connectionOptions.cloudKitShareMetadata { probe.receive(metadata) }
    }

    func windowScene(_ windowScene: UIWindowScene, userDidAcceptCloudKitShareWith metadata: CKShare.Metadata) {
        probe.receive(metadata)
    }
}

private enum Fixture {
    static let cloud = "iCloud.de.akoller.romanesco.syncprobe"
    static let collection = "romanesco-probe-collection-v1"
    static let recipeID = "probe-recipe-v1"
    static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func model() -> NSManagedObjectModel {
        func attr(_ name: String, _ type: NSAttributeType) -> NSAttributeDescription {
            let a = NSAttributeDescription()
            a.name = name
            a.attributeType = type
            a.isOptional = true
            return a
        }
        func entity(_ name: String, _ properties: [NSAttributeDescription]) -> NSEntityDescription {
            let e = NSEntityDescription()
            e.name = name
            e.managedObjectClassName = "NSManagedObject"
            e.properties = [attr("stableID", .stringAttributeType)] + properties
            return e
        }
        let bytes = attr("bytes", .binaryDataAttributeType)
        bytes.allowsExternalBinaryDataStorage = true
        let model = NSManagedObjectModel()
        model.entities = [
            entity("Recipe", [attr("title", .stringAttributeType), attr("directions", .stringAttributeType),
                              attr("photoHash", .stringAttributeType)]),
            entity("Photo", [bytes]), entity("MilkAddition", [])
        ]
        return model
    }
}

#if DEBUG
private enum ProbeTestConfiguration {
    static let runID = ProcessInfo.processInfo.environment["PROBE_TEST_RUN"].flatMap(UUID.init(uuidString:))?.uuidString
    static let replicaID = ProcessInfo.processInfo.environment["PROBE_TEST_REPLICA"].flatMap(UUID.init(uuidString:))?.uuidString
}
#endif

private struct Session {
    let owner: String
    let fs: CloudKitFileSystem
    let container: CoreDataEnsembleContainer
    var context: NSManagedObjectContext { container.viewContext }

    @MainActor init(owner: String) throws {
        self.owner = owner
        fs = CloudKitFileSystem(ubiquityContainerIdentifier: Fixture.cloud,
                                sharingIdentifier: Fixture.collection, shareOwnerName: owner)
        var root = URL.applicationSupportDirectory
        var backend: any CloudFileSystem = fs
        #if DEBUG
        if let testID = ProbeTestConfiguration.runID, let replica = ProbeTestConfiguration.replicaID {
            let runRoot = FileManager.default.temporaryDirectory.appending(path: testID)
            let sharedFolder = runRoot.appending(path: "shared")
            try FileManager.default.createDirectory(at: sharedFolder, withIntermediateDirectories: true)
            root = runRoot.appending(path: replica)
            backend = LocalCloudFileSystem(rootDirectory: sharedFolder.path)
        }
        #endif
        root.append(path: Fixture.digest(Data(owner.utf8)), directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let model = Fixture.model()
        guard let container = CoreDataEnsembleContainer(
            name: Fixture.collection, storeURL: root.appending(path: "probe.sqlite"),
            managedObjectModel: model, managedObjectModels: [model], cloudFileSystem: backend,
            configuration: .init(autoSyncPolicy: .manual, localDataRootDirectoryURL: root)
        ) else { throw ProbeError("Could not open the probe store.") }
        self.container = container
        container.globalIdentifiers = { objects in
            objects.map { $0.value(forKey: "stableID") as! String }
        }
    }

    @MainActor func synchronize() async throws {
        if !container.isAttached {
            try await container.ensemble.attachPersistentStore()
        }
        try await container.sync(options: .none)
    }

    @MainActor func rows(_ name: String) throws -> [NSManagedObject] {
        try context.fetch(NSFetchRequest<NSManagedObject>(entityName: name))
    }

    @MainActor func insert(_ name: String, id: String) -> NSManagedObject {
        let object = NSEntityDescription.insertNewObject(forEntityName: name, into: context)
        object.setValue(id, forKey: "stableID")
        return object
    }
}

private struct ProbeError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

@MainActor
final class ProbeViewController: UIViewController {
    private var session: Session?
    private var invitation: CKShare.Metadata?
    private let output = UITextView()
    private let buttons = UIStackView()
    private var busy = false
    private var activeOwnerKey: String {
        #if DEBUG
        if let run = ProbeTestConfiguration.runID, let replica = ProbeTestConfiguration.replicaID {
            return "probeOwner-\(run)-\(replica)"
        }
        #endif
        return "activeOwner"
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        let layout = UIStackView(arrangedSubviews: [buttons, output])
        layout.axis = .vertical
        buttons.axis = .vertical
        layout.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(layout)
        NSLayoutConstraint.activate([
            layout.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            layout.leadingAnchor.constraint(equalTo: view.layoutMarginsGuide.leadingAnchor),
            layout.trailingAnchor.constraint(equalTo: view.layoutMarginsGuide.trailingAnchor),
            layout.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor)
        ])
        output.isEditable = false
        output.font = .preferredFont(forTextStyle: .footnote)
        button("Open owner collection") { try self.useOwner() }
        button("Sync now") {
            let s = try self.active()
            try await s.synchronize()
            self.log("Sync completed.")
        }
        button("Seed owner recipe and photo") { try self.seed() }
        button("Edit title") { try self.edit("title") }
        button("Edit directions") { try self.edit("directions") }
        button("Add one milk") {
            let s = try self.active()
            _ = s.insert("MilkAddition", id: UUID().uuidString)
            try s.context.save()
        }
        button("View owner sharing options") { try await self.share() }
        button("Join received probe invitation") { try await self.join() }
        button("Inspect local data") { }
        if let owner = UserDefaults.standard.string(forKey: activeOwnerKey) {
            do { session = try Session(owner: owner); try inspect() }
            catch { log(error.localizedDescription) }
        } else { log("No active collection. Open owner collection or receive a probe invitation.") }
    }

    private func button(_ title: String, _ action: @escaping @MainActor () async throws -> Void) {
        let button = UIButton(type: .system)
        button.setTitle(title, for: .normal)
        button.addAction(UIAction { [weak self] _ in
            guard let self, !self.busy else { return }
            self.busy = true
            self.buttons.isUserInteractionEnabled = false
            Task { @MainActor in
                defer { self.busy = false; self.buttons.isUserInteractionEnabled = true }
                do { try await action(); if self.session != nil { try self.inspect() } }
                catch { self.log("Failed: \(error.localizedDescription)") }
            }
        }, for: .touchUpInside)
        buttons.addArrangedSubview(button)
    }

    private func log(_ line: String) {
        output.text.append(line + "\n")
        output.scrollRangeToVisible(NSRange(location: (output.text as NSString).length, length: 0))
    }

    func receive(_ metadata: CKShare.Metadata) {
        loadViewIfNeeded()
        guard metadata.containerIdentifier == Fixture.cloud else { log("Unexpected container."); return }
        invitation = metadata
        log("Probe invitation received. Join to fetch into a separate participant store.")
    }

    private func active() throws -> Session {
        guard let session else { throw ProbeError("Open a collection first.") }
        return session
    }

    private func useOwner() throws {
        if session?.owner != CKCurrentUserDefaultName { session = try Session(owner: CKCurrentUserDefaultName) }
        UserDefaults.standard.set(CKCurrentUserDefaultName, forKey: activeOwnerKey)
    }

    private func join() async throws {
        guard let incoming = invitation else { throw ProbeError("Open the owner's invitation link first.") }
        let zone = incoming.share.recordID.zoneID
        let fs = CloudKitFileSystem(ubiquityContainerIdentifier: Fixture.cloud,
                                    sharingIdentifier: Fixture.collection, shareOwnerName: zone.ownerName)
        guard fs.recordZoneID == zone, zone.ownerName != CKCurrentUserDefaultName else {
            throw ProbeError("Invitation points at a different probe zone.")
        }
        if incoming.participantStatus != .accepted {
            try await CloudKitFileSystem.acceptInvitation(toShareWithMetadata: incoming)
        }
        let candidate = try session?.owner == zone.ownerName ? active() : Session(owner: zone.ownerName)
        try await candidate.synchronize()
        guard try candidate.rows("Recipe").count == 1 else { throw ProbeError("Fixture recipe missing after sync.") }
        try verifyPhoto(in: candidate)
        session = candidate
        UserDefaults.standard.set(zone.ownerName, forKey: activeOwnerKey)
        invitation = nil
    }

    private func seed() throws {
        let s = try active()
        guard s.owner == CKCurrentUserDefaultName else { throw ProbeError("Only the owner seeds.") }
        guard try s.rows("Recipe").isEmpty else { return }
        let image = UIGraphicsImageRenderer(size: CGSize(width: 640, height: 480)).image { ctx in
            UIColor.systemOrange.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 640, height: 480))
        }
        guard let data = image.jpegData(compressionQuality: 0.8) else { throw ProbeError("JPEG generation failed.") }
        let hash = Fixture.digest(data)
        let recipe = s.insert("Recipe", id: Fixture.recipeID)
        recipe.setValue("Probe soup", forKey: "title")
        recipe.setValue("Stir", forKey: "directions")
        recipe.setValue(hash, forKey: "photoHash")
        s.insert("Photo", id: hash).setValue(data, forKey: "bytes")
        try s.context.save()
    }

    private func edit(_ key: String) throws {
        let s = try active()
        guard let recipe = try s.rows("Recipe").first else { throw ProbeError("Sync or seed the recipe first.") }
        recipe.setValue("\(key)-\(UUID().uuidString.prefix(8))", forKey: key)
        try s.context.save()
    }

    private func verifyPhoto(in s: Session) throws {
        let photos = try s.rows("Photo")
        guard let recipe = try s.rows("Recipe").first,
              let expected = recipe.value(forKey: "photoHash") as? String,
              let bytes = photos.first(where: { $0.value(forKey: "stableID") as? String == expected })?.value(forKey: "bytes") as? Data,
              Fixture.digest(bytes) == expected else { throw ProbeError("Missing or corrupt photo.") }
    }

    private func inspect() throws {
        let s = try active()
        let recipes = try s.rows("Recipe")
        log("\(s.owner == CKCurrentUserDefaultName ? "Owner" : "Participant"), \(recipes.count) recipes, \(try s.rows("MilkAddition").count) milk.")
        if let r = recipes.first {
            try verifyPhoto(in: s)
            log("\(r.value(forKey: "title") ?? "?") · \(r.value(forKey: "directions") ?? "?") · verified JPEG \(r.value(forKey: "photoHash") ?? "?")")
        }
    }

    private func share() async throws {
        let s = try active()
        guard s.owner == CKCurrentUserDefaultName, let share = try await s.fs.retrieveShare() else {
            throw ProbeError("Sync the owner collection first. No owner share is available.")
        }
        let controller = UICloudSharingController(share: share, container: s.fs.container)
        controller.availablePermissions = [.allowPrivate, .allowReadWrite]
        controller.delegate = self
        controller.popoverPresentationController?.sourceView = buttons
        present(controller, animated: true)
    }
}

extension ProbeViewController: UICloudSharingControllerDelegate {
    func itemTitle(for csc: UICloudSharingController) -> String? { "Romanesco probe collection" }
    func cloudSharingController(_ csc: UICloudSharingController, failedToSaveShareWithError error: Error) {
        log("Share failed: \(error.localizedDescription)")
    }
}
