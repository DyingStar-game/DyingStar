# DyingStar QGIS plugin — the planet pipeline

This folder is the **DyingStar QGIS plugin** (QGIS 4.2, Qt6) and the library its scripts share.

**Everything goes through QGIS**, in the **DyingStar** menu. You never copy a file or type a
command:
- create a planet project on the PostGIS base;
- draw;
- export to the packs the game streams;
- publish them to the tile service;
- re-bake the line profiles;
- promote from `unstable` to `dev`, and further up.

The command lines further down this page are what the plugin runs under the hood, for
troubleshooting.

- [1. Install](#1-install)
- [2. Settings](#2-settings-dyingstar--paramètres)
- [3. What the plugin does](#3-what-the-plugin-does)
- [4. For developers](#4-for-developers)

## 1. Install

### What you need

- **QGIS 4.2** (4.0 at least: the plugin is Qt6 only), with numpy and scipy.
  - The Windows and macOS installers ship both.
  - On Linux, install your distribution's `python3-numpy` and `python3-scipy`.
- **A clone of this repository.** The exports write into it, and the Godot tools and the
  publication run from it, even when the plugin itself was installed from a zip.
- **The project's Godot** (4.7, double precision, mono). Two tools start it without a window:
  *Terrain de la zone* (exact source) and *Recuire les profils des lignes*.
- **The PostgreSQL connection named exactly `DyingStar`**, which holds the planet layers.
  1. Open *Layer ▸ Data Source Manager ▸ PostgreSQL ▸ New*.
  2. Name: `DyingStar`. Host, port, database and account: ask the team.
  3. Keep the password in an *authentication configuration*, not in the project.
- **To publish**: an SSH key the tile server accepts. Ask the team for the target.

### Option A — from our plugin repository (the team)

1. *Plugins ▸ Manage and Install Plugins… ▸ Settings ▸ Plugin repositories ▸ Add…*
   - Name: `DyingStar`.
   - URL: `https://raw.githubusercontent.com/DyingStar-game/DyingStar/qgis-plugins/plugins.xml`.
2. *All* tab: search **DyingStar**, then *Install Plugin*.
3. *DyingStar ▸ Paramètres…*: set **Dépôt DyingStar** to your clone (see §2).

QGIS then offers every new version in *Upgradeable*. You can also take the zip of a
[`qgis-plugin-v*` release](https://github.com/DyingStar-game/DyingStar/releases) and use
*Install from ZIP*. Both need a released version (see "Releasing the plugin" in §4); until the
first one, use option B.

### Option B — from your clone (developers, or before the first release)

The plugin then follows your checkout: `git pull` updates it.

1. Link this folder into your QGIS profile under the name `DyingStar`.

   - Linux:
     ```sh
     ln -s "$PWD/tools/planettech/qgis" ~/.local/share/QGIS/QGIS4/profiles/default/python/plugins/DyingStar
     ```
   - macOS:
     ```sh
     ln -s "$PWD/tools/planettech/qgis" ~/Library/Application\ Support/QGIS/QGIS4/profiles/default/python/plugins/DyingStar
     ```
   - Windows, in a terminal opened as administrator (or with Developer Mode on):
     ```bat
     mklink /D "%APPDATA%\QGIS\QGIS4\profiles\default\python\plugins\DyingStar" C:\path\to\DyingStar\tools\planettech\qgis
     ```

2. Restart QGIS, then tick **DyingStar** in *Plugins ▸ Manage and Install Plugins… ▸ Installed*.

**After a `git pull`:**
- The exporters and tools are read again from disk at every run: nothing to do.
- A change in the plugin's own code (`ds_plugin/`) needs QGIS restarted, or the *Plugin
  Reloader* plugin on `DyingStar`.

### Check the install

- A **DyingStar** menu appears in the menu bar, before *Help*.
- Two toolbars appear: *DyingStar* and *DyingStar — Routes*.
- *DyingStar ▸ Paramètres…* shows at the bottom **Dépôt utilisé : <your clone>**.
- With a publication target set, *DyingStar ▸ Publication ▸ Vérifier la cible de publication*
  ends with `OK : …`.

## 2. Settings (*DyingStar ▸ Paramètres…*)

The settings are kept in your QGIS profile, for all your projects. Every field has a tooltip.
An empty field falls back to `export_config.ini` (the old per-checkout file, still read), then
to the default below.

**Chemins**

| Setting | What it is | Empty = |
|---|---|---|
| Dépôt DyingStar (plugin installé par zip) | Your clone of the game. Only used by a plugin installed from a zip: a plugin linked from a clone always uses that clone, so the Godot tools it starts are its own version. | the plugin's own clone |
| Dossier d'export | Where exports write `<planet>_chunks/…` and `<planet>_poi.json`. | `<repo>/assets/qgis/export` |
| Dossier des projets QGIS | Where *Projet planète* saves a **new** project (`<folder>/<planet>/<planet>.qgz`). A saved project stays where it is. | `<repo>/assets/qgis` |
| GeoJSON de référence | Optional: a GeoJSON loaded at the root of the project by *Projet planète*. | none |
| Dossier d'export des grottes | Private, outside the repository (caves export). | `~/dyingstar-private/caves` |
| startup_items.json (Horizon) | The villages whose roads are cut at export. | `../horizonserver/ds_genericprops/startup_items.json` |
| Binaire Godot | The project's Godot executable (see §1). | — (the tools that need it say so) |

**Publication sur le service de tuiles** (ask the team for the values)

| Setting | What it is | Empty = |
|---|---|---|
| SSH | `user@server` of the tile service. | no automatic publication |
| Port | SSH port. | 22 |
| dist | The folder nginx serves on the server. | `/var/www/dist` |
| Dossier de travail | On the server, where packs are received; it also keeps the team's last pack. | `ds-publish` |
| python du serveur | The server's Python executable. | `python3` |
| Canal | Where an export lands. Leave it on `unstable`: you promote from there. | `unstable` |
| URL HTTP | The tile service as the game reads it, used for the checks after publishing and by *Promouvoir…*. | `client.ini [stream] tiles_url` |

**Options**

| Setting | What it is |
|---|---|
| Grille 10° et barre d'échelle | *Projet planète* also sets QGIS's grid and scale bar (your user settings, for all your projects). |

The road tools keep their own settings (max slope, the route search's costs, max viaduct and
tunnel lengths) in their dialogs and in the *DyingStar — Routes* toolbar. They remember the
last values.

## 3. What the plugin does

### How a job runs

Every menu entry is a **QGIS background task**.
- QGIS stays usable while it runs.
- Its progress and its *Cancel* button are in the task bar at the bottom.
- One job at a time: the exporters share `parts/` and the string table.

Everything a job prints goes to the **DyingStar** tab of the log panel (*DyingStar ▸ Journal*)
and to a file in *DyingStar ▸ Dossier des journaux*. A project that is not a planet project
(no `planet_name` / `planet_radius_m` variables) is refused.

### The planet project

- **Projet planète…** creates or reopens a planet.
  - It asks the planet's name and radius, then which layers to create. Under a layer with a
    value list (rock types…), you tick the values that exist on this planet.
  - It then creates the PostGIS schema and tables, the layers with their forms, styles and
    groups, and saves the `.qgz`.
  - A table that holds features is never dropped.
  - Details in "Step 1" below.
- **Mettre à jour les couches…** does the same on the open project without asking the name and
  radius. Run it after a layer definition changed (a new field, a new style).

### Drawing

Plain QGIS editing on the planet layers, in EPSG:4326 (longitude, latitude). The fields have
dropdowns and default values. Save the layer (the 💾 button) to write to the database: the
exports read the database, not your unsaved edits. Layer by layer: "Step 2" below.

### Exporting (*DyingStar ▸ Exporter*)

| Entry | Writes | Then |
|---|---|---|
| Élévation (heights.pack)… | the height pyramid from the contours (long: minutes to hours) | published |
| Routes / Régions / Massifs / Volcans / Terrain rocheux | its own part of the modifier pack | the pack is relinked and published |
| Tout le pack de modificateurs | the five parts above, then one single link | published once |
| POI et régions nommées | `<planet>_poi.json` (read locally by the game: commit it) | — |
| Grottes | the caves import for the admin panel (private folder) | — |

Each modifier export:
1. first **pulls the team's parts** from the server, so you never overwrite someone else's
   massifs with your roads;
2. rewrites its own part and relinks the pack.

A guard refuses to publish a pack that lost a family the team has (`.team_parts.json`).

### Publishing: from an export to `dev`

The whole chain, without leaving QGIS:

1. **Export** (for example *Exporter ▸ Routes*). When the job ends, the pack is being published
   on `unstable` in the background. This is a separate process: it carries on even if you close
   QGIS.
2. The message bar says **Publication de <planet> (…) en cours**.
   - **Voir le journal**, or *Publication ▸ Journal de publication*, opens the live journal
     (`<planet>_chunks/publish.log`).
   - The journal's state is one of: running, published, failed, nothing to do, or stopped.
3. **Publication terminée : <planet>.mod <version> sur le canal unstable.** For a modifier
   pack, the message adds **Les profils des lignes sont à recuire**, with a button.
4. **Recuire les profils des lignes** (also in the *Publication* menu).
   - It computes the longitudinal profiles of the railways and graded roads, and the chasm
     bridges (Godot without a window), from what `unstable` serves.
   - It takes about 15 minutes on tarsis_3. The bar stays near 25 % for 5 minutes, while the
     railway round the planet is profiled.
   - It ends with its own publication, `<planet>.lines`.
   - **Do not skip it.** Every modifier publication makes the previous profiles stale. The game
     then recomputes them while you play, and builds chunks before their road's profile lands:
     roads cut off at a chunk edge, holes along the cuttings.
   - On a planet with a dust sea (tarsis_3), it then bakes the colour the ground gives that sea,
     and publishes it as `<planet>.dust`. Without it, every player's game works it out for
     minutes. An older one still serves: the game uses it and says so in its log.
     About 15 minutes after a new modifier pack (over 100 000 small tiles to download, under a
     minute of computing), about 6 when the tiles are already there.
   - That colour also comes from the game's biomes and Nova settings: bake again after a clear
     change of their colours, even with no new export.
5. **Test on `unstable`.** Set `channel=unstable` in the `[stream]` section of `client.ini`, or
   start the game with `-- --tile-channel=unstable`.
6. **Publication ▸ Promouvoir…**, to `dev` (then `preprod`, `prod`). For each body, the
   dialog shows what the source channel and the target channel serve:
   - `tarsis_3`: the elevation;
   - `tarsis_3.mod`: the modifiers;
   - `tarsis_3.lines`: the line profiles;
   - `tarsis_3.dust`: the dust sea's tint.

   A body already up to date is unticked. The dialog warns in red, and asks again on *OK*, when:
   - the modifiers would go up without their line profiles;
   - or the source channel's profiles were baked for other modifiers.

   A promotion is immediate. It changes nothing on `unstable`, and nothing is deleted.

Other *Publication* entries:
- **Récupérer les parts du serveur**: brings `parts/` to the server's version (each export
  already does it).
- **Relier le pack de modificateurs**: relinks without exporting.
- **Vérifier la cible de publication**: tests SSH, the server's Python and write access to `dist`.

### Designing roads over the relief (*DyingStar ▸ Routes* and the *DyingStar — Routes* toolbar)

- **Pente max / raide** (toolbar): the slope classes of the zone terrain.
  - **Green**: the road follows the ground at its max slope.
  - **Orange**: up to "raide", it can climb only across the slope or in hairpins.
  - **Red**: steeper than that, a tunnel or a viaduct.
  - **Purple**: corundum chasms.
  - Changing a value recolours the map without recomputing.
- **Terrain de la zone…**: altitude, contours and slope of the area on screen. Two sources:
  - **quick** (QGIS): the contours plus the massifs as drawn, even before any export;
  - **exact** (Godot without a window): exactly the ground the game builds, read from the
    tile service.
  - Details: "Drawing roads over the relief" below.
- **Profil en long**: a panel showing the profile the game will give the selected road.
  - It shows the terrain, the road line, cuttings, tunnels and viaducts, with statistics.
  - *Choisir sur la carte* picks a road on the map.
  - Hovering the curve places a marker on the map.
  - Structures past the max lengths are shown in red.
  - Details: "The longitudinal profile" below.
- **Tracer une route…**: a dialog first, then the clicks.
  - The dialog asks the target layer, the max slope, the cost of structures and of chasm
    bridges, and the max viaduct and tunnel lengths.
  - On the map:
    - left click: the start, then waypoints;
    - right click: the end;
    - Backspace: drop the last point;
    - Escape: give up.
  - The computed road (hairpins, detours, structures only where needed) shows in the profile
    panel. The message bar then offers **Ajouter à « … »**, or **Abandonner**.
  - *Ajouter* puts the road in the layer in edit mode: **save the layer** to write it to the
    database.
  - Details: "Automatic route" below.
- **Aperçu des massifs…**: contours and hillshade of the relief Godot will give the massifs and
  ridges as drawn, without exporting.

### Tools and logs

| Entry | What it does |
|---|---|
| Outils ▸ Migrer les couches volcaniques… | One-off, per planet: creates the new volcanic tables and copies the old biome ones into them. Drops nothing. |
| Outils ▸ Sonder l'élagage du pack | Before a full elevation export, estimates how many fine tiles a sparse pack would prune. |
| Outils ▸ Écrire rocks.json | The rock catalogue for Godot. |
| Journal | The DyingStar tab of the log panel. |
| Dossier des journaux | One file per job; `python_crash.log` names the Python line if QGIS crashes. |

## 4. For developers

### From the Python console

Every script is a module with two entry points:
- `run()`: the whole job, on the calling thread;
- `prepare()`: the plugin's entry point. It reads the project on the main thread and returns
  the work for the background task.

For example: `import export_roads; export_roads.run(no_link=True)`. Nothing runs at import.

### Releasing the plugin

1. Bump `version` in `metadata.txt` and merge.
2. Push the tag `qgis-plugin-v<version>`.

`.github/workflows/qgis-plugin.yml` then builds the zip (`package_plugin.py`), attaches it to a
GitHub release and updates `plugins.xml` on the `qgis-plugins` branch, which the team's QGIS
reads. `test/unit/test_qgis_plugin_package_py.py` checks the zip and the manifest.

### Tests

The Python tests of the plugin run without QGIS:
- `test_qgis_plugin_package_py`, `test_publish_log_py`, `test_bake_lines_py`, `test_bake_dust_py`;
- the exporters: `test_modifier_pack_py`, `test_terrain_grid_py`, `test_grade_profile_py`,
  `test_route_search_py`…

The CI runs them in `godot-tests.yml`. A headless QGIS run of the plugin needs
`QT_QPA_PLATFORM=offscreen`, and an organisation name or a throwaway profile, so it does not
write into your real QGIS profile.

---

## Files Overview

| File | Menu | Purpose |
|---|---|---|
| `setup_planet_project.py` | Projet planète… | Creates/refreshes a planet's QGIS project + PostGIS schema. Interactive: asks the planet name/radius, then which layers (and which per-planet values, e.g. rock types) to create. |
| `ds_plugin/` | plugin | The menu (`main.py`), the background runner (`runner.py`), the settings (`settings.py`), the publication steps (`jobs.py`), the publication journal and its notices (`publish_log.py`), the road tools' toolbar (`roads_ui.py`), the profile panel (`profile_dock.py`) and the route map tool (`route_tool.py`). |
| `bake_lines.py` | Publication ▸ Recuire les profils des lignes | Runs `tools/bake_grade_profiles.tscn` without a window on the publication channel, copies the bake into the export folder, records the modifier pack it was baked for (`grade_profiles.json`) and publishes it. |
| `bake_dust.py` | Publication ▸ Recuire les profils des lignes (second step) | Runs `tools/bake_dust_sea_map.tscn` the same way and publishes `dust_sea_map.bin`; nothing to do on a planet without a dust sea. |
| `channels.py` | library | What each channel serves, read over HTTP like the game; whether a channel's line profiles were baked for its modifiers (*Promouvoir…*). |
| `zone_terrain.py` | Routes ▸ Terrain de la zone | Altitude, contours, slope classes and chasms of the area on screen: quick source (contours + `mountain_preview.py`) or exact (`tools/planettech/terrain_dem.tscn`). |
| `road_profile.py` | Routes ▸ Profil en long | The profile of a drawn road over the zone terrain, for the panel. |
| `zone_route.py` | Routes ▸ Tracer une route | The computed road between the clicked points, its scratch layer and the *Ajouter* / *Abandonner* offer. |
| `ds_project.py` | library | The planet of the open project (`planet_name`, `planet_radius_m`, `max_quadtree_depth`, `planet_parent_id`); refuses a project that is not a planet. |
| `package_plugin.py` | `python3` | Builds the plugin zip and `plugins.xml` (release workflow). |
| `layers/` | library | **Where the layers are defined.** One small declarative module per category (`layers/biomes/forest.py`, `layers/roads.py`…); `layers/core.py` is the PostGIS plumbing, `layers/dialog.py` the picker. See "Layer definitions" below. |
| `export_elevation.py` | Exporter ▸ Élévation | **Elevation-only**: builds the whole height pyramid into a single `heights.pack`. Documented at [Elevation — from contours to a pack](https://developper.dyingstar-game.com/docs/planetTech/elevation_export). |
| `export_poi.py` | Exporter ▸ POI | **POI-only**: flattens the `poi` point layer to `<planet>_poi.json`, read back by the `PlanetTerrain` inspector button. See below. |
| `export_cave_sites.py` | Exporter ▸ Grottes | **Caves-only**: the `cave_site` point layer → `<planet>_cave_items.json`, the admin-panel import (and `<planet>_cave_sites.json`), in a private folder outside the repository. The game server fits each cave to the relief when a player comes near. See "Caves pipeline" below. |
| `export_roads.py` | Exporter ▸ Routes | **Roads-only**: writes `parts/roads.dsmpart` (per chunk, per LOD) and relinks `terrainmodifier.pack`. See below. |
| `export_biomes.py` | Exporter ▸ Régions | **Regions-only**: every Polygon biome layer → `parts/biomes.dsmpart` (POPULATE records per tile, n1…export_nside) and relinks the pack; refreshes `rocks.json`. See below. |
| `export_mountains.py` | Exporter ▸ Massifs | **Mountains-only**: the `mountain_range` polygons and `ridge` lines → `parts/mountains.dsmpart` + `parts/ridges.dsmpart` (intent + style only, the relief is generated in Godot) and relinks the pack. See "Procedural mountains" below. |
| `preview_mountain_contours.py` | Routes ▸ Aperçu des massifs | **Read-only preview**: evaluates the relief Godot gives the `mountain_range` / `ridge` features and draws its elevation contours (+ a hillshade) in a `Mountain preview` group — to place roads and villages across a massif. See "Seeing the mountains in QGIS" below. |
| `export_volcanoes.py` | Exporter ▸ Volcans | **Volcanoes-only**: the `volcano` points, `lava_flow` lines and `fumarole_field` / `fumarole_vent` features → `parts/volcanoes.dsmpart`, `parts/lava_flows.dsmpart`, `parts/fumaroles.dsmpart`, and relinks the pack. See "Volcanoes, lava flows and fumaroles" below. |
| `export_rocky_terrain.py` | Exporter ▸ Terrain rocheux | **Rocky-terrain-only**: the `rocky_terrain` polygons → `parts/rocky_terrain.dsmpart` (ruggedness preset + style, resolved here; the relief is generated in Godot) and relinks the pack. See "Rocky terrain" below. |
| `migrate_volcanic_layers.py` | Outils ▸ Migrer… | One-shot, per planet: creates the new volcanic tables and copies the old biome ones (`active_volcano`, `lava_dome`, `lava_river`, `fumarole`) into them. Drops nothing. |
| `export_rocks.py` | Outils ▸ Écrire rocks.json, or `python3` | Writes the rock catalogue (`layers/rocks.py`) to `assets/_universe/_shared/materials/rocks.json`, read by `RockCatalogue` in Godot. |
| `export/planet/biomes.py` | library | The POPULATE part builder: tiling, full / partial coverage, overlap order. |
| `export/planet/mountains.py` | library | The MOUNTAIN / RIDGE part builders and the style presets (`PRESETS`, `RIDGE_PRESETS`). |
| `export/planet/volcanoes.py` | library | The VOLCANO / LAVA / FUMAROLE part builders and their presets (`PRESETS`, `LAVA_PRESETS`, `GAS_PRESETS`). |
| `export/planet/rocky_terrain.py` | library | The ROCKY part builder, the ruggedness presets (`PRESETS`), the styles and the export-time resolution (vectors, auto seed / azimuths, the joint and butte means). |
| `export/planet/rock_field_noise.py` | library | Python twin of the runtime rock-field relief — golden values of the determinism test, and the term means the exporter measures. |
| `export/planet/mountain_noise.py` | library | Python twin of the runtime mountain noise — golden values of the determinism test. |
| `export/planet/mountain_preview.py` | library | numpy port of `MountainRelief.offset` (ranges + ridges) on a lon/lat grid, for `preview_mountain_contours.py`; pinned to Godot's values by `test/unit/test_mountain_preview_py.py`. |
| `export/planet/terrain_grid.py` | library | The lon/lat grid of a zone terrain, true-metre slope, bilinear reads. |
| `export/planet/grade_profile.py` | library | Python twin of the game's `GradeProfile` (knots, cuttings, tunnels, viaducts), pinned to Godot by `grade_profile_golden.json`. |
| `export/planet/route_search.py` | library | The grade-limited route search (16-neighbour graph, scipy Dijkstra) and the max viaduct / tunnel re-search. |
| `link_modifiers.py` | Publication ▸ Relier, or `python3` | Reassembles `terrainmodifier.pack` from every `parts/*.dsmpart`. Called automatically by each exporter; `--explode` does the reverse. See below. |
| `export/planet/dsmp.py` | library | Authoritative DSMP/DSMQ format spec + encoder. No QGIS import, unit-testable with plain `python3`. |
| `export/planet/modifier_geom.py` | library | Tile assignment, clipping, decimation. Holds the road **partition** that makes double-rendering impossible. |
| `export/planet/dsmp_strings.py` | library | The append-only `parts/strings.json` intern table. |
| `export/planet/roads.py` | library | Road widths (the single Python mirror of `RoadTerrain.HALF_WIDTH_M`) and the ROAD part builder. |

---

## Elevation pipeline (`export_elevation.py`)

Documented in full on the technical docs site:

- [Elevation — from contours to a pack](https://developper.dyingstar-game.com/docs/planetTech/elevation_export)
  — drawing contours, choosing the tiling, sparse pruning, what the pack contains.
- [Publishing tiles & promoting versions](https://developper.dyingstar-game.com/docs/planetTech/publication_channels)
  — turning the pack into tiles served over HTTP, and the version channels.
- [How the game reads elevation](https://developper.dyingstar-game.com/docs/planetTech/elevation_runtime)
  — client, server and editor.

Short version: *DyingStar ▸ Exporter ▸ Élévation* with the planet project open, read the
plan banner it prints in the log **before** it starts working, and let it write
`assets/qgis/export/<planet>_chunks/heights.pack` plus `manifest.json`. Point the planet's
`PlanetData.chunk_heightmaps_dir` at that folder; `PlanetTerrain.initialize()` reads the
manifest and applies radius, tiling and elevation range on its own.

---

## POI pipeline (`export_poi.py` → inspector button)

Turns the `poi` point layer into `Area3D` zones inside the planet scene, so the
lon/lat → X/Y/Z conversion described in §4.3 no longer has to be done by hand.

1. **Draw the POIs** in QGIS on the `poi` layer (see "Place Points of Interest"
   below), filling in `name`, `poi_type`, `population`, `radius` (metres) and
   `description`. Leave `elevation` empty unless you want to *override* the
   terrain height at that spot. The layer draws each POI as a house icon
   (offset north-east, so the centre stays visible) inside its `radius`
   circle, measured on the planet's sphere (`@planet_radius_m`), so the
   footprint widens east-west towards the poles.
2. **Export**: *DyingStar ▸ Exporter ▸ POI et régions nommées*.
   Output: `<EXPORT_DIR>/<planet>_poi.json` — a flat list of
   `{id, name, poi_type, population, radius, description, lon, lat, elevation}`.
   `planet_name` / `planet_radius_m` are read from the QGIS project variables,
   like `export_elevation.py`.
3. **Import in Godot**: open the planet scene, select the **`PlanetTerrain`**
   node, and click **"Import POI from JSON"** in the inspector. Leave
   `poi_json_path` empty to use `assets/qgis/export/<planet_name>_poi.json`.

The button (re)builds a `POIs` child holding one `Area3D` per POI:

- named after the POI, positioned at its lon/lat **on the terrain surface**
  (height sampled from the heightmap, +Y along the surface normal — the same
  `compute_surface_transform()` the "Snap to planet surface" tool uses);
- with a `SphereShape3D` of the POI's `radius`;
- carrying the QGIS attributes as node metadata (`poi_id`, `poi_type`,
  `population`, `description`, `lon`, `lat`).

The nodes are owned by the edited scene, so **save the scene** to keep them.
Re-running the button replaces the whole `POIs` subtree rather than appending,
so a re-export from QGIS is always safe to re-import.

> The generated areas use `collision_layer`/`collision_mask` = 0 by default —
> they are inert markers. Set `poi_collision_layer` / `poi_collision_mask` on
> `PlanetTerrain` **before** importing if gameplay code needs to detect them.

---

## Caves pipeline (`export_cave_sites.py` → persistence → server fit)

The StarGrotte caves are networked props (`scenes/planet/cave/cave_site.tscn`,
Horizon type `cave`) stored in the persistence. QGIS is where they are placed
and tuned; the game never reads this layer directly.

1. **Edit** the `cave_site` point layer (`layers/caves.py`, category `caves`,
   QGIS's `poi_cave` icon): one point per cave entrance, with the cave's
   authored parameters (heading, seed, size, entrance type…). A new point gets a
   `placement_id` and a seed by default; never change the `placement_id` of an
   existing cave, it is its identity.
2. **Export**: *DyingStar ▸ Exporter ▸ Grottes*.
   Output, in `<dir>` = `$DS_CAVE_EXPORT_DIR`, else `export_config.ini [paths]
   cave_export_dir`, else `~/dyingstar-private/caves/` (not public, not in the
   repository):
   - `<planet>_cave_sites.json`: the authored caves;
   - `<planet>_cave_items.json`: the admin-panel import file
     (`{object_type: "cave", object_uuid, object_data}` per cave), the caves
     **not fitted** to the relief yet. The Horizon parent is the project
     variable `planet_parent_id`, else `_planet_SandBox` for `tarsis_3`.
3. **Import** `<planet>_cave_items.json` in the admin panel (bulk import).

The game server fits each cave to the current relief when a player first comes
within its zone-6 radius (~3 km, `cave_def.json`): about a second on worker
threads (`CaveFitQueue`), then the fitted fields and the cave's true position
are persisted in the prop, for every server and client. Until then the cave is
cut nowhere. A cave the fit refuses keeps the reason in its `fit_error` field
(admin panel) and is not tried again until the cave or the relief changes.
After a terrain re-export the fitted caves no longer match the relief: the
server fits them again the same way, nothing to re-import.

**Optional — check before importing** (Godot, headless, about 8 minutes for
200 caves, `--jobs` caves at once):
```sh
<godot> --headless --path <repo> res://tools/stargrot/fit_cave_items.tscn -- \
    --in=<dir>/<planet>_cave_sites.json
```
It fits every cave the way the server does (the StarGrotte workbench's
"Recaler"), rewrites `<planet>_cave_items.json` with the fitted caves (the server
then has nothing to fit) and lists every cave left out, and why, in
`<planet>_cave_items_rejected.json`. A porch on a slope is turned to face
uphill: the imported heading is the fitted one. Each fit is checkpointed in
`<planet>_cave_items_checkpoint.json`, so a second run only fits what changed.

Importing either file again overwrites the caves (the prop uuids derive from
the `placement_id`s, so the import updates them instead of duplicating them);
the export's file resets them to "not fitted".

---

## Roads pipeline (`export_roads.py`)

Unlike the POI pipeline, **the Godot side needs no button**: roads are generated
inside `PlanetChunk.generate_mesh_healpix()`, so they appear as soon as the data file
exists — in the running game *and* in the editor preview, which calls the same
mesh generator.

1. **Draw the roads** in QGIS on the `highway` / `road` / `path` / `trail` / `railway` layers
   (see "Draw Roads" below). The layer *is* the road type and drives everything;
   `width` (total, metres) is pre-filled and optional. A legacy single `roads`
   layer with a `road_type` field is still exported when present.
2. **Export**: *DyingStar ▸ Exporter ▸ Routes*.
   Output: `<planet>_chunks/parts/roads.dsmpart`, merged into
   `<planet>_chunks/terrainmodifier.pack` by the automatic relink, then published.
3. **Nothing to wire in Godot**: chunks stream the published pack.

---

## Regions pipeline (`export_biomes.py`)

A **region** is a polygon drawn on one of the Region layers (`outcrop/plateau`,
`regolith/sand`, `maritime river/ocean`…). Its biome identity is a property of
the layer (`biome_type`, `biome_index`, `color_hex`, `ds_priority` — set by
`setup_planet_project.py`); what varies per polygon are its fields: `rock_type`
and `clarity` (see `layers/rocks.py`), `name`, `density`…

1. **Draw** the regions in QGIS.
2. **Export**: *DyingStar ▸ Exporter ▸ Régions*.
   Outputs `<planet>_chunks/parts/biomes.dsmpart`, relinks
   `terrainmodifier.pack`, and rewrites `assets/_universe/_shared/materials/rocks.json`.
3. **Godot** reads the pack directly (nothing to click): `PlanetChunk` asks the
   tile for its zones, finds the first zone containing each vertex, and colours
   it — with the rock's tints when the zone has a `rock_type` (see below), else
   the `BiomeDefinition` colour, else the layer's `color_hex`.

### How a region is stored

Godot never sees the whole polygon. For every level n1 … export_nside (n256 on
tarsis_8, 13.9 km tiles) and every HEALPix tile the polygon touches
(`modifier_geom.tiles_for_polygon`), the exporter writes ONE POPULATE record:

- **full** — the tile's lon/lat box lies entirely inside the polygon
  (`modifier_geom.bbox_inside_ring`): 12 bytes + props, no geometry, and every
  vertex of the tile matches;
- **partial** — the polygon clipped to the tile (`clip_polygon_to_bbox`) and
  simplified to a quarter of the level's vertex pitch (`simplify_ring`): the
  runtime does a point-in-polygon test on that small ring.

So a chunk only ever loads the zones of its own tile: thousands of regions on a
planet cost nothing to a chunk that sees two of them. Only the OUTER ring of a
polygon is exported — an enclave is another region drawn on top.

**Full coverage is inherited** (`full_inherit` in the part manifest). A zone is
written **full** only on the COARSEST tile it entirely covers; the tiles under it,
at every finer level, carry nothing for that zone. The runtime adds a tile's
ancestors' full records to its own (`PlanetData.populate_zones_at`) and re-sorts
the merged list by the records' **rank** (the u16 after `vertex_count`: the
zone's place in the overlap order). Without it one plateau was rewritten in 10 M
tiles: tarsis_3's `biomes.dsmpart` went from 1.2 GB to ~275 MB with it.

**The `region` layer is not a biome.** Named regions ("Rox Planum Centralis") are
lore and map labels: `export_biomes.py` skips the layer, and `export_poi.py`
writes their simplified outlines into `<planet>_poi.json` (`regions`), read by
the star map (`StarMapPoi.regions_for` / `region_at`).

### Overlap rule

Records of a tile are written by descending **category priority**
(`Category.priority` in `layers/`: liquids 300, regolith 200, outcrop 100,
everything else 0) and, at equal priority, smallest area first. Godot keeps its
"first matching zone wins" rule, so the file order IS the priority: loose cover
beats bedrock, a small zone beats the large one it sits in.

### Props

`rock_type`, `clarity`, `name` and the layer's `color_hex` as string ids, plus
every other non-null field — numbers as f32 (`density`, `canopy_height`,
`depth`…), anything else as a string id. The runtime readers today:
`rock_type` (colour), `color_hex` (fallback colour), `density` (vegetation),
`depth` (cliffs).

### Rocks: catalogue + tint

The rock itself is **not** in the pack. `rocks.json` (from `layers/rocks.py`)
holds, per slug, the colour range `[light, dark]`, the night range of chameleon
rocks, the impurities in ppm per element, the sub-minerals and the `surface`
flag. `RockCatalogue` (Godot) loads it once; `RockCatalogue.tint(dir, radius,
slug)` blends the light tint toward the dark one with a deterministic two-octave
value noise of the position (`SurfaceNoise`, the same hash the corundum cracks
use) — a pure function of the vertex direction, so every client and the server
bake the same shades, and a zone shows every hue between its two tints instead
of one flat colour.

An **outcrop** biome (`outcrop-plateau`, `outcrop-volcanic`) also carries a
`terrain_material_override` — the hex-tiled corundum rock of SandboxCapital,
saved as `mat_mineral_corundum_outcrop_surface/mat_mineral_corundum_outcrop_surface.tres` with
`vertex_color_strength = 1`: `PlanetChunk` emits the quads of such zones as a
separate mesh surface with that material, and the rock tint in COLOR multiplies
the (white) texture. Region edges are hard between the two surfaces for now.

The part manifest's `fingerprint` is echoed into the pack manifest and into the
chunk cache key, so re-exporting the regions re-bakes the vertex colours.

### Relief

A biome may add a light undulation to the ground of its zones —
`BiomeDefinition.relief_min_m / relief_max_m / relief_wavelength_m` (the outcrop
plateau uses −0.5 m … +1 m over ~60 m, the volcanic outcrop −1 … +2 m over 40 m).
`BiomeRelief.offset()` is a pure function of the vertex direction (value noise +
a finer octave at a third of the wavelength), applied identically by the mesh,
its normal probes and the collision shape, and dropped — never faded — on any
grid whose vertex pitch reaches half the wavelength, so the two geometries never
disagree. Keep wavelengths at tens of metres: the finest grid is ~13.5 m.

Roads flatten it: the relief is 0 within `half-width + 1.5 vertex pitches` of
any road / railway centreline (≥ 2 m) and ramps back to full at `+ 3 pitches`
(≥ 10 m) — the relief lives on vertices and the surface between them is
interpolated, so every vertex of a triangle touching the road must be flat for
the ribbon or the bed (both on the raw heightmap) not to be pierced. A planet with such a
biome switches the server to the fine collision grid, like cracks and profiled
lines (`PlanetData.collision_detail_nside()`).

## Procedural mountains (`export_mountains.py`)

Drawing 50 m contours for every massif is too slow, and `heights.pack` cannot
carry a cliff anyway (198 m texels on tarsis_3, 35 h per export). The mountains
are therefore **generated in Godot** and only *described* in QGIS, in two
layers of the `mountains` category (`layers/mountains.py`):

| Layer | Geometry | What it says |
|---|---|---|
| `mountain_range` | Polygon | The footprint of a massif and its noise style. The relief fades to zero over `feather_m` **inside** the outline — draw it where the massif should end. Overlapping ranges add up. |
| `ridge` | LineString | A crest: `height_m` on the line, zero `width_m` away on each flank, tapered at both ends. `sharpness` 0 = rounded bell, 1 = knife edge; `asymmetry` > 0 makes the **left** flank (drawing direction) the long gentle one and the right one steep — the cliff-layer convention. |

Pick a `style` preset (`rolling`, `hills`, `alpine`, `mesa`, `cliffs` for a range;
`soft`, `sharp`, `escarpment`, `stepped` for a ridge) and leave the other fields
NULL, or set any of them to override the preset. The knobs that make the
difference between gentle and abrupt: `ridge` (fbm → sharp crests), `exponent`
(flat lowlands + spikes), `terrace_step_m` / `terrace_width` (banded, near
vertical walls — the wall takes `terrace_width` of a step's horizontal run, so
the `cliffs` preset's 250 m bands at 0.05 measure ~85° on a 13.5 m grid),
and on a ridge `sharpness` and `asymmetry`.

Run it with *DyingStar ▸ Exporter ▸ Massifs*, like the other exporters.

It takes seconds: the pack only gets the polygons / lines and their numbers
(POPULATE record layout under two kinds of their own, `KIND_MOUNTAIN = 6` and
`KIND_RIDGE = 7`, baked n1…export_nside). Two details of the tiling matter for
correctness and live in `export/planet/mountains.py`: a range's clip box is
expanded by its feather (+ a probe slack) so the feather never measures against
a synthetic clip edge, and the ring is never simplified; a ridge record carries
the whole line in every tile within its reach.

At runtime (`scenes/planet/mountain_relief.gd`, C# twins under
`scenes/planet/native/`) the offset is a pure function of the vertex direction
added **inside** `PlanetData.sample_height_for_direction`, so the mesh, the
collision, the server's below-surface catch, the road / rail grade profiles,
the bridges and the spawners all stand on the same relief; a coarser grid drops
the octaves it cannot carry (pitch ≥ half the wavelength), never fades them.
The noise hash is integer arithmetic — no `sin`, no libm — so a Windows client
and a Linux server agree bit for bit (`test/unit/test_mountain_noise.gd` pins
the values against `mountain_noise.py`). A re-export changes the parts'
fingerprint, which is part of the chunk cache key: only the chunks under the
features re-bake; `heights.pack` and `data_version` are untouched.

To iterate before the layers exist, `PlanetData` has a **Debug mountain**
group (a synthetic 32-gon range + one ridge, `debug_mountain_*` /
`debug_ridge_*`), ignored as soon as the pack carries a mountain part.

### Drawing roads over the relief (`zone_terrain.py`)

The road and railway profiles (`GradeProfile`) are laid on the heightmap **plus** the mountain
ranges, ridges, volcanoes and rocky terrain, all generated in Godot — none of which QGIS showed.
*DyingStar ▸ Routes ▸ Terrain de la zone…* computes the ground of the area on screen and adds a
**DyingStar — terrain** group:

- **Terrain** — the altitude, as a hillshade, and **Courbes** — contour lines (the 5th one thicker);
- **Pente — praticabilité** — the slope in true metres (an east-west step is R·cos φ·dλ), in three
  classes for the road's max slope: green, the road can follow the ground in any direction;
  orange (up to the "raide" threshold, 30° by default), only across the slope, with bends, cut and
  fill; red, a tunnel or a viaduct;
- **Crevasses** (exact source, corundum planets) — where the road needs a chasm bridge.

The **DyingStar — Routes** toolbar holds the max slope and the steep threshold: changing them
recolours the slope at once, nothing recomputed; selecting a `highway` / `road` takes its
`max_slope_degrees`.

Two sources, one grid (`export/planet/terrain_grid.py`, node = pixel centre, row 0 north):

| Source | What it reads | When |
|---|---|---|
| **Rapide** | QGIS alone, nothing exported: the contours through the same spherical TIN as the elevation export, plus the ranges and ridges as drawn (`mountain_preview.py`, Godot's values to 1e-9 m). No volcanoes, no rocky terrain; the TIN itself where the game reads 198 m pack texels — close, not exact. | while drawing massifs and roads together; under a second |
| **Exact** | Godot without a window, `tools/planettech/terrain_dem.tscn`: `PlanetData.grade_height_sampler`, the very function the profiles read. The modifiers come from the **local** `terrainmodifier.pack` of the last export (a massif just exported shows without publishing), the elevation from the tile service (channel of `client.ini`, or the one chosen). | before exporting a road; ~1 min for 2.4 M nodes at 25 m |

The exact tool samples every node through the C# twin of the sampler (one tile frame per tile,
as the chunk builders) and checks 256 random nodes against the GDScript sampler — equal to the
bit on tarsis_3. A coarse pitch reads the pyramid level a terrain LOD of that pitch reads, with
the relief's finer octaves dropped. By hand:

```sh
godot --headless --path . res://tools/planettech/terrain_dem.tscn -- --planet=tarsis_3 \
    --bbox=-17.6,0.8,-17.2,1.1 --pitch=25 --out=/tmp/dem [--cracks] [--local-modifiers=<pack>]
```

It writes `/tmp/dem.f32` (float32, row 0 north), `/tmp/dem.json` (the grid, the radius, what was
read) and `/tmp/dem.log`. Set **Binaire Godot** in the settings (the project's engine).

### The longitudinal profile (`road_profile.py`, panel *Profil en long*)

*DyingStar ▸ Routes ▸ Profil en long* (or the Routes toolbar button) opens a panel under the map:
the profile the game will lay the **selected** road or railway on, over the zone terrain —
terrain (brown), line (blue), cuttings (orange), tunnels (dark grey), viaducts (cyan) — with the
length, the climb, the line's steepest grade, the length and share of each kind, the tunnels
(longest, deepest cover) and the viaducts (decks of at most 400 m, highest gap).

- **Choosing the road**: the panel's *Choisir sur la carte* button, then a click on a road or a
  railway (it stays on to pick others); or any selection in any road / railway layer — not only
  the active layer.
- **On the map** the profiled road is drawn in bright blue on a white halo, its cuttings,
  tunnels and viaducts on top in the plot's colours: QGIS's yellow selection is lost on the slope
  classes. Hovering the plot puts a red marker on the road.
- It updates while the geometry is edited, after a new zone terrain, and when the max slope
  changes.

- The grade is the line's own: a `railway` 4 %, a `highway` / `road` its `max_slope_degrees`.
  A line without one hugs the terrain in the game; the panel then shows the profile it WOULD get
  at the toolbar's max slope, and says so.
- The along-distance is the road exporter's (cos-corrected, the project's radius); the terrain
  the altitude layer of *Terrain de la zone*, which must cover the whole road (the panel says
  how much it covers otherwise).
- The rule is `export/planet/grade_profile.py`, a Python twin of `GradeProfile`
  (`scenes/planet/road/grade_profile.gd`): 200 m windows, 5 m stations, the tunnel / cutting /
  viaduct thresholds and the three absorption passes. `grade_profile_golden.json` pins it, bit for
  bit (`test/unit/test_grade_profile_py.py`, in CI); `test/unit/test_grade_profile_golden.gd`
  recomputes that file with the game's GradeProfile and fails when the rule changes without the
  twin — then run `godot --headless --path . res://tools/planettech/grade_profile_golden.tscn`
  and port the change.
- What the panel cannot know: the corundum chasm bridges (see the *Crevasses* layer) and the
  villages the export cuts the road at.

### Automatic route (`zone_route.py`, *Tracer une route…*)

*DyingStar ▸ Routes ▸ Tracer une route…* (or the Routes toolbar) asks the target layer
(`highway`, `road`, `railway`…), the max slope, two costs and two limits, then waits for clicks:
**left** = the start, then waypoints; **right** = the end; Backspace drops the last point, Escape
gives up (QGIS's snapping applies: snap the ends on existing roads). The search runs in the
background over the zone terrain, which must cover the whole route; the proposal appears in a
scratch layer *DyingStar — tracé proposé*, selected, so the profile panel shows what the game
will build; the message bar then offers **Ajouter à « … »** (the layer goes into edit mode, with
its default values and `max_slope_degrees`: save it) or **Abandonner**.

How it searches (`export/planet/route_search.py`, numpy + scipy, tested in CI):

- every node of the zone terrain links to its 16 neighbours (the 8 round it and the knight's
  moves, 26.6° apart — what lets a road cross a slope at a gentle grade, in bends);
- a step costs its length while its grade stays under the max; past it, its length ×
  (1 + *Coût des ouvrages* × (grade / max − 1)): the cutting, tunnel or viaduct the game would
  build. Raise it for more bends and detours, lower it for more structures. A node over a
  corundum chasm adds *Coût des ponts sur crevasse* × length;
- scipy's Dijkstra between consecutive points, in a corridor round them, the grid subsampled to
  at most a million nodes (the cell used is in the log: zoom the zone terrain on the route for
  finer bends);
- **Viaduc max / Tunnel max** (0 = no limit; design limits, the game builds any length): the
  game's profile of the result is computed; while a structure is longer, the search runs again
  with the place made expensive — for a viaduct, the whole depression it spans — in a corridor
  1.5× wider each time, up to 6 searches. What is still too long (no way round in the zone
  terrain, e.g. an end point under a cliff) is said in the log, and the profile panel flags in
  red any structure past these limits, on a hand-drawn road too.

Known limit: the search has no turning radius — a hairpin is a corner. The profile panel shows
the result; smooth the bends by hand where needed.

### Seeing the mountains in QGIS (`preview_mountain_contours.py`)

The layers hold only the intent, so QGIS cannot show how high a massif goes. This
script computes the same relief as the game (a numpy port of
`MountainRelief.offset`, equal to Godot's values to 1e-9 m) and adds, at the top
of the layer tree, a **Mountain preview** group:

- **Mountain contours** — a line every `CONTOUR_INTERVAL_M` (50 m), every
  `INDEX_EVERY`-th one (250 m) thicker and labelled; fields `elev_m`, `major`,
  `massif`;
- **Mountain relief N** — a hillshade of each group of overlapping features.

Run it with *DyingStar ▸ Routes ▸ Aperçu des massifs…*; the dialog holds the options below
(remembered between runs; from the console: `preview_mountain_contours.run(spacing_m=25, …)`).

It changes nothing in the mountain layers nor in the pack; re-run it after moving
or retuning a feature and the previous preview is replaced. The files go to
`mountain_preview/` next to the `.qgz`.

| Option (console keyword) | Default | |
|---|---|---|
| Équidistance / courbe maîtresse (`interval_m` / `index_every`) | 50 / 5 | Contour spacing, and which lines are thick and labelled. |
| Pas de la grille (`spacing_m`) | 50 | Grid pitch. Noise details finer than half of it are left out, as on a terrain LOD of that pitch; 25 m for a close look at a pass (4× slower). About 1–2 s for a 30 km massif at 50 m. |
| Altitude absolue (`add_ground`) | False | False: height the mountains **add** above the ground (`+250 m`). True: absolute altitude, `<planet>_heightmap.tif` (a coarse global raster, a few km per pixel) + the mountains. |
| Ombrage du relief (`add_relief`) | True | The hillshade layers. |
| Entités sélectionnées seulement (`only_selected`) | False | Only the selected ranges / ridges. |
| Emprise de la carte seulement (`only_canvas`) | True | Only the part shown in the map canvas — zoom on the area you work on, then run. Off, a set of massifs spanning thousands of km fits `max_samples` only at a pitch of kilometres (angular contours, the hillshade drawn as squares). |
| `max_samples` (console only) | 4 M | Samples per group (a 100 km square at 50 m); past it the pitch grows and the log says so. |

Not shown: volcanoes and rocky terrain (their relief stacks on top in the game),
and features crossing ±180°.

## Volcanoes, lava flows and fumaroles (`export_volcanoes.py`)

Like the mountains, these are **generated in Godot** and only described in
QGIS, in the `volcanoes` category (`layers/volcanoes.py`). None of them is a
biome: the ground keeps its own rock under them, so a volcano on a blue
corundum plateau is blue — several blues, deeper up the flanks and deepest in
the crater — and its lava a darker crust of the same rock.

| Layer | Geometry | What it says |
|---|---|---|
| `volcano` | Point | The summit. A `type` preset — `stratovolcano`, `shield`, `caldera`, `cinder_cone`, `lava_dome` — fills every NULL field: `base_diameter_m`, `height_m`, `crater_diameter_m`, `crater_depth_m`, `floor_frac`, `flank_exponent` (0.5 convex … 2 concave, snapped to 0.5 / 1 / 1.5 / 2 / 3), `roughness`, `gullies`, `irregularity`. `has_lava_lake` + `lake_fill_m` fill the crater; `activity` (dormant / fuming / active) adds the plume and the glow. |
| `volcanic_region` | Polygon | The outline of a volcanic zone, in `layer 02 - massifs` › `volcanoes` beside the volcano points. Drawn only for now: no exporter reads it yet. |
| `lava_flow` | LineString | Drawn **from the source downhill**: the drawing direction is the flow direction. `state` active / cooling / solid, `width_start_m` → `width_end_m`, `depth_m` (how far the crust sits below its banks). |
| `fumarole_field` | Polygon | Godot scatters vents over it at `density` vents/km², with a `gas` (steam / sulfur / co2 / chlorine) that colours the plumes and stains the rock (`stain`). Keeps its old table. |
| `fumarole_vent` | Point | One vent placed by hand. |

Lava never flows uphill. At runtime a flow is a grade-profiled line with its
own rule (`GradeProfile`, DESCENT): its surface is the running minimum of the
ground along the line, `depth_m` below it, so where the ground rises the
channel is cut through the rise — no tunnel, no viaduct. The exporter warns
when a line ends higher than it starts (from `<planet>_heightmap.tif` + the
volcano cones), and Godot warns again from the real relief. A flow whose first point is inside a
volcano's lava lake, or within 200 m of its shore, is made to start ON the
shore (on the ray from the summit): the lava leaves at the lake's level and
its channel breaches the crater rim.

Run it with *DyingStar ▸ Exporter ▸ Volcans*.

Pack kinds: `KIND_VOLCANO = 8` (POPULATE point records, the resolved style plus
the unit centre `cx/cy/cz` computed at export, baked n1…export_nside),
`KIND_LAVA = 9` (its own record, partitioned per pixel and baked down to
`max_quadtree_nside` like the roads), `KIND_FUMAROLE = 10` (POPULATE records,
polygons clipped to a box expanded by the stain feather, vents as points).

At runtime:
- **Volcanoes** ride the mountain machinery (`scenes/planet/volcano_relief.gd`,
  C# twin `MountainVolcanoNative.cs`): the same offset inside
  `sample_height_for_direction`, the same LOD gate (the crater is dropped when
  the pitch reaches its radius, the cone at half its foot — never faded), the
  same `mountain_core` for the rock colour and `mountain_mask` to fade the
  corundum cracks at the foot. The lava lake and the plume are client nodes
  (`scenes/planet/volcano/volcano_features.gd`), one per volcano.
- **Lava flows** reuse the grade machinery (`scenes/planet/lava/lava_settings.gd`,
  `GradeProfile` / `GradeBed`): a carved channel and a crust slab with
  collision, drawn with the roads (`lava_flow.gdshader`: the ground's rock ×
  a per-state darkening, glowing cracks scrolling downstream while hot).
- **Fumaroles** (`scenes/planet/fumarole/`): the vents are scattered
  deterministically per chunk (a parent chunk holds exactly its children's
  vents), drawn on the finest LOD only, decorative (no collision on either
  side); the deposit stain is baked into the ground's vertex colours.

Old planets: run `migrate_volcanic_layers.py` once (it creates the new tables
and copies `active_volcano`, `lava_dome`, `lava_river`, `fumarole` into them),
then `setup_planet_project.py`. Biome indices 26, 30, 86, 94 and 107 are
reserved. To iterate without QGIS, `PlanetData` has **Debug volcano**, **Debug
lava** and **Debug fumaroles** groups (tarsis_8 uses them), ignored once the
pack carries the matching part.

## Rocky terrain (`export_rocky_terrain.py`)

Rock blocks, ledges, buttes and inclined strata, **generated in Godot** and
described in QGIS by one layer, `rocky_terrain` (Region, `layers/rocky_terrain.py`).
Unlike a biome region it does not replace what is below: draw it over a plain,
a plateau or a `mountain_range` and its relief is **added** to theirs.

| Field | What it does |
|---|---|
| `ruggedness` | `flat` · `low` · `medium` · `rugged` · `very_rugged` — the preset (block size, ledge height, joint depth, butte rate and height). `flat` is shader + scree only. |
| `style` | `slabs` (default) · `columnar` (narrow walls, smaller blocks — cliffs) · `yardang` (buttes stretched along the wind) · `strata` (inclined ledges, dip 8-20°) · `chalk` (Seven Sisters: no ledges, soft knobs `lump_m`; the shader draws a lumpy surface, wandering cracks and flint bands on the walls). |
| overrides | `lump_m`, `lump_wavelength_m`, `cell_m`, `step_m`, `riser`, `joint_depth_m`, `joint_width_m`, `butte_rate`, `butte_height_m`, `butte_cell_m`, `butte_wall_m`, `dip_deg`, `dip_azimuth_deg`, `wind_azimuth_deg`, `elongation`, `detail_m`, `feather_m`, `seed` — NULL takes the preset; NULL azimuths, dip and seed come from the polygon's position (stable across re-exports). |

Run it with *DyingStar ▸ Exporter ▸ Terrain rocheux*.

One formula makes the ground and the cliffs: every Voronoi cell is a block
that **terraces** the ground under it with a phase of its own — slabs at
staggered heights on the flat, ledges on a slope (a cliff of blocks), tilted by
the dip (strata); rare raised cells of a coarser lattice are the buttes. So one
polygon over a whole escarpment gives a block cliff on its face and slabs on its
top and foot.

The mesh pitch is 25 m at best, so the work is split by size:
- **≥ 75 m** — geometry, in `PlanetData.sample_height_for_direction` right after
  the mountains (`scenes/planet/rock_field_relief.gd`, C# twin
  `RockFieldNative.cs`, summed in `MountainSetNative.Rock`): the mesh, the
  collision, the roads and the server see the same rocks. Integer hash only;
  bit-identical to `rock_field_noise.py` (`test/unit/test_rock_field_relief.gd`).
  Every term is zero-mean and dropped, never faded, past its cell / 3, so a
  coarser LOD loses the rocks, not the mean ground (the exporter measures the
  joint and butte means and writes them in the record).
- **1-20 m** — the terrain shaders (`scenes/planet/rock_blocks.gdshaderinc`,
  included by `planet_surface.gdshader` and `terrain_biome.gdshader`) from a
  per-vertex mask the chunk bakes into `CUSTOM1`.
- **< 2 m** — client-only scree on the finest LOD
  (`scenes/planet/rock_field/rock_field_scree.gd`), placed by the chunk worker.

The corundum cracks keep cutting through a rocky zone. Pack kind
`KIND_ROCKY = 11` (POPULATE layout, clip box expanded by the feather, never
simplified). To iterate without QGIS, `PlanetData`'s **Debug rocky terrain**
group lays five discs, flat to very rugged, eastward from `debug_rock_lonlat`
(tarsis_8 uses it), ignored once the pack carries a rocky part.

## Terrain-modifier pack (`terrainmodifier.pack`)

The per-chunk, per-LOD archive of everything that modifies terrain — roads,
craters, linear features (rivers, lava, dry beds, canyons), radial features
(caves, fumaroles, volcanoes) and biome populate zones. POIs and named regions
are **not** in it: they live in `<planet>_poi.json` (`export_poi.py`).

```
assets/qgis/export/<planet>_chunks/
    heights.pack            DSHP — elevation tiles (unchanged)
    manifest.json
    terrainmodifier.pack    DSMP — DERIVED, written by link_modifiers.py
    parts/
        strings.json        global, APPEND-ONLY string table
        roads.dsmpart       written by export_roads.py
        …                   one part per feature family
```

**The game reads nothing local, only the tile service.** `heights.pack`,
`terrainmodifier.pack` and `grade_profiles.pack` are gitignored, excluded from every
export preset, and never read by the game, the server, the star map or the tools
even when they sit on disk: everything comes over HTTP into `user://tile_cache/`.
To see an export, publish it on `unstable`, re-bake the line profiles, then promote. In QGIS
all of this is in the menu (see §3, "Publishing: from an export to `dev`"). What it runs
underneath, for troubleshooting from a shell:

```
# 1. export (relinks terrainmodifier.pack), then publish the tiles
python3 tools/planettech/publish/publish_tiles.py \
    assets/qgis/export/tarsis_3_chunks/terrainmodifier.pack --out <dist> --compress
# 2. bake the line profiles FROM the published tiles
godot --headless --path . res://tools/bake_grade_profiles.tscn -- --planet=tarsis_3 --tile-channel=unstable
godot --headless --path . res://tools/bake_dust_sea_map.tscn -- --planet=tarsis_3 --tile-channel=unstable
# 3. publish the bakes (each its own body, its own version)
python3 tools/planettech/publish/publish_tiles.py \
    assets/qgis/export/tarsis_3_chunks/grade_profiles.pack --out <dist>
python3 tools/planettech/publish/publish_tiles.py \
    assets/qgis/export/tarsis_3_chunks/dust_sea_map.bin --out <dist>
# 4. play on unstable (--tile-channel=unstable), then promote the three bodies
python3 tools/planettech/publish/stream_channels.py --dist <dist> --to dev --planet tarsis_3.mod
python3 tools/planettech/publish/stream_channels.py --dist <dist> --to dev --planet tarsis_3.lines
python3 tools/planettech/publish/stream_channels.py --dist <dist> --to dev --planet tarsis_3.dust
```

**Publishing straight to the server.** With a publication target (§2; outside QGIS:
`tools/planettech/qgis/export_config.ini` `[publish]` or `$DS_PUBLISH_SSH`), every step above
publishes by itself, in the background (`<planet>_chunks/publish.log`, shown live by
*Publication ▸ Journal de publication*):
- `link_modifiers.link()` and `export_elevation.py`, at the end of an export;
- `bake_grade_profiles.gd` and `bake_dust_sea_map.gd`, after a complete bake (the plugin's *Recuire* passes `--no-publish`
  and publishes the copy in its export folder itself).

`tools/planettech/publish/publish_remote.py` sends the pack ONCE over SSH (rsync when both
sides have it: only the changed blocks) and runs `publish_tiles.py` on the server, where the
millions of tile files are created; then it checks a sample over HTTP from your machine. An
unchanged export is not sent again. By hand:

```
python3 tools/planettech/publish/publish_remote.py --check                 # ssh, python3, dist writable
python3 tools/planettech/publish/publish_remote.py <chunks>/terrainmodifier.pack
python3 tools/planettech/publish/publish_remote.py --promote dev --planet tarsis_3.mod tarsis_3.lines tarsis_3.dust
python3 tools/planettech/publish/publish_remote.py --gc                    # --gc --yes deletes
python3 tools/planettech/publish/publish_remote.py --adopt --planet tarsis_3  # published before channels
```

**The parts live on the server, not in git.** The server keeps the last published
`terrainmodifier.pack` (in its publish workdir), and that pack holds every part:
`link_modifiers.explode()` gives them back, byte for byte (`link(explode(pack)) == pack`).
Every exporter starts with `link_modifiers.pull_parts()`: when the server has a newer pack than
this machine last saw, it is fetched (rsync delta) and exploded into `parts/`, then the exporter
rewrites ITS part on top and appends to the server's `strings.json`. If both this machine and
the server changed the pack since they last agreed, the export stops (`PartsConflict`) and
publishing refuses to overwrite the other change; `publish_remote.py --pull <planet> --force`
takes the server's, `publish_remote.py --force <pack>` keeps yours. By hand:
`python3 tools/planettech/publish/publish_remote.py --pull tarsis_3`.

A body that no channel names (elevation published before the channels, served through
its `latest.json`) is never touched by `--gc`; `--adopt` records its `latest.json` version
in `unstable`, after which it is promoted and collected like the others.

The modifiers are body `<planet>.mod` (version = the linker's `data_version`; only
the shards holding tiles are written, roads go down to n8192), the bake is body
`<planet>.lines` (version = its bytes, so a re-bake republishes one file, not the
tiles). In game `RemoteModifierPack` fetches the manifest and the floor n1..n16
once, finer tiles on demand; chunks wait for theirs in `TileResidency`. Only the
small `manifest.json` descriptors are still read locally.

**Each exporter owns one part.** Re-running `export_roads.py` rewrites
`roads.dsmpart` and relinks the pack from every part present, so it replaces the
roads and leaves the other families untouched. Because the string table only ever
grows, ids stay valid forever and the linker copies record blocks byte for byte —
two links over unchanged parts produce a byte-identical pack.

```python
# chain several exporters, link once (what Exporter ▸ Tout le pack de modificateurs does)
import export_roads, export_biomes, link_modifiers
export_roads.run(no_link=True)
export_biomes.run(no_link=True)
link_modifiers.link('tarsis_4')

# a checkout that has the pack but no parts/
link_modifiers.explode('tarsis_4')
```

### Why roads are stored per chunk

A road used to be stored **once, globally**. `PlanetChunk.generate_mesh_healpix()` then
walked its entire centerline in *every* chunk whose bounding box touched it — a
13 km road with 1177 points, rebuilt in dozens of chunks. Worse, neighbouring
chunks at different LODs sample terrain height at different pyramid levels
(`PlanetData.sample_nside_for()`), so the duplicate ribbons landed at **different
altitudes**: in game you saw two roads, the upper one floating about 2 m up.

In the pack a road is **partitioned**: at every level, each point belongs to
exactly one HEALPix tile, pieces are split on the tile boundary, and the two
pieces meeting there share a bit-identical vertex. A chunk draws its own stretch
and nothing else, so the duplication is impossible by construction rather than
avoided by a runtime test. On tarsis_4 the longest road goes from 1177 points
rebuilt per chunk to ~7 points per chunk at n8192.

Roads must be baked down to `PlanetData.max_quadtree_depth` (13 on tarsis_4,
n8192). A shallower bake would make deeper chunks share an ancestor tile — the
duplication again — so `link_modifiers.link()` refuses to build such a pack and
`PlanetData` warns at load time.

Craters, radial features and biome zones stop at `export_nside` instead: they are
point and polygon *queries*, never emitted geometry, so a shared ancestor tile is
harmless — and baking a biome polygon covering a quarter of a planet down to
n8192 would need hundreds of millions of tiles.

### Format

`DSMP v1`, spec'd in
[`export/planet/dsmp.py`](export/planet/dsmp.py) and mirrored by the reader
[`scenes/planet/modifier_pack.gd`](../../scenes/planet/modifier_pack.gd).
Coordinates are `i32` in units of 1e-7° (~1.1 cm) — `float32` loses 0.85 m at
100° of longitude, a quarter of a road's width. Unlike `heights.pack`, tiles are
sparse and variable-size, so each level carries a sorted index that the reader
binary-searches **in place** on the raw bytes (a level can hold millions of
entries; materialising them as a `Dictionary` would cost ~100 bytes of Variant
each and stall the main thread at `open()`).

Every polyline point stores its distance from the start of the **unclipped**
feature. Recomputing it from a clipped piece would restart at 0 in every tile, so
a river would snap back to its start width at each chunk seam and a road's
asphalt texture would jump at every chunk boundary.

Tests: [`test/unit/test_modifier_pack.gd`](../../test/unit/test_modifier_pack.gd),
[`test/unit/test_modifier_pack_py.py`](../../test/unit/test_modifier_pack_py.py)
(`python3` alone, no QGIS) and
[`test/unit/test_road_no_double_render.gd`](../../test/unit/test_road_no_double_render.gd).
The two encoders are pinned to each other by a shared SHA-256 of one canonical
tile, so neither can drift silently.

### Bridges over the procedural chasms

On a corundum planet the "canyons" are **not** data: they are the crack network
generated at runtime by `ArideDesertCorundumPlateauTerrain.crack_offset()` — on
tarsis_4, gorges 250 m wide and 180 m deep every 4 km. Nothing to intersect at
QGIS time, so bridge sites cannot be baked into the pack.

The road ribbon samples the RAW heightmap and never applies the crack offset, so
it already flies over every gorge at rim altitude. The server collision *does*
carve them. That mismatch is the bug: you drive along a ribbon suspended over
nothing and fall through it. Measured on tarsis_4, **8 to 14 % of every road is
over a 180 m void — 35 crossings across the 5 roads**, spans from 188 m to 731 m
(the widest ones are oblique crossings of the same 250 m gorge).

Because `crack_offset()` is a pure function of a direction plus the `PlanetData`
parameters, the crossings are found by walking the roads and evaluating the
field ([`RoadBridge`](../../scenes/planet/road/road_bridge.gd)) — and the client
and the server, walking the same roads, find bit-identical spans with nothing
replicated between them. A coarse walk at a quarter of the gorge width cannot
miss one, and each rim is then bisected to 1 m; a naive fixed 5 m walk cost 1.8 s
of frozen main thread, this costs ~190 ms and is done once at planet init.

A span can be longer than a chunk, so each is assigned to the single chunk
containing its **midpoint**, which builds the whole structure — the same
ownership trick that stops the road ribbon being drawn twice.

Bridge scenes declare their own geometry, rather than relying on a pivot
convention:

| metadata | meaning |
|---|---|
| `deck_height` | height of the driving surface above the scene origin, in metres |
| `span_length` | length of one bay along +X |
| `road_width` | usable deck width (optional) |
| `repeatable` | true when the bay may be tiled to cover any span |

Declared values are checked at load time; a mis-authored pivot is only visible
in game. `wind_valley.tscn` is the reason: its origin sits at the base of its
piers, about 97 m below the deck. It stays a hand-placed landmark — a repeated
landmark is no longer a landmark — while
[`bridge_module.tscn`](../../scenes/_universe/structures/industrial/bridge_module.tscn)
is the placeholder module the spawner tiles. Replace its primitives with the
finished art and keep the metadata block.

### Grade-limited lines: railways, and roads with `max_slope_degrees`

Two kinds of line leave the terrain-hugging ribbon and are built on a
**longitudinal profile** — `scenes/planet/road/grade_*.gd`, one code path:

- a `railway` (KIND_ROAD record, `road_type = "railway"`; its `tracks` count
  travels in the record's `lanes` slot and the decoder hands it back as `tracks`);
- a `highway` or `road` whose QGIS `max_slope_degrees` is set. The exporter
  writes it in the record's layout-2 tail (`u8 flags | u8 max_slope_deg | u16 pad`
  after `point_count`) and counts such roads in the road part manifest
  (`"profiled_roads"`); the road part manifest also says `"record_layout": 2`,
  and a pack without that key (older exports) is still decoded with the
  24-byte header — nothing to re-export.

What differs between the two is asked in one place, `GradeSettings`
(`is_profiled`, `max_grade_of`, `climbs_at_max_grade_of`, `half_width_of`,
`bed_material_of`, `span_kind_of`); `RailwaySettings` keeps what is physically
rail (track module, bed width per track, ballast, the 4 % "stay level" policy),
`RoadTerrain` the road answers (width from the record, asphalt, climb at
`tan(max_slope_degrees)`).

- **Profile** (`GradeProfile`, computed once per line at planet load, from the
  same `heights.pack` sampler on the client and the server): the line starts at
  the terrain's altitude and is laid in 200 m windows; when the terrain at the
  end of a window is further than the max grade allows from the current
  altitude, a railway stays level through that window
  (`RailwaySettings.CLIMB_AT_MAX_GRADE`) while a graded road climbs at exactly
  its max grade toward the terrain. Every 5 m the terrain is classified against
  the line: **cutting** (terrain above, less than 10 m), **tunnel** (10 m or
  more), **viaduct** (terrain more than 2 m below), or ground.
- **Bed** (`GradeBed`): a ribbon at the profile's altitude — ballast for a
  railway, asphalt for a road — with skirts down to the ground, built into the
  chunk mesh *and* the chunk collision shape.
- **Rails** (railway only, `RailwayTrack`): `railroad_01.glb` (half a track:
  half a sleeper + one rail, 1.12 m) instanced every 1.12 m, two mirrored halves
  per track, tracks 1 m apart at the sleeper ends, in one `MultiMeshInstance3D`
  per 64 m of line. Collision is a box per track per straight run, not the model.
- **Cuttings** carve the finest grid (vertices lowered to a floor + 45° walls)
  in both the mesh and the fine collision; the cells they cross are re-meshed
  8× finer (`GradeRefine`).
- **Tunnels** (`GradeTunnel`): an arched concrete tube with a headwall at each
  mouth; the terrain triangles crossing the bore are dropped in the refined patch.
- **Viaducts**: `BridgeDeck` decks pinned to the profile, at most 400 m each;
  span kind `"railway"` or `"profiled_road"` (asphalt deck), never confused with
  the crack-based road bridges.
- A planet with any profiled line switches the server to fine collision
  (`PlanetData.collision_detail_nside()` → the finest quadtree level), like
  the corundum planets.

Widths: `tracks` decides for a railway (see the table below), which has no
`width` field; a graded road keeps its `width`. Bench:
`godot --headless --path . res://test/parity/railway_probe.tscn` writes the
profile summary and a mesh/collision parity check to `user://railway_probe.txt`.

### The ribbon

The **visible ribbon** is extruded from each chunk's own stretch of centerline at the
real half-width, with flow-aligned UVs, as a slab `SURFACE_THICKNESS_M` = 8 cm thick
laid on the ground (top face at +8 cm, flanks buried 10 cm).

Roads do **not** displace the terrain. Every road surface has its own
collision: the ribbon slab is built into the chunk's collision shape
(`RoadRibbon`, same stations as the visual mesh), and a `highway` / `road` with
`max_slope_degrees` is built like a railway (see above). A planet with roads
therefore uses the fine collision grid (`PlanetData.collision_detail_nside()`).

### Highway lanes and median

A `highway` is built from its **lanes**: `lanes` × 3.5 m plus a 0.5 m central
median, so the default 4 lanes give 14.5 m. Its `width` field is **ignored**
(the layer's pre-fill only documents the result). The median comes after
`floor(lanes / 2)` lanes and is a gap in the ribbon — the ground shows through,
8 cm lower; on a profiled bed and on a bridge deck the 0.5 m strip is filled
with the structure material (regolith) instead. On corundum ground — the
corundum default biome (`corundum_default_biome`), a corundum biome, or an
outcrop zone whose `rock_type` is a corundum variety (`corundum_*`, `emery`) —
a highway's surface is melted corundum: tinted by the ground's own colour rule
(iron tint / rock tint), glossy, engraved with the ARES gaufrage tile (one lane
across, 3 m along — `road_corundum_melted.tres`). Elsewhere it is asphalt.

### Width

`RoadTerrain.get_half_width_m()` and the exporter apply the same rule: the
per-feature `width` from QGIS wins when it is set, otherwise the `road_type`
default applies — except a `highway` (lanes) and a `railway` (tracks).

| road_type | default total width | material |
|---|---|---|
| `highway` | `lanes`·3.5 m + 0.5 m median (14.5 m for 4 lanes); `width` ignored | asphalt (fixed); melted corundum on the corundum plateau |
| `road` | 6 m | asphalt (fixed) |
| `path` | 2 m | biome-adaptive (grass / dirt / sand / snow) |
| `trail` | 1 m | biome-adaptive |
| `railway` | `tracks`·2.44 m + (`tracks`−1)·1 m + 1 m shoulders (3.44 m for one track, 6.88 m for two); 5 m when `tracks` is unset | ballast bed + rail modules (`railroad_01.glb`) |

A railway is the one type with no `width` field at all: its layer only has
`name`, `tracks` and `speed_limit`, and the ballast bed is derived from
`tracks` in both `RailwaySettings.railway_half_width_m()` and
`export/planet/roads.py`.

`HALF_WIDTH_M`, `LANE_WIDTH_M`, `MEDIAN_GAP_M` and `DEFAULT_LANES` in
[`scenes/planet/road/road_terrain.gd`](../../scenes/planet/road/road_terrain.gd)
and their namesakes in [`export/planet/roads.py`](export/planet/roads.py) **must
stay in sync**. The Python side now lives in that one module (imported by
`export_roads.py`) rather than being duplicated, so there are exactly two copies
to keep aligned instead of three.

> **Known limitation:** widths are computed in degree space with no `cos(lat)`
> correction, so a road narrows in longitude away from the equator — about 9 % at
> 25° of latitude, 50 % at 60°. Fixing it means touching the export buffer, the
> ribbon builder and `BiomeQuery.get_cross_section_t()` together, otherwise the
> rendering and the vegetation suppression desynchronise.

---

## How to Use — Quick Start

### Prerequisites

- **QGIS 4.2** installed ([download](https://qgis.org/en/site/forusers/alldownloads.html)) with the
  **DyingStar** plugin (§1 at the top)
- **Godot 4.7** double-precision build (the project's engine)
- Your planet scene already has a `Planet` node with `PlanetTerrain`, `PlanetSettings`, etc.

---

### Step 1: Create a New Planet Project in QGIS

1. Open **QGIS** and make sure the PostgreSQL connection **`DyingStar`** exists
   (**Layer → Data Source Manager → PostgreSQL**).
2. *DyingStar ▸ Projet planète…* (or the toolbar's DyingStar button). Where a new project is
   saved and the optional reference GeoJSON are in *DyingStar ▸ Paramètres…*.
3. Two dialogs:
   - **planet name + radius** — the name is the PostGIS schema and the `.qgz` name
   - **layer picker** — a checkable tree `Region / POI / Lines → category → layer`.
     Untick what this planet will never use. Under a layer that declares a value
     list (rock types…), tick the values that exist on this planet: they become
     that field's dropdown. On a re-run, layers already in the database are
     pre-ticked. Unticking removes the layer from the project and drops its
     table **only if it is empty** — drawn data is never deleted.
4. The layer tree is organised by **stage** — the order the layers apply on the
   ground — then by category (`STAGES` in `layers/model.py`, `stage=` on a
   `Category` or a `Layer`):
   - **layer 00 - base** — `contours` (the heightmap), `region`, `world border`
   - **layer 01 - outcrop** — `plateau`, `volcanic` (the bedrock), directly in the
     group (`flat=True` on the category)
   - **layer 02 - massifs** — `mountains/mountain range|ridge`, `volcanoes/volcano`:
     summed into the relief in one pass, so their order does not matter
   - **layer 03 - rocky terrain** — `rocky terrain` (directly in the group), laid
     over the ground below it
   - **layer 10 - final** — `roads/highway|road|path|trail|railway`,
     `volcanoes/lava flow|fumarole field|fumarole vent`, `poi`
   - **uncategorized** — every other biome category (`forest/temperate forest`,
     `maritime river/river`…), until we decide which ones stay

   Re-running the setup moves every layer back to its group (an existing
   `uncategorized` group is reused) and removes the emptied groups. The overlap
   between biomes is NOT the tree order: it is the category's `priority`.

Each layer is a PostGIS table named after its slug (`sandy_desert`, `river`,
`highway`) in the schema `<planet_name>`. Re-running the script on an existing
planet loads the tables untouched and re-applies widgets/styles from the
definitions (*DyingStar ▸ Mettre à jour les couches…* does it without asking the name and
radius). A project that already has a file is saved in place; a new one goes to
`<projects folder>/<planet_name>/<planet_name>.qgz`.

#### Layer definitions (`layers/`)

```
layers/
  __init__.py      registry: discovers categories, creates the tree (setup_all)
  model.py         Category / BiomeCategory / Layer / Field / Range / Color / ValueMap
  core.py          PostGIS: schema, tables, last_updated trigger, widgets, symbols
  dialog.py        the two Qt dialogs
  rocks.py         ROCK_TYPES shared value list + rock_field()
  base.py          world border, contours, region
  poi.py           poi
  roads.py         highway / road / path / trail / railway (one layer each)
  biomes/
    forest.py, icy.py, maritime_river.py, …   one module per biome category
```

A biome is three lines in its category module:

```python
CATEGORY.biome(
    11, 'temperate_forest', '#2d5a1e',
    'Forest formation composed of deciduous trees or mixed stands…',
    planet_type='terrestrial',
    fields=[
        Field('density', 'double', 'Vegetation density 0.0-1.0', widget=Range(0.0, 1.0, 0.01)),
        Field('canopy_height', 'integer', 'Canopy height in metres', widget=Range(0, 200, 1)),
    ],
)
```

`biome_type` becomes `<category>-<slug>` (`forest-temperate_forest`), the table
`<slug>`, the QGIS name `<slug with spaces>`. `geom='LineString'` / `'Point'`
makes it a line / point layer (**Lines** / **POI** in the layer picker); `terrain_modifier=True` flags biomes that
alter the heightmap. `fields=[rock_field()]` adds the per-planet rock dropdown.
Every biome layer carries `biome_type`, `biome_index`, `color_hex`,
`terrain_modifier`, `planet_type`, `ds_category`, `ds_layer` as QGIS custom
properties — that is what the export scripts read.

To add a category: create `layers/biomes/<name>.py` with
`CATEGORY = BiomeCategory('<name>')`. Nothing to register. Unique tables,
`biome_type` and `biome_index` are enforced at load time. `BiomeCategory(...,
priority=N)` sets the overlap priority of its Region layers (written on the
layer as `ds_priority`, applied by `export_biomes.py` — see "Regions pipeline").

---

### Step 2: Design Your Planet

Now use the standard QGIS editing tools to draw your planet's features. The coordinate system is **EPSG:4326** (longitude/latitude in degrees), which maps directly onto the planet sphere:

- **X = Longitude**: −180° (left) to +180° (right)
- **Y = Latitude**: −90° (south pole) to +90° (north pole)

#### Draw Elevation Contours
1. Select the **layer 00 - base → contours** layer in the Layers panel
2. Click the **pencil icon** (Toggle Editing) in the toolbar
3. Click **Add Line Feature** (the line drawing tool)
4. Draw a contour line on the map — each click adds a vertex, double-click to finish
5. In the popup dialog, enter the `elevation` value in meters (e.g., `500`)
6. Repeat for more contour lines at different elevations
7. Click the **floppy disk icon** to save edits

#### Draw Biome Zones
1. Select the biome's layer (e.g. **uncategorized → forest → temperate forest**) → Toggle Editing
2. Click **Add Polygon Feature** (or line / point for line / point biomes)
3. Draw the zone — double-click to close the polygon
4. In the popup, fill in the biome-specific fields (`name`, `density`, `canopy_height`,
   `radius`, `width_start`…). The biome type and index are properties of the layer,
   not of the feature — nothing to type.
5. Save edits

#### Draw Roads
1. Select the road type's layer (**layer 10 - final → roads → highway / road / path / trail / railway**) → Toggle Editing
2. Click **Add Line Feature** and draw the road
3. `width`, `lanes`, `surface`, `speed_limit`… are pre-filled for that road type; override per feature if needed.
   A railway only asks for `tracks` (and `speed_limit`) — its bed width follows the track count.
   On a `highway` / `road`, `max_slope_degrees` is empty by default (the road hugs the
   terrain); set it and Godot builds the road on a grade-limited profile with cuttings,
   tunnels and viaducts
4. **Tip**: enable snapping (**Project → Snapping Options** or press **S**) so roads connect at intersections
5. Save edits

#### Place Points of Interest
1. Select the **layer 10 - final → poi** layer → Toggle Editing
2. Click **Add Point Feature** and click where you want to place a city or a village
3. Fill in: `name`, `poi_type` (city / railway city / factory village / mining village), `population`,
   `radius` (influence radius in metres) and `description`. Picking `poi_type` fills `population` and
   `radius` with the type's values (`POI_DEFAULTS` in `layers/poi.py`); a value typed by hand afterwards
   is kept until the type changes again
4. Save edits, then see the POI pipeline section above to get them into Godot

#### Draw Water Bodies
1. Select **uncategorized → maritime river → ocean** (or `lake`, `delta`…; rivers are
   the line layer **uncategorized → maritime river → river**) → Toggle Editing
2. Click **Add Polygon Feature** and outline the area
3. Fill in the optional fields (`name`, `water_color`, `salinity`…)
4. Save edits

> **Tip**: Save your QGIS project often (**Ctrl+S**). You can reopen it anytime from `assets/qgis/<planet>.qgz`.

---

### Step 3: Export from QGIS

One script per family, each in *DyingStar ▸ Exporter* with the planet project open:

- `export_elevation.py` — the elevation (`heights.pack`), see
  [Elevation — from contours to a pack](https://developper.dyingstar-game.com/docs/planetTech/elevation_export);
- `export_poi.py` — points of interest and named regions (`<planet>_poi.json`, read locally:
  commit it);
- `export_biomes.py`, `export_roads.py`, `export_mountains.py`, `export_volcanoes.py`,
  `export_rocky_terrain.py` — one part each of the modifier pack (sections above).

With a publication target set (§2), each export pulls the team's parts from the server,
relinks and publishes on its own. Then re-bake the line profiles and promote, all from the
*Publication* menu (§3, "Publishing: from an export to `dev`"). The game reads nothing of this
locally but the `manifest.json` descriptors and the POI JSON.

---

### Step 4: Import into Godot

Once the QGIS export script has been run, the planet textures and metadata sit in
`assets/qgis/export/`.  This step turns them into a playable planet inside Godot.

#### 4.1 — Planet system overview

The planet system lives in `scenes/planet/` and is built around four scripts:

| File | Role |
|---|---|
| `planet_data.gd` | `PlanetData` **Resource** — radius, textures, LOD distances, coordinate helpers |
| `planet_body.gd` | `Planet` **Node3D** — root node, client / server orchestration, atmosphere hook |
| `planet_terrain.gd` | `PlanetTerrain` — quadtree manager, creates / destroys chunks each frame |
| `planet_chunk.gd` | `PlanetChunk` — static mesh & collision-shape generators |

The generic template `base_planet.tscn` provides the default node hierarchy and is
preloaded by `NetworkOrchestrator`.  Each specific planet (e.g. `tarsis_4.tscn`) is
a standalone scene that references these scripts with its own `PlanetData` sub-resource.

#### 4.2 — Node hierarchy

```
Planet (Node3D)  ← planet_body.gd, holds PlanetData resource
├── PlanetTerrain (Node3D)  ← planet_terrain.gd
│   ├── Chunks (Node3D)  ← dynamic: MeshInstance3D children
│   └── PlayerSpawnPointsList (Node3D)
│       └── PlayerSpawnPoint01 (Marker3D)
├── FarLODSphere (MeshInstance3D)  ← simple sphere + colormap texture
└── Atmosphere (instance)  ← extremely_fast_atmosphere (optional)
```

#### 4.3 — Creating a new planet scene

1. **Create the scene file** in `scenes/systems/<system>/<planet>.tscn`.
2. **Add ext_resources** for the three scripts (`planet_body.gd`, `planet_terrain.gd`,
   `planet_data.gd`) and for each exported texture (`heightmap.png`, `biomemap.png`,
   `colormap.png`).
3. **Define a PlanetData sub-resource** and set its properties from the
   `<planet>_planet.json` metadata produced by QGIS:

   | Property | Source |
   |---|---|
   | `planet_name` | filename stem, e.g. `"tarsis_4"` |
   | `radius` | `planet.json → radius` |
   | `max_height` | highest contour value (e.g. `1000.0`) |
   | `atmosphere_height` | ≈ 2-3 % of radius |
   | `lod0_distance` … `lod4_distance` | `planet.json → lod_config` |
   | `chunk_heightmaps_dir` | Relative path to chunks dir, e.g. `assets/qgis/export/tarsis_4_chunks` |
   | `chunk_export_depth` | From `chunk_manifest.json → export_depth` (e.g. `3`) |
   | `heightmap` | (Optional fallback) ExtResource to global heightmap PNG |
   | `biomemap` / `colormap` | ExtResource refs to the exported PNGs |
   | `chunk_resolution` | `32` (vertices per chunk edge at LOD 0) |
   | `max_quadtree_depth` | `planet.json → max_quadtree_depth` (auto-computed from radius) |

4. **Build the node tree** as shown in §4.2.  The root `Node3D` gets `planet_body.gd`;
   `PlanetTerrain` gets `planet_terrain.gd`.
5. **Add spawn points** as `Marker3D` children of `PlayerSpawnPointsList`.  Convert
   longitude / latitude from the POI GeoJSON to 3D:

   ```
   x = radius × cos(lat_rad) × cos(lon_rad)
   y = radius × sin(lat_rad)
   z = −radius × cos(lat_rad) × sin(lon_rad)   (minus: east on the right seen from outside)
   ```

6. **(Optional) Add an atmosphere** — instance
   `addons/extremely_fast_atmosphere/atmosphere/atmosphere.tscn` as a child and set
   `planet_radius` and `atmosphere_height`.  The sun reference is resolved automatically
   at runtime by `planet_body.gd`.

#### 4.4 — LOD system (cube-sphere quadtree)

The terrain uses a **cube-sphere projection** with 6 root faces, each recursively
subdivided into a quadtree based on camera (client) or closest-player (server) distance.

| LOD | Distance | Chunks | Rendering |
|---|---|---|---|
| 0 | < `lod0_distance` | 32 × 32 verts | Full detail terrain mesh |
| 1 | < `lod1_distance` | 16 × 16 verts | Medium detail mesh |
| 2 | < `lod2_distance` | 8 × 8 verts | Low detail mesh |
| 3 | < `lod3_distance` | 8 × 8 verts | Coarse patches + far-LOD sphere |
| 4 | < `lod4_distance` | — | Far-LOD sphere only (colormap) |

The quadtree updates every **0.25 s**.  Chunks behind the planet (dot < −0.3) are
culled on the client.

#### 4.5 — Client / server split

| Concern               | Client      | Server  |
|-----------------------|-------------|---------|
| Terrain meshes        | ✔ MeshInstance3D per chunk | ✘ |
| Collision shapes      | ✘           | ✔ ConcavePolygonShape3D (LOD 0-1 only) |
| Base sphere collision | ✘           | ✔ SphereShape3D (all distances) |
| Atmosphere            | ✔           | ✘       |
| Far-LOD sphere        | ✔ (LOD ≥ 3) | ✘       |

The role is detected at runtime via `GameOrchestrator.is_server()`.

#### 4.6 — Example: Tarsis 4

`scenes/systems/tarsis/tarsis_4.tscn` is a complete reference planet:

- Radius **2 118 666 m**, max terrain height **1 000 m**
- Textures from `assets/qgis/export/tarsis_4_*.png`
- LOD distances: 5 000 / 50 000 / 200 000 / 2 000 000 / 500 000 000 m
- One spawn point (mine village) at lon −83.7°, lat 11.5°
- Atmosphere with 50 km shell height

Use this scene as a template when adding new planets.

---

## Useful QGIS Shortcuts

| Key | Action |
|---|---|
| **Ctrl+Alt+P** | Open Python Console |
| **E** | Toggle layer editing |
| **Ctrl+Z** | Undo |
| **Ctrl+S** | Save project |
| **Ctrl+Shift+S** | Save all layers |
| **S** | Toggle snapping |
| **V** | Select/Move tool |
| **Scroll wheel** | Zoom in/out |
| **Middle mouse** | Pan the map |