import CryptoKit
import Foundation
import ImageIO

public protocol PhotoAssetStore: Sendable {
    func saveJPEG(_ data: Data) async throws -> String
    func saveJPEGBatch(_ assets: [String: Data]) async throws
    func existingHashes(_ hashes: Set<String>) async throws -> Set<String>
    func data(for hash: String) async throws -> Data?
    func removeAll() async throws
}

public func validateJPEGData(_ data: Data) throws {
    guard let source = CGImageSourceCreateWithData(data as CFData, nil),
          CGImageSourceGetCount(source) > 0,
          (CGImageSourceGetType(source) as String?) == "public.jpeg",
          CGImageSourceCreateImageAtIndex(source, 0, nil) != nil
    else { throw DomainError.validation("Selected image is not a valid JPEG.") }
}

public extension PhotoAssetStore {
    /// Repairs only absent content-addressed assets, using a staged replica first.
    func recoverMissingJPEGs(_ hashes: Set<String>, householdID: EntityID,
                             replica: (any PhotoAssetStore)?, cloud: (any CloudPhotoAssetTransport)?) async throws -> Set<String> {
        let absent = try await hashes.subtracting(existingHashes(hashes)).sorted()
        var unavailable = Set<String>()
        for start in stride(from: 0, to: absent.count, by: 8) {
            let batch = Set(absent[start..<min(start + 8, absent.count)])
            var recovered: [String: Data] = [:]
            for hash in batch { recovered[hash] = try await replica?.data(for: hash) }
            let remaining = batch.subtracting(recovered.keys)
            if let cloud, !remaining.isEmpty {
                let downloads = try await cloud.downloadJPEGs(hashes: remaining, householdID: householdID)
                for hash in remaining { recovered[hash] = downloads[hash] }
            }
            if !recovered.isEmpty { try await saveJPEGBatch(recovered) }
            unavailable.formUnion(batch.subtracting(recovered.keys))
        }
        return unavailable
    }

    func saveJPEGBatch(_ assets: [String: Data]) async throws {
        for (expectedHash, data) in assets {
            try validateJPEGData(data)
            guard sha256Asset(data) == expectedHash else { throw DomainError.validation("A photo failed its integrity check.") }
        }
        for (_, data) in assets { _ = try await saveJPEG(data) }
    }
}

private func sha256Asset(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
}

public actor FilePhotoAssetStore: PhotoAssetStore {
    private let directory: URL
    public init(directory: URL) throws {
        self.directory = directory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }
    public static func applicationStore(storeIdentifier: String? = nil, reset: Bool = false) throws -> FilePhotoAssetStore {
        let root = try ApplicationStorageDirectory.applicationSupportRoot()
        let directory: URL
        if let storeIdentifier {
            let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
            let sanitized = String(storeIdentifier.unicodeScalars.map { allowed.contains($0) ? Character(String($0)) : "-" })
            guard !sanitized.isEmpty, sanitized.count <= 100 else {
                throw DomainError.validation("Invalid UI test store identifier.")
            }
            directory = root.appendingPathComponent("UITests", isDirectory: true)
                .appendingPathComponent(sanitized, isDirectory: true)
                .appendingPathComponent("Assets", isDirectory: true)
        } else {
            directory = root.appendingPathComponent("Assets", isDirectory: true)
        }
        if reset, FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.removeItem(at: directory)
        }
        return try FilePhotoAssetStore(directory: directory)
    }
    public func saveJPEG(_ data: Data) async throws -> String {
        try validateJPEGData(data)
        let hash = sha256Asset(data)
        let url = directory.appendingPathComponent("\(hash).jpg")
        if !FileManager.default.fileExists(atPath: url.path) { try data.write(to: url, options: .atomic) }
        return hash
    }
    public func saveJPEGBatch(_ assets: [String: Data]) async throws {
        for (expectedHash, data) in assets {
            try validateJPEGData(data)
            guard sha256Asset(data) == expectedHash else { throw DomainError.validation("A photo failed its integrity check.") }
        }
        guard !assets.isEmpty else { return }
        let staging = directory.appendingPathComponent(".staging-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: false)
        var promoted: [URL] = []
        do {
            for (hash, data) in assets { try data.write(to: staging.appendingPathComponent("\(hash).jpg"), options: .atomic) }
            for hash in assets.keys {
                let destination = directory.appendingPathComponent("\(hash).jpg")
                if FileManager.default.fileExists(atPath: destination.path) { continue }
                try FileManager.default.moveItem(at: staging.appendingPathComponent("\(hash).jpg"), to: destination)
                promoted.append(destination)
            }
            try? FileManager.default.removeItem(at: staging)
        } catch {
            for url in promoted { try? FileManager.default.removeItem(at: url) }
            try? FileManager.default.removeItem(at: staging)
            throw error
        }
    }
    public func existingHashes(_ hashes: Set<String>) -> Set<String> {
        hashes.filter { FileManager.default.fileExists(atPath: directory.appendingPathComponent("\($0).jpg").path) }
    }
    public func data(for hash: String) async throws -> Data? {
        let url = directory.appendingPathComponent("\(hash).jpg")
        return FileManager.default.fileExists(atPath: url.path) ? try Data(contentsOf: url) : nil
    }
    public func removeAll() async throws {
        let manager = FileManager.default
        if manager.fileExists(atPath: directory.path) {
            try manager.removeItem(at: directory)
        }
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
    }
}

public actor InMemoryPhotoAssetStore: PhotoAssetStore {
    private var values: [String: Data] = [:]
    public init() {}
    public func saveJPEG(_ data: Data) async throws -> String {
        try validateJPEGData(data)
        let hash = sha256Asset(data); values[hash] = data; return hash
    }
    public func saveJPEGBatch(_ assets: [String: Data]) async throws {
        var candidate = values
        for (expectedHash, data) in assets {
            try validateJPEGData(data)
            let actualHash = sha256Asset(data)
            guard actualHash == expectedHash else { throw DomainError.validation("A photo failed its integrity check.") }
            candidate[actualHash] = data
        }
        values = candidate
    }
    public func existingHashes(_ hashes: Set<String>) -> Set<String> { hashes.intersection(values.keys) }
    public func data(for hash: String) async throws -> Data? { values[hash] }
    public func removeAll() async throws { values.removeAll() }
}
