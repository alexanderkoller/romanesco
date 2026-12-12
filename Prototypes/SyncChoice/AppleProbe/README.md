# Apple CloudKit comparison probe

This standalone iOS target uses one synthetic recipe as the root of a CloudKit share. A recipe has a stable ID, two independently editable text attributes, and the bytes of a one-pixel PNG. Each milk addition is a separate child object with its own UUID. The two stores represent the current account’s private data and other owners’ shared data. The screen shows the store, recipe ID, photo SHA-256, and sorted addition IDs, so an observer can compare actual content.

## Build and local checks

From this directory on a Mac with Xcode and XcodeGen installed:

```sh
xcodegen generate
xcodebuild -scheme AppleSyncProbe -destination 'generic/platform=iOS Simulator' build
xcodebuild -scheme AppleSyncProbe -destination 'platform=iOS Simulator,name=iPhone 17' -parallel-testing-enabled NO test
xcrun swiftc Sources/ProbeStore.swift Checks/main.swift -o /tmp/apple-probe-check
/tmp/apple-probe-check
```

The UI test supplies `--local` and an isolated store ID. To explore interactively without CloudKit, pass `--local` in the Run scheme. The macOS check opens both SQLite stores with mirroring disabled. It validates persistence, photo bytes, separate addition identities and private/shared store isolation across reopening.

## Two-account experiment

Use development-signed installations and a **dedicated development CloudKit container**. The target specifies `de.akoller.romanesco.syncprobe.apple` and `iCloud.de.akoller.romanesco.syncprobe.apple`. Provision these for your team with CloudKit and push notifications, or replace both identifiers with your own scratch identifiers in the project, entitlements, and ProbeStore. Use the same container on all peers. The ordinary app launch enables mirroring. The probe never reads Romanesco’s local store.

1. On owner A, create exactly one synthetic recipe and record its ID and photo digest. On another installation signed in as A, wait for the identical private recipe before creating any invitation. Expected photo SHA-256 is `677bb1ab49d29a53b5c9665c547c3302fa0f1cb29c084448e56ba5235c1b4581`.
2. On participant B, create an unrelated private fixture. On A, use **Manage share** to invite B with editing permission. Accept on B. Check the shared-store row has A’s ID and B’s private fixture is still private. Check that A did not acquire B’s private recipe.
3. Disconnect both phones. On A change the title and add one milk. On B change the directions on the shared recipe and add one milk. Record the two addition IDs. Reconnect in reverse order. Wait for both installations to show the changed title and directions and exactly the two recorded IDs.
4. Start a clean installation on a third device or simulator signed in as B. During its first import terminate and relaunch the probe. Wait for the complete shared fixture and compare the recipe ID, photo digest, text, and both addition IDs. Apple controls scheduling. **Refresh local view** rereads local state. A successful export event is only evidence for the exporting device.
5. Take B offline and make a pending addition. On A use **Manage share** to remove B. Reconnect B and record the import/export events, whether B’s shared row disappears, whether A receives the queued addition, and whether B’s private fixture survives. The probe deliberately exposes this behavior for measurement. It has no recovery policy for orphaned local edits.

Record observed outcomes and elapsed time on each peer. The standalone probe shares one recipe graph; collection-level graph membership, full migration, portable backups, larger assets, and interactive conflict recovery require separate work.

[Apple’s sample for sharing Core Data between iCloud accounts](https://developer.apple.com/documentation/coredata/sharing-core-data-objects-between-icloud-users)

## Signed Mac one-account trial

`MacLive/run.sh` uses the existing Romanesco developer profile and signs a temporary probe for **Development** in `iCloud.de.akoller.romanesco`. It verifies the signed entitlements, lists the current account’s private zones, and stops before loading a mirrored store if a native Core Data zone already exists. The script requires explicit access to the signed-in Mac account. It preserves its run directory and cloud records for inspection, so a second run against that account will encounter the occupancy guard. No external packages are required.

Each peer runs in a separate process with its own private/shared SQLite files. Both edit while mirroring is disabled, then reopen with mirroring enabled. The check compares the exact recipe ID, title, directions, photo bytes, and the set of recorded addition IDs. The script also requests a share with zero invitees and reads it back from CloudKit. All network stages have a time limit. The single-account trial exercises owner-side sharing and fresh private import; invitation acceptance and revocation require another iCloud account.

On 18 November 2026 the live Mac probe found four existing private zones and zero native Core Data zones before first use. The second installation recovered the owner’s recipe privately, before creation of any share. Both installations preserved both offline edits, the photo and two distinct additions after mirroring resumed. CloudKit returned the owner-only share, and the empty third installation then recovered the same complete fixture. The first attempt to create a share exposed a deadlock in the diagnostic observer, which delivered notifications synchronously to the main queue while the sharing API was waiting for the mirroring queue. Switching the observer to the posting queue allowed the same fixture to finish. Cross-account sharing and recovery of revoked participants’ pending edits remain untested.
