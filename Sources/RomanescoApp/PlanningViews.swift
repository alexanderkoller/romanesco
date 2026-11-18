import SwiftUI
import RomanescoKit

struct PlanningView: View {
    @EnvironmentObject private var model: AppModel
    @AppStorage(MealPlanningPreferenceKeys.weekStart)
    private var weekStartRawValue = MealPlanningWeekStart.defaultValue.rawValue
    @State private var weekStart: LocalDate
#if os(iOS)
    @StateObject private var drag = WeeklyMealDrag()
    @State private var pendingMove: MealEntry?
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.colorSchemeContrast) private var contrast
#endif
    let openRecipe: (UUID) -> Void

    init(openRecipe: @escaping (UUID) -> Void) {
        self.openRecipe = openRecipe
        let preference = MealPlanningWeekStart.stored()
        _weekStart = State(initialValue: preference.startOfWeek(containing: LocalDate(Date())))
    }

    private var days: [LocalDate] { PlanningCalendar.week(starting: weekStart) }
    private var today: LocalDate { LocalDate(Date()) }

    var body: some View {
        Group {
#if os(iOS)
            GeometryReader { viewport in
                // Reserve a 44-point navigator and seven days of ordinary content first.
                let sparePerDay = (viewport.size.height - 44) / 7 - 70
                weekList(daySpacing: min(18, max(2, sparePerDay.rounded(.down))))
            }
#else
            weekList(daySpacing: 0)
#endif
        }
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
        .task { refresh() }
        .onChange(of: weekStartRawValue) {
            weekStart = configuredWeekStart.reanchoredWeekStart(from: weekStart)
            refresh()
        }
    }

    private func weekList(daySpacing: CGFloat) -> some View {
        List {
            Section {
                HStack {
                    Button { moveWeek(-1) } label: {
                        Image(systemName: "chevron.left")
#if os(iOS)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
#endif
                    }
                        .accessibilityLabel("Vorherige Woche")
                        .help("Vorherige Woche")
                        .accessibilityIdentifier("planning.previousWeek")
                    Spacer()
                    Text(weekRange)
                        .font(.subheadline.weight(.semibold))
                        .multilineTextAlignment(.center)
                    Spacer()
                    Button { moveWeek(1) } label: {
                        Image(systemName: "chevron.right")
#if os(iOS)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
#endif
                    }
                        .accessibilityLabel("Nächste Woche")
                        .help("Nächste Woche")
                        .accessibilityIdentifier("planning.nextWeek")
                }
            }
#if os(iOS)
            .listRowBackground(plannerSurface(Capsule()))
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))
#else
            .listRowBackground(RomanescoTheme.surface)
            .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
#endif
            ForEach(days, id: \.self) { day in
                Group {
                    dayHeader(day, spacing: daySpacing)
#if os(iOS)
                        .background(rowMarker(.header(day)))
#endif
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                    let meals = orderedMeals(on: day)
                    ForEach(meals) { meal in
#if os(iOS)
                        if drag.meal?.id == meal.id {
                            emptySlot(on: day, row: .origin(day), target: .origin)
                        } else {
                            mealRow(meal)
                        }
#else
                        mealRow(meal)
#endif
                    }
#if os(iOS)
                    if meals.isEmpty {
                        emptySlot(on: day, row: .empty(day), target: .empty(day))
                    } else if drag.hoveredDay == day, let lifted = drag.meal, meals.last?.id != lifted.id {
                        emptySlot(on: day, row: .append(day), target: .append(day))
                    }
#endif
                }
            }
        }
        .romanescoScrollableBackground()
        .romanescoPrimaryListPresentation()
        .environment(\.defaultMinListRowHeight, 0)
#if os(macOS)
        .frame(maxWidth: 1_040)
        .frame(maxWidth: .infinity, alignment: .leading)
#else
        // Each drop zone draws its own corners, including the last row of the week.
        .listStyle(.plain)
        .contentMargins(.horizontal, 16, for: .scrollContent)
        .listSectionSpacing(0)
        .onDisappear { drag.cancel() }
        .onChange(of: weekStart) { drag.cancel() }
        .onChange(of: scenePhase) {
            if scenePhase != .active { drag.cancel() }
        }
#endif
    }

    private var configuredWeekStart: MealPlanningWeekStart {
        MealPlanningWeekStart(rawValue: weekStartRawValue) ?? .defaultValue
    }

    @ViewBuilder private func mealRow(_ meal: MealEntry) -> some View {
        let siblings = orderedMeals(on: meal.date)
        let index = siblings.firstIndex(where: { $0.id == meal.id }) ?? 0
        let recipeID = meal.recipeID.flatMap { id in model.recipes.contains { $0.id == id } ? id : nil }
        mealRowLabel(meal, showsDisclosure: recipeID != nil)
        .onTapGesture {
            if let recipeID { openRecipe(recipeID) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(recipeID == nil ? [] : .isButton)
        .accessibilityHint(recipeID == nil ? "" : String(localized: "Rezept öffnen"))
        .accessibilityLabel(RomanescoLocalization.format(
            "planning.mealAccessibility",
            table: "Generated",
            meal.recipeTitleSnapshot,
            meal.multiplier.formatted()
        ))
        .accessibilityValue(PlanningCalendar.fullDayFormatter.string(from: meal.date.date(in: .current)))
        .accessibilityIdentifier("planning.meal.\(meal.id.uuidString)")
        .accessibilityAction(named: Text("Auf vorherigen Tag verschieben")) {
            move(meal, to: PlanningCalendar.adding(days: -1, to: meal.date))
        }
        .accessibilityAction(named: Text("Auf nächsten Tag verschieben")) {
            move(meal, to: PlanningCalendar.adding(days: 1, to: meal.date))
        }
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
#if os(iOS)
        .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
        .listRowBackground(
            plannerSurface(UnevenRoundedRectangle(
                topLeadingRadius: index == 0 ? 10 : 0,
                bottomLeadingRadius: index == siblings.count - 1 ? 10 : 0,
                bottomTrailingRadius: index == siblings.count - 1 ? 10 : 0,
                topTrailingRadius: index == 0 ? 10 : 0
            ))
            .padding(.top, index == 0 ? 0 : -1)
            .padding(.bottom, index == siblings.count - 1 ? 0 : -1)
            .clipped()
        )
#else
        .listRowInsets(EdgeInsets(top: 2, leading: 16, bottom: 3, trailing: 16))
        .listRowBackground(RomanescoTheme.surface)
#endif
        .overlay(alignment: .top) {
            if index > 0 {
                Rectangle()
                    .fill(RomanescoTheme.divider)
                    .frame(height: 0.5)
                    .allowsHitTesting(false)
            }
        }
        .listRowSeparator(.hidden)
#if os(iOS)
        .background(rowMarker(.meal(meal)))
#endif
    }

    private func mealRowLabel(_ meal: MealEntry, showsDisclosure: Bool) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(meal.recipeTitleSnapshot)
                    .font(.body)
                    .foregroundStyle(RomanescoTheme.primaryInk)
                if meal.multiplier != 1 || !meal.notes.isEmpty {
                    HStack(spacing: 8) {
                        if meal.multiplier != 1 { Text("× \(meal.multiplier.formatted())") }
                        if !meal.notes.isEmpty { Text(meal.notes).lineLimit(1) }
                    }.font(.caption).foregroundStyle(RomanescoTheme.secondaryInk)
                }
            }
            Spacer()
            if showsDisclosure {
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
            }
        }
#if os(iOS)
        .padding(.vertical, 5)
#endif
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }

#if os(iOS)
    private func plannerSurface<S: InsettableShape>(_ shape: S) -> some View {
        shape.fill(RomanescoTheme.surface)
            .overlay {
                shape.strokeBorder(RomanescoTheme.secondaryInk.opacity(contrast == .increased ? 1 : 0.5))
            }
    }

    private func rowMarker(_ row: PlannerRowMarker.Row) -> some View {
        PlannerRowMarker(row: row, drag: drag, drop: dropMeal)
            .accessibilityHidden(true)
    }

    private func emptySlot(on day: LocalDate, row: PlannerRowMarker.Row, target: WeeklyMealDrag.Target) -> some View {
        let active = drag.hover == target
        let revealed = active || (target != .origin && drag.hoveredDay == day)
        let identifier = revealed ? (target == .origin ? "origin" : "dropZone") : "emptySlot"
        return ZStack(alignment: .leading) {
            Text(verbatim: "M").font(.body).padding(.vertical, 5).hidden()
            Text("Keine Mahlzeit")
                .font(.subheadline)
                .foregroundStyle(RomanescoTheme.secondaryInk)
                .opacity(revealed ? 0 : 1)
        }
        .frame(maxWidth: .infinity, minHeight: target == .origin ? max(44, drag.sourceRowHeight) : 44, alignment: .leading)
        .padding(.horizontal, 16)
        .overlay {
            if revealed { PlannerDropIndicator() }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(revealed ? Text("Mahlzeit hier ablegen") : Text("Keine Mahlzeit"))
        .accessibilityAddTraits(active ? .isSelected : [])
        .accessibilityIdentifier("planning.\(identifier).\(day.description)")
        .background(rowMarker(row))
        .listRowInsets(EdgeInsets())
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
    }

    private func dropMeal(_ meal: MealEntry, on day: LocalDate) {
        let siblings = orderedMeals(on: day)
        if day == meal.date, siblings.last?.id == meal.id { return }
        guard let moved = appending(meal, to: day) else { return }
        pendingMove = moved
        drag.enabled = false
        Task {
            if !(await model.save(moved, expectedRevision: meal.revisionID)) {
                await model.refreshMeals(from: weekStart, through: PlanningCalendar.adding(days: 6, to: weekStart))
            }
            pendingMove = nil
            drag.enabled = true
        }
    }
#endif

    private func dayHeader(_ day: LocalDate, spacing: CGFloat) -> some View {
        Group {
#if os(iOS)
            let layout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
            layout {
                Text(day.date(in: .current), format: .dateTime.weekday(.wide))
                    .font(.headline)
                    .foregroundStyle(day == today ? RomanescoTheme.accent : RomanescoTheme.primaryInk)
                    .overlay(alignment: .leadingFirstTextBaseline) {
                        if day == today {
                            Circle().fill(RomanescoTheme.accent)
                                .frame(width: 5, height: 5)
                                .alignmentGuide(.firstTextBaseline) { d in d[.bottom] + 3 }
                                .offset(x: -11)
                        }
                    }
                if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 0) }
                Text(day.date(in: .current), format: .dateTime.month(.abbreviated).day())
                    .font(.subheadline)
                    .foregroundStyle(RomanescoTheme.secondaryInk)
            }
            .frame(maxWidth: .infinity, minHeight: 22, alignment: .leading)
            .padding(.top, spacing * 0.7)
            .padding(.bottom, spacing * 0.3)
            .overlay(alignment: .top) {
                if day != days.first {
                    Rectangle().fill(RomanescoTheme.divider).frame(height: 0.5)
                }
            }
#else
            HStack(spacing: 8) {
                if day == today { Capsule().fill(RomanescoTheme.accent).frame(width: 4, height: 16) }
                Text(PlanningCalendar.dayFormatter.string(from: day.date(in: .current)))
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
            .font(.subheadline.weight(day == today ? .medium : .regular))
            .textCase(nil)
            .foregroundStyle(day == today ? RomanescoTheme.accent : RomanescoTheme.secondaryInk)
#endif
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(PlanningCalendar.fullDayFormatter.string(from: day.date(in: .current)))
        .accessibilityIdentifier("planning.dayHeader.\(day.description)")
        .listRowInsets(EdgeInsets(top: 2, leading: 16, bottom: 0, trailing: 16))
    }

    private func orderedMeals(on date: LocalDate) -> [MealEntry] {
        var meals = model.meals
#if os(iOS)
        if let pendingMove {
            meals.removeAll { $0.id == pendingMove.id }
            meals.append(pendingMove)
        }
#endif
        return meals
            .filter { $0.date == date }
            .sorted {
                if $0.position != $1.position { return $0.position < $1.position }
                if $0.slot != $1.slot {
                    return MealSlot.allCases.firstIndex(of: $0.slot)! < MealSlot.allCases.firstIndex(of: $1.slot)!
                }
                return $0.id.uuidString < $1.id.uuidString
            }
    }

    private func move(_ meal: MealEntry, by offset: Int) {
        var ordered = orderedMeals(on: meal.date)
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

    private func move(_ meal: MealEntry, to date: LocalDate) {
        guard meal.date != date, let updated = appending(meal, to: date) else { return }
        Task {
            if await model.save(updated, expectedRevision: meal.revisionID) {
                refresh()
            }
        }
    }

    private func appending(_ meal: MealEntry, to day: LocalDate) -> MealEntry? {
        let last = orderedMeals(on: day).last { $0.id != meal.id }?.position ?? -1_024
        guard last < Int64.max else {
            model.errorMessage = String(localized: "Die letzte Mahlzeit dieses Tages hat bereits die höchste mögliche Position.")
            return nil
        }
        var updated = meal
        updated.date = day
        updated.position = min(last, Int64.max - 1_024) + 1_024
        return updated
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
        return PlanningCalendar.weekRangeFormatter.string(from: weekStart.date(in: .current), to: last.date(in: .current))
    }
}

#if os(iOS)
private struct PlannerDropIndicator: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var visible = false

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "arrow.down.circle.fill")
            Text("Hier ablegen")
        }
        .font(.subheadline.weight(.semibold))
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .foregroundStyle(RomanescoTheme.canvas)
        .background(RomanescoTheme.accent, in: RoundedRectangle(cornerRadius: 10))
        .opacity(visible ? 1 : 0)
        .onAppear {
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.14)) { visible = true }
        }
        .allowsHitTesting(false)
    }
}
#endif

struct RecipeMealPlanQuickAddView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let recipe: Recipe
    let multiplier: Decimal
    @State private var date = Date()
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
                slot: .dinner,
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

private enum PlanningCalendar {
    static let locale = Locale.autoupdatingCurrent
    static let dayFormatter = formatter("MMMMEEEEd")
    static let fullDayFormatter = formatter("yMMMMEEEEd")
    static let weekRangeFormatter: DateIntervalFormatter = {
        let formatter = DateIntervalFormatter()
        formatter.locale = locale
        formatter.calendar = .current
        formatter.dateTemplate = "yMMMd"
        return formatter
    }()

    private static func formatter(_ format: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.calendar = .current
        formatter.setLocalizedDateFormatFromTemplate(format)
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
