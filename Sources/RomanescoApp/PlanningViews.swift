import SwiftUI
import RomanescoKit

struct PlanningView: View {
    @EnvironmentObject private var model: AppModel
    @AppStorage(MealPlanningPreferenceKeys.weekStart)
    private var weekStartRawValue = MealPlanningWeekStart.defaultValue.rawValue
    @State private var weekStart: LocalDate
    /// A meal just dropped on another day, shown there until the repository confirms the move.
    @State private var pendingMove: MealEntry?
#if os(iOS)
    @StateObject private var drag = WeeklyMealDrag()
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.colorSchemeContrast) private var contrast
#else
    @State private var macDayFrames: [LocalDate: CGRect] = [:]
    @State private var macCardFrames: [EntityID: CGRect] = [:]
    @State private var macDropSlotFrame: CGRect?
    @State private var macViewportSize: CGSize = .zero
    @State private var macDrag: MacMealDrag?
    @State private var hoveredMealID: EntityID?
    @State private var selectedMealID: EntityID?
    @State private var selectedDay: LocalDate?
    @FocusState private var weekFocused: Bool
    @State private var editOwner = UUID()
    private static let macWeekCoordinates = "planning.week"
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
                // Reserve a 44-point navigator and seven days of ordinary content first. Spacing
                // depends on the screen only, never on the meals: adding or moving a meal must not
                // shift the week. A week with extra meals scrolls instead.
                let sparePerDay = (viewport.size.height - 44) / 7 - 70
                weekList(daySpacing: min(18, max(2, sparePerDay.rounded(.down))))
            }
#else
            macWeek
#endif
        }
        .navigationTitle("Wochenplan")
        .romanescoInlineNavigationTitle()
        .toolbar {
#if os(macOS)
            ToolbarItem(placement: .primaryAction) {
                // Week paging lives in the toolbar on the Mac, one control like Calendar's ‹ Today ›.
                ControlGroup {
                    Button("Vorherige Woche", systemImage: "chevron.left") { moveWeek(-1) }
                        .help("Vorherige Woche")
                        .accessibilityIdentifier("planning.previousWeek")
                    todayButton
                    Button("Nächste Woche", systemImage: "chevron.right") { moveWeek(1) }
                        .help("Nächste Woche")
                        .accessibilityIdentifier("planning.nextWeek")
                }
                .controlGroupStyle(.navigation)
            }
#else
            ToolbarItemGroup(placement: .primaryAction) { todayButton }
#endif
        }
#if os(macOS)
        .navigationSubtitle(weekRange)
#endif
        .task { refresh() }
        .onChange(of: weekStartRawValue) {
            weekStart = configuredWeekStart.reanchoredWeekStart(from: weekStart)
            refresh()
        }
    }

    private var todayButton: some View {
        Button("Heute") {
            weekStart = configuredWeekStart.startOfWeek(containing: LocalDate(Date()))
            refresh()
        }
        .help("Heute")
        .accessibilityIdentifier("planning.today")
    }

    private var weekNavigator: some View {
        HStack {
            Button { moveWeek(-1) } label: {
                Image(systemName: "chevron.left")
#if os(iOS)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
#endif
            }
            // Two buttons share one List row: without their own style, iOS turns the row into
            // a single button that fires both actions and the week never changes.
            .buttonStyle(.borderless)
            .accessibilityLabel("Vorherige Woche")
            .help("Vorherige Woche")
            .accessibilityIdentifier("planning.previousWeek")
            Spacer()
            Text(weekRange)
                .font(.subheadline.weight(.semibold))
                .multilineTextAlignment(.center)
                .accessibilityIdentifier("planning.weekRange")
            Spacer()
            Button { moveWeek(1) } label: {
                Image(systemName: "chevron.right")
#if os(iOS)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
#endif
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Nächste Woche")
            .help("Nächste Woche")
            .accessibilityIdentifier("planning.nextWeek")
        }
    }

#if os(macOS)
    /// The week as a calendar's week view: one column per day under a header row,
    /// separated by hairlines that run the full height, with each meal as a photo card.
    ///
    /// Like a calendar, a click selects a card (or a day), a double click opens the recipe,
    /// ← and → page by week, and Edit's Cut, Copy, Paste and Delete act on the selection.
    private var macWeek: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(days, id: \.self) { day in
                    macCalendarHeader(day)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .frame(height: 44)
            Rectangle().fill(RomanescoTheme.divider).frame(height: 1)
            ScrollView {
                HStack(alignment: .top, spacing: 0) {
                    ForEach(days, id: \.self) { day in
                        macCalendarDay(day)
                    }
                }
                // Columns fill the window so a meal can be dropped anywhere in a day.
                .frame(minHeight: macViewportSize.height, alignment: .top)
            }
            .coordinateSpace(name: Self.macWeekCoordinates)
            .onGeometryChange(for: CGSize.self, of: { $0.size }) { macViewportSize = $0 }
            .onPreferenceChange(MacPlannerDayFrames.self) { macDayFrames = $0 }
            .onPreferenceChange(MacPlannerCardFrames.self) { macCardFrames = $0 }
            .onPreferenceChange(MacPlannerDropSlotFrame.self) { macDropSlotFrame = $0 }
            .overlay(alignment: .topLeading) { macLiftedCard }
        }
        .background {
            HStack(spacing: 0) {
                ForEach(days, id: \.self) { day in
                    (isDaySelected(day) ? RomanescoTheme.secondaryInk.opacity(0.06) : Color.clear)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .overlay(alignment: .trailing) {
                            if day != days.last {
                                Rectangle().fill(RomanescoTheme.divider).frame(width: 1)
                            }
                        }
                }
            }
            .background(RomanescoTheme.surface)
        }
        .pointerStyle(macDrag == nil ? nil : .grabActive)
        .focusable()
        .focusEffectDisabled()
        .focused($weekFocused)
        .onAppear { weekFocused = true }
        .task(id: macCardFrames.count) {
            guard MacSnapshotDriver.shared.plannerPose != nil else { return }
            // Pose only once layout has settled, so the lifted card copies its final frame.
            try? await Task.sleep(for: .milliseconds(800))
            await applySnapshotPose()
        }
        .onKeyPress(.leftArrow) { moveWeek(-1); return .handled }
        .onKeyPress(.rightArrow) { moveWeek(1); return .handled }
        .onKeyPress(.return) {
            guard let meal = selectedMeal else { return .ignored }
            openIfPossible(meal)
            return .handled
        }
        .onKeyPress(.escape) {
            guard selectedMealID != nil || selectedDay != nil else { return .ignored }
            selectedMealID = nil
            selectedDay = nil
            return .handled
        }
        .onKeyPress(keys: [.delete, .deleteForward]) { _ in
            guard let meal = selectedMeal else { return .ignored }
            deleteSelected(meal)
            return .handled
        }
        // Edit ▸ Cut, Copy, Paste and Delete reach the planner through MacEditCommands
        // whenever its window is in front and no text field is editing, independent of
        // which view holds keyboard focus.
        .background(MacWindowReader { MacPlannerEdit.shared.window = $0 })
        .onAppear {
            MacPlannerEdit.shared.owner = editOwner
            MacPlannerEdit.shared.handlers = MacPlannerEdit.Handlers(
                cut: {
                    guard let meal = selectedMeal else { return false }
                    _ = copySelectedMeal()
                    deleteSelected(meal)
                    return true
                },
                copy: { copySelectedMeal() },
                paste: { pasteMeal(); return true },
                delete: {
                    guard let meal = selectedMeal else { return false }
                    deleteSelected(meal)
                    return true
                }
            )
        }
        .onDisappear {
            // SwiftUI may show a new planner before the old one disappears; only the
            // planner that registered the handlers removes them.
            if MacPlannerEdit.shared.owner == editOwner {
                MacPlannerEdit.shared.handlers = nil
                MacPlannerEdit.shared.owner = nil
            }
        }
    }

    private func macCalendarHeader(_ day: LocalDate) -> some View {
        let date = day.date(in: .current)
        let isToday = day == today
        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(date, format: .dateTime.weekday(.abbreviated))
                .font(.title3)
                .foregroundStyle(RomanescoTheme.secondaryInk)
            // Today's number sits in an accent disc, as in Calendar; the label below also
            // says "today" to VoiceOver, so colour is not the only signal.
            Text(date, format: .dateTime.day())
                .font(.title3.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(isToday ? RomanescoTheme.surface : RomanescoTheme.primaryInk)
                .padding(.horizontal, isToday ? 7 : 0)
                .padding(.vertical, isToday ? 2 : 0)
                .background {
                    if isToday { Capsule().fill(RomanescoTheme.accent) }
                }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .padding(.horizontal, 10)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(PlanningCalendar.fullDayFormatter.string(from: date))
        .accessibilityValue(isToday ? Text("Heute") : Text(verbatim: ""))
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("planning.dayHeader.\(day.description)")
    }

    /// Columns under about 125 pt (a narrow window) tighten cards so titles wrap at words.
    private var macCompactColumns: Bool { macViewportSize.width > 0 && macViewportSize.width / 7 < 125 }
    private static let macCardRadius: CGFloat = 8

    private var selectedMeal: MealEntry? {
        selectedMealID.flatMap { id in model.meals.first { $0.id == id } }
    }

    private func isDaySelected(_ day: LocalDate) -> Bool {
        selectedMealID == nil && selectedDay == day && macDrag == nil
    }

    private func macCalendarDay(_ day: LocalDate) -> some View {
        let meals = orderedMeals(on: day)
        let isDropTarget = macDrag?.destination == day
        return VStack(alignment: .leading, spacing: 8) {
            ForEach(meals) { meal in
                macCalendarCard(meal)
            }
            // As on the iPhone, the day under the pointer shows a card-shaped slot at its end:
            // that is where the meal lands, wherever in the day it is released.
            if isDropTarget, let drag = macDrag {
                macDropSlot(height: drag.origin.height, highlighted: true)
                    .background {
                        GeometryReader { geometry in
                            Color.clear.preference(
                                key: MacPlannerDropSlotFrame.self,
                                value: geometry.frame(in: .named(Self.macWeekCoordinates))
                            )
                        }
                    }
                    .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .top)))
            }
        }
        .padding(macCompactColumns ? 5 : 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .contentShape(Rectangle())
        .onTapGesture {
            selectedMealID = nil
            selectedDay = day
            weekFocused = true
        }
        .background {
            GeometryReader { geometry in
                Color.clear.preference(
                    key: MacPlannerDayFrames.self,
                    value: [day: geometry.frame(in: .named(Self.macWeekCoordinates))]
                )
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(meals.isEmpty ? "planning.emptySlot.\(day.description)" : "planning.day.\(day.description)")
    }

    private func macDropSlot(height: CGFloat, highlighted: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: Self.macCardRadius, style: .continuous)
        return shape
            .fill(highlighted ? RomanescoTheme.wash : Color.clear)
            .overlay {
                shape.strokeBorder(
                    highlighted ? RomanescoTheme.accent : RomanescoTheme.divider,
                    style: StrokeStyle(lineWidth: 1.5, dash: [6, 4])
                )
            }
            .frame(height: height)
            .accessibilityHidden(true)
    }

    /// The card's look alone, shared by the resting card and the lifted copy that follows the pointer.
    private func macCardFace(_ meal: MealEntry) -> some View {
        let card = RoundedRectangle(cornerRadius: Self.macCardRadius, style: .continuous)
        return VStack(alignment: .leading, spacing: 0) {
            // The photo keeps its 4:3 shape at every column width.
            Color.clear
                .aspectRatio(4 / 3, contentMode: .fit)
                .overlay { macMealPhoto(meal) }
                .clipped()
            Text(meal.recipeTitleSnapshot)
                .font(macCompactColumns ? .callout.weight(.medium) : .body.weight(.medium))
                .foregroundStyle(RomanescoTheme.primaryInk)
                .lineLimit(3)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, macCompactColumns ? 5 : 7)
                .padding(.vertical, macCompactColumns ? 5 : 6)
        }
        .background(RomanescoTheme.canvas)
        .clipShape(card)
        .overlay { card.strokeBorder(RomanescoTheme.divider) }
    }

    private func macCalendarCard(_ meal: MealEntry) -> some View {
        let card = RoundedRectangle(cornerRadius: Self.macCardRadius, style: .continuous)
        let isSelected = selectedMealID == meal.id
        let isLifted = macDrag?.meal.id == meal.id
        let hovered = hoveredMealID == meal.id && macDrag == nil && !isSelected
        let canOpen = recipeID(for: meal) != nil
        return macCardFace(meal)
            .overlay {
                if isSelected {
                    card.strokeBorder(RomanescoTheme.primaryInk, lineWidth: 2)
                } else if hovered {
                    card.strokeBorder(RomanescoTheme.secondaryInk.opacity(0.6))
                }
            }
            // One layer, so the card dims, lifts and highlights as a single object.
            .compositingGroup()
            .opacity(isLifted ? 0 : 1)
            .overlay {
                // The lifted card leaves its own outline behind; while the pointer is over no
                // other day, that outline is the drop zone and releasing puts the meal back.
                if isLifted { macDropSlot(height: macDrag?.origin.height ?? 0, highlighted: macDrag?.destination == nil) }
            }
            .contentShape(card)
            .background {
                GeometryReader { geometry in
                    Color.clear.preference(
                        key: MacPlannerCardFrames.self,
                        value: [meal.id: geometry.frame(in: .named(Self.macWeekCoordinates))]
                    )
                }
            }
            .onHover { inside in
                if inside { hoveredMealID = meal.id } else if hoveredMealID == meal.id { hoveredMealID = nil }
            }
            .gesture(macMealDrag(meal))
            .onTapGesture(count: 2) { openIfPossible(meal) }
            .simultaneousGesture(TapGesture().onEnded { select(meal) })
            .contextMenu { macMealMenu(meal) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: meal.recipeTitleSnapshot))
            .accessibilityValue(PlanningCalendar.fullDayFormatter.string(from: meal.date.date(in: .current)))
            .accessibilityHint(canOpen ? String(localized: "Rezept öffnen") : "")
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
            .accessibilityIdentifier("planning.meal.\(meal.id.uuidString)")
            .accessibilityAction { openIfPossible(meal) }
            .accessibilityAction(named: Text("Auf vorherigen Tag verschieben")) {
                move(meal, to: PlanningCalendar.adding(days: -1, to: meal.date))
            }
            .accessibilityAction(named: Text("Auf nächsten Tag verschieben")) {
                move(meal, to: PlanningCalendar.adding(days: 1, to: meal.date))
            }
    }

    /// The copy of the dragged card that follows the pointer, raised above the week.
    @ViewBuilder private var macLiftedCard: some View {
        if let drag = macDrag {
            macCardFace(drag.meal)
                .frame(width: drag.origin.width, height: drag.origin.height)
                .scaleEffect(drag.isLifted ? 1.04 : 1)
                .shadow(color: RomanescoTheme.photoShade.opacity(drag.isLifted ? 0.22 : 0), radius: 12, y: 6)
                .offset(x: drag.origin.minX + drag.translation.width,
                        y: drag.origin.minY + drag.translation.height)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    /// Snapshot mode only: shows selection or a drag in progress, which need a pointer otherwise.
    private func applySnapshotPose() async {
        guard let pose = MacSnapshotDriver.shared.plannerPose, macDrag == nil,
              let meal = days.lazy.flatMap({ orderedMeals(on: $0) }).first,
              let origin = macCardFrames[meal.id], MacSnapshotDriver.shared.beginPose() else { return }
        if pose != "paste" { select(meal) }
        if pose == "paste" {
            // Real clicks, the way a person works: sidebar row, a card, Copy, an empty day, Paste.
            let driver = MacSnapshotDriver.shared
            selectedMealID = nil
            await driver.click(atTopLeft: CGPoint(x: 120, y: 120))
            driver.note("after sidebar click: responder=\(driver.firstResponderName) focused=\(weekFocused)")
            // Keyboard focus stays in the sidebar; only the selection changes, as after a click
            // that SwiftUI did not turn into focus.
            selectedMealID = meal.id
            selectedDay = meal.date
            try? await Task.sleep(for: .milliseconds(200))
            NSPasteboard.general.clearContents()
            let copied = driver.pressCommand("c")
            let board = NSPasteboard.general.string(forType: .string) ?? "nil"
            selectedMealID = nil
            selectedDay = days[4]
            try? await Task.sleep(for: .milliseconds(200))
            driver.note("focused=\(weekFocused) responder=\(driver.firstResponderName) pasteboard=\(board)")
            let pasted = driver.pressCommand("v")
            try? await Task.sleep(for: .milliseconds(600))
            let wednesday = orderedMeals(on: days[4]).map(\.recipeTitleSnapshot)
            driver.note("⌘C=\(copied) ⌘V=\(pasted) wednesday=\(wednesday)")
            return
        }
        guard pose == "drag", let index = days.firstIndex(of: meal.date), index + 2 < days.count,
              let column = macDayFrames[days[index + 2]] else { return }
        macDrag = MacMealDrag(
            meal: meal, origin: origin,
            translation: CGSize(width: column.midX - origin.midX + 18, height: 70),
            destination: days[index + 2], isLifted: true
        )
    }

    private func recipeID(for meal: MealEntry) -> EntityID? {
        meal.recipeID.flatMap { id in model.recipes.contains { $0.id == id } ? id : nil }
    }

    private func select(_ meal: MealEntry) {
        selectedMealID = meal.id
        selectedDay = meal.date
        weekFocused = true
    }

    private func openIfPossible(_ meal: MealEntry) {
        select(meal)
        if let recipeID = recipeID(for: meal) { open(meal, recipeID: recipeID) }
    }

    private func deleteSelected(_ meal: MealEntry) {
        selectedMealID = nil
        Task { await model.delete(meal) }
    }

    /// Copies the selected meal: the recipe title goes on the system pasteboard for other apps,
    /// and the meal itself is kept so pasting it here keeps its servings scale.
    private func copySelectedMeal() -> Bool {
        guard let meal = selectedMeal else { return false }
        MacMealClipboard.meal = meal
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(meal.recipeTitleSnapshot, forType: .string)
        return true
    }

    /// Pastes onto the selected meal's day or the selected day, otherwise today (or the week's
    /// first day). Pasted text that is exactly a recipe's title plans that recipe.
    private func pasteMeal() {
        let target = selectedMeal?.date
            ?? selectedDay.flatMap { days.contains($0) ? $0 : nil }
            ?? (days.contains(today) ? today : weekStart)
        let text = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines)
        var recipe: Recipe?
        var multiplier: Decimal = 1
        var slot = MealSlot.dinner
        if let copied = MacMealClipboard.meal, copied.recipeTitleSnapshot == text,
           let copiedRecipe = copied.recipeID.flatMap({ id in model.recipes.first { $0.id == id } }) {
            recipe = copiedRecipe
            multiplier = copied.multiplier
            slot = copied.slot
        } else if let text, !text.isEmpty {
            recipe = model.recipes.first {
                $0.name.compare(text, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
            }
        }
        guard let recipe else { NSSound.beep(); return }
        selectedDay = target
        Task {
            if await model.addToMealPlan(recipe: recipe, on: target, slot: slot, multiplier: multiplier) { refresh() }
        }
    }

    @ViewBuilder private func macMealPhoto(_ meal: MealEntry) -> some View {
        if let recipe = meal.recipeID.flatMap({ id in model.recipes.first { $0.id == id } }) {
            RecipeImage(recipe: recipe, photoLoadingMode: .thumbnail(maxPixelSize: 400))
        } else {
            ZStack {
                RomanescoTheme.wash
                Image(systemName: "fork.knife").foregroundStyle(RomanescoTheme.secondaryInk)
            }
        }
    }

    @ViewBuilder private func macMealMenu(_ meal: MealEntry) -> some View {
        let siblings = orderedMeals(on: meal.date)
        let index = siblings.firstIndex(where: { $0.id == meal.id }) ?? 0
        if index > 0 {
            Button("Nach oben", systemImage: "arrow.up") { move(meal, by: -1) }
        }
        if index + 1 < siblings.count {
            Button("Nach unten", systemImage: "arrow.down") { move(meal, by: 1) }
        }
        Button("Auf vorherigen Tag verschieben", systemImage: "arrow.left") {
            move(meal, to: PlanningCalendar.adding(days: -1, to: meal.date))
        }
        Button("Auf nächsten Tag verschieben", systemImage: "arrow.right") {
            move(meal, to: PlanningCalendar.adding(days: 1, to: meal.date))
        }
        Divider()
        Button("Löschen", systemImage: "trash", role: .destructive) {
            Task { await model.delete(meal) }
        }
    }

    private func macMealDrag(_ meal: MealEntry) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named(Self.macWeekCoordinates))
            .onChanged { value in
                if macDrag?.meal.id != meal.id {
                    guard let origin = macCardFrames[meal.id] else { return }
                    select(meal)
                    hoveredMealID = nil
                    macDrag = MacMealDrag(meal: meal, origin: origin)
                    withAnimation(.spring(duration: 0.2, bounce: 0.3)) { macDrag?.isLifted = true }
                }
                macDrag?.translation = value.translation
                let destination = macDropDestination(at: value.location, for: meal)
                if destination != macDrag?.destination {
                    withAnimation(.snappy(duration: 0.18)) { macDrag?.destination = destination }
                }
            }
            .onEnded { _ in
                guard let drag = macDrag else { return }
                // The lifted card settles into its slot (or back home), then the move is committed.
                let target = drag.destination == nil ? drag.origin : (macDropSlotFrame ?? drag.origin)
                withAnimation(.spring(duration: 0.22, bounce: 0.15)) {
                    macDrag?.translation = CGSize(width: target.minX - drag.origin.minX, height: target.minY - drag.origin.minY)
                    macDrag?.isLifted = false
                }
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(200))
                    if let destination = drag.destination { macDrop(drag.meal, on: destination) }
                    macDrag = nil
                }
            }
    }

    private func macDrop(_ meal: MealEntry, on day: LocalDate) {
        var moved = meal
        moved.date = day
        pendingMove = moved
        selectedDay = day
        Task {
            if !(await model.appendMeal(moved, expectedRevision: meal.revisionID)) { refresh() }
            pendingMove = nil
        }
    }

    private func macDropDestination(at location: CGPoint, for meal: MealEntry) -> LocalDate? {
        guard CGRect(origin: .zero, size: macViewportSize).contains(location) else { return nil }
        // Columns span the whole week's height, so only the horizontal position decides the day.
        return days.first { day in
            guard day != meal.date, let frame = macDayFrames[day] else { return false }
            return location.x >= frame.minX && location.x < frame.maxX
        }
    }
#else
    private func weekList(daySpacing: CGFloat) -> some View {
        List {
            // Week paging is chrome, not content: it sits on the canvas so it never reads as a meal.
            Section { weekNavigator }
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))
            ForEach(days, id: \.self) { day in
                Group {
                    dayHeader(day, spacing: daySpacing)
                        .background(rowMarker(.header(day)))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                    let meals = orderedMeals(on: day)
                    ForEach(meals) { meal in
                        if drag.meal?.id == meal.id {
                            emptySlot(
                                on: day, row: .origin(day), target: .origin,
                                topGap: meals.first?.id == meal.id ? 0 : Self.mealCardGap
                            )
                        } else {
                            mealRow(meal)
                        }
                    }
                    if meals.isEmpty {
                        emptySlot(on: day, row: .empty(day), target: .empty(day))
                    } else if drag.hoveredDay == day, let lifted = drag.meal, meals.last?.id != lifted.id {
                        emptySlot(on: day, row: .append(day), target: .append(day), topGap: Self.mealCardGap)
                    }
                }
            }
        }
        .romanescoScrollableBackground()
        .romanescoPrimaryListPresentation()
        .environment(\.defaultMinListRowHeight, 0)
        // Each drop zone draws its own corners, including the last row of the week.
        .listStyle(.plain)
        .contentMargins(.horizontal, 16, for: .scrollContent)
        .listSectionSpacing(0)
        .onDisappear { drag.cancel() }
        .onChange(of: weekStart) { drag.cancel() }
        .onChange(of: scenePhase) {
            if scenePhase != .active { drag.cancel() }
        }
    }
#endif

    private var configuredWeekStart: MealPlanningWeekStart {
        MealPlanningWeekStart(rawValue: weekStartRawValue) ?? .defaultValue
    }

    @ViewBuilder private func mealRow(_ meal: MealEntry) -> some View {
        let siblings = orderedMeals(on: meal.date)
        let index = siblings.firstIndex(where: { $0.id == meal.id }) ?? 0
        let recipeID = meal.recipeID.flatMap { id in model.recipes.contains { $0.id == id } ? id : nil }
        Group {
#if os(macOS)
            if let recipeID {
                Button { open(meal, recipeID: recipeID) } label: {
                    mealRowLabel(meal, showsDisclosure: true)
                }
                .buttonStyle(.plain)
            } else {
                mealRowLabel(meal, showsDisclosure: false)
                    .accessibilityElement(children: .ignore)
            }
#else
            mealRowLabel(meal, showsDisclosure: recipeID != nil)
                .onTapGesture {
                    if let recipeID { open(meal, recipeID: recipeID) }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityAddTraits(recipeID == nil ? [] : .isButton)
#endif
        }
        .accessibilityHint(recipeID == nil ? "" : String(localized: "Rezept öffnen"))
        // The planned scale only pre-sets the recipe's cooking scale when it is opened; the
        // plan itself never shows it, visually or to VoiceOver.
        .accessibilityLabel(Text(verbatim: meal.recipeTitleSnapshot))
        .accessibilityValue(PlanningCalendar.fullDayFormatter.string(from: meal.date.date(in: .current)))
        .accessibilityIdentifier("planning.meal.\(meal.id.uuidString)")
        .accessibilityAction(named: Text("Auf vorherigen Tag verschieben")) {
            move(meal, to: PlanningCalendar.adding(days: -1, to: meal.date))
        }
        .accessibilityAction(named: Text("Auf nächsten Tag verschieben")) {
            move(meal, to: PlanningCalendar.adding(days: 1, to: meal.date))
        }
#if os(iOS)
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
#else
        .background {
            if hoveredMealID == meal.id, macDrag == nil {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(RomanescoTheme.secondaryInk.opacity(0.08))
                    .padding(.horizontal, -8)
                    .allowsHitTesting(false)
            }
        }
        .onHover { inside in
            if inside { hoveredMealID = meal.id } else if hoveredMealID == meal.id { hoveredMealID = nil }
        }
        .opacity(macDrag?.mealID == meal.id ? 0.55 : 1)
        .simultaneousGesture(macMealDrag(meal))
        .contextMenu { macMealMenu(meal) }
#endif
#if os(iOS)
        // One card per meal, so a lifted meal is always a whole card and leaves a card-shaped gap.
        // The gap sits in the row inset, outside the content the drag snapshot is cut from.
        .listRowInsets(EdgeInsets(top: index == 0 ? 0 : Self.mealCardGap, leading: 16, bottom: 0, trailing: 16))
        .listRowBackground(
            plannerSurface(RoundedRectangle(cornerRadius: Self.mealCardRadius, style: .continuous))
                .padding(.top, index == 0 ? 0 : Self.mealCardGap)
        )
#else
        .overlay(alignment: .top) {
            if index > 0 {
                Rectangle()
                    .fill(RomanescoTheme.divider)
                    .frame(height: 0.5)
                    .allowsHitTesting(false)
            }
        }
#endif
#if os(iOS)
        .listRowSeparator(.hidden)
        .background(rowMarker(.meal(meal)))
#endif
    }

    private func mealRowLabel(_ meal: MealEntry, showsDisclosure: Bool) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(meal.recipeTitleSnapshot)
#if os(macOS)
                    // The Mac's body style is 13 pt; the plan is primary content, not a sidebar.
                    .font(.title3)
#else
                    .font(.body)
#endif
                    .foregroundStyle(RomanescoTheme.primaryInk)
                if !meal.notes.isEmpty {
                    Text(meal.notes)
                        .lineLimit(1)
#if os(macOS)
                        .font(.body)
#else
                        .font(.caption)
#endif
                        .foregroundStyle(RomanescoTheme.secondaryInk)
                }
            }
#if os(macOS)
            Spacer(minLength: 0)
            // The whole row drags; the grip appears at the trailing edge on hover to say so.
            Image(systemName: "line.3.horizontal")
                .font(.body)
                .foregroundStyle(RomanescoTheme.secondaryInk)
                .opacity(hoveredMealID == meal.id && macDrag == nil ? 1 : 0)
                .accessibilityHidden(true)
#else
            Spacer()
#endif
#if os(iOS)
            if showsDisclosure {
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
#endif
        }
#if os(macOS)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 8)
        .frame(minHeight: 38)
#else
        .padding(.vertical, 5)
        .frame(minHeight: 44)
#endif
        .contentShape(Rectangle())
    }

#if os(iOS)
    static let mealCardRadius = WeeklyMealDrag.cardCornerRadius
    static let mealCardGap: CGFloat = 4

    private func plannerSurface<S: InsettableShape>(_ shape: S) -> some View {
        shape.fill(RomanescoTheme.surface)
            .overlay {
                if contrast == .increased {
                    shape.strokeBorder(RomanescoTheme.secondaryInk, lineWidth: 1)
                } else {
                    shape.strokeBorder(RomanescoTheme.divider, lineWidth: 1)
                }
            }
    }

    private var slotBorder: Color {
        contrast == .increased ? RomanescoTheme.secondaryInk : RomanescoTheme.divider
    }

    private func rowMarker(_ row: PlannerRowMarker.Row) -> some View {
        PlannerRowMarker(row: row, drag: drag, drop: dropMeal)
            .accessibilityHidden(true)
    }

    private func emptySlot(
        on day: LocalDate,
        row: PlannerRowMarker.Row,
        target: WeeklyMealDrag.Target,
        topGap: CGFloat = 0
    ) -> some View {
        let active = drag.hover == target
        let revealed = active || (target != .origin && drag.hoveredDay == day)
        let identifier = revealed ? (target == .origin ? "origin" : "dropZone") : "emptySlot"
        return ZStack(alignment: .leading) {
            Text(verbatim: "M").font(.body).padding(.vertical, 5).hidden()
            // The slot a lifted meal leaves stays blank: "Keine Mahlzeit" there would read as deleted.
            Text("Keine Mahlzeit")
                .font(.subheadline)
                .foregroundStyle(RomanescoTheme.secondaryInk)
                .opacity(revealed || target == .origin ? 0 : 1)
        }
        .frame(maxWidth: .infinity, minHeight: target == .origin ? max(44, drag.sourceRowHeight) : 44, alignment: .leading)
        .padding(.horizontal, 16)
        .background {
            RoundedRectangle(cornerRadius: Self.mealCardRadius, style: .continuous)
                .strokeBorder(slotBorder, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                .opacity(revealed ? 0 : 1)
        }
        .overlay {
            if revealed { PlannerDropIndicator() }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(revealed ? Text("Mahlzeit hier ablegen") : Text("Keine Mahlzeit"))
        .accessibilityAddTraits(active ? .isSelected : [])
        .accessibilityIdentifier("planning.\(identifier).\(day.description)")
        .background(rowMarker(row))
        .listRowInsets(EdgeInsets(top: topGap, leading: 0, bottom: 0, trailing: 0))
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
    }

    private func dropMeal(_ meal: MealEntry, on day: LocalDate) {
        let siblings = orderedMeals(on: day)
        if day == meal.date, siblings.last?.id == meal.id { return }
        var moved = meal
        moved.date = day
        pendingMove = moved
        drag.enabled = false
        Task {
            if !(await model.appendMeal(moved, expectedRevision: meal.revisionID)) {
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
#else
            let date = day.date(in: .current)
            VStack(alignment: .leading, spacing: 2) {
                Text(date, format: .dateTime.weekday(.wide))
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(day == today ? RomanescoTheme.accent : RomanescoTheme.primaryInk)
                HStack(spacing: 5) {
                    Text(date, format: .dateTime.month(.abbreviated).day())
                        .font(.body)
                        .foregroundStyle(RomanescoTheme.secondaryInk)
                    if day == today {
                        Circle()
                            .fill(RomanescoTheme.accent)
                            .frame(width: 5, height: 5)
                            .accessibilityHidden(true)
                    }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
#endif
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(PlanningCalendar.fullDayFormatter.string(from: day.date(in: .current)))
        .accessibilityIdentifier("planning.dayHeader.\(day.description)")
        // Today is otherwise shown only by colour and a small dot; headings let the
        // VoiceOver rotor jump from day to day.
        .accessibilityAddTraits(.isHeader)
        .accessibilityValue(day == today ? Text("Heute") : Text(verbatim: ""))
#if os(iOS)
        // The day name and date line up with the card edges, not with the text inside the cards.
        .listRowInsets(EdgeInsets(top: 2, leading: 0, bottom: 0, trailing: 0))
#endif
    }

    private func orderedMeals(on date: LocalDate) -> [MealEntry] {
        var meals = model.meals.filter { $0.date == date }.sorted(by: MealEntry.precedesInDay)
        if let pendingMove {
            meals.removeAll { $0.id == pendingMove.id }
            if pendingMove.date == date { meals.append(pendingMove) }
        }
        return meals
    }

    private func move(_ meal: MealEntry, by offset: Int) {
        var ordered = orderedMeals(on: meal.date)
        guard let source = ordered.firstIndex(where: { $0.id == meal.id }) else { return }
        let destination = source + offset
        guard ordered.indices.contains(destination) else { return }
        ordered.swapAt(source, destination)
        Task {
            await model.reorderMeals(ordered)
            refresh()
        }
    }

    private func move(_ meal: MealEntry, to date: LocalDate) {
        guard meal.date != date else { return }
        var updated = meal
        updated.date = date
        Task {
            if await model.appendMeal(updated, expectedRevision: meal.revisionID) { refresh() }
        }
    }

    /// A planned meal opens at its planned scale, so cooking from the plan does not
    /// silently fall back to the recipe's base quantities.
    private func open(_ meal: MealEntry, recipeID: EntityID) {
        model.setPlannedCookingScale(meal.multiplier, for: recipeID)
        openRecipe(recipeID)
    }

    private func moveWeek(_ delta: Int) {
        weekStart = PlanningCalendar.adding(days: delta * 7, to: weekStart)
#if os(macOS)
        // The chosen weekday travels with the week, so "copy Monday, →, paste" lands on next Monday.
        let anchor = selectedMeal?.date ?? selectedDay
        selectedMealID = nil
        selectedDay = anchor.map { PlanningCalendar.adding(days: delta * 7, to: $0) }
#endif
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

#if os(macOS)
private struct MacMealDrag {
    let meal: MealEntry
    let origin: CGRect
    var translation: CGSize = .zero
    var destination: LocalDate?
    var isLifted = false
    var mealID: EntityID { meal.id }
}

/// Routes the Edit menu's Cut, Copy, Paste and Delete to the meal planner while its window
/// is in front and nothing is being typed; otherwise they go down the responder chain as usual,
/// so text fields, selectable recipe text and other windows keep standard editing.
@MainActor
final class MacPlannerEdit {
    static let shared = MacPlannerEdit()

    struct Handlers {
        /// Each returns false when there is nothing to act on, so the menu beeps.
        var cut: () -> Bool
        var copy: () -> Bool
        var paste: () -> Bool
        var delete: () -> Bool
    }

    var handlers: Handlers?
    var owner: UUID?
    weak var window: NSWindow?

    func perform(_ action: Selector, _ pick: (Handlers) -> () -> Bool) {
        if let handlers, let key = NSApp.keyWindow, key === window, key.attachedSheet == nil,
           !(key.firstResponder is NSText) {
            if !pick(handlers)() { NSSound.beep() }
        } else {
            NSApp.sendAction(action, to: nil, from: nil)
        }
    }
}

/// Replaces the standard pasteboard items so the planner can take part without holding focus.
struct MacEditCommands: Commands {
    var body: some Commands {
        CommandGroup(replacing: .pasteboard) {
            Button("Ausschneiden") { MacPlannerEdit.shared.perform(#selector(NSText.cut(_:)), \.cut) }
                .keyboardShortcut("x")
            Button("Kopieren") { MacPlannerEdit.shared.perform(#selector(NSText.copy(_:)), \.copy) }
                .keyboardShortcut("c")
            Button("Einsetzen") { MacPlannerEdit.shared.perform(#selector(NSText.paste(_:)), \.paste) }
                .keyboardShortcut("v")
            Button("Löschen") { MacPlannerEdit.shared.perform(#selector(NSText.delete(_:)), \.delete) }
            Button("Alles auswählen") { NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil) }
                .keyboardShortcut("a")
        }
    }
}

/// Reports the window a view is in.
private struct MacWindowReader: NSViewRepresentable {
    let found: (NSWindow?) -> Void
    func makeNSView(context: Context) -> NSView { WindowView(found: found) }
    func updateNSView(_ view: NSView, context: Context) {}

    private final class WindowView: NSView {
        let found: (NSWindow?) -> Void
        init(found: @escaping (NSWindow?) -> Void) { self.found = found; super.init(frame: .zero) }
        required init?(coder: NSCoder) { nil }
        override func viewDidMoveToWindow() { found(window) }
    }
}

/// The meal last copied in the planner, so pasting keeps its slot and servings scale.
@MainActor
private enum MacMealClipboard {
    static var meal: MealEntry?
}

private struct MacPlannerCardFrames: PreferenceKey {
    static let defaultValue: [EntityID: CGRect] = [:]

    static func reduce(value: inout [EntityID: CGRect], nextValue: () -> [EntityID: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, frame in frame })
    }
}

private struct MacPlannerDropSlotFrame: PreferenceKey {
    static let defaultValue: CGRect? = nil

    static func reduce(value: inout CGRect?, nextValue: () -> CGRect?) {
        value = nextValue() ?? value
    }
}

private struct MacPlannerDayFrames: PreferenceKey {
    static let defaultValue: [LocalDate: CGRect] = [:]

    static func reduce(value: inout [LocalDate: CGRect], nextValue: () -> [LocalDate: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, frame in frame })
    }
}
#endif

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
        .foregroundStyle(RomanescoTheme.accent)
        .background {
            let shape = RoundedRectangle(cornerRadius: WeeklyMealDrag.cardCornerRadius, style: .continuous)
            shape.fill(RomanescoTheme.wash)
                .overlay { shape.strokeBorder(RomanescoTheme.accent, style: StrokeStyle(lineWidth: 1.5, dash: [5, 3])) }
        }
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
                .contentShape(Rectangle())
        }
        // The calendar lives in a Form row; each control needs its own style or one tap fires them all.
        .buttonStyle(.borderless)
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
