import Foundation

public struct HouseholdRecoveryArchiveSummary: Codable, Equatable, Identifiable, Sendable {
    public let id: EntityID
    public let createdAt: Date
    public let householdID: EntityID
    public let householdName: String
    public let recipeCount: Int
    public let categoryCount: Int
    public let shoppingItemCount: Int
    public let mealCount: Int
    public let assetCount: Int
    public let encodedByteCount: Int

    public init(id: EntityID, createdAt: Date, portable: PortableHousehold, encodedByteCount: Int) {
        self.id = id
        self.createdAt = createdAt
        householdID = portable.household.id
        householdName = portable.household.name
        recipeCount = portable.recipes.count
        categoryCount = portable.categories.count
        shoppingItemCount = portable.shoppingItems.count
        mealCount = portable.meals.count
        assetCount = portable.assets.count
        self.encodedByteCount = encodedByteCount
    }
}

public actor HouseholdRecoveryArchiveStore {
    private static let archiveFilename = "collection.romanesco"
    private static let summaryFilename = "summary.json"
    private static let maximumEncodedBytes = 256 * 1_024 * 1_024
    private let directory: URL

    public init(directory: URL) throws {
        self.directory = directory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    public static func applicationStore(storeIdentifier: String? = nil) throws -> HouseholdRecoveryArchiveStore {
        let root = try ApplicationStorageDirectory.applicationSupportRoot()
        let directory: URL
        if let storeIdentifier {
            let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
            let sanitized = String(storeIdentifier.unicodeScalars.map {
                allowed.contains($0) ? Character(String($0)) : "-"
            })
            guard !sanitized.isEmpty, sanitized.count <= 100 else {
                throw DomainError.validation("Invalid recovery archive store identifier.")
            }
            directory = root.appendingPathComponent("UITests", isDirectory: true)
                .appendingPathComponent(sanitized, isDirectory: true)
                .appendingPathComponent("RecoveryArchives", isDirectory: true)
        } else {
            directory = root.appendingPathComponent("RecoveryArchives", isDirectory: true)
        }
        return try HouseholdRecoveryArchiveStore(directory: directory)
    }

    @discardableResult
    public func save(
        _ portable: PortableHousehold,
        id: EntityID = EntityID(),
        createdAt: Date = Date()
    ) throws -> HouseholdRecoveryArchiveSummary {
        let data = try PortableHouseholdCodec.encode(portable)
        guard data.count <= Self.maximumEncodedBytes else {
            throw DomainError.validation("The recovery archive is too large to store safely.")
        }
        let validated = try PortableHouseholdCodec.decode(data)
        let summary = HouseholdRecoveryArchiveSummary(
            id: id,
            createdAt: createdAt,
            portable: validated,
            encodedByteCount: data.count
        )
        let manager = FileManager.default
        let destination = archiveDirectory(for: id)
        guard !manager.fileExists(atPath: destination.path) else {
            throw DomainError.conflict
        }
        let staging = directory.appendingPathComponent(".staging-\(id.uuidString.lowercased())-\(UUID().uuidString)",
                                                       isDirectory: true)
        try manager.createDirectory(at: staging, withIntermediateDirectories: false)
        do {
            try data.write(to: staging.appendingPathComponent(Self.archiveFilename), options: .atomic)
            try JSONEncoder().encode(summary)
                .write(to: staging.appendingPathComponent(Self.summaryFilename), options: .atomic)
            try manager.moveItem(at: staging, to: destination)
            return summary
        } catch {
            try? manager.removeItem(at: staging)
            throw error
        }
    }

    public func load(id: EntityID) throws -> PortableHousehold {
        let url = archiveDirectory(for: id).appendingPathComponent(Self.archiveFilename)
        guard FileManager.default.fileExists(atPath: url.path) else { throw DomainError.notFound }
        let data = try Data(contentsOf: url)
        guard data.count <= Self.maximumEncodedBytes else {
            throw DomainError.validation("The recovery archive is too large to load safely.")
        }
        return try PortableHouseholdCodec.decode(data)
    }

    public func summaries() throws -> [HouseholdRecoveryArchiveSummary] {
        let manager = FileManager.default
        let urls = try manager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )
        return try urls.compactMap { url in
            guard (try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { return nil }
            let summaryURL = url.appendingPathComponent(Self.summaryFilename)
            let archiveURL = url.appendingPathComponent(Self.archiveFilename)
            guard manager.fileExists(atPath: summaryURL.path), manager.fileExists(atPath: archiveURL.path) else {
                return nil
            }
            return try JSONDecoder().decode(HouseholdRecoveryArchiveSummary.self, from: Data(contentsOf: summaryURL))
        }.sorted { $0.createdAt > $1.createdAt }
    }

    public func remove(id: EntityID) throws {
        let url = archiveDirectory(for: id)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        try FileManager.default.removeItem(at: url)
    }

    private func archiveDirectory(for id: EntityID) -> URL {
        directory.appendingPathComponent(id.uuidString.lowercased(), isDirectory: true)
    }
}
