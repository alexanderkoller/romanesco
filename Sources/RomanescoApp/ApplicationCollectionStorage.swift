import Foundation
import RomanescoKit

/// Switching a collection selects a fully prepared store in a single local write.
/// Keeping the previous directory intact also keeps device-only data recoverable.
struct ApplicationCollectionStorage: Codable, Equatable, Sendable {
    enum Format: String, Codable, Sendable { case sqlite, coreData }
    var format: Format
    var generation: UUID?
    var route: HouseholdCloudRoute?

    struct Services: Sendable {
        let recipes: any RecipeRepository
        let photos: any PhotoAssetStore
    }

    private func root(identifier: String?) throws -> URL {
        var root = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                               appropriateFor: nil, create: true).appendingPathComponent("Romanesco")
        if let identifier {
            let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
            let name = String(identifier.unicodeScalars.map { allowed.contains($0) ? Character(String($0)) : "-" })
            guard !name.isEmpty, name.count <= 100 else { throw DomainError.validation("Invalid UI test store identifier.") }
            root = root.appendingPathComponent("UITests").appendingPathComponent(name)
        }
        if let generation {
            root = root.appendingPathComponent("Collections").appendingPathComponent(generation.uuidString)
        }
        return root
    }

    static func selectionURL(identifier: String?, environment: String) throws -> URL {
        let root = try Self(format: .coreData).root(identifier: identifier)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root.appendingPathComponent("active-store-\(environment).json")
    }

    func legacyURL(identifier: String?) throws -> URL {
        try root(identifier: identifier).appendingPathComponent("store-v2.sqlite")
    }

    func open(identifier: String?, reset: Bool = false, importing legacyURL: URL? = nil,
              mustExist: Bool = false) throws -> Services {
        if format == .sqlite, mustExist,
           !FileManager.default.fileExists(atPath: try self.legacyURL(identifier: identifier).path) {
            throw DomainError.storage("The selected collection database is missing.")
        }
        switch (format, generation) {
        case (.coreData, nil):
            let store = try CoreDataRecipeRepository.applicationRepository(storeIdentifier: identifier, reset: reset, mustExist: mustExist)
            return Services(recipes: store, photos: store)
        case (.sqlite, nil):
            return try Services(recipes: LocalRepository.applicationRepository(storeIdentifier: identifier, reset: reset),
                                photos: FilePhotoAssetStore.applicationStore(storeIdentifier: identifier, reset: reset))
        case (.coreData, .some):
            let directory = try root(identifier: identifier)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let store = try CoreDataRecipeRepository(storeURL: directory.appendingPathComponent("collection.sqlite"),
                                                     legacyURL: legacyURL, mustExist: mustExist)
            return Services(recipes: store, photos: store)
        case (.sqlite, .some):
            let directory = try root(identifier: identifier)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            return try Services(recipes: LocalRepository(fileURL: directory.appendingPathComponent("store-v2.sqlite")),
                                photos: FilePhotoAssetStore(directory: directory.appendingPathComponent("Assets")))
        }
    }
}
