---
title: "The privacy notice must list every way app data leaves the device, including the Mac-only ChatGPT planner"
author: Alexander
date: 2026-12-12
branch: main
cost: { minutes: 4, tokens: 111042 }
id: l-4e92f46f
scope: repo
status: active
src: agent
touches:
  - AGENTS.md
  - GEMINI.md
  - Romanesco.xcodeproj/project.pbxproj
  - Sources/RomanescoApp/CupWeightInference.swift
  - Sources/RomanescoApp/HouseholdViews.swift
  - Sources/RomanescoApp/Localizable.xcstrings
  - Sources/RomanescoApp/MacAIPlannerView.swift
  - Sources/RomanescoApp/PlanningViews.swift
  - Sources/RomanescoApp/RecipeViews.swift
  - Sources/RomanescoApp/RomanescoApp.swift
---

## Decided
- The app privacy notice (repo root, English + German) describes the app, not just the website. Verified data flows, December 2026:
  - Local storage on device; optional iCloud (CloudKit via Ensembles) in the user's own account, plus a small configuration record in the iCloud key-value store. Shared collections expose data and the member display name to invitees.
  - URL import fetches the page and photo directly from the website on the device (the site sees the IP). The clipboard is read only via PasteButton.
  - Photos only through the system PhotosPicker.
  - Apple Intelligence (FoundationModels) runs on the device: cup-weight suggestions; on Mac also time estimates and the AI planner.
  - ChatGPT is Mac-only and opt-in (the user connects their own account via OAuth). Requests carry chat messages, standing preferences, protected meals, and candidate recipes' name, ingredient summary, time, difficulty, rating and last-planned date; sent with store:false; tokens in the Keychain; "Verbindung trennen" disconnects.
- No analytics, ads or tracking SDKs; the privacy manifest declares no collected data.
- The README is now an end-user page; build and migration notes moved to DEVELOPMENT.md.

## Watch out
- The website's legal pages (site/lib/legal-copy.typ) cover only the website and omit ChatGPT and web import; keep them in step with PRIVACY.md.
- There is no LICENSE file yet, so do not call the repo open source in user-facing copy until one exists.
- The Impressum has name and email only, at the owner's request; § 5 DDG normally also requires a postal address.
- The "demo" UI-test seed (a single Test-Pasta, no photos) is unusable for marketing screenshots.

In the code: Sources/RomanescoApp/ChatGPTIntegration.swift (endpoints, store:false, Keychain), Sources/RomanescoApp/AppleIntelligenceMealPlanner.swift prompt(for:), Sources/RomanescoKit/PublicHTTPClient.swift, Sources/RomanescoApp/ImportCategoryViews.swift (PasteButton), Sources/RomanescoKit/CloudConfiguration.swift (NSUbiquitousKeyValueStore), PRIVACY.md, IMPRESSUM.md, notes/2026-12-12-release-screenshot-plan.md.
