import CryptoKit
import Foundation

public struct ImportedLibrary: Sendable {
    public var recipes: [Recipe]
    public var categories: [RecipeCategory]
    public var photoDataByHash: [String: Data]
    public var warnings: [String]
}

public enum RecipeDirectionFormatting {
    /// Treat every non-empty source line as a step or paragraph and separate
    /// adjacent steps with one blank line. This also normalizes CRLF input and
    /// collapses oversized whitespace gaps from imported documents.
    public static func withBlankLines(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n\n")
    }
}

public enum RecipeDurationFormatting {
    /// Keeps structured durations language-neutral in persistence. Free-form
    /// values (including Paprika imports and user input) remain untouched.
    public static func storageText(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return durationSeconds(trimmed) == nil ? trimmed : trimmed.uppercased()
    }

    /// Formats stored ISO-8601 durations using the device locale. Free-form
    /// values pass through unchanged so older recipes remain readable.
    public static func displayText(_ text: String, locale: Locale = .current) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let seconds = durationSeconds(trimmed) ?? legacyDurationSeconds(trimmed) else { return trimmed }

        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = [.day, .hour, .minute, .second]
        formatter.unitsStyle = .short
        formatter.maximumUnitCount = 4
        formatter.zeroFormattingBehavior = .dropAll
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = locale
        formatter.calendar = calendar
        return formatter.string(from: seconds) ?? trimmed
    }

    /// Recognizes only plain legacy duration values at display time. Persisted
    /// free text remains untouched, and prose such as "about 10 minutes" is
    /// deliberately not interpreted.
    private static func legacyDurationSeconds(_ text: String) -> TimeInterval? {
        let pattern = #"(?i)(\d+(?:[.,]\d+)?)\s*(seconds?|secs?|sec|sekunden?|sek|minutes?|mins?|min|minutes?|minuten?|hours?|hrs?|hr|stunden?|std|days?|tage?|tag)\b"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let fullRange = NSRange(text.startIndex..<text.endIndex, in: text)
        let matches = regex.matches(in: text, range: fullRange)
        guard !matches.isEmpty else { return nil }

        var remainder = text
        for match in matches.reversed() {
            guard let range = Range(match.range, in: remainder) else { return nil }
            remainder.replaceSubrange(range, with: " ")
        }
        remainder = remainder
            .lowercased()
            .replacingOccurrences(of: #"\b(?:and|und)\b"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: ",", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard remainder.isEmpty else { return nil }

        return matches.reduce(0) { total, match in
            guard let numberRange = Range(match.range(at: 1), in: text),
                  let unitRange = Range(match.range(at: 2), in: text),
                  let number = Double(text[numberRange].replacingOccurrences(of: ",", with: ".")) else {
                return total
            }
            let unit = text[unitRange].lowercased()
            let factor: Double
            if unit.hasPrefix("d") || unit.hasPrefix("tag") { factor = 86_400 }
            else if unit.hasPrefix("h") || unit.hasPrefix("st") { factor = 3_600 }
            else if unit.hasPrefix("m") { factor = 60 }
            else { factor = 1 }
            return total + number * factor
        }
    }

    public static func durationSeconds(_ text: String) -> TimeInterval? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let pattern = #"^P(?:(\d+)D)?(?:T(?:(\d+)H)?(?:(\d+)M)?(?:(\d+)S)?)?$"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let range = NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)
        guard let match = regex.firstMatch(in: trimmed, range: range), match.range == range else { return nil }

        var total = 0
        var foundComponent = false
        for (index, factor) in [86_400, 3_600, 60, 1].enumerated() {
            guard let range = Range(match.range(at: index + 1), in: trimmed) else { continue }
            guard let count = Int(trimmed[range]) else { return nil }
            let (seconds, multiplyOverflow) = count.multipliedReportingOverflow(by: factor)
            let (sum, addOverflow) = total.addingReportingOverflow(seconds)
            guard !multiplyOverflow, !addOverflow else { return nil }
            total = sum
            foundComponent = true
        }
        return foundComponent ? TimeInterval(total) : nil
    }
}

/// A stable identifier for an import attempt derived from the source bytes.
/// Retrying the same file after interruption therefore reuses the repository's
/// idempotency key, while changed source content starts a distinct run.
public func importRunID(for sourceData: Data, householdID: EntityID) -> EntityID {
    stableUUID("import:\(householdID.uuidString.lowercased()):\(sha256(sourceData))")
}

public enum PaprikaImporter {
    public static func decodeJSON(_ data: Data, household: Household) throws -> ImportedLibrary {
        let object = try JSONSerialization.jsonObject(with: data)
        guard let array = object as? [[String: Any]] else { throw DomainError.validation("Expected an array of Paprika recipes.") }
        var builder = Builder(household: household)
        for json in array { try builder.append(json) }
        return builder.library
    }

    struct Builder {
        let household: Household
        private var categories: [String: RecipeCategory] = [:]
        private var recipes: [Recipe] = []
        private var assets: [String: Data] = [:]
        private var warnings: [String] = []
        private var entryCount = 0

        init(household: Household) { self.household = household }

        var library: ImportedLibrary {
            ImportedLibrary(
                recipes: recipes,
                categories: categories.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending },
                photoDataByHash: assets, warnings: warnings
            )
        }

        mutating func append(_ json: [String: Any]) throws {
            entryCount += 1
            let categoryIDs = (json["categories"] as? [String] ?? []).map { name in
                if let category = categories[name] { return category.id }
                let category = RecipeCategory(id: stableUUID("category:\(name)"), householdID: household.id, name: name)
                categories[name] = category
                return category.id
            }
            let name = string(json, "name").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { warnings.append("Recipe \(entryCount) has no name and was skipped."); return }
            let raw = try JSONSerialization.data(withJSONObject: json, options: [.sortedKeys])
            var photos: [PhotoReference] = []
            if let encoded = json["photo_data"] as? String, let data = Data(base64Encoded: encoded), data.starts(with: [0xFF, 0xD8, 0xFF]) {
                let hash = sha256(data); assets[hash] = data
                photos.append(PhotoReference(assetHash: hash, originalFilename: json["photo"] as? String, role: .primary))
            } else if json["photo_data"] is String { warnings.append("\(name): invalid primary JPEG.") }
            for photo in json["photos"] as? [[String: Any]] ?? [] {
                guard let encoded = photo["data"] as? String, let data = Data(base64Encoded: encoded), data.starts(with: [0xFF, 0xD8, 0xFF]) else {
                    warnings.append("\(name): invalid additional JPEG."); continue
                }
                let hash = sha256(data); assets[hash] = data
                photos.append(PhotoReference(assetHash: hash, caption: photo["name"] as? String ?? "", originalFilename: photo["filename"] as? String, role: .additional))
            }
            let sourceURL = URL(string: string(json, "source_url"))
            let rawExternalID = string(json, "uid").trimmingCharacters(in: .whitespacesAndNewlines)
            let externalID = rawExternalID.isEmpty ? nil : rawExternalID
            let recipeID = externalID.map { stableUUID("paprika:\($0)") }
                ?? stableUUID("paprika-fallback:\(sha256(raw))")
            let recipe = Recipe(
                id: recipeID, householdID: household.id, name: name,
                descriptionText: string(json, "description"), rawIngredients: string(json, "ingredients"),
                directions: RecipeDirectionFormatting.withBlankLines(string(json, "directions")), notes: string(json, "notes"),
                nutritionText: string(json, "nutritional_info"), servingsText: string(json, "servings"),
                prepTimeText: string(json, "prep_time"), cookTimeText: string(json, "cook_time"),
                totalTimeText: string(json, "total_time"), difficultyText: string(json, "difficulty"),
                rating: json["rating"] as? Int ?? 0, sourceName: string(json, "source"), sourceURL: sourceURL,
                categoryIDs: categoryIDs, photos: photos,
                createdAt: parseDate(json["created"]) ?? .now, externalID: externalID, originalJSON: raw
            )
            recipes.append(recipe)
        }
    }

    private static func string(_ object: [String: Any], _ key: String) -> String { object[key] as? String ?? "" }
    private static func parseDate(_ value: Any?) -> Date? {
        guard let value = value as? String else { return nil }
        let formatter = ISO8601DateFormatter(); if let date = formatter.date(from: value) { return date }
        for format in ["yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd'T'HH:mm:ssZZZZZ"] {
            let parser = DateFormatter(); parser.locale = Locale(identifier: "en_US_POSIX"); parser.dateFormat = format
            if let date = parser.date(from: value) { return date }
        }
        return nil
    }
}

public enum PlainTextRecipeParser {
    public static func parse(_ text: String, householdID: EntityID, sourceURL: URL? = nil) -> Recipe {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.components(separatedBy: "\n")
        let titleIndex = lines.firstIndex { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        let title = titleIndex.map { lines[$0].trimmingCharacters(in: .whitespaces) } ?? "Importiertes Rezept"
        enum Section { case unknown, ingredients, directions, notes }
        var section = Section.unknown; var ingredients: [String] = []; var directions: [String] = []; var notes: [String] = []
        for raw in titleIndex.map({ lines.dropFirst($0 + 1) }) ?? lines[...] {
            let line = raw.trimmingCharacters(in: .whitespaces)
            let marker = line.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ":"))
            if ["zutaten", "ingredients"].contains(marker) { section = .ingredients; continue }
            if ["zubereitung", "anleitung", "directions", "instructions"].contains(marker) { section = .directions; continue }
            if ["notizen", "notes"].contains(marker) { section = .notes; continue }
            switch section { case .ingredients: ingredients.append(raw); case .directions: directions.append(raw); default: notes.append(raw) }
        }
        return Recipe(householdID: householdID, name: title, rawIngredients: ingredients.joined(separator: "\n"),
                      directions: RecipeDirectionFormatting.withBlankLines(directions.joined(separator: "\n")), notes: notes.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines),
                      sourceURL: sourceURL)
    }
}

public struct ClipboardRecipeDraft: Identifiable, Sendable {
    public var id: EntityID { recipe.id }
    public var recipe: Recipe
    public let imageURL: URL?
}

public enum RecipeYieldText {
    /// Older URL imports joined the bare count and its labelled equivalent with ", ".
    public static func removingRepeatedCount(_ text: String) -> String {
        text.replacingOccurrences(
            of: #"(?i)^([0-9]+(?:[.,][0-9]+)?), (\1\s+(?:portions?|portionen|portion\(en\)|servings?))$"#,
            with: "$2", options: .regularExpression
        )
    }

    /// A recipe yield whose count can follow the cooking-time scale.
    public struct Scaled: Equatable, Sendable {
        public var lower: Double
        public var upper: Double?
        /// `nil` when the yield counts servings or portions, so the app supplies its own
        /// localized word. Otherwise the authored text after the count, kept verbatim.
        public var label: String?

        public var isSingular: Bool { upper == nil && abs(lower - 1) < 0.000_000_1 }
    }

    /// Scales the leading count of a yield such as "4 servings", "Serves 4", "12 pancakes"
    /// or "12–16 cookies". Returns `nil` when the text has no leading count, or when the
    /// rest of it contains another number ("4 servings (about 2 cups)"), because scaling
    /// only the first number would be wrong.
    public static func scaled(_ text: String, by multiplier: Double) -> Scaled? {
        let trimmed = removingRepeatedCount(text.trimmingCharacters(in: .whitespacesAndNewlines))
        let count = #"([0-9]+(?:[.,][0-9]+)?)(?:\s*[-–—]\s*([0-9]+(?:[.,][0-9]+)?))?"#
        let servings = #"(?i)^(?:(?:servings?|serves|portions?|portionen|portion\(en\))\s*:?[ ]*)?"#
            + count + #"\s*,?\s*(?:servings?|portions?|portionen|portion\(en\))?$"#
        let labelled = "^" + count + #"\s+(\p{L}[^0-9]*)$"#
        if let match = match(servings, in: trimmed) {
            return scaled(match, in: trimmed, multiplier: multiplier, labelGroup: nil)
        }
        if let match = match(labelled, in: trimmed) {
            return scaled(match, in: trimmed, multiplier: multiplier, labelGroup: 3)
        }
        return nil
    }

    private static func match(_ pattern: String, in text: String) -> NSTextCheckingResult? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        return regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text))
    }

    private static func scaled(
        _ match: NSTextCheckingResult, in text: String, multiplier: Double, labelGroup: Int?
    ) -> Scaled? {
        func number(_ group: Int) -> Double? {
            guard let range = Range(match.range(at: group), in: text) else { return nil }
            return Double(text[range].replacingOccurrences(of: ",", with: "."))
        }
        guard let lower = number(1) else { return nil }
        let label = labelGroup
            .flatMap { Range(match.range(at: $0), in: text) }
            .map { text[$0].trimmingCharacters(in: .whitespaces) }
        return Scaled(lower: lower * multiplier, upper: number(2).map { $0 * multiplier }, label: label)
    }
}

public enum JSONLDRecipeParser {
    public static func recipes(in html: String, householdID: EntityID, sourceURL: URL) throws -> [ClipboardRecipeDraft] {
        let pattern = #"(?is)<script[^>]+type\s*=\s*[\"']application/ld\+json[\"'][^>]*>(.*?)</script>"#
        let regex = try NSRegularExpression(pattern: pattern)
        let ns = html as NSString
        var objects: [[String: Any]] = []
        var imagesByID: [URL: URL] = [:]
        for match in regex.matches(in: html, range: NSRange(location: 0, length: ns.length)) where match.numberOfRanges > 1 {
            let payload = ns.substring(with: match.range(at: 1)).data(using: .utf8) ?? Data()
            guard let root = try? JSONSerialization.jsonObject(with: payload) else { continue }
            collectNodes(root, sourceURL: sourceURL, recipes: &objects, imagesByID: &imagesByID)
        }
        return objects.compactMap { object in
            guard let name = object["name"] as? String, !name.isEmpty else { return nil }
            let ingredients = (object["recipeIngredient"] as? [String] ?? []).joined(separator: "\n")
            let directions = RecipeDirectionFormatting.withBlankLines(instructionText(object["recipeInstructions"]))
            let candidates = object["image"] as? [Any] ?? [object["image"]].compactMap { $0 }
            let imageURL = candidates.lazy.compactMap { candidate -> URL? in
                if let path = candidate as? String { return resolvedURL(path, relativeTo: sourceURL) }
                guard let image = candidate as? [String: Any] else { return nil }
                return imageLocation(image, sourceURL: sourceURL)
                    ?? resolvedURL(image["@id"], relativeTo: sourceURL).flatMap { imagesByID[$0] }
            }.first
            let recipe = Recipe(householdID: householdID, name: name,
                          rawIngredients: ingredients, directions: directions, servingsText: recipeYield(object["recipeYield"]),
                          prepTimeText: RecipeDurationFormatting.storageText(object["prepTime"] as? String ?? ""),
                          cookTimeText: RecipeDurationFormatting.storageText(object["cookTime"] as? String ?? ""),
                          totalTimeText: RecipeDurationFormatting.storageText(object["totalTime"] as? String ?? ""), sourceName: sourceURL.host ?? "",
                          sourceURL: sourceURL)
            return ClipboardRecipeDraft(recipe: recipe, imageURL: imageURL)
        }
    }

    private static func resolvedURL(_ value: Any?, relativeTo sourceURL: URL) -> URL? {
        guard let path = value as? String, !path.isEmpty else { return nil }
        return URL(string: path, relativeTo: sourceURL)?.absoluteURL
    }

    private static func imageLocation(_ image: [String: Any], sourceURL: URL) -> URL? {
        resolvedURL(image["contentUrl"], relativeTo: sourceURL) ?? resolvedURL(image["url"], relativeTo: sourceURL)
    }

    private static func collectNodes(_ value: Any, sourceURL: URL, recipes: inout [[String: Any]], imagesByID: inout [URL: URL]) {
        if let array = value as? [Any] {
            for child in array {
                collectNodes(child, sourceURL: sourceURL, recipes: &recipes, imagesByID: &imagesByID)
            }
            return
        }
        guard let object = value as? [String: Any] else { return }
        let types = object["@type"] as? [String] ?? [object["@type"] as? String].compactMap { $0 }
        if types.contains(where: { $0.caseInsensitiveCompare("Recipe") == .orderedSame }) { recipes.append(object) }
        if types.contains(where: { $0.caseInsensitiveCompare("ImageObject") == .orderedSame }),
           let id = resolvedURL(object["@id"], relativeTo: sourceURL),
           let location = imageLocation(object, sourceURL: sourceURL) {
            imagesByID[id] = location
        }
        if let graph = object["@graph"] {
            collectNodes(graph, sourceURL: sourceURL, recipes: &recipes, imagesByID: &imagesByID)
        }
    }

    private static func instructionText(_ value: Any?) -> String {
        if let value = value as? String { return value }
        if let values = value as? [Any] {
            return values.map(instructionText).filter { !$0.isEmpty }.joined(separator: "\n")
        }
        guard let object = value as? [String: Any] else { return "" }
        if let text = object["text"] as? String { return text }
        return instructionText(object["itemListElement"])
    }

    private static func recipeYield(_ value: Any?) -> String {
        if let value = value as? String { return value }
        if let values = value as? [String] { return RecipeYieldText.removingRepeatedCount(values.joined(separator: ", ")) }
        return ""
    }
}

public actor ClipboardImportService {
    private let httpClient = PublicHTTPClient()

    public init() {}

    public func prepare(_ input: String, householdID: EntityID) async throws -> [ClipboardRecipeDraft] {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw DomainError.validation("Paste a URL or recipe text.") }
        if let url = URL(string: trimmed), ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.absoluteString == trimmed {
            let data = try await httpClient.fetch(
                url,
                maximumBytes: 5_000_000,
                tooLargeMessage: "Recipe page exceeds 5 MB.",
                unreadableMessage: "The recipe page could not be read."
            )
            guard let html = String(data: data, encoding: .utf8) else {
                throw DomainError.validation("The recipe page could not be read.")
            }
            let values = try JSONLDRecipeParser.recipes(in: html, householdID: householdID, sourceURL: url)
            guard !values.isEmpty else { throw DomainError.unsupported("No supported recipe data was found. Paste the recipe text instead.") }
            return values
        }
        guard trimmed.count <= 100_000 else { throw DomainError.validation("Pasted text exceeds 100,000 characters.") }
        return [ClipboardRecipeDraft(recipe: PlainTextRecipeParser.parse(trimmed, householdID: householdID), imageURL: nil)]
    }

    public func previewImageData(from url: URL) async throws -> Data {
        let data = try await httpClient.fetch(
            url,
            maximumBytes: 20_000_000,
            tooLargeMessage: "Recipe image exceeds 20 MB.",
            unreadableMessage: "A recipe image could not be downloaded."
        )
        try validateJPEGData(data)
        return data
    }
}

public func sha256(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }

func stableUUID(_ value: String) -> UUID {
    let bytes = Array(SHA256.hash(data: Data(value.utf8)).prefix(16))
    let tuple: uuid_t = (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7], bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15])
    return UUID(uuid: tuple)
}
