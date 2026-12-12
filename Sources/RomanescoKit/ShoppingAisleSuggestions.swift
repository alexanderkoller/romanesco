import Foundation

/// Chooses the shopping category for a new item.
///
/// 1. The category of the newest earlier item for the same ingredient wins. Earlier
///    items include purchased and deleted ones, so the choice is durable, synced and
///    backup-safe without a second source of truth.
/// 2. Otherwise a small German/English keyword table supplies a sensible default.
/// 3. Otherwise the item goes to `.other`.
///
/// "Same ingredient" ignores amounts, units, preparation notes after a comma or in
/// parentheses, common preparation adjectives and simple plural endings, so
/// "2 Zwiebeln, gewürfelt" and a manual "Zwiebel" share their category.
public enum ShoppingAisleSuggestion {
    public struct Occurrence: Sendable {
        public var text: String
        public var aisle: Aisle
        public var updatedAt: Date

        public init(text: String, aisle: Aisle, updatedAt: Date) {
            self.text = text
            self.aisle = aisle
            self.updatedAt = updatedAt
        }
    }

    public static func preferredAisle(for text: String, history: some Sequence<Occurrence>) -> Aisle {
        History(history).preferredAisle(for: text)
    }

    /// The shopping history indexed by match key, so each earlier item is parsed once
    /// per repository operation instead of once per added line. The history grows
    /// without bound because it includes tombstones.
    public struct History {
        private var newestByKey: [String: Occurrence] = [:]
        private var newestByHead: [String: Occurrence] = [:]

        public init(_ occurrences: some Sequence<Occurrence>) {
            for occurrence in occurrences { record(occurrence) }
        }

        /// Adds an item created during the same operation, so a later line of one
        /// batch sees an earlier one exactly as a separate add would.
        public mutating func record(_ occurrence: Occurrence) {
            let key = ShoppingAisleSuggestion.matchKey(occurrence.text)
            guard !key.isEmpty else { return }
            Self.keepNewest(occurrence, in: &newestByKey, key: key)
            if let head = Self.head(of: key) { Self.keepNewest(occurrence, in: &newestByHead, key: head) }
        }

        public func preferredAisle(for text: String) -> Aisle {
            let key = ShoppingAisleSuggestion.matchKey(text)
            let keyword = ShoppingAisleSuggestion.keywordAisle(for: text)
            if !key.isEmpty {
                let exact = newestByKey[key]
                // `.other` is also what an unrecognised item got automatically, so a
                // remembered `.other` must not hide a confident keyword match.
                if let exact, exact.aisle != .other || keyword == nil { return exact.aisle }
                // A shared head noun ("rote Zwiebel" ~ "Zwiebel") is weaker evidence than a
                // keyword: "Kokosmilch" must not inherit the dairy aisle of "Milch". It is
                // consulted only without an exact match, so the head index never needs to
                // exclude the exact key.
                if exact == nil, keyword == nil, let head = Self.head(of: key), let headNoun = newestByHead[head] {
                    return headNoun.aisle
                }
            }
            return keyword ?? .other
        }

        private static func head(of key: String) -> String? {
            guard let head = key.split(separator: " ").last.map(String.init), head.count >= 3 else { return nil }
            return head
        }

        private static func keepNewest(_ occurrence: Occurrence, in index: inout [String: Occurrence], key: String) {
            if index[key].map({ occurrence.updatedAt > $0.updatedAt }) ?? true { index[key] = occurrence }
        }
    }

    /// The comparison key for "same ingredient".
    public static func matchKey(_ text: String) -> String {
        let ingredient = ingredientText(text)
        let words = IngredientMeasurementParser.normalizeIngredientIdentity(ingredient)
            .split(separator: " ")
            .map(String.init)
            .filter { !descriptorWords.contains($0) && $0.rangeOfCharacter(from: .decimalDigits) == nil }
        return words.map(stem).joined(separator: " ")
    }

    /// The default category for an ingredient nobody has categorised yet. The longest
    /// matching keyword wins, so "Kokosmilch" is pantry although it contains "milch".
    public static func keywordAisle(for text: String) -> Aisle? {
        let tokens = IngredientMeasurementParser.normalizeIngredientIdentity(ingredientText(text))
            .split(separator: " ")
            .map(String.init)
        guard !tokens.isEmpty else { return nil }
        var best: (length: Int, aisle: Aisle)?
        for (aisle, keywords) in keywordTable {
            for keyword in keywords {
                let matches = keyword.count >= 4
                    ? tokens.contains { $0.contains(keyword) }
                    : tokens.contains(keyword)
                if matches, keyword.count > (best?.length ?? 0) { best = (keyword.count, aisle) }
            }
        }
        return best?.aisle
    }

    /// Strips amount, unit and preparation notes, keeping the ingredient words.
    private static func ingredientText(_ text: String) -> String {
        var value = IngredientMeasurementParser.parse(text)?.ingredientText ?? text
        if let cut = value.firstIndex(where: { $0 == "," || $0 == "(" || $0 == ";" }) {
            value = String(value[..<cut])
        }
        let folded = value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
        return folded.replacingOccurrences(
            of: #"^\s*[\d¼½¾⅓⅔.,/]+\s*(g|kg|ml|l|el|tl|stuck|dose|dosen|packung|pkg|bund|prise)?\.?\s+"#,
            with: "",
            options: .regularExpression
        )
    }

    /// Very small plural folding, only for comparing two occurrences.
    private static func stem(_ word: String) -> String {
        guard word.count > 4 else { return word }
        for suffix in ["en", "es", "n", "s", "e"] where word.hasSuffix(suffix) {
            return String(word.dropLast(suffix.count))
        }
        return word
    }

    private static let descriptorWords: Set<String> = [
        "frisch", "frische", "frischer", "frischen", "fresh",
        "gehackt", "gehackte", "gehackter", "chopped", "minced", "diced", "sliced",
        "gewurfelt", "gewurfelte", "geschnitten", "gerieben", "geriebener", "geriebene", "grated",
        "fein", "feine", "grob", "grobe", "klein", "kleine", "kleiner", "gross", "grosse", "grosser",
        "small", "large", "medium", "mittelgross", "mittelgrosse",
        "etwas", "evtl", "optional", "ca", "about", "some", "of",
        "und", "oder", "and", "or"
    ]

    /// Folded (lower-case, no diacritics) keywords. Keywords of four or more letters
    /// also match inside German compounds ("vollmilch"); shorter ones only whole words.
    private static let keywordTable: [(Aisle, [String])] = [
        (.produce, [
            "apfel", "birne", "banane", "zitrone", "limette", "orange", "beere", "traube", "tomate",
            "gurke", "zwiebel", "schalotte", "knoblauch", "karotte", "mohre", "kartoffel", "salat",
            "spinat", "brokkoli", "blumenkohl", "zucchini", "aubergine", "kurbis", "lauch", "porree",
            "sellerie", "petersilie", "basilikum", "koriander", "schnittlauch", "dill", "minze",
            "ingwer", "avocado", "pilz", "champignon", "kohl", "fenchel", "radieschen", "rucola",
            "mango", "ananas", "kiwi", "pfirsich", "kirsche", "paprika", "spargel", "rhabarber", "bell",
            "romanesco", "thymian", "rosmarin", "salbei", "zwetschge", "pflaume",
            "apple", "pear", "banana", "lemon", "lime", "berry", "berries", "grape", "tomato",
            "cucumber", "onion", "shallot", "garlic", "carrot", "potato", "lettuce", "spinach",
            "broccoli", "cauliflower", "eggplant", "pumpkin", "squash", "leek", "celery", "parsley",
            "basil", "cilantro", "chive", "mint", "ginger", "mushroom", "cabbage", "kale", "scallion",
            "asparagus", "peach", "cherry", "cherries"
        ]),
        (.bakery, [
            "brot", "brotchen", "semmel", "baguette", "toast", "croissant", "brezel", "ciabatta",
            "bread", "bagel", "bun", "buns"
        ]),
        (.dairy, [
            "milch", "joghurt", "jogurt", "kase", "kaese", "quark", "sahne", "butter", "schmand",
            "fraiche", "mascarpone", "mozzarella", "parmesan", "feta", "ricotta", "ei", "eier",
            "milk", "yogurt", "yoghurt", "cheese", "cream", "egg", "eggs"
        ]),
        (.meatFish, [
            "fleisch", "rind", "schwein", "hahnchen", "huhn", "huhner", "pute", "lachs", "fisch",
            "garnele", "speck", "schinken", "wurst", "salami", "lamm", "steak", "filet",
            "chicken", "beef", "pork", "turkey", "salmon", "fish", "shrimp", "prawn", "bacon", "ham",
            "sausage", "lamb"
        ]),
        (.chilled, ["tofu", "blatterteig", "pizzateig", "hummus", "gnocchi"]),
        (.frozen, ["tiefkuhl", "tk", "frozen"]),
        (.pantry, [
            "mehl", "zucker", "salz", "pfeffer", "reis", "nudel", "pasta", "spaghetti", "linse",
            "bohne", "kichererbse", "olivenol", "sonnenblumenol", "rapsol", "sesamol", "ol", "essig",
            "honig", "senf", "ketchup", "bruhe", "bouillon", "gewurz", "zimt", "paprikapulver",
            "edelsuss", "curry", "backpulver", "natron", "vanille", "schokolade", "kakao", "nuss",
            "mandel", "haferflocken", "tomatenmark", "passata", "passiert", "dosentomate",
            "kokosmilch", "erdnussbutter", "tahin", "tahini", "thunfisch", "fischsauce", "sojasauce", "sojasosse", "hefe",
            "flour", "sugar", "salt", "pepper", "rice", "noodle", "lentil", "bean", "chickpea",
            "oil", "vinegar", "honey", "mustard", "broth", "stock", "spice", "cinnamon", "cumin",
            "vanilla", "chocolate", "cocoa", "almond", "oats", "peanut", "tuna", "yeast"
        ]),
        (.beverages, [
            "wasser", "saft", "orangensaft", "apfelsaft", "bier", "wein", "sprudel", "limonade", "cola", "kaffee", "tee",
            "water", "juice", "beer", "wine", "coffee", "tea"
        ]),
        (.drugstore, ["zahnpasta", "shampoo", "duschgel", "seife", "deo", "toothpaste", "soap"]),
        (.household, [
            "kuchenrolle", "spulmittel", "mullbeutel", "alufolie", "backpapier", "frischhaltefolie",
            "schwamm", "waschmittel", "kaffeefilter", "teebeutel", "detergent"
        ])
    ]
}
