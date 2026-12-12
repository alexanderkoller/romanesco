import CloudKit
import CoreData
import CryptoKit

enum ProbeError: LocalizedError {
    case invalidStore, missingRecipe
    var errorDescription: String? {
        switch self {
        case .invalidStore: "The probe could not open both stores."
        case .missingRecipe: "Select a recipe first."
        }
    }
}

final class ProbeStore {
    static let containerID = "iCloud.de.akoller.romanesco.syncprobe.apple"
    static let fixture = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGPwzzYCAAH5AO3uPtt4AAAAAElFTkSuQmCC")!
    let stack: NSPersistentCloudKitContainer
    let owner: NSPersistentStore
    let participant: NSPersistentStore
    var context: NSManagedObjectContext { stack.viewContext }

    init(directory: URL, cloud: Bool, containerIdentifier: String = ProbeStore.containerID) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let container = NSPersistentCloudKitContainer(name: "AppleSyncProbe", managedObjectModel: Self.model())
        let urls = ["Owner", "Participant"].map { directory.appendingPathComponent($0 + ".sqlite") }
        container.persistentStoreDescriptions = zip(urls, [CKDatabase.Scope.private, .shared]).map { url, scope in
            let description = NSPersistentStoreDescription(url: url)
            description.shouldAddStoreAsynchronously = false
            description.setOption(true as NSNumber, forKey: NSPersistentHistoryTrackingKey)
            description.setOption(true as NSNumber, forKey: NSPersistentStoreRemoteChangeNotificationPostOptionKey)
            if cloud {
                let options = NSPersistentCloudKitContainerOptions(containerIdentifier: containerIdentifier)
                options.databaseScope = scope
                description.cloudKitContainerOptions = options
            }
            return description
        }
        var loadError: Error?
        container.loadPersistentStores { _, error in if let error { loadError = error } }
        if let loadError { throw loadError }
        guard let first = container.persistentStoreCoordinator.persistentStore(for: urls[0]),
              let second = container.persistentStoreCoordinator.persistentStore(for: urls[1])
        else { throw ProbeError.invalidStore }
        owner = first
        participant = second
        stack = container
        context.automaticallyMergesChangesFromParent = true
        context.mergePolicy = NSMergeByPropertyObjectTrumpMergePolicy
    }

    func recipes(in store: NSPersistentStore) throws -> [NSManagedObject] {
        let request = NSFetchRequest<NSManagedObject>(entityName: "ProbeRecipe")
        request.affectedStores = [store]
        request.sortDescriptors = [NSSortDescriptor(key: "id", ascending: true)]
        return try context.fetch(request)
    }

    @discardableResult
    func seed() throws -> NSManagedObject {
        let recipe = NSEntityDescription.insertNewObject(forEntityName: "ProbeRecipe", into: context)
        context.assign(recipe, to: owner)
        recipe.setValue(UUID().uuidString, forKey: "id")
        recipe.setValue("Soup", forKey: "title")
        recipe.setValue("Stir", forKey: "directions")
        recipe.setValue(Self.fixture, forKey: "photo")
        try context.save()
        return recipe
    }

    func addMilk(to recipe: NSManagedObject) throws {
        guard let store = recipe.objectID.persistentStore else { throw ProbeError.missingRecipe }
        let addition = NSEntityDescription.insertNewObject(forEntityName: "ProbeAddition", into: context)
        context.assign(addition, to: store)
        addition.setValue(UUID().uuidString, forKey: "id")
        addition.setValue(recipe, forKey: "recipe")
        try context.save()
    }

    static func digest(_ bytes: Data) -> String {
        SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    }

    static func model() -> NSManagedObjectModel {
        func attribute(_ name: String, _ type: NSAttributeType) -> NSAttributeDescription {
            let value = NSAttributeDescription()
            value.name = name
            value.attributeType = type
            value.isOptional = true
            return value
        }
        func entity(_ name: String) -> NSEntityDescription {
            let value = NSEntityDescription()
            value.name = name
            value.managedObjectClassName = "NSManagedObject"
            return value
        }
        let recipe = entity("ProbeRecipe")
        let addition = entity("ProbeAddition")
        let photo = attribute("photo", .binaryDataAttributeType)
        photo.allowsExternalBinaryDataStorage = true
        let additions = NSRelationshipDescription()
        additions.name = "additions"
        additions.destinationEntity = addition
        additions.isOptional = true
        additions.maxCount = 0
        additions.deleteRule = .cascadeDeleteRule
        let parent = NSRelationshipDescription()
        parent.name = "recipe"
        parent.destinationEntity = recipe
        parent.isOptional = true
        parent.maxCount = 1
        parent.deleteRule = .nullifyDeleteRule
        additions.inverseRelationship = parent
        parent.inverseRelationship = additions
        recipe.properties = ["id", "title", "directions"].map { attribute($0, .stringAttributeType) } + [photo, additions]
        addition.properties = [attribute("id", .stringAttributeType), parent]
        let model = NSManagedObjectModel()
        model.entities = [recipe, addition]
        return model
    }
}
