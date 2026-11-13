import XCTest
@testable import RomanescoKit

final class CloudActivationTests: XCTestCase {
    func testNoActiveCollectionCreatesCloudCollection() {
        XCTAssertEqual(
            CloudActivationDecision.decide(localHouseholdID: UUID(), activeCollection: nil),
            .createCloudCollection
        )
    }

    func testMatchingActiveCollectionSynchronizesInPlace() {
        let householdID = UUID()
        let active = candidate(householdID: householdID)
        XCTAssertEqual(
            CloudActivationDecision.decide(localHouseholdID: householdID, activeCollection: active),
            .synchronizeExisting(active)
        )
    }

    func testDifferentActiveCollectionRequiresConfirmation() {
        let active = candidate(householdID: UUID())
        XCTAssertEqual(
            CloudActivationDecision.decide(localHouseholdID: UUID(), activeCollection: active),
            .confirmReplacement(active)
        )
    }

    private func candidate(householdID: EntityID) -> CloudCollectionCandidate {
        CloudCollectionCandidate(
            route: HouseholdCloudRoute(
                householdID: householdID,
                role: .owner,
                database: .privateDatabase,
                zoneName: InMemoryHouseholdSharingService.zoneName(for: householdID)
            ),
            name: "iCloud collection"
        )
    }
}
