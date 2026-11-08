import SwiftUI
import SaffronKit

struct ClipboardImportView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var candidates: [Recipe] = []
    @State private var reviewing: Recipe?
    @State private var loading = false
    var body: some View {
        NavigationStack {
            Form {
                Section("URL oder Rezepttext") {
                    TextEditor(text: $text).frame(minHeight: 220).accessibilityIdentifier("clipboardImport.text")
                    PasteButton(payloadType: String.self) { values in if let value = values.first { text = value } }
                }
                if !candidates.isEmpty { Section("Gefundene Rezepte") { ForEach(candidates) { value in Button(value.name) { reviewing = value } } } }
            }
            .saffronScrollableBackground()
            .navigationTitle("Importieren")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }; ToolbarItem(placement: .confirmationAction) { Button(loading ? "Analysiere…" : "Analysieren") { loading = true; Task { candidates = await model.importClipboard(text); loading = false; if candidates.count == 1 { reviewing = candidates[0] } } }.disabled(loading || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty).accessibilityIdentifier("clipboardImport.analyze") } }
            .sheet(item: $reviewing) { recipe in ImportReviewView(recipe: recipe, closeAll: { dismiss() }) }
        }
    }
}

struct ImportReviewView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State var recipe: Recipe
    let closeAll: () -> Void
    var body: some View {
        NavigationStack {
            Form {
                Section("Prüfen") { TextField("Name", text: $recipe.name); TextField("Beschreibung", text: $recipe.descriptionText, axis: .vertical) }
                Section("Zutaten") { TextEditor(text: $recipe.rawIngredients).frame(minHeight: 140) }
                Section("Zubereitung") { TextEditor(text: $recipe.directions).frame(minHeight: 180) }
                if let source = recipe.sourceURL { Section("Quelle") { Text(source.absoluteString).font(.footnote).textSelection(.enabled) } }
            }.saffronScrollableBackground().navigationTitle("Import prüfen")
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Zurück") { dismiss() } }; ToolbarItem(placement: .confirmationAction) { Button("Sichern") { Task { if await model.save(recipe, expectedRevision: nil) { dismiss(); closeAll() } } }.disabled(recipe.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) } }
        }
    }
}

struct CategoryListView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var newName = ""
    @State private var editing: RecipeCategory?
    var body: some View {
        NavigationStack {
            List {
                Section { HStack { TextField("Neue Kategorie", text: $newName); Button("Hinzufügen") { add() }.disabled(newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) } }
                Section { ForEach(model.categories) { value in
                    Button { editing = value } label: {
                        HStack { Text(value.name).foregroundStyle(.primary); Spacer(); Image(systemName: "pencil").foregroundStyle(.secondary) }
                    }
                    .swipeActions { Button(role: .destructive) { Task { await model.delete(value) } } label: { Label("Löschen", systemImage: "trash") } }
                } }
            }.saffronScrollableBackground().navigationTitle("Kategorien").toolbar { Button("Fertig") { dismiss() } }
                .sheet(item: $editing) { CategoryEditorView(category: $0) }
        }
    }
    private func add() { guard let household = model.household else { return }; let value = RecipeCategory(householdID: household.id, name: newName); newName = ""; Task { await model.save(value) } }
}

struct RecipeCategoryPicker: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @Binding var selection: [EntityID]
    @State private var newName = ""
    @State private var editing: RecipeCategory?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        TextField("Neue Rezeptkategorie", text: $newName)
                            .accessibilityIdentifier("recipeCategories.newName")
                        Button("Hinzufügen") { addAndSelect() }
                            .disabled(newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                } footer: {
                    Text("Rezeptkategorien ordnen deine Sammlung. Einkaufskategorien werden separat verwaltet.")
                }
                Section("Rezept zuordnen") {
                    if model.categories.isEmpty {
                        ContentUnavailableView("Noch keine Kategorien", systemImage: "tag", description: Text("Lege oben die erste Kategorie an."))
                    }
                    ForEach(model.categories) { category in
                        HStack {
                            Button { toggle(category.id) } label: {
                                Label(category.name, systemImage: selection.contains(category.id) ? "checkmark.circle.fill" : "circle")
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            Button { editing = category } label: { Image(systemName: "pencil").foregroundStyle(.secondary) }
                                .accessibilityLabel("\(category.name) umbenennen")
                        }
                    }
                }
            }
            .saffronScrollableBackground()
            .navigationTitle("Rezeptkategorien")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } } }
            .sheet(item: $editing) { CategoryEditorView(category: $0) }
        }
    }

    private func toggle(_ id: EntityID) {
        if selection.contains(id) { selection.removeAll { $0 == id } }
        else { selection.append(id) }
    }

    private func addAndSelect() {
        guard let household = model.household else { return }
        let category = RecipeCategory(householdID: household.id, name: newName)
        newName = ""
        selection.append(category.id)
        Task { await model.save(category) }
    }
}

private struct CategoryEditorView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State var category: RecipeCategory

    var body: some View {
        NavigationStack {
            Form { TextField("Name", text: $category.name).accessibilityIdentifier("categoryEditor.name") }
                .saffronScrollableBackground()
                .navigationTitle("Kategorie umbenennen")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Sichern") { Task { await model.save(category); dismiss() } }
                            .disabled(category.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
        }
    }
}
