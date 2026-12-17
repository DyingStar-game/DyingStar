# Shore cliffs — the interim generator of the shore cliff lines

Where the corundum plateau (`outcrop-plateau`) of Tarsis 3 meets the dust sea, the game can raise a cliff along a
line: the plateau is lifted to a lip, then a wall drops below the sea's surface (Dying Cliffs). The game reads those
lines from the MAP: the `shore_cliff` part of the modifier pack (kind 15, whole lines at level n1,
`tools/planettech/qgis/export/planet/shore_cliffs.py`), exported by `export_canyons.py` from the QGIS layer
`shore_cliff` (table `<planet>.shore_cliff`), read by `PlanetData.prepare_shores`. Without that part nothing
changes, the chunk cache key included.

This folder is the command-line tool that traces those lines along **every** shore of the plateau. It writes a
lines file (JSON, format 5); the lines reach the QGIS table once (an SQL insert by the table's owner, or by hand in
QGIS), and from there the map, like every other line of the map. The game itself no longer reads this file
(`PlanetData.prepare_shores_from` still does, for tests and tools).

- [What it reads and writes](#what-it-reads-and-writes)
- [Pipeline](#pipeline)
- [The current run](#the-current-run)
- [Dependencies](#dependencies)
- [Files](#files)

## What it reads and writes

- **Read only**:
  - the elevation tiles of one map version on the tile service (`planettech.dyingstar-game.space`);
  - the published map's parts (`.dsmpart`, DSMQ: `biomes`, `roads`, `volcanoes`, `mountains`, `canyons`, and
    `strings.json`);
  - the body's POI file (`assets/qgis/export/<planet>_poi.json`).
- **Writes**:
  - the downloaded tiles, in its own cache (`--cache`, by default a folder of the system's temporary directory).
    Never the game's `user://` cache: a tool writing there could leave the game reading another map version.
  - the run's intermediate files, in the work folder you name (`--work`);
  - the shore lines file (`--out`, by default `assets/qgis/export/<planet>_shores.json`).

Nothing else is written anywhere. Nothing is published.

## Pipeline

Run from the repository root. Pin the map version (`--tile-version`): by default the steps resolve what the
`unstable` channel points at, which may move between two steps. The parts must be those of the map the tiles belong
to, or the plateau's ground will not match its relief.

```sh
V=af187a067b584b4d                                   # tile service map version
W=/path/to/work                                      # intermediate files
PARTS=/path/to/published/tarsis_3_chunks/parts       # the published map's parts
T=tools/planettech/shore_cliffs

python $T/coarse_dem.py   --work $W --tile-version $V     # 1. whole body at n64 (~3.2 km)
python $T/shore_points.py --work $W --tile-version $V     # 2. the 3 300 m shore every ~794 m (n256)
python $T/biomes.py       --work $W --parts $PARTS        # 3. the map's ground at each of those points
python $T/trace.py        --work $W --tile-version $V --parts $PARTS   # 4. base lines (n1024, ~198 m)
python $T/sculpt.py       --work $W                       # 5. cliffs -> assets/qgis/export/tarsis_3_shores.json
```

Optional, when a hand-drawn line must win over the automatic ones (Tarsis 3's site 1, the validated prototype):

```sh
python $T/sculpt.py --work $W --out $W/shores_auto.json
python $T/merge.py  --auto $W/shores_auto.json --hand /path/to/hand_drawn_shores.json   # 6.
```

| Step | What it does |
|---|---|
| 1. `coarse_dem.py` | The 12 faces at n64. Locates the shore; background under the fine tiles in step 4. |
| 2. `shore_points.py` | The 3 300 m crossings on the n256 tiles the coarse shore crosses, with a Cauchy-Crofton weight. |
| 3. `biomes.py` | The biome and rock the game would pick at each point (the logic of `ModifierPack.populate_zones_at`). |
| 4. `trace.py` | The 3 300 m contours in the n1024 tiles around the plateau's shore points; only the plateau's pieces (gaps under 600 m filled), cut within 1.5 km of a road, 4 km of a volcano, 2.5 km of a Dying Mountain massif, 2 km of a canyon, or a POI's radius + 2.5 km; pieces under 2.5 km dropped; the land put on the LEFT. |
| 5. `sculpt.py` | Per 5 km window, the lip, drop and ramps from the plateau behind the shore (a 100–150 m visible wall, plateau raised by 110 m at most, ramp 3 % at most; narrow plateaus get a lower cliff, under 1 km none). Then a toothed coast (spurs, re-entrants, saw teeth, promontories, straight stretches with small fractures), a meander where the base is straight for kilometres, all seeded from the piece's first point. Lines of 30 km at most (open ends between pieces); sea-side bands narrowed where two shores face each other within 3.5 km. Writes the game's file, format version 5. |
| 6. `merge.py` | Removes the automatic points within 6 km of a hand-drawn line, keeps the rest (pieces over 2.5 km, closed ends where cut) and appends the hand-drawn lines. |

The random draws are seeded from the geometry: the same inputs give the same file, byte for byte.

The cracks of the plateau are not in the tiles: the game notches the lip where a crack crosses it (`SetCracks`).

## The current run

Map version `af187a067b584b4d` (unstable), parts of the published map `a68461c5`, Tarsis 3:

| | |
|---|---|
| Plateau shore traced (~198 m a sample) | 19 840 km |
| Removed | near roads 1.5 km, near canyons 109 km, pieces too short 420 km (volcanoes, massifs, POI: none) |
| Base lines | 1 113 (19 026 km) |
| **Cliff** | **18 243 km, 1 083 pieces, 1 502 lines** |
| Visible wall | 100–125 m: 18 083 km; 75–100 m: 119 km; 50–75 m: 41 km; no cliff: 242 km |
| File | ~53 MB (53 111 148 bytes), 2.30 M points (one every 12 m) |

Every step but `biomes.py` takes a minute or two once the tiles are cached; `biomes.py` a few minutes on 12 processes.
The first run downloads ~19 000 n1024 tiles plus the n64 and n256 levels.

## Dependencies

Python 3.10+, with `numpy`, `scipy`, `scikit-image`, `shapely` (steps 4–5) and nothing else (`Pillow` is not needed:
the preview map the research scripts drew is not part of this tool).

```sh
pip install numpy scipy scikit-image shapely
```

## Files

| File | |
|---|---|
| `elevation_tiles.py` | Tile service reader: DSTL tiles, `present.bin`, missing tiles rebuilt from the parent, disk cache, HEALPix NESTED conversions, bilinear sampling. |
| `map_parts.py` | Read-only DSMQ decoder (the layout of `qgis/export/planet/dsmp.py`) and the biome at a point. |
| `common.py` | Options, work-folder file names, sphere helpers. |
| `coarse_dem.py`, `shore_points.py`, `biomes.py`, `trace.py`, `sculpt.py`, `merge.py` | The steps above. |
