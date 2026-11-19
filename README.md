# Romanesco

**Romanesco is the official app and product name.** The repository's enclosing workspace directory retains a historical name; use Romanesco in all source code, identifiers, documentation, builds, and product references.

Native SwiftUI replacement for Paprika, following [the app design](docs/app-design.md) and [implementation plan](docs/implementation-plan.md).

Implemented through the M4 feature slice:

- four-tab iPhone shell and household onboarding;
- recipe library, title-only search, sorting, category filtering, detail, editing and deletion;
- category creation, assignment and deletion;
- direct `.paprikarecipes` and extracted JSON migration;
- explicit clipboard URL/text import with an editable review screen;
- shopping list, manual items, selected recipe ingredients, quantity/unit aggregation, persistent aisle ordering, editing, purchase state and clear-purchased;
- recipe scaling in detail and cooking views, with device-local metric/US display preferences, a sourced dry-cup weight catalogue, and explicit review/correction of uncertain conversions;
- Core Data persistence and Ensembles 3.1.0 replication through CloudKit, with support for existing SQLite v6 collections during migration;
- weekly meal planning, photos and cooking mode, portable recovery backups, revision/conflict tools;
- CloudKit sharing for two iCloud accounts, native invitation acceptance, shared-database routing and hash-verified recipe photos;
- simulator UI automation for the critical local workflow, dark mode and accessibility Dynamic Type.

For a fresh checkout, install the three verified Ensembles 3.1.0 release archives locally. Supply the directory containing `Ensembles.xcframework.zip`, `EnsemblesCloudKit.xcframework.zip`, and `EnsemblesLocalFile.xcframework.zip` (short names such as `Ensembles.zip` also work). The local-file transport is used by the tests. The installer verifies the release checksums. Xcode and Swift Package Manager use the resulting local frameworks.

Generate and build the project:

```sh
Scripts/install-ensembles.sh /path/to/archives
xcodegen generate
xcodebuild -project Romanesco.xcodeproj -scheme Romanesco \
  -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath /private/tmp/RomanescoDerived \
  CODE_SIGNING_ALLOWED=NO build
```

Run core tests on macOS (useful when no iOS runtime is installed):

```sh
swift test
```

Local-only v6 collections migrate on opening. Romanesco verifies the new store against the old records and photo hashes before selecting it. An existing cloud collection continues using its current route until the owner chooses **Sammlung auf Ensembles umstellen** under **Einstellungen → Teilen & Synchronisieren**. Update and sync all participating devices before that switch. The owner migration verifies a fresh cloud download and saves a recovery archive. Participants then join using a new invitation.

For distribution, verify the Ensembles record types and indexes in the app container’s Development environment and deploy the schema to Production before enabling the new route for TestFlight or App Store installations.

The production build uses the Romanesco App ID `de.akoller.romanesco` with the already-provisioned shared CloudKit container `iCloud.de.akoller.saffron` and its matching key-value-store identity. CloudKit device validation still requires that container to be associated with the Romanesco App ID in Apple Developer and requires two physical devices signed into separate iCloud accounts. CloudKit composition is intentionally disabled in unsigned simulator builds because `CKContainer` requires signed entitlements.

