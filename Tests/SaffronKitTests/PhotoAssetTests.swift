import XCTest
@testable import SaffronKit

final class PhotoAssetTests: XCTestCase {
    func testApplicationStoresAreIsolatedByIdentifierAndResetOnlyTheirOwnAssets() async throws {
        let firstID = "photo-test-\(UUID().uuidString)"
        let secondID = "photo-test-\(UUID().uuidString)"
        let first = try FilePhotoAssetStore.applicationStore(storeIdentifier: firstID, reset: true)
        let second = try FilePhotoAssetStore.applicationStore(storeIdentifier: secondID, reset: true)
        let jpeg = try makeTestJPEG()
        let hash = try await first.saveJPEG(jpeg)
        let firstValue = try await first.data(for: hash)
        let secondValue = try await second.data(for: hash)

        XCTAssertEqual(firstValue, jpeg)
        XCTAssertNil(secondValue)

        let resetFirst = try FilePhotoAssetStore.applicationStore(storeIdentifier: firstID, reset: true)
        let resetValue = try await resetFirst.data(for: hash)
        XCTAssertNil(resetValue)
    }

    func testFileStoreUsesStableContentHashAndRoundTripsJPEG() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try FilePhotoAssetStore(directory: directory)
        let jpeg = try makeTestJPEG()

        let first = try await store.saveJPEG(jpeg)
        let second = try await store.saveJPEG(jpeg)
        let restored = try await store.data(for: first)

        XCTAssertEqual(first, second)
        XCTAssertEqual(restored, jpeg)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil).count, 1)
    }

    func testMemoryStoreRejectsNonJPEGData() async throws {
        let store = InMemoryPhotoAssetStore()
        do {
            _ = try await store.saveJPEG(Data("not an image".utf8))
            XCTFail("Expected invalid image data to be rejected")
        } catch let error as DomainError {
            guard case .validation = error else { return XCTFail("Unexpected domain error: \(error)") }
        }
    }

    func testMissingHashReturnsNil() async throws {
        let store = InMemoryPhotoAssetStore()
        let value = try await store.data(for: "missing")
        XCTAssertNil(value)
    }
}
