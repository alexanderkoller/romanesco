import XCTest
@preconcurrency import CloudKit
@testable import RomanescoKit

final class CloudSharingArchitectureTests: XCTestCase {
    func testHouseholdAliasIdentityUsesShareParticipantRatherThanRelativeUserRecordName() {
        let owner = HouseholdCloudParticipant.stableCloudIdentity(participantID: "owner-participant")
        let member = HouseholdCloudParticipant.stableCloudIdentity(participantID: "member-participant")

        XCTAssertNotEqual(owner, member)
        XCTAssertNotEqual(owner, CKCurrentUserDefaultName)
        XCTAssertEqual(owner, "ck-share-participant-v1:owner-participant")
    }

    func testOwnerNameFallsBackToRecipientShareMetadata() {
        var participantName = PersonNameComponents()
        participantName.givenName = "Mara"
        var ownerMetadataName = PersonNameComponents()
        ownerMetadataName.givenName = "Alexander"

        XCTAssertEqual(HouseholdCloudParticipant.suggestedName(
            participantNameComponents: nil,
            ownerMetadataNameComponents: ownerMetadataName,
            role: .owner
        ), "Alexander")
        XCTAssertNil(HouseholdCloudParticipant.suggestedName(
            participantNameComponents: nil,
            ownerMetadataNameComponents: ownerMetadataName,
            role: .member
        ))
        XCTAssertEqual(HouseholdCloudParticipant.suggestedName(
            participantNameComponents: participantName,
            ownerMetadataNameComponents: ownerMetadataName,
            role: .owner
        ), "Mara")
    }

    func testOnlyCurrentUserPublishesOwnSuggestedNameWithoutOverwritingExplicitAlias() {
        let householdID = UUID()
        let current = HouseholdCloudParticipant(
            cloudIdentity: "current",
            suggestedName: "  Alexander  ",
            role: .owner,
            state: .accepted,
            isCurrentUser: true
        )
        let other = HouseholdCloudParticipant(
            cloudIdentity: "other",
            suggestedName: "Mara",
            role: .member,
            state: .accepted,
            isCurrentUser: false
        )

        let inferred = HouseholdParticipantAliasReconciler.inferredCurrentUserMembers(
            householdID: householdID,
            participants: [current, other],
            existingMembers: []
        )
        XCTAssertEqual(inferred.map(\.cloudIdentity), ["current"])
        XCTAssertEqual(inferred.map(\.name), ["Alexander"])

        let explicit = HouseholdMember(
            householdID: householdID,
            cloudIdentity: "current",
            name: "Alex"
        )
        XCTAssertTrue(HouseholdParticipantAliasReconciler.inferredCurrentUserMembers(
            householdID: householdID,
            participants: [current, other],
            existingMembers: [explicit]
        ).isEmpty)
    }

    func testOwnerRegistrationUsesPrivateDatabaseAndStableZone() async throws {
        let service = InMemoryHouseholdSharingService()
        let household = UUID()
        let first = await service.registerOwner(householdID: household)
        let second = try await service.route(for: household)
        XCTAssertEqual(first, second)
        XCTAssertEqual(first.role, .owner)
        XCTAssertEqual(first.database, .privateDatabase)
        XCTAssertEqual(first.zoneName, "household-\(household.uuidString.lowercased())")
        XCTAssertEqual(first.ownerRecordName, CKCurrentUserDefaultName)
        let status = await service.status(for: household)
        XCTAssertEqual(status.state, .ownerPrivate)
        XCTAssertEqual(status.route, first)
        XCTAssertEqual(status.participantCount, 0)
    }

    func testParticipantRouteUsesSharedDatabaseAndOwnersZoneIdentity() async throws {
        let service = InMemoryHouseholdSharingService()
        let household = UUID()
        let route = HouseholdCloudRoute(householdID: household, role: .participant, database: .sharedDatabase,
                                        zoneName: "household-owner", ownerRecordName: "owner-record-name")
        await service.restore(route: route)
        let restored = try await service.route(for: household)
        XCTAssertEqual(restored, route)
        let status = await service.status(for: household)
        XCTAssertEqual(status.state, .participant)
        XCTAssertEqual(status.route?.zoneID.ownerName, "owner-record-name")
        XCTAssertEqual(restored.database.cloudKitScope, .shared)
    }

    func testOwnerAndParticipantRoutesMapToDistinctCloudKitScopes() {
        XCTAssertEqual(HouseholdCloudDatabase.privateDatabase.cloudKitScope, .private)
        XCTAssertEqual(HouseholdCloudDatabase.sharedDatabase.cloudKitScope, .shared)
    }

    func testOwnerShareProducesInvitationAndStatusWithoutPublicPermissionModel() async throws {
        let service = InMemoryHouseholdSharingService()
        let household = UUID()
        let privateRoute = await service.registerOwner(householdID: household)
        let invitation = try await service.createShare(householdID: household, title: "Unsere Küche")
        XCTAssertEqual(invitation.householdID, household)
        XCTAssertEqual(invitation.title, "Unsere Küche")
        XCTAssertEqual(invitation.route.database, .privateDatabase)
        let status = await service.status(for: household)
        XCTAssertEqual(status.state, .ownerShared)
        XCTAssertEqual(status.route, privateRoute)
        XCTAssertEqual(invitation.route, privateRoute)
        XCTAssertEqual(status.participantCount, 1)
    }

    func testRestoredOwnerRouteRemainsPrivateUntilShareIsCreated() async throws {
        let household = UUID()
        let route = HouseholdCloudRoute(
            householdID: household,
            role: .owner,
            database: .privateDatabase,
            zoneName: InMemoryHouseholdSharingService.zoneName(for: household)
        )
        let service = InMemoryHouseholdSharingService()

        await service.restore(route: route)

        let status = await service.status(for: household)
        XCTAssertEqual(status.state, .ownerPrivate)
        XCTAssertEqual(status.route, route)
        XCTAssertEqual(status.participantCount, 0)
    }

    func testCloudKitZoneShareLookupUsesCloudKitsStableRecordIdentity() {
        let household = UUID()
        let route = HouseholdCloudRoute(
            householdID: household,
            role: .owner,
            database: .privateDatabase,
            zoneName: InMemoryHouseholdSharingService.zoneName(for: household)
        )

        let recordID = CloudKitHouseholdSharingService.shareRecordID(for: route)

        XCTAssertEqual(recordID.recordName, CKRecordNameZoneWideShare)
        XCTAssertEqual(recordID.zoneID, route.zoneID)
    }

    func testMissingRouteFailsRatherThanFallingBackToPrivateDatabase() async {
        let service = InMemoryHouseholdSharingService()
        do {
            _ = try await service.route(for: UUID())
            XCTFail("An unknown participant must not silently create an unrelated private zone")
        } catch let error as DomainError {
            guard case .storage = error else { return XCTFail("Expected storage error, got \(error)") }
        } catch { XCTFail("Unexpected error: \(error)") }
    }

    func testCloudAssetStagingIsContentAddressedIdempotentAndHouseholdScoped() async throws {
        let transport = InMemoryCloudPhotoAssetTransport()
        let firstHousehold = UUID()
        let secondHousehold = UUID()
        let jpeg = Data([0xff, 0xd8, 0xff, 0x01, 0xd9])
        let hash = InMemoryCloudPhotoAssetTransport.hash(jpeg)
        try await transport.uploadJPEG(jpeg, hash: hash, householdID: firstHousehold)
        try await transport.uploadJPEG(jpeg, hash: hash, householdID: firstHousehold)
        let first = await transport.downloadJPEG(hash: hash, householdID: firstHousehold)
        let second = await transport.downloadJPEG(hash: hash, householdID: secondHousehold)
        XCTAssertEqual(first, jpeg)
        XCTAssertNil(second)
    }

    func testCloudAssetStagingRejectsHashMismatch() async {
        let transport = InMemoryCloudPhotoAssetTransport()
        do {
            try await transport.uploadJPEG(Data([1, 2, 3]), hash: String(repeating: "0", count: 64), householdID: UUID())
            XCTFail("Mismatched bytes must not be staged")
        } catch let error as DomainError {
            guard case .validation = error else { return XCTFail("Expected validation error, got \(error)") }
        } catch { XCTFail("Unexpected error: \(error)") }
    }

    func testInlineMutationGuardRejectsOversizedOriginalRecipePayload() throws {
        let household = UUID()
        let recipe = Recipe(householdID: household, name: "Huge", originalJSON: Data(repeating: 7, count: 800_000))
        let payload = try JSONEncoder.storage.encode(recipe)
        let mutation = Mutation(id: UUID(), householdID: household, entityKind: .recipe, entityID: recipe.id,
                                fieldGroup: "content", payload: payload, logicalCounter: 1, deviceID: UUID(),
                                createdAt: .distantPast, schemaVersion: 1)
        XCTAssertThrowsError(try CloudKitMutationTransport.encodedInlineMutation(mutation)) { error in
            guard case DomainError.validation = error else { return XCTFail("Expected validation error, got \(error)") }
        }
    }

    func testRepositoryKeepsArchivalJSONLocallyButExcludesItFromSyncMutation() async throws {
        let repository = InMemoryRepository()
        let household = try await repository.createHousehold(name: "Kitchen")
        let archive = Data(repeating: 7, count: 800_000)
        let recipe = Recipe(householdID: household.id, name: "Archive", originalJSON: archive)
        let saved = try await repository.saveRecipe(recipe, expectedRevision: nil)
        XCTAssertEqual(saved.originalJSON, archive)

        let pending = try await repository.pendingMutations()
        let mutation = try XCTUnwrap(pending.last { $0.entityKind == .recipe })
        let synchronized = try JSONDecoder.storage.decode(Recipe.self, from: mutation.payload)
        XCTAssertNil(synchronized.originalJSON)
        XCTAssertNoThrow(try CloudKitMutationTransport.encodedInlineMutation(mutation))
    }

    func testAcceptedShareCanBootstrapAnEmptyRepositoryFromRemoteHouseholdMutation() async throws {
        let transport = InMemoryMutationTransport()
        let owner = InMemoryRepository()
        let household = try await owner.createHousehold(name: "Shared Kitchen")
        try await SyncCoordinator(repository: owner, transport: transport).synchronize()

        let participant = InMemoryRepository()
        try await SyncCoordinator(repository: participant, transport: transport).synchronize(householdID: household.id)
        let received = try await participant.currentHousehold()
        XCTAssertEqual(received?.id, household.id)
        XCTAssertEqual(received?.name, household.name)
        XCTAssertEqual(received?.defaultListID, household.defaultListID)
        XCTAssertEqual(received?.createdAt.timeIntervalSince1970 ?? 0,
                       household.createdAt.timeIntervalSince1970, accuracy: 1.0)
    }

    func testHouseholdMemberNamesConvergeUnderReorderedRepeatedDelivery() async throws {
        let owner = InMemoryRepository(seed: .empty(deviceID: UUID()))
        let participant = InMemoryRepository(seed: .empty(deviceID: UUID()))
        let household = try await owner.createHousehold(name: "Shared")
        let identity = "cloud-user-record-2"
        _ = try await owner.saveHouseholdMember(
            HouseholdMember(householdID: household.id, cloudIdentity: identity, name: "Alex")
        )

        let initial = try await owner.pendingMutations()
        try await participant.applyRemoteMutations(Array(initial.reversed()))
        try await participant.applyRemoteMutations(initial)
        let initialNames = try await participant.fetchHouseholdMembers().map(\.name)
        XCTAssertEqual(initialNames, ["Alex"])

        _ = try await owner.saveHouseholdMember(
            HouseholdMember(householdID: household.id, cloudIdentity: identity, name: "Sascha")
        )
        let renamed = try await owner.pendingMutations()
        try await participant.applyRemoteMutations(Array(renamed.reversed()))
        let members = try await participant.fetchHouseholdMembers()
        XCTAssertEqual(members.count, 1)
        XCTAssertEqual(members.first?.name, "Sascha")
        XCTAssertEqual(members.first?.id, HouseholdMember.stableID(for: identity))
    }

    func testInlineMutationGuardPreservesNormalMutationExactly() throws {
        let household = UUID()
        let recipe = Recipe(householdID: household, name: "Normal")
        let mutation = Mutation(id: UUID(), householdID: household, entityKind: .recipe, entityID: recipe.id,
                                fieldGroup: "content", payload: try JSONEncoder.storage.encode(recipe), logicalCounter: 1,
                                deviceID: UUID(), createdAt: .distantPast, schemaVersion: 1)
        let data = try CloudKitMutationTransport.encodedInlineMutation(mutation)
        XCTAssertEqual(try JSONDecoder.storage.decode(Mutation.self, from: data), mutation)
    }

    func testCloudMutationDecodePropagatesMissingAndCorruptPayloads() {
        let household = UUID()
        XCTAssertThrowsError(try CloudKitMutationTransport.decodeInlineMutation(nil,
                                                                                 expectedHouseholdID: household))
        XCTAssertThrowsError(try CloudKitMutationTransport.decodeInlineMutation(Data("not-json".utf8),
                                                                                 expectedHouseholdID: household))
    }

    func testCloudMutationDecodeRejectsCrossHouseholdRecords() throws {
        let mutation = Mutation(id: UUID(), householdID: UUID(), entityKind: .recipe, entityID: UUID(),
                                fieldGroup: "content", payload: Data(), logicalCounter: 1,
                                deviceID: UUID(), createdAt: .distantPast, schemaVersion: 1)
        let encoded = try CloudKitMutationTransport.encodedInlineMutation(mutation)
        XCTAssertThrowsError(try CloudKitMutationTransport.decodeInlineMutation(encoded,
                                                                                 expectedHouseholdID: UUID()))
    }
}
