import SwiftUI
import PhotosUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif
import ImageIO
import RomanescoKit

enum LocalPhotoLoadingMode: Hashable, Sendable {
    case thumbnail(maxPixelSize: Int)
    case fullResolution
}

private final class CachedPhotoImage: NSObject, @unchecked Sendable {
    let image: RomanescoPlatformImage

    init(_ image: RomanescoPlatformImage) {
        self.image = image
    }
}

private enum RecipePhotoIngestion {
    /// Retains enough detail for the 4x photo viewer without allowing modern
    /// camera originals to create an unbounded decoded working set.
    static let maximumPixelDimension = 4_096
    static let jpegCompressionQuality: CGFloat = 0.88

    static func jpegData(from item: PhotosPickerItem) async throws -> Data {
        try await Task.detached(priority: .userInitiated) {
            guard let source = try await item.loadTransferable(type: Data.self) else {
                throw DomainError.validation("The selected photo could not be read.")
            }
            return try autoreleasepool {
                guard let imageSource = CGImageSourceCreateWithData(source as CFData, [
                    kCGImageSourceShouldCache: false
                ] as CFDictionary) else {
                    throw DomainError.validation("The selected photo could not be decoded.")
                }
                let options: CFDictionary = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: maximumPixelDimension,
                    kCGImageSourceShouldCacheImmediately: true
                ] as CFDictionary
                guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(imageSource, 0, options) else {
                    throw DomainError.validation("The selected photo could not be decoded.")
                }
                let orientedImage = romanescoImage(cgImage: thumbnail)
                guard let jpeg = romanescoJPEGData(from: orientedImage, quality: jpegCompressionQuality) else {
                    throw DomainError.storage("The selected photo could not be converted to JPEG.")
                }
                return jpeg
            }
        }.value
    }
}

/// Keeps the row-sized working set bounded while ensuring JPEG decoding never
/// happens on SwiftUI's main actor. Full-resolution viewer images deliberately
/// bypass this cache so thumbnails cannot retain large source images.
private actor LocalPhotoImagePipeline {
    static let shared = LocalPhotoImagePipeline()

    private let thumbnails = NSCache<NSString, CachedPhotoImage>()

    init() {
        thumbnails.countLimit = 192
        thumbnails.totalCostLimit = 48 * 1_024 * 1_024
    }

    func image(
        assetHash: String,
        mode: LocalPhotoLoadingMode,
        store: any PhotoAssetStore
    ) async -> CachedPhotoImage? {
        let cacheKey: NSString?
        switch mode {
        case .thumbnail(let maxPixelSize):
            cacheKey = "\(assetHash):\(max(1, maxPixelSize))" as NSString
        case .fullResolution:
            cacheKey = nil
        }

        if let cacheKey, let cached = thumbnails.object(forKey: cacheKey) {
            return cached
        }
        guard let data = try? await store.data(for: assetHash) else { return nil }

        let decoded = await Task.detached(priority: .userInitiated) { Self.decode(data, mode: mode) }.value

        if let cacheKey, let decoded {
            cache(decoded, forKey: cacheKey)
        }
        return decoded
    }

    func legacyImage(
        originalJSON: Data,
        cacheIdentity: String,
        mode: LocalPhotoLoadingMode
    ) async -> CachedPhotoImage? {
        let cacheKey: NSString?
        switch mode {
        case .thumbnail(let maxPixelSize):
            cacheKey = "\(cacheIdentity):\(max(1, maxPixelSize))" as NSString
        case .fullResolution:
            cacheKey = nil
        }
        if let cacheKey, let cached = thumbnails.object(forKey: cacheKey) {
            return cached
        }

        let decoded: CachedPhotoImage? = await Task.detached(priority: .userInitiated) {
            guard let object = try? JSONSerialization.jsonObject(with: originalJSON) as? [String: Any],
                  let encoded = object["photo_data"] as? String,
                  let data = Data(base64Encoded: encoded) else { return nil }
            return Self.decode(data, mode: mode)
        }.value
        if let cacheKey, let decoded {
            cache(decoded, forKey: cacheKey)
        }
        return decoded
    }

    private func cache(_ value: CachedPhotoImage, forKey key: NSString) {
        let cost = romanescoImageCost(value.image)
        thumbnails.setObject(value, forKey: key, cost: cost)
    }

    private nonisolated static func decode(_ data: Data, mode: LocalPhotoLoadingMode) -> CachedPhotoImage? {
        switch mode {
        case .thumbnail(let maxPixelSize):
            return downsample(data, maxPixelSize: max(1, maxPixelSize))
        case .fullResolution:
            guard let image = romanescoImage(data: data) else { return nil }
            return CachedPhotoImage(romanescoPreparedImage(image))
        }
    }

    private nonisolated static func downsample(_ data: Data, maxPixelSize: Int) -> CachedPhotoImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [
            kCGImageSourceShouldCache: false
        ] as CFDictionary) else { return nil }
        let options: CFDictionary = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceShouldCacheImmediately: true
        ] as CFDictionary
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { return nil }
        return CachedPhotoImage(romanescoImage(cgImage: image))
    }
}

private struct LocalPhotoLoadRequest: Hashable {
    let assetHash: String
    let mode: LocalPhotoLoadingMode
}

struct LegacyRecipePhotoView: View {
    let originalJSON: Data
    let cacheIdentity: String
    var contentMode: ContentMode = .fill
    var loadingMode: LocalPhotoLoadingMode = .fullResolution
    @State private var image: RomanescoPlatformImage?
    @State private var finishedLoading = false
    @State private var activeRequestID: UUID?

    var body: some View {
        Group {
            if let image {
                Image(romanescoImage: image).resizable().aspectRatio(contentMode: contentMode)
            } else if !finishedLoading {
                ZStack {
                    RomanescoTheme.wash
                    ProgressView().accessibilityLabel("Foto wird geladen")
                }
            } else {
                ZStack {
                    RomanescoTheme.wash
                    Image(systemName: "photo").foregroundStyle(.secondary)
                }
            }
        }
        .task(id: LocalPhotoLoadRequest(assetHash: cacheIdentity, mode: loadingMode)) {
            let requestID = UUID()
            activeRequestID = requestID
            image = nil
            finishedLoading = false
            let loaded = await LocalPhotoImagePipeline.shared.legacyImage(
                originalJSON: originalJSON,
                cacheIdentity: cacheIdentity,
                mode: loadingMode
            )
            guard !Task.isCancelled, activeRequestID == requestID else { return }
            image = loaded?.image
            finishedLoading = true
        }
        .accessibilityLabel("Rezeptfoto")
    }
}

/// Loads a content-addressed photo without blocking SwiftUI's main thread.
struct LocalPhotoView: View {
    @EnvironmentObject private var model: AppModel
    let reference: PhotoReference
    var contentMode: ContentMode = .fill
    var loadingMode: LocalPhotoLoadingMode = .fullResolution
    @State private var image: RomanescoPlatformImage?
    @State private var finishedLoading = false
    @State private var activeRequestID: UUID?

    var body: some View {
        Group {
            if let image {
                Image(romanescoImage: image).resizable().aspectRatio(contentMode: contentMode)
            } else if !finishedLoading {
                ZStack {
                    RomanescoTheme.wash
                    ProgressView().accessibilityLabel("Foto wird geladen")
                }
            } else {
                ZStack {
                    RomanescoTheme.wash
                    Image(systemName: "photo.badge.exclamationmark").foregroundStyle(.secondary)
                }
            }
        }
        .task(id: LocalPhotoLoadRequest(assetHash: reference.assetHash, mode: loadingMode)) {
            let requestID = UUID()
            activeRequestID = requestID
            image = nil
            finishedLoading = false

            let loaded = await LocalPhotoImagePipeline.shared.image(
                assetHash: reference.assetHash,
                mode: loadingMode,
                store: model.photoStore
            )
            guard !Task.isCancelled, activeRequestID == requestID else { return }
            image = loaded?.image
            finishedLoading = true
        }
        .accessibilityLabel(reference.caption.isEmpty ? String(localized: "Rezeptfoto") : reference.caption)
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
        LocalPhotoView(reference: reference, contentMode: .fit, loadingMode: .fullResolution)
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
            .romanescoPhotoPagerStyle(showsIndex: photos.count > 1)
            .background(Color.black)
            .navigationTitle(pageTitle)
            .romanescoInlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("Schließen") { dismiss() }.accessibilityIdentifier("photos.viewer.close")
                }
            }
#if os(iOS)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbarBackground(.black, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
#endif
        }
    }

    private var pageTitle: String {
        guard let index = photos.firstIndex(where: { $0.id == selectedID }) else { return String(localized: "Fotos") }
        return RomanescoLocalization.format("photo.pageCount", table: "Generated", index + 1, photos.count)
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
                        LocalPhotoView(reference: reference, loadingMode: .thumbnail(maxPixelSize: 256))
                            .frame(width: 72, height: 72)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(RomanescoLocalization.format(
                        "photo.open",
                        table: "Generated",
                        index + 1
                    ))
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
                    .accessibilityLabel(RomanescoLocalization.format(
                        "photo.actions",
                        table: "Generated",
                        index + 1
                    ))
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
        .romanescoFullScreenCover(isPresented: viewerPresented) {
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
            let jpeg = try await RecipePhotoIngestion.jpegData(from: item)
            guard let hash = await model.savePhotoJPEG(jpeg) else { return }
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
    @AppStorage(MeasurementPreferenceDefaults.cupDisplayKey) private var cupDisplay = CupDisplayConvention.convertToMetric
    @EnvironmentObject private var model: AppModel

    private var steps: [String] {
        let normalized = recipe.directions.replacingOccurrences(of: "\r\n", with: "\n")
        let paragraphs = normalized.components(separatedBy: "\n\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        if paragraphs.count > 1 { return paragraphs }
        let lines = normalized.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        return lines.isEmpty ? [String(localized: "Für dieses Rezept sind noch keine Zubereitungsschritte eingetragen.")] : lines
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
                                .accessibilityValue(checkedIngredients.contains(ingredient.index)
                                    ? String(localized: "Erledigt")
                                    : String(localized: "Offen"))
                                if let review = displayed.review {
                                    MeasurementReviewButton(review: review)
                                }
                            }
                        }
                    }
                    .romanescoScrollableBackground()
                } else {
                    ProgressView(value: Double(stepIndex + 1), total: Double(steps.count))
                        .tint(RomanescoTheme.accent)
                        .padding(.horizontal)
                        .accessibilityLabel("Fortschritt")
                        .accessibilityValue(RomanescoLocalization.format(
                            "cooking.stepProgress",
                            table: "Generated",
                            stepIndex + 1,
                            steps.count
                        ))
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
                            .background(RomanescoTheme.canvas)
                            .tag(index)
                            .accessibilityElement(children: .combine)
                        }
                    }
                    .romanescoPhotoPagerStyle(showsIndex: false)

                    HStack(spacing: 16) {
                        Button { stepIndex = max(0, stepIndex - 1) } label: {
                            Label("Zurück", systemImage: "chevron.left").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered).disabled(stepIndex == 0)
                        Button {
                            if stepIndex == steps.count - 1 { dismiss() }
                            else { stepIndex += 1 }
                        } label: {
                            Label(stepIndex == steps.count - 1 ? String(localized: "Fertig") : String(localized: "Weiter"), systemImage: stepIndex == steps.count - 1 ? "checkmark" : "chevron.right")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(RomanescoTheme.accent)
                    }
                    .controlSize(.large)
                    .padding()
                    .background(.ultraThinMaterial)
                }
            }
            .navigationTitle(recipe.name)
            .romanescoInlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .navigation) {
                    Menu {
#if !os(macOS)
                        Toggle("Bildschirm eingeschaltet lassen", isOn: $keepAwake)
#endif
                        Button("Fortschritt zurücksetzen", role: .destructive) {
                            stepIndex = 0; checkedIngredients = []; saveProgress()
                        }
                    } label: { Label("Kochoptionen", systemImage: "ellipsis.circle") }
                }
                ToolbarItem(placement: .primaryAction) { Button("Schließen") { dismiss() } }
            }
        }
        .onAppear {
            stepIndex = min(UserDefaults.standard.integer(forKey: progressKey), steps.count - 1)
            checkedIngredients = Set(UserDefaults.standard.array(forKey: ingredientKey) as? [Int] ?? [])
            var lifecycle = keepAwakeLifecycle
            lifecycle.appear(preferenceEnabled: keepAwake, sceneIsActive: scenePhase == .active)
            apply(lifecycle)
        }
        .task(id: recipe.rawIngredients) {
            await model.inferCupWeights(inIngredientLines: recipe.ingredientLines)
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
#if canImport(UIKit)
        UIApplication.shared.isIdleTimerDisabled = lifecycle.idleTimerDisabled
#endif
    }

    private func displayedIngredient(_ ingredient: IngredientLine) -> IngredientMeasurementDisplay {
        IngredientMeasurementFormatter.display(
            ingredient.rawText,
            multiplier: Decimal(multiplier),
            system: convertToDefault ? measurementSystem : nil,
            decisions: model.measurementDecisions,
            inferences: model.cupWeightInferences,
            cupDisplay: cupDisplay,
            symbols: RomanescoLocalization.measurementUnitSymbols
        )
    }

    private var cookingSummary: String {
        let scale = ScaledRecipeText.multiplier(multiplier)
        let units = convertToDefault
            ? (measurementSystem == .metric ? String(localized: "Metrisch") : String(localized: "US"))
            : String(localized: "Originalmaße")
        guard let servings = ScaledRecipeText.servings(recipe.servingsText, multiplier: multiplier) else {
            return "\(scale) · \(units)"
        }
        return "\(servings) · \(scale) · \(units)"
    }
}
