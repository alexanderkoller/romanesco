import Foundation
import RomanescoKit

enum RomanescoLocalization {
    static var locale: Locale {
        Locale(identifier: Bundle.main.preferredLocalizations.first ?? "de")
    }

    static var measurementUnitSymbols: IngredientMeasurementUnitSymbols {
        IngredientMeasurementUnitSymbols(
            teaspoon: text("measurement.unit.teaspoon", table: "Generated"),
            tablespoon: text("measurement.unit.tablespoon", table: "Generated")
        )
    }

    static func text(_ key: String, table: String? = nil) -> String {
        Bundle.main.localizedString(forKey: key, value: key, table: table)
    }

    static func format(_ key: String, table: String? = nil, _ arguments: CVarArg...) -> String {
        String(
            format: text(key, table: table),
            locale: .autoupdatingCurrent,
            arguments: arguments
        )
    }

    static func errorMessage(_ error: Error) -> String {
        if let missing = error as? MissingCloudPhotosError {
            return format("error.photoMissingCloud", table: "Generated", missing.count)
        }
        guard let domainError = error as? DomainError else { return error.localizedDescription }
        if case .privateNetworkURL(let host) = domainError {
            return format("error.privateNetworkURL", table: "Generated", host)
        }
        let key = switch domainError {
        case .validation: "error.validation"
        case .notFound: "error.notFound"
        case .conflict: "error.conflict"
        case .accessDenied: "error.accessDenied"
        case .cloudBootstrapUnavailable: "error.cloudBootstrapUnavailable"
        case .unsupported: "error.unsupported"
        case .storage: "error.storage"
        case .privateNetworkURL: "error.privateNetworkURL"
        }
        return text(key, table: "Generated")
    }
}

extension Aisle {
    var localizedDisplayName: String {
        let key = switch self {
        case .produce: "aisle.produce"
        case .bakery: "aisle.bakery"
        case .dairy: "aisle.dairy"
        case .meatFish: "aisle.meatFish"
        case .chilled: "aisle.chilled"
        case .frozen: "aisle.frozen"
        case .pantry: "aisle.pantry"
        case .beverages: "aisle.beverages"
        case .drugstore: "aisle.drugstore"
        case .household: "aisle.household"
        case .other: "aisle.other"
        }
        return RomanescoLocalization.text(key, table: "Generated")
    }
}

extension AisleColor {
    var localizedDisplayName: String {
        switch self {
        case .leaf: String(localized: "Blattgrün")
        case .clay: String(localized: "Terrakotta")
        case .blue: String(localized: "Blau")
        case .coral: String(localized: "Koralle")
        case .teal: String(localized: "Petrol")
        case .ice: String(localized: "Eisblau")
        case .plum: String(localized: "Pflaume")
        case .ochre: String(localized: "Ocker")
        case .violet: String(localized: "Violett")
        case .slate: String(localized: "Schiefer")
        case .taupe: String(localized: "Taupe")
        }
    }
}

extension MealSlot {
    var localizedDisplayName: String {
        let key = switch self {
        case .breakfast: "mealSlot.breakfast"
        case .lunch: "mealSlot.lunch"
        case .dinner: "mealSlot.dinner"
        case .snack: "mealSlot.snack"
        }
        return RomanescoLocalization.text(key, table: "Generated")
    }
}

extension MealPlanningWeekStart {
    var localizedDisplayName: String {
        let formatter = DateFormatter()
        formatter.locale = RomanescoLocalization.locale
        let symbols = formatter.standaloneWeekdaySymbols ?? formatter.weekdaySymbols ?? []
        guard symbols.indices.contains(rawValue - 1) else { return String(rawValue) }
        return symbols[rawValue - 1].capitalized(with: RomanescoLocalization.locale)
    }

    static var localizedPickerOrder: [Self] {
        let first = Calendar.autoupdatingCurrent.firstWeekday
        return (0..<7).compactMap { Self(rawValue: ((first - 1 + $0) % 7) + 1) }
    }
}

extension RecipeSort {
    var localizedDisplayName: String {
        let key = switch self {
        case .name: "recipeSort.name"
        case .newest: "recipeSort.newest"
        case .rating: "recipeSort.rating"
        }
        return RomanescoLocalization.text(key, table: "Generated")
    }
}
