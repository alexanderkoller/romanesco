import Foundation

enum ApplicationStorageDirectory {
    static let currentName = "Romanesco"

    static func applicationSupportRoot(fileManager: FileManager = .default) throws -> URL {
        let base = try fileManager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        return try root(in: base, fileManager: fileManager)
    }

    static func root(in base: URL, fileManager: FileManager = .default) throws -> URL {
        let current = base.appendingPathComponent(currentName, isDirectory: true)
        try fileManager.createDirectory(at: current, withIntermediateDirectories: true)
        return current
    }
}
