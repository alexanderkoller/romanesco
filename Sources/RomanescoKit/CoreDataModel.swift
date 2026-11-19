import CoreData
import Foundation

/// Each independently editable domain field is a separate managed attribute. Composite
/// values (e.g. the ordered photo references) are replaced as a single field.
enum CollectionEntity: String, CaseIterable {
    case household = "CoreHousehold"
    case member = "CoreMember"
    case recipe = "CoreRecipe"
    case category = "CoreCategory"
    case shopping = "CoreShoppingItem"
    case meal = "CoreMeal"
    case settings = "CoreShoppingSettings"
    case decision = "CoreCupDecision"
    case photo = "CorePhotoAsset"
    case local = "CoreLocal"
    case revisions = "CoreRevisions"
    case analysis = "CoreAnalysis"

    var localOnly: Bool { self == .local || self == .revisions || self == .analysis }

    var fields: [(NSAttributeType, String)] {
        switch self {
        case .household: [(.stringAttributeType, "id name defaultListID"), (.dateAttributeType, "createdAt")]
        case .member: [(.stringAttributeType, "id householdID cloudIdentity name"), (.dateAttributeType, "updatedAt"), (.booleanAttributeType, "isDeleted")]
        case .recipe: [
            (.stringAttributeType, "id householdID revisionID name descriptionText rawIngredients directions notes nutritionText servingsText prepTimeText cookTimeText totalTimeText difficultyText sourceName externalID"),
            (.integer64AttributeType, "rating"), (.dateAttributeType, "createdAt updatedAt"), (.booleanAttributeType, "isDeleted"),
            (.binaryDataAttributeType, "sourceURL categoryIDs photos originalJSON")
        ]
        case .category: [(.stringAttributeType, "id householdID revisionID name parentID"), (.integer64AttributeType, "sortPosition"), (.dateAttributeType, "createdAt updatedAt"), (.booleanAttributeType, "isDeleted")]
        case .shopping: [
            (.stringAttributeType, "id householdID listID batchID recipeID recipeNameSnapshot rawText displayText aisle"),
            (.integer64AttributeType, "sourceLineIndex"), (.binaryDataAttributeType, "multiplier"),
            (.booleanAttributeType, "purchased isDeleted"), (.dateAttributeType, "createdAt updatedAt")
        ]
        case .meal: [
            (.stringAttributeType, "id householdID revisionID slot recipeID recipeTitleSnapshot notes"), (.integer64AttributeType, "position"),
            (.binaryDataAttributeType, "date multiplier"), (.booleanAttributeType, "isDeleted"), (.dateAttributeType, "createdAt updatedAt")
        ]
        case .settings: [(.binaryDataAttributeType, "aisleOrder aisleCustomizations")]
        case .decision: [(.stringAttributeType, "ingredientIdentity"), (.binaryDataAttributeType, "choice")]
        case .photo: [(.binaryDataAttributeType, "bytes")]
        case .local, .revisions, .analysis: [(.binaryDataAttributeType, "payload")]
        }
    }

    func description() -> NSEntityDescription {
        func attribute(_ name: String, _ type: NSAttributeType) -> NSAttributeDescription {
            let value = NSAttributeDescription()
            value.name = name
            value.attributeType = type
            value.isOptional = true
            value.allowsExternalBinaryDataStorage = type == .binaryDataAttributeType
            return value
        }
        let entity = NSEntityDescription()
        entity.name = rawValue
        entity.managedObjectClassName = NSStringFromClass(NSManagedObject.self)
        if localOnly { entity.userInfo = ["CDEIgnoredKey": "YES"] }
        let key = attribute("stableID", .stringAttributeType)
        key.isOptional = false
        entity.properties = [key] + fields.flatMap { type, names in
            names.split(separator: " ").map { name in
                let value = attribute(field(String(name)), type)
                if name == "originalJSON" { value.userInfo = ["CDEIgnoredKey": "YES"] }
                return value
            }
        }
        entity.indexes = [NSFetchIndexDescription(name: "byStableID", elements: [NSFetchIndexElementDescription(property: key, collationType: .binary)])]
        return entity
    }

    func field(_ key: String) -> String {
        // Prefix domain fields to avoid collisions with NSObject's KVC keys.
        self == .photo || localOnly ? key : "v_" + key
    }
}

enum ManagedFields {
    static func dictionary<T: Encodable>(_ value: T) throws -> [String: Any] {
        let data = try PropertyListEncoder().encode(value)
        guard let values = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            throw DomainError.storage("Invalid Core Data record.")
        }
        return values
    }

    static func write<T: Encodable>(_ value: T, entity: CollectionEntity, row: NSManagedObject) throws {
        var values = try dictionary(value)
        if let revision = try CoreDataRevision(snapshot: value) { values["revisionID"] = revision.stored }
        if entity == .decision {
            // Kind and conversion parameters must always come from the same decision.
            let identity = values.removeValue(forKey: "ingredientIdentity")
            values = ["choice": values]
            values["ingredientIdentity"] = identity
        }
        for (type, names) in entity.fields {
            for key in names.split(separator: " ").map(String.init) {
                var part = values.removeValue(forKey: key)
                if type == .binaryDataAttributeType, let field = part {
                    part = try PropertyListSerialization.data(fromPropertyList: [field], format: .binary, options: 0)
                }
                let name = entity.field(key)
                if !equal(row.value(forKey: name), part) { row.setValue(part, forKey: name) }
            }
        }
        guard values.isEmpty else { throw DomainError.storage("Managed model lacks fields: \(values.keys.sorted()).") }
    }

    static func read<T: Decodable>(_ type: T.Type, entity: CollectionEntity, row: NSManagedObject) throws -> T {
        try read(type, entity: entity) { row.value(forKey: $0) }
    }

    static func read<T: Decodable>(_ type: T.Type, entity: CollectionEntity, lookup: (String) -> Any?) throws -> T {
        var values: [String: Any] = [:]
        for (type, names) in entity.fields {
            for key in names.split(separator: " ").map(String.init) {
                guard let part = lookup(entity.field(key)), !(part is NSNull) else { continue }
                if type == .binaryDataAttributeType {
                    guard let data = part as? Data,
                          let wrapped = try PropertyListSerialization.propertyList(from: data, format: nil) as? [Any],
                          wrapped.count == 1 else { throw DomainError.storage("Invalid managed field \(key).") }
                    values[key] = wrapped[0]
                } else if type == .booleanAttributeType, let number = part as? NSNumber {
                    values[key] = NSNumber(value: number.boolValue)
                } else { values[key] = part }
            }
        }
        if entity == .decision, let choice = values.removeValue(forKey: "choice") as? [String: Any] {
            values.merge(choice) { first, _ in first }
        }
        func decode() throws -> T {
            let data = try PropertyListSerialization.data(fromPropertyList: values, format: .binary, options: 0)
            return try PropertyListDecoder().decode(T.self, from: data)
        }
        if let stored = values["revisionID"] as? String, let stamp = CoreDataRevision(stored: stored) {
            values["revisionID"] = stamp.id.uuidString
            let result = try decode()
            let effectiveID = try stamp.effectiveID(for: result)
            guard effectiveID != stamp.id else { return result }
            values["revisionID"] = effectiveID.uuidString
        }
        return try decode()
    }

    private static func equal(_ lhs: Any?, _ rhs: Any?) -> Bool {
        if let lhs = lhs as? NSObject, let rhs { return lhs.isEqual(rhs) }
        return lhs == nil && rhs == nil
    }
}
