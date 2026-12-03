# AGENTS.md — DyingStar-game

Rules for anyone changing this Godot project, human or AI agent. It lists only what the code does not
tell you: commands, project rules and traps. Keep it short; a rule that holds for one feature belongs in
that feature's code comments or in an ADR, not here.

## Before you change the architecture

Read the index of [docs/adr/README.md](docs/adr/README.md). Each ADR records a decision and why (the
server is authoritative, Horizon whitelists replicated keys, no world position in float32…). If an
accepted ADR looks wrong for your task, say so in the pull request and propose a new ADR that supersedes
it. Never work around one silently.

## Setup

- Run the game and its servers: the local development guide of the
  [kubernetes repository](https://github.com/DyingStar-game/kubernetes#local-development-minikube--argocd),
  section *Develop godot client & server*.
- Godot **4.7 mono, double precision, custom build**: the `4.7-stable` release of
  [godotandaddons](https://github.com/DyingStar-game/godotandaddons/releases). A stock Godot does not run
  this project.
- After a clone or a pull:
  - `godot --headless --path . --import` registers new `class_name`s (else: "Could not find type").
  - `dotnet build DyingStar.csproj` with `GODOT_SHARP_NUPKGS=<godot>/GodotSharp/Tools/nupkgs`.
    Without it the C# twins of the terrain code silently fall back to GDScript and go untested.

## Check your change

| What | Command |
|---|---|
| Lint (CI) | `gdlint assets levels scenes server tools ui` |
| One test file | `godot --headless --path . -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_x.gd -gexit` |
| All unit tests | same with `-gdir=res://test/unit` (some failures are known; compare with `develop`) |
| Python tools | `python test/unit/<name>_py.py`, `python tools/check_area_monitoring.py` |
| Asset credits | `python tools/generate_credits.py --validate --new-since origin/develop` |

- Every fix comes with a GUT test in `test/unit/` that fails without it.
- Always pass `-gtest` or `-gdir`: `.gutconfig.json` lists no default folder on purpose.
- After editing `tools/localization/localisation.csv`, reimport (`--import`) before running tests.

## Code

- **SOLID, DRY, KISS.** One responsibility per class. Before writing a helper, look for the owner that
  already exists and extend it: `SettingsManager` (settings), `MenuConfig.ACTION_GROUPS` (action
  families), `GraphicsOptions` / `RenderApplier` (rendering options), `MusicDirector` (music),
  `InputLabel` / `InputDevice` / `InputCombo` (key names and presses), `ClientPerf` (timings),
  `PropSpawn.stable_uuid` (ids). Smallest change that works; no speculative options.
- **English** for code, comments, `##` docs, commit messages and pull requests.
- **Every text a player sees is translated, in the same change — no exception.** It is a `%%KEY` of
  `tools/localization/localisation.csv` with its `en` AND `fr` columns filled (`es` may stay empty); never a
  literal string on screen, and never a key name typed in a text (`InputLabel.for_action`). A `Control` gets
  the key itself (`text = "%%HUD_DROP"`, re-translated on a language change); a script assembles with
  `tr("%%HUD_RPM") % value`. Reuse a key that already says it before adding one. Enforced by
  `test/unit/test_localisation_keys.gd` (every key used exists, every key declared is used, both languages
  filled, placeholders agree). Then reimport: until then the screen shows the raw `%%KEY`.
- **Every `@export` has a tooltip**: a `##` doc comment on the line(s) directly above it, saying what it
  does, its unit (m, s, deg, dB, px, 0..1…) and what raising or lowering it changes. An `@export_group`
  goes above the doc comment, never between it and the variable. Enforced by
  `test/unit/test_export_docs.gd`.

  ```gdscript
  @export_group("Head camera (first person)")
  ## Camera catch-up rate (per second) towards its target: higher = snappier, lower = smoother.
  @export var head_cam_smooth: float = 12.0
  ```

- Document functions with `##` too: why, and any ordering ("Deferred: …").
- Units in constant names (`GROUND_WAIT_MAX_MS`, `_S`, `_KMH`). Lines up to 140 characters (`gdlintrc`).
- Delete the empty `_ready()` / `_process()` stubs Godot generates.
- Logs start with a `[Tag]` (`[Vehicle] ignition …`); `push_warning` for anomalies. Diagnostics meant
  to go away are marked `TEMPORARY`, so they can be found and removed.
- **Nodes are PascalCase** (`SeatDriver`, `SlotFL`); network keys are snake_case through
  `VehicleNetKey`. Nodes that come from a Blender model keep their Blender name. Enforced on vehicles by
  `test/unit/test_vehicle_node_names.gd`.
- **Autoloads never name a gameplay class.** They compile before the first frame, and so does every class,
  autoload or `preload` their code names, transitively: one `is Player` loaded most of the game at boot.
  Load a gameplay script with `load()` where it is first needed, untyped. Enforced by
  `test/unit/test_boot_light_autoloads.gd`, which prints the chain that brought a forbidden script in.

## Godot and repository traps

- Never edit `.godot/`. Commit a script's `.uid` file with the script.
- Line endings are LF (`.gitattributes`); keep them when a tool writes files on Windows.
- **Never `git add -A` or `git add .`**: the editor rewrites files you did not touch (`project.godot`
  reorders the `ui_*` actions, `.import` settings of shared materials change, `~*.TMP` files appear
  under `addons/godot-livekit/bin/`). Stage your files by path and read `git diff --staged`.
- Tracked files that hold each developer's local setup; never commit your changes to them:
  `client.ini`, `server.ini`, `test/ini/*.ini`, `settings.ini`, `export_presets.cfg`.
- Generated files, never edited by hand: `assets/credits.json` (`tools/generate_credits.py`),
  `scenes/level_design/ld_catalog.json` (`tools/generate_ld_catalog.py`: every model under `assets/` and
  `scenes/_universe/`, the level design library's "Files" and what its server lets a level designer put
  down; `.github/workflows/ld-catalog.yml` rewrites it on a pull request that touches a model, `--check`
  tells whether it is current),
  `*.translation` (Godot import of the CSV), `items_def/*_def.json` (editor menu *DyingStar → Update
  network definitions*, copied from horizonserver), the shared materials' `.tres` (menu *DyingStar →
  Rebuild shared materials*, from each `material.json`; a pull request fails if it was not run,
  [ADR 0026](docs/adr/0026-shared-materials-linked-by-name-generated-and-checked.md)).
- **A machine's CSG blockout is drawn from a baked mesh.** Godot works CSG booleans out for every
  instance, at instantiation, on client and server (a garage cost ~90 ms). The scenes in
  `CsgBake.SCENES` (`scenes/common/csg_bake.gd`) keep their CSG for editing; their meshes are baked
  beside them (`<scene>_csg/`) and swapped in right after `instantiate()`. After changing one of those
  blockouts, or adding a scene with CSG to the list, run
  `godot --headless --path . res://tools/bake_csg.tscn` and commit the `.res`;
  `test/unit/test_csg_bakes_current.gd` fails on a stale bake. CSG with `use_collision` and TerrainPad
  footprint boxes stay CSG.
- Third-party addons are not ours to edit: `gut`, `open-world-database`, `uuid`, `godot-livekit`, `mqtt`.
  Ours: `addons/dyingstar`, `addons/planet_tools`.
- `ENABLED_DEV_TOOLS` in `scenes/globals/globals.gd`: the build workflows switch tools off with `sed`, so
  each entry keeps the exact form `"key": true,` / `"key": false,`; renaming or removing a key breaks the
  build ([ADR 0025](docs/adr/0025-dev-tools-off-by-one-table.md)).
- Positions are astronomic (~3e10 m): never hand a world position to a shader, a billboard or a
  float32 value ([ADR 0011](docs/adr/0011-double-precision-no-world-positions-in-float32.md)).
- A screen or plate in the world animates or redraws only near the camera and in its view, and a static
  face is drawn once ([ADR 0027](docs/adr/0027-world-screens-work-only-when-seen.md)).
- A world screen is held by one player and watched by the others: a screen UI with state of its own
  implements `view_state()` / `apply_view_state()` ([ADR 0028](docs/adr/0028-one-user-per-screen-the-others-watch.md)).
- A new `Area3D` does not monitor; it is detected by the player's `AreaDetector`
  ([ADR 0013](docs/adr/0013-named-collision-layers-one-active-monitor.md)).

## Network contract with horizonserver

Horizon drops, without a word, any replicated key that its `<type>_def.json` does not list. A new key
goes into `items_def/` here **and** into `ds_genericprops/props/` in horizonserver, in two pull requests
that say "Lockstep with …" and are deployed together
([ADR 0003](docs/adr/0003-replicated-keys-are-whitelisted-in-lockstep.md)).

## Assets and licences

The code is AGPL-3.0 (`LICENSE`); the assets (images, audio, models) are Creative Commons, CC BY-NC-SA
4.0 (`assets/LICENSE`). Every sound, model or texture someone made has its credit: a `.txt` with the
asset's base name beside it (`truck-horn.ogg` → `truck-horn.txt`; for a texture set, `<base>_*`), one line
per author:

```
Discord - <pseudo> - <numeric Discord id>
<Site> - <author> - <URL> - <licence>
Unknown
```

The first is a community member (under the asset licence, so no licence is written); the second a
third-party source such as `Freesound - RescopicSound - https://freesound.org/s/750433/ - CC BY-NC 4.0`;
`Unknown`, alone in its file, a work given to the project whose author's name was lost (the Credits page
shows "owner wanted"; the work is removed if its author asks).
One pseudo per Discord id. A shared material's credit is the `author` / `license` of its
`material.json`. No asset of unknown origin: `Unknown` is for a lost name, not a lost source. On a pull request, `.github/workflows/credits.yml`
regenerates `assets/credits.json` and pushes a commit to your branch: pull before you push again
([ADR 0024](docs/adr/0024-asset-credits-and-licences.md)).

## Commits and pull requests

- One commit per change, `type(scope): subject`: types `feat fix docs style refactor perf test chore
  ci build revert`; subject lower-case, at most 72 characters, saying the behaviour that results
  (`fix(vehicles): a restart puts every saved part back in its bay`). The body says why, with
  measurements when there are some.
- Pull requests are merged by rebase: each commit lands on `develop` as written.
- **The documentation moves with the change.** A pull request that changes how something works, a
  contract or a workflow updates the page that describes it in
  [technical-docs](https://github.com/DyingStar-game/technical-docs) (developer.dyingstar-game.com),
  in a pull request of its own linked from this one; a rule an agent could undo also gets its ADR, or
  an update of the existing one. Fix a page you find wrong on the way. The game's `docs/` folder holds
  the ADRs and a few engine notes, not the documentation.
- **No AI attribution, anywhere**: no `Co-Authored-By` trailer naming an AI, no "Generated with …"
  line, no robot emoji, in commits or pull requests. The human who opens the pull request answers
  for it.
- Pull request description, following `.github/PULL_REQUEST_TEMPLATE.md`:
  - **Description**: what changes and why, grouped by area, one bold sentence per change.
  - **Tests**: the tests added and run, what was tried in game, failures that already exist on
    `develop`.
  - **Lockstep with …** when a horizonserver pull request must be deployed with it.
  - **Docs**: the technical-docs pull request that goes with it, or why none is needed.
  - **Changelog**: `CHANGELOG_EN` is required for a player-visible change; fill `CHANGELOG_FR` too
    (left empty, it reuses the English). Both are written for players, not developers. The blocks
    follow the skill `changelog-entry` (types, areas, wording); the PR check "Check Changelog Entry"
    enforces it.

## Personal files

Your own notes for your agent stay out of git: `CLAUDE.local.md` and `AGENTS.override.md` are ignored.
