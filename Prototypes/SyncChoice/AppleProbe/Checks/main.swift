import CoreData
import Foundation

let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString)
defer { try? FileManager.default.removeItem(at: dir) }
let id = try autoreleasepool {
    let store = try ProbeStore(directory: dir, cloud: false)
    let recipe = try store.seed()
    try store.addMilk(to: recipe)
    try store.addMilk(to: recipe)
    return recipe.value(forKey: "id") as! String
}
let reopened = try ProbeStore(directory: dir, cloud: false)
let recipes = try reopened.recipes(in: reopened.owner)
precondition(recipes.count == 1)
let recipe = recipes[0]
precondition(recipe.value(forKey: "id") as? String == id)
precondition(recipe.value(forKey: "photo") as? Data == ProbeStore.fixture)
let additions = recipe.value(forKey: "additions") as! Set<NSManagedObject>
precondition(Set(additions.compactMap { $0.value(forKey: "id") as? String }).count == 2)
let shared = try reopened.recipes(in: reopened.participant)
precondition(shared.isEmpty)
print("PASS: reopened two stores, stable recipe ID and photo bytes, two independent additions, no private rows in participant store.")
