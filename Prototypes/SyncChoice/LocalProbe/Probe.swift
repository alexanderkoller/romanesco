import CoreData
import CryptoKit
import Ensembles
import EnsemblesLocalFile
import Foundation
import ImageIO
import UniformTypeIdentifiers

struct ProbeError: Error, CustomStringConvertible {
    let description: String
    init(_ message: String) { description = message }
}

private func digest(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
}

private func attribute(_ name: String, _ type: NSAttributeType) -> NSAttributeDescription {
    let value = NSAttributeDescription()
    value.name = name
    value.attributeType = type
    value.isOptional = false
    value.allowsExternalBinaryDataStorage = type == .binaryDataAttributeType
    return value
}

private func model() -> NSManagedObjectModel {
    func entity(_ name: String, _ fields: [NSAttributeDescription]) -> NSEntityDescription {
        let entity = NSEntityDescription()
        entity.name = name
        entity.managedObjectClassName = NSStringFromClass(NSManagedObject.self)
        entity.properties = [attribute("stableID", .stringAttributeType)] + fields
        return entity
    }
    let model = NSManagedObjectModel()
    model.entities = [
        entity("Recipe", ["title", "directions", "photoHash"].map { attribute($0, .stringAttributeType) }),
        entity("Photo", [attribute("jpeg", .binaryDataAttributeType)]),
        entity("MilkAddition", [attribute("millilitres", .integer64AttributeType)])
    ]
    return model
}

private func fixture() throws -> Data {
    // Fixed pseudo-random pixels make a genuine JPEG large enough to exercise asset transfer.
    let width = 768
    var seed: UInt32 = 1
    let pixels = Data((0..<(width * width)).map { _ in
        seed = seed &* 1664525 &+ 1013904223
        return UInt8(seed >> 24)
    })
    let result = NSMutableData()
    guard let provider = CGDataProvider(data: pixels as CFData),
          let image = CGImage(width: width, height: width, bitsPerComponent: 8, bitsPerPixel: 8,
                              bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                              bitmapInfo: [], provider: provider, decode: nil, shouldInterpolate: false,
                              intent: .defaultIntent),
          let writer = CGImageDestinationCreateWithData(result, UTType.jpeg.identifier as CFString, 1, nil)
    else { throw ProbeError("Cannot create image") }
    CGImageDestinationAddImage(writer, image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
    guard CGImageDestinationFinalize(writer) else { throw ProbeError("Cannot encode JPEG") }
    return result as Data
}

@main @MainActor
struct Experiment {
    static func main() async {
        do { try await run() }
        catch {
            FileHandle.standardError.write(Data("Probe failed: \(error)\n".utf8))
            exit(1)
        }
    }

    private static func run() async throws {
        let args = CommandLine.arguments
        guard args.count == 4 else { throw ProbeError("Expected run directory, peer, operation") }
        let root = URL(fileURLWithPath: args[1])
        let peer = args[2], operation = args[3]
        let store = root.appendingPathComponent(peer)
        let cloud = root.appendingPathComponent("transport")
        for dir in [store, cloud] {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        #if LIVE_CLOUDKIT
        let backend = try await makeLiveBackend(root: root)
        #else
        let backend = LocalCloudFileSystem(rootDirectory: cloud.path)
        #endif
        guard let container = CoreDataEnsembleContainer(
            name: "SyntheticHousehold", storeURL: store.appendingPathComponent("recipe.sqlite"),
            managedObjectModel: model(), managedObjectModels: nil,
            cloudFileSystem: backend,
            configuration: .init(autoSyncPolicy: .manual, localDataRootDirectoryURL: store)
        ) else { throw ProbeError("Cannot open persistent store") }
        container.globalIdentifiers = { objects in objects.map { $0.value(forKey: "stableID") as! String } }
        let context = container.viewContext
        let expectedHash = root.appendingPathComponent("expected-photo.sha256")

        func insert(_ entity: String, _ id: String, _ fields: [String: Any]) {
            let object = NSEntityDescription.insertNewObject(forEntityName: entity, into: context)
            object.setValue(id, forKey: "stableID")
            object.setValuesForKeys(fields)
        }
        func rows(_ entity: String) throws -> [NSManagedObject] {
            try context.fetch(NSFetchRequest<NSManagedObject>(entityName: entity))
        }
        func single(_ entity: String) throws -> NSManagedObject {
            let values = try rows(entity)
            guard values.count == 1 else { throw ProbeError("\(peer) has \(values.count) \(entity) rows") }
            return values[0]
        }

        switch operation {
        case "seed":
            let jpg = try fixture()
            let hash = digest(jpg)
            try hash.write(to: expectedHash, atomically: true, encoding: .utf8)
            insert("Photo", hash, ["jpeg": jpg])
            insert("Recipe", "soup", ["title": "Soup", "directions": "Simmer", "photoHash": hash])
            insert("MilkAddition", "baseline", ["millilitres": 250])
            try context.save()
            print("Seeded JPEG of \(jpg.count) bytes, SHA-256 \(hash)")
        case "sync":
            if !container.isAttached { try await container.ensemble.attachPersistentStore() }
            try await container.sync(options: .none)
        case "interrupt":
            guard container.isAttached else { throw ProbeError("Cannot interrupt an unattached replica") }
            let observer = NotificationCenter.default.addObserver(
                forName: .coreDataEnsembleDidMakeProgressWithActivity,
                object: container.ensemble, queue: nil
            ) { note in
                let phase = note.userInfo?[EnsembleNotificationKey.activityPhase]
                let number = (phase as? NSNumber)?.uintValue
                if (phase as? SyncingPhase) == .integratingEvents || number == SyncingPhase.integratingEvents.rawValue {
                    // Simulate abrupt termination with no application cleanup.
                    _exit(73)
                }
            }
            defer { NotificationCenter.default.removeObserver(observer) }
            try await container.sync(options: .none)
            throw ProbeError("Fixture failed to interrupt event integration")
        case "edit":
            let recipe = try single("Recipe")
            if peer == "owner" { recipe.setValue("Bean soup", forKey: "title") }
            else { recipe.setValue("Simmer for 20 minutes", forKey: "directions") }
            insert("MilkAddition", peer, ["millilitres": peer == "owner" ? 100 : 150])
            try context.save()
        case "detach-edit":
            try await container.detach()
            let recipe = try single("Recipe")
            recipe.setValue("Detached edit", forKey: "directions")
            try context.save()
            guard !container.isAttached else { throw ProbeError("Peer unexpectedly attached") }
            print("Confirmed local detached edit")
        case "verify", "baseline":
            let baseline = operation == "baseline"
            let recipe = try single("Recipe"), photo = try single("Photo")
            let hash = try String(contentsOf: expectedHash, encoding: .utf8)
            guard recipe.value(forKey: "stableID") as? String == "soup",
                  recipe.value(forKey: "title") as? String == (baseline ? "Soup" : "Bean soup"),
                  recipe.value(forKey: "directions") as? String == (baseline ? "Simmer" : "Simmer for 20 minutes"),
                  recipe.value(forKey: "photoHash") as? String == hash,
                  photo.value(forKey: "stableID") as? String == hash,
                  let bytes = photo.value(forKey: "jpeg") as? Data, digest(bytes) == hash
            else { throw ProbeError("\(peer) recipe or photo differs") }
            let additions = try rows("MilkAddition")
            let expected = baseline ? ["baseline": 250] : ["baseline": 250, "owner": 100, "partner": 150]
            guard additions.count == expected.count,
                  Set(additions.compactMap { $0.value(forKey: "stableID") as? String }) == Set(expected.keys),
                  additions.allSatisfy({ row in
                      guard let id = row.value(forKey: "stableID") as? String,
                            let amount = row.value(forKey: "millilitres") as? NSNumber else { return false }
                      return expected[id] == amount.intValue
                  }) else { throw ProbeError("\(peer) shopping additions differ") }
            print("PASS \(peer): exact recipe, JPEG and shopping contributions (\(expected.values.reduce(0,+)) ml)")
        default: throw ProbeError("Unknown operation")
        }
    }
}
