# Romanesco

**Romanesco is the official app and product name.** The repository's enclosing workspace directory retains a historical name; use Romanesco in all source code, identifiers, documentation, builds, and product references.

Native SwiftUI replacement for Paprika, following [the app design](docs/app-design.md) and [implementation plan](docs/implementation-plan.md).

Implemented through the M4 feature slice:

- four-tab iPhone shell and household onboarding;
- recipe library, search, sorting, category filtering, detail, editing and deletion;
- category creation, assignment and deletion;
- direct `.paprikarecipes` and extracted JSON migration;
- explicit clipboard URL/text import with an editable review screen;
- shopping list, manual items, selected recipe ingredients, quantity/unit aggregation, persistent aisle ordering, editing, purchase state and clear-purchased;
- recipe scaling in detail and cooking views, with device-local metric/US display preferences, a sourced dry-cup weight catalogue, and explicit review/correction of uncertain conversions;
- atomic local persistence with an outbox, deterministic fake synchronization and a CloudKit custom-zone transport.
- weekly meal planning, photos and cooking mode, portable recovery backups, revision/conflict tools;
- CloudKit zone sharing for two iCloud accounts, native invitation acceptance, shared-database routing and CKAsset photo transfer;
- simulator UI automation for the critical local workflow, dark mode and accessibility Dynamic Type.

Generate and build the project:

```sh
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

The production build uses the Romanesco App ID `de.akoller.romanesco` with the already-provisioned shared CloudKit container `iCloud.de.akoller.saffron` and its matching key-value-store identity. CloudKit device validation still requires that container to be associated with the Romanesco App ID in Apple Developer and requires two physical devices signed into separate iCloud accounts. CloudKit composition is intentionally disabled in unsigned simulator builds because `CKContainer` requires signed entitlements.

