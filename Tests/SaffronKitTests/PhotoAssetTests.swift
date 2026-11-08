import XCTest
@testable import SaffronKit

final class PhotoAssetTests: XCTestCase {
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
