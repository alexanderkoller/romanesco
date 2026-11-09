import SwiftUI
import PhotosUI
import UIKit
import SaffronKit

/// Loads a content-addressed photo without blocking SwiftUI's main thread.
struct LocalPhotoView: View {
    @EnvironmentObject private var model: AppModel
    let reference: PhotoReference
    var contentMode: ContentMode = .fill
    @State private var image: UIImage?
    @State private var finishedLoading = false

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().aspectRatio(contentMode: contentMode)
            } else if !finishedLoading {
                ZStack {
                    Color(.secondarySystemFill)
                    ProgressView().accessibilityLabel("Foto wird geladen")
                }
            } else {
                ZStack {
                    Color(.secondarySystemFill)
                    Image(systemName: "photo.badge.exclamationmark").foregroundStyle(.secondary)
                }
            }
        }
        .task(id: reference.assetHash) {
            defer { finishedLoading = true }
            guard let data = try? await model.photoStore.data(for: reference.assetHash) else { return }
            image = UIImage(data: data)
        }
        .accessibilityLabel(reference.caption.isEmpty ? "Rezeptfoto" : reference.caption)
    }
}

/// A zoomable photo surface that leaves horizontal paging available at 1× and
/// enables panning only after the user has zoomed in.
private struct ZoomableLocalPhoto: View {
    let reference: PhotoReference
    @State private var scale: CGFloat = 1
    @State private var committedScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var committedOffset: CGSize = .zero

    var body: some View {
        LocalPhotoView(reference: reference, contentMode: .fit)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .scaleEffect(scale)
            .offset(offset)
            .contentShape(Rectangle())
            .simultaneousGesture(magnificationGesture)
            .simultaneousGesture(panGesture)
            .onTapGesture(count: 2) { toggleZoom() }
            .accessibilityAction(named: "Vergrößern") { setZoom(min(4, scale + 1)) }
            .accessibilityAction(named: "Verkleinern") { setZoom(max(1, scale - 1)) }
            .accessibilityHint("Doppeltippen oder mit zwei Fingern zoomen")
    }

    private var magnificationGesture: some Gesture {
        MagnifyGesture()
            .onChanged { value in scale = min(4, max(1, committedScale * value.magnification)) }
            .onEnded { _ in
                committedScale = scale
                if scale == 1 { offset = .zero; committedOffset = .zero }
            }
    }

    private var panGesture: some Gesture {
        DragGesture(minimumDistance: 5)
            .onChanged { value in
                guard scale > 1 else { return }
                offset = CGSize(width: committedOffset.width + value.translation.width,
                                height: committedOffset.height + value.translation.height)
            }
            .onEnded { _ in
                guard scale > 1 else { offset = .zero; committedOffset = .zero; return }
                committedOffset = offset
            }
    }

    private func toggleZoom() { setZoom(scale > 1 ? 1 : 2) }

    private func setZoom(_ value: CGFloat) {
        scale = value
        committedScale = value
        if value == 1 { offset = .zero; committedOffset = .zero }
    }
}

struct RecipePhotoViewer: View {
    let photos: [PhotoReference]
    @Environment(\.dismiss) private var dismiss
    @State private var selectedID: String

    init(photos: [PhotoReference], selectedID: String? = nil) {
        self.photos = photos
        _selectedID = State(initialValue: selectedID ?? photos.first?.id ?? "")
    }

    var body: some View {
        NavigationStack {
            TabView(selection: $selectedID) {
                ForEach(photos) { reference in
                    ZStack(alignment: .bottom) {
                        Color.black.ignoresSafeArea()
                        ZoomableLocalPhoto(reference: reference)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .padding(.bottom, reference.caption.isEmpty ? 0 : 56)
                        if !reference.caption.isEmpty {
                            Text(reference.caption)
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding()
                                .background(.black.opacity(0.72))
                        }
                    }
                    .tag(reference.id)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: photos.count > 1 ? .automatic : .never))
            .background(Color.black)
            .navigationTitle(pageTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Schließen") { dismiss() }.accessibilityIdentifier("photos.viewer.close")
                }
            }
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbarBackground(.black, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
        }
    }

    private var pageTitle: String {
        guard let index = photos.firstIndex(where: { $0.id == selectedID }) else { return "Fotos" }
        return "Foto \(index + 1) von \(photos.count)"
    }
}

/// A reusable editor section for adding, choosing, captioning, and removing photos.
struct RecipePhotoEditor: View {
    @EnvironmentObject private var model: AppModel
    @Binding var recipe: Recipe
    @State private var selection: PhotosPickerItem?
    @State private var isImporting = false
    @State private var viewerPhotoID: String?

    var body: some View {
        Section("Fotos") {
            ForEach(Array(recipe.photos.enumerated()), id: \.element.id) { index, reference in
                HStack(spacing: 12) {
                    Button { viewerPhotoID = reference.id } label: {
                        LocalPhotoView(reference: reference)
                            .frame(width: 72, height: 72)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Foto \(index + 1) öffnen")
                    VStack(alignment: .leading) {
                        TextField("Bildunterschrift", text: captionBinding(at: index))
                        if reference.role == .primary { Label("Titelbild", systemImage: "star.fill").font(.caption).foregroundStyle(.secondary) }
                    }
                    Spacer()
                    Menu {
                        if reference.role != .primary { Button("Als Titelbild", systemImage: "star") { makePrimary(index) } }
                        if index > 0 { Button("Nach oben", systemImage: "arrow.up") { movePhoto(at: index, by: -1) } }
                        if index + 1 < recipe.photos.count { Button("Nach unten", systemImage: "arrow.down") { movePhoto(at: index, by: 1) } }
                        Button("Foto entfernen", systemImage: "trash", role: .destructive) { recipe.photos.remove(at: index) }
                    } label: {
                        Image(systemName: "ellipsis.circle").font(.title3)
                    }
                    .accessibilityLabel("Aktionen für Foto \(index + 1)")
                }
            }

            if isImporting {
                ProgressView("Foto wird hinzugefügt …")
            } else {
                PhotosPicker(selection: $selection, matching: .images) {
                    Label("Foto hinzufügen", systemImage: "photo.badge.plus")
                }
                .accessibilityHint("Öffnet die Fotomediathek")
            }
        }
        .onChange(of: selection) { _, item in
            guard let item else { return }
            Task { await importPhoto(item) }
        }
        .fullScreenCover(isPresented: viewerPresented) {
            if let viewerPhotoID { RecipePhotoViewer(photos: recipe.photos, selectedID: viewerPhotoID) }
        }
    }

    private var viewerPresented: Binding<Bool> {
        Binding(get: { viewerPhotoID != nil }, set: { if !$0 { viewerPhotoID = nil } })
    }

    private func captionBinding(at index: Int) -> Binding<String> {
        Binding(get: { recipe.photos.indices.contains(index) ? recipe.photos[index].caption : "" },
                set: { if recipe.photos.indices.contains(index) { recipe.photos[index].caption = $0 } })
    }

    private func makePrimary(_ index: Int) {
        guard recipe.photos.indices.contains(index) else { return }
        for position in recipe.photos.indices { recipe.photos[position].role = .additional }
        recipe.photos[index].role = .primary
        let selected = recipe.photos.remove(at: index)
        recipe.photos.insert(selected, at: 0)
    }

    private func movePhoto(at index: Int, by offset: Int) {
        let destination = index + offset
        guard recipe.photos.indices.contains(index), recipe.photos.indices.contains(destination) else { return }
        recipe.photos.swapAt(index, destination)
    }

    @MainActor private func importPhoto(_ item: PhotosPickerItem) async {
        isImporting = true
        defer { isImporting = false; selection = nil }
        do {
            guard let source = try await item.loadTransferable(type: Data.self),
                  let image = UIImage(data: source),
                  let jpeg = image.jpegData(compressionQuality: 0.88),
                  let hash = await model.savePhotoJPEG(jpeg) else { return }
            let role: PhotoReference.Role = recipe.photos.isEmpty ? .primary : .additional
            if !recipe.photos.contains(where: { $0.assetHash == hash }) {
                recipe.photos.append(PhotoReference(assetHash: hash, role: role))
            }
        } catch {
            model.report(error)
        }
    }
}

/// Distraction-free, swipeable recipe instructions with an explicit progress indicator.
struct CookingModeView: View {
    let recipe: Recipe
    @Binding var multiplier: Double
    @Binding var convertToDefault: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var stepIndex = 0
    @State private var section = 0
    @State private var checkedIngredients: Set<Int> = []
    @State private var keepAwakeLifecycle = CookingKeepAwakeLifecycle()
    @AppStorage("cooking.keepAwake") private var keepAwake = true
    @AppStorage("measurements.defaultSystem") private var measurementSystem = MeasurementSystem.metric
    @EnvironmentObject private var model: AppModel

    private var steps: [String] {
        let normalized = recipe.directions.replacingOccurrences(of: "\r\n", with: "\n")
        let paragraphs = normalized.components(separatedBy: "\n\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        if paragraphs.count > 1 { return paragraphs }
        let lines = normalized.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        return lines.isEmpty ? ["Für dieses Rezept sind noch keine Zubereitungsschritte eingetragen."] : lines
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Kochansicht", selection: $section) {
                    Text("Zutaten").tag(0)
                    Text("Zubereitung").tag(1)
                }
                .pickerStyle(.segmented)
                .padding()

                HStack(spacing: 8) {
                    Text(cookingSummary).font(.subheadline.weight(.medium)).lineLimit(2)
                    Spacer()
                    Menu("Ändern") {
                        Picker("Menge", selection: $multiplier) {
                            Text("½×").tag(0.5); Text("1×").tag(1.0); Text("1½×").tag(1.5)
                            Text("2×").tag(2.0); Text("3×").tag(3.0)
                        }
                    }
                    if section == 0 {
                        MeasurementSystemToggleButton(isConverted: $convertToDefault, system: measurementSystem)
                            .accessibilityIdentifier("cooking.convertMeasurements")
                    }
                }
                .padding(.horizontal)
                .padding(.bottom, 8)

                if section == 0 {
                    List(recipe.ingredientLines) { ingredient in
                        if ingredient.isHeading {
                            Text(ingredient.rawText).font(.headline)
                        } else {
                            let displayed = displayedIngredient(ingredient)
                            HStack(spacing: 10) {
                                Button {
                                    if checkedIngredients.contains(ingredient.index) { checkedIngredients.remove(ingredient.index) }
                                    else { checkedIngredients.insert(ingredient.index) }
                                } label: {
                                    Label(displayed.text, systemImage: checkedIngredients.contains(ingredient.index) ? "checkmark.circle.fill" : "circle")
                                        .font(.title3)
                                        .foregroundStyle(.primary)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .buttonStyle(.plain)
                                .accessibilityValue(checkedIngredients.contains(ingredient.index) ? "Erledigt" : "Offen")
                                if let review = displayed.review {
                                    MeasurementReviewButton(review: review)
                                }
                            }
                        }
                    }
                    .saffronScrollableBackground()
                } else {
                    ProgressView(value: Double(stepIndex + 1), total: Double(steps.count))
                        .tint(SaffronTheme.accent)
                        .padding(.horizontal)
                        .accessibilityLabel("Fortschritt")
                        .accessibilityValue("Schritt \(stepIndex + 1) von \(steps.count)")
                    TabView(selection: $stepIndex) {
                        ForEach(steps.indices, id: \.self) { index in
                            ScrollView {
                                VStack(alignment: .leading, spacing: 24) {
                                    Text("Schritt \(index + 1) von \(steps.count)")
                                        .font(.headline).foregroundStyle(.secondary)
                                    Text(steps[index])
                                        .font(.system(.title2, design: .rounded, weight: .semibold))
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .textSelection(.enabled)
                                }
                                .padding(24)
                            }
                            .background(SaffronTheme.canvas)
                            .tag(index)
                            .accessibilityElement(children: .combine)
                        }
                    }
                    .tabViewStyle(.page(indexDisplayMode: .never))

                    HStack(spacing: 16) {
                        Button { stepIndex = max(0, stepIndex - 1) } label: {
                            Label("Zurück", systemImage: "chevron.left").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered).disabled(stepIndex == 0)
                        Button {
                            if stepIndex == steps.count - 1 { dismiss() }
                            else { stepIndex += 1 }
                        } label: {
                            Label(stepIndex == steps.count - 1 ? "Fertig" : "Weiter", systemImage: stepIndex == steps.count - 1 ? "checkmark" : "chevron.right")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(SaffronTheme.accent)
                    }
                    .controlSize(.large)
                    .padding()
                    .background(.ultraThinMaterial)
                }
            }
            .navigationTitle(recipe.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        Toggle("Bildschirm eingeschaltet lassen", isOn: $keepAwake)
                        Button("Fortschritt zurücksetzen", role: .destructive) {
                            stepIndex = 0; checkedIngredients = []; saveProgress()
                        }
                    } label: { Label("Kochoptionen", systemImage: "ellipsis.circle") }
                }
                ToolbarItem(placement: .topBarTrailing) { Button("Schließen") { dismiss() } }
            }
        }
        .onAppear {
            stepIndex = min(UserDefaults.standard.integer(forKey: progressKey), steps.count - 1)
            checkedIngredients = Set(UserDefaults.standard.array(forKey: ingredientKey) as? [Int] ?? [])
            var lifecycle = keepAwakeLifecycle
            lifecycle.appear(preferenceEnabled: keepAwake, sceneIsActive: scenePhase == .active)
            apply(lifecycle)
        }
        .onChange(of: stepIndex) { _, _ in saveProgress() }
        .onChange(of: checkedIngredients) { _, _ in saveProgress() }
        .onChange(of: keepAwake) { _, value in
            var lifecycle = keepAwakeLifecycle
            lifecycle.setPreference(value)
            apply(lifecycle)
        }
        .onChange(of: scenePhase) { _, value in
            var lifecycle = keepAwakeLifecycle
            lifecycle.setSceneActive(value == .active)
            apply(lifecycle)
        }
        .onDisappear {
            var lifecycle = keepAwakeLifecycle
            lifecycle.disappear()
            apply(lifecycle)
        }
    }

    private var progressKey: String { CookingProgressStorageKey.step(recipeID: recipe.id, revisionID: recipe.revisionID) }
    private var ingredientKey: String { CookingProgressStorageKey.ingredients(recipeID: recipe.id, revisionID: recipe.revisionID) }
    private func saveProgress() {
        UserDefaults.standard.set(stepIndex, forKey: progressKey)
        UserDefaults.standard.set(Array(checkedIngredients), forKey: ingredientKey)
    }
    private func apply(_ lifecycle: CookingKeepAwakeLifecycle) {
        keepAwakeLifecycle = lifecycle
        UIApplication.shared.isIdleTimerDisabled = lifecycle.idleTimerDisabled
    }

    private func displayedIngredient(_ ingredient: IngredientLine) -> IngredientMeasurementDisplay {
        IngredientMeasurementFormatter.display(
            ingredient.rawText,
            multiplier: Decimal(multiplier),
            system: convertToDefault ? measurementSystem : nil,
            decisions: model.measurementDecisions
        )
    }

    private var cookingSummary: String {
        let scale = ScaledRecipeText.multiplier(multiplier)
        let units = convertToDefault ? (measurementSystem == .metric ? "Metrisch" : "US") : "Originalmaße"
        guard !recipe.servingsText.isEmpty else { return "\(scale) · \(units)" }
        return "\(ScaledRecipeText.servings(recipe.servingsText, multiplier: multiplier)) · \(units)"
    }
}
