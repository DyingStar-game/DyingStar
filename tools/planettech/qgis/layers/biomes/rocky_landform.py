"""
Rocky landform — 9 biomes, + the canyon zone (not a biome).
=================================================================

Canyons and cliffs follow the mountains' pattern (layers/mountains.py): they
only describe the INTENT, in the massifs stage, and export_canyons.py tiles
them into parts/canyon_zones.dsmpart, canyons.dsmpart and cliffs.dsmpart.

``canyon_zone`` (Region)
    The area of a canyon NETWORK the game generates (like a mountain_range:
    a polygon and a style). Pick a ``style`` and leave the other fields NULL,
    or set them to override the preset:

        dendritic  river-cut branching network (Grand Canyon)
        rift       few wide, straight fault troughs (grabens)
        slot       dense, narrow, deep slots
        mesa       wide canyons leaving mesas and buttes (Canyonlands)

    The depth fades to zero over ``feather_m`` INSIDE the outline.

``canyon`` (Lines)
    One canyon traced by hand: its FLOOR centreline, drawn from the head
    downstream. Overlaps a canyon_zone (the traced one is the trunk).

``cliff`` (Lines)
    The crest line of an escarpment, HIGH side on the LEFT of the drawing
    direction (the ridge's asymmetry convention).

NULL values of the lines are filled from a preset of their ``profile`` /
``shape``. The presets live in export/planet/canyons.py. The game carves the
``canyon`` and ``cliff`` lines (scenes/planet/canyon/canyon_lines.gd); the
``canyon_zone`` polygons are stored but not drawn yet.
"""

from ..model import BiomeCategory, Layer, Field, Range, ValueMap, Widget, STAGE_MASSIFS
from ..rocks import rock_fields

CATEGORY = BiomeCategory('rocky_landform')


def _opt(minimum, maximum, step):
    """A Range that accepts NULL (= take the preset value)."""
    return Widget("Range", {"Min": minimum, "Max": maximum, "Step": step, "AllowNull": True})

CATEGORY.biome(
    22, 'raw_mountain', '#7a7a7a',
    ('A high-altitude summit or slope located above the lichen growth limit. The landscape '
     'is dominated by exposed bedrock'),
    planet_type='terrestrial',
)

CATEGORY.biome(
    23, 'alpine_mountain', '#6a8a5a',
    ('A mountain zone located between the tree line and the permanent snow line. '
     'Characterized by short grasslands (alpine meadows) and flora adapted to intense UV '
     'radiation and strong winds'),
    planet_type='terrestrial',
)

CLIFF_SHAPES = [
    ("Straight — clean vertical face", "straight"),
    ("Eroded — rounded, scree at the foot", "eroded"),
    ("Fractured — blocky, stepped face", "fractured"),
    ("Spiky — needles and pinnacles along the edge", "spiky"),
]

CATEGORY.biome(
    24, 'cliff', '#6e6e6e',
    ('Rocky escarpment with a near-vertical face.  Drawn as the crest line: the HIGH side is '
     'on the LEFT of the drawing direction.'),
    geom='LineString',
    direction_marker=True,
    planet_type='terrestrial',
    terrain_modifier=True,
    properties={"ds_kind": "cliff"},
    stage=STAGE_MASSIFS,
    fields=[
        Field('height', 'double', 'Face height (metres)', widget=Range(1, 5000, 1)),
        Field('shape', 'string', 'Face shape', widget=ValueMap(CLIFF_SHAPES),
              default="'eroded'"),
        *rock_fields(),
    ],
)

CANYON_PROFILES = [
    ("V — river-cut, sloping walls", "v"),
    ("U — glacial, flat floor", "u"),
    ("Slot — narrow, vertical walls", "slot"),
    ("Staircase — cliffs and talus in steps (Grand Canyon)", "staircase"),
]

CATEGORY.biome(
    25, 'canyon', '#8a5a3a',
    'Deep gorge with steep walls.  Drawn as the floor centreline, from the head downstream.',
    geom='LineString',
    direction_marker=True,
    planet_type='terrestrial',
    terrain_modifier=True,
    properties={"ds_kind": "canyon"},
    stage=STAGE_MASSIFS,
    fields=[
        Field('depth', 'double', 'Depth below the surrounding terrain (metres)',
              widget=Range(1, 5000, 1)),
        # up to 200 km: a chasma / rift trough is one wide canyon line (Valles
        # Marineris troughs are 50-200 km rim to rim); the export reach of a
        # line is its half-width + a capped wall wander (export/planet/canyons.py)
        Field('width_top', 'double', 'Rim-to-rim width (metres)', widget=Range(1, 200000, 1)),
        Field('width_bottom', 'double', 'Floor width (metres)', widget=Range(0.5, 200000, 0.5)),
        Field('profile', 'string', 'Cross-section', widget=ValueMap(CANYON_PROFILES),
              default="'v'"),
        *rock_fields(),
    ],
)

CANYON_ZONE_STYLES = [
    ("Dendritic — branching river-cut network (Grand Canyon)", "dendritic"),
    ("Rift — few wide, straight fault troughs", "rift"),
    ("Slot — dense, narrow, deep slots", "slot"),
    ("Mesa — wide canyons leaving mesas and buttes", "mesa"),
    ("Custom — every field set by hand", "custom"),
]

# Not a biome (no biome_type: export_biomes.py ignores it): the area of a
# procedural canyon network, like a mountain_range.
CATEGORY.add(Layer(
    "canyon_zone", "Polygon",
    color="#8a5a3a",
    description="Area of a procedural canyon network (see layers/biomes/rocky_landform.py)",
    terrain_modifier=True,
    properties={"ds_kind": "canyon_zone"},
    stage=STAGE_MASSIFS,
    symbol={"style": "f_diagonal", "outline_width": "0.6", "outline_color": "#5a3a20"},
    fields=[
        Field("name", "string", "(Optional) Canyon network name"),
        Field("style", "string", "Network preset — NULL fields below take its values",
              widget=ValueMap(CANYON_ZONE_STYLES), default="'dendritic'"),
        Field("spacing_m", "double", "Mean distance between neighbouring canyons (m) — the density",
              widget=_opt(200, 100000, 100)),
        Field("depth_m", "double", "Depth of the main canyons below the surrounding ground (m)",
              widget=_opt(5, 3000, 5)),
        Field("width_m", "double", "Rim-to-rim width of the main canyons (m)",
              widget=_opt(10, 20000, 10)),
        Field("floor_share", "double", "Share of the width that is a flat floor, 0–0.9",
              widget=_opt(0.0, 0.9, 0.05)),
        Field("branching", "integer", "Tributary orders: 0 = trunks only, 4 = finely branched",
              widget=_opt(0, 4, 1)),
        Field("taper", "double", "Width and depth of a tributary relative to its parent, 0.2–0.9",
              widget=_opt(0.2, 0.9, 0.05)),
        Field("sinuosity", "double", "0 = straight, 1 = meandering",
              widget=_opt(0.0, 1.0, 0.05)),
        Field("azimuth_deg", "double", "Main flow direction (deg from north), NULL = from the slope",
              widget=_opt(0, 360, 1)),
        Field("profile", "string", "Cross-section of the canyons", widget=ValueMap(CANYON_PROFILES)),
        Field("feather_m", "double", "Fade of the depth to the plain, inside the outline (m, min 250)",
              widget=_opt(250, 20000, 50)),
        Field("seed", "integer", "Noise seed — change it to redraw the network",
              widget=_opt(0, 1000000, 1)),
    ],
))

# Not a biome: the shore cliffs of Dying Cliffs (export/planet/shore_cliffs.py, kind 15). Each line is stored whole;
# the game raises the plateau to the lip and drops a wall below the dust sea along it. The lines come from the
# generator tools/planettech/shore_cliffs (one id per line: the game's); hand edits are welcome, keep the land on
# the LEFT.
CATEGORY.add(Layer(
    "shore_cliff", "LineString",
    color="#b0563a",
    description="Shore cliff of the plateau over the dust sea, land on the LEFT (see export/planet/shore_cliffs.py)",
    terrain_modifier=True,
    properties={"ds_kind": "shore_cliff"},
    stage=STAGE_MASSIFS,
    direction_marker=True,
    symbol={"width": "0.8"},
    fields=[
        Field("name", "string", "(Optional) Line name"),
        Field("lip_m", "double", "Absolute altitude of the cliff lip (metres)", widget=Range(0, 20000, 1)),
        Field("drop_m", "double", "Wall height, from the lip down to the foot under the dust sea (metres)",
              widget=Range(1, 5000, 1)),
        Field("land_flat_m", "double", "Width of the flat raised plateau behind the lip (metres)",
              widget=Range(0, 20000, 10)),
        Field("land_blend_m", "double", "Width of the land-side ramp back to the natural ground (metres)",
              widget=Range(0, 20000, 10)),
        Field("sea_flat_m", "double", "Width of the flat foot on the sea side (metres)", widget=Range(0, 20000, 10)),
        Field("sea_blend_m", "double", "Width of the sea-side blend back to the natural ground (metres)",
              widget=Range(0, 20000, 10)),
        Field("end_taper_m", "double", "Fade of the cliff to the ordinary shore at a closed end (metres)",
              widget=Range(0, 20000, 10)),
        Field("seed", "integer", "Noise seed of the wall and coast details — change it to redraw them",
              widget=Range(0, 1000000000, 1)),
        Field("open_start", "integer", "1 = the line goes on in another line at its first point (no fade there)",
              widget=Range(0, 1, 1), default="0"),
        Field("open_end", "integer", "1 = the line goes on in another line at its last point (no fade there)",
              widget=Range(0, 1, 1), default="0"),
        Field("source", "string", "Where the line comes from (generator, file and its hash, or hand-drawn)"),
    ],
))

CATEGORY.biome(
    61, 'pressure_canyon', '#4a3a2a',
    ('A deep rift where atmospheric pressure is higher than at the surface. Temperature '
     'increases with depth'),
    geom='LineString',
    planet_type='atmosphere',
    terrain_modifier=True,
    fields=[
        Field('depth', 'integer', 'Canyon depth in metres',
              widget=Range(0, 5000, 1)),
    ],
)

CATEGORY.biome(
    73, 'cave', '#7050a0',
    ('A natural underground network. Depending on the planet, it may be adorned with ice '
     'stalactites, limestone, or even exotic crystals'),
    geom='Point',
    planet_type='mineral',
    fields=rock_fields(underground=True),
)

CATEGORY.biome(
    87, 'mining_cave', '#8a6a4a',
    ('An artificial or natural cavity modified for mineral extraction. It is distinguished '
     'by fractured walls and supporting structures'),
    geom='Point',
    planet_type='artificial',
    fields=rock_fields(underground=True),
)

CATEGORY.biome(
    93, 'arachnoide', '#6a5a50',
    'Radial fracture extending beyond the circular fracture',
    planet_type='terrestrial',
)

CATEGORY.biome(
    95, 'perforated_limestone', '#c8b898',
    '(beware of trypophobia) composed of perforated limestone',
    planet_type='terrestrial',
)
