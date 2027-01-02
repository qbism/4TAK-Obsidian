# 4TAK repository organization status

Decision and status log for the repository-organization work items 1-12.
Status meanings:

- **Done** - already committed before this organization change set.
- **Done here** - completed by this change set.
- **In progress** - being delivered in this change set by the tooling or
  contracts worker; expected paths are noted.
- **Partial** - a safe subset is landing now; the larger remainder is
  intentionally deferred.
- **Deferred** - deliberately not started; revisit using the triggers below.

| # | Item | Status | Where implemented | Notes |
| --- | --- | --- | --- | --- |
| 1 | Developer map and split docs | Done (`8c7f52db2`) | [AGENTS.md](../AGENTS.md), [4TAK.md](../4TAK.md), `docs/4TAK-*.md` (vertical design, migration, testing, results; prefab, theme, balance notes) | Entry guide, repository map, pipeline and task routing; the old vertical document is split into focused docs. |
| 2 | Official runner | Done here | `tools/4TAK-check.ps1`, [vertical testing](4TAK-vertical-testing.md) | Copies a scratch runner template into a fresh isolated runner, refreshes it from the working tree, injects seed/fixture there only, and writes artifacts under `-OutDir`. Supports `-Quick`, `-Compile`, `-Fixture`, `-Checks`, `-NoMaps`, `-KeepRunner`. Working-tree scripts are never modified. |
| 3 | JSON report | Done here | `report.json` written by `tools/4TAK-check.ps1`; schema summary in [data contracts](4TAK-data-contracts.md) and [vertical testing](4TAK-vertical-testing.md) | Compact structured result written on success and failure. Consumers should use `schema`/`version` and documented top-level fields rather than scrape console text. |
| 4 | Line-ending policy | Done here | [.gitattributes](../.gitattributes), [.editorconfig](../.editorconfig) | Deterministic LF for source/docs/data, CRLF for PowerShell/batch, explicit binary assets. No renormalization commit. See below. |
| 5 | Facade centralization | Partial (bounded) | `TAK4_VERTICAL`/`TAK4_ROOMS` in `scripts/vertical_4TAK.lua`, [data contracts](4TAK-data-contracts.md) | Adds/maintains centralized room iteration, link view, exposure and level seed-grid ownership; existing callers migrate when touched. No bulk rewrite. |
| 6 | Contracts and schema | Done here (foundation) | [data contracts](4TAK-data-contracts.md), `scripts/types_4TAK.lua`, `tools/4TAKbrush/test_vertical.lua` | Documents ownership, lifecycle, base-vs-story and report contracts; adds annotation-only LuaCATS schemas, baseline story-room metadata and standalone facade tests. Runtime enforcement remains incremental. |
| 7 | Incremental splitting of giant files | Deferred | - | Files range roughly 2k-23k lines (`scripts/render.lua`, `scripts/prefab.lua`, `source/4TAK_map.cc`, large checker/parser files). Split incrementally when a file is already being changed; see triggers. |
| 8 | Naming, import and TOC hygiene | Partial (bounded) | `scripts/obsidian.lua` manifest, section headers in `vertical_4TAK.lua`/`storeys_4TAK.lua`, conventions in [AGENTS.md](../AGENTS.md) and [data contracts](4TAK-data-contracts.md) | One `gui.import` per line with layer comments and fixed merged import line; module prefix/local-helper conventions documented. No mass renames or function reordering (deferred). |
| 9 | Extract 4TAK-specific branches | Deferred | - | Large cross-cutting refactor of `GAME.format == "4TAK"` branches in generic legacy files. New behavior should use `*_4TAK.lua` modules or hooks; migrate existing branches only when touching them. |
| 10 | Folder structure | Partial / Deferred | `tools/4TAKbrush/fixtures/` for durable fixtures; grouping/prefix conventions in tooling docs | `scripts/` stays flat because `scripts/obsidian.lua` loads files with `gui.import` in dependency order (no `require`). Tool scripts keep `check_*` / `gen_*` prefix grouping. Broad moves are deferred. |
| 11 | Fixture catalog | Done here | `tools/4TAKbrush/fixtures/`, catalog in [vertical testing](4TAK-vertical-testing.md) and [4TAKbrush README](../tools/4TAKbrush/README.md) | `bridge_fixture.lua` and `stair_bridge_fixture.lua` moved into `fixtures/`; catalog lists purpose/markers/invocation. `4TAK-check.ps1 -Fixture` resolves catalog names or paths and injects only into the isolated runner. |
| 12 | Smoke command | Done here | `tools/4TAK-check.ps1 -Smoke` | Runs all three Lua unit tests plus one quick Deanship generation, writes `report.json` and `lua-tests.log`, and exits nonzero on failure. |

Items 2, 3, 4, 6, 11 and 12 are complete. Items 5, 8 and 10 are partial by
design (safe foundation/catalog landed; broad caller migration, renames and
moves deferred). Items 7 and 9 remain deferred large refactors; the remaining
bulk of 5/6/8 is incremental when files are touched or during the staged
vertical migration.

Related docs: [vertical migration](4TAK-vertical-migration.md),
[vertical testing](4TAK-vertical-testing.md),
[4TAKbrush tools](../tools/4TAKbrush/README.md),
[data contracts](4TAK-data-contracts.md) and [AGENTS.md](../AGENTS.md).

## Line-ending policy (item 4)

The repository previously relied on `core.autocrlf=true` with mixed
working-tree endings, including mixed CRLF/LF blobs in a few tracked files
(`scripts/render.lua`, `scripts/prefab.lua`, `scripts/seed.lua`).

`.gitattributes` now makes the policy explicit:

- `* text=auto` normalizes detected text to LF in the index.
- Lua, Markdown, JS/CJS, JSON, `.map`, CMake, C/C++ sources/headers, shell
  and other source/docs/data text use `eol=lf`.
- `.ps1`, `.psm1`, `.psd1`, `.bat` and `.cmd` use `eol=crlf` in the working
  tree so Windows PowerShell/batch tooling sees native endings.
- Images, audio, archives, compiled/generated binaries, `.wad`, `.bsp` and
  `.wal` are marked `binary` (no conversion, no text diff).

`.editorconfig` mirrors the same root EOL choice (LF, CRLF for PowerShell and
batch). Existing working-tree files were not rewritten. Files with mixed
endings keep their current bytes until they are next staged or checked out;
they normalize in the index on future touch. `git add --renormalize .` is
intentionally **not** run now because it would create a large unrelated diff
across the vendored libraries and assets. Run it only as a dedicated change
when the working tree is otherwise clean. Keep using
`git -c core.whitespace=cr-at-eol diff --check` on edited files.

## What remains deferred

- **Item 7 - splitting giant files.** The large files are heavily coupled and
  loaded through the shared global Lua environment; a big-bang split would
  obscure behavior changes and conflict with active work.
- **Item 9 - pulling 4TAK branches out of generic files.** This is a broad
  cross-cutting refactor with high regression risk across legacy game modes.
- **Item 10 - moving scripts and tooling into new folders.** `scripts/` load
  order is order-sensitive (`gui.import` manifest), and many docs/commands
  reference current paths. Only the durable fixtures folder and naming
  conventions land now.
- **Remainder of items 5, 6 and 8 - bulk facade adoption, caller migration
  and renames.** The contracts/facades exist, but migrating all callers and
  renaming broadly is deferred.

## Decision criteria and triggers for revisiting

- **Split a giant file** when you are already changing it and it exceeds
  roughly 2k lines, or when one change touches several unrelated
  responsibilities. Extract a cohesive module, add it to
  `scripts/obsidian.lua` in dependency order, keep globals/contracts stable,
  and avoid mixed move/behavior diffs.
- **Extract a 4TAK branch** when touching the generic file or adding a new
  branch. Prefer a `*_4TAK.lua` module or hook/facade; do not start a
  repository-wide sweep without a dedicated verification pass (Lua tests,
  generator runs, map/compile checkers).
- **Restructure folders** when discovery cost is real: for example, the
  flat `scripts/` manifest becomes unmanageable, or a tool group has enough
  related files and tests to justify a folder. Any move must preserve
  `gui.import` order, update `AGENTS.md`/tool docs and checkers in the same
  change, and be done one area at a time. Durable fixtures already belong in
  `tools/4TAKbrush/fixtures/`.
- **Bulk rename** only when the old name causes bugs/confusion or the file
  is already being edited; update all references and checkers in the same
  change.
- **Renormalize line endings** only as a dedicated, behavior-free change
  when the tree is otherwise stable, followed by
  `git -c core.whitespace=cr-at-eol diff --check` and the smoke/vertical
  checks.
- **Revisit JSON report/schema details** when automation needs a new stable
  field; update [data contracts](4TAK-data-contracts.md) and consumers
  together.
