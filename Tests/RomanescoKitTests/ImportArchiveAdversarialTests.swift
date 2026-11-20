import Compression
import XCTest
@testable import RomanescoKit

final class ImportArchiveAdversarialTests: XCTestCase {
    private let household = Household(id: UUID(uuidString: "00000000-0000-0000-0000-000000000111")!, name: "Test")

    func testPaprikaJSONRejectsMalformedAndWrongTopLevelValues() throws {
        XCTAssertThrowsError(try PaprikaImporter.decodeJSON(Data("{".utf8), household: household))
        for value in ["{}", "null", "\"recipe\"", "[1,2,3]"] {
            XCTAssertThrowsError(try PaprikaImporter.decodeJSON(Data(value.utf8), household: household))
        }
    }

    func testPaprikaJSONAcceptsEmptyArrayWithoutInventingContent() throws {
        let result = try PaprikaImporter.decodeJSON(Data("[]".utf8), household: household)
        XCTAssertTrue(result.recipes.isEmpty)
        XCTAssertTrue(result.categories.isEmpty)
        XCTAssertTrue(result.photoDataByHash.isEmpty)
        XCTAssertTrue(result.warnings.isEmpty)
    }

    func testMissingNamesAreSkippedWithStableOrderedWarnings() throws {
        let data = try jsonData([
            ["uid": "1", "name": "   "],
            ["uid": "2"],
            ["uid": "3", "name": "Valid"]
        ])
        let result = try PaprikaImporter.decodeJSON(data, household: household)
        XCTAssertEqual(result.recipes.map(\.name), ["Valid"])
        XCTAssertEqual(result.warnings, [
            "Recipe 1 has no name and was skipped.",
            "Recipe 2 has no name and was skipped."
        ])
    }

    func testInvalidPhotosProduceDeterministicWarningsAndNoReferences() throws {
        let data = try jsonData([[
            "uid": "bad-photos", "name": "Toast", "photo_data": "not-base64",
            "photos": [
                ["data": Data("PNG".utf8).base64EncodedString()],
                ["name": "missing data"]
            ]
        ]])
        let result = try PaprikaImporter.decodeJSON(data, household: household)
        XCTAssertTrue(result.photoDataByHash.isEmpty)
        XCTAssertTrue(result.recipes[0].photos.isEmpty)
        XCTAssertEqual(result.warnings, [
            "Toast: invalid primary JPEG.",
            "Toast: invalid additional JPEG.",
            "Toast: invalid additional JPEG."
        ])
    }

    func testValidPrimaryAndAdditionalPhotosDeduplicateAssetBytesButKeepReferences() throws {
        let jpeg = Data([0xff, 0xd8, 0xff, 0x01, 0xd9])
        let encoded = jpeg.base64EncodedString()
        let result = try PaprikaImporter.decodeJSON(try jsonData([[
            "uid": "photos", "name": "Foto", "photo": "main.jpg", "photo_data": encoded,
            "photos": [["data": encoded, "name": "Nahaufnahme", "filename": "detail.jpg"]]
        ]]), household: household)
        XCTAssertEqual(result.photoDataByHash, [sha256(jpeg): jpeg])
        XCTAssertEqual(result.recipes[0].photos.count, 2)
        XCTAssertEqual(result.recipes[0].photos.map(\.role), [.primary, .additional])
        XCTAssertEqual(result.recipes[0].photos[1].caption, "Nahaufnahme")
    }

    func testCategoriesAreSortedDeduplicatedAndStableAcrossImports() throws {
        let input = try jsonData([
            ["uid": "one", "name": "One", "categories": ["Zebra", "Äpfel", "Zebra"]],
            ["uid": "two", "name": "Two", "categories": ["Äpfel"]]
        ])
        let first = try PaprikaImporter.decodeJSON(input, household: household)
        let second = try PaprikaImporter.decodeJSON(input, household: household)
        XCTAssertEqual(first.categories.map(\.name), ["Äpfel", "Zebra"])
        XCTAssertEqual(first.categories.map(\.id), second.categories.map(\.id))
        XCTAssertEqual(first.recipes[0].categoryIDs.count, 3, "Paprika category membership order and duplicates are preserved")
        XCTAssertEqual(Set(first.recipes[0].categoryIDs).count, 2)
    }

    func testUnknownFieldsArePreservedInOriginalJSON() throws {
        let result = try PaprikaImporter.decodeJSON(try jsonData([[
            "uid": "unknown", "name": "Unbekannt", "future_field": ["nested": 42]
        ]]), household: household)
        let raw = try XCTUnwrap(result.recipes.first?.originalJSON)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: raw) as? [String: Any])
        XCTAssertEqual((object["future_field"] as? [String: Int])?["nested"], 42)
    }

    func testDuplicateExternalIDsMapToTheSameDeterministicIdentity() throws {
        let data = try jsonData([
            ["uid": "duplicate", "name": "First"],
            ["uid": "duplicate", "name": "Second"]
        ])
        let result = try PaprikaImporter.decodeJSON(data, household: household)
        XCTAssertEqual(result.recipes.count, 2)
        XCTAssertEqual(result.recipes[0].id, result.recipes[1].id)
        XCTAssertEqual(result.recipes.map(\.externalID), ["duplicate", "duplicate"])
    }

    func testMissingPaprikaUIDsUseDistinctDeterministicFallbacksAndDoNotCollapse() async throws {
        let data = try jsonData([
            ["name": "First", "ingredients": "1 egg"],
            ["uid": "  ", "name": "Second", "ingredients": "2 eggs"]
        ])
        let firstDecode = try PaprikaImporter.decodeJSON(data, household: household)
        let secondDecode = try PaprikaImporter.decodeJSON(data, household: household)

        XCTAssertEqual(firstDecode.recipes.map(\.externalID), [nil, nil])
        XCTAssertEqual(Set(firstDecode.recipes.map(\.id)).count, 2)
        XCTAssertEqual(firstDecode.recipes.map(\.id), secondDecode.recipes.map(\.id))

        let repository = InMemoryRepository()
        let targetHousehold = try await repository.createHousehold(name: "Import")
        let retargeted = firstDecode.recipes.map { input in
            var recipe = input
            recipe.householdID = targetHousehold.id
            return recipe
        }
        let result = try await repository.importRecipes(retargeted, runID: UUID())
        let savedNames = Set(try await repository.fetchRecipes(query: RecipeQuery()).map(\.name))
        XCTAssertEqual(result, ImportCommitResult(created: 2))
        XCTAssertEqual(savedNames, ["First", "Second"])
    }

    func testJSONLDFindsObjectArrayGraphAndMultipleScripts() throws {
        let html = """
        <script type="application/ld+json">{"@type":"Recipe","name":"Object"}</script>
        <script TYPE='application/ld+json'>[{"@type":["Thing","Recipe"],"name":"Array"}]</script>
        <script type="application/ld+json">{"@graph":[{"@type":"Recipe","name":"Graph"}]}</script>
        """
        let values = try JSONLDRecipeParser.recipes(in: html, householdID: household.id, sourceURL: URL(string: "https://example.com/path")!)
        XCTAssertEqual(values.map(\.recipe.name), ["Object", "Array", "Graph"])
    }

    func testJSONLDSkipsMalformedScriptsNonRecipesAndNamelessRecipes() throws {
        let html = """
        <script type="application/ld+json">{invalid}</script>
        <script type="application/ld+json">{"@type":"Article","name":"No"}</script>
        <script type="application/ld+json">{"@type":"Recipe"}</script>
        """
        XCTAssertTrue(try JSONLDRecipeParser.recipes(in: html, householdID: household.id, sourceURL: URL(string: "https://example.com")!).isEmpty)
    }

    func testJSONLDMapsInstructionShapesYieldAndRelativeImage() throws {
        let html = #"<script type="application/ld+json">{"@type":"Recipe","name":"Shapes","recipeYield":["2","Portionen"],"recipeIngredient":["1 Ei","Salz"],"recipeInstructions":["Start",{"text":"Mix"},{"itemListElement":[{"text":"Bake"}]}],"image":{"url":"../img/a.jpg"}}</script>"#
        let values = try JSONLDRecipeParser.recipes(in: html, householdID: household.id, sourceURL: URL(string: "https://example.com/recipes/one")!)
        let draft = try XCTUnwrap(values.first)
        let recipe = draft.recipe
        XCTAssertEqual(recipe.rawIngredients, "1 Ei\nSalz")
        XCTAssertEqual(recipe.directions, "Start\n\nMix\n\nBake")
        XCTAssertEqual(recipe.servingsText, "2, Portionen")
        XCTAssertTrue(recipe.photos.isEmpty)
        XCTAssertEqual(draft.imageURL?.absoluteString, "https://example.com/img/a.jpg")
    }

    func testRecipeYieldWithEquivalentCountAndServingLabel() throws {
        let html = #"<script type="application/ld+json">{"@type":"Recipe","name":"Toscana","recipeYield":["3","3 Portionen"]}</script>"#
        let drafts = try JSONLDRecipeParser.recipes(in: html, householdID: household.id, sourceURL: URL(string: "https://example.com")!)
        XCTAssertEqual(drafts.first?.recipe.servingsText, "3 Portionen")
        XCTAssertEqual(RecipeYieldText.removingRepeatedCount("3, 3 Portionen"), "3 Portionen")
        for yield in ["3,3 Portionen", "3, 4 Portionen", "3, 3 loaves", "3, 3 Portionen, 1 Auflaufform"] {
            XCTAssertEqual(RecipeYieldText.removingRepeatedCount(yield), yield)
        }
    }

    func testRecipeImageResolvesMatchingGraphNode() throws {
        let source = URL(string: "https://example.com/recipe")!
        let html = """
        <script type="application/ld+json">{"@graph":[
          {"@type":"Recipe","name":"Toscana","image":{"@id":"https://example.com/recipe#primaryimage"}},
          {"@type":"Recipe","name":"Missing","image":{"@id":"#missing"}},
          {"@type":"ImageObject","@id":"#author","url":"/portrait.jpg"},
          {"@type":"ImageObject","@id":"#primaryimage","contentUrl":"/toscana.jpg"}
        ]}</script>
        """
        let drafts = try JSONLDRecipeParser.recipes(in: html, householdID: household.id, sourceURL: source)
        XCTAssertEqual(drafts.map { $0.imageURL?.absoluteString }, ["https://example.com/toscana.jpg", nil])
    }

    func testSingleStructuredStepAndSection() throws {
        for instruction in [#"{"text":"Simmer"}"#, #"{"itemListElement":{"text":"Simmer"}}"#] {
            let html = #"<script type="application/ld+json">{"@type":"Recipe","name":"Soup","recipeInstructions":\#(instruction)}</script>"#
            let drafts = try JSONLDRecipeParser.recipes(in: html, householdID: household.id, sourceURL: URL(string: "https://example.com")!)
            XCTAssertEqual(drafts.first?.recipe.directions, "Simmer")
        }
    }

    func testPlainTextHandlesCRLFUnicodeSectionsAndSource() throws {
        let source = URL(string: "https://example.com/r")!
        let text = "\r\n  Crème brûlée  \r\nEinleitung\r\nZUTATEN:\r\n1 Ei\r\nINSTRUCTIONS:\r\nRühren\r\nNOTES:\r\nKühl stellen"
        let recipe = PlainTextRecipeParser.parse(text, householdID: household.id, sourceURL: source)
        XCTAssertEqual(recipe.name, "Crème brûlée")
        XCTAssertEqual(recipe.rawIngredients, "1 Ei")
        XCTAssertEqual(recipe.directions, "Rühren")
        XCTAssertEqual(recipe.notes, "Einleitung\nKühl stellen")
        XCTAssertEqual(recipe.sourceURL, source)
    }

    func testPlainTextEmptyInputUsesFallbackName() {
        let recipe = PlainTextRecipeParser.parse(" \n\t\n", householdID: household.id)
        XCTAssertEqual(recipe.name, "Importiertes Rezept")
        XCTAssertTrue(recipe.rawIngredients.isEmpty)
        XCTAssertTrue(recipe.directions.isEmpty)
    }

    func testClipboardRejectsEmptyOversizedAndPrivateNetworkInputsWithoutNetwork() async throws {
        let service = ClipboardImportService()
        for input in ["", "   \n", "http://localhost/recipe", "http://127.0.0.1/x", "http://10.0.0.1/x", "http://172.16.0.1/x", "http://192.168.1.2/x", "http://printer.local/x", "http://[::1]/x", "http://[fc00::1]/x", "http://[fe80::1]/x", "http://[::ffff:127.0.0.1]/x"] {
            do {
                _ = try await service.prepare(input, householdID: household.id)
                XCTFail("Expected rejection for \(input)")
            } catch let error as DomainError {
                XCTAssertNotNil(error.errorDescription)
            }
        }
        await XCTAssertThrowsErrorAsync(try await service.prepare(String(repeating: "x", count: 100_001), householdID: household.id))
    }

    func testPrivateNetworkBlocksAreTypedAndExplainTheHost() async {
        let service = ClipboardImportService()
        do {
            _ = try await service.prepare("http://192.168.4.2/recipe", householdID: household.id)
            XCTFail("Expected a private-network rejection")
        } catch let error as DomainError {
            XCTAssertEqual(error, .privateNetworkURL("192.168.4.2"))
            XCTAssertTrue(error.localizedDescription.contains("publicly reachable"))
        } catch {
            XCTFail("Unexpected error: \(error)")
        }

        do {
            _ = try await service.previewImageData(from: URL(string: "http://[::1]/image.jpg")!)
            XCTFail("Expected preview fetching to use the same private-network policy")
        } catch let error as DomainError {
            XCTAssertEqual(error, .privateNetworkURL("::1"))
        } catch {
            XCTFail("Unexpected preview error: \(error)")
        }
    }

    func testPublicAddressPolicyRejectsNonPublicIPv4AndIPv6Ranges() {
        for host in ["0.0.0.0", "100.64.0.1", "169.254.1.1", "198.18.0.1", "203.0.113.1",
                     "::", "::1", "fc00::1", "fe80::1", "ff02::1", "2001:db8::1", "::ffff:10.0.0.1",
                     "2002:0a00:0001::", "2001:0000:4136:e378:8000:63bf:f5ff:fffe",
                     "64:ff9b::10.0.0.1"] {
            XCTAssertEqual(PublicNetworkPolicy.isPublicLiteral(host), false, host)
        }
        XCTAssertEqual(PublicNetworkPolicy.isPublicLiteral("8.8.8.8"), true)
        XCTAssertEqual(PublicNetworkPolicy.isPublicLiteral("2606:4700:4700::1111"), true)
        XCTAssertEqual(PublicNetworkPolicy.isPublicLiteral("64:ff9b::8.8.8.8"), true)
    }

    func testArchiveRejectsShortMissingEndAndEmptyArchives() throws {
        XCTAssertThrowsError(try PaprikaArchiveImporter.decode(Data(), household: household))
        XCTAssertThrowsError(try PaprikaArchiveImporter.decode(Data(repeating: 0, count: 22), household: household))
        XCTAssertThrowsError(try PaprikaArchiveImporter.decode(makeZIP(entries: []), household: household)) { error in
            XCTAssertEqual((error as? DomainError)?.errorDescription, "Archive contains no Paprika recipes.")
        }
    }

    func testArchiveIgnoresUnrelatedFilesAndRequiresRecipeEntry() throws {
        let archive = makeZIP(entries: [.init(name: "notes.txt", payload: Data("hello".utf8))])
        XCTAssertThrowsError(try PaprikaArchiveImporter.decode(archive, household: household))
    }

    func testArchiveRejectsNonGzipRecipeAndMalformedGzip() throws {
        let plain = makeZIP(entries: [.init(name: "one.paprikarecipe", payload: Data("{}".utf8))])
        XCTAssertThrowsError(try PaprikaArchiveImporter.decode(plain, household: household)) { error in
            XCTAssertEqual((error as? DomainError)?.errorDescription, "Recipe entry is not gzip data.")
        }
        let malformed = makeZIP(entries: [.init(name: "one.paprikarecipe", payload: Data([0x1f, 0x8b, 8] + Array(repeating: 0, count: 15)))])
        XCTAssertThrowsError(try PaprikaArchiveImporter.decode(malformed, household: household))
    }

    func testArchiveRejectsUnsupportedZIPCompressionAndTruncation() throws {
        let unsupported = makeZIP(entries: [.init(name: "one.paprikarecipe", payload: Data([1, 2, 3]), method: 99)])
        XCTAssertThrowsError(try PaprikaArchiveImporter.decode(unsupported, household: household)) { error in
            XCTAssertEqual((error as? DomainError)?.errorDescription, "ZIP compression method 99 is not supported.")
        }
        var truncated = makeZIP(entries: [.init(name: "one.paprikarecipe", payload: Data([1, 2, 3]))])
        truncated.removeSubrange(10..<13)
        XCTAssertThrowsError(try PaprikaArchiveImporter.decode(truncated, household: household))
    }

    func testArchiveRejectsAdvertisedEntryAndGzipExpansionLimitsBeforeAllocation() throws {
        let advertised = makeZIP(entries: [.init(name: "large.paprikarecipe", payload: Data(), advertisedUncompressedSize: 5_000_001)])
        XCTAssertThrowsError(try PaprikaArchiveImporter.decode(advertised, household: household)) { error in
            XCTAssertEqual((error as? DomainError)?.errorDescription, "A recipe entry exceeds 5 MB.")
        }
        var gzip = Data([0x1f, 0x8b, 8, 0, 0, 0, 0, 0, 0, 255])
        gzip.append(contentsOf: [0, 0, 0, 0])
        gzip.appendLittleEndian(UInt32(0))
        gzip.appendLittleEndian(UInt32(5_000_001))
        let bomb = makeZIP(entries: [.init(name: "bomb.paprikarecipe", payload: gzip)])
        XCTAssertThrowsError(try PaprikaArchiveImporter.decode(bomb, household: household)) { error in
            XCTAssertEqual((error as? DomainError)?.errorDescription, "Recipe expands beyond the size limit.")
        }
    }

    func testArchiveRejectsMoreThanTenThousandEntries() throws {
        let entries = (0...10_000).map { SyntheticZIPEntry(name: "file-\($0).txt", payload: Data()) }
        XCTAssertThrowsError(try PaprikaArchiveImporter.decode(makeZIP(entries: entries), household: household)) { error in
            XCTAssertEqual((error as? DomainError)?.errorDescription, "Archive contains too many entries.")
        }
    }

    func testArchiveRejectsInvalidJSONInsideValidGzip() throws {
        let archive = makeZIP(entries: [.init(name: "bad.paprikarecipe", payload: try gzip(Data("not json".utf8)))])
        XCTAssertThrowsError(try PaprikaArchiveImporter.decode(archive, household: household))
    }

    func testArchiveImportsSyntheticRecipeAndTraversalNameWithoutWritingFiles() throws {
        let json = try JSONSerialization.data(withJSONObject: ["uid": "zip", "name": "Synthetic", "ingredients": "Salt"])
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("romanesco-escape-\(UUID().uuidString)")
        let traversal = "../../../../tmp/\(temp.lastPathComponent).paprikarecipe"
        let archive = makeZIP(entries: [.init(name: traversal, payload: try gzip(json))])
        let result = try PaprikaArchiveImporter.decode(archive, household: household)
        XCTAssertEqual(result.recipes.map(\.name), ["Synthetic"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: temp.path), "Archive names must never be written to disk")
    }

    func testArchiveChargesExpandedJSONAgainstCombinedBudget() throws {
        let json = try jsonData(["name": "Soup", "notes": String(repeating: "a", count: 4000)])
        let payload = try gzip(json)
        let archive = makeZIP(entries: [.init(name: "a.paprikarecipe", payload: payload),
                                        .init(name: "b.paprikarecipe", payload: payload)])
        XCTAssertLessThan(payload.count * 2, json.count)
        XCTAssertThrowsError(try PaprikaArchiveImporter.decode(archive, household: household, expandedLimit: json.count))
        XCTAssertEqual(try PaprikaArchiveImporter.decode(archive, household: household, expandedLimit: json.count * 2).recipes.count, 2)
    }

    private func jsonData(_ value: Any) throws -> Data { try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]) }
}

private struct SyntheticZIPEntry {
    var name: String
    var payload: Data
    var method: UInt16 = 0
    var advertisedUncompressedSize: Int? = nil
}

private func makeZIP(entries: [SyntheticZIPEntry]) -> Data {
    var archive = Data()
    var central = Data()
    for entry in entries {
        let name = Data(entry.name.utf8)
        let offset = archive.count
        archive.appendLittleEndian(UInt32(0x04034b50))
        archive.appendLittleEndian(UInt16(20)); archive.appendLittleEndian(UInt16(0)); archive.appendLittleEndian(entry.method)
        archive.appendLittleEndian(UInt16(0)); archive.appendLittleEndian(UInt16(0)); archive.appendLittleEndian(UInt32(0))
        archive.appendLittleEndian(UInt32(entry.payload.count))
        archive.appendLittleEndian(UInt32(entry.advertisedUncompressedSize ?? entry.payload.count))
        archive.appendLittleEndian(UInt16(name.count)); archive.appendLittleEndian(UInt16(0))
        archive.append(name); archive.append(entry.payload)

        central.appendLittleEndian(UInt32(0x02014b50))
        central.appendLittleEndian(UInt16(20)); central.appendLittleEndian(UInt16(20)); central.appendLittleEndian(UInt16(0)); central.appendLittleEndian(entry.method)
        central.appendLittleEndian(UInt16(0)); central.appendLittleEndian(UInt16(0)); central.appendLittleEndian(UInt32(0))
        central.appendLittleEndian(UInt32(entry.payload.count))
        central.appendLittleEndian(UInt32(entry.advertisedUncompressedSize ?? entry.payload.count))
        central.appendLittleEndian(UInt16(name.count)); central.appendLittleEndian(UInt16(0)); central.appendLittleEndian(UInt16(0))
        central.appendLittleEndian(UInt16(0)); central.appendLittleEndian(UInt16(0)); central.appendLittleEndian(UInt32(0)); central.appendLittleEndian(UInt32(offset))
        central.append(name)
    }
    let centralOffset = archive.count
    archive.append(central)
    archive.appendLittleEndian(UInt32(0x06054b50)); archive.appendLittleEndian(UInt16(0)); archive.appendLittleEndian(UInt16(0))
    archive.appendLittleEndian(UInt16(entries.count)); archive.appendLittleEndian(UInt16(entries.count))
    archive.appendLittleEndian(UInt32(central.count)); archive.appendLittleEndian(UInt32(centralOffset)); archive.appendLittleEndian(UInt16(0))
    return archive
}

private func gzip(_ input: Data) throws -> Data {
    let capacity = max(128, input.count * 2 + 64)
    var compressed = Data(count: capacity)
    let written = compressed.withUnsafeMutableBytes { destination in
        input.withUnsafeBytes { source in
            compression_encode_buffer(destination.bindMemory(to: UInt8.self).baseAddress!, capacity,
                                      source.bindMemory(to: UInt8.self).baseAddress!, input.count, nil, COMPRESSION_ZLIB)
        }
    }
    guard written > 0 else { throw DomainError.storage("Synthetic gzip compression failed") }
    compressed.count = written
    var result = Data([0x1f, 0x8b, 8, 0, 0, 0, 0, 0, 0, 255])
    result.append(compressed)
    result.appendLittleEndian(UInt32(0)) // CRC is deliberately ignored by the importer.
    result.appendLittleEndian(UInt32(input.count))
    return result
}

private extension Data {
    mutating func appendLittleEndian<T: FixedWidthInteger>(_ value: T) {
        var little = value.littleEndian
        Swift.withUnsafeBytes(of: &little) { append(contentsOf: $0) }
    }
}

private func XCTAssertThrowsErrorAsync<T>(_ expression: @autoclosure () async throws -> T,
                                          file: StaticString = #filePath, line: UInt = #line) async {
    do { _ = try await expression(); XCTFail("Expected error", file: file, line: line) }
    catch { }
}
