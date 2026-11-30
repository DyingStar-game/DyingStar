class_name LdIcons
extends RefCounted
## The icons of the level designers' tools (the wheel, the panel), by name. Each is a file of
## ICON_DIR/<name>.svg: white on transparent, 64 x 64, tinted by whoever draws it. An icon that is not
## there yet is simply not drawn — the entry keeps its text — so they can arrive one by one.

const ICON_DIR := "res://scenes/level_design/icons"
## Every icon the tools ask for, and what it shows.
const NAMES: Dictionary = {
	"mode_place": "Place: a cube with a plus",
	"mode_move": "Move / stretch: four arrows (a cross of arrows)",
	"mode_paint": "Paint: a paint roller or a brush",
	"mode_delete": "Delete: a bin, or a cube crossed out",
	"mode_draw": "Pencil: a pencil drawing a wavy line",
	"folder": "Folder of the prefab library: a closed folder",
	"shape_box": "Box: a cube in perspective",
	"shape_cylinder": "Cylinder: a column",
	"shape_ramp": "Ramp: a wedge, a right triangle seen from the side",
	"shape_stairs": "Stairs: three steps seen from the side",
	"shape_cut": "Opening: a wall with a door-shaped hole, dashed edges",
	"shape_room": "Room: a hollow box seen from above, its walls drawn double",
	"item_lamp": "Lamp: a light bulb",
	"item_spot": "Spotlight: a projector and its cone of light",
	"item_switch": "Switch: a wall plate with its rocker",
	"mode_measure": "Measure: a ruler with its graduations",
	"item_ruler": "Ruler: a ruler with its graduations",
	"item_marker": "Marker: a flag on its pole",
	"item_gravity": "Gravity zone: a dashed box with an arrow down",
	"map": "Map of the block: a folded map",
	"marker_spawn": "Spawn marker: a figure over a dashed line",
	"marker_objective": "Objective marker: a target",
	"marker_cover": "Cover marker: a shield",
	"marker_danger": "Danger marker: a warning triangle",
	"marker_human": "Character silhouette: a standing figure",
	"cat_gameplay": "Gameplay category: a flag and a plus",
	"cat_templates": "Gabarits category: a set square and a sheet",
	"library": "Library: books on a shelf",
	"tpl_door": "Door gabarit: an open door",
	"tpl_window": "Window gabarit: a four-paned window",
	"tpl_airlock": "Airlock gabarit: a double door with arrows",
	"tpl_corridor": "Corridor gabarit: two parallel walls",
	"shape_arc": "Curved wall: a thick arc, a half ring",
	"shape_corridor": "Curved corridor: two parallel arcs with a dashed line between",
	"grid": "Grid: a square of 3 x 3 cells",
	"colour": "Colour: a palette",
	"plan_new": "New plan: a sheet with a plus",
	"plan_shown": "Plan shown: an open eye",
	"plan_hidden": "Plan hidden: an eye crossed out",
	"plan_locked": "Plan locked: a closed padlock",
	"plan_open": "Plan open: an open padlock",
	"plan_rename": "Rename: a pencil",
	"plan_delete": "Delete a plan: a bin",
	"plan_import": "Import a scene: an arrow down into a tray",
	"plan_export": "Export a plan: an arrow up out of a tray",
	"plan_capture": "Capture a plan: a camera",
	"plan_duplicate": "Duplicate a plan: two overlapping sheets",
	"plan_move": "Move a plan here: a four-way arrow",
}

static var _cache: Dictionary = {}


## The icon [param name], or null while its file does not exist.
static func of(name: String) -> Texture2D:
	if not _cache.has(name):
		var path := "%s/%s.svg" % [ICON_DIR, name]
		_cache[name] = load(path) as Texture2D if ResourceLoader.exists(path) else null
	return _cache[name]
