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
<!-- trail:end -->

## Saffron & Ink color system

The app uses the **Saffron & Ink** visual system. Treat the palette as a
project-wide implementation rule, not as a suggestion for individual screens.
Light mode is the primary design target; every color must also have a deliberate
dark-mode value.

| Semantic token | Light | Dark | Intended use |
| --- | --- | --- | --- |
| Canvas | `#FAF8F4` | `#15120F` | App and scrollable-screen backgrounds |
| Surface | `#FFFFFF` | `#211C17` | Cards, rows, fields, and raised content |
| Primary ink | `#241C14` | `#F7F1E8` | Primary text and high-emphasis symbols |
| Secondary ink | `#6B6259` | `#BEB4A8` | Supporting text and metadata |
| Divider | `#E8E1D7` | `#3A3128` | Borders, separators, and subtle structure |
| Accent | `#9A5700` | `#FFBE4A` | Primary actions, selection, and active navigation |
| Highlight | `#F2B134` | `#D99522` | Stars and small moments of emphasis |
| Wash | `#FFF2D6` | `#352714` | Quiet branded backgrounds and empty-state icons |
| Success | `#207A50` | `#55B98A` | Successful or completed state only |
| Destructive | `#B42318` | `#FF746A` | Destructive actions and errors only |
| Information | `#2F67B2` | `#72A7EC` | Informational actions and state only |

Implementation rules:

- In SwiftUI, use the semantic values in `SaffronTheme`; do not introduce raw
  hex values or ad-hoc named colors in feature views.
- Use saffron sparingly, normally on roughly 5–10% of a screen. Food photography
  and content remain visually dominant.
- Use `accent` for the principal action or current selection. Do not use it as a
  general-purpose text or background color.
- Keep success, destructive, and information colors independent of branding;
  never substitute saffron for a status color.
- Shopping aisle colors are categorical markers only. Obtain them from
  `SaffronTheme.category(_:)`; do not reuse them for unrelated decoration.
- Prefer canvas, surface, ink, and divider tokens for hierarchy before adding
  color. New palette tokens require a project-wide semantic purpose, accessible
  contrast in both appearances, and an update to this rule and `SaffronTheme`.
- Preserve native iOS control behavior and accessibility states. Color must not
  be the only indication of selection, status, or meaning.
