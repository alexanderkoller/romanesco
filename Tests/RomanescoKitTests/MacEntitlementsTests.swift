import Foundation
import XCTest

final class MacEntitlementsTests: XCTestCase {
    func testMacSandboxAllowsOAuthLoopbackCallback() throws {
        let repositoryRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let url = repositoryRoot.appendingPathComponent("Sources/RomanescoMac/RomanescoMac.entitlements")
        let data = try Data(contentsOf: url)
        let entitlements = try XCTUnwrap(
            PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        )

        XCTAssertEqual(entitlements["com.apple.security.app-sandbox"] as? Bool, true)
        XCTAssertEqual(entitlements["com.apple.security.network.client"] as? Bool, true)
        XCTAssertEqual(
            entitlements["com.apple.security.network.server"] as? Bool,
            true,
            "ChatGPT OAuth needs a loopback callback listener inside the Mac sandbox."
        )
    }
}
