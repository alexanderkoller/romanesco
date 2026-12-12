import Foundation
import RomanescoKit

// Usage: ShowcaseGenerator <recipes.json> <photo folder> <output folder> <week start YYYY-MM-DD>
// Writes <output folder>/Ensembles/collection.sqlite, the store a fresh app install opens.

struct Library: Decodable {
    struct Dish: Decodable {
        var name: String
        var photo: String?
        var categories: [String]
        var servings: String
        var prep: String
        var cook: String
        var rating: Int
        var source: String
        var ingredients: [String]
        var steps: [String]
        var notes: String
    }
    struct PlannedMeal: Decodable { var day: Int; var dish: String }
    var household: String
    var categories: [String]
    var dishes: [Dish]
    var weekPlan: [PlannedMeal]
    var shoppingDishes: [String]
    var skipOnShoppingList: [String]
    var manualShoppingItems: [String]
    var purchasedShoppingItems: [String]
    /// Ingredient word → aisle, for items the app's keyword table misplaces or does not place.
    var aisleOverrides: [String: String]?
}

struct Credit { var photographer: String }

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("showcase: \(message)\n".utf8))
    exit(1)
}

let arguments = CommandLine.arguments
guard arguments.count == 5 else { fail("usage: ShowcaseGenerator <recipes.json> <photos> <output> <YYYY-MM-DD>") }
let libraryURL = URL(fileURLWithPath: arguments[1])
let photos = URL(fileURLWithPath: arguments[2], isDirectory: true)
let output = URL(fileURLWithPath: arguments[3], isDirectory: true)
let dateParts = arguments[4].split(separator: "-").compactMap { Int($0) }
guard dateParts.count == 3, let weekStart = try? LocalDate(year: dateParts[0], month: dateParts[1], day: dateParts[2]) else {
    fail("bad week start \(arguments[4])")
}

let library = try JSONDecoder().decode(Library.self, from: Data(contentsOf: libraryURL))
let credits: [String: String] = {
    // CREDITS.md rows look like: | slug | Photographer | https://unsplash.com/photos/… |
    guard let text = try? String(contentsOf: photos.appendingPathComponent("CREDITS.md"), encoding: .utf8) else { return [:] }
    var result: [String: String] = [:]
    for line in text.split(separator: "\n") {
        let cells = line.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        if cells.count >= 3, !cells[0].hasPrefix("-"), cells[0] != "Photo" { result[cells[0]] = cells[1] }
    }
    return result
}()

let aisles: [String: Aisle] = [
    "produce": .produce, "bakery": .bakery, "dairy": .dairy, "meatFish": .meatFish, "chilled": .chilled,
    "frozen": .frozen, "pantry": .pantry, "beverages": .beverages, "drugstore": .drugstore,
    "household": .household
]

try? FileManager.default.removeItem(at: output)
let repository = try CoreDataRecipeRepository(storeURL: output.appendingPathComponent("Ensembles/collection.sqlite"))
let household = try await repository.createHousehold(name: library.household)

var categoryIDs: [String: EntityID] = [:]
for name in library.categories {
    let category = try await repository.saveCategory(
        RecipeCategory(householdID: household.id, name: name, sortPosition: Int64(categoryIDs.count)))
    categoryIDs[name] = category.id
}

var recipes: [String: Recipe] = [:]
let now = Date()
for (index, dish) in library.dishes.enumerated() {
    for name in dish.categories where categoryIDs[name] == nil { fail("\(dish.name): unknown category \(name)") }
    var photoReferences: [PhotoReference] = []
    if let slug = dish.photo {
        let file = photos.appendingPathComponent("\(slug).jpg")
        guard let data = try? Data(contentsOf: file) else { fail("missing photo \(file.path)") }
        let hash = try await repository.saveJPEG(data)
        let caption = credits[slug].map { "Photo: \($0) / Unsplash" } ?? ""
        photoReferences = [PhotoReference(assetHash: hash, caption: caption, originalFilename: "\(slug).jpg", role: .primary)]
    }
    // Spread creation dates so "recently added" orderings look natural.
    let created = now.addingTimeInterval(-Double(index) * 86_400 * 3)
    let recipe = Recipe(
        householdID: household.id,
        name: dish.name,
        rawIngredients: dish.ingredients.joined(separator: "\n"),
        directions: dish.steps.joined(separator: "\n\n"),
        notes: dish.notes,
        servingsText: dish.servings,
        prepTimeText: dish.prep,
        cookTimeText: dish.cook,
        rating: dish.rating,
        sourceName: dish.source,
        categoryIDs: dish.categories.compactMap { categoryIDs[$0] },
        photos: photoReferences,
        createdAt: created,
        updatedAt: created
    )
    recipes[dish.name] = try await repository.saveRecipe(recipe, expectedRevision: nil)
}

let calendar = Calendar.current
let start = weekStart.date(in: calendar)
var positions: [Int: Int64] = [:]
for entry in library.weekPlan {
    guard let recipe = recipes[entry.dish] else { fail("week plan names unknown dish \(entry.dish)") }
    let day = calendar.date(byAdding: .day, value: entry.day, to: start)!
    let position = positions[entry.day, default: 0]
    positions[entry.day] = position + 1
    _ = try await repository.saveMeal(
        MealEntry(householdID: household.id, date: LocalDate(day, calendar: calendar), position: position,
                  recipeID: recipe.id, recipeTitleSnapshot: recipe.name, multiplier: 1),
        expectedRevision: nil)
}

for name in library.shoppingDishes {
    guard let recipe = recipes[name] else { fail("shopping list names unknown dish \(name)") }
    let skip = Set(library.skipOnShoppingList.map { $0.lowercased() })
    let selections = recipe.ingredientLines.map {
        IngredientSelection(line: $0, selected: !skip.contains($0.rawText.lowercased()))
    }
    _ = try await repository.addIngredients(recipe: recipe, selections: selections, multiplier: 1, batchID: UUID())
}
for text in library.manualShoppingItems {
    var item = try await repository.addManualShoppingItem(text)
    if library.purchasedShoppingItems.contains(text) {
        item.purchased = true
        _ = try await repository.saveShoppingItem(item)
    }
}

// Correct aisles the app's keyword table misses or gets wrong, then report anything
// still left in "Other".
var stranded: [String] = []
for var item in try await repository.fetchShoppingItems() {
    let text = item.displayText.lowercased()
    if let match = library.aisleOverrides?.first(where: { text.contains($0.key.lowercased()) }) {
        guard let aisle = aisles[match.value] else { fail("unknown aisle \(match.value)") }
        if item.aisle != aisle {
            item.aisle = aisle
            _ = try await repository.saveShoppingItem(item)
        }
    } else if item.aisle == .other {
        stranded.append(item.displayText)
    }
}

let items = try await repository.fetchShoppingItems()
print("showcase: \(recipes.count) recipes, \(library.weekPlan.count) meals, \(items.count) shopping items")
// The per-item list is only for checking aisle assignments: SHOWCASE_VERBOSE=1 prints it.
if ProcessInfo.processInfo.environment["SHOWCASE_VERBOSE"] == "1" {
    for item in items.sorted(by: { $0.aisle.rawValue < $1.aisle.rawValue }) {
        print("  [\(item.aisle.rawValue)] \(item.displayText)")
    }
}
if !stranded.isEmpty { fail("items without an aisle (add aisleOverrides): \(stranded)") }
