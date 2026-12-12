# Developing Romanesco

This page collects the build and maintenance notes that used to live in the
README. Product and engineering rules for contributors (and coding agents) are in
[AGENTS.md](AGENTS.md).

## Project layout

- `Sources/RomanescoKit`: domain model, parsers, unit conversion, persistence,
  sync and portable export. Testable without launching the app.
- `Sources/RomanescoApp`: SwiftUI app for iPhone and Mac.
- `Tests/RomanescoKitTests`: unit tests for `RomanescoKit`.
- `UITests`: simulator UI tests.
- `project.yml`: source of the generated `Romanesco.xcodeproj` (XcodeGen).

## Build

Romanesco synchronizes through [Ensembles](https://ensembles.io) 3.1.0. For a
fresh checkout, install the three verified Ensembles 3.1.0 release archives
locally. Supply the directory containing `Ensembles.xcframework.zip`,
`EnsemblesCloudKit.xcframework.zip` and `EnsemblesLocalFile.xcframework.zip`
(short names such as `Ensembles.zip` also work). The installer verifies the
release checksums; Xcode and Swift Package Manager then use the local
frameworks. The local-file transport is used by the tests.

```sh
Scripts/install-ensembles.sh /path/to/archives
xcodegen generate
xcodebuild -project Romanesco.xcodeproj -scheme Romanesco \
  -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath /private/tmp/RomanescoDerived \
  CODE_SIGNING_ALLOWED=NO build
```

CloudKit is intentionally disabled in unsigned simulator builds, because
`CKContainer` requires signed entitlements. Use the `Romanesco Local` scheme for
a phone signed with a free Personal Team; it has no iCloud capabilities.

## Test

Core tests run on macOS, which is useful when no iOS runtime is installed:

```sh
swift test
```

## Storage migration

Local-only SQLite v6 collections migrate when they are opened. Romanesco
verifies the new store against the old records and photo hashes before
selecting it.

An existing cloud collection keeps its current route until the owner chooses
**Sammlung auf Ensembles umstellen** under **Einstellungen → Teilen &
Synchronisieren**. Update and sync all participating devices before that
switch. The owner migration verifies a fresh cloud download and saves a
recovery archive. Participants then join using a new invitation.

## Distribution

Before enabling the Ensembles route for TestFlight or App Store installations,
verify the Ensembles record types and indexes in the container's Development
environment and deploy the schema to Production.

The production build uses the App ID `de.akoller.romanesco` with the
already-provisioned shared CloudKit container `iCloud.de.akoller.saffron` and
its matching key-value-store identity. CloudKit device validation requires that
container to be associated with the Romanesco App ID in Apple Developer, and two
physical devices signed into separate iCloud accounts.

TestFlight uploads go through `Scripts/testflight.sh --upload` (iPhone) and
`Scripts/testflight.sh --mac --upload` (Mac).
