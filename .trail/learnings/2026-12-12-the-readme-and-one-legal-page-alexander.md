---
title: "The README and one legal page on GitHub are the only public pages, and the legal page lists only data flows the app can actually reach"
author: Alexander
date: 2026-12-12
branch: main
cost: { minutes: 4, tokens: 42092 }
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
---

## Decided
- No website: the README is the project homepage, and LEGAL.md holds the Impressum and privacy notice (English and German). The owner wants everything on GitHub; site/ is no longer the public page.
- The privacy notice covers iPhone and Mac. Reachable data flows: local storage; iCloud (CloudKit) sync and sharing in the user's own account, which also shows invitees the member name; web import fetching pages and photos directly from the website; Apple Intelligence on the device.
- ChatGPT is not listed: the Mac AI planner is hidden from the sidebar, so no ChatGPT data flow is reachable. Add it back only if the planner ships.
- Impressum with name and email only, non-commercial: the owner checked this and it is final. Licence: Apache 2.0.

## Watch out
- Keep the README and LEGAL.md consistent whenever a feature changes what data leaves the device.

In the code: Sources/RomanescoApp/RootView.swift (Destination.visibleCases excludes .aiPlanner), Sources/RomanescoApp/ChatGPTIntegration.swift, LEGAL.md, README.md, .github/readme/.
