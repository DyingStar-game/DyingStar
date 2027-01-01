# CLAUDE.md — DyingStar-game

Conventions for anyone (human or AI) changing this Godot project. Keep this file short: rules that hold
for every change, not the state of a feature.

## GDScript

- **Every `@export` has a tooltip.** Put a `##` doc comment on the line(s) directly above it: Godot shows
  that text when the property is hovered in the Inspector, and the team tunes most of the game there.
  Say what it does, its unit (m, s, deg, dB, px, 0..1…) and what raising or lowering it changes. An
  `@export_group` / `@export_subgroup` line goes above the doc comment, never between it and the variable.

  ```gdscript
  @export_group("Head camera (first person)")
  ## Camera catch-up rate (per second) towards its target: higher = snappier, lower = smoother.
  @export var head_cam_smooth: float = 12.0
  ```

  Enforced by `test/unit/test_export_docs.gd`, which lists every undocumented export (third-party addons
  excluded).
- **Nodes are PascalCase** (Godot's style guide): `SeatDriver`, `SlotFL`, not `Slot_FL` or `hanbreak`.
  A vehicle's seat and bay names are also the keys of its replicated state, in snake_case through
  `VehicleNetKey` (`SlotFL` -> `slot_fl`). Enforced on the vehicle scenes by
  `test/unit/test_vehicle_node_names.gd`; nodes that come from a Blender model keep their Blender name.
- **Autoloads never name a gameplay class.** They compile before the first frame, and so does every class,
  autoload or `preload` their code names, transitively: one `is Player` loaded most of the game at boot.
  Load a gameplay script with `load()` where it is first needed, untyped. Enforced by
  `test/unit/test_boot_light_autoloads.gd`, which prints the chain that brought a forbidden script in.
- **Physics queries write into a reused result.** Use Godot 4.8's `intersect_ray_into`, `intersect_shape_into`,
  `cast_motion_into`… with a result object made once (a `ReusableRay` in a `static var` for a ray), never
  `intersect_ray()` and its siblings, which build a Dictionary or an Array at every call. A query that finds
  nothing returns false and leaves the result as the last hit wrote it: read it only on true. Enforced by
  `test/unit/test_no_legacy_space_queries.gd`.
- **Every shader is compiled ahead by the warm-up.** One left out compiles the first time it is drawn and freezes the
  game then. A new `.gdshader`, `.glsl` or shader written in a script goes in `scenes/globals/world_surfaces.gd`, unless a
  scene `Warmup` loads already draws it:
  - drawn on a mesh our code or a model makes: `BY_FORMAT`, with **every vertex format** it is drawn in (a pipeline is made
    for one format: another one compiles in the game), checked on the real mesh in `test/unit/test_world_surfaces.gd`;
  - drawn on one of Godot's own meshes: `BY_PRIMITIVE`; `particles`, `sky` or `canvas_item`: `BY_USE`;
  - written in a script: `IN_CODE`; compute: `COMPUTE` / `COMPUTE_IN_CODE`.

  Then `python3 tools/generate_shader_bake.py` (`scenes/globals/shader_bake.tres`, never edited by hand): the export only
  bakes the shaders of a saved material, and this one holds them all. Enforced by the PR job "Every shader is warmed up";
  locally `godot --headless --path . res://tools/ci/shader_warmup_check.tscn`. A shader the game never draws goes in that
  check's `EXEMPT`, with the reason.
- Lint with `gdlint` (rules in `gdlintrc`, 140 characters per line).
- Unit tests are GUT, in `test/unit/`.

## Assets

- **Every sound, model or texture someone made has its credit.** A `.txt` with the asset's base name
  beside it (`truck-horn.ogg` -> `truck-horn.txt`; for a texture set, `<base>_*`), one line per author:

  ```
  Discord - <pseudo> - <numeric Discord id>
  <Site> - <author> - <URL> - <licence>
  ```

  The first is a community member (under the project's asset licence, `assets/LICENSE`, so no licence is written); the second a
  third-party source such as `Freesound - RescopicSound - https://freesound.org/s/750433/ - CC BY-NC 4.0`.
  One pseudo per Discord id. A shared material's credit is the `author` / `license` of its `material.json`.
- **No `.blend` in the repository.** A model's Blender source lives on the team's Nextcloud, in
  `3D-Assets/`, which mirrors `assets/`: `3D-Assets/x/crate.blend` is the source of `assets/x/crate.glb`
  (one model a file, named like the model). `3D-Assets/_wip/` holds drafts, a `*_kit.blend` several models
  worked on together, `3D-Assets/_third_party/` packs kept as they came: none is imported. The repository
  keeps the exported `.glb` and its credit; the Asset TurnTable's "To import (Nextcloud)" list exports the
  sources not in the game yet. The one exception is the material library,
  `assets_blender/_universe/_shared/materials/materials_library.blend` (the sources link their materials
  from it). `.github/workflows/no-blend.yml` (`python3 tools/check_no_blend.py`) enforces it.
- **A model's material is a library one or named after the model.** A material reused elsewhere lives in
  the shared library and the `.glb` names it (`mat_<family>_<description>`); one only this model uses is
  named `<model>_<what>` (`town_hall_glass` in `town_hall.glb`). Enforced by `test/unit/test_glb_materials.gd`
  (planets' rocks and ground, characters and the animation pack left out).
- **`assets/credits.json` is generated** by `python3 tools/generate_credits.py` (the main menu's Credits shows
  it); never edit it by hand. On a pull request, `.github/workflows/credits.yml` rewrites it and fails on a
  malformed credit file or on a model / texture the pull request adds with no credit (those already in
  the project are not asked yet); `--validate --new-since origin/develop` checks the same locally.

- **`scenes/level_design/ld_catalog.json` is generated** by `python3 tools/generate_ld_catalog.py`: every
  model under `assets/` and `scenes/_universe/` (the level design library's "Files", and what its server
  lets a level designer put down). Never edit it by hand; `.github/workflows/ld-catalog.yml` rewrites it
  on a pull request that touches a model, `--check` tells whether it is current.

- **A Validated asset is not changed.** The Asset TurnTable's decisions live in the Discord forum of
  asset reviews (one post per asset, its status the post's tag), written through service-social.
  `.github/workflows/asset-reviews.yml` fails a pull request that modifies or renames a model or scene
  whose post is Validated: have it reopened first (Pending or To fix in the TurnTable, or its tag in
  Discord). `python3 tools/check_validated_assets.py --since origin/develop` checks the same locally.

- **A machine's CSG blockout is drawn from a baked mesh.** Godot works CSG booleans out for every
  instance, at instantiation, on client and server (a garage cost ~90 ms). The scenes in
  `CsgBake.SCENES` (`scenes/common/csg_bake.gd`) keep their CSG for editing; their meshes are baked
  beside them (`<scene>_csg/`) and swapped in right after `instantiate()`. After changing one of those
  blockouts, or adding a scene with CSG to the list, run
  `godot --headless --path . res://tools/bake_csg.tscn` and commit the `.res`;
  `test/unit/test_csg_bakes_current.gd` fails on a stale bake. CSG with `use_collision` and TerrainPad
  footprint boxes stay CSG.

## Planet chunk cache

The terrain chunks are cached on disk (`ChunkDiskCache`): the client's meshes per chunk, LOD and stitch mask,
the server's collision shapes. A planet's cache is valid for one version key, built in `PlanetTerrain.initialize`;
a key that changes throws that planet's cache away. A change that alters the ground or how it is drawn, and that
the key does not see, serves stale terrain to everyone who has played before.

- **Data reaches the key by its fingerprint.** Pack parts (`_mp` the modifier pack, `_dv` the elevations, `_rd`
  roads…), and the biomes: `PlanetData.biome_signature` covers every exported property of every
  `BiomeDefinition`, so adding or tuning a biome needs nothing more. A new property that never reaches the mesh
  (gameplay, audio, text) goes into `PlanetData.BIOME_UNBAKED`, or each change of it rebuilds every chunk. A new
  biome `.tres` must also be listed in `PlanetData._BIOME_FILES`: exported builds cannot scan the folder.
- **Code that changes how a chunk is built** with no data field to show it bumps the `vNN` literal of the key,
  with a comment saying why.
- **Ground laid at run time is not in the key.** Pads, village grounds and roads, the networked POI spheres,
  networked caves and mine holes: each mesh lists what it was built with (`PlanetData.runtime_ground_of_chunk`,
  mesh meta `RUNTIME_GROUND_META`), and a file stands while every element known now is in it, unchanged
  (`PlanetTerrain._runtime_ground_fits`). A new kind of such ground must be added there (and its publication
  must call `_runtime_ground_moved`), or cached chunks come back without it. Published records are replaced,
  never edited in place: signatures are remembered per record instance. Chunks coarser than
  `RUNTIME_GROUND_MIN_NSIDE` take none of it. The server's collision cache still keeps such chunks out.

Tests: `test/unit/test_chunk_cache_biome_key.gd`, `test/unit/test_runtime_ground_cache.gd`.

## Pull requests

- The `CHANGELOG_EN` / `CHANGELOG_FR` blocks of a PR description follow the skill
  `changelog-entry` (types, areas, wording); the PR check "Check Changelog Entry" enforces it.
