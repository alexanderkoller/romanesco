import SwiftUI
import RomanescoKit

struct ShoppingView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var newItem = ""
    @State private var editing: ShoppingItem?
    @State private var inspecting: ShoppingAggregateSelection?
    @State private var confirmClear = false
    @State private var showAisleOrder = false
    @State private var recentlyCleared: [ShoppingItem] = []
    @State private var undoToken = UUID()
    @State private var projection = ShoppingListProjection()
    @FocusState private var newItemFocused: Bool
    @AppStorage("measurements.defaultSystem") private var measurementSystem = MeasurementSystem.metric
    @AppStorage(MeasurementPreferenceDefaults.cupDisplayKey) private var cupDisplay = CupDisplayConvention.convertToMetric
    private var projectionInput: ShoppingProjectionInput {
        ShoppingProjectionInput(
            items: model.shoppingItems,
            aisleOrder: model.aisleOrder,
            measurementSystem: measurementSystem,
            decisions: model.measurementDecisions,
            inferences: model.cupWeightInferences,
            cupDisplay: cupDisplay,
            symbols: RomanescoLocalization.measurementUnitSymbols
        )
    }
    private var itemLineLimit: Int? { dynamicTypeSize.isAccessibilitySize ? nil : 2 }
    private var sourceLineLimit: Int? { dynamicTypeSize.isAccessibilitySize ? 2 : 1 }
    var body: some View {
        List {
            Section {
                HStack {
                    TextField("Eintrag hinzufügen", text: $newItem).onSubmit(add)
                        .focused($newItemFocused).accessibilityIdentifier("shopping.newItem")
                    Button(action: add) { Image(systemName: "plus.circle.fill") }
                        .accessibilityLabel("Artikel hinzufügen")
                        .accessibilityIdentifier("shopping.add")
                        .disabled(newItem.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            if model.shoppingItems.isEmpty {
                Section {
                    RomanescoEmptyState(
                        title: String(localized: "Einkaufsliste ist leer"),
                        systemImage: "cart",
                        message: String(localized: "Füge einen Artikel hinzu oder übernimm Zutaten aus einem Rezept.")
                    ) {
                        Button("Eintrag hinzufügen") { newItemFocused = true }
                            .buttonStyle(.bordered)
                    }
                    .frame(maxWidth: .infinity, minHeight: 320)
                    .listRowBackground(RomanescoTheme.canvas)
                    .listRowSeparator(.hidden)
                }
            }
            ForEach(projection.sections) { section in
                Section {
                    ForEach(section.rows) { row in
                        aggregateRow(row.aggregate, items: row.items)
                    }
                } header: { categoryHeader(section.aisle) }
            }
            if !projection.purchased.isEmpty {
                Section {
                    ForEach(projection.purchased) { individualRow($0) }
                    Button(RomanescoLocalization.format(
                        "shopping.removePurchased",
                        table: "Generated",
                        projection.purchased.count
                    ), role: .destructive) { confirmClear = true }
                } header: {
                    Label("Gekauft", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(RomanescoTheme.success).textCase(nil)
                }
            }
        }
        .romanescoScrollableBackground()
        .romanescoPrimaryListPresentation()
#if os(macOS)
        .frame(maxWidth: 900)
        .frame(maxWidth: .infinity, alignment: .leading)
#endif
        .navigationTitle("Einkauf")
        .romanescoInlineNavigationTitle()
        .environment(\.defaultMinListRowHeight, 34)
        .safeAreaInset(edge: .bottom) {
            if !recentlyCleared.isEmpty {
                HStack(spacing: 12) {
                    Text("\(recentlyCleared.count) Artikel entfernt")
                        .font(.subheadline)
                    Spacer()
                    Button("Rückgängig") { undoClear() }
                        .font(.subheadline.weight(.semibold))
                        .accessibilityIdentifier("shopping.undoClear")
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.ultraThinMaterial)
            }
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { showAisleOrder = true } label: {
                    Label("Kategorien ordnen", systemImage: "arrow.up.arrow.down")
                }
                .help("Kategorien ordnen")
                .accessibilityIdentifier("shopping.reorderAisles")
            }
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Fertig") { newItemFocused = false }.accessibilityIdentifier("shopping.keyboardDone")
            }
        }
        .sheet(item: $editing) { ShoppingItemEditor(item: $0) }
        .sheet(item: $inspecting) { ShoppingAggregateDetailView(selection: $0) }
        .sheet(isPresented: $showAisleOrder) { ShoppingAisleOrderView() }
        .task(id: projectionInput) {
            let input = projectionInput
            let updated = await Task.detached(priority: .userInitiated) {
                ShoppingListProjection(
                    items: input.items,
                    aisleOrder: input.aisleOrder,
                    system: input.measurementSystem,
                    decisions: input.decisions,
                    inferences: input.inferences,
                    cupDisplay: input.cupDisplay,
                    symbols: input.symbols
                )
            }.value
            guard !Task.isCancelled else { return }
            projection = updated
        }
        .task(id: model.shoppingItems.map(\.displayText)) {
            await model.inferCupWeights(inRawLines: model.shoppingItems.map(\.displayText))
        }
        .confirmationDialog("Gekaufte Artikel entfernen?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button(RomanescoLocalization.format(
                "shopping.removeItems",
                table: "Generated",
                projection.purchased.count
            ), role: .destructive) { clearPurchased() }
            Button("Abbrechen", role: .cancel) {}
        } message: { Text("Die gekauften Artikel werden aus der gemeinsamen Liste entfernt.") }
    }
    private func categoryHeader(_ aisle: Aisle) -> some View {
        HStack(spacing: 8) {
            Capsule().fill(RomanescoTheme.category(aisle)).frame(width: 4, height: 14)
            Text(aisle.localizedDisplayName).foregroundStyle(RomanescoTheme.primaryInk)
        }
        .textCase(nil)
        .accessibilityElement(children: .combine)
    }
    @ViewBuilder private func aggregateRow(_ aggregate: AggregatedIngredientMeasurement, items: [ShoppingItem]) -> some View {
        HStack(spacing: 6) {
            Button { Task { await model.setPurchased(items, purchased: true) } } label: {
                HStack(spacing: 8) {
                    Image(systemName: "square").font(.body).foregroundStyle(RomanescoTheme.secondaryInk)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(aggregate.displayText).font(.body).lineLimit(itemLineLimit)
                        Text(sourceSummary(items)).font(.caption2).foregroundStyle(RomanescoTheme.secondaryInk).lineLimit(sourceLineLimit)
                    }
                    Spacer(minLength: 2)
                }.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(RomanescoLocalization.format(
                "shopping.aggregate.unpurchased",
                table: "Generated",
                aggregate.displayText,
                sourceSummary(items)
            ))
            .accessibilityHint("Doppeltippen, um alle enthaltenen Einträge als gekauft zu markieren")
            .accessibilityIdentifier(items.count == 1 ? "shopping.item.\(items[0].id.uuidString)" : "shopping.aggregate.\(aggregate.id)")

            if let review = aggregate.reviews.first {
                MeasurementReviewButton(review: review)
            }

            Menu {
                ForEach(model.aisleOrder, id: \.self) { aisle in
                    Button { Task { await model.move(items, to: aisle) } } label: {
                        Label(aisle.localizedDisplayName, systemImage: items.first?.aisle == aisle ? "checkmark" : "folder")
                    }
                }
                Divider()
                if items.count == 1, let item = items.first {
                    Button("Artikel bearbeiten", systemImage: "pencil") { editing = item }
                } else {
                    Button(RomanescoLocalization.format(
                        "shopping.showContributions",
                        table: "Generated",
                        items.count
                    ), systemImage: "list.bullet") {
                        inspecting = ShoppingAggregateSelection(title: aggregate.displayText, items: items)
                    }
                }
            } label: {
                Image(systemName: "ellipsis.circle").font(.body).foregroundStyle(.secondary)
            }
            .accessibilityLabel(RomanescoLocalization.format(
                "shopping.aggregate.options",
                table: "Generated",
                aggregate.displayText
            ))
        }
        .listRowInsets(EdgeInsets(top: 3, leading: 16, bottom: 3, trailing: 12))
        .listRowBackground(RomanescoTheme.surface)
        .accessibilityElement(children: .contain)
        .swipeActions {
            if items.count == 1, let item = items.first {
                Button(role: .destructive) { Task { await model.delete(item) } } label: { Label("Löschen", systemImage: "trash") }
            } else {
                Button { inspecting = ShoppingAggregateSelection(title: aggregate.displayText, items: items) } label: {
                    Label("Beiträge", systemImage: "list.bullet")
                }.tint(RomanescoTheme.information)
            }
        }
    }

    @ViewBuilder private func individualRow(_ item: ShoppingItem) -> some View {
        HStack(spacing: 6) {
            Button { var value = item; value.purchased.toggle(); Task { await model.save(value) } } label: {
                HStack(spacing: 8) {
                    Image(systemName: item.purchased ? "checkmark.square.fill" : "square")
                        .font(.body).foregroundStyle(item.purchased ? RomanescoTheme.success : RomanescoTheme.secondaryInk)
                    Text(item.displayText)
                        .font(.body)
                        .lineLimit(itemLineLimit)
                        .strikethrough(item.purchased)
                        .foregroundStyle(item.purchased ? .secondary : .primary)
                    Spacer(minLength: 2)
                }.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(RomanescoLocalization.format(
                item.purchased ? "shopping.item.purchased" : "shopping.item.unpurchased",
                table: "Generated",
                item.displayText
            ))
            .accessibilityHint("Doppeltippen, um den Einkaufsstatus zu ändern")
            .accessibilityIdentifier("shopping.item.\(item.id.uuidString)")

            Menu {
                ForEach(model.aisleOrder, id: \.self) { aisle in
                    Button {
                        var value = item; value.aisle = aisle
                        Task { await model.save(value) }
                    } label: {
                        Label(aisle.localizedDisplayName, systemImage: item.aisle == aisle ? "checkmark" : "folder")
                    }
                }
                Divider()
                Button("Artikel bearbeiten", systemImage: "pencil") { editing = item }
            } label: {
                Image(systemName: "ellipsis.circle").font(.body).foregroundStyle(.secondary)
            }
            .accessibilityLabel(RomanescoLocalization.format(
                "shopping.item.category",
                table: "Generated",
                item.displayText
            ))
            .accessibilityIdentifier("shopping.category.\(item.id.uuidString)")
        }
        .listRowInsets(EdgeInsets(top: 3, leading: 16, bottom: 3, trailing: 12))
        .listRowBackground(RomanescoTheme.surface)
        .accessibilityElement(children: .contain)
        .contextMenu {
            Button("Bearbeiten", systemImage: "pencil") { editing = item }
            Button("Löschen", systemImage: "trash", role: .destructive) {
                Task { await model.delete(item) }
            }
        }
        .swipeActions(edge: .leading) { Button("Bearbeiten", systemImage: "pencil") { editing = item }.tint(RomanescoTheme.information) }
        .swipeActions { Button(role: .destructive) { Task { await model.delete(item) } } label: { Label("Löschen", systemImage: "trash") } }
    }
    private func sourceSummary(_ items: [ShoppingItem]) -> String {
        let recipes = Set(items.compactMap(\.recipeNameSnapshot))
        if items.count == 1 {
            return recipes.first ?? RomanescoLocalization.text("shopping.source.manual", table: "Generated")
        }
        if recipes.count == items.count {
            return RomanescoLocalization.format("shopping.source.recipeCount", table: "Generated", recipes.count)
        }
        return RomanescoLocalization.format("shopping.source.entryCount", table: "Generated", items.count)
    }
    private func clearPurchased() {
        Task {
            guard let cleared = await model.clearPurchased(), !cleared.isEmpty else { return }
            recentlyCleared = cleared
            let token = UUID()
            undoToken = token
            try? await Task.sleep(for: .seconds(10))
            if undoToken == token { recentlyCleared = [] }
        }
    }
    private func undoClear() {
        let values = recentlyCleared
        Task {
            if await model.restoreShoppingItems(values) {
                recentlyCleared = []
                undoToken = UUID()
            }
        }
    }
    private func add() { let value = newItem; Task { if await model.addManual(value) { newItem = ""; newItemFocused = false } } }
}

private struct ShoppingProjectionInput: Hashable, Sendable {
    let items: [ShoppingItem]
    let aisleOrder: [Aisle]
    let measurementSystem: MeasurementSystem
    let decisions: [String: CupWeightDecision]
    let inferences: [String: IngredientCupWeightInference]
    let cupDisplay: CupDisplayConvention
    let symbols: IngredientMeasurementUnitSymbols
}

private struct ShoppingAggregateSelection: Identifiable {
    let id = UUID()
    let title: String
    let items: [ShoppingItem]
}

private struct ShoppingAggregateDetailView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let selection: ShoppingAggregateSelection
    @State private var editing: ShoppingItem?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(selection.items) { item in
                        Button { editing = item } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(IngredientMeasurementFormatter.formatLine(
                                    item.displayText,
                                    multiplier: item.multiplier,
                symbols: RomanescoLocalization.measurementUnitSymbols
                                ))
                                    .foregroundStyle(RomanescoTheme.primaryInk)
                                Text(item.recipeNameSnapshot ?? String(localized: "Manueller Eintrag"))
                                    .font(.caption).foregroundStyle(RomanescoTheme.secondaryInk)
                            }
                        }
                        .swipeActions {
                            Button(role: .destructive) { Task { await model.delete(item) } } label: {
                                Label("Löschen", systemImage: "trash")
                            }
                        }
                    }
                } header: {
                    Text(selection.title)
                } footer: {
                    Text("Die Beiträge bleiben getrennt gespeichert, damit Änderungen und Synchronisierung nachvollziehbar bleiben.")
                }
            }
            .romanescoScrollableBackground()
            .navigationTitle("Zusammengefasster Artikel")
            .romanescoInlineNavigationTitle()
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } } }
            .sheet(item: $editing) { ShoppingItemEditor(item: $0) }
        }
    }
}

private struct ShoppingAisleOrderView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var order: [Aisle]

    init(order: [Aisle] = []) {
        _order = State(initialValue: order)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(order, id: \.self) { aisle in
                        HStack(spacing: 10) {
                            Capsule().fill(RomanescoTheme.category(aisle)).frame(width: 4, height: 20)
                            Text(aisle.localizedDisplayName)
                            Spacer()
                            Text("\(activeCount(for: aisle))")
                                .foregroundStyle(RomanescoTheme.secondaryInk)
                                .monospacedDigit()
#if os(macOS)
                            Menu {
                                Button("Nach oben", systemImage: "arrow.up") { move(aisle, offset: -1) }
                                    .disabled(order.first == aisle)
                                Button("Nach unten", systemImage: "arrow.down") { move(aisle, offset: 1) }
                                    .disabled(order.last == aisle)
                            } label: {
                                Image(systemName: "ellipsis.circle")
                            }
                            .menuStyle(.borderlessButton)
#endif
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel(RomanescoLocalization.format(
                            "shopping.aisleOpenCount",
                            table: "Generated",
                            aisle.localizedDisplayName,
                            activeCount(for: aisle)
                        ))
                        .accessibilityAction(named: "Nach oben") { move(aisle, offset: -1) }
                        .accessibilityAction(named: "Nach unten") { move(aisle, offset: 1) }
                    }
                    .onMove(perform: move)
                } footer: {
                    Text("Ordne die Kategorien so, wie du durch deinen Supermarkt gehst. Leere Kategorien bleiben hier sichtbar.")
                }
                Section {
                    Button("Standardreihenfolge wiederherstellen", role: .destructive) {
                        order = Aisle.defaultOrder
                    }
                }
            }
            .romanescoScrollableBackground()
            .romanescoAlwaysEditing()
            .navigationTitle("Reihenfolge im Supermarkt")
            .romanescoInlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Sichern") {
                        let value = order
                        Task {
                            await model.saveAisleOrder(value)
                            dismiss()
                        }
                    }
                    .disabled(order == model.aisleOrder)
                    .accessibilityIdentifier("shopping.saveAisleOrder")
                }
            }
            .onAppear { if order.isEmpty { order = model.aisleOrder } }
        }
    }

    private func activeCount(for aisle: Aisle) -> Int {
        model.shoppingItems.filter { !$0.purchased && $0.aisle == aisle }.count
    }

    private func move(from source: IndexSet, to destination: Int) {
        order.move(fromOffsets: source, toOffset: destination)
    }

    private func move(_ aisle: Aisle, offset: Int) {
        guard let index = order.firstIndex(of: aisle) else { return }
        let target = index + offset
        guard order.indices.contains(target) else { return }
        order.swapAt(index, target)
    }
}

struct ShoppingItemEditor: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State var item: ShoppingItem
    private let originalDisplayText: String
    init(item: ShoppingItem) {
        _item = State(initialValue: item)
        originalDisplayText = item.displayText
    }
    var body: some View {
        NavigationStack {
            Form { TextField("Artikel", text: $item.displayText).accessibilityIdentifier("shoppingEditor.name"); Picker("Einkaufskategorie", selection: $item.aisle) { ForEach(model.aisleOrder, id: \.self) { Text($0.localizedDisplayName).tag($0) } }; Toggle("Gekauft", isOn: $item.purchased); if let source = item.recipeNameSnapshot { LabeledContent("Rezept", value: source) } }
                .romanescoScrollableBackground()
                .navigationTitle("Artikel bearbeiten")
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }; ToolbarItem(placement: .confirmationAction) { Button("Sichern") { save() } } }
        }
    }
    private func save() {
        if item.displayText != originalDisplayText {
            item.rawText = item.displayText
            item.multiplier = 1
        }
        Task { await model.save(item); dismiss() }
    }
}

struct IngredientSelectionView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let recipe: Recipe
    @State private var selections: [IngredientSelection]
    let multiplier: Double
    let convertToDefault: Bool
    @AppStorage("measurements.defaultSystem") private var measurementSystem = MeasurementSystem.metric
    @AppStorage(MeasurementPreferenceDefaults.cupDisplayKey) private var cupDisplay = CupDisplayConvention.convertToMetric
    @State private var batchID = UUID()
    @State private var submitting = false
    init(recipe: Recipe, multiplier: Double, convertToDefault: Bool) {
        self.recipe = recipe
        self.multiplier = multiplier
        self.convertToDefault = convertToDefault
        _selections = State(initialValue: recipe.ingredientLines.map { IngredientSelection(line: $0, selected: !$0.isHeading) })
    }
    var body: some View {
        NavigationStack {
            List {
                Section("Zutaten") {
                    ForEach($selections, id: \.line.id) { $selection in
                        if selection.line.isHeading {
                            Text(selection.line.rawText)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(RomanescoTheme.secondaryInk)
                                .listRowBackground(RomanescoTheme.canvas)
                                .listRowSeparator(.hidden)
                                .accessibilityAddTraits(.isHeader)
                        } else {
                            let displayed = displayed(selection.line)
                            HStack(spacing: 8) {
                                Button { selection.selected.toggle() } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: selection.selected ? "checkmark.circle.fill" : "circle")
                                            .foregroundStyle(selection.selected ? RomanescoTheme.accent : RomanescoTheme.secondaryInk)
                                        Text(displayed.text)
                                            .foregroundStyle(RomanescoTheme.primaryInk)
                                        Spacer(minLength: 0)
                                    }
                                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(displayed.text)
                                .accessibilityValue(selection.selected ? String(localized: "Ausgewählt") : String(localized: "Nicht ausgewählt"))
                                if let review = displayed.review {
                                    MeasurementReviewButton(review: review)
                                }
                            }
                        }
                    }
                }
            }
            .romanescoScrollableBackground()
            .navigationTitle("Zur Einkaufsliste hinzufügen")
            .romanescoInlineNavigationTitle()
            .safeAreaInset(edge: .bottom) {
                Button { submit() } label: {
                    Group {
                        if submitting {
                            ProgressView().controlSize(.small)
                        } else {
                            Text("\(selections.filter { $0.selected && !$0.line.isHeading }.count) Zutaten hinzufügen")
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(RomanescoTheme.accent)
                .disabled(submitting || !selections.contains { $0.selected && !$0.line.isHeading })
                .padding()
                .background(.ultraThinMaterial)
                .accessibilityIdentifier("ingredients.addSelected")
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: {
                        Label("Abbrechen", systemImage: "xmark").labelStyle(.iconOnly)
                    }
                }
            }
            .task(id: recipe.rawIngredients) {
                await model.inferCupWeights(inIngredientLines: recipe.ingredientLines)
            }
        }
    }
    private func displayed(_ line: IngredientLine) -> IngredientMeasurementDisplay {
        IngredientMeasurementFormatter.display(
            line.rawText,
            multiplier: Decimal(multiplier),
            system: convertToDefault ? measurementSystem : nil,
            decisions: model.measurementDecisions,
            inferences: model.cupWeightInferences,
            cupDisplay: cupDisplay,
            symbols: RomanescoLocalization.measurementUnitSymbols
        )
    }
    private func submit() { submitting = true; Task { if await model.addIngredients(recipe, selections: selections, multiplier: Decimal(multiplier), batchID: batchID) { dismiss() } else { submitting = false } } }
}

