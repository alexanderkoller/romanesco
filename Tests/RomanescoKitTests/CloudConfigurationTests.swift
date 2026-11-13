import Foundation
import XCTest
@testable import RomanescoKit

final class CloudConfigurationTests: XCTestCase {
    func testPrivateSharedAndParticipantConfigurationsRoundTrip() throws {
        let defaults = makeDefaults()
        defer { clear(defaults) }
        let store = HouseholdCloudConfigurationStore(local: defaults)
        let householdID = UUID()
        let ownerRoute = ownerRoute(householdID: householdID)

        try store.save(HouseholdCloudConfiguration(route: ownerRoute))
        var restored = try XCTUnwrap(store.load(for: householdID))
        XCTAssertEqual(restored.statusState, .ownerPrivate)
        XCTAssertFalse(restored.ownerHasShare)

        try store.save(HouseholdCloudConfiguration(route: ownerRoute, ownerHasShare: true))
        restored = try XCTUnwrap(store.load(for: householdID))
        XCTAssertEqual(restored.statusState, .ownerShared)
        XCTAssertTrue(restored.ownerHasShare)

        let participantRoute = HouseholdCloudRoute(
            householdID: householdID,
            role: .participant,
            database: .sharedDatabase,
            zoneName: ownerRoute.zoneName,
            ownerRecordName: "owner-record"
        )
        try store.save(HouseholdCloudConfiguration(route: participantRoute, ownerHasShare: true))
        restored = try XCTUnwrap(store.load(for: householdID))
        XCTAssertEqual(restored.statusState, .participant)
        XCTAssertFalse(restored.ownerHasShare, "A participant must never be persisted as the owner of a share")
    }

    func testLegacyOwnerRouteMigratesAsAlreadyShared() throws {
        let defaults = makeDefaults()
        defer { clear(defaults) }
        let route = ownerRoute(householdID: UUID())
        defaults.set(try JSONEncoder().encode(route), forKey: HouseholdCloudConfigurationStore.legacyRouteKey)

        let store = HouseholdCloudConfigurationStore(local: defaults)
        let migrated = try XCTUnwrap(store.load(for: route.householdID))

        XCTAssertEqual(migrated.route, route)
        XCTAssertTrue(migrated.ownerHasShare)
        XCTAssertEqual(migrated.statusState, .ownerShared)
        XCTAssertNil(defaults.data(forKey: HouseholdCloudConfigurationStore.legacyRouteKey))
        XCTAssertNotNil(defaults.data(forKey: HouseholdCloudConfigurationStore.configurationKey))
    }

    func testLegacyParticipantRoutePreservesParticipantStatus() throws {
        let defaults = makeDefaults()
        defer { clear(defaults) }
        let route = HouseholdCloudRoute(
            householdID: UUID(),
            role: .participant,
            database: .sharedDatabase,
            zoneName: "owner-zone",
            ownerRecordName: "owner-record"
        )
        defaults.set(try JSONEncoder().encode(route), forKey: HouseholdCloudConfigurationStore.legacyRouteKey)

        let migrated = try XCTUnwrap(HouseholdCloudConfigurationStore(local: defaults).load())

        XCTAssertEqual(migrated.route, route)
        XCTAssertEqual(migrated.statusState, .participant)
        XCTAssertFalse(migrated.ownerHasShare)
    }

    func testSharedConfigurationBootstrapsASecondDeviceWithoutSharingLastSyncResult() throws {
        let firstLocal = makeDefaults()
        let secondLocal = makeDefaults()
        let shared = makeDefaults()
        defer {
            clear(firstLocal)
            clear(secondLocal)
            clear(shared)
        }
        let route = ownerRoute(householdID: UUID())
        let first = HouseholdCloudConfigurationStore(local: firstLocal, shared: shared)
        try first.save(HouseholdCloudConfiguration(route: route))
        first.recordSuccessfulSync(for: route.householdID, at: Date(timeIntervalSince1970: 123))

        let second = HouseholdCloudConfigurationStore(local: secondLocal, shared: shared)
        let restored = try XCTUnwrap(second.load(for: route.householdID))

        XCTAssertEqual(restored.statusState, .ownerPrivate)
        XCTAssertNotNil(secondLocal.data(forKey: HouseholdCloudConfigurationStore.configurationKey))
        XCTAssertNil(second.lastSuccessfulSync(for: route.householdID))
    }

    func testSecondDeviceRefreshesPromotionFromPrivateSyncToFamilyShare() throws {
        let firstLocal = makeDefaults()
        let secondLocal = makeDefaults()
        let shared = makeDefaults()
        defer {
            clear(firstLocal)
            clear(secondLocal)
            clear(shared)
        }
        let route = ownerRoute(householdID: UUID())
        let first = HouseholdCloudConfigurationStore(local: firstLocal, shared: shared)
        let second = HouseholdCloudConfigurationStore(local: secondLocal, shared: shared)
        try first.save(HouseholdCloudConfiguration(route: route))
        XCTAssertEqual(try XCTUnwrap(second.load()).statusState, .ownerPrivate)

        try first.save(HouseholdCloudConfiguration(route: route, ownerHasShare: true))

        let refreshed = try XCTUnwrap(second.load(for: route.householdID, preferShared: true))
        XCTAssertEqual(refreshed.statusState, .ownerShared)
        XCTAssertTrue(refreshed.ownerHasShare)
    }

    func testMalformedConfigurationFailsSafely() {
        let defaults = makeDefaults()
        defer { clear(defaults) }
        defaults.set(Data("not-json".utf8), forKey: HouseholdCloudConfigurationStore.configurationKey)
        defaults.set(Data("also-not-json".utf8), forKey: HouseholdCloudConfigurationStore.legacyRouteKey)

        let store = HouseholdCloudConfigurationStore(local: defaults)

        XCTAssertNil(store.load())
        XCTAssertEqual(defaults.data(forKey: HouseholdCloudConfigurationStore.configurationKey), Data("not-json".utf8))
    }

    func testLastSuccessfulSyncIsScopedToHouseholdAndDeviceLocalStore() throws {
        let local = makeDefaults()
        let shared = makeDefaults()
        defer {
            clear(local)
            clear(shared)
        }
        let store = HouseholdCloudConfigurationStore(local: local, shared: shared)
        let expectedHousehold = UUID()
        let otherHousehold = UUID()
        let date = Date(timeIntervalSince1970: 1_799_999_123)

        store.recordSuccessfulSync(for: expectedHousehold, at: date)

        XCTAssertEqual(try XCTUnwrap(store.lastSuccessfulSync(for: expectedHousehold)).timeIntervalSince1970,
                       date.timeIntervalSince1970, accuracy: 0.001)
        XCTAssertNil(store.lastSuccessfulSync(for: otherHousehold))
        XCTAssertNil(shared.object(forKey: HouseholdCloudConfigurationStore.lastSyncDateKey),
                     "A successful sync result from one device must not be advertised to another device")
    }

    func testDevelopmentAndProductionConfigurationsAreIsolated() throws {
        let local = makeDefaults()
        let shared = makeDefaults()
        defer {
            clear(local)
            clear(shared)
        }
        let productionRoute = ownerRoute(householdID: UUID())
        let developmentRoute = ownerRoute(householdID: UUID())
        let production = HouseholdCloudConfigurationStore(
            local: local,
            shared: shared,
            namespace: "Production"
        )
        let development = HouseholdCloudConfigurationStore(
            local: local,
            shared: shared,
            namespace: "Development"
        )

        try production.save(HouseholdCloudConfiguration(route: productionRoute))
        XCTAssertNil(development.load())
        try development.save(HouseholdCloudConfiguration(route: developmentRoute))

        XCTAssertEqual(production.load()?.route, productionRoute)
        XCTAssertEqual(development.load()?.route, developmentRoute)
    }

    func testNeitherEnvironmentGuessesThePreviouslyUnscopedConfiguration() throws {
        let local = makeDefaults()
        defer { clear(local) }
        let route = ownerRoute(householdID: UUID())
        try HouseholdCloudConfigurationStore(local: local).save(
            HouseholdCloudConfiguration(route: route)
        )

        let development = HouseholdCloudConfigurationStore(local: local, namespace: "Development")
        XCTAssertNil(development.load())

        let production = HouseholdCloudConfigurationStore(local: local, namespace: "Production")
        XCTAssertNil(production.load())
        XCTAssertNil(local.data(forKey: "\(HouseholdCloudConfigurationStore.configurationKey).Production"))
    }

    private func ownerRoute(householdID: EntityID) -> HouseholdCloudRoute {
        HouseholdCloudRoute(
            householdID: householdID,
            role: .owner,
            database: .privateDatabase,
            zoneName: InMemoryHouseholdSharingService.zoneName(for: householdID)
        )
    }

    private func makeDefaults() -> UserDefaults {
        let suiteName = "CloudConfigurationTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        return defaults
    }

    private func clear(_ defaults: UserDefaults) {
        for key in [
            HouseholdCloudConfigurationStore.configurationKey,
            HouseholdCloudConfigurationStore.legacyRouteKey,
            HouseholdCloudConfigurationStore.lastSyncHouseholdKey,
            HouseholdCloudConfigurationStore.lastSyncDateKey
        ] {
            defaults.removeObject(forKey: key)
        }
    }
}
