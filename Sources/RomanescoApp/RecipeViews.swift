import SwiftUI
import RomanescoKit

struct RecipeLibraryView: View {
    @EnvironmentObject private var model: AppModel
    /// On the Mac the library selects the recipe shown beside it instead of pushing it.
    var selection: Binding<UUID?>? = nil
    @State private var showNew = false
    @State private var showPaste = false
    @State private var showCategories = false
    @State private var recipePendingDeletion: Recipe?

    private var hasActiveFilters: Bool {
        !model.query.text.isEmpty || !model.query.categoryIDs.isEmpty
    }

    private func libraryRow<Content: View>(_ recipe: Recipe, @ViewBuilder content: () -> Content) -> some View {
        content()
            // Plain lists draw a separator above the first row, right under the search field.
            .listRowSeparator(recipe.id == model.libraryResults.first?.id ? .hidden : .automatic, edges: .top)
            .accessibilityIdentifier("recipes.row.\(recipe.id.uuidString)")
            .contextMenu {
                Button("Löschen", systemImage: "trash", role: .destructive) {
                    recipePendingDeletion = recipe
                }
            }
            // Deletion syncs to every device, so neither a full swipe nor the menu deletes
            // without an explicit confirmation.
            .swipeActions(allowsFullSwipe: false) {
                Button(role: .destructive) { recipePendingDeletion = recipe } label: { Label("Löschen", systemImage: "trash") }
            }
    }

    @ViewBuilder private var library: some View {
#if os(macOS)
        if let selection {
            // The selection is drawn in the theme's light green instead of the system's blue
            // fill, so the row text keeps its normal colours. ↑/↓ move it like a native list.
            ScrollViewReader { proxy in
                List(model.libraryResults) { recipe in
                    let isSelected = selection.wrappedValue == recipe.id
                    libraryRow(recipe) {
                        RecipeRow(recipe: recipe)
                            .contentShape(Rectangle())
                            .onTapGesture { selection.wrappedValue = recipe.id }
                            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
                            .accessibilityAction { selection.wrappedValue = recipe.id }
                    }
                    .id(recipe.id)
                    .listRowBackground(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(isSelected ? RomanescoTheme.wash : .clear)
                            .padding(.horizontal, 8)
                    )
                }
                .listStyle(.inset(alternatesRowBackgrounds: false))
                .scrollContentBackground(.hidden)
                .background(RomanescoTheme.surface)
                .focusable()
                .focusEffectDisabled()
                .onKeyPress(.downArrow) { moveSelection(selection, by: 1, proxy: proxy) }
                .onKeyPress(.upArrow) { moveSelection(selection, by: -1, proxy: proxy) }
            }
        } else {
            pushingLibrary
                .romanescoPrimaryListPresentation()
                .frame(maxWidth: 1_040)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
#else
        pushingLibrary
            .romanescoPrimaryListPresentation()
            .romanescoEdgeToEdgeListPresentation()
#endif
    }

#if os(macOS)
    private func moveSelection(_ selection: Binding<UUID?>, by step: Int, proxy: ScrollViewProxy) -> KeyPress.Result {
        let results = model.libraryResults
        guard !results.isEmpty else { return .ignored }
        let current = results.firstIndex { $0.id == selection.wrappedValue }
        let next = current.map { min(max($0 + step, 0), results.count - 1) } ?? 0
        selection.wrappedValue = results[next].id
        proxy.scrollTo(results[next].id)
        return .handled
    }
#endif

    private var pushingLibrary: some View {
        List(model.libraryResults) { recipe in
            libraryRow(recipe) {
                NavigationLink(value: recipe.id) { RecipeRow(recipe: recipe) }
                    .listRowBackground(RomanescoTheme.surface)
            }
        }
        .romanescoScrollableBackground()
    }

    var body: some View {
        library
        .confirmationDialog(
            Text("„\(recipePendingDeletion?.name ?? "")“ löschen?"),
            isPresented: Binding(
                get: { recipePendingDeletion != nil },
                set: { if !$0 { recipePendingDeletion = nil } }
            ),
            titleVisibility: .visible,
            presenting: recipePendingDeletion
        ) { recipe in
            Button("Rezept löschen", role: .destructive) {
                recipePendingDeletion = nil
                Task { await model.delete(recipe) }
            }
            .accessibilityIdentifier("recipes.delete.confirm")
            Button("Abbrechen", role: .cancel) { recipePendingDeletion = nil }
        } message: { _ in
            Text("Das Rezept wird auf allen Geräten des Haushalts gelöscht.")
        }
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
                        Button("Rezept anlegen") { startNewRecipe() }.buttonStyle(.bordered)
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
                    Button("Neues Rezept", systemImage: "square.and.pencil") { startNewRecipe() }
                } label: { Image(systemName: "plus") }
                    .accessibilityLabel("Rezept hinzufügen")
                    .accessibilityIdentifier("recipes.addMenu")
            }
        }
        .sheet(isPresented: $showNew) { if let household = model.household { RecipeEditorView(recipe: Recipe(householdID: household.id, name: ""), isNew: true) } }
        .sheet(isPresented: $showPaste) { ClipboardImportView() }
        .sheet(isPresented: $showCategories) { CategoryListView() }
    }
    /// On the Mac a new recipe appears in the list and opens with its title ready for
    /// typing; the other sections are filled in place. iPhone keeps the editor sheet.
    private func startNewRecipe() {
#if os(macOS)
        if let selection, let household = model.household {
            let recipe = Recipe(householdID: household.id, name: String(localized: "Neues Rezept"))
            Task {
                guard await model.save(recipe, expectedRevision: nil) else { return }
                MacRecipeEditRequest.shared.renameRecipeID = recipe.id
                selection.wrappedValue = recipe.id
            }
            return
        }
#endif
        showNew = true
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
#if os(macOS)
        // A narrow library column beside the open recipe: one compact line of metadata.
        // Stars use secondary ink so a long list stays within the green budget.
        HStack(spacing: 10) {
            RecipeImage(recipe: recipe, photoLoadingMode: .thumbnail(maxPixelSize: 160))
                .frame(width: 52, height: 52)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(recipe.name).font(.title3.weight(.semibold)).lineLimit(2)
                HStack(spacing: 6) {
                    if recipe.rating > 0 {
                        HStack(spacing: 1) {
                            ForEach(0..<recipe.rating, id: \.self) { _ in Image(systemName: "star.fill") }
                        }
                        .font(.caption)
                        .accessibilityHidden(true)
                    }
                    Text(displayedCategories).lineLimit(1)
                }
                .font(.body)
                .foregroundStyle(RomanescoTheme.secondaryInk)
            }
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilitySummary)
#else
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
#endif
    }
}

#if os(macOS)
/// The library and the open recipe side by side, as in Mail or Notes, so the window's
/// width shows a recipe instead of stretching single list rows across it.
struct MacRecipeBrowser: View {
    @EnvironmentObject private var model: AppModel
    @Binding var selection: UUID?

    /// The list keeps the width the user dragged it to. A plain HSplitView re-balanced its
    /// divider whenever the opened recipe changed, so the split is drawn by hand.
    @AppStorage("mac.recipeListWidth") private var listWidth: Double = 340
    @State private var dragStartWidth: Double?
    @State private var availableWidth: CGFloat = 0

    /// The saved width, narrowed when the window is too small to also give the recipe 380 pt.
    private var effectiveListWidth: CGFloat {
        guard availableWidth > 0 else { return listWidth }
        return min(listWidth, max(240, availableWidth - 381))
    }

    var body: some View {
        HStack(spacing: 0) {
            RecipeLibraryView(selection: $selection)
                .frame(width: effectiveListWidth)
            Rectangle()
                .fill(RomanescoTheme.divider)
                .frame(width: 1)
                .frame(maxHeight: .infinity)
                .overlay {
                    // A wider, invisible grip than the hairline, with the system resize cursor.
                    Color.clear
                        .frame(width: 9)
                        .contentShape(Rectangle())
                        .pointerStyle(.columnResize)
                        .gesture(
                            DragGesture(minimumDistance: 1, coordinateSpace: .global)
                                .onChanged { value in
                                    let start = dragStartWidth ?? effectiveListWidth
                                    dragStartWidth = start
                                    listWidth = min(520, max(260, start + value.translation.width))
                                }
                                .onEnded { _ in dragStartWidth = nil }
                        )
                }
            Group {
                if let selection {
                    RecipeDetailView(recipeID: selection).id(selection)
                } else {
                    RomanescoTheme.canvas
                }
            }
            .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
        }
        .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { availableWidth = $0 }
        .onAppear(perform: selectFirstIfNeeded)
        .onChange(of: model.libraryResults.map(\.id)) { selectFirstIfNeeded() }
    }

    /// Keeps a recipe open: the first one listed when nothing (or a deleted recipe) is selected.
    private func selectFirstIfNeeded() {
        if let selection, model.recipes.contains(where: { $0.id == selection }) { return }
        selection = model.libraryResults.first?.id
    }
}
#endif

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
#if os(macOS)
    @State private var macDetailWidth: CGFloat = 900
    /// The one section being edited in place, if any.
    @State private var macEdit: MacRecipeEdit?
    @State private var macTitleHovered = false
    @State private var macPhotoHovered = false
    @Environment(\.undoManager) private var undoManager
#endif
    @AppStorage("measurements.defaultSystem") private var measurementSystem = MeasurementSystem.metric
    private var recipe: Recipe? { model.recipes.first { $0.id == recipeID } }
    var body: some View {
        Group {
            if let recipe { detail(recipe) }
            else { ContentUnavailableView("Rezept nicht verfügbar", systemImage: "trash", description: Text("Das Rezept wurde gelöscht oder ist nicht mehr Teil dieser Sammlung.")) }
        }
        .toolbar {
            if recipe != nil { ToolbarItemGroup(placement: .primaryAction) {
#if !os(macOS)
                // The Mac edits each section in place on the page instead.
                Button { presentedSheet = .editor } label: {
                    Label("Bearbeiten", systemImage: "pencil").labelStyle(.iconOnly)
                }
                .help("Bearbeiten")
                .accessibilityIdentifier("recipe.edit")
#endif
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
#if os(macOS)
        .task(id: recipeID) {
            // Moving to another recipe finishes the section that was open on the last one.
            if let edit = macEdit, edit.draft.id != recipeID { _ = await commitMacEdit() }
            if MacRecipeEditRequest.shared.renameRecipeID == recipeID, let recipe {
                MacRecipeEditRequest.shared.renameRecipeID = nil
                macEdit = MacRecipeEdit(section: .title, draft: recipe, original: recipe)
            }
            // Snapshot runs can show a section open: ROMANESCO_SNAPSHOT_PLANNER_POSE=edit-<section>.
            if let section = MacSnapshotDriver.shared.editSectionPose, let recipe, macEdit == nil {
                macEdit = MacRecipeEdit(section: section, draft: recipe, original: recipe)
            }
            // edit-save: change the ingredients and save them through the in-place path.
            if MacSnapshotDriver.shared.plannerPose == "edit-save", let recipe, macEdit == nil,
               MacSnapshotDriver.shared.beginPose() {
                var draft = recipe
                draft.rawIngredients += "\n1 snapshot test line"
                macEdit = MacRecipeEdit(section: .ingredients, draft: draft, original: recipe)
                let saved = await commitMacEdit()
                let stored = model.recipes.first { $0.id == recipeID }?.rawIngredients ?? ""
                MacSnapshotDriver.shared.note("edit-save saved=\(saved) open=\(macEdit != nil) stored=\(stored.hasSuffix("1 snapshot test line"))")
            }
        }
#endif
    }
    @ViewBuilder private func detail(_ recipe: Recipe) -> some View {
#if os(macOS)
        macDetail(recipe)
#else
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                recipeHero(recipe)
                VStack(alignment: .leading, spacing: 18) {
                    Text(recipe.name).font(.largeTitle.bold()).accessibilityIdentifier("recipe.title")
                    if !recipe.descriptionText.isEmpty { Text(recipe.descriptionText).foregroundStyle(RomanescoTheme.secondaryInk) }
                    scalingControl(recipe)
                    categorySummary(recipe)
                    metadata(recipe)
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
#endif
    }

#if os(macOS)
    /// The Mac recipe page: a full-width photo header, then the ingredients above the
    /// directions in one reading column at every width.
    private func macDetail(_ recipe: Recipe) -> some View {
        let width = macDetailWidth
        let inset: CGFloat = width >= 1000 ? 48 : 32
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                macHeader(recipe, width: width, inset: inset)
                VStack(alignment: .leading, spacing: 28) {
                    macFactsSection(recipe)
                    if !recipe.descriptionText.isEmpty || isEditing(.description) {
                        macTextSection(.description, name: String(localized: "Beschreibung"),
                                       text: \.descriptionText, placeholder: String(localized: "Beschreibung")) {
                            Text(recipe.descriptionText)
                                .foregroundStyle(RomanescoTheme.secondaryInk)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.trailing, 110)
                        }
                    }
                    macIngredientsSection(recipe)
                    macDirectionsSection(recipe)
                    if !recipe.notes.isEmpty || isEditing(.notes) {
                        macTextSection(.notes, name: String(localized: "Notizen"),
                                       text: \.notes, placeholder: String(localized: "Notizen"), heading: "Notizen") {
                            RecipeSection(title: "Notizen", text: recipe.notes)
                        }
                    }
                    if !recipe.nutritionText.isEmpty || isEditing(.nutrition) {
                        macTextSection(.nutrition, name: String(localized: "Nährwerte"),
                                       text: \.nutritionText, placeholder: String(localized: "Nährwerte"), heading: "Nährwerte") {
                            RecipeSection(title: "Nährwerte", text: recipe.nutritionText)
                        }
                    }
                    macAddRow(recipe)
                }
                // The Mac's 13 pt body is too small to cook from; 15 pt reads at arm's length.
                .font(.title3)
                .padding(.horizontal, inset)
                .padding(.top, 24)
                .padding(.bottom, 40)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { macDetailWidth = $0 }
        .background(RomanescoTheme.canvas)
    }

    private func macHeader(_ recipe: Recipe, width: CGFloat, inset: CGFloat) -> some View {
        Group {
            if recipe.photos.isEmpty {
                HStack(alignment: .top) {
                    macRecipeTitle(recipe)
                        .foregroundStyle(RomanescoTheme.primaryInk)
                    Spacer(minLength: 12)
                    macPhotoButton(recipe)
                }
                .padding(.horizontal, inset)
                .padding(.top, 28)
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                // Edge to edge, like a cookbook's opening photo; its height follows the pane
                // so a wide window gets a generous picture without pushing the recipe away.
                // The photo sits in an overlay of a fixed-height spacer, so a filling image can
                // never ask for more width than the pane has.
                Color.clear
                    .frame(maxWidth: .infinity)
                    .frame(height: min(440, max(240, width * 0.4)))
                    .overlay { recipeHero(recipe) }
                    .clipped()
                    .overlay(alignment: .topTrailing) {
                        macPhotoButton(recipe)
                            .padding(16)
                            .opacity(macPhotoHovered || isEditing(.photos) ? 1 : 0)
                            .allowsHitTesting(macPhotoHovered || isEditing(.photos))
                    }
                    .onHover { macPhotoHovered = $0 }
                    .overlay(alignment: .bottomLeading) {
                        macRecipeTitle(recipe)
                            .padding(.horizontal, inset)
                            .padding(.top, 72)
                            .padding(.bottom, 24)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .foregroundStyle(RomanescoTheme.photoCaption)
                            .background {
                                LinearGradient(
                                    stops: [
                                        .init(color: RomanescoTheme.photoShade.opacity(0), location: 0),
                                        .init(color: RomanescoTheme.photoShade.opacity(0.62), location: 0.55),
                                        .init(color: RomanescoTheme.photoShade.opacity(0.8), location: 1)
                                    ],
                                    startPoint: .top, endPoint: .bottom
                                )
                                .allowsHitTesting(false)
                            }
                    }
            }
        }
    }

    private func metadataValues(_ recipe: Recipe) -> [(String, String)] {
        [
            (String(localized: "Vorbereitung"), RecipeDurationFormatting.displayText(recipe.prepTimeText, locale: RomanescoLocalization.locale)),
            (String(localized: "Kochen"), RecipeDurationFormatting.displayText(recipe.cookTimeText, locale: RomanescoLocalization.locale)),
            (String(localized: "Gesamt"), RecipeDurationFormatting.displayText(recipe.totalTimeText, locale: RomanescoLocalization.locale))
        ].filter { !$0.1.isEmpty }
    }

    /// Times and the source on one quiet line under the photo, instead of a boxed table.
    private func macFacts(_ recipe: Recipe, editButton: MacSectionEditButton) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 28) {
            if metadataValues(recipe).isEmpty {
                Text("Keine Zeiten angegeben").foregroundStyle(RomanescoTheme.secondaryInk)
            }
            ForEach(metadataValues(recipe), id: \.0) { title, value in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(title).foregroundStyle(RomanescoTheme.secondaryInk)
                    Text(value).fontWeight(.semibold).foregroundStyle(RomanescoTheme.primaryInk)
                }
                .accessibilityElement(children: .combine)
            }
            Spacer(minLength: 12)
            if let url = recipe.sourceURL {
                Link(destination: url) {
                    Label(recipe.sourceName.isEmpty ? String(localized: "Quelle öffnen") : recipe.sourceName, systemImage: "safari")
                        .lineLimit(1)
                }
                .foregroundStyle(RomanescoTheme.secondaryInk)
                .help(url.absoluteString)
            }
            editButton
        }
        .font(.body)
    }

    private func macFactsSection(_ recipe: Recipe) -> some View {
        MacEditableSection(
            name: String(localized: "Details"),
            isEditing: isEditing(.facts),
            placesButtonItself: true,
            onEdit: { beginMacEdit(.facts) },
            onCancel: cancelMacEdit,
            onDone: finishMacEdit
        ) { button in
            macFacts(recipe, editButton: button)
        } editor: {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 10) {
                macField("Portionen", text: draftBinding(\.servingsText), prompt: Text("4 Portionen"))
                macField("Vorbereitung", text: draftDurationBinding(\.prepTimeText), prompt: Text(verbatim: "15 min"))
                macField("Kochen", text: draftDurationBinding(\.cookTimeText), prompt: Text(verbatim: "30 min"))
                macField("Gesamt", text: draftDurationBinding(\.totalTimeText), prompt: Text(verbatim: "45 min"))
                macField("Quelle", text: draftBinding(\.sourceName), prompt: Text("Name"))
                macField("Link", text: Binding(
                    get: { macEdit?.draft.sourceURL?.absoluteString ?? "" },
                    set: { macEdit?.draft.sourceURL = URL(string: $0.trimmingCharacters(in: .whitespaces)) }
                ), prompt: Text(verbatim: "https://…"))
            }
            .font(.body)
            .padding(16)
            .background(RomanescoTheme.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(RomanescoTheme.accent, lineWidth: 1.5)
            }
        }
    }

    private func macField(_ title: LocalizedStringKey, text: Binding<String>, prompt: Text) -> some View {
        GridRow {
            Text(title).foregroundStyle(RomanescoTheme.secondaryInk).gridColumnAlignment(.trailing)
            TextField(title, text: text, prompt: prompt)
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 420)
        }
    }

    private func macIngredientsSection(_ recipe: Recipe) -> some View {
        MacEditableSection(
            name: String(localized: "Zutaten"),
            isEditing: isEditing(.ingredients),
            placesButtonItself: true,
            onEdit: { beginMacEdit(.ingredients) },
            onCancel: cancelMacEdit,
            onDone: finishMacEdit
        ) { button in
            if recipe.rawIngredients.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("Zutaten").font(RecipeSection.headingFont)
                        Spacer()
                        button
                    }
                    scalingControl(recipe)
                }
            } else {
                ScaledIngredientSection(
                    recipe: recipe,
                    multiplier: multiplierBinding,
                    measurementSystem: measurementSystem,
                    convertToDefault: $convertToDefault,
                    accessory: AnyView(button)
                )
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RomanescoTheme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(RomanescoTheme.divider) }
            }
        } editor: {
            VStack(alignment: .leading, spacing: 8) {
                Text("Zutaten").font(RecipeSection.headingFont)
                Text("Eine Zutat pro Zeile")
                    .font(.callout)
                    .foregroundStyle(RomanescoTheme.secondaryInk)
                MacSectionTextEditor(text: draftBinding(\.rawIngredients), placeholder: String(localized: "200 g Mehl"), minLines: 6)
            }
        }
    }

    private func macDirectionsSection(_ recipe: Recipe) -> some View {
        MacEditableSection(
            name: String(localized: "Zubereitung"),
            isEditing: isEditing(.directions),
            onEdit: { beginMacEdit(.directions) },
            onCancel: cancelMacEdit,
            onDone: finishMacEdit
        ) { _ in
            if recipe.directions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text("Zubereitung").font(RecipeSection.headingFont)
            } else {
                MacDirectionSteps(text: recipe.directions)
            }
        } editor: {
            VStack(alignment: .leading, spacing: 8) {
                Text("Zubereitung").font(RecipeSection.headingFont)
                Text("Schritte durch eine Leerzeile trennen")
                    .font(.callout)
                    .foregroundStyle(RomanescoTheme.secondaryInk)
                MacSectionTextEditor(text: draftBinding(\.directions), placeholder: String(localized: "Zubereitung"), minLines: 8)
            }
        }
    }

    /// A plain text section (description, notes, nutrition) that edits in place.
    private func macTextSection<Display: View>(
        _ section: MacRecipeSection,
        name: String,
        text: WritableKeyPath<Recipe, String>,
        placeholder: String,
        heading: LocalizedStringKey? = nil,
        @ViewBuilder display: @escaping () -> Display
    ) -> some View {
        MacEditableSection(
            name: name,
            isEditing: isEditing(section),
            onEdit: { beginMacEdit(section) },
            onCancel: cancelMacEdit,
            onDone: finishMacEdit
        ) { _ in
            display()
        } editor: {
            VStack(alignment: .leading, spacing: 8) {
                if let heading { Text(heading).font(RecipeSection.headingFont) }
                MacSectionTextEditor(text: draftBinding(text), placeholder: placeholder)
            }
        }
    }

    /// Quiet links for the optional sections a recipe doesn't have yet.
    @ViewBuilder private func macAddRow(_ recipe: Recipe) -> some View {
        let missing: [(MacRecipeSection, String)] = [
            (.description, String(localized: "Beschreibung")),
            (.notes, String(localized: "Notizen")),
            (.nutrition, String(localized: "Nährwerte"))
        ].filter { section, _ in
            switch section {
            case .description: recipe.descriptionText.isEmpty && !isEditing(.description)
            case .notes: recipe.notes.isEmpty && !isEditing(.notes)
            case .nutrition: recipe.nutritionText.isEmpty && !isEditing(.nutrition)
            default: false
            }
        }
        if !missing.isEmpty {
            HStack(spacing: 16) {
                ForEach(missing, id: \.0) { section, title in
                    Button { beginMacEdit(section) } label: {
                        Label(title, systemImage: "plus")
                    }
                    .buttonStyle(.plain)
                }
            }
            .font(.callout)
            .foregroundStyle(RomanescoTheme.secondaryInk)
        }
    }

    // MARK: In-place editing

    private func isEditing(_ section: MacRecipeSection) -> Bool { macEdit?.section == section }

    private func draftBinding(_ keyPath: WritableKeyPath<Recipe, String>) -> Binding<String> {
        Binding(get: { macEdit?.draft[keyPath: keyPath] ?? "" },
                set: { macEdit?.draft[keyPath: keyPath] = $0 })
    }

    /// Durations are stored locale-neutral; the field shows and accepts the localized form,
    /// as the editor sheet does.
    private func draftDurationBinding(_ keyPath: WritableKeyPath<Recipe, String>) -> Binding<String> {
        Binding(
            get: { RecipeDurationFormatting.displayText(macEdit?.draft[keyPath: keyPath] ?? "", locale: RomanescoLocalization.locale) },
            set: { macEdit?.draft[keyPath: keyPath] = $0 }
        )
    }

    /// Opens a section, first finishing the one that is open.
    private func beginMacEdit(_ section: MacRecipeSection) {
        Task {
            if macEdit != nil, macEdit?.section != section {
                guard await commitMacEdit() else { return }
            }
            guard macEdit == nil, let recipe else { return }
            withAnimation(.easeOut(duration: 0.15)) {
                macEdit = MacRecipeEdit(section: section, draft: recipe, original: recipe)
            }
        }
    }

    private func cancelMacEdit() {
        withAnimation(.easeOut(duration: 0.15)) { macEdit = nil }
    }

    private func finishMacEdit() {
        Task { _ = await commitMacEdit() }
    }

    /// Saves the open section with the revision it started from. A conflicting change from
    /// another device fails the save; the section then stays open with the typed text.
    @discardableResult
    private func commitMacEdit() async -> Bool {
        guard var edit = macEdit else { return true }
        if edit.section == .title, edit.draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            edit.draft.name = edit.original.name
        }
        guard edit.draft != edit.original else {
            withAnimation(.easeOut(duration: 0.15)) { macEdit = nil }
            return true
        }
        guard await model.save(edit.draft, expectedRevision: edit.original.revisionID) else { return false }
        registerUndo(restoring: edit.original)
        withAnimation(.easeOut(duration: 0.15)) { macEdit = nil }
        return true
    }

    /// Saves a one-click change (rating) right away, after finishing any open section.
    private func saveMacChange(_ change: @escaping (inout Recipe) -> Void) {
        Task {
            guard await commitMacEdit(), let original = recipe else { return }
            var changed = original
            change(&changed)
            guard changed != original else { return }
            if await model.save(changed, expectedRevision: original.revisionID) {
                registerUndo(restoring: original)
            }
        }
    }

    /// ⌘Z puts back the recipe as it was before the last finished edit.
    private func registerUndo(restoring previous: Recipe) {
        let model = model
        undoManager?.registerUndo(withTarget: MacRecipeEditRequest.shared) { _ in
            Task { @MainActor in
                guard let current = model.recipes.first(where: { $0.id == previous.id }) else { return }
                _ = await model.save(previous, expectedRevision: current.revisionID)
            }
        }
        undoManager?.setActionName(String(localized: "Rezept bearbeiten"))
    }
#endif

    private func scalingControl(_ recipe: Recipe) -> some View {
        RecipeScalingCard(servingsText: recipe.servingsText, multiplier: multiplierBinding)
    }

#if os(macOS)
    /// Title, stars and categories. Clicking the title renames the recipe in place
    /// (Return saves, Esc cancels); pointing at the block reveals all five stars to rate.
    private func macRecipeTitle(_ recipe: Recipe) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            MacRatingStars(rating: recipe.rating, showsEmpty: macTitleHovered) { value in
                saveMacChange { $0.rating = value }
            }
            if isEditing(.title) {
                TextField("Name", text: draftBinding(\.name))
                    .textFieldStyle(.plain)
                    .font(.largeTitle.bold())
                    .onSubmit(finishMacEdit)
                    .onExitCommand(perform: cancelMacEdit)
                    .accessibilityIdentifier("recipe.title.field")
                    .modifier(MacFocusOnAppear())
            } else {
                Text(recipe.name)
                    .font(.largeTitle.bold())
                    .fixedSize(horizontal: false, vertical: true)
                    .contentShape(Rectangle())
                    .onTapGesture { beginMacEdit(.title) }
                    .pointerStyle(.horizontalText)
                    .help("Zum Umbenennen klicken")
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityAction(named: Text("Umbenennen")) { beginMacEdit(.title) }
                    .accessibilityIdentifier("recipe.title")
            }
            categorySummary(recipe)
                .font(.subheadline)
        }
        .onHover { macTitleHovered = $0 }
    }

    /// Hovering the photo offers to change the recipe's photos, in a popover with the same
    /// controls as the editor sheet.
    private func macPhotoButton(_ recipe: Recipe) -> some View {
        Button { beginMacEdit(.photos) } label: {
            Label(recipe.photos.isEmpty ? String(localized: "Foto hinzufügen") : String(localized: "Fotos bearbeiten"),
                  systemImage: "photo")
                .font(.callout.weight(.medium))
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
        .controlSize(.small)
        .popover(isPresented: Binding(
            get: { isEditing(.photos) },
            set: { if !$0, isEditing(.photos) { finishMacEdit() } }
        ), arrowEdge: .bottom) {
            VStack(spacing: 0) {
                Form { RecipePhotoEditor(recipe: Binding(
                    get: { macEdit?.draft ?? recipe },
                    set: { macEdit?.draft = $0 }
                )) }
                .formStyle(.grouped)
                HStack {
                    Spacer()
                    Button("Abbrechen", action: cancelMacEdit).keyboardShortcut(.cancelAction)
                    Button("Fertig", action: finishMacEdit)
                        .keyboardShortcut(.defaultAction)
                        .buttonStyle(.borderedProminent)
                        .tint(RomanescoTheme.accent)
                }
                .padding(12)
            }
            .frame(width: 440, height: 420)
        }
        .accessibilityIdentifier("recipe.editPhotos")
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
        let values = [
            (String(localized: "Vorbereitung"), RecipeDurationFormatting.displayText(recipe.prepTimeText, locale: RomanescoLocalization.locale)),
            (String(localized: "Kochen"), RecipeDurationFormatting.displayText(recipe.cookTimeText, locale: RomanescoLocalization.locale)),
            (String(localized: "Gesamt"), RecipeDurationFormatting.displayText(recipe.totalTimeText, locale: RomanescoLocalization.locale))
        ].filter { !$0.1.isEmpty }
        if !values.isEmpty {
#if os(macOS)
            HStack(alignment: .top, spacing: 0) {
                ForEach(values, id: \.0) { title, value in
                    if title != values.first?.0 {
                        Rectangle().fill(RomanescoTheme.divider).frame(width: 1)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(title).font(.subheadline).foregroundStyle(RomanescoTheme.secondaryInk)
                        Text(value).font(.headline)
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
                    ForEach(values, id: \.0) { title, value in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(title).font(.caption).foregroundStyle(RomanescoTheme.secondaryInk)
                            Text(value).font(.headline)
                        }
                        .accessibilityElement(children: .combine)
                        .padding()
                        .background(RomanescoTheme.surface, in: RoundedRectangle(cornerRadius: 12))
                        .overlay { RoundedRectangle(cornerRadius: 12).stroke(RomanescoTheme.divider, lineWidth: 1) }
                    }
                }
            }
#endif
        }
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
#if os(macOS)
        // The text sits outside the Stepper so it shares the "Zutaten" heading's baseline; a
        // Stepper reports no text baseline of its own.
        // A control chip in the same family as the Metric toggle, so the servings read as
        // a setting rather than as the first ingredient line.
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text(servings ?? String(localized: "Menge"))
            Text(verbatim: "·").foregroundStyle(RomanescoTheme.secondaryInk)
            Text(scale).monospacedDigit().foregroundStyle(RomanescoTheme.secondaryInk)
            Stepper("", value: $multiplier, in: 0.25...20, step: 0.25)
                .labelsHidden()
                .controlSize(.mini)
                .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
        }
        // Same capsule height as the Metric toggle beside it.
        .font(.callout.weight(.medium))
        .padding(.leading, 10)
        .padding(.trailing, 5)
        .padding(.vertical, 1)
        .background(RomanescoTheme.wash, in: Capsule())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(servings ?? String(localized: "Menge"))
        .accessibilityValue(RomanescoLocalization.format(
            "recipe.scale.accessibilityValue",
            table: "Generated",
            scale
        ))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: multiplier = min(20, multiplier + 0.25)
            case .decrement: multiplier = max(0.25, multiplier - 0.25)
            @unknown default: break
            }
        }
        .accessibilityIdentifier("recipe.scale")
#else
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
    /// On the Mac, the section's edit pill, shown beside the Metric toggle.
    var accessory: AnyView? = nil

    private var measurementToggle: some View {
        MeasurementSystemToggleButton(
            isConverted: $convertToDefault,
            system: measurementSystem
        )
        .accessibilityIdentifier("recipe.convertMeasurements")
    }

    var body: some View {
        if !recipe.rawIngredients.isEmpty {
            VStack(alignment: .leading, spacing: 9) {
#if os(macOS)
                // One line when the column allows it; otherwise the servings control moves
                // under the heading instead of squeezing it.
                // Chips are centred on the heading, not on its baseline, so they sit in the
                // middle of the line instead of hanging below the large title.
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .center) {
                        Text("Zutaten").font(RecipeSection.headingFont).fixedSize()
                        RecipeScalingCard(servingsText: recipe.servingsText, multiplier: $multiplier)
                            .fixedSize()
                            .padding(.leading, 8)
                        Spacer(minLength: 8)
                        accessory?.fixedSize()
                        measurementToggle.fixedSize()
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .center) {
                            Text("Zutaten").font(RecipeSection.headingFont).fixedSize()
                            Spacer(minLength: 8)
                            accessory?.fixedSize()
                            measurementToggle.fixedSize()
                        }
                        RecipeScalingCard(servingsText: recipe.servingsText, multiplier: $multiplier)
                    }
                }
#else
                HStack(alignment: .firstTextBaseline) {
                    Text("Zutaten").font(RecipeSection.headingFont)
                    Spacer()
                    measurementToggle
                }
#endif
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
        guard let scaled = RecipeYieldText.scaled(trimmed, by: multiplier) else {
            return trimmed
        }
        let number: (Double) -> String = {
            $0.formatted(.number.locale(.autoupdatingCurrent).precision(.fractionLength(0...2)))
        }
        let quantity = number(scaled.lower) + (scaled.upper.map { "–" + number($0) } ?? "")
        // An authored label ("pancakes", "Bleche") is user text: keep it as written.
        if let label = scaled.label {
            return "\(quantity) \(label)"
        }
        return RomanescoLocalization.format(
            scaled.isSingular ? "recipe.servings.one" : "recipe.servings.many",
            table: "Generated",
            quantity
        )
    }
}

#if os(macOS)
/// Directions as numbered steps, one per paragraph. A short line ending in a colon
/// ("For the sauce:") is a subheading and is not numbered.
struct MacDirectionSteps: View {
    let text: String

    private enum Part: Identifiable {
        case heading(String, Int)
        case step(String, number: Int, index: Int)
        var id: Int { switch self { case .heading(_, let index), .step(_, _, let index): index } }
    }

    private var parts: [Part] {
        var number = 0
        return RecipeDirectionFormatting.withBlankLines(text)
            .components(separatedBy: "\n\n")
            .enumerated()
            .map { index, paragraph in
                if paragraph.hasSuffix(":"), paragraph.count <= 60 { return .heading(paragraph, index) }
                number += 1
                return .step(paragraph, number: number, index: index)
            }
    }

    var body: some View {
        if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                Text("Zubereitung").font(RecipeSection.headingFont)
                ForEach(parts) { part in
                    switch part {
                    case .heading(let line, _):
                        Text(line).font(.headline).padding(.top, 6)
                    case .step(let line, let number, _):
                        HStack(alignment: .firstTextBaseline, spacing: 14) {
                            // A small badge, so the step number never reads as part of the text.
                            Text(verbatim: "\(number)")
                                .font(.subheadline.weight(.bold))
                                .monospacedDigit()
                                .foregroundStyle(RomanescoTheme.accent)
                                .frame(width: 26, height: 26)
                                .background(RomanescoTheme.wash, in: Circle())
                                .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 5 }
                                .accessibilityHidden(true)
                            Text(line)
                                .lineSpacing(3)
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
    }
}
#endif

struct RecipeSection: View {
    let title: String; let text: String
#if os(macOS)
    static let headingFont = Font.title.bold()
#else
    static let headingFont = Font.title2.bold()
#endif
    var body: some View { if !text.isEmpty { VStack(alignment: .leading, spacing: 8) { Text(LocalizedStringKey(title)).font(Self.headingFont); Text(text).textSelection(.enabled) } } }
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
