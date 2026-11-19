import Foundation
@preconcurrency import CloudKit
import Ensembles
import EnsemblesCloudKit

public actor EnsemblesHouseholdSharingService: HouseholdSharingService {
    private static let prefix = "RomanescoCollection-"
    private static let migrationSuffix = "-Migration-"
    private static let manifest = "romanesco-ensembles-active-collection-v1"
    private let container: CKContainer
    private let containerIdentifier: String
    private let directory: CloudCollectionDirectory
    private var routes: [UUID: HouseholdCloudRoute] = [:]

    public init(containerIdentifier: String, environment: String) {
        self.containerIdentifier = containerIdentifier
        container = CKContainer(identifier: containerIdentifier)
        directory = CloudCollectionDirectory(database: container.privateCloudDatabase, environment: environment)
    }

    /// The backend constructs the full zone name around the supplied sharing identifier.
    /// Invitations are additionally checked against the backend's exact generated zone ID.
    private static func householdID(in zone: String) -> UUID? {
        guard let marker = zone.range(of: prefix) else { return nil }
        return UUID(uuidString: String(zone[marker.upperBound...].prefix(36)))
    }

    public static func isEnsemblesRoute(_ route: HouseholdCloudRoute) -> Bool {
        householdID(in: route.zoneName) == route.householdID
    }

    public static func isEnsemblesInvitation(_ metadata: CKShare.Metadata) -> Bool {
        householdID(in: metadata.share.recordID.zoneID.zoneName) != nil
    }

    private static func identifier(householdID: UUID, zone: String) -> String? {
        let base = prefix + householdID.uuidString
        guard let range = zone.range(of: base) else { return nil }
        let suffix = zone[range.upperBound...]
        if suffix.hasPrefix(migrationSuffix) {
            guard let id = UUID(uuidString: String(suffix.dropFirst(migrationSuffix.count).prefix(36))) else { return nil }
            return base + migrationSuffix + id.uuidString
        }
        return base
    }

    private static func backend(containerIdentifier: String, identifier: String, owner: String) -> CloudKitFileSystem {
        CloudKitFileSystem(ubiquityContainerIdentifier: containerIdentifier,
                           sharingIdentifier: identifier, shareOwnerName: owner)
    }

    static func fileSystem(for route: HouseholdCloudRoute, containerIdentifier: String) throws -> CloudKitFileSystem {
        guard isEnsemblesRoute(route),
              (route.role == .owner) == (route.ownerRecordName == CKCurrentUserDefaultName),
              (route.role == .owner) == (route.database == .privateDatabase) else { throw DomainError.accessDenied }
        guard let name = identifier(householdID: route.householdID, zone: route.zoneName) else { throw DomainError.accessDenied }
        let fs = backend(containerIdentifier: containerIdentifier, identifier: name, owner: route.ownerRecordName)
        guard fs.recordZoneID == route.zoneID else { throw DomainError.accessDenied }
        return fs
    }

    public func registerOwner(householdID: UUID) -> HouseholdCloudRoute {
        registerOwner(householdID: householdID, sharingIdentifier: Self.prefix + householdID.uuidString)
    }

    /// An interrupted migration leaves an unpublished zone. A later attempt seeds an
    /// independent generation so stale partial baselines cannot overwrite newer offline edits.
    public func registerMigratedOwner(householdID: UUID) -> HouseholdCloudRoute {
        registerOwner(householdID: householdID, sharingIdentifier: Self.prefix + householdID.uuidString + Self.migrationSuffix + UUID().uuidString)
    }

    private func registerOwner(householdID: UUID, sharingIdentifier: String) -> HouseholdCloudRoute {
        let fs = Self.backend(containerIdentifier: containerIdentifier, identifier: sharingIdentifier, owner: CKCurrentUserDefaultName)
        let route = HouseholdCloudRoute(householdID: householdID, role: .owner, database: .privateDatabase, zoneName: fs.recordZoneName)
        routes[householdID] = route
        return route
    }

    public func restore(route: HouseholdCloudRoute) {
        if Self.isEnsemblesRoute(route) { routes[route.householdID] = route }
    }

    public func route(for householdID: UUID) throws -> HouseholdCloudRoute {
        guard let route = routes[householdID] else { throw DomainError.accessDenied }
        return route
    }

    public func invitationHouseholdID(from metadata: CKShare.Metadata) throws -> UUID {
        let zone = metadata.share.recordID.zoneID
        guard metadata.containerIdentifier == containerIdentifier,
              let id = Self.householdID(in: zone.zoneName),
              let name = Self.identifier(householdID: id, zone: zone.zoneName),
              Self.backend(containerIdentifier: containerIdentifier, identifier: name, owner: zone.ownerName).recordZoneID == zone,
              zone.ownerName != CKCurrentUserDefaultName else { throw DomainError.accessDenied }
        return id
    }

    public func acceptShare(metadata: CKShare.Metadata) async throws -> HouseholdShareAcceptance {
        let id = try invitationHouseholdID(from: metadata)
        switch metadata.participantStatus {
        case .accepted: break
        case .pending: try await CloudKitFileSystem.acceptInvitation(toShareWithMetadata: metadata)
        default: throw DomainError.accessDenied
        }
        let zone = metadata.share.recordID.zoneID
        let route = HouseholdCloudRoute(householdID: id, role: .participant, database: .sharedDatabase,
                                        zoneName: zone.zoneName, ownerRecordName: zone.ownerName)
        routes[id] = route
        return HouseholdShareAcceptance(householdID: id, route: route)
    }

    private func share(for route: HouseholdCloudRoute) async throws -> CKShare {
        let fs = try Self.fileSystem(for: route, containerIdentifier: containerIdentifier)
        // Confirm that the zone is already present. Looking at status must never create a zone.
        _ = try await fs.database.recordZone(for: route.zoneID)
        try await fs.connect()
        guard let share = try await fs.retrieveShare(), share.recordID.zoneID == route.zoneID else {
            throw DomainError.cloudBootstrapUnavailable
        }
        return share
    }

    public func createShare(householdID: UUID, title: String) async throws -> HouseholdShareInvitation {
        let route = try route(for: householdID)
        guard route.role == .owner else { throw DomainError.accessDenied }
        let db = container.privateCloudDatabase
        let share = try await share(for: route)
        if share[CKShare.SystemFieldKey.title] as? String != title || share["householdID"] as? String != householdID.uuidString {
            share[CKShare.SystemFieldKey.title] = title as CKRecordValue
            share["householdID"] = householdID.uuidString as CKRecordValue
            _ = try await db.save(share)
        }
        guard let url = share.url else { throw DomainError.cloudBootstrapUnavailable }
        return HouseholdShareInvitation(householdID: householdID, title: title, url: url, route: route)
    }

    public func controllerPreparation(for householdID: UUID) async throws -> CloudKitShareControllerPreparation {
        let share = try await share(for: route(for: householdID))
        return CloudKitShareControllerPreparation(share: share, container: container)
    }

    public func status(for householdID: UUID) async throws -> HouseholdShareStatus {
        guard let route = routes[householdID] else { return HouseholdShareStatus(state: .localOnly) }
        let share = try await share(for: route)
        let shared = share["householdID"] as? String == householdID.uuidString || share.participants.contains { $0.role != .owner }
        return HouseholdShareStatus(state: route.role == .participant ? .participant : (shared ? .ownerShared : .ownerPrivate),
                                    route: route, participantCount: shared ? share.participants.count : 0)
    }

    public func participants(for householdID: UUID) async throws -> [HouseholdCloudParticipant] {
        let route = try route(for: householdID)
        return try await CloudKitHouseholdSharingService.participants(of: share(for: route), route: route, container: container)
    }

    public func revokePendingInvitation(householdID: UUID, cloudIdentity: String) async throws {
        let route = try route(for: householdID)
        guard route.role == .owner else { throw DomainError.accessDenied }
        _ = try await CloudKitHouseholdSharingService.removingPendingParticipant(
            cloudIdentity: cloudIdentity, from: share(for: route), in: container.privateCloudDatabase)
    }

    public func activeCollection() async throws -> CloudCollectionCandidate? {
        if let candidate = try await directory.activeCollection(recordName: Self.manifest) {
            return candidate
        }
        return try await directory.activeCollection()
    }

    public func publishActiveCollection(route: HouseholdCloudRoute, name: String,
                                        replacing expectedHouseholdID: UUID? = nil) async throws {
        if Self.isEnsemblesRoute(route) {
            _ = try Self.fileSystem(for: route, containerIdentifier: containerIdentifier)
        } else {
            guard CloudKitMutationTransport.householdID(fromZoneName: route.zoneName) == route.householdID else {
                throw DomainError.cloudBootstrapUnavailable
            }
        }
        let prior = try await activeCollection()
        if let prior, prior.route != route {
            guard prior.id == expectedHouseholdID else { throw DomainError.conflict }
            // Two owners may concurrently stage distinct generations of the same
            // legacy collection. Only the first published generation becomes live.
            if prior.id == route.householdID, prior.route.role == .owner, route.role == .owner,
               Self.isEnsemblesRoute(prior.route), route.zoneName.contains(Self.migrationSuffix) {
                throw DomainError.conflict
            }
        }
        try await directory.publishActiveCollection(route: route, name: name, replacing: expectedHouseholdID,
                                                      recordName: Self.manifest, priorRoute: prior?.route)
    }

    public func discoverBootstrapCollections() async throws -> [CloudCollectionCandidate] {
        let published = try await directory.activeCollection(recordName: Self.manifest)
        var result: [CloudCollectionCandidate] = []
        for (scope, role) in [(HouseholdCloudDatabase.privateDatabase, HouseholdCloudRole.owner), (.sharedDatabase, .participant)] {
            for zone in try await container.database(with: scope.cloudKitScope).allRecordZones() {
                guard let id = Self.householdID(in: zone.zoneID.zoneName) else { continue }
                let route = HouseholdCloudRoute(householdID: id, role: role, database: scope,
                                                zoneName: zone.zoneID.zoneName, ownerRecordName: zone.zoneID.ownerName)
                if route.zoneName.contains(Self.migrationSuffix), route != published?.route { continue }
                let fs = try Self.fileSystem(for: route, containerIdentifier: containerIdentifier)
                try await fs.connect()
                let identifiers = try await CoreDataEnsemble.retrieveEnsembleIdentifiers(from: fs)
                guard identifiers.contains(id.uuidString) else { continue }
                let share = try await fs.retrieveShare()
                result.append(CloudCollectionCandidate(route: route,
                    name: share?[CKShare.SystemFieldKey.title] as? String ?? id.uuidString))
            }
        }
        return result.sorted { ($0.name, $0.id.uuidString) < ($1.name, $1.id.uuidString) }
    }
}
