import SwiftUI
import SaffronKit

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
        .tint(isConverted ? SaffronTheme.accent : SaffronTheme.secondaryInk)
        .accessibilityLabel("Zutatenmaße")
        .accessibilityValue(isConverted ? "\(systemName), ein" : "Originalmaße, aus")
        .accessibilityHint("Wechselt zwischen dem Standardmaßsystem und den Originalmaßen")
    }

    private var label: String { isConverted ? systemName : "Original" }
    private var systemName: String { system == .metric ? "Metrisch" : "US" }
}

struct MeasurementReviewButton: View {
    let review: MeasurementConversionReview
    @EnvironmentObject private var model: AppModel
    @State private var presentedReview: MeasurementConversionReview?

    var body: some View {
        Button { presentedReview = review } label: {
            Label("Umrechnung prüfen", systemImage: "exclamationmark.triangle.fill")
                .labelStyle(.iconOnly)
                .foregroundStyle(SaffronTheme.information)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Unsichere Umrechnung für \(review.ingredientText) prüfen")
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
    @State private var customGrams: String

    init(review: MeasurementConversionReview, save: @escaping (CupWeightDecision) -> Void) {
        self.review = review
        self.save = save
        _customGrams = State(initialValue: NSDecimalNumber(decimal: review.gramsPerCup).stringValue)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 10) {
                        Label("Unsichere Cup-Umrechnung", systemImage: "exclamationmark.triangle.fill")
                            .font(.headline)
                            .foregroundStyle(SaffronTheme.information)
                        Text(review.ingredientText)
                            .font(.title2.bold())
                            .foregroundStyle(SaffronTheme.primaryInk)
                            .fixedSize(horizontal: false, vertical: true)
                        HStack(alignment: .firstTextBaseline) {
                            Text("1 Cup")
                            Image(systemName: "arrow.right").foregroundStyle(SaffronTheme.secondaryInk)
                            Text("\(gramsText(review.gramsPerCup)) g").font(.title3.bold())
                            Spacer(minLength: 0)
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel("Vorschlag: ein Cup entspricht \(gramsText(review.gramsPerCup)) Gramm")
                    }
                    .padding(16)
                    .background(SaffronTheme.wash, in: RoundedRectangle(cornerRadius: 16))

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Warum dieser Wert?").font(.headline)
                        Text(review.explanation)
                            .font(.subheadline)
                            .foregroundStyle(SaffronTheme.secondaryInk)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Button {
                        save(CupWeightDecision(
                            ingredientIdentity: review.ingredientIdentity,
                            kind: .confirmed,
                            gramsPerCup: review.gramsPerCup,
                            profileID: review.profileID
                        ))
                    } label: {
                        Label("\(gramsText(review.gramsPerCup)) g pro Cup verwenden", systemImage: "checkmark")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(SaffronTheme.accent)
                    .accessibilityIdentifier("measurementReview.confirm")

                    VStack(alignment: .leading, spacing: 10) {
                        Text("Anderes Gewicht").font(.headline)
                        Text("Wenn die Zutat anders gemahlen, gesiebt oder gepackt ist, kannst du das Gewicht korrigieren.")
                            .font(.footnote)
                            .foregroundStyle(SaffronTheme.secondaryInk)
                        HStack {
                            TextField("Gramm", text: $customGrams)
                                .keyboardType(.decimalPad)
                                .textFieldStyle(.roundedBorder)
                                .accessibilityLabel("Eigenes Gewicht in Gramm pro Cup")
                            Text("g pro Cup")
                                .font(.subheadline)
                                .foregroundStyle(SaffronTheme.secondaryInk)
                        }
                        Button("Eigenes Gewicht verwenden") {
                            guard let grams = parsedCustomGrams, grams > 0 else { return }
                            save(CupWeightDecision(
                                ingredientIdentity: review.ingredientIdentity,
                                kind: .corrected,
                                gramsPerCup: grams,
                                profileID: review.profileID
                            ))
                        }
                        .buttonStyle(.bordered)
                        .disabled(parsedCustomGrams.map { $0 <= 0 } ?? true)
                        .accessibilityIdentifier("measurementReview.correct")
                    }
                    .padding(16)
                    .background(SaffronTheme.surface, in: RoundedRectangle(cornerRadius: 16))
                    .overlay { RoundedRectangle(cornerRadius: 16).stroke(SaffronTheme.divider) }

                    Button("Originalmaß für diese Zutat beibehalten") {
                        save(CupWeightDecision(
                            ingredientIdentity: review.ingredientIdentity,
                            kind: .keepOriginal,
                            profileID: review.profileID
                        ))
                    }
                    .buttonStyle(.bordered)
                    .tint(SaffronTheme.secondaryInk)
                    .accessibilityIdentifier("measurementReview.keepOriginal")

                    Text("Diese Entscheidung gilt nur für „\(review.ingredientText)“ und kann später unter Einstellungen › Cup-Umrechnungen geändert werden.")
                        .font(.footnote)
                        .foregroundStyle(SaffronTheme.secondaryInk)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding()
            }
            .background(SaffronTheme.canvas)
            .navigationTitle("Umrechnung prüfen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Abbrechen") { dismiss() } }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }

    private var parsedCustomGrams: Decimal? {
        Decimal(string: customGrams.replacingOccurrences(of: ",", with: "."), locale: Locale(identifier: "en_US_POSIX"))
    }

    private func gramsText(_ value: Decimal) -> String {
        NSDecimalNumber(decimal: value).stringValue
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
                            Text(decision.ingredientIdentity).foregroundStyle(SaffronTheme.primaryInk)
                            Text(summary(decision))
                                .font(.caption)
                                .foregroundStyle(SaffronTheme.secondaryInk)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption)
                            .foregroundStyle(SaffronTheme.secondaryInk)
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
        .saffronScrollableBackground()
        .overlay {
            if decisions.isEmpty {
                ContentUnavailableView(
                    "Keine geprüften Umrechnungen",
                    systemImage: "checkmark.seal",
                    description: Text("Bestätigte oder korrigierte Cup-Gewichte erscheinen hier.")
                )
            }
        }
        .navigationTitle("Cup-Umrechnungen")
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
        switch decision.kind {
        case .confirmed:
            return "Bestätigt · \(gramsText(decision.gramsPerCup)) g pro Cup"
        case .corrected:
            return "Manuell korrigiert · \(gramsText(decision.gramsPerCup)) g pro Cup"
        case .keepOriginal:
            return "Originalmaß beibehalten"
        }
    }

    private func gramsText(_ value: Decimal?) -> String {
        value.map { NSDecimalNumber(decimal: $0).stringValue } ?? "–"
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
    @State private var grams: String

    init(decision: CupWeightDecision, save: @escaping (CupWeightDecision) -> Void, delete: @escaping () -> Void) {
        self.decision = decision
        self.save = save
        self.delete = delete
        _useOriginal = State(initialValue: decision.kind == .keepOriginal)
        _grams = State(initialValue: decision.gramsPerCup.map { NSDecimalNumber(decimal: $0).stringValue } ?? "")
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
                        LabeledContent("Gewicht pro Cup") {
                            HStack(spacing: 5) {
                                TextField("Gramm", text: $grams)
                                    .keyboardType(.decimalPad)
                                    .multilineTextAlignment(.trailing)
                                Text("g")
                            }
                        }
                        Text("Passe den Wert an, wenn Mahlgrad, Zubereitung oder Packweise von der ursprünglichen Annahme abweichen.")
                            .font(.footnote)
                            .foregroundStyle(SaffronTheme.secondaryInk)
                    }
                }
                Section {
                    Button("Entscheidung vergessen", role: .destructive) { delete() }
                }
            }
            .saffronScrollableBackground()
            .navigationTitle("Cup-Umrechnung")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Sichern") { saveDecision() }
                        .disabled(!useOriginal && parsedGrams == nil)
                        .accessibilityIdentifier("measurementDecision.save")
                }
            }
        }
    }

    private var parsedGrams: Decimal? {
        guard let value = Decimal(string: grams.replacingOccurrences(of: ",", with: "."), locale: Locale(identifier: "en_US_POSIX")), value > 0 else { return nil }
        return value
    }

    private func saveDecision() {
        if useOriginal {
            save(CupWeightDecision(
                ingredientIdentity: decision.ingredientIdentity,
                kind: .keepOriginal,
                profileID: decision.profileID
            ))
        } else if let value = parsedGrams {
            save(CupWeightDecision(
                ingredientIdentity: decision.ingredientIdentity,
                kind: .corrected,
                gramsPerCup: value,
                profileID: decision.profileID
            ))
        }
    }
}
