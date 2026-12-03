class_name LdTemplates
extends RefCounted
## The level designers' GABARITS: volumes at the game's standard sizes, put down in one click — a door, a
## window cut through the aimed wall, a corridor, a hangar. Pure data; the zapette places them
## (LdTool.place_template_at) and they become ordinary volumes, edited like any other.
##
## An entry: {name (localisation key), icon (LdIcons name), shape, size, cut, extra, on_wall}. An on_wall
## template is a percement set INTO the aimed wall, its bottom on the wall's foot (+ "sill" m).

const ENTRIES: Array[Dictionary] = [
	{"key": "door", "name": "%%LD_TPL_DOOR", "icon": "tpl_door", "shape": LdShapes.BOX, "cut": true,
			"size": Vector3(0.9, 2.1, 0.8), "on_wall": true, "sill": 0.0},
	{"key": "double_door", "name": "%%LD_TPL_DOUBLE_DOOR", "icon": "tpl_door", "shape": LdShapes.BOX, "cut": true,
			"size": Vector3(1.8, 2.1, 0.8), "on_wall": true, "sill": 0.0},
	{"key": "window", "name": "%%LD_TPL_WINDOW", "icon": "tpl_window", "shape": LdShapes.BOX, "cut": true,
			"size": Vector3(1.2, 1.0, 0.8), "on_wall": true, "sill": 1.0},
	{"key": "airlock", "name": "%%LD_TPL_AIRLOCK", "icon": "tpl_airlock", "shape": LdShapes.BOX, "cut": true,
			"size": Vector3(2.4, 2.6, 0.8), "on_wall": true, "sill": 0.0},
	{"key": "corridor_2", "name": "%%LD_TPL_CORRIDOR_2", "icon": "tpl_corridor", "shape": LdShapes.ROOM, "cut": false,
			"size": Vector3(2.6, 3.0, 10.0), "extra": {"wall": 0.3, "ceiling": true}},
	{"key": "corridor_3", "name": "%%LD_TPL_CORRIDOR_3", "icon": "tpl_corridor", "shape": LdShapes.ROOM, "cut": false,
			"size": Vector3(3.6, 3.2, 10.0), "extra": {"wall": 0.3, "ceiling": true}},
	{"key": "room", "name": "%%LD_TPL_ROOM", "icon": "shape_room", "shape": LdShapes.ROOM, "cut": false,
			"size": Vector3(6.0, 3.0, 5.0), "extra": {"wall": 0.3, "ceiling": true}},
	{"key": "hangar", "name": "%%LD_TPL_HANGAR", "icon": "shape_room", "shape": LdShapes.ROOM, "cut": false,
			"size": Vector3(20.0, 8.0, 20.0), "extra": {"wall": 0.5, "ceiling": true}},
]


## The entry of [param key], or {}.
static func entry(key: String) -> Dictionary:
	for e: Dictionary in ENTRIES:
		if e["key"] == key:
			return e
	return {}
