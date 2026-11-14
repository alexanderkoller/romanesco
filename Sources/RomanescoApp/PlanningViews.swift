import SwiftUI
import RomanescoKit

struct PlanningView: View {
    @EnvironmentObject private var model: AppModel
    @AppStorage(MealPlanningPreferenceKeys.weekStart)
    private var weekStartRawValue = MealPlanningWeekStart.defaultValue.rawValue
    @State private var weekStart: LocalDate
    @State private var editor: MealEditorRequest?

    init() {
        let preference = MealPlanningWeekStart.stored()
        _weekStart = State(initialValue: preference.startOfWeek(containing: LocalDate(Date())))
    }

    private var days: [LocalDate] { PlanningCalendar.week(starting: weekStart) }
    private var today: LocalDate { LocalDate(Date()) }

    var body: some View {
        List {
            Section {
                HStack {
                    Button { moveWeek(-1) } label: { Image(systemName: "chevron.left") }
                        .accessibilityLabel("Vorherige Woche")
                        .help("Vorherige Woche")
                        .accessibilityIdentifier("planning.previousWeek")
                    Spacer()
                    VStack(spacing: 2) {
                        Text("Wochenübersicht").font(.caption).foregroundStyle(.secondary)
                        Text(weekRange).font(.headline).multilineTextAlignment(.center)
                    }
                    Spacer()
                    Button { moveWeek(1) } label: { Image(systemName: "chevron.right") }
                        .accessibilityLabel("Nächste Woche")
                        .help("Nächste Woche")
                        .accessibilityIdentifier("planning.nextWeek")
                }
            }.listRowBackground(RomanescoTheme.surface)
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
                    .accessibilityLabel(RomanescoLocalization.format(
                        "planning.addMeal",
                        table: "Generated",
                        PlanningCalendar.dayFormatter.string(from: day.date(in: .current))
                    ))
                    .accessibilityIdentifier("planning.add.\(day.description)")
                } header: {
                    HStack(spacing: 8) {
                        if day == today { Capsule().fill(RomanescoTheme.accent).frame(width: 4, height: 16) }
                        Text(PlanningCalendar.dayFormatter.string(from: day.date(in: .current)))
                    }
                    .textCase(nil)
                    .foregroundStyle(day == today ? RomanescoTheme.accent : RomanescoTheme.secondaryInk)
                    .accessibilityLabel(PlanningCalendar.fullDayFormatter.string(from: day.date(in: .current)))
                }
                .listRowBackground(day == today ? RomanescoTheme.wash : RomanescoTheme.surface)
            }
        }
        .romanescoScrollableBackground()
        .romanescoPrimaryListPresentation()
#if os(macOS)
        .frame(maxWidth: 1_040)
        .frame(maxWidth: .infinity, alignment: .leading)
#endif
        .navigationTitle("Wochenplan")
        .romanescoInlineNavigationTitle()
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button("Heute") {
                    weekStart = configuredWeekStart.startOfWeek(containing: LocalDate(Date()))
                    refresh()
                }
                    .help("Heute")
                    .accessibilityIdentifier("planning.today")
            }
        }
        .sheet(item: $editor, onDismiss: { refresh() }) { request in
            MealEditorView(day: request.day, meal: request.meal)
        }
        .task { refresh() }
        .onChange(of: weekStartRawValue) {
            weekStart = configuredWeekStart.reanchoredWeekStart(from: weekStart)
            refresh()
        }
    }

    private var configuredWeekStart: MealPlanningWeekStart {
        MealPlanningWeekStart(rawValue: weekStartRawValue) ?? .defaultValue
    }

    @ViewBuilder private func mealRow(_ meal: MealEntry) -> some View {
        let siblings = orderedMeals(on: meal.date, in: meal.slot)
        let index = siblings.firstIndex(where: { $0.id == meal.id }) ?? 0
        Button { editor = MealEditorRequest(day: meal.date, meal: meal) } label: {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(meal.slot.localizedDisplayName)
                        .font(.caption.weight(.semibold)).foregroundStyle(RomanescoTheme.secondaryInk)
                    Text(meal.recipeTitleSnapshot).foregroundStyle(.primary)
                    HStack(spacing: 8) {
                        if meal.multiplier != 1 { Text("× \(meal.multiplier.formatted())") }
                        if !meal.notes.isEmpty { Text(meal.notes).lineLimit(1) }
                    }.font(.caption).foregroundStyle(RomanescoTheme.secondaryInk)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
            }
        }
        .accessibilityLabel(RomanescoLocalization.format(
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
                .tint(RomanescoTheme.information)
                .accessibilityIdentifier("planning.moveUp.\(meal.id.uuidString)")
            }
            if index + 1 < siblings.count {
                Button { move(meal, by: 1) } label: {
                    Label("Nach unten", systemImage: "arrow.down")
                }
                .tint(RomanescoTheme.information)
                .accessibilityIdentifier("planning.moveDown.\(meal.id.uuidString)")
            }
        }
        .swipeActions {
            Button(role: .destructive) { Task { await model.delete(meal) } } label: {
                Label("Löschen", systemImage: "trash")
            }
        }
#if os(macOS)
        .contextMenu {
            Button("Bearbeiten", systemImage: "pencil") {
                editor = MealEditorRequest(day: meal.date, meal: meal)
            }
            if index > 0 {
                Button("Nach oben", systemImage: "arrow.up") { move(meal, by: -1) }
            }
            if index + 1 < siblings.count {
                Button("Nach unten", systemImage: "arrow.down") { move(meal, by: 1) }
            }
            Divider()
            Button("Löschen", systemImage: "trash", role: .destructive) {
                Task { await model.delete(meal) }
            }
        }
#endif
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

struct RecipeMealPlanQuickAddView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let recipe: Recipe
    let multiplier: Decimal
    @State private var date = Date()
    @State private var slot = MealSlot.dinner
    @State private var isSaving = false
    @State private var visibleMonth = Calendar.current.date(
        from: Calendar.current.dateComponents([.year, .month], from: Date())
    ) ?? Date()
    @State private var plannedDates: Set<LocalDate> = []

    var body: some View {
        NavigationStack {
            Form {
                Section("Tag") {
                    MealPlanCalendarView(
                        selection: $date,
                        plannedDates: plannedDates,
                        visibleMonthChanged: updateVisibleMonth
                    )
                    .frame(minHeight: 340)
                }
                Section {
                    Picker("Mahlzeit", selection: $slot) {
                        ForEach(MealSlot.allCases, id: \.self) {
                            Text($0.localizedDisplayName).tag($0)
                        }
                    }
                    .pickerStyle(.menu)
                    .accessibilityIdentifier("mealPlanQuickAdd.slot")
                }
            }
            .romanescoScrollableBackground()
            .navigationTitle("Mahlzeit hinzufügen")
            .romanescoInlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: {
                        Label("Abbrechen", systemImage: "xmark").labelStyle(.iconOnly)
                    }
                        .disabled(isSaving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        save()
                    } label: {
                        if isSaving { ProgressView().controlSize(.small) }
                        else { Label("Hinzufügen", systemImage: "checkmark").labelStyle(.iconOnly) }
                    }
                    .disabled(isSaving)
                    .accessibilityLabel("Hinzufügen")
                    .accessibilityIdentifier("mealPlanQuickAdd.save")
                }
            }
#if os(iOS)
            .interactiveDismissDisabled(isSaving)
#endif
            .task(id: visibleMonth) { await loadVisibleMonth() }
        }
    }

    private func updateVisibleMonth(_ components: DateComponents) {
        guard let year = components.year, let month = components.month,
              let start = Calendar.current.date(from: DateComponents(year: year, month: month, day: 1)) else { return }
        visibleMonth = start
    }

    private func loadVisibleMonth() async {
        let calendar = Calendar.current
        let components = calendar.dateComponents([.year, .month], from: visibleMonth)
        guard let year = components.year, let month = components.month,
              let start = calendar.date(from: DateComponents(year: year, month: month, day: 1)),
              let nextMonth = calendar.date(byAdding: .month, value: 1, to: start),
              let end = calendar.date(byAdding: .day, value: -1, to: nextMonth) else { return }
        let monthKey = LocalDate(start)
        guard let dates = await model.plannedMealDates(
            from: monthKey,
            through: LocalDate(end)
        ) else { return }
        let currentMonth = Calendar.current.dateComponents([.year, .month], from: visibleMonth)
        guard currentMonth.year == year, currentMonth.month == month else { return }
        plannedDates = dates
    }

    private func save() {
        guard !isSaving else { return }
        isSaving = true
        Task {
            let saved = await model.addToMealPlan(
                recipe: recipe,
                on: LocalDate(date),
                slot: slot,
                multiplier: multiplier
            )
            if saved { dismiss() }
            else { isSaving = false }
        }
    }
}

private struct MealPlanCalendarView: View {
    @Environment(\.locale) private var locale
    @Binding var selection: Date
    let plannedDates: Set<LocalDate>
    let visibleMonthChanged: (DateComponents) -> Void
    @State private var visibleMonth: Date
    @ScaledMetric(relativeTo: .body) private var markerDiameter = 34
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 4), count: 7)

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = locale
        calendar.timeZone = .autoupdatingCurrent
        return calendar
    }

    init(
        selection: Binding<Date>,
        plannedDates: Set<LocalDate>,
        visibleMonthChanged: @escaping (DateComponents) -> Void
    ) {
        _selection = selection
        self.plannedDates = plannedDates
        self.visibleMonthChanged = visibleMonthChanged
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = .autoupdatingCurrent
        calendar.timeZone = .autoupdatingCurrent
        let month = calendar.date(
            from: calendar.dateComponents([.year, .month], from: selection.wrappedValue)
        ) ?? selection.wrappedValue
        _visibleMonth = State(initialValue: month)
    }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 4) {
                Text(visibleMonth, format: .dateTime.month(.wide).year())
                    .font(.title3.bold())
                    .accessibilityIdentifier("mealPlanQuickAdd.monthTitle")
                Spacer()
                monthButton(systemImage: "chevron.left", label: "Vorheriger Monat", offset: -1)
                monthButton(systemImage: "chevron.right", label: "Nächster Monat", offset: 1)
            }

            LazyVGrid(columns: columns, spacing: 4) {
                ForEach(Array(weekdaySymbols.enumerated()), id: \.offset) { _, symbol in
                    Text(symbol.uppercased())
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(RomanescoTheme.secondaryInk)
                        .frame(maxWidth: .infinity, minHeight: 28)
                        .accessibilityHidden(true)
                }

                ForEach(Array(monthCells.enumerated()), id: \.offset) { _, day in
                    if let day {
                        dayButton(day)
                    } else {
                        Color.clear.frame(minHeight: 44).accessibilityHidden(true)
                    }
                }
            }
        }
        .onChange(of: visibleMonth, initial: false) { _, month in
            visibleMonthChanged(calendar.dateComponents([.year, .month], from: month))
        }
    }

    private var weekdaySymbols: [String] {
        let symbols = calendar.shortStandaloneWeekdaySymbols
        let start = max(0, calendar.firstWeekday - 1)
        return Array(symbols[start...]) + Array(symbols[..<start])
    }

    private var monthCells: [Date?] {
        guard let interval = calendar.dateInterval(of: .month, for: visibleMonth),
              let dayRange = calendar.range(of: .day, in: .month, for: visibleMonth) else { return [] }
        let firstWeekday = calendar.component(.weekday, from: interval.start)
        let leading = (firstWeekday - calendar.firstWeekday + 7) % 7
        var cells = Array<Date?>(repeating: nil, count: leading)
        cells.append(contentsOf: dayRange.compactMap { day in
            calendar.date(byAdding: .day, value: day - 1, to: interval.start)
        })
        while cells.count < 42 { cells.append(nil) }
        return cells
    }

    private func monthButton(systemImage: String, label: LocalizedStringKey, offset: Int) -> some View {
        Button {
            guard let month = calendar.date(byAdding: .month, value: offset, to: visibleMonth),
                  let start = calendar.date(from: calendar.dateComponents([.year, .month], from: month)) else { return }
            withAnimation(.snappy) { visibleMonth = start }
        } label: {
            Image(systemName: systemImage)
                .font(.headline)
                .frame(width: 44, height: 44)
        }
        .accessibilityLabel(label)
        .accessibilityIdentifier(offset < 0 ? "mealPlanQuickAdd.previousMonth" : "mealPlanQuickAdd.nextMonth")
    }

    private func dayButton(_ day: Date) -> some View {
        let localDate = LocalDate(day, calendar: calendar)
        let selected = localDate == LocalDate(selection, calendar: calendar)
        let planned = plannedDates.contains(localDate)
        let today = calendar.isDateInToday(day)
        let diameter = min(markerDiameter, 38)

        return Button {
            selection = day
        } label: {
            ZStack {
                if selected {
                    Circle()
                        .fill(RomanescoTheme.accent)
                        .frame(width: diameter, height: diameter)
                }
                if planned {
                    Circle()
                        .stroke(RomanescoTheme.information, lineWidth: 2)
                        .frame(
                            width: selected ? diameter + 7 : diameter,
                            height: selected ? diameter + 7 : diameter
                        )
                }
                Text(day, format: .dateTime.day())
                    .font(.body.weight(today ? .semibold : .regular))
                    .foregroundStyle(
                        selected ? RomanescoTheme.canvas : (today ? RomanescoTheme.accent : RomanescoTheme.primaryInk)
                    )
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(day.formatted(date: .complete, time: .omitted))
        .accessibilityValue(planned ? String(localized: "Mahlzeit geplant") : "")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("mealPlanQuickAdd.date.\(localDate.description)")
        .frame(minWidth: 44, minHeight: 44)
        .contentShape(Rectangle())
    }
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
                    .accessibilityIdentifier("mealEditor.multiplier")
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
            .romanescoScrollableBackground()
            .romanescoInlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Sichern") { Task { await save() } }.disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty).accessibilityIdentifier("mealEditor.save") }
            }
            .sheet(item: $shoppingRecipe) { recipe in
                IngredientSelectionView(
                    recipe: recipe,
                    multiplier: multiplier,
                    convertToDefault: convertShoppingMeasurements
                )
            }
        }
    }

    private var selectedRecipe: Recipe? {
        recipeID.flatMap { id in model.recipes.first { $0.id == id } }
    }

    private func save() async {
        guard let household = model.household else { return }
        let linkedRecipe = selectedRecipe
        var value = original ?? MealEntry(householdID: household.id, date: LocalDate(date), recipeTitleSnapshot: title)
        value.date = LocalDate(date)
        value.slot = slot
        if original == nil || original?.date != value.date || original?.slot != value.slot {
            guard let position = await model.nextMealPosition(on: value.date, in: value.slot, excluding: value.id) else { return }
            value.position = position
        }
        value.recipeID = linkedRecipe?.id
        value.recipeTitleSnapshot = title
        value.multiplier = Decimal(multiplier)
        value.notes = notes
        if await model.save(value, expectedRevision: original?.revisionID) { dismiss() }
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
        .romanescoScrollableBackground()
        .searchable(text: $query, prompt: "Rezepte suchen")
        .navigationTitle("Rezept auswählen")
        .romanescoInlineNavigationTitle()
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
    static func adding(days: Int, to date: LocalDate) -> LocalDate {
        let instant = date.date(in: calendar)
        return LocalDate(calendar.date(byAdding: .day, value: days, to: instant) ?? instant, calendar: calendar)
    }
    static func week(starting start: LocalDate) -> [LocalDate] { (0..<7).map { adding(days: $0, to: start) } }
}
