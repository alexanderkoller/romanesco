import Foundation

/// Stable JSON boundary for user-controlled household backups.
public enum PortableHouseholdCodec {
    public static func encode(_ value: PortableHousehold) throws -> Data {
        try validate(value)
        return try JSONEncoder.portable.encode(value)
    }

    public static func decode(_ data: Data) throws -> PortableHousehold {
        var value = try JSONDecoder.portable.decode(PortableHousehold.self, from: data)
        let settings = try ShoppingListSettings(
            aisleOrder: value.aisleOrder, aisleCustomizations: value.aisleCustomizations
        ).validated()
        value.aisleOrder = settings.aisleOrder
        value.aisleCustomizations = settings.aisleCustomizations
        try validate(value)
        return value
    }

    static func validate(_ value: PortableHousehold) throws {
        let referencedAssetHashes = try validateState(value)
        for (hash, data) in value.assets {
            guard isStrictSHA256(hash), sha256(data) == hash else {
                throw DomainError.validation("A backup photo failed its integrity check.")
            }
            try validateJPEGData(data)
        }
        guard referencedAssetHashes.isSubset(of: Set(value.assets.keys)) else {
            throw DomainError.validation("Backup is missing a referenced photo.")
        }
    }

    /// Validates the durable database state without requiring the separately
    /// stored photo bytes to be embedded. Cloud synchronization transfers photo
    /// assets independently, while portable backups remain self-contained and
    /// continue to use the stricter `validate(_:)` boundary above.
    @discardableResult
    static func validateState(_ value: PortableHousehold) throws -> Set<String> {
        guard value.formatVersion == 1 else {
            throw DomainError.unsupported("Unsupported household export version \(value.formatVersion).")
        }
        let householdName = value.household.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !householdName.isEmpty, householdName.count <= 80 else {
            throw DomainError.validation("The household export has an invalid household name.")
        }

        for customization in value.aisleCustomizations.values {
            if let name = customization.customName {
                let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty, trimmed.count <= 80 else {
                    throw DomainError.validation("Backup contains an invalid shopping category name.")
                }
            }
        }

        try validateUniqueIDs(value)
        let householdID = value.household.id
        let categoryIDs = Set(value.categories.map(\.id))
        let recipeIDs = Set(value.recipes.map(\.id))

        for member in value.members {
            guard member.householdID == householdID,
                  member.id == HouseholdMember.stableID(for: member.cloudIdentity),
                  !member.cloudIdentity.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  member.cloudIdentity.count <= 512,
                  !member.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  member.name.count <= 80 else {
                throw DomainError.validation("Backup contains an invalid household member.")
            }
        }

        for category in value.categories {
            guard category.householdID == householdID else { throw ownershipError("category") }
            let name = category.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, name.count <= 80, category.parentID != category.id else {
                throw DomainError.validation("Backup contains an invalid recipe category.")
            }
            if let parentID = category.parentID, !categoryIDs.contains(parentID) {
                throw DomainError.validation("Backup contains a recipe category with a missing parent.")
            }
        }
        try validateCategoryCycles(value.categories)

        var referencedAssetHashes = Set<String>()
        for recipe in value.recipes {
            guard recipe.householdID == householdID else { throw ownershipError("recipe") }
            _ = try recipe.validated()
            guard recipe.categoryIDs.allSatisfy(categoryIDs.contains) else {
                throw DomainError.validation("Backup contains a recipe with a missing category.")
            }
            for photo in recipe.photos {
                guard isStrictSHA256(photo.assetHash) else {
                    throw DomainError.validation("Backup contains an invalid photo identifier.")
                }
                referencedAssetHashes.insert(photo.assetHash)
            }
        }

        for item in value.shoppingItems {
            guard item.householdID == householdID else { throw ownershipError("shopping item") }
            guard item.listID == value.household.defaultListID else {
                throw DomainError.validation("Backup contains a shopping item for an unknown list.")
            }
            guard !item.displayText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw DomainError.validation("Backup contains an empty shopping item.")
            }
            if let recipeID = item.recipeID, !recipeIDs.contains(recipeID) {
                throw DomainError.validation("Backup contains a shopping item with a missing recipe.")
            }
        }

        for meal in value.meals {
            guard meal.householdID == householdID else { throw ownershipError("meal") }
            guard !meal.recipeTitleSnapshot.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  meal.multiplier > 0, meal.multiplier <= 100 else {
                throw DomainError.validation("Backup contains an invalid meal.")
            }
            _ = try LocalDate(year: meal.date.year, month: meal.date.month, day: meal.date.day)
            // Meal recipe references deliberately remain optional snapshots: a
            // free-text meal must survive a missing or deleted recipe.
        }

        for (key, decision) in value.measurementDecisions {
            let identity = decision.ingredientIdentity.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !identity.isEmpty, key == identity, decision.ingredientIdentity == identity else {
                throw DomainError.validation("Backup contains an inconsistent measurement decision key.")
            }
            if decision.kind != .keepOriginal {
                if decision.conversionKind == .volume {
                    guard let milliliters = decision.millilitersPerCup, milliliters > 0 else {
                        throw DomainError.validation("Backup contains an invalid cup-volume decision.")
                    }
                } else {
                    guard let grams = decision.gramsPerCup, grams > 0 else {
                        throw DomainError.validation("Backup contains an invalid cup-weight decision.")
                    }
                }
            }
        }

        return referencedAssetHashes
    }

    private static func validateUniqueIDs(_ value: PortableHousehold) throws {
        func hasDuplicates<T>(_ values: [T], id: (T) -> EntityID) -> Bool {
            Set(values.map(id)).count != values.count
        }
        guard !hasDuplicates(value.members, id: \.id),
              !hasDuplicates(value.recipes, id: \.id),
              !hasDuplicates(value.categories, id: \.id),
              !hasDuplicates(value.shoppingItems, id: \.id),
              !hasDuplicates(value.meals, id: \.id) else {
            throw DomainError.validation("Backup contains duplicate entity identifiers.")
        }
    }

    private static func validateCategoryCycles(_ categories: [RecipeCategory]) throws {
        let parents = Dictionary(uniqueKeysWithValues: categories.map { ($0.id, $0.parentID) })
        for category in categories {
            var seen = Set<EntityID>()
            var cursor: EntityID? = category.id
            while let current = cursor {
                guard seen.insert(current).inserted else {
                    throw DomainError.validation("Backup contains a cycle in recipe categories.")
                }
                cursor = parents[current] ?? nil
            }
        }
    }

    private static func isStrictSHA256(_ value: String) -> Bool {
        value.utf8.count == 64 && value.utf8.allSatisfy {
            (48...57).contains($0) || (97...102).contains($0)
        }
    }

    private static func ownershipError(_ entity: String) -> DomainError {
        .validation("Backup contains a \(entity) owned by another household.")
    }
}

public extension JSONEncoder {
    static var portable: JSONEncoder {
        let encoder = JSONEncoder()
        // Foundation's ISO-8601 strategy drops fractional seconds. Backups use
        // Date's native reference interval so an export/import is lossless.
        encoder.dateEncodingStrategy = .deferredToDate
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return encoder
    }
}

public extension JSONDecoder {
    static var portable: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            if let interval = try? container.decode(Double.self) {
                return Date(timeIntervalSinceReferenceDate: interval)
            }
            let text = try container.decode(String.self)
            let fractional = ISO8601DateFormatter()
            fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = fractional.date(from: text) { return date }
            let standard = ISO8601DateFormatter()
            guard let date = standard.date(from: text) else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid portable date")
            }
            return date
        }
        return decoder
    }
}

extension PortableHousehold {
    /// Compare an independent Ensembles download with the migration source. Core Data
    /// timestamps can round by a fraction of a microsecond during cloud serialization.
    /// Legacy import source bytes are local; photo references include their content hashes.
    public func hasSameReplicatedContent(as expected: Self) -> Bool {
        func same<T: Equatable & Identifiable>(
            _ actual: [T], _ expected: [T], dates: [WritableKeyPath<T, Date>],
            normalize: (inout T) -> Void = { _ in }
        ) -> Bool where T.ID == UUID {
            guard actual.count == expected.count else { return false }
            let one = actual.sorted { $0.id.uuidString < $1.id.uuidString }
            let two = expected.sorted { $0.id.uuidString < $1.id.uuidString }
            return zip(one, two).allSatisfy { left, right in
                var lhs = left
                var rhs = right
                for field in dates {
                    guard abs(lhs[keyPath: field].timeIntervalSince(rhs[keyPath: field])) <= 0.000001 else { return false }
                    lhs[keyPath: field] = rhs[keyPath: field]
                }
                normalize(&lhs)
                normalize(&rhs)
                return lhs == rhs
            }
        }

        return same([household], [expected.household], dates: [\.createdAt])
            && same(recipes, expected.recipes, dates: [\.createdAt, \.updatedAt]) { $0.originalJSON = nil }
            && same(categories, expected.categories, dates: [\.createdAt, \.updatedAt])
            && same(shoppingItems, expected.shoppingItems, dates: [\.createdAt, \.updatedAt])
            && same(members, expected.members, dates: [\.updatedAt])
            && same(meals, expected.meals, dates: [\.createdAt, \.updatedAt])
            && aisleOrder == expected.aisleOrder
            && aisleCustomizations == expected.aisleCustomizations
            && measurementDecisions == expected.measurementDecisions
    }
}
