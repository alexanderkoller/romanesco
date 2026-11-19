import Foundation

/// Ensembles merges attributes independently. A revision UUID selected from one writer
/// can therefore describe a different snapshot from the one that writer actually saved.
/// Pair its UUID and fingerprint in one stored attribute so they always travel together.
struct CoreDataRevision {
    let id: UUID
    let digest: String

    init?(stored: String) {
        let parts = stored.split(separator: "|", maxSplits: 1)
        guard parts.count == 2, let id = UUID(uuidString: String(parts[0])) else { return nil }
        self.id = id
        digest = String(parts[1])
    }

    init?(snapshot: Any) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        // Replicas can choose a different writer for metadata while converging on
        // identical authored fields. Derive the merged token from those fields.
        let zero = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))
        let bytes: Data
        if var recipe = snapshot as? Recipe {
            id = recipe.revisionID
            recipe.revisionID = zero
            recipe.createdAt = .distantPast
            recipe.updatedAt = .distantPast
            recipe.originalJSON = nil // Device-local and omitted from library rows.
            bytes = try encoder.encode(recipe)
        } else if var meal = snapshot as? MealEntry {
            id = meal.revisionID
            meal.revisionID = zero
            meal.createdAt = .distantPast
            meal.updatedAt = .distantPast
            bytes = try encoder.encode(meal)
        } else {
            return nil
        }
        digest = sha256(bytes)
    }

    var stored: String { "\(id.uuidString)|\(digest)" }

    func effectiveID(for snapshot: Any) throws -> UUID {
        guard let current = try CoreDataRevision(snapshot: snapshot), current.digest != digest else { return id }
        return stableUUID("core-data-merge:\(current.digest)")
    }
}
