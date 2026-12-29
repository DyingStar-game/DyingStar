extends RefCounted
## What a grass is, for GrassField: a species is a dictionary with every key of DEFAULT. Loaded by path.

const DEFAULT := {
	"height": 0.7,        # m, the tallest blades (without the ears)
	"spread": 0.45,       # 0..1, how much shorter the shortest are
	"width": 0.007,       # m, a blade's
	"tufts": 0.6,         # 0..1, 0 a lawn, 0.9 clumps with their own height and lean, 1 clumps apart from one another
	"lean": 0.5,          # rad, how far a blade bends over with no wind
	"lean_spread": 0.6,   # 0..1, how much it varies
	"stiff": 1.0,         # over 1 the wind bends it less
	"density": 0.9,       # share of the cells (500 a square metre) that hold a blade
	"ears": 0.03,         # share of the blades that are a stem with its ear
	"flowers": 0.0,       # share of the blades that are a flower
	"dry": 0.3,           # share of dry blades
	"bare": 0.2,          # 0..1, how much of the ground stays bare, in patches
	"ear_high": 1.35,     # an ear's height, times the grass's
	"flower_high": 0.9,   # a flower's
	"patch_m": 12.0,      # m, the size of the lush and thin patches
	"sea_m": 1.5,         # m over the sea, no grass under
	"shore_min": 0.0,     # m inland of the shoreline, no grass nearer (0: no limit)
	"shore_max": 0.0,     # nor farther
	"clear": {},          # grows in the clearings of these clumps (NovaScatter.clumps_of; empty: everywhere)
	"under": 0.12,        # share of it that stays under their trees
	"root": Color(0.24, 0.27, 0.10),
	"tip": Color(0.46, 0.55, 0.21),
	"dry_color": Color(0.70, 0.60, 0.34),
	"ear_color": Color(0.74, 0.65, 0.42),
	"flower_color": Color(0.9, 0.85, 0.95),
	"through": 0.55,      # 0..1, how much light a blade lets through
	"gloss": 0.5,         # 0..1, how much it shines
}

## What the blades keep from one another's light, seen from afar.
const FAR_SHADE := 0.58

const SAVANNA := {"height": 1.05, "spread": 0.5, "width": 0.0065, "tufts": 0.9, "lean": 0.42, "density": 0.9, "ears": 0.07, "dry": 0.62,
		"bare": 0.30, "patch_m": 16.0, "root": Color(0.34, 0.31, 0.14), "tip": Color(0.62, 0.58, 0.29), "dry_color": Color(0.80, 0.70, 0.45),
		"ear_color": Color(0.80, 0.66, 0.44), "through": 0.65}
const MEADOW := {"height": 0.60, "width": 0.009, "tufts": 0.55, "lean": 0.6, "density": 0.95, "ears": 0.035, "flowers": 0.02,
		"dry": 0.18, "bare": 0.10, "patch_m": 9.0, "root": Color(0.21, 0.27, 0.08), "tip": Color(0.44, 0.55, 0.19),
		"flower_color": Color(0.93, 0.90, 0.80)}


static func of(changes: Dictionary) -> Dictionary:
	var s := DEFAULT.duplicate()
	s.merge(changes, true)
	return s


## A species from the settings of a kind of zone (NovaSchema.GRASS): {key: value}.
static func from_settings(v: Dictionary) -> Dictionary:
	return of({"height": v["grass/height_m"], "spread": v["grass/spread"], "width": float(v["grass/width_mm"]) / 1000.0,
			"tufts": v["grass/tufts"], "lean": deg_to_rad(float(v["grass/lean_deg"])), "stiff": v["grass/stiffness"],
			"density": v["grass/density"], "bare": v["grass/bare"], "patch_m": v["grass/patch_m"], "dry": v["grass/dry"],
			"ears": v["grass/ears"], "flowers": v["grass/flowers"], "root": v["grass/root_color"], "tip": v["grass/tip_color"],
			"dry_color": v["grass/dry_color"], "ear_color": v["grass/ear_color"], "flower_color": v["grass/flower_color"],
			"through": v["grass/through"], "gloss": v["grass/gloss"], "sea_m": v["grass/sea_m"],
			"shore_min": v["grass/shore_min_m"], "shore_max": v["grass/shore_max_m"], "under": v["grass/under_trees"]})


## A forest's floor, linear: brown leaves, and what the crowns leave them of the light.
const FOREST_LITTER := Color(0.062, 0.044, 0.023)


## What a species does to the ground's colour (grass_floor.gdshaderinc), linear: [the litter under it (a: the share of the ground it
## covers), the meadow seen from afar (a: how much light its blades let through)]. The blades' own colours, averaged as
## grass_blade.gdshader mixes them.
static func from_afar(s: Dictionary) -> Array[Color]:
	var root := (s.root as Color).srgb_to_linear()
	var tip := (s.tip as Color).srgb_to_linear()
	var dry := (s.dry_color as Color).srgb_to_linear()
	var dried := clampf(float(s.dry) * 1.5 - 0.25, 0.0, 1.0)
	dried = clampf(dried * 1.5 - 0.10, 0.0, 1.0)
	var litter := root.lerp(dry, 0.25 + 0.35 * dried) * 0.16
	var meadow := root.lerp(tip, 0.36).lerp(dry * 0.9, maxf(dried, 0.5 * float(s.dry))) * FAR_SHADE
	if not (s.clear as Dictionary).is_empty():  # the clearings of a forest: its dead leaves lie under the blades as under the trees
		litter = FOREST_LITTER
	litter.a = clampf(float(s.density) * (1.0 - 0.35 * float(s.bare)), 0.0, 1.0)
	meadow.a = s.through
	return [litter, meadow]
