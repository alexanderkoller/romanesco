import Foundation

/// Stable JSON boundary for user-controlled household backups.
public enum PortableHouseholdCodec {
    public static func encode(_ value: PortableHousehold) throws -> Data {
        try validate(value)
        return try JSONEncoder.portable.encode(value)
    }

    public static func decode(_ data: Data) throws -> PortableHousehold {
        let decoder = JSONDecoder.portable
        var value: PortableHousehold
        do {
            value = try decoder.decode(PortableHousehold.self, from: data)
        } catch {
            // Version 0 exports predate planning and envelope metadata.
            let legacy = try JSONDecoder.portable.decode(LegacyPortableHousehold.self, from: data)
            value = PortableHousehold(
                formatVersion: legacy.formatVersion ?? 1,
                exportedAt: legacy.exportedAt ?? .distantPast,
                household: legacy.household,
                recipes: legacy.recipes ?? [],
                categories: legacy.categories ?? [],
                shoppingItems: legacy.shoppingItems ?? [],
                meals: legacy.meals ?? [],
                aisleOrder: legacy.aisleOrder ?? Aisle.defaultOrder,
                measurementDecisions: legacy.measurementDecisions ?? [:],
                assets: legacy.assets ?? [:]
            )
        }
        value.aisleOrder = Aisle.normalizedOrder(value.aisleOrder)
        try validate(value)
        return value
    }

    private static func validate(_ value: PortableHousehold) throws {
        guard value.formatVersion == 1 else {
            throw DomainError.unsupported("Unsupported household export version \(value.formatVersion).")
        }
        guard !value.household.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw DomainError.validation("The household export has no household name.")
        }
    }
}

private struct LegacyPortableHousehold: Decodable {
    var formatVersion: Int?
    var exportedAt: Date?
    var household: Household
    var recipes: [Recipe]?
    var categories: [RecipeCategory]?
    var shoppingItems: [ShoppingItem]?
    var meals: [MealEntry]?
    var aisleOrder: [Aisle]?
    var measurementDecisions: [String: CupWeightDecision]?
    var assets: [String: Data]?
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
