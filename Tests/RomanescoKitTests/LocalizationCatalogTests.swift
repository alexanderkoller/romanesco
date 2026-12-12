import Foundation
import XCTest
@testable import RomanescoKit

final class LocalizationCatalogTests: XCTestCase {
    func testAppCatalogsKeepGermanAndEnglishInSync() throws {
        var issues: [String] = []
        for name in ["Localizable", "Generated"] {
            let data = try Data(contentsOf: catalogURL(named: name))
            let root = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            let strings = try XCTUnwrap(root["strings"] as? [String: Any])
            XCTAssertFalse(strings.isEmpty, "\(name).xcstrings must not be empty")

            for (key, rawEntry) in strings {
                guard let entry = rawEntry as? [String: Any],
                      let localizations = entry["localizations"] as? [String: Any] else {
                    issues.append("\(name): \(key) has no localizations")
                    continue
                }
                // A plain string or every plural form must be present and reviewed, and
                // each form must use the same placeholders as the other language.
                var signatures: [String: Set<[String]>] = [:]
                for language in ["de", "en"] {
                    let units = stringUnits(in: localizations[language] as? [String: Any])
                    if units.isEmpty {
                        issues.append("\(name): \(key) is missing or empty in \(language)")
                        continue
                    }
                    for unit in units {
                        guard let value = unit["value"] as? String, !value.isEmpty else {
                            issues.append("\(name): \(key) is missing or empty in \(language)")
                            continue
                        }
                        signatures[language, default: []].insert(placeholderSignature(value))
                        if unit["state"] as? String != "translated" {
                            issues.append("\(name): \(key) is not reviewed in \(language)")
                        }
                    }
                }
                if let german = signatures["de"], let english = signatures["en"],
                   german.count != 1 || german != english {
                    issues.append("\(name): \(key) has mismatched de/en placeholders")
                }
            }
        }
        XCTAssertTrue(issues.isEmpty, issues.sorted().joined(separator: "\n"))
    }

    func testXcodeBuildExtractsSwiftLocalizationKeys() throws {
        let project = try String(contentsOf: repositoryRoot.appendingPathComponent("project.yml"), encoding: .utf8)
        XCTAssertTrue(project.contains("SWIFT_EMIT_LOC_STRINGS: YES"))
    }

    func testGeneratedInfoPlistUsesVersionBuildSettings() throws {
        let url = repositoryRoot.appendingPathComponent("Sources/RomanescoApp/Info.plist")
        let data = try Data(contentsOf: url)
        let plist = try XCTUnwrap(
            PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        )
        XCTAssertEqual(plist["CFBundleShortVersionString"] as? String, "$(MARKETING_VERSION)")
        XCTAssertEqual(plist["CFBundleVersion"] as? String, "$(CURRENT_PROJECT_VERSION)")
        XCTAssertEqual(plist["ITSAppUsesNonExemptEncryption"] as? Bool, false)
    }

    func testExplicitLocalizedStringKeysExistInCatalog() throws {
        let sourceDirectory = repositoryRoot.appendingPathComponent("Sources/RomanescoApp")
        let sourceURLs = try FileManager.default.contentsOfDirectory(at: sourceDirectory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "swift" }
        let sources = try sourceURLs.map { ($0.lastPathComponent, try String(contentsOf: $0, encoding: .utf8)) }
        let calls = [
            ("Localizable", #"String\(localized:\s*"([^"]+)""#),
            ("Generated", #"\b(?:text|format)\(\s*"([^"]+)"\s*,\s*table:\s*"Generated""#)
        ]
        for (table, pattern) in calls {
            let data = try Data(contentsOf: catalogURL(named: table))
            let root = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            let catalog = try XCTUnwrap(root["strings"] as? [String: Any])
            let expression = try NSRegularExpression(pattern: pattern)
            for (filename, source) in sources {
                for match in expression.matches(in: source, range: NSRange(source.startIndex..., in: source)) {
                    let key = (source as NSString).substring(with: match.range(at: 1))
                    XCTAssertNotNil(catalog[key], "Missing \(table) key \(key) in \(filename)")
                }
            }
        }
    }

    func testLocalizedPresentationDoesNotChangePersistedGermanRawValues() {
        XCTAssertEqual(Aisle.produce.rawValue, "Obst & Gemüse")
        XCTAssertEqual(Aisle.other.rawValue, "Verschiedenes")
        XCTAssertEqual(MealSlot.breakfast.rawValue, "Frühstück")
        XCTAssertEqual(MealSlot.dinner.rawValue, "Abendessen")
    }

    private func catalogURL(named name: String) -> URL {
        repositoryRoot.appendingPathComponent("Sources/RomanescoApp/\(name).xcstrings")
    }

    private var repositoryRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    /// The string units of one localization: its plain unit, or one per plural form.
    private func stringUnits(in localization: [String: Any]?) -> [[String: Any]] {
        guard let localization else { return [] }
        if let unit = localization["stringUnit"] as? [String: Any] { return [unit] }
        guard let plural = (localization["variations"] as? [String: Any])?["plural"] as? [String: Any],
              plural["other"] != nil else { return [] }
        return plural.values.compactMap { ($0 as? [String: Any])?["stringUnit"] as? [String: Any] }
    }

    private func placeholderSignature(_ value: String) -> [String] {
        let expression = try! NSRegularExpression(pattern: #"%(?:\d+\$)?(?:lld|ld|d|f|@)"#)
        let range = NSRange(value.startIndex..., in: value)
        return expression.matches(in: value, range: range).compactMap { match in
            Range(match.range, in: value).map { String(value[$0]).replacingOccurrences(of: #"%\d+\$"#, with: "%", options: .regularExpression) }
        }.sorted()
    }
}
