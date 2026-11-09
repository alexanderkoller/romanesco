import SwiftUI
import UniformTypeIdentifiers
import SaffronKit

struct RecipeLibraryView: View {
    @EnvironmentObject private var model: AppModel
    @State private var showNew = false
    @State private var showPaste = false
    @State private var showFiles = false
    @State private var showCategories = false
    @State private var importMessage: String?

    var body: some View {
        List(model.recipes) { recipe in
            NavigationLink(value: recipe.id) { RecipeRow(recipe: recipe) }
                .listRowBackground(SaffronTheme.surface)
                .swipeActions { Button(role: .destructive) { Task { await model.delete(recipe) } } label: { Label("Löschen", systemImage: "trash") } }
        }
        .saffronScrollableBackground()
        .overlay {
            if model.recipes.isEmpty {
                SaffronEmptyState(
                    title: model.query.text.isEmpty ? "Noch keine Rezepte" : "Keine Treffer",
                    systemImage: "book.closed",
                    message: model.query.text.isEmpty ? "Importiere dein erstes Rezept oder lege es selbst an." : "Ändere die Suche oder setze die Filter zurück."
                ) {
                    if model.query.text.isEmpty {
                        Button("Aus Zwischenablage importieren") { showPaste = true }.buttonStyle(.borderedProminent)
                            .accessibilityIdentifier("recipes.empty.importClipboard")
                        Button("Rezept anlegen") { showNew = true }.buttonStyle(.bordered)
                            .accessibilityIdentifier("recipes.empty.create")
                    }
                }.background(SaffronTheme.canvas)
            }
        }
        .navigationTitle("Rezepte")
        .searchable(text: Binding(get: { model.query.text }, set: { model.query.text = $0; Task { await model.refreshRecipes() } }), prompt: "Name oder Zutaten")
        .navigationDestination(for: UUID.self) { id in RecipeDetailView(recipeID: id) }
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Menu {
                    ForEach(model.categories) { category in
                        Button { toggle(category.id) } label: { Label(category.name, systemImage: model.query.categoryIDs.contains(category.id) ? "checkmark" : "tag") }
                    }
                    if !model.query.categoryIDs.isEmpty { Button("Filter zurücksetzen", role: .destructive) { model.query.categoryIDs = []; Task { await model.refreshRecipes() } } }
                    Divider()
                    Button("Kategorien verwalten", systemImage: "pencil") { showCategories = true }
                } label: { Image(systemName: model.query.categoryIDs.isEmpty ? "tag" : "tag.fill") }
                    .accessibilityLabel("Kategorien filtern")
                    .accessibilityIdentifier("recipes.filter")
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                Menu {
                    Picker("Sortierung", selection: Binding(get: { model.query.sort }, set: { model.query.sort = $0; Task { await model.refreshRecipes() } })) {
                        ForEach(RecipeSort.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    Button("Aus Zwischenablage", systemImage: "doc.on.clipboard") { showPaste = true }
                    Button("Paprika-JSON importieren", systemImage: "square.and.arrow.down") { showFiles = true }
                    Button("Neues Rezept", systemImage: "square.and.pencil") { showNew = true }
                } label: { Image(systemName: "plus") }
                    .accessibilityLabel("Rezept hinzufügen oder importieren")
                    .accessibilityIdentifier("recipes.addMenu")
            }
        }
        .sheet(isPresented: $showNew) { if let household = model.household { RecipeEditorView(recipe: Recipe(householdID: household.id, name: ""), isNew: true) } }
        .sheet(isPresented: $showPaste) { ClipboardImportView() }
        .sheet(isPresented: $showCategories) { CategoryListView() }
        .fileImporter(isPresented: $showFiles, allowedContentTypes: [.json, UTType(filenameExtension: "paprikarecipes")!]) { result in
            guard case .success(let url) = result else { return }
            Task {
                let access = url.startAccessingSecurityScopedResource(); defer { if access { url.stopAccessingSecurityScopedResource() } }
                do {
                    let data = try await Task.detached { try Data(contentsOf: url) }.value
                    if let result = await model.importFile(data) {
                        importMessage = "\(result.created) importiert, \(result.updated) aktualisiert, \(result.skipped) übersprungen."
                    }
                } catch { model.report(error) }
            }
        }
        .alert("Import abgeschlossen", isPresented: Binding(get: { importMessage != nil }, set: { if !$0 { importMessage = nil } })) { Button("OK") { importMessage = nil } } message: { Text(importMessage ?? "") }
    }
    private func toggle(_ id: UUID) {
        if model.query.categoryIDs.contains(id) { model.query.categoryIDs.remove(id) } else { model.query.categoryIDs.insert(id) }
        Task { await model.refreshRecipes() }
    }
}

struct RecipeRow: View {
    @EnvironmentObject private var model: AppModel
    let recipe: Recipe
    private var categoryNames: String {
        model.categories.filter { recipe.categoryIDs.contains($0.id) }.map(\.name).joined(separator: ", ")
    }
    var body: some View {
        HStack(spacing: 12) {
            RecipeImage(recipe: recipe).frame(width: 72, height: 72).clipShape(RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 5) {
                Text(recipe.name).font(.headline).lineLimit(2)
                if recipe.rating > 0 { HStack(spacing: 1) { ForEach(0..<recipe.rating, id: \.self) { _ in Image(systemName: "star.fill") } }.font(.caption).foregroundStyle(SaffronTheme.highlight) }
                Text(categoryNames.isEmpty ? "Unkategorisiert" : categoryNames).font(.subheadline).foregroundStyle(SaffronTheme.secondaryInk).lineLimit(1)
            }
        }.padding(.vertical, 4)
    }
}

struct RecipeImage: View {
    let recipe: Recipe
    var body: some View {
        Group {
            if let reference = recipe.photos.first(where: { $0.role == .primary }) ?? recipe.photos.first {
                LocalPhotoView(reference: reference)
            } else if let data = recipe.primaryImageData, let image = UIImage(data: data) { Image(uiImage: image).resizable().scaledToFill() }
            else { ZStack { Color(.secondarySystemFill); Image(systemName: "photo").foregroundStyle(.secondary) } }
        }
    }
}

extension Recipe {
    var primaryImageData: Data? {
        guard let originalJSON, let object = try? JSONSerialization.jsonObject(with: originalJSON) as? [String: Any],
              let value = object["photo_data"] as? String else { return nil }
        return Data(base64Encoded: value)
    }
}

struct RecipeDetailView: View {
    @EnvironmentObject private var model: AppModel
    let recipeID: UUID
    @State private var presentedSheet: RecipeDetailSheet?
    @State private var showCooking = false
    @State private var showPhotoViewer = false
    @State private var categorySelection: [EntityID] = []
    @State private var categorySelectionBaseline: [EntityID]?
    @State private var multiplier = 1.0
    @State private var convertToDefault = true
    @AppStorage("measurements.defaultSystem") private var measurementSystem = MeasurementSystem.metric
    private var recipe: Recipe? { model.recipes.first { $0.id == recipeID } }
    var body: some View {
        Group {
            if let recipe { detail(recipe) }
            else { ContentUnavailableView("Rezept nicht verfügbar", systemImage: "trash", description: Text("Das Rezept wurde gelöscht oder ist nicht mehr Teil dieser Sammlung.")) }
        }
        .toolbar {
            if recipe != nil { ToolbarItemGroup(placement: .topBarTrailing) {
                Button { showCooking = true } label: { Label("Kochen", systemImage: "flame") }
                    .accessibilityIdentifier("recipe.cook")
                Button("Bearbeiten") { presentedSheet = .editor }.accessibilityIdentifier("recipe.edit")
            } }
        }
        .sheet(item: $presentedSheet, onDismiss: saveCategorySelection) { sheet in
            if let recipe {
                switch sheet {
                case .editor:
                    RecipeEditorView(recipe: recipe, isNew: false)
                case .ingredients:
                    IngredientSelectionView(recipe: recipe, multiplier: $multiplier, convertToDefault: $convertToDefault)
                case .categories:
                    RecipeCategoryPicker(selection: $categorySelection)
                }
            }
        }
        .fullScreenCover(isPresented: $showCooking) {
            if let recipe { CookingModeView(recipe: recipe, multiplier: $multiplier, convertToDefault: $convertToDefault) }
        }
        .fullScreenCover(isPresented: $showPhotoViewer) {
            if let recipe, !recipe.photos.isEmpty { RecipePhotoViewer(photos: recipe.photos) }
        }
    }
    private func detail(_ recipe: Recipe) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Button { if !recipe.photos.isEmpty { showPhotoViewer = true } } label: {
                    RecipeImage(recipe: recipe).frame(maxWidth: .infinity).frame(height: 220).clipped()
                }
                .buttonStyle(.plain)
                .disabled(recipe.photos.isEmpty)
                .accessibilityLabel(recipe.photos.isEmpty ? "Kein Rezeptfoto" : "Rezeptfotos öffnen")
                .accessibilityIdentifier("recipe.openPhotos")
                VStack(alignment: .leading, spacing: 18) {
                    Text(recipe.name).font(.largeTitle.bold()).accessibilityIdentifier("recipe.title")
                    if !recipe.descriptionText.isEmpty { Text(recipe.descriptionText).foregroundStyle(SaffronTheme.secondaryInk) }
                    RecipeScalingCard(
                        servingsText: recipe.servingsText,
                        multiplier: $multiplier
                    )
                    categorySummary(recipe)
                    metadata(recipe)
                    ScaledIngredientSection(
                        recipe: recipe,
                        multiplier: Decimal(multiplier),
                        measurementSystem: measurementSystem,
                        convertToDefault: $convertToDefault
                    )
                    RecipeSection(title: "Zubereitung", text: recipe.directions)
                    RecipeSection(title: "Notizen", text: recipe.notes)
                    RecipeSection(title: "Nährwerte", text: recipe.nutritionText)
                    if let url = recipe.sourceURL { Link(destination: url) { Label(recipe.sourceName.isEmpty ? "Quelle öffnen" : recipe.sourceName, systemImage: "safari") } }
                }.padding(.horizontal)
            }.padding(.bottom, 100)
        }
        .safeAreaInset(edge: .bottom) {
            Button { presentedSheet = .ingredients } label: { Label("Zur Einkaufsliste", systemImage: "cart.badge.plus").frame(maxWidth: .infinity) }
                .buttonStyle(.borderedProminent).tint(SaffronTheme.accent).padding().background(.ultraThinMaterial)
                .accessibilityIdentifier("recipe.addToShopping")
        }
    }
    @ViewBuilder private func categorySummary(_ recipe: Recipe) -> some View {
        let names = model.categories.filter { recipe.categoryIDs.contains($0.id) }.map(\.name)
        HStack {
            Label(names.isEmpty ? "Rezept kategorisieren" : names.joined(separator: ", "), systemImage: "tag")
                .lineLimit(2)
            Spacer()
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            categorySelection = recipe.categoryIDs
            categorySelectionBaseline = recipe.categoryIDs
            presentedSheet = .categories
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("recipe.categories")
    }
    private func saveCategorySelection() {
        guard categorySelectionBaseline != nil else { return }
        categorySelectionBaseline = nil
        guard var current = recipe, current.categoryIDs != categorySelection else { return }
        let revision = current.revisionID
        current.categoryIDs = categorySelection
        Task { _ = await model.save(current, expectedRevision: revision) }
    }
    @ViewBuilder private func metadata(_ recipe: Recipe) -> some View {
        let values = [("Vorbereitung", recipe.prepTimeText), ("Kochen", recipe.cookTimeText), ("Gesamt", recipe.totalTimeText)].filter { !$0.1.isEmpty }
        if !values.isEmpty { ScrollView(.horizontal) { HStack { ForEach(values, id: \.0) { value in VStack(alignment: .leading) { Text(value.0).font(.caption).foregroundStyle(SaffronTheme.secondaryInk); Text(value.1).font(.headline) }.padding().background(SaffronTheme.surface, in: RoundedRectangle(cornerRadius: 12)).overlay { RoundedRectangle(cornerRadius: 12).stroke(SaffronTheme.divider, lineWidth: 1) } } } } }
    }
}

private enum RecipeDetailSheet: String, Identifiable {
    case editor
    case ingredients
    case categories

    var id: String { rawValue }
}

struct RecipeScalingCard: View {
    let servingsText: String
    @Binding var multiplier: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Stepper(value: $multiplier, in: 0.25...20, step: 0.25) {
                LabeledContent("Menge", value: ScaledRecipeText.multiplier(multiplier))
            }
            .accessibilityIdentifier("recipe.scale")
            if !servingsText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(ScaledRecipeText.servings(servingsText, multiplier: multiplier))
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(SaffronTheme.secondaryInk)
            }
        }
        .padding(14)
        .background(SaffronTheme.surface, in: RoundedRectangle(cornerRadius: 12))
        .overlay { RoundedRectangle(cornerRadius: 12).stroke(SaffronTheme.divider, lineWidth: 1) }
    }
}

struct ScaledIngredientSection: View {
    @EnvironmentObject private var model: AppModel
    let recipe: Recipe
    let multiplier: Decimal
    let measurementSystem: MeasurementSystem
    @Binding var convertToDefault: Bool

    var body: some View {
        if !recipe.rawIngredients.isEmpty {
            VStack(alignment: .leading, spacing: 9) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Zutaten").font(.title2.bold())
                    Spacer()
                    MeasurementSystemToggleButton(
                        isConverted: $convertToDefault,
                        system: measurementSystem
                    )
                    .accessibilityIdentifier("recipe.convertMeasurements")
                }
                ForEach(recipe.ingredientLines) { line in
                    if line.isHeading {
                        Text(line.rawText).font(.headline).padding(.top, 5)
                    } else {
                        let displayed = IngredientMeasurementFormatter.display(
                            line.rawText,
                            multiplier: multiplier,
                            system: convertToDefault ? measurementSystem : nil,
                            decisions: model.measurementDecisions
                        )
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(displayed.text)
                                .textSelection(.enabled)
                                .accessibilityHint(displayed.text == line.rawText ? "" : "Original: \(line.rawText)")
                            Spacer(minLength: 4)
                            if let review = displayed.review {
                                MeasurementReviewButton(review: review)
                            }
                        }
                    }
                }
            }
        }
    }
}

enum ScaledRecipeText {
    static func multiplier(_ value: Double) -> String {
        value.formatted(.number.locale(Locale(identifier: "de_DE")).precision(.fractionLength(0...2))) + "×"
    }

    static func servings(_ original: String, multiplier: Double) -> String {
        guard multiplier != 1 else { return original }
        let scaled = scaleLeadingQuantity(in: original, multiplier: multiplier) ?? original
        let suffix = scaled == original ? "Zutaten \(self.multiplier(multiplier))" : self.multiplier(multiplier)
        return "\(scaled) (\(suffix))"
    }

    private static func scaleLeadingQuantity(in text: String, multiplier: Double) -> String? {
        let pattern = #"^\s*([0-9]+(?:[.,][0-9]+)?)(?:\s*[-–—]\s*([0-9]+(?:[.,][0-9]+)?))?"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let entire = Range(match.range(at: 0), in: text),
              let lowerRange = Range(match.range(at: 1), in: text),
              let lower = Double(text[lowerRange].replacingOccurrences(of: ",", with: ".")) else { return nil }
        let number: (Double) -> String = {
            ($0 * multiplier).formatted(.number.locale(Locale(identifier: "de_DE")).precision(.fractionLength(0...2)))
        }
        var quantity = number(lower)
        if match.range(at: 2).location != NSNotFound,
           let upperRange = Range(match.range(at: 2), in: text),
           let upper = Double(text[upperRange].replacingOccurrences(of: ",", with: ".")) {
            quantity += "–" + number(upper)
        }
        return quantity + text[entire.upperBound...]
    }
}

struct RecipeSection: View {
    let title: String; let text: String
    var body: some View { if !text.isEmpty { VStack(alignment: .leading, spacing: 8) { Text(title).font(.title2.bold()); Text(text).textSelection(.enabled) } } }
}

struct RecipeEditorView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State var recipe: Recipe
    let isNew: Bool
    private let baseRevision: UUID
    @State private var showCategories = false
    init(recipe: Recipe, isNew: Bool) { _recipe = State(initialValue: recipe); self.isNew = isNew; baseRevision = recipe.revisionID }
    var body: some View {
        NavigationStack {
            Form {
                Section("Rezept") { TextField("Name", text: $recipe.name).accessibilityIdentifier("recipeEditor.name"); TextField("Beschreibung", text: $recipe.descriptionText, axis: .vertical) }
                RecipePhotoEditor(recipe: $recipe)
                Section("Zutaten") { TextEditor(text: $recipe.rawIngredients).frame(minHeight: 140).accessibilityIdentifier("recipeEditor.ingredients") }
                Section("Zubereitung") { TextEditor(text: $recipe.directions).frame(minHeight: 180) }
                Section("Details") { TextField("Portionen", text: $recipe.servingsText).accessibilityIdentifier("recipeEditor.servings"); TextField("Vorbereitungszeit", text: $recipe.prepTimeText); TextField("Kochzeit", text: $recipe.cookTimeText); Stepper("Bewertung: \(recipe.rating)", value: $recipe.rating, in: 0...5) }
                Section("Rezeptkategorien") {
                    Button { showCategories = true } label: {
                        HStack {
                            Label(categorySummary, systemImage: "tag")
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                        }
                    }
                    .accessibilityIdentifier("recipeEditor.categories")
                }
                Section("Notizen") { TextEditor(text: $recipe.notes).frame(minHeight: 100) }
                Section("Quelle") { TextField("Name", text: $recipe.sourceName); TextField("https://…", text: Binding(get: { recipe.sourceURL?.absoluteString ?? "" }, set: { recipe.sourceURL = URL(string: $0) })).textInputAutocapitalization(.never).keyboardType(.URL) }
            }
            .navigationTitle(isNew ? "Neues Rezept" : "Rezept bearbeiten")
            .saffronScrollableBackground()
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }; ToolbarItem(placement: .confirmationAction) { Button("Sichern") { Task { if await model.save(recipe, expectedRevision: isNew ? nil : baseRevision) { dismiss() } } }.disabled(recipe.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty).accessibilityIdentifier("recipeEditor.save") } }
            .accessibilityIdentifier("recipeEditor.form")
            .sheet(isPresented: $showCategories) { RecipeCategoryPicker(selection: $recipe.categoryIDs) }
        }
    }
    private var categorySummary: String {
        let names = model.categories.filter { recipe.categoryIDs.contains($0.id) }.map(\.name)
        return names.isEmpty ? "Kategorien auswählen" : names.joined(separator: ", ")
    }
}
