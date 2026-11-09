import SwiftUI
import SaffronKit

struct PlanningView: View {
    @EnvironmentObject private var model: AppModel
    @State private var weekStart = PlanningCalendar.startOfWeek(containing: LocalDate(Date()))
    @State private var editor: MealEditorRequest?

    private var days: [LocalDate] { PlanningCalendar.week(starting: weekStart) }
    private var today: LocalDate { LocalDate(Date()) }

    var body: some View {
        List {
            Section {
                HStack {
                    Button { moveWeek(-1) } label: { Image(systemName: "chevron.left") }
                        .accessibilityLabel("Vorherige Woche")
                        .accessibilityIdentifier("planning.previousWeek")
                    Spacer()
                    VStack(spacing: 2) {
                        Text("Wochenübersicht").font(.caption).foregroundStyle(.secondary)
                        Text(weekRange).font(.headline).multilineTextAlignment(.center)
                    }
                    Spacer()
                    Button { moveWeek(1) } label: { Image(systemName: "chevron.right") }
                        .accessibilityLabel("Nächste Woche")
                        .accessibilityIdentifier("planning.nextWeek")
                }
            }.listRowBackground(SaffronTheme.surface)
            ForEach(days, id: \.self) { day in
                Section {
                    let dayMeals = model.meals.filter { $0.date == day }
                    ForEach(MealSlot.allCases, id: \.self) { slot in
                        let values = dayMeals.filter { $0.slot == slot }
                        if !values.isEmpty {
                            ForEach(values) { meal in mealRow(meal) }
                        }
                    }
                    Button { editor = MealEditorRequest(day: day) } label: {
                        Label("Mahlzeit hinzufügen", systemImage: "plus.circle")
                    }
                    .accessibilityLabel(SaffronLocalization.format(
                        "planning.addMeal",
                        table: "Generated",
                        PlanningCalendar.dayFormatter.string(from: day.date(in: .current))
                    ))
                    .accessibilityIdentifier("planning.add.\(day.description)")
                } header: {
                    HStack(spacing: 8) {
                        if day == today { Capsule().fill(SaffronTheme.accent).frame(width: 4, height: 16) }
                        Text(PlanningCalendar.dayFormatter.string(from: day.date(in: .current)))
                    }
                    .textCase(nil)
                    .foregroundStyle(day == today ? SaffronTheme.accent : SaffronTheme.secondaryInk)
                    .accessibilityLabel(PlanningCalendar.fullDayFormatter.string(from: day.date(in: .current)))
                }
                .listRowBackground(day == today ? SaffronTheme.wash : SaffronTheme.surface)
            }
        }
        .saffronScrollableBackground()
        .navigationTitle("Wochenplan")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Heute") { weekStart = PlanningCalendar.startOfWeek(containing: LocalDate(Date())); refresh() }
                    .accessibilityIdentifier("planning.today")
            }
        }
        .sheet(item: $editor, onDismiss: { refresh() }) { request in
            MealEditorView(day: request.day, meal: request.meal)
        }
        .task { refresh() }
    }

    @ViewBuilder private func mealRow(_ meal: MealEntry) -> some View {
        let siblings = orderedMeals(on: meal.date, in: meal.slot)
        let index = siblings.firstIndex(where: { $0.id == meal.id }) ?? 0
        Button { editor = MealEditorRequest(day: meal.date, meal: meal) } label: {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(meal.slot.localizedDisplayName)
                        .font(.caption.weight(.semibold)).foregroundStyle(SaffronTheme.secondaryInk)
                    Text(meal.recipeTitleSnapshot).foregroundStyle(.primary)
                    HStack(spacing: 8) {
                        if meal.multiplier != 1 { Text("× \(meal.multiplier.formatted())") }
                        if !meal.notes.isEmpty { Text(meal.notes).lineLimit(1) }
                    }.font(.caption).foregroundStyle(SaffronTheme.secondaryInk)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
            }
        }
        .accessibilityLabel(SaffronLocalization.format(
            "planning.mealAccessibility",
            table: "Generated",
            meal.slot.localizedDisplayName,
            meal.recipeTitleSnapshot,
            meal.multiplier.formatted()
        ))
        .accessibilityIdentifier("planning.meal.\(meal.id.uuidString)")
        .swipeActions(edge: .leading, allowsFullSwipe: false) {
            if index > 0 {
                Button { move(meal, by: -1) } label: {
                    Label("Nach oben", systemImage: "arrow.up")
                }
                .tint(SaffronTheme.information)
                .accessibilityIdentifier("planning.moveUp.\(meal.id.uuidString)")
            }
            if index + 1 < siblings.count {
                Button { move(meal, by: 1) } label: {
                    Label("Nach unten", systemImage: "arrow.down")
                }
                .tint(SaffronTheme.information)
                .accessibilityIdentifier("planning.moveDown.\(meal.id.uuidString)")
            }
        }
        .swipeActions {
            Button(role: .destructive) { Task { await model.delete(meal) } } label: {
                Label("Löschen", systemImage: "trash")
            }
        }
    }

    private func orderedMeals(on date: LocalDate, in slot: MealSlot) -> [MealEntry] {
        model.meals
            .filter { $0.date == date && $0.slot == slot }
            .sorted {
                if $0.position != $1.position { return $0.position < $1.position }
                return $0.id.uuidString < $1.id.uuidString
            }
    }

    private func move(_ meal: MealEntry, by offset: Int) {
        var ordered = orderedMeals(on: meal.date, in: meal.slot)
        guard let source = ordered.firstIndex(where: { $0.id == meal.id }) else { return }
        let destination = source + offset
        guard ordered.indices.contains(destination) else { return }
        ordered.swapAt(source, destination)
        Task {
            for (index, original) in ordered.enumerated() {
                let position = Int64(index) * 1_024
                guard original.position != position else { continue }
                var updated = original
                updated.position = position
                guard await model.save(updated, expectedRevision: original.revisionID) else {
                    refresh()
                    return
                }
            }
            refresh()
        }
    }

    private func moveWeek(_ delta: Int) {
        weekStart = PlanningCalendar.adding(days: delta * 7, to: weekStart)
        refresh()
    }

    private func refresh() {
        let end = PlanningCalendar.adding(days: 6, to: weekStart)
        Task { await model.refreshMeals(from: weekStart, through: end) }
    }

    private var weekRange: String {
        guard let last = days.last else { return "" }
        return "\(PlanningCalendar.shortDayFormatter.string(from: weekStart.date(in: .current))) – \(PlanningCalendar.shortDayFormatter.string(from: last.date(in: .current)))"
    }
}

private struct MealEditorRequest: Identifiable {
    let id = UUID()
    let day: LocalDate
    var meal: MealEntry?
}

private struct MealEditorView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let original: MealEntry?
    @State private var date: Date
    @State private var slot: MealSlot
    @State private var recipeID: UUID?
    @State private var title: String
    @State private var multiplier: Double
    @State private var notes: String
    @State private var shoppingRecipe: Recipe?
    @State private var convertShoppingMeasurements = true

    init(day: LocalDate, meal: MealEntry?) {
        original = meal
        _date = State(initialValue: (meal?.date ?? day).date)
        _slot = State(initialValue: meal?.slot ?? .dinner)
        _recipeID = State(initialValue: meal?.recipeID)
        _title = State(initialValue: meal?.recipeTitleSnapshot ?? "")
        _multiplier = State(initialValue: NSDecimalNumber(decimal: meal?.multiplier ?? 1).doubleValue)
        _notes = State(initialValue: meal?.notes ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Mahlzeit") {
                    NavigationLink {
                        RecipePickerView(selection: $recipeID, title: $title)
                    } label: {
                        LabeledContent("Rezept") {
                            Text(recipeID.flatMap { id in model.recipes.first { $0.id == id }?.name } ?? String(localized: "Freier Eintrag"))
                        }
                    }
                    .accessibilityIdentifier("mealEditor.recipePicker")
                    TextField("Bezeichnung", text: $title).accessibilityIdentifier("mealEditor.title")
                    Picker("Zeit", selection: $slot) {
                        ForEach(MealSlot.allCases, id: \.self) { Text($0.localizedDisplayName).tag($0) }
                    }
                    DatePicker("Tag", selection: $date, displayedComponents: .date).accessibilityIdentifier("mealEditor.date")
                }
                Section("Menge") {
                    Stepper(value: $multiplier, in: 0.25...20, step: 0.25) {
                        LabeledContent("Faktor", value: multiplier.formatted(.number.precision(.fractionLength(0...2))))
                    }
                    .accessibilityValue(multiplier.formatted())
                }
                Section("Notizen") { TextField("Optional", text: $notes, axis: .vertical).lineLimit(2...6) }
                if let recipe = selectedRecipe {
                    Section {
                        Button {
                            shoppingRecipe = recipe
                        } label: {
                            Label("Zutaten einkaufen", systemImage: "cart.badge.plus")
                        }
                        .accessibilityIdentifier("mealEditor.addIngredients")
                    } footer: {
                        Text("Öffnet die Auswahl mit dem Mengenfaktor dieser Mahlzeit. Der Wochenplan fügt nie automatisch etwas hinzu.")
                    }
                }
                if let original {
                    Section { Button("Eintrag löschen", role: .destructive) { Task { await model.delete(original); dismiss() } } }
                }
            }
            .navigationTitle(original == nil ? String(localized: "Mahlzeit hinzufügen") : String(localized: "Mahlzeit bearbeiten"))
            .saffronScrollableBackground()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Sichern") { save() }.disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty).accessibilityIdentifier("mealEditor.save") }
            }
            .sheet(item: $shoppingRecipe) { recipe in
                IngredientSelectionView(
                    recipe: recipe,
                    multiplier: $multiplier,
                    convertToDefault: $convertShoppingMeasurements
                )
            }
        }
    }

    private var selectedRecipe: Recipe? {
        recipeID.flatMap { id in model.recipes.first { $0.id == id } }
    }

    private func save() {
        guard let household = model.household else { return }
        let linkedRecipe = selectedRecipe
        var value = original ?? MealEntry(householdID: household.id, date: LocalDate(date), recipeTitleSnapshot: title)
        value.date = LocalDate(date)
        value.slot = slot
        if original == nil || original?.date != value.date || original?.slot != value.slot {
            value.position = nextPosition(on: value.date, in: value.slot, excluding: value.id)
        }
        value.recipeID = linkedRecipe?.id
        value.recipeTitleSnapshot = title
        value.multiplier = Decimal(multiplier)
        value.notes = notes
        Task { if await model.save(value, expectedRevision: original?.revisionID) { dismiss() } }
    }

    private func nextPosition(on date: LocalDate, in slot: MealSlot, excluding id: UUID) -> Int64 {
        let maximum = model.meals
            .filter { $0.id != id && $0.date == date && $0.slot == slot }
            .map(\.position)
            .max()
        guard let maximum else { return 0 }
        return maximum <= Int64.max - 1_024 ? maximum + 1_024 : maximum
    }
}

private struct RecipePickerView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @Binding var selection: UUID?
    @Binding var title: String
    @State private var query = ""

    private var recipes: [Recipe] {
        guard !query.isEmpty else { return model.recipes }
        return model.recipes.filter { $0.name.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        List {
            Button("Freier Eintrag") { selection = nil; dismiss() }
            ForEach(recipes) { recipe in
                Button {
                    selection = recipe.id
                    title = recipe.name
                    dismiss()
                } label: {
                    HStack {
                        Text(recipe.name).foregroundStyle(.primary)
                        Spacer()
                        if selection == recipe.id { Image(systemName: "checkmark").foregroundStyle(.tint) }
                    }
                }
                .accessibilityIdentifier("mealRecipe.\(recipe.id.uuidString)")
            }
        }
        .saffronScrollableBackground()
        .searchable(text: $query, prompt: "Rezepte suchen")
        .navigationTitle("Rezept auswählen")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private enum PlanningCalendar {
    static let locale = Locale.autoupdatingCurrent
    static let dayFormatter = formatter("EEEE, d. MMMM")
    static let fullDayFormatter = formatter("EEEE, d. MMMM yyyy")
    static let shortDayFormatter = formatter("d. MMM yyyy")

    private static func formatter(_ format: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.calendar = .current
        formatter.dateFormat = format
        return formatter
    }
    static var calendar: Calendar {
        var value = Calendar(identifier: .iso8601)
        value.timeZone = TimeZone(secondsFromGMT: 0)!
        return value
    }
    static func startOfWeek(containing date: LocalDate) -> LocalDate {
        let components = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: date.date)
        return LocalDate(calendar.date(from: components) ?? date.date, calendar: calendar)
    }
    static func adding(days: Int, to date: LocalDate) -> LocalDate {
        LocalDate(calendar.date(byAdding: .day, value: days, to: date.date) ?? date.date, calendar: calendar)
    }
    static func week(starting start: LocalDate) -> [LocalDate] { (0..<7).map { adding(days: $0, to: start) } }
}
