import Foundation
import OSLog
import RomanescoKit

#if canImport(FoundationModels)
import FoundationModels
#endif

enum AppleIntelligenceAvailabilityStatus: Hashable, Sendable {
    case available
    case appleIntelligenceNotEnabled
    case deviceNotEligible
    case modelNotReady
    case unsupportedOS
    case unavailable(String)
}

enum CupInferenceDiagnosticOutcome: Hashable, Sendable {
    case predicted(IngredientCupWeightInference)
    case noCredibleReference
    case unavailable(AppleIntelligenceAvailabilityStatus)
    case invalidResponse(String)
    case modelAssetsUnavailable(String, isSimulator: Bool)
    case generationFailed(String)
}

enum CupInferenceDiagnosticSource: Hashable, Sendable {
    case automatic
    case manual
}

struct CupInferenceDiagnosticRecord: Identifiable, Hashable, Sendable {
    let id: UUID
    let ingredientText: String
    let date: Date
    let source: CupInferenceDiagnosticSource
    let outcome: CupInferenceDiagnosticOutcome

    init(
        ingredientText: String,
        source: CupInferenceDiagnosticSource,
        outcome: CupInferenceDiagnosticOutcome,
        date: Date = .now
    ) {
        id = UUID()
        self.ingredientText = ingredientText
        self.source = source
        self.date = date
        self.outcome = outcome
    }
}

protocol CupWeightInferring: Sendable {
    func availability() async -> AppleIntelligenceAvailabilityStatus
    func predict(
        for ingredientIdentity: String,
        ingredientText: String
    ) async -> CupInferenceDiagnosticOutcome
}

/// Used when UI tests set `ROMANESCO_DISABLE_APPLE_INTELLIGENCE=1`: behaves like a
/// device without Apple Intelligence, so the curated table and default fallback decide.
struct UnavailableCupWeightInferrer: CupWeightInferring {
    func availability() async -> AppleIntelligenceAvailabilityStatus { .appleIntelligenceNotEnabled }

    func predict(
        for ingredientIdentity: String,
        ingredientText: String
    ) async -> CupInferenceDiagnosticOutcome {
        .unavailable(.appleIntelligenceNotEnabled)
    }
}

actor AppleIntelligenceCupWeightInferrer: CupWeightInferring {
    private let logger = Logger(subsystem: "Romanesco", category: "CupInference")

    func availability() async -> AppleIntelligenceAvailabilityStatus {
#if canImport(FoundationModels)
        if #available(iOS 26.0, macOS 26.0, *) {
            return Self.availabilityStatus(SystemLanguageModel.default.availability)
        }
#endif
        return .unsupportedOS
    }

    func predict(
        for ingredientIdentity: String,
        ingredientText: String
    ) async -> CupInferenceDiagnosticOutcome {
#if canImport(FoundationModels)
        if #available(iOS 26.0, macOS 26.0, *) {
            return await inferWithSystemModel(
                ingredientIdentity: ingredientIdentity,
                ingredientText: ingredientText
            )
        }
#endif
        return .unavailable(.unsupportedOS)
    }

#if canImport(FoundationModels)
    @available(iOS 26.0, macOS 26.0, *)
    private func inferWithSystemModel(
        ingredientIdentity: String,
        ingredientText: String
    ) async -> CupInferenceDiagnosticOutcome {
        let model = SystemLanguageModel.default
        let status = Self.availabilityStatus(model.availability)
        guard status == .available else {
            logger.notice("Foundation model unavailable: \(String(describing: status), privacy: .public)")
            return .unavailable(status)
        }

        let session = LanguageModelSession(
            model: model,
            instructions: """
            Select the single most physically appropriate reference profile for converting a 240 ml US recipe cup of the ingredient. Consider density, whether it is pourable, and preparation words such as chopped, packed, sifted, cooked, non-fat, or Greek-style. Return only a profile ID from the supplied list. Return "none" when no listed profile is a credible reference. Never invent a profile or conversion amount. Keep the rationale factual and under 20 words.
            """
        )
        let safeText = String(ingredientText.prefix(300))
        let referenceProfiles = IngredientCupReferenceCatalog.profiles.map { profile in
            "\(profile.profileID): \(profile.aliases.joined(separator: ", "))"
        }.joined(separator: "\n")
        do {
            let response = try await session.respond(
                to: """
                Ingredient: \(safeText)

                Allowed reference profiles:
                \(referenceProfiles)
                """,
                generating: GeneratedCupConversion.self
            )
            let referenceID = response.content.referenceProfileID
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            guard referenceID != "none" else {
                return .noCredibleReference
            }
            guard let profile = IngredientCupReferenceCatalog.profile(id: referenceID) else {
                return .invalidResponse("referenceProfileID=\(referenceID)")
            }
            if profile.conversionKind == .volume {
                return .predicted(.volume(
                    ingredientIdentity: ingredientIdentity,
                    millilitersPerCup: profile.amountPerCup,
                    profileID: profile.profileID,
                    explanation: response.content.rationale,
                    source: .appleIntelligence
                ))
            }
            return .predicted(IngredientCupWeightInference(
                ingredientIdentity: ingredientIdentity,
                gramsPerCup: profile.amountPerCup,
                profileID: profile.profileID,
                explanation: response.content.rationale,
                source: .appleIntelligence
            ))
        } catch {
            let detail = String(reflecting: error)
            logger.error("Foundation model cup inference failed: \(detail, privacy: .public)")
            if Self.isMissingModelAssetError(detail) {
#if targetEnvironment(simulator)
                return .modelAssetsUnavailable(detail, isSimulator: true)
#else
                return .modelAssetsUnavailable(detail, isSimulator: false)
#endif
            }
            return .generationFailed(detail)
        }
    }

    private static func isMissingModelAssetError(_ detail: String) -> Bool {
        detail.contains("OnDeviceInferenceAssetRepository")
            || detail.contains("SensitiveContentAnalysisML error 15")
            || detail.contains("ModelManagerServices.ModelManagerError Code=1001")
    }

    @available(iOS 26.0, macOS 26.0, *)
    private static func availabilityStatus(
        _ availability: SystemLanguageModel.Availability
    ) -> AppleIntelligenceAvailabilityStatus {
        switch availability {
        case .available:
            return .available
        case .unavailable(.appleIntelligenceNotEnabled):
            return .appleIntelligenceNotEnabled
        case .unavailable(.deviceNotEligible):
            return .deviceNotEligible
        case .unavailable(.modelNotReady):
            return .modelNotReady
        case .unavailable(let reason):
            return .unavailable(String(describing: reason))
        }
    }
#endif
}

#if canImport(FoundationModels)
@available(iOS 26.0, macOS 26.0, *)
@Generable
private struct GeneratedCupConversion {
    var referenceProfileID: String
    var rationale: String
}
#endif
