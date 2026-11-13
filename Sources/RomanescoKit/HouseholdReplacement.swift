import Foundation

/// Durable progress for the destructive half of accepting a household invitation.
/// Every operation after a checkpoint is required to be idempotent so a terminated
/// process can safely repeat it on the next launch.
public struct HouseholdReplacementAttempt: Codable, Equatable, Sendable {
    public enum Phase: String, Codable, Sendable {
        case acceptedRemotely
        case targetValidated
        case recoveryArchived
        case localDataReset
        case routeActivated
        case synchronized
    }

    public var acceptance: HouseholdShareAcceptance
    public var phase: Phase
    public var recoveryArchiveID: EntityID?

    public init(
        acceptance: HouseholdShareAcceptance,
        phase: Phase = .acceptedRemotely,
        recoveryArchiveID: EntityID? = nil
    ) {
        self.acceptance = acceptance
        self.phase = phase
        self.recoveryArchiveID = recoveryArchiveID
    }
}

public struct HouseholdReplacementActions: Sendable {
    public var validateTarget: @Sendable (HouseholdShareAcceptance) async throws -> Void
    public var createRecoveryArchive: @Sendable () async throws -> EntityID
    public var resetLocalData: @Sendable () async throws -> Void
    public var activateRoute: @Sendable (HouseholdCloudRoute) async throws -> Void
    public var synchronize: @Sendable (EntityID) async throws -> Void
    public var removeLocalPhotos: @Sendable () async throws -> Void

    public init(
        validateTarget: @escaping @Sendable (HouseholdShareAcceptance) async throws -> Void,
        createRecoveryArchive: @escaping @Sendable () async throws -> EntityID,
        resetLocalData: @escaping @Sendable () async throws -> Void,
        activateRoute: @escaping @Sendable (HouseholdCloudRoute) async throws -> Void,
        synchronize: @escaping @Sendable (EntityID) async throws -> Void,
        removeLocalPhotos: @escaping @Sendable () async throws -> Void
    ) {
        self.validateTarget = validateTarget
        self.createRecoveryArchive = createRecoveryArchive
        self.resetLocalData = resetLocalData
        self.activateRoute = activateRoute
        self.synchronize = synchronize
        self.removeLocalPhotos = removeLocalPhotos
    }
}

public enum HouseholdReplacementCoordinator {
    public typealias Checkpoint = @Sendable (HouseholdReplacementAttempt?) async throws -> Void

    /// Starts or resumes a confirmed replacement. The first checkpoint is written
    /// before any local data is touched. A nil checkpoint means the workflow is
    /// completely finished and no recovery work remains.
    public static func run(
        _ initialAttempt: HouseholdReplacementAttempt,
        actions: HouseholdReplacementActions,
        checkpoint: Checkpoint
    ) async throws {
        var attempt = initialAttempt
        try await checkpoint(attempt)

        if attempt.phase == .acceptedRemotely {
            try await actions.validateTarget(attempt.acceptance)
            attempt.phase = .targetValidated
            try await checkpoint(attempt)
        }
        if attempt.phase == .targetValidated {
            attempt.recoveryArchiveID = try await actions.createRecoveryArchive()
            attempt.phase = .recoveryArchived
            try await checkpoint(attempt)
        }
        if attempt.phase == .recoveryArchived {
            guard attempt.recoveryArchiveID != nil else {
                throw DomainError.storage("Household replacement has no recovery archive.")
            }
            try await actions.resetLocalData()
            attempt.phase = .localDataReset
            try await checkpoint(attempt)
        }
        if attempt.phase == .localDataReset {
            try await actions.activateRoute(attempt.acceptance.route)
            attempt.phase = .routeActivated
            try await checkpoint(attempt)
        }
        if attempt.phase == .routeActivated {
            try await actions.synchronize(attempt.acceptance.householdID)
            attempt.phase = .synchronized
            try await checkpoint(attempt)
        }
        if attempt.phase == .synchronized {
            // Photo cleanup is deliberately last. A cleanup failure may leave
            // unreferenced bytes, but can no longer strand the user with an empty DB.
            try await actions.removeLocalPhotos()
            try await checkpoint(nil)
        }
    }
}
