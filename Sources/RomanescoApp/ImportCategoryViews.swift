import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif
import RomanescoKit

struct ClipboardImportView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var candidates: [ClipboardRecipeDraft] = []
    @State private var reviewing: ClipboardRecipeDraft?
    @State private var loading = false
    @State private var importErrorMessage: String?
    var body: some View {
        NavigationStack {
            Form {
                if let errorMessage = importErrorMessage {
                    Section {
                        Label {
                            Text(errorMessage).fixedSize(horizontal: false, vertical: true)
                        } icon: {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(RomanescoTheme.destructive)
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel(RomanescoLocalization.format(
                            "import.error.accessibility",
                            table: "Generated",
                            errorMessage
                        ))
                    }
                }
                Section {
                    Text("Kopiere die Adresse eines Rezepts im Browser. Romanesco liest die Zwischenablage erst, wenn du auf Einfügen tippst.")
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
                if !candidates.isEmpty { Section("Gefundene Rezepte") { ForEach(candidates) { value in Button(value.recipe.name) { reviewing = value } } } }
            }
            .romanescoScrollableBackground()
            .navigationTitle("Importieren")
            .romanescoInlineNavigationTitle()
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } } }
            .sheet(item: $reviewing) { draft in
                ImportReviewView(draft: draft) { savedID in
                    candidates.removeAll { $0.id == savedID }
                    reviewing = nil
                    if candidates.isEmpty { dismiss() }
                }
            }
            .onChange(of: importErrorMessage) { _, errorMessage in
                guard let errorMessage else { return }
                romanescoAccessibilityAnnouncement(errorMessage)
            }
            .task {
                if let message = model.uiTestPrivateNetworkErrorMessage {
                    importErrorMessage = message
                }
            }
        }
    }

    private func analyze(_ input: String, openSingleResultDirectly: Bool = false) {
        guard !loading else { return }
        importErrorMessage = nil
        loading = true
        Task {
            do {
                let results = try await model.importClipboard(input)
                loading = false
                if openSingleResultDirectly, results.count == 1 {
                    candidates = []
                    reviewing = results[0]
                } else {
                    candidates = results
                    if results.count == 1 { reviewing = results[0] }
                }
            } catch {
                loading = false
                candidates = []
                importErrorMessage = RomanescoLocalization.errorMessage(error)
            }
        }
    }
}

struct ImportReviewView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var draft: ClipboardRecipeDraft
    @State private var photoData: Data?
    @State private var previewImage: RomanescoPlatformImage?
    @State private var finishedPhotoLoad = false
    @State private var saving = false
    let onSaved: (EntityID) -> Void

    init(draft: ClipboardRecipeDraft, onSaved: @escaping (EntityID) -> Void) {
        _draft = State(initialValue: draft)
        self.onSaved = onSaved
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Rezepttitel", text: $draft.recipe.name)
                        .font(.title2.bold())
                        .accessibilityIdentifier("importReview.title")
                }
                if draft.imageURL != nil {
                    Section {
                        Group {
                            if let image = previewImage {
                                Image(romanescoImage: image).resizable().scaledToFill()
                            } else if finishedPhotoLoad {
                                ContentUnavailableView("Bild nicht verfügbar", systemImage: "photo.badge.exclamationmark")
                            } else {
                                ProgressView("Bild wird geladen …")
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 220)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .accessibilityIdentifier("importReview.photo")
                    }
                }
                Section("Zutaten") { TextEditor(text: $draft.recipe.rawIngredients).frame(minHeight: 140) }
                Section("Zubereitung") { TextEditor(text: $draft.recipe.directions).frame(minHeight: 180) }
                if let source = draft.recipe.sourceURL { Section("Quelle") { Text(source.absoluteString).font(.footnote).textSelection(.enabled) } }
            }.romanescoScrollableBackground().navigationTitle("Import prüfen")
                .task(id: draft.imageURL) {
                    guard let url = draft.imageURL else { return }
                    let bytes = await model.importPreviewPhotoData(from: url)
                    guard !Task.isCancelled else { return }
                    photoData = bytes
                    previewImage = bytes.flatMap { romanescoImage(data: $0) }
                    finishedPhotoLoad = true
                }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Zurück") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Sichern") {
                            saving = true
                            Task {
                                defer { saving = false }
                                if await model.saveClipboardDraft(draft, previewData: photoData) {
                                    dismiss()
                                    onSaved(draft.id)
                                }
                            }
                        }
                        .disabled(saving || (draft.imageURL != nil && !finishedPhotoLoad)
                                  || draft.recipe.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityIdentifier("importReview.save")
                    }
                }
        }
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
            }.romanescoScrollableBackground().navigationTitle("Kategorien").toolbar { Button("Fertig") { dismiss() } }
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
                        Text(RomanescoLocalization.format(
                            "category.delete.one",
                            table: "Generated",
                            category.name
                        ))
                    } else {
                        Text(RomanescoLocalization.format(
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
                                .accessibilityLabel(RomanescoLocalization.format(
                                    "category.rename",
                                    table: "Generated",
                                    category.name
                                ))
                        }
                    }
                }
            }
            .romanescoScrollableBackground()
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
                .romanescoScrollableBackground()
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
