"""
Export the canyons and cliffs to `parts/canyon_zones.dsmpart`, `parts/canyons.dsmpart`,
`parts/cliffs.dsmpart` and `parts/shore_cliffs.dsmpart`, and relink the pack.
=======================================================================================

The three layers of layers/biomes/rocky_landform.py drawn in the massifs stage —
`canyon_zone` polygons (a procedural canyon network), `canyon` floor lines and
`cliff` crest lines — describe WHERE and in which STYLE, like the mountains
(export_mountains.py). This script only tiles the features and their
parameters into the terrain-modifier pack (export/planet/canyons.py: expanded
clip box for the zones, tile-clipped line pieces with their abscissa for the lines, presets).

The game carves the `canyon` lines (kind 13, scenes/planet/canyon/canyon_lines.gd)
and the `cliff` lines (kind 14) when PlanetData.pack_canyons is on; the
`canyon_zone` polygons (kind 12) are stored but not drawn yet.

The `shore_cliff` lines (Dying Cliffs, kind 15) are stored WHOLE at level n1
(export/planet/shore_cliffs.py): the game raises the plateau to a lip and drops a
wall into the dust sea along each of them (PlanetData.prepare_shores). No
shore_cliff layer, or an empty one: no part, the pack is unchanged.

Outputs
-------
    <planet>_chunks/parts/canyon_zones.dsmpart
    <planet>_chunks/parts/canyons.dsmpart
    <planet>_chunks/parts/cliffs.dsmpart
    <planet>_chunks/parts/shore_cliffs.dsmpart    (only with shore_cliff lines)  then merged into
    <planet>_chunks/terrainmodifier.pack          by link_modifiers.link()

Run from QGIS: DyingStar ▸ Export (the plugin). From the Python console:
    import export_canyons; export_canyons.run()
"""

import datetime
import json
import os
import sys

from qgis.core import (
    Qgis,
    QgsProject,
    QgsVectorLayer,
)

_THIS_DIR = os.path.dirname(os.path.abspath(__file__))
if _THIS_DIR not in sys.path:
    sys.path.insert(0, _THIS_DIR)

import link_modifiers                                   # noqa: E402
import ds_project                                       # noqa: E402
from export.planet import dsmp                          # noqa: E402
from export.planet import canyons as canyons_lib        # noqa: E402
from export.planet import shore_cliffs as shore_lib     # noqa: E402
from export.planet.dsmp_strings import StringTable      # noqa: E402

# ============================================================
# CONFIGURATION
# ============================================================
# The planet of the open project, read by _configure() at each run (ds_project.py).
PLANET_NAME = None
PLANET_RADIUS = None
# DS_EXPORT_DIR -> export_config.ini [paths] export_dir -> <checkout>/assets/qgis/export.
EXPORT_DIR = None
EXPORT_NSIDE_FALLBACK = 64
MAX_QUADTREE_DEPTH = None

# Set True to skip the relink (chain exporters, link once at the end).
NO_LINK = False


def _configure(no_link=False):
    """Read the open project's planet and the export folder; at the start of every run."""
    global PLANET_NAME, PLANET_RADIUS, EXPORT_DIR, MAX_QUADTREE_DEPTH, NO_LINK
    planet = ds_project.planet()
    PLANET_NAME = planet.name
    PLANET_RADIUS = int(planet.radius_m)
    MAX_QUADTREE_DEPTH = planet.max_quadtree_depth
    EXPORT_DIR = link_modifiers.resolve_export_dir()
    NO_LINK = bool(no_link)


# ============================================================
# Helpers (as in export_mountains.py)
# ============================================================
def _is_null(value):
    if value is None:
        return True
    if hasattr(value, "isNull"):
        return bool(value.isNull())
    return str(value) == "NULL"


def _plain(value):
    if isinstance(value, bool):
        return value
    if isinstance(value, (int, float, str)):
        return value
    try:
        return float(value)
    except (TypeError, ValueError):
        return str(value)


def _read_export_nside():
    path = os.path.join(EXPORT_DIR, f"{PLANET_NAME}_chunks", "manifest.json")
    if not os.path.exists(path):
        print(f"  ! no {path} — assuming export_nside={EXPORT_NSIDE_FALLBACK}")
        return EXPORT_NSIDE_FALLBACK
    with open(path, "r", encoding="utf-8") as fh:
        m = json.load(fh)
    return int(m.get("nside_max") or m.get("nside") or EXPORT_NSIDE_FALLBACK)


def find_layers(kind, geom_type):
    """Project layers whose `ds_kind` custom property is [kind]."""
    out = []
    for layer in QgsProject.instance().mapLayers().values():
        if not isinstance(layer, QgsVectorLayer):
            continue
        if layer.geometryType() != geom_type:
            continue
        if str(layer.customProperty("ds_kind", "") or "") != kind:
            continue
        out.append(layer)
    return out


def _fields_of(feat):
    props = {}
    for field in feat.fields():
        name = field.name()
        if name in ("fid", "id", "last_updated"):
            continue
        value = feat[name]
        if _is_null(value):
            continue
        props[name] = _plain(value)
    return props


def _outer_rings(geom):
    if geom is None or geom.isEmpty():
        return []
    raw = json.loads(geom.asJson())
    gtype = raw.get("type")
    polys = []
    if gtype == "Polygon":
        polys = [raw.get("coordinates", [])]
    elif gtype == "MultiPolygon":
        polys = raw.get("coordinates", [])
    rings = []
    for rings_of_poly in polys:
        if not rings_of_poly:
            continue
        ring = [(float(p[0]), float(p[1])) for p in rings_of_poly[0]]
        if len(ring) > 1 and ring[0] == ring[-1]:
            ring.pop()
        if len(ring) >= 3:
            rings.append(ring)
    return rings


def _lines(geom):
    if geom is None or geom.isEmpty():
        return []
    raw = json.loads(geom.asJson())
    gtype = raw.get("type")
    if gtype == "LineString":
        parts = [raw.get("coordinates", [])]
    elif gtype == "MultiLineString":
        parts = raw.get("coordinates", [])
    else:
        parts = []
    return [[(float(p[0]), float(p[1])) for p in part] for part in parts if len(part) >= 2]


def collect_zones(layers):
    """A canyon network has no enclave: only the outer ring is read, like a mountain_range."""
    zones = []
    for layer in layers:
        n = 0
        for feat in layer.getFeatures():
            props = _fields_of(feat)
            for ring in _outer_rings(feat.geometry()):
                zones.append({"ring": ring, "props": props})
                n += 1
        print(f"  {layer.name():<32} {n} zone(s)")
    return zones


def collect_lines(layers):
    lines = []
    for layer in layers:
        n = 0
        for feat in layer.getFeatures():
            props = _fields_of(feat)
            for pts in _lines(feat.geometry()):
                lines.append({"points": pts, "props": props})
                n += 1
        print(f"  {layer.name():<32} {n} line(s)")
    return lines


def collect_shore_lines(layers):
    """The shore cliff lines with their table id (the game's line id): a MultiLineString row gives one line per
    part, the first keeps the id, the next ones are refused (the id would repeat)."""
    lines = []
    for layer in layers:
        n = 0
        has_id = layer.fields().indexOf("id") >= 0
        for feat in layer.getFeatures():
            props = _fields_of(feat)
            parts = _lines(feat.geometry())
            if len(parts) > 1:
                raise ValueError(f"shore_cliff {feat.id()}: a MultiLineString of {len(parts)} parts — one line a row")
            lid = feat["id"] if has_id and not _is_null(feat["id"]) else feat.id()
            for pts in parts:
                lines.append({"id": int(lid), "points": pts, "props": props})
                n += 1
        print(f"  {layer.name():<32} {n} line(s)")
    return lines


# ============================================================
# Export
# ============================================================
def export_parts(zones, canyons, cliffs, shores=None):
    """shores: the shore_cliff lines, or None when the project has no shore_cliff layer (its part is then left as
    it is: a project without the layer must not take the team's shores off the map)."""
    # The team's parts and string table first: this export rewrites only its own parts.
    link_modifiers.pull_parts(PLANET_NAME, EXPORT_DIR)
    parts_dir = link_modifiers.parts_dir_for(PLANET_NAME, EXPORT_DIR)
    os.makedirs(parts_dir, exist_ok=True)
    export_nside = _read_export_nside()
    max_quadtree_nside = 1 << MAX_QUADTREE_DEPTH

    table = StringTable.load(parts_dir)
    baseline = table.as_list()
    stamp = {
        "planet_name": PLANET_NAME,
        "generated_by": "export_canyons.py",
        "generated_at": datetime.datetime.now().isoformat(timespec="seconds"),
    }

    print(f"  Building canyon zone part (export_nside={export_nside})")
    levels, manifest = canyons_lib.build_zone_part(
        zones, PLANET_RADIUS, export_nside, max_quadtree_nside, table)
    manifest.update(stamp, source_layer="canyon_zone")
    p = link_modifiers.part_path(PLANET_NAME, "canyon_zone", EXPORT_DIR)
    dsmp.write_part(p, dsmp.KIND_CANYON_ZONE, levels, manifest)
    print(f"  ✓ {p} ({os.path.getsize(p) / 1024.0:.1f} KB)")

    for kind, code, lines in (("canyon", dsmp.KIND_CANYON, canyons),
                              ("cliff", dsmp.KIND_CLIFF, cliffs)):
        print(f"  Building {kind} part")
        levels, manifest = canyons_lib.build_line_part(
            kind, lines, PLANET_RADIUS, export_nside, max_quadtree_nside, table)
        manifest.update(stamp, source_layer=kind)
        p = link_modifiers.part_path(PLANET_NAME, kind, EXPORT_DIR)
        dsmp.write_part(p, code, levels, manifest)
        print(f"  ✓ {p} ({os.path.getsize(p) / 1024.0:.1f} KB)")

    p = link_modifiers.part_path(PLANET_NAME, "shore_cliff", EXPORT_DIR)
    if shores:
        print("  Building shore_cliff part (whole lines, n1)")
        levels, manifest = shore_lib.build_part(shores, PLANET_RADIUS, table)
        manifest.update(stamp, source_layer="shore_cliff")
        dsmp.write_part(p, dsmp.KIND_SHORE_CLIFF, levels, manifest)
        print(f"  ✓ {p} ({os.path.getsize(p) / 1024.0:.1f} KB)")
    elif shores is not None and os.path.exists(p):
        # The layer was emptied: its old part would keep shores the map no longer has.
        os.remove(p)
        print(f"  ✓ {p} removed (no shore_cliff line)")

    table.assert_extends(baseline)
    table.save(parts_dir)

    if NO_LINK:
        print("  NO_LINK set — run link_modifiers.link('%s') when you are done." % PLANET_NAME)
        return
    link_modifiers.link(PLANET_NAME, EXPORT_DIR)


def prepare(no_link=False):
    """Main thread: read the layers. Returns the export to run (any thread), or None."""
    _configure(no_link)
    print("=" * 64)
    print(f"  Canyons and cliffs export — planet '{PLANET_NAME}'")
    print("=" * 64)
    zone_layers = find_layers("canyon_zone", Qgis.GeometryType.Polygon)
    canyon_layers = find_layers("canyon", Qgis.GeometryType.Line)
    cliff_layers = find_layers("cliff", Qgis.GeometryType.Line)
    shore_layers = find_layers("shore_cliff", Qgis.GeometryType.Line)
    if not zone_layers and not canyon_layers and not cliff_layers and not shore_layers:
        print("  ✗ No canyon_zone / canyon / cliff / shore_cliff layer in the project (re-run "
              "Mettre à jour les couches to create them).")
        return None
    zones = collect_zones(zone_layers)
    canyons = collect_lines(canyon_layers)
    cliffs = collect_lines(cliff_layers)
    shores = collect_shore_lines(shore_layers) if shore_layers else None
    print("-" * 64)
    print(f"  {len(zones)} canyon zone(s), {len(canyons)} canyon(s), {len(cliffs)} cliff(s), "
          f"{len(shores or ())} shore cliff(s)")

    def work():
        export_parts(zones, canyons, cliffs, shores)
        print("=" * 64)
        print("  ✓ Done.")
        print("=" * 64)
    return work


def run(no_link=False):
    """The whole export, on the calling thread."""
    work = prepare(no_link)
    if work is not None:
        work()


if __name__ == "__main__":
    run()
