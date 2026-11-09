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
                Section {
                    Text("Kopiere die Adresse eines Rezepts im Browser. Saffron liest die Zwischenablage erst, wenn du auf Einfügen tippst.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    PasteButton(payloadType: String.self) { values in
                        guard let value = values.first else { return }
                        analyze(value, openSingleResultDirectly: true)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(loading)
                    .accessibilityLabel("URL aus Zwischenablage einfügen und analysieren")
                    .accessibilityIdentifier("clipboardImport.pasteAndAnalyze")
                    if loading { ProgressView("Rezept wird analysiert …") }
                } header: {
                    Text("URL aus Zwischenablage")
                }
                Section("Oder Rezepttext") {
                    TextEditor(text: $text).frame(minHeight: 150).accessibilityIdentifier("clipboardImport.text")
                    Button(loading ? String(localized: "Analysiere …") : String(localized: "Text analysieren")) { analyze(text) }
                        .disabled(loading || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityIdentifier("clipboardImport.analyze")
                }
                if !candidates.isEmpty { Section("Gefundene Rezepte") { ForEach(candidates) { value in Button(value.name) { reviewing = value } } } }
            }
            .saffronScrollableBackground()
            .navigationTitle("Importieren")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } } }
            .sheet(item: $reviewing) { recipe in
                ImportReviewView(recipe: recipe) { savedID in
                    candidates.removeAll { $0.id == savedID }
                    reviewing = nil
                    if candidates.isEmpty { dismiss() }
                }
            }
        }
    }

    private func analyze(_ input: String, openSingleResultDirectly: Bool = false) {
        guard !loading else { return }
        loading = true
        Task {
            let results = await model.importClipboard(input)
            loading = false
            if openSingleResultDirectly, results.count == 1 {
                candidates = []
                reviewing = results[0]
            } else {
                candidates = results
                if results.count == 1 { reviewing = results[0] }
            }
        }
    }
}

struct ImportReviewView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State var recipe: Recipe
    let onSaved: (EntityID) -> Void
    init(recipe: Recipe, onSaved: @escaping (EntityID) -> Void) {
        var normalized = recipe
        normalized.directions = RecipeDirectionFormatting.withBlankLines(recipe.directions)
        _recipe = State(initialValue: normalized)
        self.onSaved = onSaved
    }
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Rezepttitel", text: $recipe.name)
                        .font(.title2.bold())
                        .accessibilityIdentifier("importReview.title")
                }
                if hasImportImage {
                    Section { ImportPhotoPreview(recipe: recipe) }
                }
                Section("Zutaten") { TextEditor(text: $recipe.rawIngredients).frame(minHeight: 140) }
                Section("Zubereitung") { TextEditor(text: $recipe.directions).frame(minHeight: 180) }
                if let source = recipe.sourceURL { Section("Quelle") { Text(source.absoluteString).font(.footnote).textSelection(.enabled) } }
            }.saffronScrollableBackground().navigationTitle("Import prüfen")
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Zurück") { dismiss() } }; ToolbarItem(placement: .confirmationAction) { Button("Sichern") { Task { if await model.save(recipe, expectedRevision: nil) { let savedID = recipe.id; dismiss(); onSaved(savedID) } } }.disabled(recipe.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty).accessibilityIdentifier("importReview.save") } }
        }
    }

    private var hasImportImage: Bool { !recipe.photos.isEmpty || recipe.primaryImageData != nil }
}

private struct ImportPhotoPreview: View {
    let recipe: Recipe

    private var remoteURL: URL? {
        guard let value = recipe.photos.first(where: { $0.role == .primary }) ?? recipe.photos.first,
              value.assetHash.hasPrefix("remote:") else { return nil }
        return URL(string: String(value.assetHash.dropFirst("remote:".count)))
    }

    var body: some View {
        Group {
            if let remoteURL {
                AsyncImage(url: remoteURL) { phase in
                    switch phase {
                    case .success(let image): image.resizable().scaledToFill()
                    case .failure: ContentUnavailableView("Bild nicht verfügbar", systemImage: "photo.badge.exclamationmark")
                    default: ProgressView("Bild wird geladen …")
                    }
                }
            } else {
                RecipeImage(recipe: recipe)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 220)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .accessibilityIdentifier("importReview.photo")
    }
}

struct CategoryListView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var newName = ""
    @State private var editing: RecipeCategory?
    @State private var pendingDelete: RecipeCategory?
    var body: some View {
        NavigationStack {
            List {
                Section { HStack { TextField("Neue Kategorie", text: $newName).accessibilityIdentifier("categories.newName"); Button("Hinzufügen") { add() }.disabled(newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty).accessibilityIdentifier("categories.add") } }
                Section { ForEach(model.categories) { value in
                    Button { editing = value } label: {
                        HStack { Text(value.name).foregroundStyle(.primary); Spacer(); Image(systemName: "pencil").foregroundStyle(.secondary) }
                    }
                    .accessibilityIdentifier("category.\(value.id.uuidString)")
                    .swipeActions { Button(role: .destructive) { pendingDelete = value } label: { Label("Löschen", systemImage: "trash") } }
                } }
            }.saffronScrollableBackground().navigationTitle("Kategorien").toolbar { Button("Fertig") { dismiss() } }
                .sheet(item: $editing) { CategoryEditorView(category: $0) }
                .confirmationDialog(
                    "Kategorie löschen?",
                    isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
                    presenting: pendingDelete
                ) { category in
                    Button("Kategorie löschen", role: .destructive) {
                        Task {
                            if await model.delete(category) { pendingDelete = nil }
                        }
                    }
                    Button("Abbrechen", role: .cancel) { pendingDelete = nil }
                } message: { category in
                    let count = model.recipes.filter { $0.categoryIDs.contains(category.id) }.count
                    if count == 1 {
                        Text(SaffronLocalization.format(
                            "category.delete.one",
                            table: "Generated",
                            category.name
                        ))
                    } else {
                        Text(SaffronLocalization.format(
                            "category.delete.many",
                            table: "Generated",
                            category.name,
                            count
                        ))
                    }
                }
        }
    }
    private func add() {
        guard let household = model.household else { return }
        let value = RecipeCategory(householdID: household.id, name: newName)
        Task {
            if await model.save(value) { newName = "" }
        }
    }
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
                            .accessibilityIdentifier("recipeCategories.add")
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
                            .accessibilityIdentifier("recipeCategory.\(category.id.uuidString)")
                            Button { editing = category } label: { Image(systemName: "pencil").foregroundStyle(.secondary) }
                                .accessibilityLabel(SaffronLocalization.format(
                                    "category.rename",
                                    table: "Generated",
                                    category.name
                                ))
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
        Task {
            if await model.save(category) {
                newName = ""
                selection.append(category.id)
            }
        }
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
                        Button("Sichern") { Task { if await model.save(category) { dismiss() } } }
                            .disabled(category.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            .accessibilityIdentifier("categoryEditor.save")
                    }
                }
        }
    }
}
