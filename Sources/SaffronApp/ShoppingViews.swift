import SwiftUI
import SaffronKit

struct ShoppingView: View {
    @EnvironmentObject private var model: AppModel
    @State private var newItem = ""
    @State private var editing: ShoppingItem?
    @State private var confirmClear = false
    @FocusState private var newItemFocused: Bool
    private var active: [ShoppingItem] { model.shoppingItems.filter { !$0.purchased } }
    private var purchased: [ShoppingItem] { model.shoppingItems.filter(\.purchased) }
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
            ForEach(Aisle.allCases, id: \.self) { aisle in
                let items = active.filter { $0.aisle == aisle }
                if !items.isEmpty {
                    Section { ForEach(items) { row($0) } } header: { categoryHeader(aisle) }
                }
            }
            if !purchased.isEmpty {
                Section {
                    ForEach(purchased) { row($0) }
                    Button("\(purchased.count) gekaufte entfernen", role: .destructive) { confirmClear = true }
                } header: {
                    Label("Gekauft", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(SaffronTheme.success).textCase(nil)
                }
            }
        }
        .saffronScrollableBackground()
        .overlay { if model.shoppingItems.isEmpty {
            SaffronEmptyState(title: "Einkaufsliste ist leer", systemImage: "cart", message: "Füge einen Artikel hinzu oder übernimm Zutaten aus einem Rezept.") { EmptyView() }
                .background(SaffronTheme.canvas)
        } }
        .navigationTitle("Einkauf")
        .environment(\.defaultMinListRowHeight, 34)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Fertig") { newItemFocused = false }.accessibilityIdentifier("shopping.keyboardDone")
            }
        }
        .sheet(item: $editing) { ShoppingItemEditor(item: $0) }
        .confirmationDialog("Gekaufte Artikel entfernen?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("\(purchased.count) Artikel entfernen", role: .destructive) { Task { await model.clearPurchased() } }
            Button("Abbrechen", role: .cancel) {}
        } message: { Text("Die gekauften Artikel werden aus der gemeinsamen Liste entfernt.") }
    }
    private func categoryHeader(_ aisle: Aisle) -> some View {
        HStack(spacing: 8) {
            Capsule().fill(SaffronTheme.category(aisle)).frame(width: 4, height: 14)
            Text(aisle.displayName).foregroundStyle(SaffronTheme.primaryInk)
        }
        .textCase(nil)
        .accessibilityElement(children: .combine)
    }
    @ViewBuilder private func row(_ item: ShoppingItem) -> some View {
        HStack(spacing: 6) {
            Button { var value = item; value.purchased.toggle(); Task { await model.save(value) } } label: {
                HStack(spacing: 8) {
                    Image(systemName: item.purchased ? "checkmark.square.fill" : "square")
                        .font(.body).foregroundStyle(item.purchased ? SaffronTheme.success : SaffronTheme.secondaryInk)
                    Text(item.displayText)
                        .font(.body)
                        .lineLimit(1)
                        .strikethrough(item.purchased)
                        .foregroundStyle(item.purchased ? .secondary : .primary)
                    Spacer(minLength: 2)
                }.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(item.purchased ? "\(item.displayText), gekauft" : "\(item.displayText), nicht gekauft")
            .accessibilityHint("Doppeltippen, um den Einkaufsstatus zu ändern")
            .accessibilityIdentifier("shopping.item.\(item.id.uuidString)")

            Menu {
                ForEach(Aisle.allCases, id: \.self) { aisle in
                    Button {
                        var value = item; value.aisle = aisle
                        Task { await model.save(value) }
                    } label: {
                        Label(aisle.displayName, systemImage: item.aisle == aisle ? "checkmark" : "folder")
                    }
                }
                Divider()
                Button("Artikel bearbeiten", systemImage: "pencil") { editing = item }
            } label: {
                Image(systemName: "ellipsis.circle").font(.body).foregroundStyle(.secondary)
            }
            .accessibilityLabel("Einkaufskategorie für \(item.displayText)")
            .accessibilityIdentifier("shopping.category.\(item.id.uuidString)")
        }
        .listRowInsets(EdgeInsets(top: 3, leading: 16, bottom: 3, trailing: 12))
        .listRowBackground(SaffronTheme.surface)
        .accessibilityElement(children: .contain)
        .contextMenu { Button("Bearbeiten", systemImage: "pencil") { editing = item } }
        .swipeActions(edge: .leading) { Button("Bearbeiten", systemImage: "pencil") { editing = item }.tint(SaffronTheme.information) }
        .swipeActions { Button(role: .destructive) { Task { await model.delete(item) } } label: { Label("Löschen", systemImage: "trash") } }
    }
    private func add() { let value = newItem; Task { if await model.addManual(value) { newItem = ""; newItemFocused = false } } }
}

struct ShoppingItemEditor: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State var item: ShoppingItem
    var body: some View {
        NavigationStack {
            Form { TextField("Artikel", text: $item.displayText).accessibilityIdentifier("shoppingEditor.name"); Picker("Einkaufskategorie", selection: $item.aisle) { ForEach(Aisle.allCases, id: \.self) { Text($0.displayName).tag($0) } }; Toggle("Gekauft", isOn: $item.purchased); if let source = item.recipeNameSnapshot { LabeledContent("Rezept", value: source) } }
                .saffronScrollableBackground()
                .navigationTitle("Artikel bearbeiten")
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }; ToolbarItem(placement: .confirmationAction) { Button("Sichern") { Task { await model.save(item); dismiss() } } } }
        }
    }
}

struct IngredientSelectionView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let recipe: Recipe
    @State private var selections: [IngredientSelection]
    @State private var multiplier = 1.0
    @State private var batchID = UUID()
    @State private var submitting = false
    init(recipe: Recipe) {
        self.recipe = recipe
        _selections = State(initialValue: recipe.ingredientLines.map { IngredientSelection(line: $0, selected: !$0.isHeading) })
    }
    var body: some View {
        NavigationStack {
            List {
                Section { Stepper("Menge: \(multiplier.formatted(.number.precision(.fractionLength(0...2))))×", value: $multiplier, in: 0.25...20, step: 0.25); HStack { Button("Alle") { setAll(true) }; Spacer(); Button("Keine") { setAll(false) } } }
                ForEach($selections, id: \.line.id) { $selection in
                    if selection.line.isHeading { Text(selection.line.rawText).font(.headline) }
                    else { Toggle(selection.line.rawText, isOn: $selection.selected) }
                }
            }
            .saffronScrollableBackground()
            .navigationTitle("Zutaten auswählen")
            .safeAreaInset(edge: .bottom) { Button { submit() } label: { Text("\(selections.filter { $0.selected && !$0.line.isHeading }.count) Zutaten hinzufügen").frame(maxWidth: .infinity) }.buttonStyle(.borderedProminent).tint(SaffronTheme.accent).disabled(submitting || !selections.contains { $0.selected && !$0.line.isHeading }).padding().background(.ultraThinMaterial).accessibilityIdentifier("ingredients.addSelected") }
            .toolbar { Button("Abbrechen") { dismiss() } }
        }
    }
    private func setAll(_ value: Bool) { for index in selections.indices where !selections[index].line.isHeading { selections[index].selected = value } }
    private func submit() { submitting = true; Task { if await model.addIngredients(recipe, selections: selections, multiplier: Decimal(multiplier), batchID: batchID) { dismiss() } else { submitting = false } } }
}

