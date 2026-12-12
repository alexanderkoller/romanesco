---
title: "The README and one legal page on GitHub are the only public pages, and the legal page lists only data flows the app can actually reach"
author: Alexander
date: 2026-12-12
branch: main
cost: { minutes: 21, tokens: 174563 }
id: l-248dd7bd
scope: repo
status: active
replaces: l-4e92f46f
src: agent
touches:
  - notes/screenshot-plan.md
  - LEGAL.md
  - Sources/RomanescoApp/RootView.swift
  - Sources/RomanescoApp/ChatGPTIntegration.swift
  - README.md
  - Parked/AIMealPlanner/App/AppModel+AIPlanner.swift
  - Parked/AIMealPlanner/App/AppModel+RecipeTimeAnalysis.swift.txt
  - Parked/AIMealPlanner/App/RecipeDetail+TimeEstimates.swift.txt
  - Parked/AIMealPlanner/README.md
  - Scripts/showcase-simulator.sh
---

## Decided
- No website: the README is the project homepage, and LEGAL.md holds the Impressum and privacy notice (English and German). The owner wants everything on GitHub; site/ is no longer the public page.
- The privacy notice covers iPhone and Mac. Reachable data flows: local storage; iCloud (CloudKit) sync and sharing in the user's own account, which also shows invitees the member name; web import fetching pages and photos directly from the website; Apple Intelligence on the device.
- ChatGPT is not listed: the Mac AI planner is hidden from the sidebar, so no ChatGPT data flow is reachable. Add it back only if the planner ships.
- Impressum with name and email only, non-commercial: the owner checked this and it is final. Licence: Apache 2.0.
- Ensembles 3 is a remote Swift package (github.com/mentalfaculty/Ensembles3), pinned to exactly 3.1.4 in both Package.swift and project.yml; there is no Vendor/ folder or install script any more. The package's checksums for 3.1.0 matched the old install script's digests, so it was always the same vendor binaries.
- 3.1.4 was checked against 3.1.0: no cloud/event-store format change, and a 3.1.0 device and a 3.1.4 device share one collection in both directions (verified with a throwaway two-build harness over one LocalCloudFileSystem folder).
- Licence: Ensembles 3 is proprietary; Romanesco uses only free components (Ensembles, EnsemblesCloudKit, EnsemblesLocalFile in tests). No attribution is required.

## Watch out
- Keep the README and LEGAL.md consistent whenever a feature changes what data leaves the device.

In the code: Sources/RomanescoApp/RootView.swift (Destination.visibleCases excludes .aiPlanner), Sources/RomanescoApp/ChatGPTIntegration.swift, LEGAL.md, README.md, .github/readme/.
- Keep the two version pins identical; regenerate with xcodegen and keep both Package.resolved files (root and xcodeproj workspace).
- Two EnsemblesReplication engines on the same store at once fail with "Could not open the synchronization history" (locked event store). In tests, release the old engine before reopening, to simulate a relaunch.
- Simulator builds never use Ensembles (#if !targetEnvironment(simulator)); UI tests use in-memory sync, so UI failures are not Ensembles regressions. iOS-simulator unit tests that read repo files fail with permission errors when the repo is under ~/Documents.

In the code: Package.swift, project.yml (packages: Ensembles3), Sources/RomanescoKit/EnsemblesReplication.swift init, Tests/RomanescoKitTests/EnsemblesReplicationTests.swift testReceivedDeletionsStayDeletedAcrossLaterSavesAndRestart.
