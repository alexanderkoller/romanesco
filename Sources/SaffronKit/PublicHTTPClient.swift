import Darwin
import Foundation

/// Fetches user-supplied web resources without allowing the import pipeline to
/// reach loopback, local-network, link-local, or otherwise non-public hosts.
/// Every redirect and the final response URL is checked independently.
actor PublicHTTPClient {
    private let session: URLSession

    init(configuration: URLSessionConfiguration = .ephemeral) {
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 45
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.urlCache = nil
        session = URLSession(configuration: configuration)
    }

    func fetch(
        _ url: URL,
        maximumBytes: Int,
        tooLargeMessage: String,
        unreadableMessage: String
    ) async throws -> Data {
        try PublicNetworkPolicy.validate(url)
        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        let redirectValidator = RedirectValidator()
        let (bytes, response) = try await session.bytes(for: request, delegate: redirectValidator)

        if let redirectError = redirectValidator.error { throw redirectError }
        guard let finalURL = response.url else { throw DomainError.validation(unreadableMessage) }
        try PublicNetworkPolicy.validate(finalURL)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw DomainError.validation(unreadableMessage)
        }
        if response.expectedContentLength > Int64(maximumBytes) {
            throw DomainError.validation(tooLargeMessage)
        }

        var data = Data()
        data.reserveCapacity(response.expectedContentLength > 0
            ? min(Int(response.expectedContentLength), maximumBytes)
            : min(maximumBytes, 64 * 1_024))
        for try await byte in bytes {
            guard data.count < maximumBytes else {
                throw DomainError.validation(tooLargeMessage)
            }
            data.append(byte)
        }
        return data
    }
}

private final class RedirectValidator: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var storedError: Error?

    var error: Error? { lock.withLock { storedError } }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        do {
            guard let url = request.url else {
                throw DomainError.validation("A redirected import URL is invalid.")
            }
            try PublicNetworkPolicy.validate(url)
            completionHandler(request)
        } catch {
            lock.withLock { storedError = error }
            completionHandler(nil)
        }
    }
}

enum PublicNetworkPolicy {
    static func validate(_ url: URL) throws {
        guard let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              url.user == nil, url.password == nil,
              let rawHost = URLComponents(url: url, resolvingAgainstBaseURL: false)?.host else {
            throw DomainError.validation("Only public HTTP or HTTPS URLs can be imported.")
        }
        let host = rawHost.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        guard !host.isEmpty,
              host != "localhost",
              !host.hasSuffix(".localhost"),
              !host.hasSuffix(".local"),
              !host.hasSuffix(".internal"),
              !host.hasSuffix(".home.arpa") else {
            throw DomainError.privateNetworkURL(host)
        }

        if let address = parsedAddress(host) {
            guard address.isPublic else { throw DomainError.privateNetworkURL(host) }
            return
        }

        var hints = addrinfo(
            ai_flags: AI_ADDRCONFIG,
            ai_family: AF_UNSPEC,
            ai_socktype: SOCK_STREAM,
            ai_protocol: IPPROTO_TCP,
            ai_addrlen: 0,
            ai_canonname: nil,
            ai_addr: nil,
            ai_next: nil
        )
        var result: UnsafeMutablePointer<addrinfo>?
        let status = getaddrinfo(host, nil, &hints, &result)
        guard status == 0, let first = result else {
            if let result { freeaddrinfo(result) }
            throw DomainError.validation("The import URL host could not be resolved.")
        }
        defer { freeaddrinfo(first) }

        var foundAddress = false
        var cursor: UnsafeMutablePointer<addrinfo>? = first
        while let current = cursor {
            if let address = NetworkAddress(current.pointee.ai_addr) {
                foundAddress = true
                guard address.isPublic else {
                    throw DomainError.privateNetworkURL(host)
                }
            }
            cursor = current.pointee.ai_next
        }
        guard foundAddress else {
            throw DomainError.validation("The import URL host could not be resolved.")
        }
    }

    static func isPublicLiteral(_ host: String) -> Bool? {
        parsedAddress(host.trimmingCharacters(in: CharacterSet(charactersIn: "[]")))?.isPublic
    }

    private static func parsedAddress(_ host: String) -> NetworkAddress? {
        var ipv4 = in_addr()
        if inet_pton(AF_INET, host, &ipv4) == 1 {
            return .ipv4(withUnsafeBytes(of: ipv4.s_addr) { Array($0) })
        }
        var ipv6 = in6_addr()
        if inet_pton(AF_INET6, host, &ipv6) == 1 {
            return .ipv6(withUnsafeBytes(of: ipv6) { Array($0) })
        }
        return nil
    }
}

private enum NetworkAddress {
    case ipv4([UInt8])
    case ipv6([UInt8])

    init?(_ pointer: UnsafeMutablePointer<sockaddr>?) {
        guard let pointer else { return nil }
        switch Int32(pointer.pointee.sa_family) {
        case AF_INET:
            let value = UnsafeRawPointer(pointer).assumingMemoryBound(to: sockaddr_in.self).pointee.sin_addr.s_addr
            self = .ipv4(withUnsafeBytes(of: value) { Array($0) })
        case AF_INET6:
            let value = UnsafeRawPointer(pointer).assumingMemoryBound(to: sockaddr_in6.self).pointee.sin6_addr
            self = .ipv6(withUnsafeBytes(of: value) { Array($0) })
        default:
            return nil
        }
    }

    var isPublic: Bool {
        switch self {
        case .ipv4(let bytes):
            guard bytes.count == 4 else { return false }
            let a = bytes[0], b = bytes[1], c = bytes[2], d = bytes[3]
            if a == 0 || a == 10 || a == 127 || a >= 224 { return false }
            if a == 100 && (64...127).contains(b) { return false }
            if a == 169 && b == 254 { return false }
            if a == 172 && (16...31).contains(b) { return false }
            if a == 192 && b == 168 { return false }
            if a == 192 && b == 0 && c == 0 { return false }
            if a == 192 && b == 0 && c == 2 { return false }
            if a == 198 && (b == 18 || b == 19) { return false }
            if a == 198 && b == 51 && c == 100 { return false }
            if a == 203 && b == 0 && c == 113 { return false }
            if a == 255 && b == 255 && c == 255 && d == 255 { return false }
            return true

        case .ipv6(let bytes):
            guard bytes.count == 16 else { return false }
            if bytes.allSatisfy({ $0 == 0 }) { return false }
            if bytes.dropLast().allSatisfy({ $0 == 0 }) && bytes.last == 1 { return false }
            if bytes[0] == 0xff { return false }
            if (bytes[0] & 0xfe) == 0xfc { return false }
            if bytes[0] == 0xfe && (bytes[1] & 0xc0) == 0x80 { return false }
            if bytes[0] == 0x20 && bytes[1] == 0x01 && bytes[2] == 0x0d && bytes[3] == 0xb8 { return false }
            // IPv4 can be embedded in transition addresses. Apply the same
            // public-address policy instead of accepting a tunnel to a private
            // or otherwise reserved IPv4 destination.
            if bytes[0] == 0x20 && bytes[1] == 0x02 {
                return NetworkAddress.ipv4(Array(bytes[2..<6])).isPublic
            }
            if bytes[0] == 0x20 && bytes[1] == 0x01 && bytes[2] == 0x00 && bytes[3] == 0x00 {
                return NetworkAddress.ipv4(bytes[12..<16].map { ~$0 }).isPublic
            }
            if bytes[0..<10].allSatisfy({ $0 == 0 }), bytes[10] == 0xff, bytes[11] == 0xff {
                return NetworkAddress.ipv4(Array(bytes[12..<16])).isPublic
            }
            // DNS64 uses the RFC 6052 well-known NAT64 prefix on IPv6-only
            // networks. Permit public IPv4 destinations while retaining the
            // same protection for synthesized private or reserved addresses.
            if bytes[0] == 0x00 && bytes[1] == 0x64 && bytes[2] == 0xff && bytes[3] == 0x9b,
               bytes[4..<12].allSatisfy({ $0 == 0 }) {
                return NetworkAddress.ipv4(Array(bytes[12..<16])).isPublic
            }
            return (bytes[0] & 0xe0) == 0x20
        }
    }
}
