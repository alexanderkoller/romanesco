import SwiftUI
import RomanescoKit
#if os(iOS)
import UIKit
import UniformTypeIdentifiers
#endif

#if os(iOS)
private struct MealPlanDayDropTarget: UIViewRepresentable {
    let targeted: (Bool) -> Void
    let dropped: (String) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(target: self)
    }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        view.addInteraction(UIDropInteraction(delegate: context.coordinator))
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.target = self
    }

    final class Coordinator: NSObject, UIDropInteractionDelegate {
        var target: MealPlanDayDropTarget
        private var acceptedDrop = false

        init(target: MealPlanDayDropTarget) {
            self.target = target
        }

        func dropInteraction(_ interaction: UIDropInteraction, canHandle session: UIDropSession) -> Bool {
            session.hasItemsConforming(toTypeIdentifiers: [UTType.utf8PlainText.identifier])
        }

        func dropInteraction(_ interaction: UIDropInteraction, sessionDidEnter session: UIDropSession) {
            acceptedDrop = false
            target.targeted(true)
        }

        func dropInteraction(_ interaction: UIDropInteraction, sessionDidExit session: UIDropSession) {
            if !acceptedDrop { target.targeted(false) }
        }

        func dropInteraction(_ interaction: UIDropInteraction, sessionDidEnd session: UIDropSession) {
            if !acceptedDrop { target.targeted(false) }
            acceptedDrop = false
        }

        func dropInteraction(
            _ interaction: UIDropInteraction,
            sessionDidUpdate session: UIDropSession
        ) -> UIDropProposal {
            target.targeted(true)
            return UIDropProposal(operation: .move)
        }

        func dropInteraction(_ interaction: UIDropInteraction, performDrop session: UIDropSession) {
            acceptedDrop = true
            session.loadObjects(ofClass: NSString.self) { [weak self] objects in
                guard let self,
                      let value = objects.first as? NSString else {
                    self?.target.targeted(false)
                    return
                }
                self.target.dropped(value as String)
            }
        }
    }
}
#endif

struct PlanningView: View {
    private struct MealDrag {
        let id: UUID
        let sourceDay: LocalDate
    }

    @EnvironmentObject private var model: AppModel
    @AppStorage(MealPlanningPreferenceKeys.weekStart)
    private var weekStartRawValue = MealPlanningWeekStart.defaultValue.rawValue
    @State private var weekStart: LocalDate
    @State private var mealDrag: MealDrag?
    @State private var dropTargetDay: LocalDate?
    @State private var pendingDropDay: LocalDate?
    let openRecipe: (UUID) -> Void

    init(openRecipe: @escaping (UUID) -> Void) {
        self.openRecipe = openRecipe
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
                    Text(weekRange)
                        .font(.subheadline.weight(.semibold))
                        .multilineTextAlignment(.center)
                    Spacer()
                    Button { moveWeek(1) } label: { Image(systemName: "chevron.right") }
                        .accessibilityLabel("Nächste Woche")
                        .help("Nächste Woche")
                        .accessibilityIdentifier("planning.nextWeek")
                }
            }
            .listRowBackground(RomanescoTheme.surface)
            .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
            ForEach(days, id: \.self) { day in
                Group {
                    dayHeader(day)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                    ForEach(orderedMeals(on: day)) { meal in mealRow(meal) }
                    dayDropZone(day)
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
        .listSectionSpacing(0)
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
        let siblings = orderedMeals(on: meal.date)
        let index = siblings.firstIndex(where: { $0.id == meal.id }) ?? 0
        let recipeID = meal.recipeID.flatMap { id in model.recipes.contains { $0.id == id } ? id : nil }
        mealRowLabel(meal, showsDisclosure: recipeID != nil)
        .onTapGesture {
            if let recipeID { openRecipe(recipeID) }
        }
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
        .onDrag {
            mealDrag = MealDrag(id: meal.id, sourceDay: meal.date)
            return NSItemProvider(object: meal.id.uuidString as NSString)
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
        .listRowInsets(EdgeInsets(top: 2, leading: 16, bottom: 3, trailing: 16))
        .listRowBackground(RomanescoTheme.surface)
        .overlay(alignment: .top) {
            if index > 0 {
                Rectangle()
                    .fill(RomanescoTheme.divider)
                    .frame(height: 0.5)
                    .allowsHitTesting(false)
            }
        }
        .listRowSeparator(.hidden)
    }

    private func mealRowLabel(_ meal: MealEntry, showsDisclosure: Bool) -> some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(meal.recipeTitleSnapshot)
                    .font(.body)
                    .foregroundStyle(RomanescoTheme.primaryInk)
                HStack(spacing: 8) {
                    if meal.multiplier != 1 { Text("× \(meal.multiplier.formatted())") }
                    if !meal.notes.isEmpty { Text(meal.notes).lineLimit(1) }
                }.font(.caption).foregroundStyle(RomanescoTheme.secondaryInk)
            }
            Spacer()
            if showsDisclosure {
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
            }
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }

    private func dayHeader(_ day: LocalDate) -> some View {
        HStack(spacing: 8) {
            if day == today { Capsule().fill(RomanescoTheme.accent).frame(width: 4, height: 16) }
            Text(PlanningCalendar.dayFormatter.string(from: day.date(in: .current)))
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
        .font(.subheadline.weight(day == today ? .medium : .regular))
        .textCase(nil)
        .foregroundStyle(day == today ? RomanescoTheme.accent : RomanescoTheme.secondaryInk)
        .accessibilityLabel(PlanningCalendar.fullDayFormatter.string(from: day.date(in: .current)))
        .accessibilityIdentifier("planning.dayHeader.\(day.description)")
        .listRowInsets(EdgeInsets(top: 2, leading: 16, bottom: 0, trailing: 16))
    }

    @ViewBuilder private func dayDropZone(_ day: LocalDate) -> some View {
        let content = VStack(spacing: 0) {
            if dropTargetDay == day {
                dropPlaceholder(day)
                    .padding(.top, 2)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 4)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
            Color.clear.frame(height: 24)
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .accessibilityElement(children: .contain)
        .accessibilityLabel(PlanningCalendar.fullDayFormatter.string(from: day.date(in: .current)))
        .accessibilityValue(dropTargetDay == day ? String(localized: "Hier ablegen") : "")
        .accessibilityIdentifier("planning.dropZone.\(day.description)")
        .textCase(nil)
        .environment(\.defaultMinListRowHeight, 0)
        .listRowInsets(EdgeInsets())
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)

#if os(iOS)
        content.overlay {
            MealPlanDayDropTarget(
                targeted: { updateDropTarget(day, isTargeted: $0) },
                dropped: { _ = moveDroppedMeal($0, to: day) }
            )
            .accessibilityHidden(true)
        }
#else
        content.dropDestination(for: String.self) { items, _ in
            guard let id = items.first else { return false }
            return moveDroppedMeal(id, to: day)
        } isTargeted: { isTargeted in
            updateDropTarget(day, isTargeted: isTargeted)
        }
#endif
    }

    private func dropPlaceholder(_ day: LocalDate) -> some View {
        ZStack(alignment: .leading) {
            if let mealDrag,
               let meal = model.meals.first(where: { $0.id == mealDrag.id }) {
                mealRowLabel(meal, showsDisclosure: meal.recipeID != nil)
                    .hidden()
                    .accessibilityHidden(true)
            }
            HStack(spacing: 8) {
                Label("Hier ablegen", systemImage: "arrow.down.circle.fill")
                    .font(.body.weight(.medium))
                    .foregroundStyle(RomanescoTheme.accent)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        }
        .padding(.horizontal, 12)
        .background(RomanescoTheme.wash, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(RomanescoTheme.accent, lineWidth: 1.5)
        }
        .accessibilityIdentifier("planning.dropPlaceholder.\(day.description)")
    }

    private func orderedMeals(on date: LocalDate) -> [MealEntry] {
        model.meals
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

    private func updateDropTarget(_ day: LocalDate, isTargeted: Bool) {
        if isTargeted {
            if mealDrag?.sourceDay == day {
                return
            }
            guard dropTargetDay != day else { return }
            withAnimation(.easeOut(duration: 0.18)) { dropTargetDay = day }
        } else if dropTargetDay == day, pendingDropDay != day {
            withAnimation(.easeOut(duration: 0.12)) { dropTargetDay = nil }
        }
    }

    private func moveDroppedMeal(_ id: String, to date: LocalDate) -> Bool {
        guard let id = UUID(uuidString: id),
              let meal = model.meals.first(where: { $0.id == id }),
              meal.date != date else {
            updateDropTarget(date, isTargeted: false)
            return false
        }
        pendingDropDay = date
        dropTargetDay = date
        move(meal, to: date) { finishDrop(on: date) }
        return true
    }

    private func move(_ meal: MealEntry, to date: LocalDate, completion: (() -> Void)? = nil) {
        guard meal.date != date else { completion?(); return }
        Task {
            defer { completion?() }
            var updated = meal
            updated.date = date
            updated.position = (orderedMeals(on: date).map(\.position).max() ?? -1_024) + 1_024
            if await model.save(updated, expectedRevision: meal.revisionID) {
                refresh()
            }
        }
    }

    private func finishDrop(on day: LocalDate) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            mealDrag = nil
            if pendingDropDay == day { pendingDropDay = nil }
            if dropTargetDay == day { dropTargetDay = nil }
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
