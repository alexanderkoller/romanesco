import Foundation
import Testing
@testable import RomanescoKit

@Suite("Application storage directory")
struct ApplicationStorageDirectoryTests {
    @Test("Application data uses the Romanesco directory")
    func createsRomanescoDirectory() throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("RomanescoStorage-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let directory = try ApplicationStorageDirectory.root(in: base)

        #expect(directory.lastPathComponent == "Romanesco")
        #expect(FileManager.default.fileExists(atPath: directory.path))
    }
}
