import CoreGraphics
import CryptoKit
import ImageIO
import XCTest
@testable import RomanescoKit

final class HouseholdRecoveryArchiveStoreTests: XCTestCase {
    func testArchiveRoundTripPersistsAssetsAndSummaryAcrossStoreRestart() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let archiveID = UUID(uuidString: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA")!
        let createdAt = Date(timeIntervalSince1970: 1_700_000_000)
        let portable = try await makePortableHouseholdWithPhoto()

        let first = try HouseholdRecoveryArchiveStore(directory: directory)
        let summary = try await first.save(portable, id: archiveID, createdAt: createdAt)

        XCTAssertEqual(summary.id, archiveID)
        XCTAssertEqual(summary.householdName, "Recovery Kitchen")
        XCTAssertEqual(summary.recipeCount, 1)
        XCTAssertEqual(summary.assetCount, 1)
        XCTAssertGreaterThan(summary.encodedByteCount, 0)

        let reopened = try HouseholdRecoveryArchiveStore(directory: directory)
        let loaded = try await reopened.load(id: archiveID)
        let summaries = try await reopened.summaries()
        let loadedData = try PortableHouseholdCodec.encode(loaded)
        let originalData = try PortableHouseholdCodec.encode(portable)
        XCTAssertEqual(loadedData, originalData)
        XCTAssertEqual(summaries, [summary])
    }

    func testInvalidPortableArchiveIsRejectedWithoutLeavingAListing() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        var portable = try await makePortableHouseholdWithPhoto()
        portable.assets.removeAll()
        let store = try HouseholdRecoveryArchiveStore(directory: directory)

        do {
            _ = try await store.save(portable)
            XCTFail("A backup missing referenced photo bytes must be rejected")
        } catch {
            let summaries = try await store.summaries()
            XCTAssertTrue(summaries.isEmpty)
        }
    }

    func testRemoveIsIdempotent() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try HouseholdRecoveryArchiveStore(directory: directory)
        let summary = try await store.save(try await makePortableHouseholdWithPhoto())

        try await store.remove(id: summary.id)
        try await store.remove(id: summary.id)
        let summaries = try await store.summaries()
        XCTAssertTrue(summaries.isEmpty)
        do {
            _ = try await store.load(id: summary.id)
            XCTFail("Removed recovery archive must not load")
        } catch let error as DomainError {
            XCTAssertEqual(error, .notFound)
        }
    }

    private func makePortableHouseholdWithPhoto() async throws -> PortableHousehold {
        let repository = InMemoryRepository()
        let household = try await repository.createHousehold(name: "Recovery Kitchen")
        let jpeg = try validJPEG()
        let hash = SHA256.hash(data: jpeg).map { String(format: "%02x", $0) }.joined()
        _ = try await repository.saveRecipe(
            Recipe(
                householdID: household.id,
                name: "Saved Recipe",
                photos: [PhotoReference(assetHash: hash, role: .primary)]
            ),
            expectedRevision: nil
        )
        var portable = try await repository.exportHousehold()
        portable.assets[hash] = jpeg
        return portable
    }

    private func validJPEG() throws -> Data {
        let pixels = Data([255, 0, 0, 255])
        let provider = try XCTUnwrap(CGDataProvider(data: pixels as CFData))
        let image = try XCTUnwrap(CGImage(
            width: 1, height: 1, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
        ))
        let output = NSMutableData()
        let destination = try XCTUnwrap(
            CGImageDestinationCreateWithData(output, "public.jpeg" as CFString, 1, nil)
        )
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return output as Data
    }

    private func temporaryDirectory() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("Romanesco-Recovery-\(UUID().uuidString)", isDirectory: true)
    }
}
