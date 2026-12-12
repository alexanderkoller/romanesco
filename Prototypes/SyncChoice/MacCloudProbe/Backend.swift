import CloudKit
import EnsemblesCloudKit
import Foundation
import Security

/// The two replicas share only this run's private development zone.
func makeLiveBackend(root: URL) async throws -> CloudKitFileSystem {
    let identifier = "iCloud.de.akoller.romanesco"
    let task = SecTaskCreateFromSelf(nil)!
    let environment = SecTaskCopyValueForEntitlement(task, "com.apple.developer.icloud-container-environment" as CFString, nil)
    guard environment as? String == "Development" else { throw ProbeError("Development entitlement required") }
    let name = "RomanescoProbe-" + root.lastPathComponent
    let fs = CloudKitFileSystem(ubiquityContainerIdentifier: identifier, sharingIdentifier: name,
                                shareOwnerName: CKCurrentUserDefaultName)
    guard fs.database.databaseScope == .private, let zone = fs.recordZoneID,
          zone.zoneName.contains(name) else { throw ProbeError("Expected run-specific private zone") }
    guard try await fs.container.accountStatus() == .available else { throw ProbeError("iCloud account unavailable") }
    if CommandLine.arguments.last == "inspect-zone" {
        let confirmed = try await fs.database.recordZone(for: zone)
        if let shareID = confirmed.share?.recordID {
            let record = try await fs.database.record(for: shareID)
            guard let share = record as? CKShare else { throw ProbeError("Unexpected share record") }
            print("Server zone share exists; participants=\(share.participants.count), public access=\(share.publicPermission.rawValue)")
        } else {
            print("Server confirms run zone exists without a zone-wide share")
        }
        try await fs.connect()
        if let ownerShare = try await fs.retrieveShare() {
            let confirmed = try await fs.database.record(for: ownerShare.recordID)
            guard let savedShare = confirmed as? CKShare, savedShare.recordID.zoneID == zone else {
                throw ProbeError("Owner share does not match the collection zone")
            }
            guard savedShare.publicPermission == .none, savedShare.participants.count == 1,
                  savedShare.participants.first?.role == .owner else {
                throw ProbeError("Unexpected participant or public permission on synthetic share")
            }
            print("Server confirms private owner-only share in the original zone")
        } else {
            throw ProbeError("No owner share available through Ensembles")
        }
        exit(0)
    }
    return fs
}
