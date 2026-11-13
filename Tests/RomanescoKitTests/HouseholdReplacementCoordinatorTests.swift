import XCTest
@testable import RomanescoKit

final class HouseholdReplacementCoordinatorTests: XCTestCase {
    func testSuccessfulReplacementCheckpointsEveryDestructivePhaseInOrder() async throws {
        let probe = ReplacementProbe()
        try await run(probe: probe)

        let events = await probe.events
        XCTAssertEqual(events, [
            "checkpoint:acceptedRemotely", "validate",
            "checkpoint:targetValidated", "archive",
            "checkpoint:recoveryArchived", "reset",
            "checkpoint:localDataReset", "route",
            "checkpoint:routeActivated", "sync",
            "checkpoint:synchronized", "photos", "checkpoint:complete"
        ])
    }

    func testFailureAtEveryActionLeavesAResumableCheckpointAndRetryCompletes() async throws {
        for failingEvent in ["validate", "archive", "reset", "route", "sync", "photos"] {
            let probe = ReplacementProbe(failOnceAt: failingEvent)

            do {
                try await run(probe: probe)
                XCTFail("Expected injected failure at \(failingEvent)")
            } catch ProbeError.injected(let event) {
                XCTAssertEqual(event, failingEvent)
            }

            let savedAttempt = await probe.savedAttempt
            let saved = try XCTUnwrap(savedAttempt)
            XCTAssertEqual(saved.phase, expectedCheckpoint(before: failingEvent))
            let completedBeforeRetry = await probe.completed
            XCTAssertFalse(completedBeforeRetry)

            try await run(probe: probe, attempt: saved)
            let completedAfterRetry = await probe.completed
            let resetCount = await probe.successfulCount("reset")
            let validationCount = await probe.successfulCount("validate")
            let archiveCount = await probe.successfulCount("archive")
            let routeCount = await probe.successfulCount("route")
            let syncCount = await probe.successfulCount("sync")
            let photoCount = await probe.successfulCount("photos")
            XCTAssertTrue(completedAfterRetry)
            XCTAssertEqual(validationCount, 1)
            XCTAssertEqual(archiveCount, 1)
            XCTAssertEqual(resetCount, 1)
            XCTAssertEqual(routeCount, 1)
            XCTAssertEqual(syncCount, 1)
            XCTAssertEqual(photoCount, 1)
        }
    }

    func testRestartFromEveryPersistedPhaseSkipsCompletedWork() async throws {
        for phase in [
            HouseholdReplacementAttempt.Phase.acceptedRemotely,
            .targetValidated, .recoveryArchived, .localDataReset, .routeActivated, .synchronized
        ] {
            let probe = ReplacementProbe()
            try await run(probe: probe, attempt: makeAttempt(phase: phase))

            let resetCount = await probe.successfulCount("reset")
            let validationCount = await probe.successfulCount("validate")
            let archiveCount = await probe.successfulCount("archive")
            let routeCount = await probe.successfulCount("route")
            let syncCount = await probe.successfulCount("sync")
            let photoCount = await probe.successfulCount("photos")
            let completed = await probe.completed
            XCTAssertEqual(validationCount, phase == .acceptedRemotely ? 1 : 0)
            XCTAssertEqual(archiveCount,
                           [.acceptedRemotely, .targetValidated].contains(phase) ? 1 : 0)
            XCTAssertEqual(resetCount,
                           [.acceptedRemotely, .targetValidated, .recoveryArchived].contains(phase) ? 1 : 0)
            XCTAssertEqual(routeCount,
                           [.acceptedRemotely, .targetValidated, .recoveryArchived, .localDataReset].contains(phase) ? 1 : 0)
            XCTAssertEqual(syncCount, phase == .synchronized ? 0 : 1)
            XCTAssertEqual(photoCount, 1)
            XCTAssertTrue(completed)
        }
    }

    func testCheckpointFailureBeforeResetTouchesNoLocalData() async throws {
        let probe = ReplacementProbe(failCheckpointOnceAt: .acceptedRemotely)
        do {
            try await run(probe: probe)
            XCTFail("Expected checkpoint failure")
        } catch ProbeError.checkpoint {
        }
        let events = await probe.events
        let savedAttempt = await probe.savedAttempt
        XCTAssertEqual(events, ["checkpoint:acceptedRemotely"])
        XCTAssertNil(savedAttempt)
    }

    func testPhotoCleanupHappensOnlyAfterNewHouseholdSynchronizes() async throws {
        let probe = ReplacementProbe(failOnceAt: "sync")
        do { try await run(probe: probe) } catch { }

        let photoCount = await probe.successfulCount("photos")
        let savedAttempt = await probe.savedAttempt
        XCTAssertEqual(photoCount, 0)
        XCTAssertEqual((try XCTUnwrap(savedAttempt)).phase, .routeActivated)
    }

    func testMissingRecoveryArchiveStopsBeforeReset() async throws {
        let probe = ReplacementProbe()
        do {
            try await run(probe: probe, attempt: makeAttempt(phase: .recoveryArchived, includeArchiveID: false))
            XCTFail("Expected a missing recovery archive failure")
        } catch let error as DomainError {
            guard case .storage = error else { return XCTFail("Expected storage error, got \(error)") }
        }
        let resetCount = await probe.successfulCount("reset")
        XCTAssertEqual(resetCount, 0)
    }

    func testLegacyAttemptWithoutRecoveryArchiveFieldStillDecodes() throws {
        struct LegacyAttempt: Codable {
            var acceptance: HouseholdShareAcceptance
            var phase: HouseholdReplacementAttempt.Phase
        }
        let current = makeAttempt(phase: .localDataReset)
        let data = try JSONEncoder().encode(LegacyAttempt(acceptance: current.acceptance, phase: current.phase))
        let decoded = try JSONDecoder().decode(HouseholdReplacementAttempt.self, from: data)
        XCTAssertEqual(decoded.phase, .localDataReset)
        XCTAssertNil(decoded.recoveryArchiveID)
    }

    private func run(
        probe: ReplacementProbe,
        attempt: HouseholdReplacementAttempt? = nil
    ) async throws {
        try await HouseholdReplacementCoordinator.run(
            attempt ?? makeAttempt(),
            actions: await probe.actions(),
            checkpoint: { value in try await probe.checkpoint(value) }
        )
    }

    private func makeAttempt(
        phase: HouseholdReplacementAttempt.Phase = .acceptedRemotely,
        includeArchiveID: Bool = true
    ) -> HouseholdReplacementAttempt {
        let householdID = UUID(uuidString: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA")!
        let route = HouseholdCloudRoute(
            householdID: householdID,
            role: .participant,
            database: .sharedDatabase,
            zoneName: "shared-zone",
            ownerRecordName: "owner"
        )
        return HouseholdReplacementAttempt(
            acceptance: HouseholdShareAcceptance(householdID: householdID, route: route),
            phase: phase,
            recoveryArchiveID: includeArchiveID && [
                .recoveryArchived, .localDataReset, .routeActivated, .synchronized
            ].contains(phase) ? UUID(uuidString: "BBBBBBBB-BBBB-BBBB-BBBB-BBBBBBBBBBBB")! : nil
        )
    }

    private func expectedCheckpoint(
        before event: String
    ) -> HouseholdReplacementAttempt.Phase {
        switch event {
        case "validate": .acceptedRemotely
        case "archive": .targetValidated
        case "reset": .recoveryArchived
        case "route": .localDataReset
        case "sync": .routeActivated
        default: .synchronized
        }
    }
}

private enum ProbeError: Error, Equatable {
    case injected(String)
    case checkpoint
}

private actor ReplacementProbe {
    private(set) var events: [String] = []
    private(set) var savedAttempt: HouseholdReplacementAttempt?
    private(set) var completed = false
    private var failOnceAt: String?
    private var failCheckpointOnceAt: HouseholdReplacementAttempt.Phase?

    init(
        failOnceAt: String? = nil,
        failCheckpointOnceAt: HouseholdReplacementAttempt.Phase? = nil
    ) {
        self.failOnceAt = failOnceAt
        self.failCheckpointOnceAt = failCheckpointOnceAt
    }

    func actions() -> HouseholdReplacementActions {
        HouseholdReplacementActions(
            validateTarget: { _ in try await self.perform("validate") },
            createRecoveryArchive: {
                try await self.perform("archive")
                return UUID(uuidString: "BBBBBBBB-BBBB-BBBB-BBBB-BBBBBBBBBBBB")!
            },
            resetLocalData: { try await self.perform("reset") },
            activateRoute: { _ in try await self.perform("route") },
            synchronize: { _ in try await self.perform("sync") },
            removeLocalPhotos: { try await self.perform("photos") }
        )
    }

    func checkpoint(_ attempt: HouseholdReplacementAttempt?) throws {
        if let attempt {
            events.append("checkpoint:\(attempt.phase.rawValue)")
            if failCheckpointOnceAt == attempt.phase {
                failCheckpointOnceAt = nil
                throw ProbeError.checkpoint
            }
            savedAttempt = attempt
        } else {
            events.append("checkpoint:complete")
            savedAttempt = nil
            completed = true
        }
    }

    func successfulCount(_ event: String) -> Int {
        events.filter { $0 == event }.count
    }

    private func perform(_ event: String) throws {
        if failOnceAt == event {
            failOnceAt = nil
            throw ProbeError.injected(event)
        }
        events.append(event)
    }
}
