import SwiftUI
import RomanescoKit

enum CupWeightDecisionStorage {
    static let key = "measurements.cupWeightDecisions"

    static func decode(_ value: String) -> [String: CupWeightDecision] {
        guard let data = value.data(using: .utf8),
              let decisions = try? JSONDecoder().decode([String: CupWeightDecision].self, from: data) else {
            return [:]
        }
        return decisions
    }

    static func encode(_ decisions: [String: CupWeightDecision]) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(decisions) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }

    static func saving(_ decision: CupWeightDecision, in serialized: String) -> String {
        var decisions = decode(serialized)
        decisions[decision.ingredientIdentity] = decision
        return encode(decisions)
    }
}

/// Compact display-mode toggle placed beside ingredient headings.
struct MeasurementSystemToggleButton: View {
    @Binding var isConverted: Bool
    let system: MeasurementSystem

    var body: some View {
        Button { isConverted.toggle() } label: {
            Label(label, systemImage: isConverted ? "ruler.fill" : "textformat")
                .font(.caption.weight(.semibold))
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
        .controlSize(.small)
        .tint(isConverted ? RomanescoTheme.accent : RomanescoTheme.secondaryInk)
        .accessibilityLabel("Zutatenmaße")
        .accessibilityValue(isConverted
            ? "\(systemName), \(String(localized: "Ein"))"
            : String(localized: "Originalmaße, aus"))
        .accessibilityHint("Wechselt zwischen dem Standardmaßsystem und den Originalmaßen")
    }

    private var label: String { isConverted ? systemName : String(localized: "Original") }
    private var systemName: String { system == .metric ? String(localized: "Metrisch") : String(localized: "US") }
}

struct MeasurementReviewButton: View {
    let review: MeasurementConversionReview
    @EnvironmentObject private var model: AppModel
    @State private var presentedReview: MeasurementConversionReview?

    var body: some View {
        Button { presentedReview = review } label: {
            Label("Umrechnung prüfen", systemImage: "exclamationmark.triangle.fill")
                .labelStyle(.iconOnly)
                .foregroundStyle(RomanescoTheme.information)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(RomanescoLocalization.format(
            "measurement.review.open",
            table: "Generated",
            review.ingredientText
        ))
        .accessibilityHint("Zeigt die angenommene Zutatendichte und ermöglicht Bestätigen oder Korrigieren")
        .sheet(item: $presentedReview) { value in
            MeasurementConversionReviewSheet(review: value) { decision in
                Task { await model.saveMeasurementDecision(decision) }
                presentedReview = nil
            }
        }
    }
}

private struct MeasurementConversionReviewSheet: View {
    let review: MeasurementConversionReview
    let save: (CupWeightDecision) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var selectedConversionKind: IngredientCupConversionKind
    @State private var customGrams: String
    @State private var customMilliliters: String
    @State private var weightReferenceID: String?
    @State private var volumeReferenceID: String?
    @State private var referenceWasChanged = false
    @State private var valueWasAdjusted = false
    @State private var isReferencePickerPresented = false

    init(review: MeasurementConversionReview, save: @escaping (CupWeightDecision) -> Void) {
        self.review = review
        self.save = save
        _selectedConversionKind = State(initialValue: review.conversionKind)
        _customGrams = State(initialValue: review.conversionKind == .weight
            ? NSDecimalNumber(decimal: review.gramsPerCup).stringValue
            : "240")
        _customMilliliters = State(initialValue: review.conversionKind == .volume
            ? NSDecimalNumber(decimal: review.gramsPerCup).stringValue
            : "240")
        let reference = IngredientCupReferenceCatalog.profile(id: review.profileID)
        _weightReferenceID = State(initialValue: reference?.conversionKind == .weight ? reference?.profileID : nil)
        _volumeReferenceID = State(initialValue: reference?.conversionKind == .volume ? reference?.profileID : nil)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 10) {
                        Label("Unsichere Cup-Umrechnung", systemImage: "exclamationmark.triangle.fill")
                            .font(.headline)
                            .foregroundStyle(RomanescoTheme.information)
                        Text(review.ingredientText)
                            .font(.title2.bold())
                            .foregroundStyle(RomanescoTheme.primaryInk)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(headerExplanation)
                            .font(.subheadline)
                            .foregroundStyle(RomanescoTheme.secondaryInk)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
                    .background(RomanescoTheme.wash, in: RoundedRectangle(cornerRadius: 16))

                    VStack(alignment: .leading, spacing: 10) {
                        Text("Umrechnung festlegen").font(.headline)
                        Picker("Einheit", selection: $selectedConversionKind) {
                            Text("ml").tag(IngredientCupConversionKind.volume)
                            Text("g").tag(IngredientCupConversionKind.weight)
                        }
                        .pickerStyle(.segmented)
                        .accessibilityIdentifier("measurementReview.unit")

                        if selectedConversionKind == .weight {
                            Text(isShowingAISuggestion ? "Vorgeschlagen" : "Vergleichszutat")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(RomanescoTheme.secondaryInk)
                            Button {
                                isReferencePickerPresented = true
                            } label: {
                                HStack(spacing: 12) {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(selectedReference.map(IngredientReferencePresentation.name) ?? String(localized: "Vergleichszutat wählen"))
                                            .foregroundStyle(RomanescoTheme.primaryInk)
                                            .multilineTextAlignment(.leading)
                                    }
                                    Spacer(minLength: 8)
                                    Image(systemName: "chevron.right")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(RomanescoTheme.secondaryInk)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .padding(12)
                            .background(RomanescoTheme.canvas, in: RoundedRectangle(cornerRadius: 12))
                            .overlay { RoundedRectangle(cornerRadius: 12).stroke(RomanescoTheme.divider) }
                            .accessibilityIdentifier("measurementReview.reference")

                            Text("Gewicht pro Cup")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(RomanescoTheme.secondaryInk)
                            HStack {
                                TextField("Gramm", text: amountBinding)
                                    .accessibilityLabel("Eigenes Gewicht in Gramm pro Cup")
                                Text(RomanescoLocalization.text("measurement.review.weightUnit", table: "Generated"))
                                    .font(.subheadline)
                                    .foregroundStyle(RomanescoTheme.secondaryInk)
                            }
                            .romanescoDecimalKeyboard()
                            .textFieldStyle(.roundedBorder)
                        } else {
                            Text(RomanescoLocalization.format(
                                "measurement.review.fixedVolume",
                                table: "Generated",
                                currentAmountText
                            ))
                                .font(.subheadline)
                                .foregroundStyle(RomanescoTheme.secondaryInk)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("measurementReview.fixedVolume")
                        }
                    }
                    .padding(16)
                    .background(RomanescoTheme.surface, in: RoundedRectangle(cornerRadius: 16))
                    .overlay { RoundedRectangle(cornerRadius: 16).stroke(RomanescoTheme.divider) }

                    Button {
                        saveCurrentDecision()
                    } label: {
                        Label("Umrechnung übernehmen", systemImage: "checkmark")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(RomanescoTheme.accent)
                    .disabled(parsedCustomAmount == nil)
                    .accessibilityIdentifier("measurementReview.confirm")

                    Button {
                        save(CupWeightDecision(
                            ingredientIdentity: review.ingredientIdentity,
                            kind: .keepOriginal,
                            profileID: selectedReferenceID ?? review.profileID
                        ))
                    } label: {
                        Text("Originalmaß beibehalten")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .tint(RomanescoTheme.secondaryInk)
                    .accessibilityIdentifier("measurementReview.keepOriginal")

                    Text("Diese Entscheidung gilt nur für „\(review.ingredientText)“ und kann später unter Einstellungen › Cup-Umrechnungen geändert werden.")
                        .font(.footnote)
                        .foregroundStyle(RomanescoTheme.secondaryInk)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding()
            }
            .background(RomanescoTheme.canvas)
            .navigationTitle("Umrechnung prüfen")
            .romanescoInlineNavigationTitle()
            .toolbar { Button("Abbrechen") { dismiss() } }
            .sheet(isPresented: $isReferencePickerPresented) {
                ReferenceIngredientPicker(
                    conversionKind: selectedConversionKind,
                    selectedProfileID: selectedReferenceID,
                    suggestedProfileID: qualifiedAISuggestionID
                ) { profile in
                    selectReference(profile)
                    isReferencePickerPresented = false
                }
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }

    private var headerExplanation: String {
        let initialReference = IngredientCupReferenceCatalog.profile(id: review.profileID)
        if review.source == .appleIntelligence, let initialReference {
            return RomanescoLocalization.format(
                "measurement.review.aiReferenceExplanation",
                table: "Generated",
                IngredientReferencePresentation.name(initialReference)
            )
        }
        if let initialReference {
            return RomanescoLocalization.format(
                "measurement.review.referenceExplanation",
                table: "Generated",
                IngredientReferencePresentation.name(initialReference)
            )
        }
        if review.profileID == "default-fallback" {
            return RomanescoLocalization.text(
                review.conversionKind == .volume
                    ? "measurement.review.defaultVolumeExplanation"
                    : "measurement.review.defaultWeightExplanation",
                table: "Generated"
            )
        }
        return review.explanation
    }

    private var currentAmountText: String {
        parsedCustomAmount.map(gramsText) ?? "—"
    }

    private var amountBinding: Binding<String> {
        Binding(
            get: { customGrams },
            set: { newValue in
                customGrams = newValue
                valueWasAdjusted = parsedAmount(newValue) != selectedReference?.amountPerCup
            }
        )
    }

    private var selectedReferenceID: String? {
        selectedConversionKind == .volume ? volumeReferenceID : weightReferenceID
    }

    private var selectedReference: IngredientCupReferenceProfile? {
        selectedReferenceID.flatMap(IngredientCupReferenceCatalog.profile(id:))
    }

    private var qualifiedAISuggestionID: String? {
        guard review.source == .appleIntelligence,
              IngredientCupReferenceCatalog.profile(id: review.profileID) != nil else { return nil }
        return review.profileID
    }

    private var isShowingAISuggestion: Bool {
        selectedReferenceID == qualifiedAISuggestionID
            && !referenceWasChanged
            && !valueWasAdjusted
    }

    private var parsedCustomGrams: Decimal? {
        parsedAmount(customGrams)
    }

    private var parsedCustomMilliliters: Decimal? {
        parsedAmount(customMilliliters)
    }

    private var parsedCustomAmount: Decimal? {
        let value = selectedConversionKind == .volume ? parsedCustomMilliliters : parsedCustomGrams
        guard let value, value > 0 else { return nil }
        return value
    }

    private func saveCurrentDecision() {
        guard let value = parsedCustomAmount else { return }
        let initialReferenceID = IngredientCupReferenceCatalog.profile(id: review.profileID)?.profileID
        let isOriginalProposal = selectedConversionKind == review.conversionKind
            && value == review.gramsPerCup
            && selectedReferenceID == initialReferenceID
        save(CupWeightDecision(
            ingredientIdentity: review.ingredientIdentity,
            kind: isOriginalProposal ? .confirmed : .corrected,
            gramsPerCup: selectedConversionKind == .weight ? value : nil,
            conversionKind: selectedConversionKind,
            millilitersPerCup: selectedConversionKind == .volume ? value : nil,
            profileID: selectedReferenceID ?? (isOriginalProposal ? review.profileID : nil)
        ))
    }

    private func selectReference(_ profile: IngredientCupReferenceProfile) {
        selectedConversionKind = profile.conversionKind
        let amount = NSDecimalNumber(decimal: profile.amountPerCup).stringValue
        if profile.conversionKind == .volume {
            volumeReferenceID = profile.profileID
            customMilliliters = amount
        } else {
            weightReferenceID = profile.profileID
            customGrams = amount
        }
        referenceWasChanged = profile.profileID != qualifiedAISuggestionID
        valueWasAdjusted = false
    }

    private func parsedAmount(_ text: String) -> Decimal? {
        Decimal(string: text.replacingOccurrences(of: ",", with: "."), locale: Locale(identifier: "en_US_POSIX"))
    }

    private func gramsText(_ value: Decimal) -> String {
        IngredientMeasurementFormatter.formatQuantity(
            MeasurementQuantity(value),
            preferFractions: false,
            roundToWhole: true
        )
    }
}

private struct ReferenceIngredientPicker: View {
    let conversionKind: IngredientCupConversionKind
    let selectedProfileID: String?
    let suggestedProfileID: String?
    let select: (IngredientCupReferenceProfile) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var searchText = ""

    var body: some View {
        NavigationStack {
            List {
                if let suggestedProfile {
                    Section("Vorgeschlagen") {
                        referenceRow(suggestedProfile)
                    }
                }
                Section("Alle Zutaten") {
                    ForEach(filteredProfiles, id: \.profileID) { profile in
                        referenceRow(profile)
                    }
                }
            }
            .romanescoScrollableBackground()
            .searchable(text: $searchText, prompt: "Suchen")
            .navigationTitle("Vergleichszutat wählen")
            .romanescoInlineNavigationTitle()
            .toolbar { Button("Abbrechen") { dismiss() } }
        }
    }

    private var profiles: [IngredientCupReferenceProfile] {
        IngredientCupReferenceCatalog.profiles
            .filter { $0.conversionKind == conversionKind && $0.profileID != suggestedProfileID }
            .sorted { IngredientReferencePresentation.name($0).localizedStandardCompare(IngredientReferencePresentation.name($1)) == .orderedAscending }
    }

    private var filteredProfiles: [IngredientCupReferenceProfile] {
        guard !searchText.isEmpty else { return profiles }
        return profiles.filter { profile in
            IngredientReferencePresentation.name(profile).localizedCaseInsensitiveContains(searchText)
                || profile.aliases.contains { $0.localizedCaseInsensitiveContains(searchText) }
        }
    }

    private var suggestedProfile: IngredientCupReferenceProfile? {
        guard let suggestedProfileID,
              let profile = IngredientCupReferenceCatalog.profile(id: suggestedProfileID),
              profile.conversionKind == conversionKind else { return nil }
        return profile
    }

    private func referenceRow(_ profile: IngredientCupReferenceProfile) -> some View {
        Button { select(profile) } label: {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(IngredientReferencePresentation.name(profile))
                    .foregroundStyle(RomanescoTheme.primaryInk)
                Spacer(minLength: 8)
                Text(verbatim: "\(format(profile.amountPerCup)) \(profile.conversionKind == .volume ? "ml" : "g")/Cup")
                    .font(.subheadline)
                    .foregroundStyle(RomanescoTheme.secondaryInk)
                    .fixedSize()
                if profile.profileID == selectedProfileID {
                    Image(systemName: "checkmark")
                        .foregroundStyle(RomanescoTheme.accent)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(profile.profileID == selectedProfileID ? .isSelected : [])
        .accessibilityIdentifier("measurementReference.\(profile.profileID)")
    }

    private func format(_ value: Decimal) -> String {
        IngredientMeasurementFormatter.formatQuantity(
            MeasurementQuantity(value),
            preferFractions: false,
            roundToWhole: true
        )
    }
}

private enum IngredientReferencePresentation {
    static func name(_ profile: IngredientCupReferenceProfile) -> String {
        let languageCode = RomanescoLocalization.locale.language.languageCode?.identifier
        let alias = languageCode == "de" ? profile.aliases.last : profile.aliases.first
        return (alias ?? profile.profileID.replacingOccurrences(of: "-", with: " "))
            .localizedCapitalized
    }
}

struct CupWeightDecisionListView: View {
    @EnvironmentObject private var model: AppModel
    @State private var editingDecision: EditableMeasurementDecision?

    private var decisions: [CupWeightDecision] {
        model.measurementDecisions.values.sorted {
            $0.ingredientIdentity.localizedStandardCompare($1.ingredientIdentity) == .orderedAscending
        }
    }

    var body: some View {
        List {
            ForEach(decisions, id: \.ingredientIdentity) { decision in
                Button { editingDecision = EditableMeasurementDecision(value: decision) } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(decision.ingredientIdentity).foregroundStyle(RomanescoTheme.primaryInk)
                            Text(summary(decision))
                                .font(.caption)
                                .foregroundStyle(RomanescoTheme.secondaryInk)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption)
                            .foregroundStyle(RomanescoTheme.secondaryInk)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityHint("Öffnet die Entscheidung zum Bearbeiten")
                .swipeActions {
                    Button("Vergessen", systemImage: "trash", role: .destructive) {
                        remove(decision)
                    }
                }
            }
        }
        .romanescoScrollableBackground()
        .overlay {
            if decisions.isEmpty {
                ContentUnavailableView(
                    "Keine geprüften Umrechnungen",
                    systemImage: "checkmark.seal",
                    description: Text("Bestätigte oder korrigierte Cup-Gewichte erscheinen hier.")
                )
            }
        }
#if os(macOS)
        .romanescoPrimaryListPresentation()
        .romanescoSettingsPageTitle("Cup-Umrechnungen")
#else
        .navigationTitle("Cup-Umrechnungen")
#endif
        .sheet(item: $editingDecision) { editable in
            let decision = editable.value
            MeasurementDecisionEditorSheet(
                decision: decision,
                save: { updated in
                    Task { await model.saveMeasurementDecision(updated) }
                    editingDecision = nil
                },
                delete: {
                    remove(decision)
                    editingDecision = nil
                }
            )
        }
    }

    private func summary(_ decision: CupWeightDecision) -> String {
        if decision.kind != .keepOriginal, decision.conversionKind == .volume {
            return RomanescoLocalization.format(
                "measurement.decision.volume",
                table: "Generated",
                gramsText(decision.millilitersPerCup ?? 240)
            )
        }
        switch decision.kind {
        case .confirmed:
            return RomanescoLocalization.format(
                "measurement.decision.confirmed",
                table: "Generated",
                gramsText(decision.gramsPerCup)
            )
        case .corrected:
            return RomanescoLocalization.format(
                "measurement.decision.corrected",
                table: "Generated",
                gramsText(decision.gramsPerCup)
            )
        case .keepOriginal:
            return String(localized: "Originalmaß beibehalten")
        }
    }

    private func gramsText(_ value: Decimal?) -> String {
        value.map {
            IngredientMeasurementFormatter.formatQuantity(
                MeasurementQuantity($0),
                preferFractions: false,
                roundToWhole: true
            )
        } ?? "–"
    }

    private func remove(_ decision: CupWeightDecision) {
        Task { await model.deleteMeasurementDecision(identity: decision.ingredientIdentity) }
    }
}

private struct EditableMeasurementDecision: Identifiable {
    let value: CupWeightDecision
    var id: String { value.ingredientIdentity }
}

private struct MeasurementDecisionEditorSheet: View {
    let decision: CupWeightDecision
    let save: (CupWeightDecision) -> Void
    let delete: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var useOriginal: Bool
    @State private var useVolume: Bool
    @State private var grams: String
    @State private var milliliters: String

    init(decision: CupWeightDecision, save: @escaping (CupWeightDecision) -> Void, delete: @escaping () -> Void) {
        self.decision = decision
        self.save = save
        self.delete = delete
        _useOriginal = State(initialValue: decision.kind == .keepOriginal)
        _useVolume = State(initialValue: decision.conversionKind == .volume)
        _grams = State(initialValue: decision.gramsPerCup.map { NSDecimalNumber(decimal: $0).stringValue } ?? "")
        _milliliters = State(initialValue: NSDecimalNumber(decimal: decision.millilitersPerCup ?? 240).stringValue)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Zutat") {
                    Text(decision.ingredientIdentity).fixedSize(horizontal: false, vertical: true)
                }
                Section("Verhalten") {
                    Toggle("Originalmaß beibehalten", isOn: $useOriginal)
                    if !useOriginal {
                        Picker(RomanescoLocalization.text("measurement.decisionEditor.conversion", table: "Generated"), selection: $useVolume) {
                            Text(RomanescoLocalization.text("measurement.decisionEditor.asVolume", table: "Generated")).tag(true)
                            Text(RomanescoLocalization.text("measurement.decisionEditor.asWeight", table: "Generated")).tag(false)
                        }
                        if useVolume {
                            LabeledContent(RomanescoLocalization.text("measurement.decisionEditor.volumePerCup", table: "Generated")) {
                                HStack(spacing: 5) {
                                    TextField("Milliliter", text: $milliliters)
                                        .romanescoDecimalKeyboard()
                                        .multilineTextAlignment(.trailing)
                                    Text("ml")
                                }
                            }
                        } else {
                            LabeledContent("Gewicht pro Cup") {
                                HStack(spacing: 5) {
                                    TextField("Gramm", text: $grams)
                                        .romanescoDecimalKeyboard()
                                        .multilineTextAlignment(.trailing)
                                    Text("g")
                                }
                            }
                            Text("Passe den Wert an, wenn Mahlgrad, Zubereitung oder Packweise von der ursprünglichen Annahme abweichen.")
                                .font(.footnote)
                                .foregroundStyle(RomanescoTheme.secondaryInk)
                        }
                    }
                }
                Section {
                    Button("Entscheidung vergessen", role: .destructive) { delete() }
                }
            }
            .romanescoScrollableBackground()
            .navigationTitle("Cup-Umrechnung")
            .romanescoInlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Sichern") { saveDecision() }
                        .disabled(!useOriginal && (useVolume ? parsedMilliliters == nil : parsedGrams == nil))
                        .accessibilityIdentifier("measurementDecision.save")
                }
            }
        }
    }

    private var parsedGrams: Decimal? {
        guard let value = Decimal(string: grams.replacingOccurrences(of: ",", with: "."), locale: Locale(identifier: "en_US_POSIX")), value > 0 else { return nil }
        return value
    }

    private var parsedMilliliters: Decimal? {
        guard let value = Decimal(string: milliliters.replacingOccurrences(of: ",", with: "."), locale: Locale(identifier: "en_US_POSIX")), value > 0 else { return nil }
        return value
    }

    private func saveDecision() {
        if useOriginal {
            save(CupWeightDecision(
                ingredientIdentity: decision.ingredientIdentity,
                kind: .keepOriginal,
                profileID: decision.profileID
            ))
        } else if useVolume, let value = parsedMilliliters {
            save(CupWeightDecision(
                ingredientIdentity: decision.ingredientIdentity,
                kind: .corrected,
                conversionKind: .volume,
                millilitersPerCup: value,
                profileID: decision.profileID
            ))
        } else if let value = parsedGrams {
            save(CupWeightDecision(
                ingredientIdentity: decision.ingredientIdentity,
                kind: .corrected,
                gramsPerCup: value,
                conversionKind: .weight,
                profileID: decision.profileID
            ))
        }
    }
}

struct AIIntegrationSettingsView: View {
    @EnvironmentObject private var model: AppModel
    @State private var availability: AppleIntelligenceAvailabilityStatus?

    var body: some View {
        Form {
            Section {
                Text("Romanesco kann Apple Intelligence auf diesem Mac für Zutatenumrechnungen verwenden. Die Funktion arbeitet auf dem Gerät und bleibt optional.")
                    .foregroundStyle(RomanescoTheme.secondaryInk)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Section("Apple Intelligence") {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Image(systemName: availability == .available ? "checkmark.circle.fill" : "info.circle.fill")
                        .foregroundStyle(availability == .available ? RomanescoTheme.success : RomanescoTheme.information)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(availabilityTitle)
                            .font(.headline)
                        Text(availabilityDetail)
                            .font(.footnote)
                            .foregroundStyle(RomanescoTheme.secondaryInk)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("intelligence.status")

                Button("Erneut prüfen") {
                    Task { availability = await model.appleIntelligenceAvailability() }
                }
            }

            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Tassenangaben für trockene Zutaten")
                        .font(.headline)
                    Text("Apple Intelligence kann das passendste integrierte Gewichtsprofil auswählen. Der eigentliche Umrechnungswert stammt immer aus Romanescos geprüftem lokalen Katalog.")
                        .font(.footnote)
                        .foregroundStyle(RomanescoTheme.secondaryInk)
                        .fixedSize(horizontal: false, vertical: true)
                }

#if !os(macOS)
                NavigationLink("Geprüfte Cup-Umrechnungen") {
                    CupWeightDecisionListView()
                }
                .accessibilityIdentifier("settings.reviewedConversions")
#endif
            } header: {
                Text("Zutatenumrechnung")
            } footer: {
                Text("Unsichere automatische Zuordnungen werden vor dem Speichern zur Prüfung angezeigt. Ohne sichere Zuordnung bleibt die ursprüngliche Tassenangabe erhalten.")
            }
        }
        .romanescoScrollableBackground()
        .romanescoGroupedFormPresentation()
        .romanescoSettingsPageTitle("KI-Integration")
        .romanescoInlineNavigationTitle()
        .task {
            availability = await model.appleIntelligenceAvailability()
        }
    }

    private var availabilityTitle: String {
        switch availability {
        case .available: String(localized: "Apple Intelligence verfügbar")
        case .appleIntelligenceNotEnabled: String(localized: "Apple Intelligence ist ausgeschaltet")
        case .deviceNotEligible: String(localized: "Dieses Gerät wird nicht unterstützt")
        case .modelNotReady: String(localized: "Modell noch nicht bereit")
        case .unsupportedOS: String(localized: "Foundation Models werden von diesem System nicht unterstützt")
        case .unavailable: String(localized: "Nicht verfügbar")
        case nil: String(localized: "Wird geprüft …")
        }
    }

    private var availabilityDetail: String {
        switch availability {
        case .available:
            String(localized: "Das On-Device-Modell ist bereit. Romanesco kann damit bei Bedarf ein bekanntes Referenzprofil auswählen; Umrechnungswerte werden nicht vom Modell erfunden.")
        case .appleIntelligenceNotEnabled:
            String(localized: "Aktiviere Apple Intelligence in den Systemeinstellungen, um die Integration zu verwenden.")
        case .deviceNotEligible:
            String(localized: "Das On-Device-Modell ist auf diesem Gerät nicht verfügbar.")
        case .modelNotReady:
            String(localized: "Das Modell wird möglicherweise noch geladen. Versuche es später erneut.")
        case .unsupportedOS:
            String(localized: "Für diese Systemversion verwendet Romanesco nur die geprüfte Standardregel.")
        case .unavailable(let reason):
            RomanescoLocalization.format("intelligence.availability.unknown", table: "Generated", reason)
        case nil:
            String(localized: "Der Status wird direkt auf diesem Gerät abgefragt.")
        }
    }
}

#if ROMANESCO_INTERNAL_DIAGNOSTICS
struct AppleIntelligenceDiagnosticsView: View {
    @EnvironmentObject private var model: AppModel
    @State private var availability: AppleIntelligenceAvailabilityStatus?
    @State private var ingredientText = ""
    @State private var isTesting = false
    @State private var latestResult: CupInferenceDiagnosticRecord?
    @State private var diagnosticTask: Task<Void, Never>?

    var body: some View {
        Form {
            Section("Verfügbarkeit") {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Image(systemName: availability == .available ? "checkmark.circle.fill" : "info.circle.fill")
                        .foregroundStyle(availability == .available ? RomanescoTheme.success : RomanescoTheme.information)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(availabilityTitle)
                            .font(.headline)
                        Text(availabilityDetail)
                            .font(.footnote)
                            .foregroundStyle(RomanescoTheme.secondaryInk)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("intelligence.status")

                Button("Status aktualisieren") {
                    Task { availability = await model.appleIntelligenceAvailability() }
                }
            }

            Section {
                TextField("Zutat", text: $ingredientText)
                    .romanescoNoAutocapitalization()
                    .submitLabel(.go)
                    .onSubmit(runTest)
                    .accessibilityIdentifier("intelligence.ingredient")
                Button {
                    runTest()
                } label: {
                    HStack {
                        Text("Vorhersage testen")
                        Spacer()
                        if isTesting { ProgressView() }
                    }
                }
                .disabled(isTesting || ingredientText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityIdentifier("intelligence.test")
            } header: {
                Text("Zutat testen")
            } footer: {
                Text("Der Test wird nicht als Umrechnungsentscheidung gespeichert oder synchronisiert.")
            }

            if let latestResult {
                Section("Letztes Ergebnis") {
                    AppleIntelligenceDiagnosticResultView(record: latestResult)
                        .accessibilityIdentifier("intelligence.result")
                }
            }

            if !recentRecords.isEmpty {
                Section("Letzte Versuche auf diesem Gerät") {
                    ForEach(recentRecords) { record in
                        AppleIntelligenceDiagnosticResultView(record: record, compact: true)
                    }
                }
            }
        }
        .romanescoScrollableBackground()
        .romanescoGroupedFormPresentation()
        .navigationTitle("Apple Intelligence")
        .romanescoInlineNavigationTitle()
        .task {
            availability = await model.appleIntelligenceAvailability()
        }
        .onDisappear {
            diagnosticTask?.cancel()
        }
    }

    private var availabilityTitle: String {
        switch availability {
        case .available: String(localized: "Hauptmodell verfügbar")
        case .appleIntelligenceNotEnabled: String(localized: "Apple Intelligence ist ausgeschaltet")
        case .deviceNotEligible: String(localized: "Dieses Gerät wird nicht unterstützt")
        case .modelNotReady: String(localized: "Modell noch nicht bereit")
        case .unsupportedOS: String(localized: "Foundation Models werden von diesem System nicht unterstützt")
        case .unavailable: String(localized: "Nicht verfügbar")
        case nil: String(localized: "Wird geprüft …")
        }
    }

    private var recentRecords: [CupInferenceDiagnosticRecord] {
        Array(model.cupInferenceDiagnostics
            .filter { $0.id != latestResult?.id }
            .prefix(10))
    }

    private var availabilityDetail: String {
        switch availability {
        case .available:
            String(localized: "Die Systemprüfung bestätigt nur das Hauptmodell. Der Test unten prüft zusätzlich, ob alle Komponenten tatsächlich eine Vorhersage ausführen können.")
        case .appleIntelligenceNotEnabled:
            String(localized: "Aktiviere Apple Intelligence in den iOS-Einstellungen, um Modellvorhersagen zu testen.")
        case .deviceNotEligible:
            String(localized: "Das On-Device-Modell ist auf diesem Gerät nicht verfügbar.")
        case .modelNotReady:
            String(localized: "Das Modell wird möglicherweise noch geladen. Versuche es später erneut.")
        case .unsupportedOS:
            String(localized: "Für diese Systemversion verwendet Romanesco nur die geprüfte Standardregel.")
        case .unavailable(let reason):
            RomanescoLocalization.format("intelligence.availability.unknown", table: "Generated", reason)
        case nil:
            String(localized: "Der Status wird direkt auf diesem Gerät abgefragt.")
        }
    }

    private func runTest() {
        let input = ingredientText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty, !isTesting else { return }
        diagnosticTask?.cancel()
        isTesting = true
        diagnosticTask = Task {
            let record = await model.diagnoseCupPrediction(for: input)
            guard !Task.isCancelled else { return }
            latestResult = record
            availability = await model.appleIntelligenceAvailability()
            isTesting = false
        }
    }
}

private struct AppleIntelligenceDiagnosticResultView: View {
    let record: CupInferenceDiagnosticRecord
    var compact = false

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 3 : 7) {
            HStack(alignment: .firstTextBaseline) {
                Text(record.ingredientText)
                    .font(compact ? .body : .headline)
                    .lineLimit(compact ? 1 : nil)
                Spacer()
                Text(record.date.formatted(date: .omitted, time: .shortened))
                    .font(.caption)
                    .foregroundStyle(RomanescoTheme.secondaryInk)
            }
            Text(resultTitle)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(isSuccess ? RomanescoTheme.success : RomanescoTheme.primaryInk)
                .fixedSize(horizontal: false, vertical: true)
            if !compact || !isSuccess {
                Text(resultDetail)
                    .font(.footnote)
                    .foregroundStyle(RomanescoTheme.secondaryInk)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !compact, let technicalDetail {
                DisclosureGroup("Technische Details") {
                    ScrollView {
                        Text(technicalDetail)
                            .font(.caption.monospaced())
                            .foregroundStyle(RomanescoTheme.secondaryInk)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 180)
                }
            }
            Text(RomanescoLocalization.text(
                record.source == .manual
                    ? "intelligence.source.manual"
                    : "intelligence.source.automatic",
                table: "Generated"
            ))
                .font(.caption2)
                .foregroundStyle(RomanescoTheme.secondaryInk)
        }
        .accessibilityElement(children: .combine)
    }

    private var isSuccess: Bool {
        if case .predicted = record.outcome { return true }
        return false
    }

    private var resultTitle: String {
        switch record.outcome {
        case .predicted(let inference):
            let amount = IngredientMeasurementFormatter.formatQuantity(
                MeasurementQuantity(inference.gramsPerCup),
                preferFractions: false,
                roundToWhole: true
            )
            return inference.conversionKind == .volume
                ? RomanescoLocalization.format("intelligence.result.volume", table: "Generated", amount)
                : RomanescoLocalization.format("intelligence.result.weight", table: "Generated", amount)
        case .unavailable(let status):
            return unavailableTitle(status)
        case .invalidResponse:
            return String(localized: "Ungültige Modellantwort")
        case .modelAssetsUnavailable:
            return String(localized: "Modellkomponenten fehlen")
        case .generationFailed:
            return String(localized: "Vorhersage fehlgeschlagen")
        }
    }

    private var resultDetail: String {
        switch record.outcome {
        case .predicted(let inference):
            return inference.explanation
        case .unavailable(let status):
            return unavailableTitle(status)
        case .invalidResponse:
            return String(localized: "Die erzeugte Antwort enthielt keinen verwendbaren Cup-Wert.")
        case .modelAssetsUnavailable(_, let isSimulator):
            return isSimulator
                ? String(localized: "Das System meldet das Hauptmodell als verfügbar, aber eine erforderliche lokale Modellkomponente fehlt. Teste die Vorhersage auf einem unterstützten Gerät.")
                : String(localized: "Eine erforderliche lokale Modellkomponente fehlt. Prüfe, ob Apple Intelligence vollständig geladen ist, und versuche es erneut.")
        case .generationFailed:
            return String(localized: "Das On-Device-Modell konnte diese Vorhersage nicht abschließen.")
        }
    }

    private var technicalDetail: String? {
        switch record.outcome {
        case .invalidResponse(let detail),
             .modelAssetsUnavailable(let detail, _),
             .generationFailed(let detail): detail
        case .predicted, .unavailable: nil
        }
    }

    private func unavailableTitle(_ status: AppleIntelligenceAvailabilityStatus) -> String {
        switch status {
        case .available: String(localized: "Verfügbar")
        case .appleIntelligenceNotEnabled: String(localized: "Apple Intelligence ist ausgeschaltet")
        case .deviceNotEligible: String(localized: "Dieses Gerät wird nicht unterstützt")
        case .modelNotReady: String(localized: "Modell noch nicht bereit")
        case .unsupportedOS: String(localized: "System nicht unterstützt")
        case .unavailable(let reason): reason
        }
    }
}
#endif
