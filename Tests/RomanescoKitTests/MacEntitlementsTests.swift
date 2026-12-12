import Foundation
import XCTest

final class MacEntitlementsTests: XCTestCase {
    /// The only feature that accepted incoming connections was the ChatGPT sign-in of
    /// the parked AI meal planner (see Parked/AIMealPlanner/README.md). Bring the
    /// entitlement back together with the planner, never on its own.
    func testMacSandboxAcceptsNoIncomingConnections() throws {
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
        XCTAssertNil(
            entitlements["com.apple.security.network.server"],
            "No shipping feature listens for connections; the ChatGPT loopback sign-in is parked."
        )
    }

    func testCloudKitPushConfigurationIsPresentOnBothApps() throws {
        let repositoryRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let iosEntitlements = try propertyList(
            at: repositoryRoot.appendingPathComponent("Sources/RomanescoApp/Romanesco.entitlements")
        )
        let macEntitlements = try propertyList(
            at: repositoryRoot.appendingPathComponent("Sources/RomanescoMac/RomanescoMac.entitlements")
        )
        let iosInfo = try propertyList(
            at: repositoryRoot.appendingPathComponent("Sources/RomanescoApp/Info.plist")
        )

        XCTAssertEqual(iosEntitlements["aps-environment"] as? String, "$(APS_ENVIRONMENT)")
        XCTAssertEqual(
            macEntitlements["com.apple.developer.aps-environment"] as? String,
            "$(APS_ENVIRONMENT)"
        )
        XCTAssertEqual(
            Set(iosInfo["UIBackgroundModes"] as? [String] ?? []),
            ["fetch", "remote-notification"]
        )
    }

    private func propertyList(at url: URL) throws -> [String: Any] {
        let data = try Data(contentsOf: url)
        return try XCTUnwrap(
            PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        )
    }
}
