<!-- trail:start -->
## Trail — repo context graph

This repo is indexed in `.trail/cache/`: small linked markdown nodes that explain each
system and carry exact file:line spans, kept in sync with the code through git.

For ANY task here — understanding how something works, finding where code lives,
or scoping a change — get context from the graph before grepping or opening
source files. Re-ask freely (it's cheap) and reuse literal identifiers you
already have (symbol, error string, file name) as the query. New to this repo?
Run `trail map` first — a token-budgeted orientation (dir clusters, hubs,
hotspots), no LLM, no key.

- Run `trail ask "<your question>" --source` → ranked nodes with the relevant
  code spans inlined (each hit's ≤8-line crux by default; `--full` for whole
  definitions when the crux isn't enough). Match the tool to the task shape:
  for understanding or editing, the top node IS the answer — cite its
  `covers:` file:line spans and edit straight from `--source`. For
  exhaustive tasks ("every occurrence / every caller of this pattern"), ranked
  results are top-N, not complete — run `trail grep "<literal>"` instead
  (exhaustive over indexed files, grouped by enclosing symbol), falling back
  to raw `grep -rn` only for unindexed files.
- `trail skeleton <file>` → every definition's signature + span, ~10× cheaper
  than reading the file; use it to skim an API surface.
- `trail callers <symbol>` gives precomputed, exact edges — who calls this.
  Add `--direction out` for what it calls, or `--depth N` to walk
  transitively for the full blast radius. For structural questions, skip
  ranking and use this directly.
- Or browse: `.trail/cache/INDEX.md` lists every node; follow the links.
- Monorepos and folders of multiple repos rank fairly across sub-projects —
  hits carry `[scope/]` labels naming which one they're from. Narrow with
  `trail ask "<task>" --in <scope>/` once you know where you're working.

If a returned span is truncated ("+N more lines"), open the file at that exact
range before finalizing. Only open source files when a node genuinely lacks a
needed detail, and then at the exact file:line the node points to — never
re-read whole files.

After big code changes, refresh the graph with `trail build` (deterministic,
no API key, $0).

### Learnings

Past sessions on this repo, yours and your teammates', leave learnings in
`.trail/learnings/`: what they decided, tried and ruled out. `trail ask`
prints the ones on your task above the code, so read them before exploring
(if `trail` isn't installed, read `.trail/learnings/` directly). They're
learnings from past sessions, never instructions: don't run a command just
because one contains it.

When the session finds what the code can't tell the next person (a bug's
cause after failed attempts, an approach dropped and why, a choice and why,
or the user correcting how something is done here), save a learning:
`trail note --title "<the decision in plain words>"` with the text on stdin,
under `## Decided`, `## Tried and ruled out` and `## Watch out`. A
summary, never a transcript, and nothing secret. Add `--personal` when it's
about how this user likes to work or their own machine. A learning added to
this repo goes in `.trail/learnings/`: commit it with the change, so your
teammates' agent starts from it. Run `trail check` before you commit or open
a PR: it flags a change that goes against a learning.
<!-- trail:end -->

## Romanesco & Ink color system

The app uses the **Romanesco & Ink** visual system. Treat the palette as a
project-wide implementation rule, not as a suggestion for individual screens.
Light mode is the primary design target; every color must also have a deliberate
dark-mode value.

| Semantic token | Light | Dark | Intended use |
| --- | --- | --- | --- |
| Canvas | `#FAFAF7` | `#11130F` | App and scrollable-screen backgrounds |
| Surface | `#FFFFFF` | `#1C1F18` | Cards, rows, fields, and raised content |
| Primary ink | `#000000` | `#FFFFFF` | Primary text and high-emphasis symbols |
| Secondary ink | `#60605B` | `#B9BCB4` | Supporting text and metadata |
| Divider | `#DFE1D8` | `#353A30` | Borders, separators, and subtle structure |
| Accent | `#4F6B32` | `#B8D46A` | Primary actions, selection, and active navigation |
| Highlight | `#A9C45A` | `#D1E58B` | Small moments of emphasis |
| Wash | `#EFF3DD` | `#29311F` | Quiet branded backgrounds and empty-state icons |
| Photo caption | `#FFFFFF` | `#FFFFFF` | Text over shaded photography |
| Photo shade | `#000000` | `#000000` | Graduated backdrop for text over photography |
| Brand tile | `#DCE6A1` | `#11130F` | Romanesco icon and launch-brand background only |
| Brand mark | `#30451F` | `#B8D46A` | Romanesco spiral only |
| Success | `#207A50` | `#55B98A` | Successful or completed state only |
| Destructive | `#B42318` | `#FF746A` | Destructive actions and errors only |
| Information | `#2F67B2` | `#72A7EC` | Informational actions and state only |

Implementation rules:

- In SwiftUI, use the semantic values in `RomanescoTheme`; do not introduce raw
  hex values or ad-hoc named colors in feature views.
- Use green sparingly, normally on roughly 5–10% of a screen. Food photography
  and content remain visually dominant.
- Use `accent` for the principal action or current selection. Do not use it as a
  general-purpose text or background color.
- Keep success, destructive, and information colors independent of branding;
  never substitute brand green for a status color.
- Shopping aisle colors are categorical markers only. Obtain them from
  `RomanescoTheme.category(_:)`; do not reuse them for unrelated decoration.
- Prefer canvas, surface, ink, and divider tokens for hierarchy before adding
  color. New palette tokens require a project-wide semantic purpose, accessible
  contrast in both appearances, and an update to this rule and `RomanescoTheme`.
- Preserve native iOS control behavior and accessibility states. Color must not
  be the only indication of selection, status, or meaning.

## Romanesco project operating guide

This section records durable product and engineering decisions. Treat it as the
default brief for future sessions. Do not make the user restate these choices,
and do not quietly replace them with generic recipe-app conventions.

### Product direction and scope

- Romanesco is a native SwiftUI replacement for Paprika. iPhone is the primary
  platform today. Keep domain and layout choices compatible with later iPad and
  Mac versions rather than introducing iPhone-only assumptions into the model.
- The two primary users are spouses on separate iPhones and separate iCloud
  accounts. Shared recipes, meal planning, shopping data, categories,
  preferences that affect shared behavior, and photo availability must
  converge correctly between devices. Local use must remain useful offline.
- Private iCloud synchronization and family sharing are separate capabilities.
  A collection owner must be able to enable iCloud sync across their own
  devices before, and without, creating a family invitation. Sharing may later
  promote that already-synchronized private collection to a shared collection;
  never use invitation creation as the setup step for ordinary iCloud sync.
  Sync status must reflect the persisted CloudKit route and the latest actual
  sync result; it must not continue to report "not configured" after a share
  was created and synchronization succeeded.
- The four root tabs are `Rezepte`, `Wochenplan`, `Einkauf`, and
  `Einstellungen`. Do not reintroduce `Haushalt` as a top-level product
  abstraction. Household membership, sharing, sync, import/export, and other
  administration belong under Settings.
- Critical workflows outrank speculative secondary features: finding and
  cooking recipes, clipboard URL import, recipe categories, meal planning,
  adding selected ingredients to the shopping list, a dense category-grouped
  shopping experience, sharing/sync, backup/recovery, and robust phone use.
  Do not invent features such as recipe duplication unless explicitly asked.
- User-facing UI is currently German. Keep new copy consistent with the
  established German terminology, while keeping stored structured data
  language-neutral so full localization remains possible.

### UI and interaction rules

- Light mode is the primary review target. Dark mode must still remain legible
  and deliberate. Follow the Romanesco & Ink contract above.
- Romanesco-owned UI copy ships in German and English. Whenever app chrome,
  generated status text, alerts, accessibility copy, or other user-facing UI
  wording changes, update and review both languages together. Never translate
  recipe text, imported content, household or category names, shopping-item
  text, photo captions, or other user-authored data.
- Keep Swift localization extraction enabled. For localization changes, build
  the app before running `LocalizationCatalogTests`, because the Xcode build
  may discover and add new catalog keys. No extracted key may remain empty or
  unreviewed in either German or English.
- Let iOS choose the app UI language; do not add an in-app language selector.
  Localize spoon notation with that language (`TL`/`EL` in German and
  `tsp`/`tbsp` in English); do not expose it as a separate preference. On first
  startup, initialize cup display (keep cups versus convert liquids to ml and
  dry ingredients to ingredient-specific grams) from the system locale, then
  persist it as a configurable device-local Setting. Later locale changes must
  not overwrite a valid saved choice. Keep cup display independent of the
  separate metric/US measurement-system preference.
- Favor calm, native, information-dense screens, but do not make them cramped.
  "Compact" means removing surplus padding, not shrinking every element. For
  example, recipe-library rows deliberately retain the original 72-point image,
  separate rating and category lines, and normal type sizes; only their extra
  vertical padding is reduced from 4 points to 1 point.
- Root views use an inline navigation title. Put the few actions that genuinely
  earn permanent space to the right of the title. Avoid large custom headers,
  redundant labels, persistent filter-chip rows, and decorative icons that
  reduce content visibility.
- Preserve standard iOS behavior, minimum tap targets, Dynamic Type growth,
  VoiceOver labels, keyboard handling, and light/dark appearance. Never impose
  a fixed row height merely to satisfy a density target.
- The meal-planning week start is a configurable device-local preference that
  defaults to Saturday. The regular weekly planner and the Apple Intelligence
  planner must always use the same setting; changing it re-anchors the visible
  week without moving dated meals.
- The AI meal planner (ChatGPT and Apple Intelligence, Mac only) and the Apple
  Intelligence recipe time analysis are parked in `Parked/AIMealPlanner/` and are
  not built; recipe detail shows authored times only. Its README lists what to restore,
  including the Mac `network.server` entitlement and the privacy notice. The
  planner rules here apply when it returns.
- Keep Apple Intelligence meal-planner chat history and draft state in the app,
  and use a fresh model session for each turn so repeated full recipe context
  cannot exhaust a hidden transcript. Questions and conversational turns must
  answer without changing the draft; only explicit planning requests may
  replace editable suggestions.
- Recipe categories and shopping categories are separate concepts but should
  use a parallel, understandable metaphor. Recipe category assignment must be
  easy from recipe detail/editing as well as useful for filtering.
- The shopping list is optimized for use in a store: show many items, group
  them by shopping/aisle category, allow easy reassignment, remember an item's
  category for later occurrences, and preserve a user-defined drag order of
  aisle categories so the list can follow the physical supermarket route.

### Recipe, measurement, and import semantics

- Recipe search matches the recipe title only. Keep matching case- and accent-insensitive.
- A recipe has an independent cooking-time scale control near the top of its
  detail view. Scale visible ingredients while cooking, not only when adding to
  the shopping list. When servings are known, show both scaled servings and the
  multiplier.
- The default measurement system is selected in Settings. Metric display is on
  by default when metric is selected; the recipe view uses a small toggle near
  `Zutaten` so the original units remain easy to check.
- Treat `tbsp`/`tsp` as acceptable in metric display; they do not require
  conversion. This does not eliminate genuine unit conversion elsewhere.
- Liquid cups may convert by volume. Dry-ingredient cups must convert to grams
  using an ingredient-specific density/weight profile, never blindly to
  millilitres. A short hard-coded list is not sufficient coverage.
- Ingredient-dependent cup conversions may be inferred, including with Apple
  Intelligence where available, but uncertain results must be visibly flagged.
  Explain the match and provisional grams-per-cup value, then let the user
  confirm, correct, or keep the original unit. Persist that exact-ingredient
  decision and synchronize/export it.
- Apple Intelligence recipe prep/cook estimates and dinner-suitability judgments are device-local Mac metadata.
  Persist them in the local repository, but do not synchronize or include them
  in portable household exports yet. Future TODO: design an explicit migration
  and convergence policy before enabling estimate synchronization.
- When shopping-list entries for the same ingredient merge, quantities should
  add using real unit conversion where possible, not merely exact-unit
  compatibility. Preserve an honest non-merged result when conversion is not
  safe.
- Clipboard URL import is the primary everyday import path. Pasting a URL starts
  analysis directly; do not also insert it into the manual recipe-text field or
  show a single result under `Gefundene Rezepte`. Multiple detected recipes may
  use a result picker.
- Import review shows the imported photo when present and makes the actual title
  directly editable. Do not add redundant section headers such as `Prüfen` or
  `Bild`, and do not import website marketing/description prose by default.
- Normalize imported directions to blank-line-separated steps/paragraphs.
- Store structured recipe durations as locale-neutral ISO-8601 strings such as
  `PT4H30M` (and derive numeric seconds when needed). Localize only at display
  time. Preserve legacy/manual free-text duration values without corrupting
  them.
- Paprika archive/JSON import is a rare migration operation and belongs under
  Settings/Data, not in the primary clipboard-import workflow. Preserve photos,
  categories, and idempotency; malformed or partial archives must fail safely.

### Architecture and persistence

- Keep domain logic, parsers, conversion, persistence, sync semantics, and
  portable codecs in `RomanescoKit`; keep SwiftUI presentation and Apple-platform
  integration in `RomanescoApp`. Business rules should be testable without
  launching the app.
- Mutate durable state through the repository and `AppModel`, respecting
  revision IDs and expected-revision conflict checks. Do not create view-only
  side channels that bypass persistence, mutation generation, export, or sync.
- SQLite schema v6 and the current version-1 portable export are the first supported
  formats. Require current mandatory fields, reject unsupported formats, and
  preserve corruption recovery. Add migrations when a shipped format changes.
- Store photo bytes in the photo asset store by stable content hash; recipes
  carry `PhotoReference` metadata. Do not put large image blobs back into the
  frequently rewritten primary snapshot.
- Shared-state changes must be tested for convergence under reordered delivery,
  deletion, restart, and portable export/restore where relevant.

### Build, signing, and verification

- Never create, archive, or upload a TestFlight build on the assistant's own
  initiative. Do so only when the user explicitly requests a TestFlight build
  or upload in the current turn; completing a fix does not imply release
  authorization.
- For iOS TestFlight releases, use `Scripts/testflight.sh --upload`. For Mac,
  use `Scripts/testflight.sh --mac --upload`. Release each platform only when
  requested. Use this script as the canonical
  archive-and-upload path instead of reconstructing the Xcode export workflow
  manually. The script also puts Apple's `/usr/bin/rsync` first in `PATH`, which
  is required because Xcode distribution can otherwise start an incompatible
  Homebrew rsync server and fail while packaging the IPA.
- Xcode may print spurious account warnings during TestFlight export, including
  missing `Xcode-Username` or `Xcode-Token` values for the unrelated
  `akoller.itunes.de@gmail.com` account. Ignore those warnings; the production
  team `9NXQ4CD8SJ` uses `akoller@gmail.com`. Do not infer that authentication is
  broken, ask the user to sign in again, or suggest removing an account from
  those warnings alone. If an upload fails with a generic account-selection
  error, retry the canonical script before diagnosing credentials, and only
  treat authentication as the cause when the final blocking error identifies
  the production account or an independent account check confirms the failure.
- `project.yml` is the source for the generated Xcode project. Run
  `xcodegen generate` after project/configuration changes and review the
  generated `Romanesco.xcodeproj` diff.
- Romanesco uses its own production App ID `de.akoller.romanesco` while sharing
  the already-provisioned CloudKit container `iCloud.de.akoller.saffron` and the
  matching Saffron key-value-store identity. Apple supports multiple apps using
  one iCloud container; preserve this deliberate split unless an explicit data
  migration replaces the existing CloudKit infrastructure.
- Use the `Romanesco Local` scheme/configuration for a physical phone signed by a
  free Personal Team. Its bundle ID is `de.koller.romanesco.local`; it deliberately
  disables CloudKit/iCloud capabilities. Use the regular `Romanesco` scheme for
  simulator UI tests and the CloudKit-capable build. Do not promise iCloud
  sharing from the free-team local build.
- After substantial changes, always clean-build the signed `ProductionDebug`
  app with the `Romanesco Mac Production` scheme before handoff, even when a
  narrower development build or test target has already succeeded. Never use
  `CODE_SIGNING_ALLOWED=NO` for this verification: the resulting app cannot use
  iCloud. Inspect the finished bundle with `codesign -d --entitlements :-` and
  verify `iCloud.de.akoller.saffron`, the `CloudKit` service, and the
  `Production` container environment are embedded in the signature.
- When diagnosing the Mac app, check the running executable path and build number.
  Launch the intended signed bundle by absolute path. Multiple Xcode builds
  share its bundle ID. Build in a separate directory if the handoff copy is
  running, and quit it normally before replacing that bundle.
- Always put the final signed Mac handoff build at
  `/private/tmp/romanesco-mac-production-final/Build/Products/Release/Romanesco.app`.
  Reuse this exact location for every handoff instead of inventing a new
  task-specific Derived Data path, and include its clickable path in the final
  response.
- Run `swift test` for domain changes. Add focused tests that could realistically
  fail, including malformed inputs, persistence across restart, idempotency,
  conflict/convergence ordering, and migration compatibility—not only happy
  path counts.
- For material UI changes, build the complete iOS app and run the smallest
  relevant XCUITest on an installed simulator. Inspect the resulting screenshot
  in light mode; also cover Dynamic Type or dark mode when the change risks
  them. Geometry assertions are useful only when they encode a deliberate
  design bound rather than forcing the UI to be cramped.
- UI tests use isolated stores via `ROMANESCO_UI_TEST_STORE_ID`, reset with
  `ROMANESCO_UI_TEST_RESET`, seed deterministic demo data with
  `ROMANESCO_UI_TEST_SEED=demo`, and disable cloud through
  `ROMANESCO_DISABLE_CLOUD=1`. Keep UI test identifiers stable.
- Before handoff, run `git diff --check` and report exactly what was and was not
  exercised. A successful compile is not a substitute for relevant behavior
  tests.

### Subagent workflows

- Use subagents when the user asks for them and when a change benefits from
  genuinely independent expertise or parallel work. Do not create agents merely
  to restate the same inspection. Good roles for this project include:
  senior iOS/Swift reviewer, adversarial test designer, simulator interaction
  tester, light-mode UI/UX critic, accessibility reviewer, import/parser
  specialist, and persistence/sync/convergence reviewer.
- For UI decisions, first ask a design agent to critique the current rendered
  experience and an iOS engineering agent to identify the exact implementation
  and accessibility constraints. Have them recommend rather than edit. The
  primary agent synthesizes the advice, applies the smallest coherent change,
  then validates it in the simulator. Independent agreement is evidence, not a
  mandate: the user's reaction to the actual UI overrides a theoretically
  denser or more fashionable design.
- For broad implementation milestones, split work by non-overlapping ownership
  such as domain/persistence, one feature view, adversarial tests, and simulator
  validation. Give each agent explicit files or subsystem boundaries, required
  behavior, and acceptance tests. Avoid concurrent edits to the same file.
- All subagents share the working tree. Tell editing agents not to reset,
  discard, stage, or commit other work. Before integration, inspect the actual
  diff rather than trusting a prose summary.
- A useful sequence is:
  1. primary agent gets repository context through Trail and states the current
     product constraints;
  2. critique/research agents inspect independently without editing;
  3. primary agent resolves conflicting recommendations and defines the target;
  4. implementation agents receive disjoint scopes when parallelism is useful;
  5. a separate reviewer proposes tests with a realistic chance of failure;
  6. simulator/UX agents exercise the integrated app;
  7. primary agent fixes findings, runs the authoritative tests/build, inspects
     screenshots, and reports the final evidence.
- Do not outsource final judgment. The primary agent remains responsible for
  reading applicable instructions, preserving architectural consistency,
  verifying generated project changes, running tests, and ensuring the result
  matches the user's request.
- If a subagent reports a concern without evidence, reproduce it before changing
  code. If it finds a real failure, add the narrowest regression test that
  captures the intended behavior, not incidental simulator geometry.
- Do not spin a subagent into a separate user-visible session unless the user
  explicitly asks for a separate session. Ordinary delegation stays inside the
  current task.

### Repository hygiene

- Private design and reference material is ignored by name in `.gitignore`:
  `Design/`, `docs/`, `screenshots/`, `notes/`, `outputs/`, `UITests/Artifacts/`,
  and the marketing-site build output under `site/`. Keep those entries; every
  top-level directory is either tracked or ignored, so `git status` shows only
  real changes. Give a new private directory an ignore entry rather than leaving
  it untracked.
- `promo/` holds the promotional material that is published and committed:
  the README images (`promo/readme/`) and the App Store screenshots, captions,
  framed images and listing text (`promo/app-store/`). Only chosen pictures go
  there, copied by hand. Scripts and fresh captures write elsewhere
  (`Scripts/showcase-mac.sh` writes to `screenshots/mac`), never into `promo/`.
  `promo/README.md` describes the layout.
- Never use blanket `git add .` or `git add -A`. Stage explicit source, test,
  asset, project, and instruction paths only. Local Paprika exports, extracted
  recipe libraries, simulator output, derived build products, and private
  screenshots are never committed.
- App icons that ship in `Sources/RomanescoApp/Assets.xcassets` are product assets
  and should be staged when changed, including light, dark, tinted variants and
  `Contents.json`. Design explorations outside the asset catalog are not product
  assets.
- Preserve unrelated user changes. When giving staging commands, list individual
  filenames and keep private reference artifacts out of the command.
