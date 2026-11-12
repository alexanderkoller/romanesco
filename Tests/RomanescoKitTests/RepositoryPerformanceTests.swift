import Darwin
import Foundation
import XCTest
@testable import RomanescoKit

final class RepositoryPerformanceTests: XCTestCase {
    func testPrivateLibraryLocalStoreMeetsPrototypeLatencyTargetsWhenPresent() async throws {
        guard let archiveURL = privateArchiveURL() else {
            throw XCTSkip("Private Paprika archive is not available in this checkout.")
        }
        let household = Household(name: "Performance")
        let library = try PaprikaArchiveImporter.decode(Data(contentsOf: archiveURL), household: household)
        XCTAssertEqual(library.recipes.count, 496)

        var state = StoreState.empty(deviceID: UUID())
        state.household = household
        for category in library.categories { _ = try state.saveCategory(category) }
        _ = try state.importRecipes(library.recipes, runID: UUID())

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("store.sqlite")
        let seedRepository = try LocalRepository(fileURL: file)
        var portable = try state.portableExport()
        portable.assets = library.photoDataByHash
        try await seedRepository.restoreHousehold(portable)
        await seedRepository.closeSQLiteForTesting()

        let openStart = ContinuousClock.now
        let repository = try LocalRepository(fileURL: file)
        let initialOpenSeconds = seconds(since: openStart)
        let warmOpenStart = ContinuousClock.now
        _ = try LocalRepository(fileURL: file)
        let warmOpenSeconds = seconds(since: warmOpenStart)
        try await repository.sqliteCheckpoint()
        let writeStart = ContinuousClock.now
        _ = try await repository.addManualShoppingItem("1 l Milch")
        let writeSeconds = seconds(since: writeStart)
        let fileBytes = try FileManager.default.attributesOfItem(atPath: file.path)[.size] as? NSNumber
        let walURL = URL(fileURLWithPath: file.path + "-wal")
        let walBytes = (try? FileManager.default.attributesOfItem(atPath: walURL.path)[.size] as? NSNumber) ?? 0

        let byteCount = fileBytes?.intValue ?? .max
        print("ROMANESCO_PERF recipes=\(library.recipes.count) storeBytes=\(byteCount) walBytes=\(walBytes) initialOpenSeconds=\(initialOpenSeconds) warmOpenSeconds=\(warmOpenSeconds) writeSeconds=\(writeSeconds)")
        XCTAssertLessThan(walBytes.intValue, 1_000_000, "A small mutation must write changed pages, not rewrite the complete recipe library.")
        if ProcessInfo.processInfo.environment["ROMANESCO_ENFORCE_PERFORMANCE"] == "1" {
            XCTAssertLessThan(warmOpenSeconds, 0.5, "The durable library should be decoded before the 500 ms warm-display budget.")
            XCTAssertLessThan(writeSeconds, 0.1, "A local shopping mutation should fit the 100 ms interaction budget.")
        }
    }

    func testPrivateLibraryPortableBackupPerformanceAndIntegrityWhenPresent() async throws {
        guard let archiveURL = privateArchiveURL() else {
            throw XCTSkip("Private Paprika archive is not available in this checkout.")
        }
        let household = Household(name: "Backup performance")
        let library = try PaprikaArchiveImporter.decode(Data(contentsOf: archiveURL), household: household)
        XCTAssertEqual(library.recipes.count, 496)
        XCTAssertEqual(library.recipes.flatMap(\.photos).count, 379)

        var state = StoreState.empty(deviceID: UUID())
        state.household = household
        _ = try state.importLibrary(recipes: library.recipes, categories: library.categories, runID: UUID())
        let source = InMemoryRepository(seed: state)
        _ = try await source.saveAisleOrder(Array(Aisle.defaultOrder.reversed()))
        _ = try await source.saveMeasurementDecision(CupWeightDecision(
            ingredientIdentity: "mehl", kind: .corrected, gramsPerCup: 123, profileID: "test"
        ))

        var portable = try await source.exportHousehold()
        portable.assets = library.photoDataByHash
        let baselineResident = residentBytes()
        let baselineHighWater = highWaterResidentBytes()

        let encodeStart = ContinuousClock.now
        let encoded = try PortableHouseholdCodec.encode(portable)
        let encodeSeconds = seconds(since: encodeStart)
        let afterEncodeResident = residentBytes()

        let decodeStart = ContinuousClock.now
        let decoded = try PortableHouseholdCodec.decode(encoded)
        let decodeSeconds = seconds(since: decodeStart)
        let afterDecodeResident = residentBytes()

        let restoreStart = ContinuousClock.now
        let target = InMemoryRepository()
        try await target.restoreHousehold(decoded)
        let restored = try await target.exportHousehold()
        let restoreSeconds = seconds(since: restoreStart)
        let afterRestoreResident = residentBytes()
        let finalHighWater = highWaterResidentBytes()

        XCTAssertEqual(restored.recipes.count, 496)
        XCTAssertEqual(restored.categories.count, portable.categories.count)
        XCTAssertEqual(restored.aisleOrder, portable.aisleOrder)
        XCTAssertEqual(restored.measurementDecisions, portable.measurementDecisions)
        XCTAssertEqual(decoded.assets.count, library.photoDataByHash.count)
        XCTAssertEqual(Set(decoded.assets.keys), Set(library.photoDataByHash.keys))
        XCTAssertEqual(decoded.assets, library.photoDataByHash)
        XCTAssertEqual(restored.recipes.compactMap(\.originalJSON).count, 496)

        let observedResident = max(baselineResident, afterEncodeResident, afterDecodeResident, afterRestoreResident)
        let observedGrowth = observedResident > baselineResident ? observedResident - baselineResident : 0
        let highWaterGrowth = finalHighWater > baselineHighWater ? finalHighWater - baselineHighWater : 0
        print("ROMANESCO_BACKUP_PERF recipes=\(portable.recipes.count) assets=\(portable.assets.count) bytes=\(encoded.count) encodeSeconds=\(encodeSeconds) decodeSeconds=\(decodeSeconds) restoreSeconds=\(restoreSeconds) observedResidentGrowthBytes=\(observedGrowth) processHighWaterGrowthBytes=\(highWaterGrowth) processHighWaterBytes=\(finalHighWater)")

        if ProcessInfo.processInfo.environment["ROMANESCO_ENFORCE_PERFORMANCE"] == "1" {
            XCTAssertLessThan(encodeSeconds, 5)
            XCTAssertLessThan(decodeSeconds, 5)
            XCTAssertLessThan(restoreSeconds, 5)
            XCTAssertLessThan(encoded.count, 250_000_000)
            XCTAssertLessThan(observedGrowth, 1_000_000_000)
        }
    }

    private func privateArchiveURL() -> URL? {
        let manager = FileManager.default
        let name = "Export 2026-11-08 18.07.32 Alle Rezepte.paprikarecipes"
        let current = URL(fileURLWithPath: manager.currentDirectoryPath, isDirectory: true)
        let candidates = [
            current.appendingPathComponent(name),
            current.deletingLastPathComponent().appendingPathComponent(name)
        ]
        return candidates.first { manager.fileExists(atPath: $0.path) }
    }

    private func seconds(since start: ContinuousClock.Instant) -> Double {
        let components = start.duration(to: .now).components
        return Double(components.seconds) + Double(components.attoseconds) / 1e18
    }

    private func residentBytes() -> UInt64 {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? UInt64(info.resident_size) : 0
    }

    private func highWaterResidentBytes() -> UInt64 {
        var usage = rusage()
        guard getrusage(RUSAGE_SELF, &usage) == 0 else { return 0 }
        return UInt64(max(0, usage.ru_maxrss))
    }
}
