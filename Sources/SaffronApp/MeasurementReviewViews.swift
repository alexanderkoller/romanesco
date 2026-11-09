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

struct MeasurementReviewButton: View {
    let review: MeasurementConversionReview
    @Binding var serializedDecisions: String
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
                serializedDecisions = CupWeightDecisionStorage.saving(decision, in: serializedDecisions)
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
            Form {
                Section("Warum Saffron unsicher ist") {
                    Text(review.explanation)
                    LabeledContent("Vorläufiges Ergebnis", value: "\(gramsText(review.gramsPerCup)) g pro Cup")
                }
                Section("Entscheidung") {
                    Button("Vorschlag bestätigen") {
                        save(CupWeightDecision(
                            ingredientIdentity: review.ingredientIdentity,
                            kind: .confirmed,
                            gramsPerCup: review.gramsPerCup,
                            profileID: review.profileID
                        ))
                    }
                    .accessibilityIdentifier("measurementReview.confirm")

                    LabeledContent("Eigenes Gewicht pro Cup") {
                        TextField("Gramm", text: $customGrams)
                            .multilineTextAlignment(.trailing)
                            .keyboardType(.decimalPad)
                    }
                    Button("Eigenes Gewicht speichern") {
                        guard let grams = parsedCustomGrams, grams > 0 else { return }
                        save(CupWeightDecision(
                            ingredientIdentity: review.ingredientIdentity,
                            kind: .corrected,
                            gramsPerCup: grams,
                            profileID: review.profileID
                        ))
                    }
                    .disabled(parsedCustomGrams.map { $0 <= 0 } ?? true)
                    .accessibilityIdentifier("measurementReview.correct")

                    Button("Für diese Zutat nicht umrechnen") {
                        save(CupWeightDecision(
                            ingredientIdentity: review.ingredientIdentity,
                            kind: .keepOriginal,
                            profileID: review.profileID
                        ))
                    }
                    .accessibilityIdentifier("measurementReview.keepOriginal")
                }
                Section {
                    Text("Die Entscheidung gilt nur für die genaue Bezeichnung „\(review.ingredientText)“. Andere Zutaten werden weiterhin getrennt geprüft.")
                        .font(.footnote)
                        .foregroundStyle(SaffronTheme.secondaryInk)
                }
            }
            .saffronScrollableBackground()
            .navigationTitle("Umrechnung prüfen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Abbrechen") { dismiss() } }
        }
    }

    private var parsedCustomGrams: Decimal? {
        Decimal(string: customGrams.replacingOccurrences(of: ",", with: "."), locale: Locale(identifier: "en_US_POSIX"))
    }

    private func gramsText(_ value: Decimal) -> String {
        NSDecimalNumber(decimal: value).stringValue
    }
}

struct CupWeightDecisionListView: View {
    @AppStorage(CupWeightDecisionStorage.key) private var serializedDecisions = "{}"

    private var decisions: [CupWeightDecision] {
        CupWeightDecisionStorage.decode(serializedDecisions).values.sorted {
            $0.ingredientIdentity.localizedStandardCompare($1.ingredientIdentity) == .orderedAscending
        }
    }

    var body: some View {
        List {
            ForEach(decisions, id: \.ingredientIdentity) { decision in
                VStack(alignment: .leading, spacing: 3) {
                    Text(decision.ingredientIdentity)
                    Text(summary(decision))
                        .font(.caption)
                        .foregroundStyle(SaffronTheme.secondaryInk)
                }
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
        var values = CupWeightDecisionStorage.decode(serializedDecisions)
        values.removeValue(forKey: decision.ingredientIdentity)
        serializedDecisions = CupWeightDecisionStorage.encode(values)
    }
}
