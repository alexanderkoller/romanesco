import CloudKit
import CoreData
import Foundation

private let containerID = "iCloud.de.akoller.romanesco"
private struct Failure: LocalizedError {
    let errorDescription: String?
    init(_ reason: String) { errorDescription = reason }
}

@main
struct Live {
    @MainActor
    static func main() async {
        do { try await run() }
        catch { print("FAIL: \(error)"); exit(1) }
    }

    @MainActor
    private static func run() async throws {
        let args = CommandLine.arguments
        guard args.count == 4 else { throw Failure("Expected workspace, peer and action") }
        let root = URL(fileURLWithPath: args[1])
        let peer = args[2], action = args[3]
        let db = CKContainer(identifier: containerID).privateCloudDatabase
        if action == "preflight" {
            let zones = try await db.allRecordZones()
            guard zones.allSatisfy({ !$0.zoneID.zoneName.lowercased().contains("com.apple.coredata") }) else {
                throw Failure("Existing Core Data zone. Skipping all writes.")
            }
            print("PASS: no Core Data zones among \(zones.count) existing private zones")
            return
        }
        let directory = root.appendingPathComponent(peer)
        let live = action != "edit"
        let store = try ProbeStore(directory: directory, cloud: live, containerIdentifier: containerID)
        let observer = NotificationCenter.default.addObserver(forName: NSPersistentCloudKitContainer.eventChangedNotification, object: store.stack, queue: nil) { n in
            guard let e = n.userInfo?[NSPersistentCloudKitContainer.eventNotificationUserInfoKey] as? NSPersistentCloudKitContainer.Event, e.endDate != nil else { return }
            print("\(peer): cloud event \(e.type.rawValue) \(e.succeeded ? "succeeded" : String(describing: e.error))")
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        let idFile = root.appendingPathComponent("recipe-id")
        if action == "seed" {
            guard try store.recipes(in: store.owner).isEmpty else { throw Failure("Owner store is occupied") }
            let recipe = try store.seed()
            try (recipe.value(forKey: "id") as! String).write(to: idFile, atomically: true, encoding: .utf8)
            try await waitForCloudData(db, matches: { fields in fields["CD_title"] as? String == "Soup" }, recipeID: try String(contentsOf: idFile, encoding: .utf8))
            print("PASS: observed seeded private recipe on CloudKit")
            return
        }
        let expected = try String(contentsOf: idFile, encoding: .utf8)
        func read() throws -> NSManagedObject? {
            store.context.reset()
            return try store.recipes(in: store.owner).first { $0.value(forKey: "id") as? String == expected }
        }
        if action == "baseline" || action == "verify" {
            for _ in 0..<90 {
                if let recipe = try read() {
                    let adds = recipe.value(forKey: "additions") as? Set<NSManagedObject> ?? []
                    let ids = Set(adds.compactMap { $0.value(forKey: "id") as? String })
                    var expectedIDs = Set<String>()
                    if action == "verify" {
                        for source in ["owner", "partner"] {
                            expectedIDs.insert(try String(contentsOf: root.appendingPathComponent(source + "-addition"), encoding: .utf8))
                        }
                    }
                    let title = recipe.value(forKey: "title") as? String
                    let steps = recipe.value(forKey: "directions") as? String
                    if recipe.value(forKey: "photo") as? Data == ProbeStore.fixture,
                       ids == expectedIDs, adds.count == expectedIDs.count,
                       title == (action == "verify" ? "Soup with beans" : "Soup"),
                       steps == (action == "verify" ? "Stir twice" : "Stir") {
                        print("PASS: \(peer) \(action) stable ID, fixture hash, fields and \(ids.count) addition IDs")
                        return
                    }
                }
                try await Task.sleep(for: .seconds(2))
            }
            throw Failure("\(peer) timed out waiting for \(action)")
        }
        guard let recipe = try read() else { throw Failure("Recipe missing on \(peer)") }
        if action == "edit" {
            recipe.setValue(peer == "owner" ? "Soup with beans" : "Stir twice", forKey: peer == "owner" ? "title" : "directions")
            try store.addMilk(to: recipe)
            let adds = recipe.value(forKey: "additions") as! Set<NSManagedObject>
            guard adds.count == 1, let id = adds.first?.value(forKey: "id") as? String else { throw Failure("Expected exactly one offline addition") }
            try id.write(to: root.appendingPathComponent(peer + "-addition"), atomically: true, encoding: .utf8)
            print("PASS: \(peer) committed offline edit and one addition")
        } else if action == "publish" {
            let key = peer == "owner" ? "CD_title" : "CD_directions"
            let value = peer == "owner" ? "Soup with beans" : "Stir twice"
            try await waitForCloudData(db, matches: { $0[key] as? String == value }, recipeID: expected)
            print("PASS: observed \(peer) field on CloudKit")
        } else if action == "share" {
            let share: CKShare
            if let existing = try store.stack.fetchShares(matching: [recipe.objectID])[recipe.objectID] {
                share = existing
            } else {
                share = try await withCheckedThrowingContinuation { c in
                    store.stack.share([recipe], to: nil) { _, share, _, error in
                        if let share { c.resume(returning: share) }
                        else { c.resume(throwing: error ?? Failure("Missing share")) }
                    }
                }
            }
            guard share.participants.allSatisfy({ $0.role == .owner }) else { throw Failure("Unexpected recipient") }
            let record = try await db.record(for: share.recordID)
            guard record is CKShare else { throw Failure("Server has no share") }
            print("PASS: server confirmed owner-only CKShare; no invitation sent")
        } else { throw Failure("Unknown action") }
    }

    // Read the native mirror's opaque zone changes, avoiding schema query indexes or production data.
    private static func waitForCloudData(_ db: CKDatabase, matches: (CKRecord) -> Bool, recipeID: String) async throws {
        for _ in 0..<60 {
            for zone in try await db.allRecordZones() where zone.zoneID.zoneName.lowercased().contains("com.apple.coredata") {
                var token: CKServerChangeToken?
                while true {
                    let batch = try await db.recordZoneChanges(inZoneWith: zone.zoneID, since: token)
                    for change in batch.modificationResultsByID.values {
                        let record = try change.get().record
                        if record["CD_id"] as? String == recipeID && matches(record) { return }
                    }
                    guard batch.moreComing else { break }
                    token = batch.changeToken
                }
            }
            try await Task.sleep(for: .seconds(2))
        }
        throw Failure("Timed out verifying field on the private CloudKit record")
    }
}
