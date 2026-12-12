# Parked: AI meal planner (ChatGPT and Apple Intelligence)

This folder holds two Mac-only features:

- **The AI meal planner.** The "KI-Planer" sidebar page, where you chat with ChatGPT
  or the on-device Apple Intelligence model to draft a week of meals.
- **Recipe time analysis.** It fed the planner. A background queue had Apple
  Intelligence estimate each recipe's preparation, cooking and total time and judge
  whether it suits dinner. Recipe detail showed the estimates next to the authored
  times.

Nothing in this folder is compiled, tested or shipped:
- `project.yml` and `Package.swift` only build `Sources/`, `Tests/` and `UITests/`.
- These files are kept so the feature can come back without rewriting it.

## Why it was moved out

- **It wasn't shipping.** For release 1.0 (December 2026) the planner was already
  hidden from the Mac sidebar.
- **The time analysis no longer earned its place without the planner.** It ran a
  background model queue over the whole library on every Mac launch. Recipe detail now
  shows only the times the recipe itself states.
- **It forced an entitlement on the Mac app.** ChatGPT sign-in is an OAuth flow that
  receives its callback on a local HTTP listener at `http://127.0.0.1:<port>/auth/callback`
  (`ChatGPTLoopbackListener`). The sandboxed Mac app may only listen like that with
  `com.apple.security.network.server`. That entitlement let the app accept incoming
  network connections, which no shipping feature needs.
- **It made the privacy notice harder to keep accurate.** `LEGAL.md` lists only data
  flows the app can actually reach. With the code gone, nothing can send recipes to
  OpenAI by accident.

## What is here

| File | Came from | What it does |
| --- | --- | --- |
| `App/MacAIPlannerView.swift` | `Sources/RomanescoApp/` | Mac planner page, chat UI, draft cards, recipe picker, and the "LLM-Kommunikation" diagnostics view (`ChatGPTCommunicationDiagnosticsView`). |
| `App/ChatGPTIntegration.swift` | `Sources/RomanescoApp/` | Connection controller, OAuth with PKCE, the loopback listener, Keychain credential store, Responses API streaming, and the communication trace. |
| `App/AppleIntelligenceMealPlanner.swift` | `Sources/RomanescoApp/` | The `MealPlanGenerating` protocol and the on-device FoundationModels generator. |
| `App/AppModel+AIPlanner.swift` | the `AppModel` class in `RomanescoApp.swift` | `mealPlanningProvider` and `acceptMealPlanningDraft(_:)`. |
| `App/AppleIntelligenceRecipeTimeAnalyzer.swift` | `Sources/RomanescoApp/` | The `RecipeTimeAnalyzing` protocol and its FoundationModels analyzer (times plus dinner suitability). |
| `App/AppModel+RecipeTimeAnalysis.swift.txt` | `RomanescoApp.swift` | Excerpts, not a compilable file: the analysis queue, its state and progress types, the `init` parameter and the load step. Each section names where it went. |
| `App/RecipeDetail+TimeEstimates.swift.txt` | `RecipeViews.swift` | The recipe-detail duration display with estimates, pending state and the iOS `durationMetadataCard`. |
| `Kit/MealPlanningAI.swift` | `Sources/RomanescoKit/` | Domain logic, testable without the app: recipe context builder, prompt, proposal and indexed-response parsers, draft validation, the SSE decoder, and the PKCE helper. |
| `Tests/MealPlanningAITests.swift` | `Tests/RomanescoKitTests/` | Unit tests for `Kit/MealPlanningAI.swift`. |

Some planner code was deliberately left in the main codebase:
- **Stored analyses.** `RecipePlanningAnalysis` (RomanescoKit) and the repository
  methods `fetchRecipePlanningAnalyses()` / `saveRecipePlanningAnalysis(_:expectedRevision:)`
  stay. Analyses already saved remain in the SQLite and Core Data stores; nothing
  reads them now.
  - Removing the table would be a schema change and need a migration, so this was
    left alone deliberately.
  - Per `AGENTS.md`, analyses are device-local and are neither synchronized nor
    exported.
- **The week-start preference** (`MealPlanningPreferenceKeys.weekStart`,
  `MealPlanningWeekStart`) now lives in
  `Sources/RomanescoKit/MealPlanningWeekStart.swift`, with its tests in
  `MealPlanningWeekStartTests.swift`. The regular planner uses it.
- **`MealPlanCommitItem` and `RecipeRepository.saveMealPlan(_:)`** stay in the
  repository. They are persistence API, are covered by its tests, and the planner
  commits drafts through them.
- **The iOS UI test `testAIMealPlannerIsNotExposedOnIOS`** stays. It checks that no
  planner UI appears on iPhone.

## Bringing it back: checklist

1. **Move the files back** to the "Came from" folders above, then run
   `xcodegen generate`.
2. **Hook up the app.**
   - Paste `App/AppModel+AIPlanner.swift` back into the `AppModel` class. Its two
     members call `AppModel`'s private `show(_:)` and `scheduleBackgroundRefresh()`, so
     they can't stay in a separate file unless you relax those two methods.
   - Re-add the following to `AppModel`:
     - the property `let chatGPT: ChatGPTConnectionController`
     - its initialisation in `init`, `ChatGPTConnectionController(mockMode:mockModelLoadingFailure:)`
   - Re-add the diagnostics window to `RomanescoApp.body` (macOS):
     `Window("LLM-Kommunikation", id: "llm-communication") { ChatGPTCommunicationDiagnosticsView(connection: model.chatGPT) }`.
     The planner opens it with `openWindow(id: "llm-communication")`.
   - Re-add the `.aiPlanner` case (title "KI-Planer", symbol `sparkles`) to
     `MacRootNavigationView.Destination` in `RootView.swift`. Also restore
     `@StateObject private var aiPlannerSession = MacAIPlannerSession()` and the
     `case .aiPlanner: MacAIPlannerView(session: aiPlannerSession)` detail branch.
   - Time analysis: re-apply `App/AppModel+RecipeTimeAnalysis.swift.txt` section by
     section.
     - The planner's context builder relies on it to keep unanalyzed and unsuitable
       recipes out of dinner suggestions.
     - The planner view reads `model.recipePlanningAnalysisProgress`.
   - Recipe detail: re-apply `App/RecipeDetail+TimeEstimates.swift.txt` only if
     estimates should be visible again.
3. **Entitlement (Mac, ChatGPT only).**
   - Add `com.apple.security.network.server = true` back to
     `Sources/RomanescoMac/RomanescoMac.entitlements`.
   - Update `MacEntitlementsTests.testMacSandboxAcceptsNoIncomingConnections`, which
     currently fails on purpose if the entitlement comes back.
   - The Apple Intelligence provider and the time analysis do not need the
     entitlement. Only the ChatGPT loopback sign-in does.
   - Afterwards, check the signed bundle with `codesign -d --entitlements :-`.
4. **Privacy and legal.**
   - Add the ChatGPT/OpenAI data flow to the privacy notice in `LEGAL.md` (German
     and English) and to the README before the planner ships. See the repo learning
     "The README and one legal page on GitHub are the only public pages".
   - The flow sends the recipe context (titles, categories, timings) and the chat
     text to `api.openai.com`, and sign-in goes through `auth.openai.com`.
5. **UI-test hooks.** These were removed when the planner was parked; restore them only
   if you write planner UI tests.
   - `ROMANESCO_UI_TEST_CHATGPT_MODE` (values such as `connected-plan` and
     `connected-model-error`) switched `ChatGPTConnectionController` to mock mode.
   - The UI-test preference reset also set or cleared
     `MealPlanningPreferenceKeys.provider` and removed `mealPlanning.standingInstructions`.
   - The plumbing lived in `AppRuntimeConfiguration` and `resetUITestPreferencesIfNeeded()`
     in `RomanescoApp.swift`, and in `launch(chatGPTMode:)` in `UITests/RomanescoUITests.swift`.
6. **Localization.**
   - The planner's strings stay in `Localizable.xcstrings` and `Generated.xcstrings`
     (the `aiPlanner.*` keys and others). Xcode will mark them stale.
   - Don't run "Remove stale strings" if the planner might come back. If the
     strings were removed anyway, recover them from commit `90e82b6`.
   - After restoring, build, then run `LocalizationCatalogTests`, and review German
     and English together.
7. **Product rules in `AGENTS.md`** still apply to the planner:
   - It shares the week-start setting with the regular planner.
   - Chat history and draft state stay in the app.
   - Every turn starts a fresh model session.
   - Questions never change the draft.

## Data left on machines that used it

The planner was hidden but reachable in earlier builds, so a Mac may still have:

- **Keychain:** the ChatGPT OAuth credentials (`ChatGPTCredentialStore`).
- **UserDefaults:**
  - `Romanesco.ChatGPT.HostID`
  - `Romanesco.ChatGPT.PendingClientID`
  - `Romanesco.ChatGPT.SelectedModel`
  - `mealPlanning.aiProvider`
  - `mealPlanning.standingInstructions`

Nothing reads these anymore. They are harmless, and they come back into use if the
planner returns.
