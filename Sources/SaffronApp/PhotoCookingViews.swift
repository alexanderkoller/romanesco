import SwiftUI
import PhotosUI
import UIKit
import SaffronKit

/// Loads a content-addressed photo without blocking SwiftUI's main thread.
struct LocalPhotoView: View {
    @EnvironmentObject private var model: AppModel
    let reference: PhotoReference
    @State private var image: UIImage?
    @State private var finishedLoading = false

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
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

/// A reusable editor section for adding, choosing, captioning, and removing photos.
struct RecipePhotoEditor: View {
    @EnvironmentObject private var model: AppModel
    @Binding var recipe: Recipe
    @State private var selection: PhotosPickerItem?
    @State private var isImporting = false

    var body: some View {
        Section("Fotos") {
            ForEach(Array(recipe.photos.enumerated()), id: \.element.id) { index, reference in
                HStack(spacing: 12) {
                    LocalPhotoView(reference: reference)
                        .frame(width: 72, height: 72)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                    VStack(alignment: .leading) {
                        TextField("Bildunterschrift", text: captionBinding(at: index))
                        if reference.role == .primary { Label("Titelbild", systemImage: "star.fill").font(.caption).foregroundStyle(.secondary) }
                    }
                    Spacer()
                    Menu {
                        if reference.role != .primary { Button("Als Titelbild", systemImage: "star") { makePrimary(index) } }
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
    @AppStorage("cooking.keepAwake") private var keepAwake = true
    @AppStorage("measurements.defaultSystem") private var measurementSystem = MeasurementSystem.metric
    @AppStorage(CupWeightDecisionStorage.key) private var cupWeightDecisions = "{}"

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
                        Toggle(conversionLabel, isOn: $convertToDefault)
                    }
                }
                .padding(.horizontal)
                .padding(.bottom, 8)
                .accessibilityElement(children: .combine)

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
                                    MeasurementReviewButton(review: review, serializedDecisions: $cupWeightDecisions)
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
            updateIdleTimer()
        }
        .onChange(of: stepIndex) { _, _ in saveProgress() }
        .onChange(of: checkedIngredients) { _, _ in saveProgress() }
        .onChange(of: keepAwake) { _, _ in updateIdleTimer() }
        .onChange(of: scenePhase) { _, _ in updateIdleTimer() }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }

    private var progressKey: String { "cooking.step.\(recipe.id).\(recipe.revisionID)" }
    private var ingredientKey: String { "cooking.ingredients.\(recipe.id).\(recipe.revisionID)" }
    private func saveProgress() {
        UserDefaults.standard.set(stepIndex, forKey: progressKey)
        UserDefaults.standard.set(Array(checkedIngredients), forKey: ingredientKey)
    }
    private func updateIdleTimer() {
        UIApplication.shared.isIdleTimerDisabled = keepAwake && scenePhase == .active
    }

    private func displayedIngredient(_ ingredient: IngredientLine) -> IngredientMeasurementDisplay {
        IngredientMeasurementFormatter.display(
            ingredient.rawText,
            multiplier: Decimal(multiplier),
            system: convertToDefault ? measurementSystem : nil,
            decisions: CupWeightDecisionStorage.decode(cupWeightDecisions)
        )
    }

    private var cookingSummary: String {
        let scale = ScaledRecipeText.multiplier(multiplier)
        let units = convertToDefault ? (measurementSystem == .metric ? "Metrisch" : "US") : "Originalmaße"
        guard !recipe.servingsText.isEmpty else { return "\(scale) · \(units)" }
        return "\(ScaledRecipeText.servings(recipe.servingsText, multiplier: multiplier)) · \(units)"
    }

    private var conversionLabel: String {
        measurementSystem == .metric ? "Metrische Maße" : "US-Maße"
    }
}
