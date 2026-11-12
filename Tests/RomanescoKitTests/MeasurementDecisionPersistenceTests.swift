import XCTest
@testable import RomanescoKit

final class MeasurementDecisionPersistenceTests: XCTestCase {
    func testDecisionPersistsAcrossRestartAndPortableRoundTrip() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("RomanescoMeasurementDecision-\(UUID().uuidString)", isDirectory: true)
        let file = directory.appendingPathComponent("store.json")
        defer { try? FileManager.default.removeItem(at: directory) }

        let repository = try LocalRepository(fileURL: file)
        _ = try await repository.createHousehold(name: "Familie")
        let decision = CupWeightDecision(
            ingredientIdentity: "gesiebtes mehl",
            kind: .corrected,
            gramsPerCup: 112,
            profileID: "wheat-flour"
        )
        _ = try await repository.saveMeasurementDecision(decision)

        let reopened = try LocalRepository(fileURL: file)
        let reopenedDecisions = try await reopened.fetchMeasurementDecisions()
        XCTAssertEqual(reopenedDecisions[decision.ingredientIdentity], decision)

        let encoded = try PortableHouseholdCodec.encode(try await reopened.exportHousehold())
        let target = InMemoryRepository()
        try await target.restoreHousehold(PortableHouseholdCodec.decode(encoded))
        let restoredDecisions = try await target.fetchMeasurementDecisions()
        XCTAssertEqual(restoredDecisions[decision.ingredientIdentity], decision)
    }

    func testVolumeDecisionPersistsAcrossRestartAndPortableRoundTrip() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("RomanescoVolumeDecision-\(UUID().uuidString)", isDirectory: true)
        let file = directory.appendingPathComponent("store.json")
        defer { try? FileManager.default.removeItem(at: directory) }

        let repository = try LocalRepository(fileURL: file)
        _ = try await repository.createHousehold(name: "Volume")
        let decision = CupWeightDecision(
            ingredientIdentity: "sweet chili sauce",
            kind: .confirmed,
            conversionKind: .volume,
            millilitersPerCup: 250,
            profileID: "apple-intelligence"
        )

        _ = try await repository.saveMeasurementDecision(decision)
        let reopened = try LocalRepository(fileURL: file)
        let reopenedDecisions = try await reopened.fetchMeasurementDecisions()
        XCTAssertEqual(reopenedDecisions[decision.ingredientIdentity], decision)

        let encoded = try PortableHouseholdCodec.encode(try await reopened.exportHousehold())
        let restored = InMemoryRepository()
        try await restored.restoreHousehold(PortableHouseholdCodec.decode(encoded))
        let restoredDecisions = try await restored.fetchMeasurementDecisions()
        XCTAssertEqual(restoredDecisions[decision.ingredientIdentity], decision)
    }

    func testDecisionAndDeletionConvergeBetweenDevices() async throws {
        let first = InMemoryRepository(seed: .empty(deviceID: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!))
        let second = InMemoryRepository(seed: .empty(deviceID: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!))
        _ = try await first.createHousehold(name: "Familie")
        let bootstrap = try await first.pendingMutations()
        try await second.applyRemoteMutations(bootstrap)
        try await first.acknowledgeMutations(Set(bootstrap.map(\.id)))

        let decision = CupWeightDecision(
            ingredientIdentity: "mandelmehl",
            kind: .confirmed,
            gramsPerCup: 96,
            profileID: "almond-flour"
        )
        _ = try await first.saveMeasurementDecision(decision)
        let saveMutations = try await first.pendingMutations()
        try await second.applyRemoteMutations(saveMutations)
        let synchronizedDecisions = try await second.fetchMeasurementDecisions()
        XCTAssertEqual(synchronizedDecisions[decision.ingredientIdentity], decision)

        try await first.acknowledgeMutations(Set(saveMutations.map(\.id)))
        try await first.deleteMeasurementDecision(identity: decision.ingredientIdentity)
        let deleteMutations = try await first.pendingMutations()
        try await second.applyRemoteMutations(deleteMutations)
        let afterDelete = try await second.fetchMeasurementDecisions()
        XCTAssertNil(afterDelete[decision.ingredientIdentity])
    }

    func testInvalidConfirmedDecisionIsRejectedWithoutMutation() async throws {
        let repository = InMemoryRepository()
        _ = try await repository.createHousehold(name: "Familie")
        let before = try await repository.pendingMutations().count

        do {
            _ = try await repository.saveMeasurementDecision(CupWeightDecision(
                ingredientIdentity: "mehl", kind: .confirmed, gramsPerCup: 0
            ))
            XCTFail("A non-positive cup weight must be rejected")
        } catch let error as DomainError {
            guard case .validation = error else { return XCTFail("Unexpected error: \(error)") }
        }

        let decisions = try await repository.fetchMeasurementDecisions()
        let after = try await repository.pendingMutations().count
        XCTAssertTrue(decisions.isEmpty)
        XCTAssertEqual(after, before)
    }
}
