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

        func component(_ index: Int) -> Int? {
            guard match.range(at: index).location != NSNotFound,
                  let range = Range(match.range(at: index), in: trimmed) else { return nil }
            return Int(trimmed[range])
        }

        let days = component(1)
        let hours = component(2)
        let minutes = component(3)
        let seconds = component(4)
        guard days != nil || hours != nil || minutes != nil || seconds != nil else { return nil }
        return TimeInterval((days ?? 0) * 86_400 + (hours ?? 0) * 3_600 + (minutes ?? 0) * 60 + (seconds ?? 0))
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
        let categoryNames = Set(array.flatMap { $0["categories"] as? [String] ?? [] })
        let categories = categoryNames.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            .map { RecipeCategory(id: stableUUID("category:\($0)"), householdID: household.id, name: $0) }
        let categoryMap = Dictionary(uniqueKeysWithValues: categories.map { ($0.name, $0.id) })
        var assets: [String: Data] = [:]
        var warnings: [String] = []
        var recipes: [Recipe] = []
        for (index, json) in array.enumerated() {
            let name = string(json, "name").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { warnings.append("Recipe \(index + 1) has no name and was skipped."); continue }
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
            let recipe = Recipe(
                id: stableUUID("paprika:\(string(json, "uid"))"), householdID: household.id, name: name,
                descriptionText: string(json, "description"), rawIngredients: string(json, "ingredients"),
                directions: RecipeDirectionFormatting.withBlankLines(string(json, "directions")), notes: string(json, "notes"),
                nutritionText: string(json, "nutritional_info"), servingsText: string(json, "servings"),
                prepTimeText: string(json, "prep_time"), cookTimeText: string(json, "cook_time"),
                totalTimeText: string(json, "total_time"), difficultyText: string(json, "difficulty"),
                rating: json["rating"] as? Int ?? 0, sourceName: string(json, "source"), sourceURL: sourceURL,
                categoryIDs: (json["categories"] as? [String] ?? []).compactMap { categoryMap[$0] }, photos: photos,
                createdAt: parseDate(json["created"]) ?? .now, externalID: string(json, "uid"), originalJSON: raw
            )
            recipes.append(recipe)
        }
        return ImportedLibrary(recipes: recipes, categories: categories, photoDataByHash: assets, warnings: warnings)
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

public enum JSONLDRecipeParser {
    public static func recipes(in html: String, householdID: EntityID, sourceURL: URL) throws -> [Recipe] {
        let pattern = #"(?is)<script[^>]+type\s*=\s*[\"']application/ld\+json[\"'][^>]*>(.*?)</script>"#
        let regex = try NSRegularExpression(pattern: pattern)
        let ns = html as NSString
        var objects: [[String: Any]] = []
        for match in regex.matches(in: html, range: NSRange(location: 0, length: ns.length)) where match.numberOfRanges > 1 {
            let payload = ns.substring(with: match.range(at: 1)).data(using: .utf8) ?? Data()
            guard let root = try? JSONSerialization.jsonObject(with: payload) else { continue }
            collectRecipes(root, into: &objects)
        }
        return objects.compactMap { object in
            guard let name = object["name"] as? String, !name.isEmpty else { return nil }
            let ingredients = (object["recipeIngredient"] as? [String] ?? []).joined(separator: "\n")
            let directions = RecipeDirectionFormatting.withBlankLines(instructionText(object["recipeInstructions"]))
            let imageURL: URL? = {
                if let value = object["image"] as? String { return URL(string: value, relativeTo: sourceURL)?.absoluteURL }
                if let values = object["image"] as? [String], let first = values.first { return URL(string: first, relativeTo: sourceURL)?.absoluteURL }
                if let value = object["image"] as? [String: Any], let url = value["url"] as? String { return URL(string: url, relativeTo: sourceURL)?.absoluteURL }
                return nil
            }()
            return Recipe(householdID: householdID, name: name,
                          rawIngredients: ingredients, directions: directions, servingsText: stringValue(object["recipeYield"]),
                          prepTimeText: RecipeDurationFormatting.storageText(object["prepTime"] as? String ?? ""),
                          cookTimeText: RecipeDurationFormatting.storageText(object["cookTime"] as? String ?? ""),
                          totalTimeText: RecipeDurationFormatting.storageText(object["totalTime"] as? String ?? ""), sourceName: sourceURL.host ?? "",
                          sourceURL: sourceURL, photos: imageURL.map { [PhotoReference(assetHash: "remote:\($0.absoluteString)", originalFilename: $0.lastPathComponent, role: .primary)] } ?? [])
        }
    }

    private static func collectRecipes(_ value: Any, into output: inout [[String: Any]]) {
        if let array = value as? [Any] { for child in array { collectRecipes(child, into: &output) }; return }
        guard let object = value as? [String: Any] else { return }
        let types = object["@type"] as? [String] ?? [object["@type"] as? String].compactMap { $0 }
        if types.contains(where: { $0.caseInsensitiveCompare("Recipe") == .orderedSame }) { output.append(object) }
        if let graph = object["@graph"] { collectRecipes(graph, into: &output) }
    }

    private static func instructionText(_ value: Any?) -> String {
        if let value = value as? String { return value }
        guard let values = value as? [Any] else { return "" }
        return values.compactMap { item -> String? in
            if let text = item as? String { return text }
            guard let object = item as? [String: Any] else { return nil }
            if let text = object["text"] as? String { return text }
            if let children = object["itemListElement"] { return instructionText(children) }
            return nil
        }.joined(separator: "\n")
    }

    private static func stringValue(_ value: Any?) -> String {
        if let value = value as? String { return value }
        if let value = value as? [String] { return value.joined(separator: ", ") }
        return ""
    }
}

public actor ClipboardImportService {
    public init() {}
    public func prepare(_ input: String, householdID: EntityID) async throws -> [Recipe] {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw DomainError.validation("Paste a URL or recipe text.") }
        if let url = URL(string: trimmed), ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.absoluteString == trimmed {
            guard isPublicHost(url.host) else { throw DomainError.validation("Private-network URLs cannot be imported.") }
            var request = URLRequest(url: url); request.timeoutInterval = 30
            let (data, response) = try await URLSession.shared.data(for: request)
            guard data.count <= 5_000_000 else { throw DomainError.validation("Recipe page exceeds 5 MB.") }
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode), let html = String(data: data, encoding: .utf8) else {
                throw DomainError.validation("The recipe page could not be read.")
            }
            let values = try JSONLDRecipeParser.recipes(in: html, householdID: householdID, sourceURL: url)
            guard !values.isEmpty else { throw DomainError.unsupported("No supported recipe data was found. Paste the recipe text instead.") }
            return values
        }
        guard trimmed.count <= 100_000 else { throw DomainError.validation("Pasted text exceeds 100,000 characters.") }
        return [PlainTextRecipeParser.parse(trimmed, householdID: householdID)]
    }

    /// Downloads JSON-LD image references before a recipe is committed so a
    /// `remote:` placeholder can never masquerade as a durable local asset.
    public func materializeRemotePhotos(in input: Recipe) async throws -> (recipe: Recipe, assets: [String: Data]) {
        var recipe = input
        var assets: [String: Data] = [:]
        for index in recipe.photos.indices where recipe.photos[index].assetHash.hasPrefix("remote:") {
            let raw = String(recipe.photos[index].assetHash.dropFirst("remote:".count))
            guard let url = URL(string: raw), ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
                  isPublicHost(url.host) else {
                throw DomainError.validation("A recipe image uses an unsafe URL.")
            }
            var request = URLRequest(url: url); request.timeoutInterval = 30
            let (data, response) = try await URLSession.shared.data(for: request)
            guard data.count <= 20_000_000 else { throw DomainError.validation("Recipe image exceeds 20 MB.") }
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                throw DomainError.validation("A recipe image could not be downloaded.")
            }
            try validateJPEGData(data)
            let hash = sha256(data)
            assets[hash] = data
            recipe.photos[index].assetHash = hash
        }
        return (recipe, assets)
    }

    private func isPublicHost(_ host: String?) -> Bool {
        guard let host = host?.lowercased(), !host.isEmpty else { return false }
        if host == "localhost" || host.hasSuffix(".local") { return false }
        let blocked = ["10.", "127.", "169.254.", "192.168."]
        if blocked.contains(where: host.hasPrefix) { return false }
        if host.hasPrefix("172."), let second = Int(host.split(separator: ".").dropFirst().first ?? ""), (16...31).contains(second) { return false }
        return true
    }
}

public func sha256(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }

private func stableUUID(_ value: String) -> UUID {
    let bytes = Array(SHA256.hash(data: Data(value.utf8)).prefix(16))
    let tuple: uuid_t = (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7], bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15])
    return UUID(uuid: tuple)
}
