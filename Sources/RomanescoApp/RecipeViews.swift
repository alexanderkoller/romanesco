import SwiftUI
import RomanescoKit

struct RecipeLibraryView: View {
    @EnvironmentObject private var model: AppModel
    @State private var showNew = false
    @State private var showPaste = false
    @State private var showCategories = false

    private var hasActiveFilters: Bool {
        !model.query.text.isEmpty || !model.query.categoryIDs.isEmpty
    }

    var body: some View {
        List(model.libraryResults) { recipe in
            NavigationLink(value: recipe.id) { RecipeRow(recipe: recipe) }
                .listRowBackground(RomanescoTheme.surface)
                // Plain lists draw a separator above the first row, right under the search field.
                .listRowSeparator(recipe.id == model.libraryResults.first?.id ? .hidden : .automatic, edges: .top)
                .accessibilityIdentifier("recipes.row.\(recipe.id.uuidString)")
                .contextMenu {
                    Button("Löschen", systemImage: "trash", role: .destructive) {
                        Task { await model.delete(recipe) }
                    }
                }
                .swipeActions { Button(role: .destructive) { Task { await model.delete(recipe) } } label: { Label("Löschen", systemImage: "trash") } }
        }
        .romanescoScrollableBackground()
        .romanescoPrimaryListPresentation()
        .romanescoEdgeToEdgeListPresentation()
#if os(macOS)
        .frame(maxWidth: 1_040)
        .frame(maxWidth: .infinity, alignment: .leading)
#endif
        .overlay {
            if model.libraryResults.isEmpty {
                RomanescoEmptyState(
                    title: hasActiveFilters ? String(localized: "Keine Treffer") : String(localized: "Noch keine Rezepte"),
                    systemImage: "book.closed",
                    message: hasActiveFilters
                        ? String(localized: "Ändere die Suche oder setze die Filter zurück.")
                        : String(localized: "Importiere dein erstes Rezept oder lege es selbst an.")
                ) {
                    if !hasActiveFilters {
                        Button("Aus Zwischenablage importieren") { showPaste = true }.buttonStyle(.borderedProminent)
                            .accessibilityIdentifier("recipes.empty.importClipboard")
                        Button("Rezept anlegen") { showNew = true }.buttonStyle(.bordered)
                            .accessibilityIdentifier("recipes.empty.create")
                    }
                }.background(RomanescoTheme.canvas)
            }
        }
        .navigationTitle("Rezepte")
        .romanescoInlineNavigationTitle()
        .searchable(text: Binding(get: { model.query.text }, set: { model.query.text = $0 }), prompt: "Rezeptname")
        .task(id: model.query.text) {
            do { try await Task.sleep(for: .milliseconds(200)) }
            catch { return }
            guard !Task.isCancelled else { return }
            await model.refreshRecipes()
        }
        .navigationDestination(for: UUID.self) { id in RecipeDetailView(recipeID: id) }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Menu {
                    Picker("Sortierung", selection: Binding(get: { model.query.sort }, set: { model.query.sort = $0; Task { await model.refreshRecipes() } })) {
                        ForEach(RecipeSort.allCases, id: \.self) { Text($0.localizedDisplayName).tag($0) }
                    }
                    Divider()
                    ForEach(model.categories) { category in
                        Button { toggle(category.id) } label: { Label(category.name, systemImage: model.query.categoryIDs.contains(category.id) ? "checkmark" : "tag") }
                    }
                    if !model.query.categoryIDs.isEmpty { Button("Filter zurücksetzen") { model.query.categoryIDs = []; Task { await model.refreshRecipes() } } }
                    Divider()
                    Button("Kategorien verwalten", systemImage: "pencil") { showCategories = true }
                } label: { Image(systemName: model.query.categoryIDs.isEmpty ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill") }
                    .accessibilityLabel("Rezepte sortieren und filtern")
                    .accessibilityIdentifier("recipes.filter")
                Menu {
                    Button("URL aus Zwischenablage importieren", systemImage: "doc.on.clipboard") { showPaste = true }
                    Button("Neues Rezept", systemImage: "square.and.pencil") { showNew = true }
                } label: { Image(systemName: "plus") }
                    .accessibilityLabel("Rezept hinzufügen")
                    .accessibilityIdentifier("recipes.addMenu")
            }
        }
        .sheet(isPresented: $showNew) { if let household = model.household { RecipeEditorView(recipe: Recipe(householdID: household.id, name: ""), isNew: true) } }
        .sheet(isPresented: $showPaste) { ClipboardImportView() }
        .sheet(isPresented: $showCategories) { CategoryListView() }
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
    private var displayedCategories: String {
        categoryNames.isEmpty ? String(localized: "Unkategorisiert") : categoryNames
    }
    private var accessibilitySummary: String {
        if recipe.rating > 0 {
            return RomanescoLocalization.format(
                "recipe.row.accessibility.rating",
                table: "Generated",
                recipe.name,
                recipe.rating,
                displayedCategories
            )
        }
        return RomanescoLocalization.format(
            "recipe.row.accessibility.unrated",
            table: "Generated",
            recipe.name,
            displayedCategories
        )
    }
    var body: some View {
        HStack(spacing: 12) {
            RecipeImage(recipe: recipe, photoLoadingMode: .thumbnail(maxPixelSize: 256))
                .frame(width: 72, height: 72)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(recipe.name).font(.headline).lineLimit(2)
                if recipe.rating > 0 { HStack(spacing: 1) { ForEach(0..<recipe.rating, id: \.self) { _ in Image(systemName: "star.fill") } }.font(.caption).foregroundStyle(RomanescoTheme.accent).accessibilityHidden(true) }
                Text(displayedCategories).font(.subheadline).foregroundStyle(RomanescoTheme.secondaryInk).lineLimit(1)
            }
        }
        .padding(.vertical, 1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilitySummary)
    }
}

struct RecipeImage: View {
    let recipe: Recipe
    var photoLoadingMode: LocalPhotoLoadingMode = .fullResolution
    var body: some View {
        Group {
            if let reference = recipe.photos.first(where: { $0.role == .primary }) ?? recipe.photos.first {
                LocalPhotoView(reference: reference, loadingMode: photoLoadingMode)
            } else {
                ZStack {
                    RomanescoTheme.wash
                    Image(systemName: "photo").foregroundStyle(RomanescoTheme.secondaryInk)
                }
            }
        }
    }
}

struct RecipeDetailView: View {
    @EnvironmentObject private var model: AppModel
    let recipeID: UUID
    @State private var presentedSheet: RecipeDetailSheet?
    @State private var showPhotoViewer = false
    @State private var categorySelection: [EntityID] = []
    @State private var categorySelectionBaseline: [EntityID]?
    /// Kept in the model, not view state: rebuilding this view (navigation from the
    /// week plan, relaunch after iOS ends the app while cooking) must not reset it.
    private var multiplierBinding: Binding<Double> {
        Binding(get: { model.cookingScale(for: recipeID) },
                set: { model.setCookingScale($0, for: recipeID) })
    }
    private var multiplier: Double { model.cookingScale(for: recipeID) }
    @State private var convertToDefault = true
    @AppStorage("measurements.defaultSystem") private var measurementSystem = MeasurementSystem.metric
    private var recipe: Recipe? { model.recipes.first { $0.id == recipeID } }
    var body: some View {
        Group {
            if let recipe { detail(recipe) }
            else { ContentUnavailableView("Rezept nicht verfügbar", systemImage: "trash", description: Text("Das Rezept wurde gelöscht oder ist nicht mehr Teil dieser Sammlung.")) }
        }
        .toolbar {
            if recipe != nil { ToolbarItemGroup(placement: .primaryAction) {
                Button { presentedSheet = .editor } label: {
                    Label("Bearbeiten", systemImage: "pencil").labelStyle(.iconOnly)
                }
                .help("Bearbeiten")
                .accessibilityIdentifier("recipe.edit")
                Button { presentedSheet = .mealPlan } label: {
                    Label("Zum Wochenplan hinzufügen", systemImage: "calendar.badge.plus").labelStyle(.iconOnly)
                }
                .help("Zum Wochenplan hinzufügen")
                .accessibilityIdentifier("recipe.addToMealPlan")
                Button {
                    presentedSheet = .ingredients(multiplier: Decimal(multiplier), convertToDefault: convertToDefault)
                } label: {
                    Label("Zur Einkaufsliste hinzufügen", systemImage: "cart.badge.plus").labelStyle(.iconOnly)
                }
                .help("Zur Einkaufsliste hinzufügen")
                .accessibilityIdentifier("recipe.addToShopping")
            } }
        }
        .sheet(item: $presentedSheet, onDismiss: saveCategorySelection) { sheet in
            if let recipe {
                switch sheet {
                case .editor:
                    RecipeEditorView(recipe: recipe, isNew: false)
                case let .ingredients(multiplier, convertToDefault):
                    IngredientSelectionView(recipe: recipe, multiplier: multiplier, convertToDefault: convertToDefault)
                case .categories:
                    RecipeCategoryPicker(selection: $categorySelection)
                case .mealPlan:
                    RecipeMealPlanQuickAddView(recipe: recipe, multiplier: Decimal(multiplier))
                        .presentationDetents([.large])
                }
            }
        }
        .romanescoFullScreenCover(isPresented: $showPhotoViewer) {
            if let recipe, !recipe.photos.isEmpty { RecipePhotoViewer(photos: recipe.photos) }
        }
    }
    private func detail(_ recipe: Recipe) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
#if os(macOS)
                if !recipe.photos.isEmpty {
                    ZStack(alignment: .bottomLeading) {
                        recipeHero(recipe)
                        macRecipeTitle(recipe)
                            .padding(24)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .foregroundStyle(RomanescoTheme.photoCaption)
                            .background {
                                LinearGradient(
                                    stops: [
                                        .init(color: RomanescoTheme.photoShade.opacity(0), location: 0),
                                        .init(color: RomanescoTheme.photoShade.opacity(0.72), location: 0.45),
                                        .init(color: RomanescoTheme.photoShade.opacity(0.88), location: 1)
                                    ],
                                    startPoint: .top, endPoint: .bottom
                                )
                                .padding(.top, -56)
                            }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
#else
                recipeHero(recipe)
#endif
                VStack(alignment: .leading, spacing: 18) {
#if os(macOS)
                    if recipe.photos.isEmpty { macRecipeTitle(recipe) }
                    metadata(recipe)
                    if !recipe.descriptionText.isEmpty { Text(recipe.descriptionText).foregroundStyle(RomanescoTheme.secondaryInk) }
                    if recipe.rawIngredients.isEmpty { scalingControl(recipe) }
#else
                    Text(recipe.name).font(.largeTitle.bold()).accessibilityIdentifier("recipe.title")
                    if !recipe.descriptionText.isEmpty { Text(recipe.descriptionText).foregroundStyle(RomanescoTheme.secondaryInk) }
                    scalingControl(recipe)
                    categorySummary(recipe)
                    metadata(recipe)
#endif
                    ScaledIngredientSection(
                        recipe: recipe,
                        multiplier: multiplierBinding,
                        measurementSystem: measurementSystem,
                        convertToDefault: $convertToDefault
                    )
                    RecipeSection(title: "Zubereitung", text: RecipeDirectionFormatting.withBlankLines(recipe.directions))
                    RecipeSection(title: "Notizen", text: recipe.notes)
                    RecipeSection(title: "Nährwerte", text: recipe.nutritionText)
                    if let url = recipe.sourceURL { Link(destination: url) { Label(recipe.sourceName.isEmpty ? String(localized: "Quelle öffnen") : recipe.sourceName, systemImage: "safari") } }
                }
                .romanescoRecipeDetailBodyPadding()
            }
            .romanescoRecipeDetailContainer()
        }
        .background(RomanescoTheme.canvas)
    }

    private func scalingControl(_ recipe: Recipe) -> some View {
        RecipeScalingCard(servingsText: recipe.servingsText, multiplier: multiplierBinding)
    }

#if os(macOS)
    private func macRecipeTitle(_ recipe: Recipe) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if recipe.rating > 0 {
                HStack(spacing: 3) {
                    ForEach(0..<recipe.rating, id: \.self) { _ in Image(systemName: "star.fill") }
                }
                .font(.caption)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(RomanescoLocalization.format("recipe.rating.stars", table: "Generated", recipe.rating))
            }
            Text(recipe.name)
                .font(.largeTitle.bold())
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("recipe.title")
            categorySummary(recipe)
                .font(.subheadline)
        }
    }
#endif

    private func recipeHero(_ recipe: Recipe) -> some View {
        Button { if !recipe.photos.isEmpty { showPhotoViewer = true } } label: {
            RecipeImage(recipe: recipe, photoLoadingMode: .thumbnail(maxPixelSize: 1_536))
                .romanescoRecipeHeroPresentation()
        }
        .buttonStyle(.plain)
        .disabled(recipe.photos.isEmpty)
        .accessibilityLabel(recipe.photos.isEmpty
            ? String(localized: "Kein Rezeptfoto")
            : String(localized: "Rezeptfotos öffnen"))
        .accessibilityIdentifier("recipe.openPhotos")
    }
    @ViewBuilder private func categorySummary(_ recipe: Recipe) -> some View {
        let names = model.categories.filter { recipe.categoryIDs.contains($0.id) }.map(\.name)
        Button {
            categorySelection = recipe.categoryIDs
            categorySelectionBaseline = recipe.categoryIDs
            presentedSheet = .categories
        } label: {
            HStack {
                Label(names.isEmpty ? String(localized: "Rezept kategorisieren") : names.joined(separator: ", "), systemImage: "tag")
                    .lineLimit(2)
#if os(macOS)
                Image(systemName: "chevron.down").font(.caption2)
#else
                Spacer()
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
#endif
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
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
        let analysis = model.recipePlanningAnalysis(for: recipe)
        let analysisPending = model.isRecipePlanningAnalysisPending(for: recipe)
        let values: [(String, String, Int?)] = [
            (
                String(localized: "Vorbereitung"),
                RecipeDurationFormatting.displayText(recipe.prepTimeText, locale: RomanescoLocalization.locale),
                analysis?.preparationMinutes
            ),
            (
                String(localized: "Kochen"),
                RecipeDurationFormatting.displayText(recipe.cookTimeText, locale: RomanescoLocalization.locale),
                analysis?.cookingMinutes
            ),
            (
                String(localized: "Gesamt"),
                RecipeDurationFormatting.displayText(recipe.totalTimeText, locale: RomanescoLocalization.locale),
                analysis?.totalMinutes
            )
        ].filter { !$0.1.isEmpty || $0.2 != nil || analysisPending }
        if !values.isEmpty {
#if os(macOS)
            HStack(alignment: .top, spacing: 0) {
                ForEach(values, id: \.0) { title, authored, minutes in
                    if title != values.first?.0 {
                        Rectangle().fill(RomanescoTheme.divider).frame(width: 1)
                    }
                    let estimate = minutes.map {
                        RecipeDurationFormatting.displayText("PT\($0)M", locale: RomanescoLocalization.locale)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(title).font(.subheadline).foregroundStyle(RomanescoTheme.secondaryInk)
                        if !authored.isEmpty {
                            Text(authored).font(.headline)
                        } else if let estimate {
                            Text(estimate).font(.headline)
                        }
                        if estimate != nil, authored.isEmpty {
                            Text("Geschätzt").font(.caption).foregroundStyle(RomanescoTheme.secondaryInk)
                        } else if let estimate, estimate != authored {
                            LabeledContent("Geschätzt") { Text(estimate) }
                                .fixedSize(horizontal: false, vertical: true)
                                .font(.caption).foregroundStyle(RomanescoTheme.secondaryInk)
                        } else if minutes == nil && analysisPending {
                            Text("Wird analysiert …").font(.caption).foregroundStyle(RomanescoTheme.secondaryInk)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.vertical, 12)
            .background(RomanescoTheme.surface, in: RoundedRectangle(cornerRadius: 10))
            .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(RomanescoTheme.divider) }
#else
            ScrollView(.horizontal) {
                HStack {
                    ForEach(values, id: \.0) { value in
                        durationMetadataCard(
                            title: value.0,
                            authored: value.1,
                            estimatedMinutes: value.2,
                            analysisPending: analysisPending
                        )
                    }
                }
            }
#endif
        }
    }

    private func durationMetadataCard(
        title: String,
        authored: String,
        estimatedMinutes: Int?,
        analysisPending: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(RomanescoTheme.secondaryInk)
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                if !authored.isEmpty {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Rezept").font(.caption2).foregroundStyle(RomanescoTheme.secondaryInk)
                        Text(authored).font(.headline)
                    }
                }
                if let estimatedMinutes {
                    VStack(alignment: .leading, spacing: 2) {
                        Label("Apple Intelligence", systemImage: "sparkles")
                            .font(.caption2)
                            .foregroundStyle(RomanescoTheme.secondaryInk)
                        Text(RecipeDurationFormatting.displayText(
                            "PT\(estimatedMinutes)M",
                            locale: RomanescoLocalization.locale
                        ))
                        .font(.headline)
                    }
                    .help("Von Apple Intelligence aus Zutaten und Zubereitung geschätzt.")
                } else if analysisPending {
                    VStack(alignment: .leading, spacing: 2) {
                        Label("Apple Intelligence", systemImage: "sparkles")
                            .font(.caption2)
                            .foregroundStyle(RomanescoTheme.secondaryInk)
                        HStack(spacing: 5) {
                            ProgressView().controlSize(.small)
                            Text("Wird analysiert …").font(.caption)
                        }
                    }
                    .accessibilityLabel("Apple Intelligence analysiert dieses Rezept")
                }
            }
            .accessibilityElement(children: .combine)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(RomanescoTheme.surface, in: RoundedRectangle(cornerRadius: 12))
        .overlay { RoundedRectangle(cornerRadius: 12).stroke(RomanescoTheme.divider, lineWidth: 1) }
    }
}

private enum RecipeDetailSheet: Hashable, Identifiable {
    case editor
    case ingredients(multiplier: Decimal, convertToDefault: Bool)
    case categories
    case mealPlan

    var id: Self { self }
}

struct RecipeScalingCard: View {
    let servingsText: String
    @Binding var multiplier: Double

    var body: some View {
        let servings = ScaledRecipeText.servings(servingsText, multiplier: multiplier)
        let scale = ScaledRecipeText.multiplier(multiplier)
        Stepper(value: $multiplier, in: 0.25...20, step: 0.25) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) {
                    Text(servings ?? String(localized: "Menge"))
                    Text(verbatim: "·").foregroundStyle(RomanescoTheme.secondaryInk)
                    Text(scale).monospacedDigit()
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(servings ?? String(localized: "Menge"))
                    Text(scale)
                        .monospacedDigit()
                        .foregroundStyle(RomanescoTheme.secondaryInk)
                }
            }
        }
        .accessibilityLabel(servings ?? String(localized: "Menge"))
        .accessibilityValue(RomanescoLocalization.format(
            "recipe.scale.accessibilityValue",
            table: "Generated",
            scale
        ))
        .accessibilityIdentifier("recipe.scale")
#if os(macOS)
        .controlSize(.regular)
#else
        .padding(14)
        .background(RomanescoTheme.surface, in: RoundedRectangle(cornerRadius: 12))
        .overlay { RoundedRectangle(cornerRadius: 12).stroke(RomanescoTheme.divider, lineWidth: 1) }
#endif
    }
}

struct ScaledIngredientSection: View {
    @EnvironmentObject private var model: AppModel
    @AppStorage(MeasurementPreferenceDefaults.cupDisplayKey) private var cupDisplay = CupDisplayConvention.convertToMetric
    let recipe: Recipe
    @Binding var multiplier: Double
    let measurementSystem: MeasurementSystem
    @Binding var convertToDefault: Bool

    var body: some View {
        if !recipe.rawIngredients.isEmpty {
            VStack(alignment: .leading, spacing: 9) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Zutaten").font(.title2.bold())
#if os(macOS)
                    RecipeScalingCard(servingsText: recipe.servingsText, multiplier: $multiplier)
                        .padding(.leading, 8)
#endif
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
                            multiplier: Decimal(multiplier),
                            system: convertToDefault ? measurementSystem : nil,
                            decisions: model.measurementDecisions,
                            inferences: model.cupWeightInferences,
                            cupDisplay: cupDisplay,
                            symbols: RomanescoLocalization.measurementUnitSymbols
                        )
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(displayed.text)
                                .textSelection(.enabled)
                                .accessibilityHint(displayed.text == line.rawText ? "" : RomanescoLocalization.format(
                                    "recipe.ingredient.original",
                                    table: "Generated",
                                    line.rawText
                                ))
                            Spacer(minLength: 4)
                            if let review = displayed.review {
                                MeasurementReviewButton(review: review)
                            }
                        }
                    }
                }
            }
            .task(id: recipe.rawIngredients) {
                await model.inferCupWeights(inIngredientLines: recipe.ingredientLines)
            }
        }
    }
}

enum ScaledRecipeText {
    static func multiplier(_ value: Double) -> String {
        value.formatted(.number.locale(.autoupdatingCurrent).precision(.fractionLength(0...2))) + "×"
    }

    static func servings(_ original: String, multiplier: Double) -> String? {
        let trimmed = RecipeYieldText.removingRepeatedCount(original.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !trimmed.isEmpty else { return nil }
        guard let scaled = scaledStructuredServings(in: trimmed, multiplier: multiplier) else {
            return trimmed
        }
        return RomanescoLocalization.format(
            scaled.isSingular ? "recipe.servings.one" : "recipe.servings.many",
            table: "Generated",
            scaled.quantity
        )
    }

    private static func scaledStructuredServings(
        in text: String,
        multiplier: Double
    ) -> (quantity: String, isSingular: Bool)? {
        let pattern = #"^\s*(?:(?:servings?|serves|portions?|portionen|portion\(en\))\s*:?[ ]*)?([0-9]+(?:[.,][0-9]+)?)(?:\s*[-–—]\s*([0-9]+(?:[.,][0-9]+)?))?\s*,?\s*(?:servings?|portions?|portionen|portion\(en\))?\s*$"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let lowerRange = Range(match.range(at: 1), in: text),
              let lower = Double(text[lowerRange].replacingOccurrences(of: ",", with: ".")) else { return nil }
        let number: (Double) -> String = {
            ($0 * multiplier).formatted(.number.locale(.autoupdatingCurrent).precision(.fractionLength(0...2)))
        }
        let scaledLower = lower * multiplier
        var quantity = number(lower)
        var isSingular = abs(scaledLower - 1) < 0.000_000_1
        if match.range(at: 2).location != NSNotFound,
           let upperRange = Range(match.range(at: 2), in: text),
           let upper = Double(text[upperRange].replacingOccurrences(of: ",", with: ".")) {
            quantity += "–" + number(upper)
            isSingular = false
        }
        return (quantity, isSingular)
    }
}

struct RecipeSection: View {
    let title: String; let text: String
    var body: some View { if !text.isEmpty { VStack(alignment: .leading, spacing: 8) { Text(LocalizedStringKey(title)).font(.title2.bold()); Text(text).textSelection(.enabled) } } }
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
                Section("Details") {
                    TextField("Portionen", text: $recipe.servingsText)
                        .accessibilityIdentifier("recipeEditor.servings")
                    TextField("Vorbereitungszeit", text: durationBinding(\.prepTimeText))
                        .accessibilityIdentifier("recipeEditor.prepTime")
                    TextField("Kochzeit", text: durationBinding(\.cookTimeText))
                        .accessibilityIdentifier("recipeEditor.cookTime")
                    Stepper(value: $recipe.rating, in: 0...5) {
                        Text(RomanescoLocalization.format("recipe.rating", table: "Generated", recipe.rating))
                    }
                }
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
                Section("Quelle") { TextField("Name", text: $recipe.sourceName); TextField("https://…", text: Binding(get: { recipe.sourceURL?.absoluteString ?? "" }, set: { recipe.sourceURL = URL(string: $0) })).romanescoNoAutocapitalization().romanescoURLKeyboard() }
            }
            .navigationTitle(isNew ? String(localized: "Neues Rezept") : String(localized: "Rezept bearbeiten"))
            .romanescoScrollableBackground()
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }; ToolbarItem(placement: .confirmationAction) { Button("Sichern") { Task { if await model.save(recipe, expectedRevision: isNew ? nil : baseRevision) { dismiss() } } }.disabled(recipe.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty).accessibilityIdentifier("recipeEditor.save") } }
            .accessibilityIdentifier("recipeEditor.form")
            .sheet(isPresented: $showCategories) { RecipeCategoryPicker(selection: $recipe.categoryIDs) }
        }
    }
    private var categorySummary: String {
        let names = model.categories.filter { recipe.categoryIDs.contains($0.id) }.map(\.name)
        return names.isEmpty ? String(localized: "Kategorien auswählen") : names.joined(separator: ", ")
    }
    private func durationBinding(_ keyPath: WritableKeyPath<Recipe, String>) -> Binding<String> {
        Binding(
            get: { RecipeDurationFormatting.displayText(recipe[keyPath: keyPath], locale: RomanescoLocalization.locale) },
            set: { recipe[keyPath: keyPath] = $0 }
        )
    }
}
