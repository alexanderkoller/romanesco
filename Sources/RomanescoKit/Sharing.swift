import Foundation
@preconcurrency import CloudKit

public enum HouseholdCloudRole: String, Codable, Sendable {
    case owner
    case participant
}

public enum HouseholdCloudDatabase: String, Codable, Sendable {
    case privateDatabase
    case sharedDatabase

    public var cloudKitScope: CKDatabase.Scope {
        switch self {
        case .privateDatabase: .private
        case .sharedDatabase: .shared
        }
    }
}

/// The durable routing identity required to reopen a household's CloudKit zone.
/// Participant routes include the owner's record name because shared-zone IDs
/// are not addressable with `CKCurrentUserDefaultName`.
public struct HouseholdCloudRoute: Codable, Hashable, Sendable {
    public var householdID: EntityID
    public var role: HouseholdCloudRole
    public var database: HouseholdCloudDatabase
    public var zoneName: String
    public var ownerRecordName: String

    public init(householdID: EntityID, role: HouseholdCloudRole, database: HouseholdCloudDatabase,
                zoneName: String, ownerRecordName: String = CKCurrentUserDefaultName) {
        self.householdID = householdID
        self.role = role
        self.database = database
        self.zoneName = zoneName
        self.ownerRecordName = ownerRecordName
    }

    public var zoneID: CKRecordZone.ID {
        CKRecordZone.ID(zoneName: zoneName, ownerName: ownerRecordName)
    }
}

public struct HouseholdShareInvitation: Sendable, Equatable {
    public var householdID: EntityID
    public var title: String
    public var url: URL
    public var route: HouseholdCloudRoute

    public init(householdID: EntityID, title: String, url: URL, route: HouseholdCloudRoute) {
        self.householdID = householdID
        self.title = title
        self.url = url
        self.route = route
    }
}

public struct HouseholdShareAcceptance: Codable, Sendable, Equatable {
    public var householdID: EntityID
    public var route: HouseholdCloudRoute

    public init(householdID: EntityID, route: HouseholdCloudRoute) {
        self.householdID = householdID
        self.route = route
    }
}

/// The CloudKit values an app target passes to `UICloudSharingController`.
/// CloudKit objects are documented as usable across queues; the wrapper makes
/// that boundary explicit without importing UIKit into the model package.
public struct CloudKitShareControllerPreparation: @unchecked Sendable {
    public let share: CKShare
    public let container: CKContainer

    public init(share: CKShare, container: CKContainer) {
        self.share = share
        self.container = container
    }
}

public struct HouseholdShareStatus: Sendable, Equatable {
    public enum State: String, Sendable { case localOnly, ownerPrivate, ownerShared, participant }
    public var state: State
    public var route: HouseholdCloudRoute?
    public var participantCount: Int

    public init(state: State, route: HouseholdCloudRoute? = nil, participantCount: Int = 0) {
        self.state = state
        self.route = route
        self.participantCount = participantCount
    }
}

public struct HouseholdCloudParticipant: Sendable, Equatable, Identifiable {
    public enum Role: String, Sendable { case owner, member }
    public enum State: String, Sendable { case pending, accepted, removed, unknown }
    public var id: String { cloudIdentity }
    public var cloudIdentity: String
    public var suggestedName: String?
    public var role: Role
    public var state: State
    public var isCurrentUser: Bool

    public init(cloudIdentity: String, suggestedName: String?, role: Role, state: State,
                isCurrentUser: Bool) {
        self.cloudIdentity = cloudIdentity
        self.suggestedName = suggestedName
        self.role = role
        self.state = state
        self.isCurrentUser = isCurrentUser
    }
}

public protocol HouseholdCloudRouteProvider: Sendable {
    func route(for householdID: EntityID) async throws -> HouseholdCloudRoute
}

public protocol HouseholdSharingService: HouseholdCloudRouteProvider {
    func registerOwner(householdID: EntityID) async -> HouseholdCloudRoute
    func createShare(householdID: EntityID, title: String) async throws -> HouseholdShareInvitation
    func invitationHouseholdID(from metadata: CKShare.Metadata) async throws -> EntityID
    func acceptShare(metadata: CKShare.Metadata) async throws -> HouseholdShareAcceptance
    func restore(route: HouseholdCloudRoute) async
    func status(for householdID: EntityID) async throws -> HouseholdShareStatus
    func participants(for householdID: EntityID) async throws -> [HouseholdCloudParticipant]
}

public actor InMemoryHouseholdSharingService: HouseholdSharingService {
    private var routes: [EntityID: HouseholdCloudRoute] = [:]
    private var invitations: [EntityID: HouseholdShareInvitation] = [:]

    public init() {}

    public func registerOwner(householdID: EntityID) -> HouseholdCloudRoute {
        let route = HouseholdCloudRoute(householdID: householdID, role: .owner, database: .privateDatabase,
                                        zoneName: Self.zoneName(for: householdID))
        routes[householdID] = route
        return route
    }

    public func createShare(householdID: EntityID, title: String) throws -> HouseholdShareInvitation {
        let route = routes[householdID] ?? registerOwner(householdID: householdID)
        let url = URL(string: "https://icloud.example.invalid/share/\(householdID.uuidString.lowercased())")!
        let invitation = HouseholdShareInvitation(householdID: householdID, title: title, url: url, route: route)
        invitations[householdID] = invitation
        return invitation
    }

    public func invitationHouseholdID(from metadata: CKShare.Metadata) throws -> EntityID {
        guard let householdID = Self.householdID(in: metadata.share) else {
            throw DomainError.validation("The CloudKit invitation does not identify a household")
        }
        return householdID
    }

    public func acceptShare(metadata: CKShare.Metadata) throws -> HouseholdShareAcceptance {
        guard
            let householdID = Self.householdID(in: metadata.share)
        else {
            throw DomainError.validation("The CloudKit invitation does not identify a household")
        }
        let zoneID = metadata.share.recordID.zoneID
        let route = HouseholdCloudRoute(householdID: householdID, role: .participant, database: .sharedDatabase,
                                        zoneName: zoneID.zoneName, ownerRecordName: zoneID.ownerName)
        routes[householdID] = route
        return HouseholdShareAcceptance(householdID: householdID, route: route)
    }

    /// Test and restoration entry point that avoids manufacturing CKShare metadata.
    public func restore(route: HouseholdCloudRoute) { routes[route.householdID] = route }

    public func route(for householdID: EntityID) throws -> HouseholdCloudRoute {
        guard let route = routes[householdID] else {
            throw DomainError.storage("No CloudKit route is registered for this household.")
        }
        return route
    }

    public func status(for householdID: EntityID) -> HouseholdShareStatus {
        guard let route = routes[householdID] else { return HouseholdShareStatus(state: .localOnly) }
        let state: HouseholdShareStatus.State
        switch route.role {
        case .owner:
            state = invitations[householdID] == nil ? .ownerPrivate : .ownerShared
        case .participant:
            state = .participant
        }
        return HouseholdShareStatus(state: state, route: route,
                                    participantCount: invitations[householdID] == nil ? 0 : 1)
    }

    public func participants(for householdID: EntityID) -> [HouseholdCloudParticipant] { [] }

    public static func zoneName(for householdID: EntityID) -> String {
        "household-\(householdID.uuidString.lowercased())"
    }

    public static func householdID(in share: CKShare) -> EntityID? {
        if let raw = share["householdID"] as? String, let value = EntityID(uuidString: raw) { return value }
        let zoneName = share.recordID.zoneID.zoneName
        guard zoneName.hasPrefix("household-") else { return nil }
        return EntityID(uuidString: String(zoneName.dropFirst("household-".count)))
    }
}

public actor CloudKitHouseholdSharingService: HouseholdSharingService {
    private let container: CKContainer
    private let privateDatabase: CKDatabase
    private var routes: [EntityID: HouseholdCloudRoute] = [:]
    private var shares: [EntityID: CKShare] = [:]

    public init(containerIdentifier: String) {
        container = CKContainer(identifier: containerIdentifier)
        privateDatabase = container.privateCloudDatabase
    }

    public func registerOwner(householdID: EntityID) -> HouseholdCloudRoute {
        let route = HouseholdCloudRoute(householdID: householdID, role: .owner, database: .privateDatabase,
                                        zoneName: InMemoryHouseholdSharingService.zoneName(for: householdID))
        routes[householdID] = route
        return route
    }

    public func restore(route: HouseholdCloudRoute) { routes[route.householdID] = route }

    public func route(for householdID: EntityID) throws -> HouseholdCloudRoute {
        guard let route = routes[householdID] else {
            throw DomainError.storage("No CloudKit route is registered for this household.")
        }
        return route
    }

    public func createShare(householdID: EntityID, title: String) async throws -> HouseholdShareInvitation {
        let route = routes[householdID] ?? registerOwner(householdID: householdID)
        guard route.role == .owner else { throw DomainError.accessDenied }
        let zone = CKRecordZone(zoneID: route.zoneID)
        _ = try await privateDatabase.modifyRecordZones(saving: [zone], deleting: [])

        let savedShare: CKShare
        if let existing = try await existingShare(for: route) {
            if existing[CKShare.SystemFieldKey.title] as? String == title {
                savedShare = existing
            } else {
                existing[CKShare.SystemFieldKey.title] = title as CKRecordValue
                guard let updated = try await privateDatabase.save(existing) as? CKShare else {
                    throw DomainError.storage("CloudKit did not return an updated share record.")
                }
                savedShare = updated
            }
        } else {
            let share = CKShare(recordZoneID: route.zoneID)
            share[CKShare.SystemFieldKey.title] = title as CKRecordValue
            share["householdID"] = householdID.uuidString as CKRecordValue
            share.publicPermission = .none
            do {
                guard let saved = try await privateDatabase.save(share) as? CKShare else {
                    throw DomainError.storage("CloudKit did not return a share record.")
                }
                savedShare = saved
            } catch let error as CKError where error.code == .serverRecordChanged {
                // A previous launch or another device may have shared the zone after
                // our initial lookup. Zone-wide shares have one stable record ID, so
                // recover that record instead of surfacing a duplicate-insert error.
                guard let existing = try await existingShare(for: route) else { throw error }
                savedShare = existing
            }
        }
        guard let url = savedShare.url else {
            throw DomainError.storage("CloudKit did not return an invitation URL.")
        }
        shares[householdID] = savedShare
        return HouseholdShareInvitation(householdID: householdID, title: title, url: url, route: route)
    }

    static func shareRecordID(for route: HouseholdCloudRoute) -> CKRecord.ID {
        CKRecord.ID(recordName: CKRecordNameZoneWideShare, zoneID: route.zoneID)
    }

    private func existingShare(for route: HouseholdCloudRoute) async throws -> CKShare? {
        do {
            let database = container.database(with: route.database.cloudKitScope)
            let record = try await database.record(for: Self.shareRecordID(for: route))
            guard let share = record as? CKShare else {
                throw DomainError.storage("The CloudKit zone-wide share record has an unexpected type.")
            }
            return share
        } catch let error as CKError where error.code == .unknownItem {
            return nil
        }
    }

    public func acceptShare(metadata: CKShare.Metadata) async throws -> HouseholdShareAcceptance {
        guard
            let householdID = InMemoryHouseholdSharingService.householdID(in: metadata.share)
        else {
            throw DomainError.validation("The CloudKit invitation does not identify a household")
        }
        switch metadata.participantStatus {
        case .pending:
            _ = try await container.accept(metadata)
        case .accepted:
            break
        default:
            throw DomainError.accessDenied
        }
        let zoneID = metadata.share.recordID.zoneID
        let route = HouseholdCloudRoute(householdID: householdID, role: .participant, database: .sharedDatabase,
                                        zoneName: zoneID.zoneName, ownerRecordName: zoneID.ownerName)
        routes[householdID] = route
        shares[householdID] = metadata.share
        return HouseholdShareAcceptance(householdID: householdID, route: route)
    }

    public func invitationHouseholdID(from metadata: CKShare.Metadata) throws -> EntityID {
        guard let householdID = InMemoryHouseholdSharingService.householdID(in: metadata.share) else {
            throw DomainError.validation("The CloudKit invitation does not identify a household")
        }
        return householdID
    }

    public func controllerPreparation(for householdID: EntityID) async throws -> CloudKitShareControllerPreparation {
        let route = try route(for: householdID)
        let share: CKShare?
        if let loaded = shares[householdID] {
            share = loaded
        } else {
            share = try await existingShare(for: route)
        }
        guard let share else {
            throw DomainError.storage("No CloudKit share is loaded for this household.")
        }
        shares[householdID] = share
        return CloudKitShareControllerPreparation(share: share, container: container)
    }

    public func status(for householdID: EntityID) async throws -> HouseholdShareStatus {
        guard let route = routes[householdID] else { return HouseholdShareStatus(state: .localOnly) }
        guard route.role == .owner else {
            return HouseholdShareStatus(state: .participant, route: route)
        }
        let share: CKShare?
        if let loaded = shares[householdID] {
            share = loaded
        } else {
            share = try await existingShare(for: route)
        }
        if let share { shares[householdID] = share }
        return HouseholdShareStatus(
            state: share == nil ? .ownerPrivate : .ownerShared,
            route: route,
            participantCount: share?.participants.count ?? 0
        )
    }


    public func participants(for householdID: EntityID) async throws -> [HouseholdCloudParticipant] {
        let route = try route(for: householdID)
        guard let share = try await existingShare(for: route) ?? shares[householdID] else { return [] }
        shares[householdID] = share
        let currentRecordName = (try? await container.userRecordID())?.recordName
        let formatter = PersonNameComponentsFormatter()
        return share.participants.compactMap { participant in
            guard let identity = participant.userIdentity.userRecordID?.recordName else { return nil }
            let suggestedName = participant.userIdentity.nameComponents.flatMap { components in
                let value = formatter.string(from: components).trimmingCharacters(in: .whitespacesAndNewlines)
                return value.isEmpty ? nil : value
            }
            let state: HouseholdCloudParticipant.State = switch participant.acceptanceStatus {
            case .pending: .pending
            case .accepted: .accepted
            case .removed: .removed
            case .unknown: .unknown
            @unknown default: .unknown
            }
            return HouseholdCloudParticipant(
                cloudIdentity: identity,
                suggestedName: suggestedName,
                role: participant.role == .owner ? .owner : .member,
                state: state,
                isCurrentUser: identity == currentRecordName
            )
        }.sorted {
            if $0.role != $1.role { return $0.role == .owner }
            if $0.isCurrentUser != $1.isCurrentUser { return $0.isCurrentUser }
            return ($0.suggestedName ?? $0.cloudIdentity).localizedStandardCompare(
                $1.suggestedName ?? $1.cloudIdentity
            ) == .orderedAscending
        }
    }
}
