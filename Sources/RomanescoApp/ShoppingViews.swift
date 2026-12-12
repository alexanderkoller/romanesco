import SwiftUI
import RomanescoKit

struct ShoppingView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var newItem = ""
    @State private var details: ShoppingRowSelection?
    @State private var choosingAisle: ShoppingRowSelection?
    @State private var pendingDetails: ShoppingRowSelection?
    @State private var confirmClear = false
    @State private var showAisleOrder = false
    @State private var recentlyCleared: [ShoppingItem] = []
    @State private var undoToken = UUID()
    @State private var projection = ShoppingListProjection()
    @FocusState private var newItemFocused: Bool
#if os(macOS)
    @State private var macWidth: CGFloat = 0
    @State private var hoveredRowID: String?
#endif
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
    @ViewBuilder private var content: some View {
#if os(macOS)
        macContent
#else
        listContent
#endif
    }

#if os(iOS)
    private var listContent: some View {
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
        .romanescoEdgeToEdgeListPresentation()
        .listSectionSpacing(12)
        .environment(\.defaultMinListRowHeight, 44)
    }
#endif

    var body: some View {
        content
        .navigationTitle("Einkauf")
        .romanescoInlineNavigationTitle()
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
                    Label("Einkaufskategorien verwalten", systemImage: "slider.horizontal.3")
                }
                .tint(RomanescoTheme.primaryInk)
                .help("Einkaufskategorien verwalten")
                .accessibilityIdentifier("shopping.reorderAisles")
            }
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Fertig") { newItemFocused = false }.accessibilityIdentifier("shopping.keyboardDone")
            }
        }
        .sheet(item: $details) { ShoppingRowDetailView(selection: $0) }
        .sheet(isPresented: $showAisleOrder) { ShoppingAisleOrderView() }
        .sheet(item: $choosingAisle, onDismiss: showPendingDetails) { selection in
            ShoppingAisleQuickPicker(
                selection: selection,
                // Same order as the list itself, so the picker follows the store route.
                aisles: model.aisleOrder,
                showDetails: {
                    pendingDetails = selection
                    choosingAisle = nil
                },
                move: { aisle in
                    move(selection, to: aisle)
                    choosingAisle = nil
                }
            )
            .presentationDetents([.large])
        }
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
#if os(macOS)
    private enum MacCard: Identifiable {
        case aisle(ShoppingListProjection.AisleSection)
        case purchased([ShoppingItem])

        var id: String {
            switch self {
            case let .aisle(section): "aisle.\(section.aisle.rawValue)"
            case .purchased: "purchased"
            }
        }
        /// Rough height in rows, used to balance the two columns.
        var weight: Int {
            switch self {
            case let .aisle(section): section.rows.count + 2
            case let .purchased(items): items.count + 3
            }
        }
    }

    /// Aisle cards flow down the first column and then the second, so reading order
    /// still follows the user's store route.
    private var macColumns: [[MacCard]] {
        var cards = projection.sections.map(MacCard.aisle)
        if !projection.purchased.isEmpty { cards.append(.purchased(projection.purchased)) }
        guard macWidth >= 760, cards.count > 1 else { return [cards] }
        let total = cards.reduce(0) { $0 + $1.weight }
        var best = 1
        var bestHeight = Int.max
        var running = 0
        for split in 1..<cards.count {
            running += cards[split - 1].weight
            let height = max(running, total - running)
            if height < bestHeight { bestHeight = height; best = split }
        }
        return [Array(cards[..<best]), Array(cards[best...])]
    }

    private var macContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 8) {
                    TextField("Eintrag hinzufügen", text: $newItem)
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.large)
                        .onSubmit(add)
                        .focused($newItemFocused)
                        .accessibilityIdentifier("shopping.newItem")
                    Button(action: add) { Image(systemName: "plus") }
                        .controlSize(.large)
                        .accessibilityLabel("Artikel hinzufügen")
                        .help("Artikel hinzufügen")
                        .accessibilityIdentifier("shopping.add")
                        .disabled(newItem.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                if model.shoppingItems.isEmpty {
                    RomanescoEmptyState(
                        title: String(localized: "Einkaufsliste ist leer"),
                        systemImage: "cart",
                        message: String(localized: "Füge einen Artikel hinzu oder übernimm Zutaten aus einem Rezept.")
                    ) {
                        Button("Eintrag hinzufügen") { newItemFocused = true }
                            .buttonStyle(.bordered)
                    }
                    .frame(maxWidth: .infinity, minHeight: 320)
                } else {
                    HStack(alignment: .top, spacing: 16) {
                        ForEach(Array(macColumns.enumerated()), id: \.offset) { _, column in
                            VStack(spacing: 16) {
                                ForEach(column) { macCard($0) }
                            }
                            .frame(maxWidth: .infinity, alignment: .top)
                        }
                    }
                }
            }
            .frame(maxWidth: 980)
            .padding(24)
            .frame(maxWidth: .infinity)
        }
        .background(RomanescoTheme.canvas)
        .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { macWidth = $0 }
    }

    @ViewBuilder private func macCard(_ card: MacCard) -> some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            switch card {
            case let .aisle(section):
                HStack(spacing: 8) {
                    // The card already groups the aisle; a colour stripe beside its name
                    // would only repeat that, so the Mac shows the name alone.
                    Text(verbatim: model.aisleName(section.aisle))
                        .font(.headline)
                        .foregroundStyle(RomanescoTheme.primaryInk)
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    Text(verbatim: "\(section.rows.count)")
                        .font(.body)
                        .foregroundStyle(RomanescoTheme.secondaryInk)
                        .accessibilityHidden(true)
                }
                .padding(.bottom, 4)
                ForEach(section.rows) { row in
                    Divider().overlay(RomanescoTheme.divider)
                    macRow(row.aggregate, items: row.items)
                }
            case let .purchased(items):
                Label("Gekauft", systemImage: "checkmark.circle.fill")
                    .font(.headline)
                    .foregroundStyle(RomanescoTheme.success)
                    .padding(.bottom, 4)
                ForEach(items) { item in
                    Divider().overlay(RomanescoTheme.divider)
                    macPurchasedRow(item)
                }
                Divider().overlay(RomanescoTheme.divider)
                Button(RomanescoLocalization.format(
                    "shopping.removePurchased",
                    table: "Generated",
                    items.count
                ), role: .destructive) { confirmClear = true }
                    .buttonStyle(.borderless)
                    .padding(.top, 8)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(RomanescoTheme.surface, in: shape)
        .overlay { shape.strokeBorder(RomanescoTheme.divider).allowsHitTesting(false) }
    }

    /// One line per item: checkbox, item, and its recipe trailing. Clicking the item
    /// chooses its aisle, as on iPhone; the context menu moves it directly.
    private func macRow(_ aggregate: AggregatedIngredientMeasurement, items: [ShoppingItem]) -> some View {
        let selection = items.count == 1
            ? ShoppingRowSelection(item: items[0])
            : ShoppingRowSelection(title: aggregate.displayText, items: items)
        let manual = items.count == 1 && items[0].recipeNameSnapshot == nil
        return HStack(alignment: .firstTextBaseline, spacing: 10) {
            Button { Task { await model.editShoppingItems(items.map { ShoppingItemEdit($0, purchased: true) }) } } label: {
                Image(systemName: "square")
                    .font(.title3)
                    .foregroundStyle(RomanescoTheme.secondaryInk)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(RomanescoLocalization.format(
                "shopping.aggregate.unpurchased",
                table: "Generated",
                aggregate.displayText,
                sourceSummary(items)
            ))
            .accessibilityIdentifier(items.count == 1 ? "shopping.checkbox.\(items[0].id.uuidString)" : "shopping.aggregateCheckbox.\(aggregate.id)")

            Button { choosingAisle = selection } label: {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(aggregate.displayText)
                        .font(.title3)
                        .foregroundStyle(RomanescoTheme.primaryInk)
                        .lineLimit(2)
                    Spacer(minLength: 8)
                    // "Manual entry" says nothing on a list the user typed; recipes do.
                    if !manual {
                        Text(sourceSummary(items))
                            .font(.body)
                            .foregroundStyle(RomanescoTheme.secondaryInk)
                            .lineLimit(1)
                    }
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(RomanescoTheme.secondaryInk)
                        .opacity(hoveredRowID == aggregate.id ? 1 : 0)
                        .accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier(items.count == 1 ? "shopping.item.\(items[0].id.uuidString)" : "shopping.aggregate.\(aggregate.id)")

            if let review = aggregate.reviews.first {
                MeasurementReviewButton(review: review)
            }
        }
        .padding(.vertical, 6)
        .onHover { inside in
            if inside { hoveredRowID = aggregate.id } else if hoveredRowID == aggregate.id { hoveredRowID = nil }
        }
        .contextMenu {
            Menu("Einkaufskategorie") {
                ForEach(model.aisleOrder, id: \.self) { aisle in
                    Button { move(selection, to: aisle) } label: {
                        if selection.currentAisle == aisle {
                            Label(model.aisleName(aisle), systemImage: "checkmark")
                        } else {
                            Text(verbatim: model.aisleName(aisle))
                        }
                    }
                }
            }
            if items.count == 1, let item = items.first {
                Button("Bearbeiten", systemImage: "pencil") { details = ShoppingRowSelection(item: item) }
                Divider()
                Button("Löschen", systemImage: "trash", role: .destructive) { Task { await model.delete(item) } }
            } else {
                Button("Einträge", systemImage: "list.bullet") { details = selection }
            }
        }
    }

    private func macPurchasedRow(_ item: ShoppingItem) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Button { Task { await model.editShoppingItems([ShoppingItemEdit(item, purchased: false)]) } } label: {
                Image(systemName: "checkmark.square.fill")
                    .font(.title3)
                    .foregroundStyle(RomanescoTheme.success)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(RomanescoLocalization.format("shopping.item.purchased", table: "Generated", item.displayText))
            .accessibilityIdentifier("shopping.checkbox.\(item.id.uuidString)")
            Text(item.displayText)
                .font(.title3)
                .strikethrough()
                .foregroundStyle(RomanescoTheme.secondaryInk)
                .lineLimit(2)
                .accessibilityIdentifier("shopping.item.\(item.id.uuidString)")
            Spacer(minLength: 0)
        }
        .padding(.vertical, 6)
        .contextMenu {
            Button("Bearbeiten", systemImage: "pencil") { details = ShoppingRowSelection(item: item) }
            Button("Löschen", systemImage: "trash", role: .destructive) { Task { await model.delete(item) } }
        }
    }
#endif

    private func categoryHeader(_ aisle: Aisle) -> some View {
        HStack(spacing: 8) {
            Capsule().fill(RomanescoTheme.category(model.aisleColor(aisle))).frame(width: 4, height: 14)
            Text(model.aisleName(aisle)).foregroundStyle(RomanescoTheme.primaryInk)
        }
        .textCase(nil)
        .accessibilityElement(children: .combine)
    }
    @ViewBuilder private func aggregateRow(_ aggregate: AggregatedIngredientMeasurement, items: [ShoppingItem]) -> some View {
        HStack(alignment: .top, spacing: 0) {
            Button { Task { await model.editShoppingItems(items.map { ShoppingItemEdit($0, purchased: true) }) } } label: {
                ZStack(alignment: .top) {
                    Color.clear
                    Image(systemName: "square")
                        .font(.body)
                        .foregroundStyle(RomanescoTheme.secondaryInk)
                        .padding(.top, 2)
                }
                .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .fixedSize(horizontal: true, vertical: false)
            .accessibilityLabel(RomanescoLocalization.format(
                "shopping.aggregate.unpurchased",
                table: "Generated",
                aggregate.displayText,
                sourceSummary(items)
            ))
            .accessibilityHint("Doppeltippen, um alle enthaltenen Einträge als gekauft zu markieren")
            .accessibilityIdentifier(items.count == 1 ? "shopping.checkbox.\(items[0].id.uuidString)" : "shopping.aggregateCheckbox.\(aggregate.id)")

            Button {
                choosingAisle = items.count == 1
                    ? ShoppingRowSelection(item: items[0])
                    : ShoppingRowSelection(title: aggregate.displayText, items: items)
            } label: {
                HStack(alignment: .top, spacing: 6) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(aggregate.displayText)
                            .font(.body)
                            .foregroundStyle(RomanescoTheme.primaryInk)
                            .lineLimit(itemLineLimit)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(sourceSummary(items))
                            .font(.caption)
                            .foregroundStyle(RomanescoTheme.secondaryInk)
                            .lineLimit(sourceLineLimit)
                    }
                    Spacer(minLength: 4)
                    if !dynamicTypeSize.isAccessibilitySize {
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(RomanescoTheme.secondaryInk)
                            .padding(.top, 4)
                            .accessibilityHidden(true)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .topLeading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .layoutPriority(1)
            .accessibilityHint("Doppeltippen, um die Einkaufskategorie auszuwählen")
            .accessibilityIdentifier(items.count == 1 ? "shopping.item.\(items[0].id.uuidString)" : "shopping.aggregate.\(aggregate.id)")

            if let review = aggregate.reviews.first {
                MeasurementReviewButton(review: review)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .listRowInsets(EdgeInsets(top: 3, leading: 8, bottom: 3, trailing: 12))
        .listRowBackground(RomanescoTheme.surface)
        .accessibilityElement(children: .contain)
        .swipeActions {
            if items.count == 1, let item = items.first {
                Button(role: .destructive) { Task { await model.delete(item) } } label: { Label("Löschen", systemImage: "trash") }
            } else {
                Button { details = ShoppingRowSelection(title: aggregate.displayText, items: items) } label: {
                    Label("Einträge", systemImage: "list.bullet")
                }.tint(RomanescoTheme.information)
            }
        }
    }

    @ViewBuilder private func individualRow(_ item: ShoppingItem) -> some View {
        HStack(alignment: .top, spacing: 0) {
            Button { Task { await model.editShoppingItems([ShoppingItemEdit(item, purchased: !item.purchased)]) } } label: {
                ZStack(alignment: .top) {
                    Color.clear
                    Image(systemName: item.purchased ? "checkmark.square.fill" : "square")
                        .font(.body)
                        .foregroundStyle(item.purchased ? RomanescoTheme.success : RomanescoTheme.secondaryInk)
                        .padding(.top, 2)
                }
                .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .fixedSize(horizontal: true, vertical: false)
            .accessibilityLabel(RomanescoLocalization.format(
                item.purchased ? "shopping.item.purchased" : "shopping.item.unpurchased",
                table: "Generated",
                item.displayText
            ))
            .accessibilityHint("Doppeltippen, um den Einkaufsstatus zu ändern")
            .accessibilityIdentifier("shopping.checkbox.\(item.id.uuidString)")

            Button { choosingAisle = ShoppingRowSelection(item: item) } label: {
                HStack(alignment: .top, spacing: 6) {
                    Text(item.displayText)
                        .font(.body)
                        .lineLimit(itemLineLimit)
                        .fixedSize(horizontal: false, vertical: true)
                        .strikethrough(item.purchased)
                        .foregroundStyle(item.purchased ? .secondary : .primary)
                    Spacer(minLength: 4)
                    if !dynamicTypeSize.isAccessibilitySize {
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(RomanescoTheme.secondaryInk)
                            .padding(.top, 4)
                            .accessibilityHidden(true)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .topLeading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .layoutPriority(1)
            .accessibilityHint("Doppeltippen, um die Einkaufskategorie auszuwählen")
            .accessibilityIdentifier("shopping.item.\(item.id.uuidString)")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .listRowInsets(EdgeInsets(top: 3, leading: 8, bottom: 3, trailing: 12))
        .listRowBackground(RomanescoTheme.surface)
        .accessibilityElement(children: .contain)
        .contextMenu {
            Button("Bearbeiten", systemImage: "pencil") { details = ShoppingRowSelection(item: item) }
            Button("Löschen", systemImage: "trash", role: .destructive) {
                Task { await model.delete(item) }
            }
        }
        .swipeActions(edge: .leading) { Button("Bearbeiten", systemImage: "pencil") { details = ShoppingRowSelection(item: item) }.tint(RomanescoTheme.information) }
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
    private func move(_ selection: ShoppingRowSelection, to aisle: Aisle) {
        Task { await model.editShoppingItems(selection.initialItems.map { ShoppingItemEdit($0, aisle: aisle) }) }
    }

    private func showPendingDetails() {
        guard let pendingDetails else { return }
        self.pendingDetails = nil
        details = pendingDetails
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
    /// Keeps the entry field focused and clears it before the save finishes, so several items can
    /// be typed in a row and a quickly typed next item is never overwritten by the pending save.
    private func add() {
        let value = newItem
        guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        newItem = ""
        newItemFocused = true
        Task {
            let added = await model.addManual(value)
            if !added, newItem.isEmpty { newItem = value }
            // Return ends editing after onSubmit; restore focus once that has happened.
            newItemFocused = true
        }
    }
}

private struct ShoppingAisleQuickPicker: View {
    @EnvironmentObject private var model: AppModel
    let selection: ShoppingRowSelection
    let aisles: [Aisle]
    let showDetails: () -> Void
    let move: (Aisle) -> Void

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button(action: showDetails) {
                        HStack(spacing: 12) {
                            Label("Details", systemImage: "info.circle")
                                .foregroundStyle(RomanescoTheme.information)
                            Spacer(minLength: 12)
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(RomanescoTheme.secondaryInk)
                                .accessibilityHidden(true)
                        }
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("shopping.quickPicker.details")

                    ForEach(aisles, id: \.self) { aisle in
                        Button { move(aisle) } label: {
                            HStack {
                                Text(model.aisleName(aisle))
                                    .foregroundStyle(RomanescoTheme.primaryInk)
                                Spacer(minLength: 12)
                                if selection.currentAisle == aisle {
                                    Image(systemName: "checkmark")
                                        .foregroundStyle(RomanescoTheme.accent)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("shopping.quickPicker.aisle.\(aisle.rawValue)")
                    }
                }
            }
            .romanescoScrollableBackground()
            .navigationTitle(selection.title)
            .romanescoInlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { choosingAisleDismissAction() }
                }
            }
        }
        .romanescoCategoryPickerSheet()
    }

    @Environment(\.dismiss) private var dismiss

    private func choosingAisleDismissAction() {
        dismiss()
    }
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

private struct ShoppingRowSelection: Identifiable {
    let id = UUID()
    let title: String
    let itemIDs: [EntityID]
    let initialItems: [ShoppingItem]
    let isAggregate: Bool

    var currentAisle: Aisle? { initialItems.first?.aisle }

    init(item: ShoppingItem) {
        title = item.displayText
        itemIDs = [item.id]
        initialItems = [item]
        isAggregate = false
    }

    init(title: String, items: [ShoppingItem]) {
        self.title = title
        itemIDs = items.map(\.id)
        initialItems = items
        isAggregate = true
    }
}

private struct ShoppingRowDetailView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let selection: ShoppingRowSelection
    @State private var editing: ShoppingItem?
    @State private var item: ShoppingItem?
    @State private var aisle: Aisle
    @State private var purchased: Bool

    init(selection: ShoppingRowSelection) {
        self.selection = selection
        let first = selection.initialItems.first
        _item = State(initialValue: selection.isAggregate ? nil : first)
        _aisle = State(initialValue: first?.aisle ?? .other)
        _purchased = State(initialValue: selection.initialItems.allSatisfy(\.purchased))
    }

    private var currentItems: [ShoppingItem] {
        let values = Dictionary(uniqueKeysWithValues: model.shoppingItems.map { ($0.id, $0) })
        return selection.itemIDs.compactMap { values[$0] }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Einkaufskategorie", selection: $aisle) {
                        ForEach(model.aisleOrder, id: \.self) { aisle in
                            Text(model.aisleName(aisle)).tag(aisle)
                        }
                    }
                    .accessibilityIdentifier("shoppingDetail.aisle")
                    if selection.isAggregate {
                        LabeledContent("Artikel", value: selection.title)
                    } else if let item {
                        TextField("Artikel", text: Binding(
                            get: { item.displayText },
                            set: { self.item?.displayText = $0 }
                        ))
                        .accessibilityIdentifier("shoppingEditor.name")
                    }
                    Toggle("Gekauft", isOn: $purchased)
                    if !selection.isAggregate, let source = item?.recipeNameSnapshot {
                        LabeledContent("Rezept", value: source)
                    }
                }

                if selection.isAggregate {
                    Section {
                        ForEach(currentItems) { item in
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
                            .accessibilityIdentifier("shoppingDetail.contribution.\(item.id.uuidString)")
                            .swipeActions {
                                Button(role: .destructive) { Task { await model.delete(item) } } label: {
                                    Label("Löschen", systemImage: "trash")
                                }
                            }
                        }
                    } header: {
                        Text("Einträge")
                    } footer: {
                        Text("Die Einträge bleiben getrennt gespeichert, damit Änderungen und Synchronisierung nachvollziehbar bleiben.")
                    }
                }
            }
            .romanescoScrollableBackground()
            .navigationTitle(selection.isAggregate ? String(localized: "Zusammengefasster Artikel") : String(localized: "Artikel bearbeiten"))
            .romanescoInlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Sichern") { save() }
                        .disabled(!selection.isAggregate && (item?.displayText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true))
                        .accessibilityIdentifier("shoppingDetail.save")
                }
            }
            .sheet(item: $editing) { ShoppingItemEditor(item: $0) }
        }
    }

    private func save() {
        let original = selection.initialItems
        let aisleChange = aisle == original.first?.aisle ? nil : aisle
        let purchasedChange = purchased == original.allSatisfy(\.purchased) ? nil : purchased
        let edits = original.map {
            ShoppingItemEdit($0, text: item?.displayText, aisle: aisleChange, purchased: purchasedChange)
        }
        Task {
            if await model.editShoppingItems(edits) { dismiss() }
        }
    }
}

private struct ShoppingAisleOrderView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var order: [Aisle]
    @State private var customizations: [Aisle: AisleCustomization] = [:]
    @State private var editingAisle: Aisle?

    init(order: [Aisle] = []) {
        _order = State(initialValue: order)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(order, id: \.self) { aisle in
                        HStack(spacing: 10) {
                            HStack(spacing: 10) {
                                Capsule()
                                    .fill(RomanescoTheme.category(color(for: aisle)))
                                    .frame(width: 4, height: 20)
                                Text(name(for: aisle))
                                Spacer()
                                Text("\(activeCount(for: aisle))")
                                    .foregroundStyle(RomanescoTheme.secondaryInk)
                                    .monospacedDigit()
                            }
                            .accessibilityElement(children: .combine)
                            .accessibilityLabel(RomanescoLocalization.format(
                                "shopping.aisleOpenCount",
                                table: "Generated",
                                name(for: aisle),
                                activeCount(for: aisle)
                            ))
                            .accessibilityAction(named: "Nach oben") { move(aisle, offset: -1) }
                            .accessibilityAction(named: "Nach unten") { move(aisle, offset: 1) }
                            Button {
                                editingAisle = aisle
                            } label: {
                                Image(systemName: "pencil")
                                    .frame(minWidth: 44, minHeight: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Kategorie bearbeiten")
                            .accessibilityIdentifier("shopping.editAisle.\(aisle.rawValue)")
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
                    }
                    .onMove(perform: move)
                } footer: {
                    Text("Passe Namen und Farben an und ordne die Kategorien so, wie du durch deinen Supermarkt gehst. Leere Kategorien bleiben hier sichtbar.")
                }
                Section {
                    Button("Standardreihenfolge wiederherstellen", role: .destructive) {
                        order = Aisle.defaultOrder
                    }
                    Button("Namen und Farben zurücksetzen", role: .destructive) {
                        customizations = [:]
                    }
                }
            }
            .romanescoScrollableBackground()
            .romanescoAlwaysEditing()
            .navigationTitle("Kategorien")
            .romanescoInlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Sichern") {
                        let savedOrder = order
                        let savedCustomizations = customizations
                        Task {
                            guard await model.saveShoppingListSettings(
                                order: savedOrder,
                                customizations: savedCustomizations
                            ) else { return }
                            dismiss()
                        }
                    }
                    .disabled(order == model.aisleOrder && customizations == model.aisleCustomizations)
                    .accessibilityIdentifier("shopping.saveAisleOrder")
                }
            }
            .onAppear {
                if order.isEmpty { order = model.aisleOrder }
                customizations = model.aisleCustomizations
            }
            .sheet(isPresented: Binding(
                get: { editingAisle != nil },
                set: { if !$0 { editingAisle = nil } }
            )) {
                if let aisle = editingAisle {
                    ShoppingAisleEditor(
                        aisle: aisle,
                        customization: customizations[aisle]
                    ) { customization in
                        if let customization {
                            customizations[aisle] = customization
                        } else {
                            customizations.removeValue(forKey: aisle)
                        }
                        editingAisle = nil
                    }
                }
            }
        }
    }

    private func name(for aisle: Aisle) -> String {
        customizations[aisle]?.customName ?? aisle.localizedDisplayName
    }

    private func color(for aisle: Aisle) -> AisleColor {
        customizations[aisle]?.color ?? aisle.defaultColor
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

private struct ShoppingAisleEditor: View {
    @Environment(\.dismiss) private var dismiss
    let aisle: Aisle
    let onSave: (AisleCustomization?) -> Void
    @State private var customName: String
    @State private var color: AisleColor

    init(
        aisle: Aisle,
        customization: AisleCustomization?,
        onSave: @escaping (AisleCustomization?) -> Void
    ) {
        self.aisle = aisle
        self.onSave = onSave
        _customName = State(initialValue: customization?.customName ?? "")
        _color = State(initialValue: customization?.color ?? aisle.defaultColor)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(aisle.localizedDisplayName, text: $customName)
                        .accessibilityLabel("Eigener Kategoriename")
                        .accessibilityIdentifier("shopping.aisleName")
                } header: {
                    Text("Name")
                } footer: {
                    Text("Leer lassen, um den Standardnamen zu verwenden.")
                }

                Section("Farbe") {
                    ForEach(AisleColor.allCases, id: \.self) { choice in
                        Button {
                            color = choice
                        } label: {
                            HStack(spacing: 12) {
                                Circle()
                                    .fill(RomanescoTheme.category(choice))
                                    .frame(width: 22, height: 22)
                                Text(choice.localizedDisplayName)
                                    .foregroundStyle(RomanescoTheme.primaryInk)
                                Spacer()
                                if color == choice {
                                    Image(systemName: "checkmark")
                                        .foregroundStyle(RomanescoTheme.accent)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("shopping.aisleColor.\(choice.rawValue)")
                        .accessibilityAddTraits(color == choice ? .isSelected : [])
                    }
                }
            }
            .romanescoScrollableBackground()
            .navigationTitle("Kategorie")
            .romanescoInlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Sichern") { save() }
                        .disabled(customName.trimmingCharacters(in: .whitespacesAndNewlines).count > 80)
                        .accessibilityIdentifier("shopping.saveAisleCustomization")
                }
            }
        }
    }

    private func save() {
        let customization = AisleCustomization(customName: customName, color: color)
        if customization.customName == nil, customization.color == aisle.defaultColor {
            onSave(nil)
        } else {
            onSave(customization)
        }
        dismiss()
    }
}

struct ShoppingItemEditor: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State var item: ShoppingItem
    private let original: ShoppingItem
    init(item: ShoppingItem) {
        _item = State(initialValue: item)
        original = item
    }
    var body: some View {
        NavigationStack {
            Form {
                TextField("Artikel", text: $item.displayText)
                    .accessibilityIdentifier("shoppingEditor.name")
                Picker("Einkaufskategorie", selection: $item.aisle) {
                    ForEach(model.aisleOrder, id: \.self) {
                        Text(model.aisleName($0)).tag($0)
                    }
                }
                .accessibilityIdentifier("shoppingEditor.aisle")
                Toggle("Gekauft", isOn: $item.purchased)
                    .accessibilityIdentifier("shoppingEditor.purchased")
                if let source = item.recipeNameSnapshot {
                    LabeledContent("Rezept", value: source)
                }
            }
                .romanescoScrollableBackground()
                .navigationTitle("Artikel bearbeiten")
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }; ToolbarItem(placement: .confirmationAction) { Button("Sichern") { save() } } }
        }
    }
    private func save() {
        let edit = ShoppingItemEdit(original, text: item.displayText, aisle: item.aisle, purchased: item.purchased)
        Task {
            if await model.editShoppingItems([edit]) { dismiss() }
        }
    }
}

struct IngredientSelectionView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let recipe: Recipe
    @State private var selections: [IngredientSelection]
    let multiplier: Decimal
    let convertToDefault: Bool
    @AppStorage("measurements.defaultSystem") private var measurementSystem = MeasurementSystem.metric
    @AppStorage(MeasurementPreferenceDefaults.cupDisplayKey) private var cupDisplay = CupDisplayConvention.convertToMetric
    @State private var batchID = UUID()
    @State private var submitting = false
    init(recipe: Recipe, multiplier: Decimal, convertToDefault: Bool) {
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
#if os(macOS)
        .frame(minWidth: 480, idealWidth: 520, minHeight: 420, idealHeight: 540)
#endif
    }
    private func displayed(_ line: IngredientLine) -> IngredientMeasurementDisplay {
        IngredientMeasurementFormatter.display(
            line.rawText,
            multiplier: multiplier,
            system: convertToDefault ? measurementSystem : nil,
            decisions: model.measurementDecisions,
            inferences: model.cupWeightInferences,
            cupDisplay: cupDisplay,
            symbols: RomanescoLocalization.measurementUnitSymbols
        )
    }
    private func submit() {
        submitting = true
        Task {
            if await model.addIngredients(recipe, selections: selections, multiplier: multiplier, batchID: batchID) {
                dismiss()
            } else {
                submitting = false
            }
        }
    }
}

