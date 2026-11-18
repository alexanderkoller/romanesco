import Compression
import Foundation

public enum PaprikaArchiveImporter {
    public static func decode(_ data: Data, household: Household) throws -> ImportedLibrary {
        try decode(data, household: household, expandedLimit: 250_000_000)
    }

    static func decode(_ data: Data, household: Household, expandedLimit: Int) throws -> ImportedLibrary {
        let entries = try ZIPContainer(data: data).entries()
        guard entries.count <= 10_000 else { throw DomainError.validation("Archive contains too many entries.") }
        var builder = PaprikaImporter.Builder(household: household)
        var foundRecipe = false
        var totalBytes = 0
        for entry in entries where entry.name.lowercased().hasSuffix(".paprikarecipe") {
            guard entry.uncompressedSize <= 5_000_000 else { throw DomainError.validation("A recipe entry exceeds 5 MB.") }
            let compressedRecipe = try entry.contents(in: data)
            let json = try GzipContainer.decode(compressedRecipe, maximumSize: 5_000_000)
            totalBytes += json.count
            guard totalBytes <= expandedLimit else { throw DomainError.validation("Archive expands beyond 250 MB.") }
            guard let object = try JSONSerialization.jsonObject(with: json) as? [String: Any] else {
                throw DomainError.validation("Expected an array of Paprika recipes.")
            }
            try builder.append(object)
            foundRecipe = true
        }
        guard foundRecipe else { throw DomainError.validation("Archive contains no Paprika recipes.") }
        return builder.library
    }
}

private struct ZIPEntry {
    var name: String
    var method: Int
    var compressedSize: Int
    var uncompressedSize: Int
    var localHeaderOffset: Int

    func contents(in archive: Data) throws -> Data {
        guard archive.u32(localHeaderOffset) == 0x04034b50 else { throw DomainError.validation("Invalid ZIP local header.") }
        let nameLength = archive.u16(localHeaderOffset + 26)
        let extraLength = archive.u16(localHeaderOffset + 28)
        let start = localHeaderOffset + 30 + nameLength + extraLength
        guard start >= 0, compressedSize >= 0, start + compressedSize <= archive.count else { throw DomainError.validation("ZIP entry is truncated.") }
        let payload = archive.subdata(in: start..<(start + compressedSize))
        switch method {
        case 0: return payload
        case 8: return try Deflate.decode(payload, expectedSize: uncompressedSize, maximumSize: 5_000_000)
        default: throw DomainError.unsupported("ZIP compression method \(method) is not supported.")
        }
    }
}

private struct ZIPContainer {
    let data: Data
    func entries() throws -> [ZIPEntry] {
        guard data.count >= 22 else { throw DomainError.validation("ZIP archive is too short.") }
        let searchStart = max(0, data.count - 65_557)
        var endOffset: Int?
        var index = data.count - 22
        while index >= searchStart {
            if data.u32(index) == 0x06054b50 { endOffset = index; break }
            index -= 1
        }
        guard let endOffset else { throw DomainError.validation("ZIP end record is missing.") }
        let count = data.u16(endOffset + 10)
        var offset = data.u32(endOffset + 16)
        var result: [ZIPEntry] = []
        for _ in 0..<count {
            guard data.u32(offset) == 0x02014b50 else { throw DomainError.validation("ZIP directory is malformed.") }
            let method = data.u16(offset + 10)
            let compressed = data.u32(offset + 20)
            let uncompressed = data.u32(offset + 24)
            let nameLength = data.u16(offset + 28)
            let extraLength = data.u16(offset + 30)
            let commentLength = data.u16(offset + 32)
            let localOffset = data.u32(offset + 42)
            let nameStart = offset + 46
            guard nameStart + nameLength <= data.count else { throw DomainError.validation("ZIP filename is truncated.") }
            let nameData = data.subdata(in: nameStart..<(nameStart + nameLength))
            let name = String(data: nameData, encoding: .utf8) ?? String(data: nameData, encoding: .isoLatin1) ?? "entry"
            result.append(ZIPEntry(name: name, method: method, compressedSize: compressed, uncompressedSize: uncompressed, localHeaderOffset: localOffset))
            offset = nameStart + nameLength + extraLength + commentLength
        }
        return result
    }
}

private enum GzipContainer {
    static func decode(_ data: Data, maximumSize: Int) throws -> Data {
        guard data.count >= 18, data[0] == 0x1f, data[1] == 0x8b, data[2] == 8 else { throw DomainError.validation("Recipe entry is not gzip data.") }
        let flags = data[3]
        var offset = 10
        if flags & 0x04 != 0 { let length = data.u16(offset); offset += 2 + length }
        if flags & 0x08 != 0 { while offset < data.count, data[offset] != 0 { offset += 1 }; offset += 1 }
        if flags & 0x10 != 0 { while offset < data.count, data[offset] != 0 { offset += 1 }; offset += 1 }
        if flags & 0x02 != 0 { offset += 2 }
        guard offset <= data.count - 8 else { throw DomainError.validation("Gzip header is malformed.") }
        let expected = data.u32(data.count - 4)
        guard expected <= maximumSize else { throw DomainError.validation("Recipe expands beyond the size limit.") }
        return try Deflate.decode(data.subdata(in: offset..<(data.count - 8)), expectedSize: expected, maximumSize: maximumSize)
    }
}

private enum Deflate {
    static func decode(_ data: Data, expectedSize: Int, maximumSize: Int) throws -> Data {
        guard expectedSize >= 0, expectedSize <= maximumSize else { throw DomainError.validation("Invalid decompressed size.") }
        let capacity = max(1, expectedSize)
        var output = Data(count: capacity)
        let written = output.withUnsafeMutableBytes { destination in
            data.withUnsafeBytes { source in
                compression_decode_buffer(destination.bindMemory(to: UInt8.self).baseAddress!, capacity,
                                          source.bindMemory(to: UInt8.self).baseAddress!, data.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard written > 0 || expectedSize == 0 else { throw DomainError.validation("Compressed data could not be decoded.") }
        output.count = written
        guard written == expectedSize else { throw DomainError.validation("Decompressed size does not match the archive directory.") }
        return output
    }
}

private extension Data {
    func u16(_ offset: Int) -> Int {
        guard offset >= 0, offset + 2 <= count else { return -1 }
        return Int(self[offset]) | Int(self[offset + 1]) << 8
    }
    func u32(_ offset: Int) -> Int {
        guard offset >= 0, offset + 4 <= count else { return -1 }
        return Int(self[offset]) | Int(self[offset + 1]) << 8 | Int(self[offset + 2]) << 16 | Int(self[offset + 3]) << 24
    }
}
